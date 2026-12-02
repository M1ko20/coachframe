import CoreGraphics
import Foundation
import Testing
@testable import Coachframe

struct BoardAnimationTests {
    private static func token(_ id: UUID, at x: CGFloat) -> Annotation {
        Annotation(id: id, shape: .player(center: CGPoint(x: x, y: 0.5), label: "1", radius: 26),
                   style: Tool.defaultStyle(for: .player), anchorTime: 0)
    }

    private static func centerX(_ annotation: Annotation?) -> CGFloat? {
        guard let annotation, case .player(let center, _, _) = annotation.shape else { return nil }
        return center.x
    }

    @Test func playersMoveBetweenStepsAndHoldOnEachStep() {
        let id = UUID()
        let arrow = Annotation(shape: .arrow(.zero, CGPoint(x: 1, y: 1)), style: Tool.defaultStyle(for: .arrow), anchorTime: 0)
        let steps = [[Self.token(id, at: 0.2)], [Self.token(id, at: 0.6), arrow]]
        let hold = BoardAnimation.hold, move = BoardAnimation.move
        #expect(BoardAnimation.duration(steps: 2) == hold * 2 + move)

        let start = BoardAnimation.frame(steps, at: hold / 2)
        #expect(start.step == 0)
        #expect(Self.centerX(start.annotations.first) == 0.2)

        let middle = BoardAnimation.frame(steps, at: hold + move / 2)
        #expect(middle.step == 1)
        let x = Self.centerX(middle.annotations.first { $0.id == id })
        #expect(abs((x ?? 0) - 0.4) < 0.001)
        #expect(middle.annotations.contains { $0.id == arrow.id })

        let end = BoardAnimation.frame(steps, at: 100)
        #expect(end.step == 1)
        #expect(Self.centerX(end.annotations.first { $0.id == id }) == 0.6)
    }

    @Test func newPlayersAppearHalfway() {
        let stays = UUID(), arrives = UUID()
        let steps = [[Self.token(stays, at: 0.1)], [Self.token(stays, at: 0.3), Self.token(arrives, at: 0.9)]]
        let early = BoardAnimation.between(steps[0], steps[1], progress: 0.3)
        #expect(!early.contains { $0.id == arrives })
        let late = BoardAnimation.between(steps[0], steps[1], progress: 0.7)
        #expect(late.contains { $0.id == arrives })
    }
}

@MainActor
struct BoardStepsTests {
    @Test func boardKeepsStepsAndTheFirstForPreviews() {
        let board = Board(title: "Play")
        let line = Annotation(shape: .line(.zero, CGPoint(x: 1, y: 0)), style: Tool.defaultStyle(for: .line), anchorTime: 0)
        #expect(board.steps.count == 1)
        board.steps = [[line], [line, line]]
        #expect(board.steps.count == 2)
        #expect(AnnotationCoding.decode(board.annotationsData) == [line])
        board.steps = [[line]]
        #expect(board.stepsData == nil)
    }

    @Test func addingAStepCopiesTheCurrentOne() {
        let steps = BoardSteps([[]])
        let line = Annotation(shape: .line(.zero, CGPoint(x: 1, y: 0)), style: Tool.defaultStyle(for: .line), anchorTime: 0)
        steps.setCurrent([line])
        steps.addAfterCurrent()
        #expect(steps.current == 1)
        #expect(steps.steps == [[line], [line]])
        steps.delete(0)
        #expect(steps.current == 0)
        #expect(steps.steps.count == 1)
        steps.delete(0)
        #expect(steps.steps.count == 1)
    }
}

@MainActor
struct PlaylistTests {
    @Test func keepsOrderSkipsDuplicatesAndDeletedClips() {
        let a = Clip(title: "A", match: nil, videoPath: nil, start: 0, end: 1)
        let b = Clip(title: "B", match: nil, videoPath: nil, start: 0, end: 1)
        let c = Clip(title: "C", match: nil, videoPath: nil, start: 0, end: 1)
        let playlist = Playlist(title: "Meeting")
        playlist.add([b, a])
        playlist.add([a, c])
        #expect(playlist.clips(from: [a, b, c]).map(\.title) == ["B", "A", "C"])
        // A deleted clip simply drops out.
        #expect(playlist.clips(from: [a, c]).map(\.title) == ["A", "C"])
    }
}

