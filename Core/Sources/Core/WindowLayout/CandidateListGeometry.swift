/// Rules both candidate windows share, the horizontal list of rows and the vertical list of columns: where the scroll
/// indicator's thumb goes and which separators between neighbouring candidates are drawn
public enum CandidateListGeometry {
    /// The thumb's place along a scroll indicator's track, measured from the end where the list starts (the top of
    /// the horizontal window's track, the right end of the vertical window's)
    public struct Thumb: Equatable {
        /// From the track's start to the thumb's start
        public var offset: Double
        public var length: Double

        public init(offset: Double, length: Double) {
            self.offset = offset
            self.length = length
        }
    }

    /// The thumb for `shown` candidates from the `first` of `total`, on a track `trackLength` long; nil when every
    /// candidate is shown (there is nothing to scroll)
    public static func thumb(trackLength: Double, first: Int, shown: Int, total: Int) -> Thumb? {
        guard total > shown, total > 0, shown > 0 else {
            return nil
        }
        let first = min(max(first, 0), total - shown)
        return Thumb(
            offset: trackLength * Double(first) / Double(total),
            length: trackLength * Double(shown) / Double(total)
        )
    }

    /// Whether the separator between the candidate at `index` and the next one is drawn: there is a next one, and
    /// neither of the two is the selected candidate (the selection stands on its own, as in the system's input method)
    public static func showsSeparator(after index: Int, count: Int, selected: Int?) -> Bool {
        guard index >= 0, index + 1 < count else {
            return false
        }
        return selected != index && selected != index + 1
    }
}

extension CandidateListGeometry {
    /// A scroll indicator: its bar and the thumb on it, in the window's coordinates (origin at the top-left, y down)
    public struct Indicator: Equatable {
        public var track: WindowPositioning.Rect
        public var thumb: WindowPositioning.Rect

        public init(track: WindowPositioning.Rect, thumb: WindowPositioning.Rect) {
            self.track = track
            self.thumb = thumb
        }
    }

    /// The horizontal window's scroll indicator: a bar down the right edge, in an area `areaWidth` wide that the rows
    /// leave free, with the thumb for the `shown` rows from the `first` of `total`; nil when every row is shown
    /// - Parameters:
    ///   - windowSize: the whole window, the indicator's area included
    ///   - thickness: the bar's width, centered in the area
    ///   - endInset: from the window's top and bottom edges to the bar's ends
    public static func rowsScrollIndicator(
        windowSize: WindowPositioning.Size,
        areaWidth: Double,
        thickness: Double,
        endInset: Double,
        first: Int,
        shown: Int,
        total: Int
    ) -> Indicator? {
        let track = WindowPositioning.Rect(
            origin: .init(x: windowSize.width - areaWidth + (areaWidth - thickness) / 2, y: endInset),
            size: .init(width: thickness, height: max(windowSize.height - 2 * endInset, 0))
        )
        guard let thumb = Self.thumb(trackLength: track.height, first: first, shown: shown, total: total) else {
            return nil
        }
        return Indicator(
            track: track,
            thumb: .init(
                origin: .init(x: track.minX, y: track.minY + thumb.offset),
                size: .init(width: track.width, height: thumb.length)
            )
        )
    }
}
