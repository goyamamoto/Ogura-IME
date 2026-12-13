public enum WindowPositioning {
    public struct Point: Equatable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Size: Equatable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    public struct Rect: Equatable {
        public var origin: Point
        public var size: Size

        public init(origin: Point, size: Size) {
            self.origin = origin
            self.size = size
        }

        public var minX: Double {
            origin.x
        }
        public var minY: Double {
            origin.y
        }
        public var maxX: Double {
            origin.x + size.width
        }
        public var maxY: Double {
            origin.y + size.height
        }
        public var width: Double {
            size.width
        }
        public var height: Double {
            size.height
        }
    }

    /// The frame of a candidate window for the text on `lineRect` (a line of the client's text, in screen coordinates
    /// with y going up): right below the line, or right above it when the screen has no room below, and moved left by
    /// `textOffset` so that the candidates start where the text they are for starts, as Mozc and the system's input
    /// methods place theirs. A line with no height (a client that reports only a point) is taken as `lineHeight` tall.
    public static func candidateWindowFrame(
        lineRect: Rect,
        textOffset: Double,
        size: Size,
        screenRect: Rect,
        gap: Double = 2,
        lineHeight: Double = 16
    ) -> Rect {
        let lineTop = lineRect.height > 0 ? lineRect.maxY : lineRect.minY + lineHeight
        var frame = Rect(origin: Point(x: lineRect.minX - textOffset, y: lineRect.minY - gap - size.height), size: size)
        if frame.minY < screenRect.minY {
            frame.origin.y = lineTop + gap
        }

        // Horizontal clamping. First fit the right edge inside screenRect.
        // If the window cannot fit (for example, it is wider than screenRect), align it to minX in the end.
        if frame.maxX > screenRect.maxX {
            frame.origin.x = screenRect.maxX - frame.width
        }
        if frame.minX < screenRect.minX {
            frame.origin.x = screenRect.minX
        }

        // Vertical clamping. First fit the top edge (maxY) inside screenRect.
        // If the window cannot fit (for example, it is taller than screenRect), align it to minY in the end.
        if frame.maxY > screenRect.maxY {
            frame.origin.y = screenRect.maxY - frame.height
        }
        if frame.minY < screenRect.minY {
            frame.origin.y = screenRect.minY
        }
        return frame
    }

    public static func frameRightOfAnchor(
        currentFrame: Rect,
        anchorFrame: Rect,
        screenRect: Rect,
        gap: Double = 8
    ) -> Rect {
        var frame = currentFrame
        frame.origin.x = anchorFrame.maxX + gap
        frame.origin.y = anchorFrame.origin.y

        if frame.minX < screenRect.minX {
            frame.origin.x = screenRect.minX
        } else if frame.maxX > screenRect.maxX {
            frame.origin.x = screenRect.maxX - frame.width
        }

        if frame.minY < screenRect.minY {
            frame.origin.y = screenRect.minY
        } else if frame.maxY > screenRect.maxY {
            frame.origin.y = screenRect.maxY - frame.height
        }

        return frame
    }

    public static func promptWindowOrigin(
        cursorLocation: Point,
        windowSize: Size,
        screenRect: Rect,
        offsetX: Double = 10,
        belowOffset: Double = 20,
        aboveOffset: Double = 30,
        padding: Double = 20
    ) -> Point {
        var origin = cursorLocation
        origin.x += offsetX
        origin.y -= windowSize.height + belowOffset

        if origin.x + windowSize.width + padding > screenRect.maxX {
            origin.x = screenRect.maxX - windowSize.width - padding
        }

        if origin.x < screenRect.minX + padding {
            origin.x = screenRect.minX + padding
        }

        if origin.y < screenRect.minY + padding {
            origin.y = cursorLocation.y + aboveOffset
            if origin.y + windowSize.height + padding > screenRect.maxY {
                origin.y = screenRect.maxY - windowSize.height - padding
            }
        }

        if origin.y + windowSize.height + padding > screenRect.maxY {
            origin.y = screenRect.maxY - windowSize.height - padding
        }

        return origin
    }
}

extension WindowPositioning {
    /// The frame of a candidate window for vertical text, placed against `anchorRect` (screen coordinates, y going
    /// up), the text the candidates are for: the line rectangle the client reports with its attributes at the clause's
    /// start (`attributes(forCharacterIndex:lineHeightRectangle:)`). The window goes to the left of the anchor, its
    /// right edge `gap` from the anchor's left edge and its top level with the anchor's top, as the system's Japanese
    /// input method places its vertical window; when the screen has no room on the left, it goes to the right of the
    /// anchor. Then it is kept inside the screen: vertically first (top edge, then bottom edge, as
    /// `candidateWindowFrame` does), horizontally as a last resort.
    public static func verticalCandidateWindowFrame(
        anchorRect: Rect,
        size: Size,
        screenRect: Rect,
        gap: Double = 2
    ) -> Rect {
        var frame = Rect(
            origin: Point(x: anchorRect.minX - gap - size.width, y: anchorRect.maxY - size.height),
            size: size
        )
        if frame.minX < screenRect.minX {
            frame.origin.x = anchorRect.maxX + gap
        }

        // Vertical clamping. First fit the top edge inside screenRect.
        // If the window cannot fit (it is taller than screenRect), align it to minY in the end.
        if frame.maxY > screenRect.maxY {
            frame.origin.y = screenRect.maxY - frame.height
        }
        if frame.minY < screenRect.minY {
            frame.origin.y = screenRect.minY
        }

        // Horizontal clamping, for a window that fits on neither side of the column.
        if frame.maxX > screenRect.maxX {
            frame.origin.x = screenRect.maxX - frame.width
        }
        if frame.minX < screenRect.minX {
            frame.origin.x = screenRect.minX
        }
        return frame
    }

    /// The vertical counterpart of `frameRightOfAnchor`: a window placed left of `anchorFrame` with their tops level
    /// (vertical lists read from the top), then kept inside the screen. Used for the prediction window next to a
    /// vertical candidate window, which reads right to left.
    public static func frameLeftOfAnchor(
        currentFrame: Rect,
        anchorFrame: Rect,
        screenRect: Rect,
        gap: Double = 8
    ) -> Rect {
        var frame = currentFrame
        frame.origin.x = anchorFrame.minX - gap - frame.width
        frame.origin.y = anchorFrame.maxY - frame.height

        if frame.minX < screenRect.minX {
            frame.origin.x = screenRect.minX
        } else if frame.maxX > screenRect.maxX {
            frame.origin.x = screenRect.maxX - frame.width
        }

        if frame.maxY > screenRect.maxY {
            frame.origin.y = screenRect.maxY - frame.height
        } else if frame.minY < screenRect.minY {
            frame.origin.y = screenRect.minY
        }

        return frame
    }
}
