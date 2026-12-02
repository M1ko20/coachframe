import CoreGraphics
import Foundation
import Testing
@testable import Coachframe

struct FrameMathTests {
    @Test func frameIndexOnBoundaries() {
        #expect(FrameMath.frameIndex(at: 0, fps: 30) == 0)
        #expect(FrameMath.frameIndex(at: 1, fps: 30) == 30)
        #expect(FrameMath.frameIndex(at: 1.0 / 30 * 7, fps: 30) == 7)
        #expect(FrameMath.frameIndex(at: -1, fps: 30) == 0)
        #expect(FrameMath.frameIndex(at: .nan, fps: 30) == 0)
    }

    @Test func seekTimeLandsInsideTheFrame() {
        for frame in [0, 1, 29, 30, 1234] {
            #expect(FrameMath.frameIndex(at: FrameMath.seekTime(forFrame: frame, fps: 29.97), fps: 29.97) == frame)
        }
    }

    @Test func timecode() {
        #expect(FrameMath.timecode(0) == "0:00")
        #expect(FrameMath.timecode(65.4) == "1:05")
        #expect(FrameMath.timecode(3725) == "1:02:05")
        #expect(FrameMath.timecode(2.5, fps: 30, withFrames: true) == "0:02.15")
    }
}

struct VideoFitTests {
    @Test func letterboxesWideVideoInTallContainer() {
        let rect = VideoFit.rect(for: CGSize(width: 1920, height: 1080), in: CGSize(width: 800, height: 800))
        #expect(rect.width == 800)
        #expect(abs(rect.height - 450) < 0.001)
        #expect(abs(rect.minY - 175) < 0.001)
    }
}

struct AnnotationGeometryTests {
    let space = VideoSpace(size: CGSize(width: 1600, height: 900))

    @Test func roundTripsCoordinates() {
        let p = CGPoint(x: 400, y: 300)
        let back = space.toView(space.toVideo(p))
        #expect(abs(back.x - p.x) < 0.0001 && abs(back.y - p.y) < 0.0001)
    }

    @Test func circleRadiusIsAspectIndependent() {
        // Horizontal and vertical drags of the same on-screen distance give the same radius.
        let center = CGPoint(x: 0.5, y: 0.5)
        let aspect: CGFloat = 16 / 9
        let horizontal = AnnotationGeometry.circleRadius(center: center, to: CGPoint(x: 0.5 + 90.0 / 1600, y: 0.5), aspect: aspect)
        let vertical = AnnotationGeometry.circleRadius(center: center, to: CGPoint(x: 0.5, y: 0.5 + 90.0 / 900), aspect: aspect)
        #expect(abs(horizontal - vertical) < 0.001)
        #expect(abs(vertical - 100) < 0.001) // 90 px of 900 = 100 thousandths of the height
    }

    @Test func hitTestsLinesAndCircles() {
        let style = AnnotationStyle(color: .red, width: 6, dash: .solid)
        let line = Annotation(shape: .line(CGPoint(x: 0, y: 0.5), CGPoint(x: 1, y: 0.5)), style: style, anchorTime: 0)
        #expect(AnnotationGeometry.hitTest(line, at: CGPoint(x: 800, y: 455), in: space))
        #expect(!AnnotationGeometry.hitTest(line, at: CGPoint(x: 800, y: 600), in: space))

        let circle = Annotation(shape: .circle(center: CGPoint(x: 0.5, y: 0.5), radius: 100), style: style, anchorTime: 0)
        #expect(AnnotationGeometry.hitTest(circle, at: CGPoint(x: 890, y: 450), in: space))
        #expect(!AnnotationGeometry.hitTest(circle, at: CGPoint(x: 800, y: 450), in: space)) // centre is not on the ring
    }

    @Test func simplifyKeepsEndpoints() {
        let points = (0...100).map { CGPoint(x: CGFloat($0) * 0.5, y: 0) }
        let simplified = AnnotationGeometry.simplify(points, minDistance: 5)
        #expect(simplified.first == points.first)
        #expect(simplified.last == points.last)
        #expect(simplified.count < points.count)
    }
}

struct AnnotationStoreTests {
    private func sample() -> Annotation {
        Annotation(shape: .line(.zero, CGPoint(x: 1, y: 1)), style: Tool.defaultStyle(for: .line), anchorTime: 0)
    }

    @Test func undoRedo() {
        let store = AnnotationStore()
        let a = sample()
        store.add(a)
        store.add(sample())
        #expect(store.annotations.count == 2)
        store.undo()
        #expect(store.annotations.count == 1)
        store.redo()
        #expect(store.annotations.count == 2)
        store.remove(id: a.id)
        #expect(store.annotations.count == 1)
        #expect(!store.canRedo)
        store.clear()
        #expect(store.annotations.isEmpty)
        store.undo()
        #expect(store.annotations.count == 1)
    }

    @Test func eraserStrokeRemovesTouchedDrawingsAsOneStep() {
        let store = AnnotationStore()
        let tools = ToolState()
        let interaction = AnnotationInteraction(store: store, tools: tools)
        let space = VideoSpace(size: CGSize(width: 1000, height: 1000))
        let left = Annotation(shape: .line(CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.1, y: 0.9)),
                              style: Tool.defaultStyle(for: .line), anchorTime: 0)
        let right = Annotation(shape: .line(CGPoint(x: 0.9, y: 0.1), CGPoint(x: 0.9, y: 0.9)),
                               style: Tool.defaultStyle(for: .line), anchorTime: 0)
        let kept = Annotation(shape: .line(CGPoint(x: 0.5, y: 0.8), CGPoint(x: 0.5, y: 0.9)),
                              style: Tool.defaultStyle(for: .line), anchorTime: 0)
        store.add(left)
        store.add(right)
        store.add(kept)

        tools.tool = .eraser
        interaction.begin(at: CGPoint(x: 100, y: 300), space: space)
        // Hidden while the stroke goes on, still in the store.
        #expect(interaction.visibleAnnotations.count == 2)
        #expect(store.annotations.count == 3)
        interaction.update(to: CGPoint(x: 500, y: 300), space: space)
        interaction.end(at: CGPoint(x: 900, y: 300), space: space)
        #expect(store.annotations.map(\.id) == [kept.id])
        store.undo()
        #expect(store.annotations.count == 3)
    }

    @Test func notifiesEveryChange() {
        let store = AnnotationStore()
        var calls = 0
        store.onChange = { _ in calls += 1 }
        var a = sample()
        store.add(a)
        a.style.color = .blue
        store.replace(a)
        store.replace(a) // unchanged: no new history entry
        store.undo()
        #expect(calls == 3)
    }

    @Test func annotationsRoundTripThroughJSON() {
        let annotations = [
            sample(),
            Annotation(shape: .text(origin: CGPoint(x: 0.1, y: 0.2), string: "Pressing!", fontSize: 44),
                       style: Tool.defaultStyle(for: .text), anchorTime: 3, range: 2...5),
        ]
        #expect(AnnotationCoding.decode(AnnotationCoding.encode(annotations)) == annotations)
    }
}
