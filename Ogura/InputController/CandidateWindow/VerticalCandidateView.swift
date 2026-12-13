import Cocoa
import Core
import CoreText

/// The sizes of the candidate windows in vertical text. The look (font, colors, corners, the selection's shape and
/// the separators) is the horizontal window's, `CandidateWindowStyle`; the column's width is its row height
enum VerticalCandidateWindowStyle {
    static let metrics = VerticalCandidateLayout.Metrics(
        columnWidth: Double(CandidateWindowStyle.rowHeight),
        sidePadding: 4,
        // The first glyph's ink about 15 points below the window's top: the text's frame starts a little higher
        topInset: 14,
        bottomInset: 14,
        labelHeight: 10,
        labelGap: 1,
        selectionWidth: Double(CandidateWindowStyle.selectionThickness),
        selectionInset: 3,
        separatorWidth: Double(CandidateWindowStyle.separatorWidth),
        separatorInset: 5,
        scrollIndicatorHeight: 12,
        scrollIndicatorThickness: Double(CandidateWindowStyle.scrollIndicatorThickness),
        scrollIndicatorSideInset: 10,
        minimumHeight: Double(CandidateWindowStyle.minimumWidth)
    )

    /// The tallest a window may be on a screen: half of its usable height. Longer candidates are cut short
    static func maximumHeight(on screen: NSScreen) -> Double {
        Double(floor(screen.visibleFrame.height / 2))
    }
}

/// One column of the vertical candidate window
struct VerticalCandidateEntry {
    enum Label {
        /// The number the number keys choose the candidate with
        case number(String)
        /// A symbol (the prediction window's mark), drawn upright
        case symbol(NSImage)
    }

    var text: String
    var label: Label?
    var isSelected: Bool
}

/// Vertical text with Core Text: a frame that progresses right to left with vertical glyph forms, so that kana and
/// kanji stand upright, Latin letters and digits lie on their side, and punctuation takes its vertical forms
/// (、。ー「」), as in the vertical text of TextEdit and Word
enum VerticalCandidateText {
    /// The system font's Japanese face (the face the horizontal window's kana and kanji come from), for the whole text.
    /// The system font itself has no vertical metrics: its columns come out about twice as wide
    static let font: CTFont = CTFontCreateForString(
        CandidateWindowStyle.font as CTFont,
        "あ" as CFString,
        CFRange(location: 0, length: 1)
    )

    private static let frameAttributes = [
        kCTFrameProgressionAttributeName: NSNumber(value: CTFrameProgression.rightToLeft.rawValue)
    ] as CFDictionary

    /// Room enough for any one line across the column: the line is centered on the column after it is laid out
    private static let lineRoom: CGFloat = 200

    static func attributedString(_ text: String, color: NSColor) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        return NSAttributedString(
            string: text,
            attributes: [
                .font: Self.font,
                .verticalGlyphForm: true,
                .foregroundColor: color,
                .paragraphStyle: paragraph
            ]
        )
    }

    /// The text's length along the column, in whole points
    static func extent(of text: String) -> CGFloat {
        let framesetter = CTFramesetterCreateWithAttributedString(Self.attributedString(text, color: CandidateWindowStyle.textColor))
        let size = CTFramesetterSuggestFrameSizeWithConstraints(
            framesetter,
            CFRange(location: 0, length: 0),
            Self.frameAttributes,
            CGSize(width: Self.lineRoom, height: 100_000),
            nil
        )
        return ceil(size.height)
    }

    /// Draws `text` top to bottom from the top of `rect` (in the coordinates of `context`, y going up), centered on
    /// the rectangle's middle across, cut short with an ellipsis when it is longer than the rectangle
    static func draw(_ text: String, color: NSColor, in rect: CGRect, context: CGContext) {
        let framesetter = CTFramesetterCreateWithAttributedString(Self.attributedString(text, color: color))
        let pathRect = CGRect(x: rect.midX - Self.lineRoom / 2, y: rect.minY, width: Self.lineRoom, height: rect.height)
        let frame = CTFramesetterCreateFrame(
            framesetter,
            CFRange(location: 0, length: 0),
            CGPath(rect: pathRect, transform: nil),
            Self.frameAttributes
        )
        guard let line = (CTFrameGetLines(frame) as? [CTLine])?.first else {
            return
        }
        var origin = CGPoint.zero
        CTFrameGetLineOrigins(frame, CFRange(location: 0, length: 1), &origin)
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        _ = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        // The column's line is the horizontal line turned clockwise: its ascent is right of the origin, its descent
        // left of it
        let center = pathRect.minX + origin.x + (ascent - descent) / 2
        context.saveGState()
        context.textMatrix = .identity
        context.translateBy(x: rect.midX - center, y: 0)
        CTFrameDraw(frame, context)
        context.restoreGState()
    }
}

