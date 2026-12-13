import Core
import Testing

// The app's sizes (VerticalCandidateWindowStyle), with no minimum height unless a test sets one
private var metrics: VerticalCandidateLayout.Metrics {
    VerticalCandidateLayout.Metrics(
        columnWidth: 28,
        sidePadding: 4,
        topInset: 14,
        bottomInset: 14,
        labelHeight: 10,
        labelGap: 1,
        selectionWidth: 24,
        selectionInset: 3,
        separatorWidth: 1,
        separatorInset: 5,
        scrollIndicatorHeight: 12,
        scrollIndicatorThickness: 6,
        scrollIndicatorSideInset: 10,
        minimumHeight: 0
    )
}

// The first candidate is the rightmost column and the list runs right to left, with no gaps between the columns
@Test func testVerticalCandidateLayoutColumnsRunRightToLeft() async throws {
    let layout = VerticalCandidateLayout(textExtents: [80, 120, 64], showsLabels: false, metrics: metrics, maximumHeight: 500)
    let xs = layout.columns.map(\.frame.minX)
    #expect(xs == [60, 32, 4])
    #expect(layout.columns[0].frame.maxX == layout.size.width - metrics.sidePadding)
    #expect(layout.columns[2].frame.minX == metrics.sidePadding)
    #expect(layout.columns.allSatisfy { $0.frame.width == metrics.columnWidth })
}

// Width: the columns and the padding on both sides. Height: the longest text with the insets above and below it
@Test func testVerticalCandidateLayoutSizeFitsTheLongestText() async throws {
    let layout = VerticalCandidateLayout(textExtents: [80, 120, 64], showsLabels: false, metrics: metrics, maximumHeight: 500)
    let expected = WindowPositioning.Size(width: 92, height: 148)
    #expect(layout.size == expected)
    #expect(layout.columns.allSatisfy { $0.textFrame.minY == 14 && $0.textFrame.height == 120 })
    #expect(layout.columns.allSatisfy { $0.labelFrame == nil })
    #expect(layout.columns.allSatisfy { !$0.isTruncated })
    #expect(layout.scrollIndicator == nil)
}

// With numbers, each column has the numbers' area at its top and the text starts below it, after the gap
@Test func testVerticalCandidateLayoutNumbersGoAboveTheText() async throws {
    let layout = VerticalCandidateLayout(textExtents: [80, 120], showsLabels: true, metrics: metrics, maximumHeight: 500)
    #expect(layout.size.height == 159)
    for column in layout.columns {
        let label = try #require(column.labelFrame)
        #expect(label == .init(origin: .init(x: column.frame.minX, y: 14), size: .init(width: 28, height: 10)))
        #expect(column.textFrame.minY == label.maxY + 1)
        #expect(column.textFrame.minX == column.frame.minX)
    }
    #expect(layout.columns.allSatisfy { $0.frame.minY == 0 && $0.frame.height == layout.size.height })
}

// The numbers follow the caller's rule only: the same texts without them have no numbers' area, and the text starts
// at the top inset
@Test func testVerticalCandidateLayoutNumbersShownOnlyWhenAsked() async throws {
    let with = VerticalCandidateLayout(textExtents: [80, 120], showsLabels: true, metrics: metrics, maximumHeight: 500)
    let without = VerticalCandidateLayout(textExtents: [80, 120], showsLabels: false, metrics: metrics, maximumHeight: 500)
    #expect(with.columns.allSatisfy { $0.labelFrame != nil })
    #expect(without.columns.allSatisfy { $0.labelFrame == nil && $0.textFrame.minY == 14 })
    #expect(with.size.height - without.size.height == 11)
    #expect(with.size.width == without.size.width)
}

// The selection is a bar 24 wide centered on its column, from just below the window's top to just above the columns'
// bottom: the whole column's height, numbers included, not only the text
@Test func testVerticalCandidateLayoutSelectionSpansTheColumn() async throws {
    let layout = VerticalCandidateLayout(textExtents: [32, 120], showsLabels: true, metrics: metrics, maximumHeight: 500)
    for column in layout.columns {
        let selection = column.selectionFrame
        #expect(selection.width == 24)
        #expect(selection.minX + selection.width / 2 == column.frame.minX + column.frame.width / 2)
        #expect(selection.minY == 3)
        #expect(selection.maxY == column.frame.maxY - 3)
        let label = try #require(column.labelFrame)
        #expect(selection.minY < label.minY)
        #expect(selection.maxY > column.textFrame.minY + 120)
    }
    // Above a scroll indicator, the bar ends above the indicator's area
    let paged = VerticalCandidateLayout(
        textExtents: [32, 120],
        showsLabels: true,
        metrics: metrics,
        maximumHeight: 500,
        scroll: .init(first: 0, total: 5)
    )
    let indicator = try #require(paged.scrollIndicator)
    #expect(paged.columns.allSatisfy { $0.selectionFrame.maxY == $0.frame.maxY - 3 && $0.selectionFrame.maxY < indicator.track.minY })
}