struct BoardPlayerSpeedTests {
    @Test func speedChangeKeepsThePosition() {
        let player = BoardPlayer()
        player.play([[], []])
        let start = player.startedAt!
        #expect(abs(player.time(at: start.addingTimeInterval(1)) - 1) < 1e-6)
        player.setSpeed(2, at: start.addingTimeInterval(1))
        // One second at 1×, then one second at 2×.
        #expect(abs(player.time(at: start.addingTimeInterval(2)) - 3) < 1e-6)
        player.setSpeed(0.5, at: start.addingTimeInterval(2))
        #expect(abs(player.time(at: start.addingTimeInterval(4)) - 4) < 1e-6)
    }
}

struct BoardTokenTests {
    private let space = VideoSpace(size: CGSize(width: 1000, height: 1000))

    private func setup(tool: Tool) -> (AnnotationStore, ToolState, AnnotationInteraction, Annotation) {
        let store = AnnotationStore()
        let tools = ToolState()
        tools.tool = tool
        let ball = Annotation(shape: .ball(center: CGPoint(x: 0.5, y: 0.5), radius: 13),
                              style: Tool.defaultStyle(for: .ball), anchorTime: 0)
        store.add(ball)
        return (store, tools, AnnotationInteraction(store: store, tools: tools), ball)
    }

    private func center(_ annotation: Annotation?) -> CGPoint? {
        switch annotation?.shape {
        case .ball(let c, _)?, .player(let c, _, _)?: c
        default: nil
        }
    }

    @Test func touchMovesTheBallWithALineToolSelected() {
        let (store, _, interaction, ball) = setup(tool: .line)
        interaction.begin(at: CGPoint(x: 500, y: 500), space: space)
        interaction.update(to: CGPoint(x: 700, y: 600), space: space)
        interaction.end(at: CGPoint(x: 700, y: 600), space: space)
        #expect(store.annotations.count == 1)
        let moved = center(store.annotations.first { $0.id == ball.id })
        #expect(abs((moved?.x ?? 0) - 0.7) < 0.001 && abs((moved?.y ?? 0) - 0.6) < 0.001)
    }

    @Test func aLineStartedNextToTheBallIsDrawnAndLeavesItAlone() {
        let (store, _, interaction, ball) = setup(tool: .line)
        interaction.begin(at: CGPoint(x: 300, y: 300), space: space)
        interaction.update(to: CGPoint(x: 800, y: 500), space: space)
        interaction.end(at: CGPoint(x: 800, y: 500), space: space)
        #expect(store.annotations.count == 2)
        #expect(center(store.annotations.first { $0.id == ball.id }) == CGPoint(x: 0.5, y: 0.5))
    }

    @Test func selectToolMovesATokenToo() {
        let (store, _, interaction, ball) = setup(tool: .select)
        interaction.begin(at: CGPoint(x: 500, y: 500), space: space)
        interaction.update(to: CGPoint(x: 800, y: 800), space: space)
        interaction.end(at: CGPoint(x: 800, y: 800), space: space)
        #expect(store.selectedID == ball.id)
        #expect(center(store.annotations.first) == CGPoint(x: 0.8, y: 0.8))
    }

    @Test func tapWithTheBallToolAddsABallButNotOnTopOfOne() {
        let (store, _, interaction, _) = setup(tool: .ball)
        interaction.begin(at: CGPoint(x: 200, y: 200), space: space)
        interaction.end(at: CGPoint(x: 200, y: 200), space: space)
        #expect(store.annotations.count == 2)
        interaction.begin(at: CGPoint(x: 500, y: 500), space: space)
        interaction.end(at: CGPoint(x: 500, y: 500), space: space)
        #expect(store.annotations.count == 2)
    }

    @Test func ballMovesBetweenSteps() {
        let id = UUID()
        func ball(_ x: CGFloat) -> Annotation {
            Annotation(id: id, shape: .ball(center: CGPoint(x: x, y: 0.5), radius: 13),
                       style: Tool.defaultStyle(for: .ball), anchorTime: 0)
        }
        let middle = BoardAnimation.between([ball(0.2)], [ball(0.6)], progress: 0.5)
        #expect(abs((center(middle.first)?.x ?? 0) - 0.4) < 0.001)
    }

    @Test func oldBoardsWithoutABallStillDecode() throws {
        let player = Annotation(shape: .player(center: CGPoint(x: 0.1, y: 0.2), label: "7", radius: 26),
                                style: Tool.defaultStyle(for: .player), anchorTime: 0)
        let data = try JSONEncoder().encode([player])
        #expect(try JSONDecoder().decode([Annotation].self, from: data) == [player])
    }
}
