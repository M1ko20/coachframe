import CloudKit
import SwiftData
import SwiftUI
import UIKit

/// The videos of one team. Coaches invite others with the system share sheet.
struct TeamView: View {
    let team: TeamStore.Team
    @Binding var open: OpenItem?

    @Environment(\.modelContext) private var context
    @Query private var videos: [SharedVideo]
    @State private var store = TeamStore.shared
    @State private var search = ""
    @State private var confirmsRemove = false

    init(team: TeamStore.Team, open: Binding<OpenItem?>) {
        self.team = team
        _open = open
        let teamID = team.id
        _videos = Query(filter: #Predicate<SharedVideo> { $0.teamID == teamID },
                        sort: \SharedVideo.sharedAt, order: .reverse)
    }

    private var filtered: [SharedVideo] {
        guard !search.isEmpty else { return videos }
        return videos.filter { $0.title.localizedStandardContains(search) || $0.sharedBy.localizedStandardContains(search) }
    }

    var body: some View {
        Group {
            if videos.isEmpty {
                EmptyLibrary(message: "Share a match or clip to this team from the library.") { EmptyView() }
            } else {
                VideoGrid(items: filtered) { video in
                    Button { Task { await openVideo(video) } } label: {
                        VideoTile(
                            title: video.title,
                            thumbnailURL: video.thumbnailPath.map(MediaStore.url(for:)),
                            duration: video.duration,
                            subtitle: subtitle(for: video),
                            progress: store.downloads[video.key]
                        )
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        if video.isDownloaded { ExportButton(item: video) }
                        Button(role: .destructive) { Task { await store.delete(video, context: context) } } label: {
                            Label("Delete for everyone", systemImage: "trash")
                        }
                    }
                }
            }
        }
        .background(Theme.Palette.stage)
        .navigationTitle(team.name)
        .searchable(text: $search, prompt: Text("Search"))
        .refreshable { await store.syncVideos(of: team, context: context) }
        .task(id: team.id) { await store.syncVideos(of: team, context: context) }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button { Task { await invite() } } label: {
                    Label("Invite coaches", systemImage: "person.badge.plus")
                }
                Menu {
                    Button(role: .destructive) { confirmsRemove = true } label: {
                        team.ref.isOwner
                            ? Label("Delete team", systemImage: "trash")
                            : Label("Leave team", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
            }
        }
        .confirmationDialog(team.ref.isOwner ? "Delete the team for everyone?" : "Leave the team?",
                            isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button(team.ref.isOwner ? "Delete team" : "Leave team", role: .destructive) {
                Task { await store.remove(team, context: context) }
            }
        } message: {
            Text(team.ref.isOwner
                 ? "All videos in the team are deleted from iCloud."
                 : "Videos stay in the team for the other coaches.")
        }
    }

    private func subtitle(for video: SharedVideo) -> String {
        let date = video.recordedAt.formatted(date: .abbreviated, time: .omitted)
        return video.sharedBy.isEmpty ? date : "\(video.sharedBy) · \(date)"
    }

    private func openVideo(_ video: SharedVideo) async {
        guard store.downloads[video.key] == nil else { return }
        if await store.download(video, context: context) {
            open = .shared(video)
        }
    }

    private func invite() async {
        do {
            let share = try await store.share(for: team)
            CloudSharingPresenter.present(share: share, container: CKContainer(identifier: CloudConfig.containerID))
        } catch {
            store.lastError = TeamStore.message(for: error)
        }
    }
}

/// Presents the system "invite people" sheet for a share.
enum CloudSharingPresenter {
    static func present(share: CKShare, container: CKContainer) {
        let controller = UICloudSharingController(share: share, container: container)
        controller.availablePermissions = [.allowReadWrite, .allowPrivate]
        controller.modalPresentationStyle = .formSheet
        topViewController()?.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

/// New team: just a name. Coaches are invited from the team afterwards.
struct NewTeamSheet: View {
    let onCreated: (TeamStore.Team) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var creating = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Team name", text: $name)
                } footer: {
                    if let error {
                        Text(error).foregroundStyle(Theme.Palette.recording)
                    } else {
                        Text("Videos in the team use the iCloud storage of whoever creates it.")
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.Palette.chrome)
            .navigationTitle("New team")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if creating {
                        ProgressView()
                    } else {
                        Button("Create") { Task { await create() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func create() async {
        creating = true
        defer { creating = false }
        do {
            let team = try await TeamStore.shared.createTeam(named: name.trimmingCharacters(in: .whitespaces))
            onCreated(team)
            dismiss()
        } catch {
            self.error = TeamStore.message(for: error)
        }
    }
}

/// Upload progress, shown at the bottom of the library while sharing.
struct UploadBanner: View {
    @State private var store = TeamStore.shared

    var body: some View {
        VStack(spacing: Theme.Space.s) {
            ForEach(store.uploads) { upload in
                HStack(spacing: Theme.Space.m) {
                    if upload.error != nil {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.Palette.warning)
                    } else if upload.progress >= 1 {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.Palette.accent)
                    } else {
                        ProgressView(value: upload.progress).progressViewStyle(.circular).frame(width: 20)
                    }
                    VStack(alignment: .leading, spacing: Theme.Space.xxs) {
                        Text(upload.title).font(Theme.Font.label).lineLimit(1)
                        Text(upload.error ?? String(localized: "Sharing to \(upload.teamName)"))
                            .font(Theme.Font.caption)
                            .foregroundStyle(Theme.Palette.textSecondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if upload.error != nil {
                        Button("Dismiss") { store.dismissUpload(upload.id) }.font(Theme.Font.label)
                    }
                }
                .padding(Theme.Space.m)
                .frame(maxWidth: 480)
                .background(Theme.Palette.control, in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
            }
        }
        .padding(Theme.Space.l)
        .animation(.snappy(duration: 0.2), value: store.uploads.map(\.id))
    }
}
