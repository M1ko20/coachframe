"""A stand-in IP camera for testing: RTSP over TCP with RTP interleaved, H.264 or H.265,
optional Digest login. Streams an Annex-B file in real time, looping.

python3 fake_camera.py <file.h264|file.h265> [port] [user:password]
"""
import base64
import hashlib
import re
import socket
import sys
import threading
import time

path = sys.argv[1]
port = int(sys.argv[2]) if len(sys.argv) > 2 else 8554
creds = sys.argv[3].split(":", 1) if len(sys.argv) > 3 else None
hevc = path.endswith(".h265")
REALM, NONCE = "FakeCam", "a1b2c3d4"
FPS = 30

data = open(path, "rb").read()
nals = [n for n in re.split(b"\x00\x00\x00\x01|\x00\x00\x01", data) if n]


def ntype(n):
    return (n[0] >> 1) & 0x3F if hevc else n[0] & 0x1F


def is_vcl(n):
    return ntype(n) < 32 if hevc else ntype(n) in (1, 5)


frames, pending = [], []
for n in nals:
    pending.append(n)
    if is_vcl(n):
        frames.append(pending)
        pending = []
params = {ntype(n): n for n in nals if (ntype(n) in (32, 33, 34) if hevc else ntype(n) in (7, 8))}


def sdp():
    b64 = lambda n: base64.b64encode(n).decode()
    if hevc:
        fmtp = f"a=fmtp:96 sprop-vps={b64(params[32])}; sprop-sps={b64(params[33])}; sprop-pps={b64(params[34])}"
        rtpmap = "a=rtpmap:96 H265/90000"
    else:
        fmtp = f"a=fmtp:96 packetization-mode=1; sprop-parameter-sets={b64(params[7])},{b64(params[8])}"
        rtpmap = "a=rtpmap:96 H264/90000"
    return "\r\n".join(["v=0", "o=- 0 0 IN IP4 127.0.0.1", "s=FakeCam", "t=0 0", "a=control:*",
                        "m=video 0 RTP/AVP 96", rtpmap, fmtp, "a=control:trackID=1", ""])


def md5(s):
    return hashlib.md5(s.encode()).hexdigest()


def authorized(method, headers):
    if not creds:
        return True
    auth = headers.get("authorization", "")
    if not auth.startswith("Digest "):
        return False
    f = dict(re.findall(r'(\w+)="?([^",]*)"?', auth[7:]))
    ha1 = md5(f"{creds[0]}:{REALM}:{creds[1]}")
    ha2 = md5(f"{method}:{f.get('uri', '')}")
    if "qop" in f:
        want = md5(f"{ha1}:{NONCE}:{f['nc']}:{f['cnonce']}:{f['qop']}:{ha2}")
    else:
        want = md5(f"{ha1}:{NONCE}:{ha2}")
    return f.get("username") == creds[0] and f.get("response") == want


def packets(nal, seq, ts, last):
    """RTP packets (bytes) for one NAL unit."""
    mtu = 1400
    out = []
    def rtp(payload, marker):
        nonlocal seq
        header = bytes([0x80, (0x80 if marker else 0) | 96, (seq >> 8) & 0xFF, seq & 0xFF]) + ts.to_bytes(4, "big") + b"\x12\x34\x56\x78"
        seq = (seq + 1) & 0xFFFF
        out.append(header + payload)
    if len(nal) <= mtu:
        rtp(nal, last)
    elif hevc:
        t = ntype(nal)
        ph = bytes([(nal[0] & 0x81) | (49 << 1), nal[1]])
        body = nal[2:]
        chunks = [body[i:i + mtu] for i in range(0, len(body), mtu)]
        for i, c in enumerate(chunks):
            fu = t | (0x80 if i == 0 else 0) | (0x40 if i == len(chunks) - 1 else 0)
            rtp(ph + bytes([fu]) + c, last and i == len(chunks) - 1)
    else:
        ind = (nal[0] & 0xE0) | 28
        body = nal[1:]
        chunks = [body[i:i + mtu] for i in range(0, len(body), mtu)]
        for i, c in enumerate(chunks):
            fu = (nal[0] & 0x1F) | (0x80 if i == 0 else 0) | (0x40 if i == len(chunks) - 1 else 0)
            rtp(bytes([ind, fu]) + c, last and i == len(chunks) - 1)
    return out, seq


def stream(conn, stop):
    seq, ts, start, i = 1, 0, time.monotonic(), 0
    while not stop.is_set():
        frame = frames[i % len(frames)]
        for j, nal in enumerate(frame):
            pkts, seq = packets(nal, seq, ts & 0xFFFFFFFF, j == len(frame) - 1)
            for p in pkts:
                try:
                    conn.sendall(b"$\x00" + len(p).to_bytes(2, "big") + p)
                except OSError:
                    stop.set()
                    return
        i += 1
        ts += 90000 // FPS
        time.sleep(max(0, start + i / FPS - time.monotonic()))


def handle(conn, addr):
    print("client", addr, flush=True)
    buf, stop = b"", threading.Event()
    while True:
        try:
            chunk = conn.recv(65536)
        except OSError:
            break
        if not chunk:
            break
        buf += chunk
        while b"\r\n\r\n" in buf:
            head, buf = buf.split(b"\r\n\r\n", 1)
            lines = head.decode().split("\r\n")
            method, url = lines[0].split(" ")[:2]
            headers = {l.split(":", 1)[0].strip().lower(): l.split(":", 1)[1].strip() for l in lines[1:] if ":" in l}
            cseq = headers.get("cseq", "0")
            print(method, url, flush=True)
            if method != "OPTIONS" and not authorized(method, headers):
                conn.sendall(f'RTSP/1.0 401 Unauthorized\r\nCSeq: {cseq}\r\nWWW-Authenticate: Digest realm="{REALM}", nonce="{NONCE}"\r\n\r\n'.encode())
                continue
            extra, body = "", ""
            if method == "DESCRIBE":
                body = sdp()
                extra = f"Content-Base: {url}/\r\nContent-Type: application/sdp\r\nContent-Length: {len(body)}\r\n"
            elif method == "SETUP":
                extra = "Transport: RTP/AVP/TCP;unicast;interleaved=0-1\r\nSession: 12345678;timeout=60\r\n"
            elif method == "PLAY":
                extra = "Session: 12345678\r\n"
            elif method == "TEARDOWN":
                stop.set()
            conn.sendall(f"RTSP/1.0 200 OK\r\nCSeq: {cseq}\r\n{extra}\r\n{body}".encode())
            if method == "PLAY":
                threading.Thread(target=stream, args=(conn, stop), daemon=True).start()
    stop.set()
    conn.close()
    print("closed", addr, flush=True)


server = socket.socket()
server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
server.bind(("0.0.0.0", port))
server.listen()
print(f"fake camera on rtsp://127.0.0.1:{port}/cam ({'H.265' if hevc else 'H.264'}, {len(frames)} frames)", flush=True)
while True:
    c, a = server.accept()
    threading.Thread(target=handle, args=(c, a), daemon=True).start()