// One separator between each two neighbouring columns, on the line between them; none beside the selected column
@Test func testVerticalCandidateLayoutSeparators() async throws {
    let layout = VerticalCandidateLayout(textExtents: [80, 120, 64, 48], showsLabels: false, metrics: metrics, maximumHeight: 500)
    #expect(layout.separators.count == layout.columns.count - 1)
    for separator in layout.separators {
        let line = layout.columns[separator.after].frame.minX
        #expect(line == layout.columns[separator.after + 1].frame.maxX)
        #expect(separator.frame.minX + separator.frame.width / 2 == line)
        #expect(separator.frame.width == 1)
        #expect(separator.frame.minY == 5)
        #expect(separator.frame.maxY == layout.size.height - 5)
    }
    #expect(layout.visibleSeparators(selected: nil).count == 3)
    #expect(layout.visibleSeparators(selected: 0) == [layout.separators[1].frame, layout.separators[2].frame])
    #expect(layout.visibleSeparators(selected: 1) == [layout.separators[2].frame])
    #expect(layout.visibleSeparators(selected: 3) == [layout.separators[0].frame, layout.separators[1].frame])

    let single = VerticalCandidateLayout(textExtents: [80], showsLabels: true, metrics: metrics, maximumHeight: 500)
    #expect(single.separators.isEmpty)
}

// A page of 9 and a page of 1: the width is the columns and the side padding; the height the longest text, the
// numbers' area and the insets (a page of 1 short candidate is held at the minimum height)
@Test func testVerticalCandidateLayoutPageSizes() async throws {
    var app = metrics
    app.minimumHeight = 96
    let nine = VerticalCandidateLayout(
        textExtents: [64, 64, 64, 64, 64, 80, 64, 64, 64],
        showsLabels: true,
        metrics: app,
        maximumHeight: 500
    )
    #expect(nine.size == .init(width: 260, height: 119))
    #expect(nine.separators.count == 8)
    let one = VerticalCandidateLayout(textExtents: [64], showsLabels: true, metrics: app, maximumHeight: 500)
    #expect(one.size == .init(width: 36, height: 103))
    let oneShort = VerticalCandidateLayout(textExtents: [32], showsLabels: false, metrics: app, maximumHeight: 500)
    #expect(oneShort.size == .init(width: 36, height: 96))
    #expect(oneShort.columns[0].textFrame.height == 68)
}

// The height is capped (from the screen): the text room shrinks and only the texts longer than it are cut short
@Test func testVerticalCandidateLayoutCapsTheHeightAndFlagsTruncation() async throws {
    let layout = VerticalCandidateLayout(textExtents: [80, 400, 170], showsLabels: true, metrics: metrics, maximumHeight: 200)
    #expect(layout.size.height == 200)
    let room = 161.0
    #expect(layout.columns.allSatisfy { $0.textFrame.height == room })
    #expect(layout.columns.map(\.isTruncated) == [false, true, true])
    // The cut column keeps its selection and separators to the capped height
    #expect(layout.columns[1].selectionFrame.maxY == 197)
    #expect(layout.separators.allSatisfy { $0.frame.maxY == 195 })
}

// A short list is never shorter than the minimum height
@Test func testVerticalCandidateLayoutKeepsTheMinimumHeight() async throws {
    var tall = metrics
    tall.minimumHeight = 96
    let layout = VerticalCandidateLayout(textExtents: [16], showsLabels: false, metrics: tall, maximumHeight: 500)
    #expect(layout.size.height == 96)
    #expect(layout.columns[0].textFrame.height == 68)
    #expect(!layout.columns[0].isTruncated)
}

// More candidates than columns: a scroll indicator across the bottom, its thumb at the right end for the first ones
// and at the left end for the last ones
@Test func testVerticalCandidateLayoutScrollIndicator() async throws {
    let extents = [Double](repeating: 48, count: 9)
    let first = VerticalCandidateLayout(
        textExtents: extents,
        showsLabels: true,
        metrics: metrics,
        maximumHeight: 500,
        scroll: .init(first: 0, total: 18)
    )
    #expect(first.size.height == 99)
    let indicator = try #require(first.scrollIndicator)
    #expect(indicator.track == .init(origin: .init(x: 10, y: 90), size: .init(width: 240, height: 6)))
    #expect(indicator.thumb.width == indicator.track.width / 2)
    #expect(indicator.thumb.maxX == indicator.track.maxX)
    #expect(indicator.thumb.height == indicator.track.height)
    // The columns end where the indicator's area begins
    #expect(first.columns.allSatisfy { $0.frame.maxY == 87 })

    let last = VerticalCandidateLayout(
        textExtents: extents,
        showsLabels: true,
        metrics: metrics,
        maximumHeight: 500,
        scroll: .init(first: 9, total: 18)
    )
    let lastIndicator = try #require(last.scrollIndicator)
    #expect(lastIndicator.thumb.minX == lastIndicator.track.minX)

    let all = VerticalCandidateLayout(
        textExtents: extents,
        showsLabels: true,
        metrics: metrics,
        maximumHeight: 500,
        scroll: .init(first: 0, total: 9)
    )
    #expect(all.scrollIndicator == nil)
    #expect(all.size.height == 87)
}

// No candidates: an empty window of the paddings only (the app does not show it)
@Test func testVerticalCandidateLayoutWithNoCandidates() async throws {
    let layout = VerticalCandidateLayout(textExtents: [], showsLabels: false, metrics: metrics, maximumHeight: 500)
    #expect(layout.columns.isEmpty)
    #expect(layout.separators.isEmpty)
    #expect(layout.size.width == 8)
}
