/// The layout of a candidate window for vertical text: each candidate is a column read top to bottom, and the columns
/// run right to left, the first candidate rightmost, as the system's Japanese input method shows them in vertical
/// text. Thin separators stand between neighbouring columns, the selection is a rounded bar as tall as the column, and
/// the numbers (when shown) sit small above the text.
///
/// Coordinates are the window's, with the origin at its top-left corner and y going down. The app measures each
/// candidate's text along the column (`textExtents`, with the font it draws with) and draws in the frames given here.
public struct VerticalCandidateLayout: Equatable {
    public struct Metrics: Equatable {
        /// The width of a column: the distance from one column to the next
        public var columnWidth: Double
        /// Right of the first column and left of the last
        public var sidePadding: Double
        /// From the window's top edge to the first thing in a column (the number, or the text when there is none)
        public var topInset: Double
        /// From the end of the longest text to the bottom of the columns (the window's bottom edge, or the top of the
        /// scroll indicator's area)
        public var bottomInset: Double
        /// The numbers' area above the text, when numbers are shown
        public var labelHeight: Double
        /// Between the numbers' area and the text, when numbers are shown
        public var labelGap: Double
        /// The selection's width across the column (centered on it); its ends are fully rounded
        public var selectionWidth: Double
        /// From the columns' top and bottom to the selection's ends
        public var selectionInset: Double
        /// The separators' thickness, centered on the line between two columns
        public var separatorWidth: Double
        /// From the columns' top and bottom to the separators' ends
        public var separatorInset: Double
        /// The height of the scroll indicator's area at the bottom, when there are more candidates than columns
        public var scrollIndicatorHeight: Double
        /// The scroll indicator's bar, centered in its area
        public var scrollIndicatorThickness: Double
        /// From the window's left and right edges to the scroll indicator's ends
        public var scrollIndicatorSideInset: Double
        /// The window is never shorter than this
        public var minimumHeight: Double

        public init(
            columnWidth: Double,
            sidePadding: Double,
            topInset: Double,
            bottomInset: Double,
            labelHeight: Double,
            labelGap: Double,
            selectionWidth: Double,
            selectionInset: Double,
            separatorWidth: Double,
            separatorInset: Double,
            scrollIndicatorHeight: Double,
            scrollIndicatorThickness: Double,
            scrollIndicatorSideInset: Double,
            minimumHeight: Double
        ) {
            self.columnWidth = columnWidth
            self.sidePadding = sidePadding
            self.topInset = topInset
            self.bottomInset = bottomInset
            self.labelHeight = labelHeight
            self.labelGap = labelGap
            self.selectionWidth = selectionWidth
            self.selectionInset = selectionInset
            self.separatorWidth = separatorWidth
            self.separatorInset = separatorInset
            self.scrollIndicatorHeight = scrollIndicatorHeight
            self.scrollIndicatorThickness = scrollIndicatorThickness
            self.scrollIndicatorSideInset = scrollIndicatorSideInset
            self.minimumHeight = minimumHeight
        }
    }

    public struct Column: Equatable {
        /// The whole column, from the window's top to the scroll indicator's area (or the bottom)
        public var frame: WindowPositioning.Rect
        /// The selection's bar when this column is selected: centered across the column and as tall as it, less the
        /// insets at its ends
        public var selectionFrame: WindowPositioning.Rect
        /// Where the number goes, when numbers are shown
        public var labelFrame: WindowPositioning.Rect?
        /// Where the text goes: as long as the room in the window, the same for every column
        public var textFrame: WindowPositioning.Rect
        /// The text is longer than the room in the window and is cut short with an ellipsis
        public var isTruncated: Bool
    }

    /// A separator on the line between the column `after` and the next one (left of it)
    public struct Separator: Equatable {
        public var frame: WindowPositioning.Rect
        public var after: Int
    }

    /// Where the scroll indicator is: its bar across the bottom of the window and the thumb for the columns shown.
    /// The list runs right to left, so the first candidates put the thumb at the right end
    public struct ScrollIndicator: Equatable {
        public var track: WindowPositioning.Rect
        public var thumb: WindowPositioning.Rect
    }

    /// The list shown, as a part of all the candidates
    public struct Scroll: Equatable {
        /// The index of the first column's candidate among all the candidates
        public var first: Int
        /// The number of all the candidates
        public var total: Int

