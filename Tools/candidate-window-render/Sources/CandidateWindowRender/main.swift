import Cocoa
import Core
import KanaKanjiConverterModule

// Renders the candidate window and the prediction window offscreen, horizontal and vertical, into PNG files (at 2x).
// The windows are never shown, so they have no shadow: each picture puts the window on a plain backdrop (white, as a
// document's page, or dark), clipped to its rounded corners and outlined in the separator color.
//
// Usage: CandidateWindowRender <output folder>

// The system input method's lists for にほんごで (vertical) and にほんごの (horizontal), as on the screenshots the windows
// are compared with
let verticalTexts = ["日本語で", "日本語出", "日本語デ", "にほんごで", "2本後で", "二本後で", "日本後で", "2本語で", "日本語手"]
let horizontalTexts = ["にほんごの", "日本語の", "日本後の", "二本後の", "2本後の"]
let longText = "とても長い候補の文字列を縦にも横にも並べて、窓の大きさと切り方を確かめるための候補です。画面の高さの半分を超えるように、さらに続けて書いておきます"
let manyCandidateTexts = verticalTexts + ["二本", "にほん", "ニホン", "ﾆﾎﾝ", "日本", "二本語", "2本"]
let predictionTexts = ["日本語変換エンジン", "日本語入力", "日本語"]
/// Annotations as the converter gives them, for the horizontal window's annotation column
let annotations: [String: String] = ["にほんごの": "ひらがな", "2本後の": "全角"]

func presentations(_ texts: [String], annotated: Bool = false) -> [CandidatePresentation] {
    texts.map {
        CandidatePresentation(
            candidate: Candidate(text: $0, value: 0, composingCount: .surfaceCount(0), lastMid: 0, data: []),
            displayContext: .init(annotationText: annotated ? annotations[$0] : nil)
        )
    }
}

enum RenderError: Error {
    case noScreen
    case noBitmap(String)
}

/// Shows the candidates in `controller`'s window for a line in the middle of the main screen and writes the window's
/// picture to `<folder>/<name>.png`
@MainActor
func render(
    _ controller: BaseCandidateViewController,
    texts: [String],
    annotated: Bool = false,
    selection: Int?,
    vertical: Bool,
    dark: Bool,
    name: String,
    into folder: URL
) throws {
    guard let screen = NSScreen.main?.visibleFrame else {
        throw RenderError.noScreen
    }
    let window = NSWindow(contentViewController: controller)
    window.styleMask = [.borderless]
    let appearance = NSAppearance(named: dark ? .darkAqua : .aqua)!
    window.appearance = appearance
    // A horizontal client reports a narrow, tall line; a vertical one a wide, flat line at the composition's top
    let line = vertical
        ? CGRect(x: screen.midX.rounded(), y: (screen.midY + 150).rounded(), width: 20, height: 1)
        : CGRect(x: screen.midX.rounded(), y: screen.midY.rounded(), width: 1, height: 20)
    controller.updateCandidatePresentations(presentations(texts, annotated: annotated), selectionIndex: selection, lineRect: line, isVertical: vertical)
    window.layoutIfNeeded()

    guard let content = window.contentView else {
        throw RenderError.noBitmap(name)
    }
    let scale: CGFloat = 2
    let margin: CGFloat = 16
    let size = CGSize(width: content.bounds.width + 2 * margin, height: content.bounds.height + 2 * margin)
    guard let output = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size.width * scale),
        pixelsHigh: Int(size.height * scale),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ), let windowPicture = content.bitmapImageRepForCachingDisplay(in: content.bounds) else {
        throw RenderError.noBitmap(name)
    }
    output.size = size
    appearance.performAsCurrentDrawingAppearance {
        content.cacheDisplay(in: content.bounds, to: windowPicture)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        (dark ? NSColor(white: 0.12, alpha: 1) : NSColor.white).setFill()
        CGRect(origin: .zero, size: size).fill()
        let windowRect = CGRect(x: margin, y: margin, width: content.bounds.width, height: content.bounds.height)
        let outline = NSBezierPath(roundedRect: windowRect, xRadius: CandidateWindowStyle.cornerRadius, yRadius: CandidateWindowStyle.cornerRadius)
        CandidateWindowStyle.backgroundColor.setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()
        outline.addClip()
        windowPicture.draw(in: windowRect)
        NSGraphicsContext.restoreGraphicsState()
    }
    guard let png = output.representation(using: .png, properties: [:]) else {
        throw RenderError.noBitmap(name)
    }
    try png.write(to: folder.appendingPathComponent("\(name).png"))
    let frame = window.frame
    print("\(name).png: window \(Int(frame.width))×\(Int(frame.height)) at (\(Int(frame.minX)), \(Int(frame.minY))) for the line at (\(Int(line.minX)), \(Int(line.minY))) \(Int(line.width))×\(Int(line.height))")
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    print("Usage: CandidateWindowRender <output folder>")
    exit(2)
}
let folder = URL(fileURLWithPath: arguments[1], isDirectory: true)

do {
    try MainActor.assumeIsolated {
        _ = NSApplication.shared
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for vertical in [false, true] {
            let orientation = vertical ? "vertical" : "horizontal"
            let texts = vertical ? verticalTexts : horizontalTexts
            // The selection on 日本語で (the first) in vertical text, on 日本語の (the second) in horizontal text
            let selection = vertical ? 0 : 1
            for dark in [false, true] {
                let look = dark ? "-dark" : ""
                for numbers in [true, false] {
                    let controller = CandidatesViewController()
                    controller.showCandidateIndex = numbers
                    try render(
                        controller,
                        texts: texts,
                        selection: selection,
                        vertical: vertical,
                        dark: dark,
                        name: "candidates-\(orientation)-\(numbers ? "numbers" : "no-numbers")\(look)",
                        into: folder
                    )
                }
            }
            // One candidate only
            let single = CandidatesViewController()
            single.showCandidateIndex = true
            try render(single, texts: [texts[1]], selection: 0, vertical: vertical, dark: false, name: "candidates-\(orientation)-single", into: folder)
            // A long candidate (cut short at half the screen's height in vertical text)
            let long = CandidatesViewController()
            long.showCandidateIndex = true
            try render(long, texts: Array(texts.prefix(3)) + [longText], selection: 1, vertical: vertical, dark: false, name: "candidates-\(orientation)-long", into: folder)
            // More candidates than a page: the second page, with the selection on its second candidate
            for dark in [false, true] {
                let paged = CandidatesViewController()
                paged.showCandidateIndex = true
                try render(
                    paged,
                    texts: manyCandidateTexts,
                    selection: 10,
                    vertical: vertical,
                    dark: dark,
                    name: "candidates-\(orientation)-page2\(dark ? "-dark" : "")",
                    into: folder
                )
            }
            try render(
                PredictionCandidatesViewController(),
                texts: predictionTexts,
                selection: nil,
                vertical: vertical,
                dark: false,
                name: "prediction-\(orientation)",
                into: folder
            )
        }
        // The horizontal window's annotation column
        let annotated = CandidatesViewController()
        annotated.showCandidateIndex = true
        try render(annotated, texts: horizontalTexts, annotated: true, selection: 0, vertical: false, dark: false, name: "candidates-horizontal-annotations", into: folder)
    }
} catch {
    print("failed: \(error)")
    exit(1)
}
