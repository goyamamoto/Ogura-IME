import Core
import Testing

private var screen: WindowPositioning.Rect {
    WindowPositioning.Rect(origin: .init(x: 0, y: 0), size: .init(width: 1000, height: 800))
}
private var windowSize: WindowPositioning.Size {
    WindowPositioning.Size(width: 120, height: 200)
}

/// A vertical client's composition: wide and flat, x…x+w spanning the column, y the composition's top
private func column(x: Double, top: Double, width: Double = 20) -> WindowPositioning.Rect {
    .init(origin: .init(x: x, y: top), size: .init(width: width, height: 1))
}

// Left of the column, with the window's top level with the composition's top
@Test func testVerticalCandidateWindowFrameIsLeftOfTheColumnTopAligned() async throws {
    let line = column(x: 500, top: 600)
    let frame = WindowPositioning.verticalCandidateWindowFrame(anchorRect: line, size: windowSize, screenRect: screen, gap: 2)
    #expect(frame == .init(origin: .init(x: 378, y: 401), size: windowSize))
    #expect(frame.maxX == line.minX - 2)
    #expect(frame.maxY == line.maxY)
}

// No room on the left at the screen's left edge: right of the column, the top still level with the composition's
@Test func testVerticalCandidateWindowFrameFlipsRightAtTheLeftEdge() async throws {
    let line = column(x: 60, top: 600)
    let frame = WindowPositioning.verticalCandidateWindowFrame(anchorRect: line, size: windowSize, screenRect: screen, gap: 2)
    #expect(frame.minX == line.maxX + 2)
    #expect(frame.maxY == line.maxY)
}

// Near the screen's top the window moves down to fit; near its bottom it moves up
@Test func testVerticalCandidateWindowFrameStaysInsideTheScreenVertically() async throws {
    let top = WindowPositioning.verticalCandidateWindowFrame(
        anchorRect: column(x: 500, top: 820),
        size: windowSize,
        screenRect: screen
    )
    #expect(top.maxY == screen.maxY)
    #expect(top.maxX == 498)
    let bottom = WindowPositioning.verticalCandidateWindowFrame(
        anchorRect: column(x: 500, top: 50),
        size: windowSize,
        screenRect: screen
    )
    #expect(bottom.minY == screen.minY)
    #expect(bottom.maxX == 498)
}

// A window taller than the screen stays inside it from its bottom edge, as the horizontal window does
@Test func testVerticalCandidateWindowFrameTallerThanTheScreenStartsAtItsBottomEdge() async throws {
    let frame = WindowPositioning.verticalCandidateWindowFrame(
        anchorRect: column(x: 500, top: 600),
        size: .init(width: 120, height: 1000),
        screenRect: screen
    )
    #expect(frame.minY == screen.minY)
    #expect(frame.maxX == 498)
}

// Room on neither side of the column (a window wider than the screen): it keeps its left edge on the screen
@Test func testVerticalCandidateWindowFrameWiderThanTheScreenStartsAtItsLeftEdge() async throws {
    let frame = WindowPositioning.verticalCandidateWindowFrame(
        anchorRect: column(x: 500, top: 600),
        size: .init(width: 1200, height: 200),
        screenRect: screen
    )
    #expect(frame.minX == screen.minX)
}

// On a secondary display left of the main one (negative origin.x), the placement is the same as on the main one
@Test func testVerticalCandidateWindowFrameOnSecondaryScreenWithNegativeOrigin() async throws {
    let secondary = WindowPositioning.Rect(origin: .init(x: -1920, y: 0), size: .init(width: 1920, height: 1080))
    let frame = WindowPositioning.verticalCandidateWindowFrame(
        anchorRect: column(x: -1000, top: 700),
        size: windowSize,
        screenRect: secondary,
        gap: 2
    )
    #expect(frame.origin == .init(x: -1122, y: 501))
}

// The prediction window goes left of a vertical candidate window, tops level
@Test func testFrameLeftOfAnchorIsLeftWithTopsLevel() async throws {
    let anchor = WindowPositioning.Rect(origin: .init(x: 500, y: 300), size: .init(width: 150, height: 250))
    let frame = WindowPositioning.frameLeftOfAnchor(
        currentFrame: .init(origin: .zeroForTests, size: .init(width: 80, height: 120)),
        anchorFrame: anchor,
        screenRect: screen,
        gap: 8
    )
    #expect(frame == .init(origin: .init(x: 412, y: 430), size: .init(width: 80, height: 120)))
    #expect(frame.maxY == anchor.maxY)
}

// At the screen's left edge it is clamped into the screen (over the anchor, as frameRightOfAnchor does at the right)
@Test func testFrameLeftOfAnchorClampsToTheScreen() async throws {
    let anchor = WindowPositioning.Rect(origin: .init(x: 30, y: 700), size: .init(width: 150, height: 90))
    let frame = WindowPositioning.frameLeftOfAnchor(
        currentFrame: .init(origin: .zeroForTests, size: .init(width: 80, height: 120)),
        anchorFrame: anchor,
        screenRect: screen,
        gap: 8
    )
    #expect(frame.minX == screen.minX)
    #expect(frame.minY == screen.minY + 670)
    #expect(frame.maxY <= screen.maxY)
}

private extension WindowPositioning.Point {
    static var zeroForTests: Self {
        .init(x: 0, y: 0)
    }
}