/// Draws the candidates of a vertical candidate window as `VerticalCandidateLayout` places them, in the look of
/// `CandidateWindowStyle`: thin separators between the columns (none beside the selected one), the
/// selection as a fully rounded bar as tall as the column, the numbers small and upright at the top of the columns, and
/// a scroll indicator at the bottom when there are more candidates than columns. It takes no clicks, as the horizontal
/// window's table does not
final class VerticalCandidateView: NSView {
    private(set) var entries: [VerticalCandidateEntry] = []
    private(set) var layout: VerticalCandidateLayout?

    override var isFlipped: Bool {
        true
    }

    func update(entries: [VerticalCandidateEntry], layout: VerticalCandidateLayout) {
        self.entries = entries
        self.layout = layout
        self.needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}

    override func draw(_ dirtyRect: NSRect) {
        guard let layout = self.layout, let context = NSGraphicsContext.current?.cgContext else {
            return
        }
        // The background is the window's (`CandidateBackgroundView`), behind this view
        CandidateWindowStyle.separatorColor.setFill()
        for separator in layout.visibleSeparators(selected: self.entries.firstIndex(where: \.isSelected)) {
            separator.cgRect.fill()
        }
        for (entry, column) in zip(self.entries, layout.columns) {
            if entry.isSelected {
                CandidateWindowStyle.selectionColor.setFill()
                CandidateWindowStyle.capsule(column.selectionFrame.cgRect).fill()
            }
            if let label = entry.label, let labelFrame = column.labelFrame {
                self.drawLabel(label, selected: entry.isSelected, in: labelFrame.cgRect)
            }
            // Core Text draws with y going up: the column's text rectangle in the view turned over
            let textRect = column.textFrame.cgRect
            let flippedTextRect = CGRect(
                x: textRect.minX,
                y: self.bounds.height - textRect.maxY,
                width: textRect.width,
                height: textRect.height
            )
            context.saveGState()
            context.translateBy(x: 0, y: self.bounds.height)
            context.scaleBy(x: 1, y: -1)
            VerticalCandidateText.draw(
                entry.text,
                color: entry.isSelected ? CandidateWindowStyle.selectedTextColor : CandidateWindowStyle.textColor,
                in: flippedTextRect,
                context: context
            )
            context.restoreGState()
        }
        if let indicator = layout.scrollIndicator {
            CandidateWindowStyle.drawScrollIndicator(track: indicator.track.cgRect, thumb: indicator.thumb.cgRect)
        }
    }

    /// Draws the number (or the symbol) centered in `rect`: the digits' ink, from the baseline to the cap height, in
    /// the middle of it
    private func drawLabel(_ label: VerticalCandidateEntry.Label, selected: Bool, in rect: CGRect) {
        let color = selected ? CandidateWindowStyle.selectedNumberColor : CandidateWindowStyle.numberColor
        switch label {
        case .number(let number):
            let font = CandidateWindowStyle.numberFont
            let text = NSAttributedString(string: number, attributes: [.font: font, .foregroundColor: color])
            let size = text.size()
            // In this flipped view the line's top is its ascender: the baseline goes half the cap height below the
            // rectangle's middle
            text.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY + font.capHeight / 2 - font.ascender))
        case .symbol(let image):
            // A mark, not a number: in the text's color, as the horizontal window draws it before the text
            let color = selected ? CandidateWindowStyle.selectedTextColor : CandidateWindowStyle.annotationColor
            let tinted = image.withSymbolConfiguration(.init(paletteColors: [color])) ?? image
            let size = tinted.size
            let imageRect = CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
            tinted.draw(in: imageRect, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
    }
}