        public init(first: Int, total: Int) {
            self.first = first
            self.total = total
        }
    }

    public var size: WindowPositioning.Size
    /// The columns in the order of `textExtents` (the first is rightmost)
    public var columns: [Column]
    /// One between each two neighbouring columns, right to left
    public var separators: [Separator]
    /// Present when not every candidate has a column
    public var scrollIndicator: ScrollIndicator?

    /// - Parameters:
    ///   - textExtents: each shown candidate's text length along the column, in the order of the list
    ///   - showsLabels: whether the columns have the numbers' area above the text
    ///   - metrics: the sizes of the parts
    ///   - maximumHeight: the window is never taller than this (from the screen): longer texts are cut short
    ///   - scroll: where the shown candidates are among all of them; nil when all are shown
    public init(
        textExtents: [Double],
        showsLabels: Bool,
        metrics: Metrics,
        maximumHeight: Double,
        scroll: Scroll? = nil
    ) {
        let count = textExtents.count
        let labelArea = showsLabels ? metrics.labelHeight + metrics.labelGap : 0
        let hasMore = scroll.map { $0.total > count } ?? false
        let indicatorHeight = hasMore ? metrics.scrollIndicatorHeight : 0
        let fixedHeight = metrics.topInset + labelArea + metrics.bottomInset + indicatorHeight
        let longest = textExtents.max() ?? 0
        let height = min(max(fixedHeight + longest, metrics.minimumHeight), max(maximumHeight, fixedHeight))
        let textRoom = height - fixedHeight
        let width = 2 * metrics.sidePadding + Double(count) * metrics.columnWidth
        self.size = .init(width: width, height: height)

        let columnHeight = height - indicatorHeight
        self.columns = textExtents.enumerated().map { index, extent in
            let x = width - metrics.sidePadding - Double(index + 1) * metrics.columnWidth
            let labelFrame: WindowPositioning.Rect? = showsLabels
                ? .init(origin: .init(x: x, y: metrics.topInset), size: .init(width: metrics.columnWidth, height: metrics.labelHeight))
                : nil
            return Column(
                frame: .init(origin: .init(x: x, y: 0), size: .init(width: metrics.columnWidth, height: columnHeight)),
                selectionFrame: .init(
                    origin: .init(x: x + (metrics.columnWidth - metrics.selectionWidth) / 2, y: metrics.selectionInset),
                    size: .init(width: metrics.selectionWidth, height: columnHeight - 2 * metrics.selectionInset)
                ),
                labelFrame: labelFrame,
                textFrame: .init(
                    origin: .init(x: x, y: metrics.topInset + labelArea),
                    size: .init(width: metrics.columnWidth, height: textRoom)
                ),
                isTruncated: extent > textRoom
            )
        }
        // The line between a column and the next is the column's left edge
        self.separators = self.columns.dropLast().enumerated().map { index, column in
            Separator(
                frame: .init(
                    origin: .init(x: column.frame.minX - metrics.separatorWidth / 2, y: metrics.separatorInset),
                    size: .init(width: metrics.separatorWidth, height: columnHeight - 2 * metrics.separatorInset)
                ),
                after: index
            )
        }

        if hasMore, let scroll {
            let track = WindowPositioning.Rect(
                origin: .init(
                    x: metrics.scrollIndicatorSideInset,
                    y: columnHeight + (indicatorHeight - metrics.scrollIndicatorThickness) / 2
                ),
                size: .init(width: width - 2 * metrics.scrollIndicatorSideInset, height: metrics.scrollIndicatorThickness)
            )
            if let thumb = CandidateListGeometry.thumb(trackLength: track.width, first: scroll.first, shown: count, total: scroll.total) {
                self.scrollIndicator = ScrollIndicator(
                    track: track,
                    thumb: .init(
                        origin: .init(x: track.maxX - thumb.offset - thumb.length, y: track.minY),
                        size: .init(width: thumb.length, height: track.height)
                    )
                )
            } else {
                self.scrollIndicator = nil
            }
        } else {
            self.scrollIndicator = nil
        }
    }

    /// The separators to draw while the candidate at `selected` (an index into `columns`) is selected: none touches
    /// the selected column
    public func visibleSeparators(selected: Int?) -> [WindowPositioning.Rect] {
        self.separators
            .filter { CandidateListGeometry.showsSeparator(after: $0.after, count: self.columns.count, selected: selected) }
            .map(\.frame)
    }
}
