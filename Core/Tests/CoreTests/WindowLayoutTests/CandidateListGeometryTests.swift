import Core
import Testing

// The thumb is as long as the shown part of the track and starts where the shown candidates start; nothing to scroll,
// no thumb
@Test func testCandidateListThumb() async throws {
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 0, shown: 9, total: 18) == .init(offset: 0, length: 90))
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 9, shown: 9, total: 18) == .init(offset: 90, length: 90))
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 3, shown: 9, total: 36) == .init(offset: 15, length: 45))
    // A first past the end is held so that the thumb ends at the track's end
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 30, shown: 9, total: 18) == .init(offset: 90, length: 90))
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: -2, shown: 9, total: 18) == .init(offset: 0, length: 90))
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 0, shown: 9, total: 9) == nil)
    #expect(CandidateListGeometry.thumb(trackLength: 180, first: 0, shown: 0, total: 0) == nil)
}

// A separator between each two neighbouring candidates, except beside the selected one
@Test func testCandidateListSeparators() async throws {
    let shown = (0..<5).map { CandidateListGeometry.showsSeparator(after: $0, count: 5, selected: nil) }
    #expect(shown == [true, true, true, true, false])
    let selectedSecond = (0..<5).map { CandidateListGeometry.showsSeparator(after: $0, count: 5, selected: 1) }
    #expect(selectedSecond == [false, false, true, true, false])
    let selectedFirst = (0..<5).map { CandidateListGeometry.showsSeparator(after: $0, count: 5, selected: 0) }
    #expect(selectedFirst == [false, true, true, true, false])
    #expect(!CandidateListGeometry.showsSeparator(after: -1, count: 5, selected: nil))
    #expect(!CandidateListGeometry.showsSeparator(after: 0, count: 1, selected: nil))
}

// The horizontal window's indicator: a bar down the right edge, centered in its area, the thumb at the top for the
// first rows and at the bottom for the last; none when every row is shown
@Test func testCandidateListRowsScrollIndicator() async throws {
    let size = WindowPositioning.Size(width: 200, height: 256)
    let first = try #require(CandidateListGeometry.rowsScrollIndicator(
        windowSize: size, areaWidth: 12, thickness: 6, endInset: 8, first: 0, shown: 9, total: 18
    ))
    #expect(first.track == .init(origin: .init(x: 191, y: 8), size: .init(width: 6, height: 240)))
    #expect(first.thumb == .init(origin: .init(x: 191, y: 8), size: .init(width: 6, height: 120)))
    let last = try #require(CandidateListGeometry.rowsScrollIndicator(
        windowSize: size, areaWidth: 12, thickness: 6, endInset: 8, first: 9, shown: 9, total: 18
    ))
    #expect(last.thumb.maxY == last.track.maxY)
    #expect(CandidateListGeometry.rowsScrollIndicator(
        windowSize: size, areaWidth: 12, thickness: 6, endInset: 8, first: 0, shown: 9, total: 9
    ) == nil)
}
