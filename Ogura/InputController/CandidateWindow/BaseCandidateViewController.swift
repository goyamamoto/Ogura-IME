import Cocoa
import Core
import KanaKanjiConverterModule

/// The look of the candidate windows, horizontal and vertical, after the system's Japanese input method: a light
/// background, thin separators between the candidates, the selected candidate as a fully rounded bar in the accent
/// color, and the numbers small and light. Both windows read their font, colors, corners, selection and separators
/// from here; the sizes below the shared part are the horizontal window's rows (the vertical window's columns are in
/// `VerticalCandidateWindowStyle`, made from these). The colors are the system's semantic colors, or made from light and
/// dark values, so that the windows follow the appearance
enum CandidateWindowStyle {
    // MARK: Shared by both windows

    static let font = NSFont.systemFont(ofSize: 16)
    static let numberFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular)
    static let annotationFont = NSFont.systemFont(ofSize: 11)

    static let textColor = NSColor.labelColor
    static let selectedTextColor = NSColor.alternateSelectedControlTextColor
    static let numberColor = NSColor.tertiaryLabelColor
    static let selectedNumberColor = NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.7)
    static let annotationColor = NSColor.secondaryLabelColor
    static let selectedAnnotationColor = NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.85)

    /// Close to white in the light appearance, a dark gray in the dark one: the control background (white, or the
    /// dark appearance's near black) a little toward the text color
    static let backgroundColor = NSColor(name: "OguraCandidateBackground") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.17, alpha: 1)
            : NSColor(white: 0.973, alpha: 1)
    }
    static let cornerRadius: CGFloat = 12

    static let selectionColor = NSColor.selectedContentBackgroundColor
    /// The selected bar's thickness across the rows (its height) or the columns (its width); its ends are fully rounded
    static let selectionThickness: CGFloat = 24

    /// Lighter than the system's separator color, as the system's input method draws them
    static let separatorColor = NSColor(name: "OguraCandidateSeparator") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.08)
            : NSColor(white: 0, alpha: 0.045)
    }
    static let separatorWidth: CGFloat = 1

    static let scrollTrackColor = NSColor(name: "OguraCandidateScrollTrack") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.08)
            : NSColor(white: 0, alpha: 0.05)
    }
    static let scrollThumbColor = NSColor(name: "OguraCandidateScrollThumb") { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 1, alpha: 0.38)
            : NSColor(white: 0, alpha: 0.38)
    }
    /// The scroll indicator's bar, across its length
    static let scrollIndicatorThickness: CGFloat = 6

    /// A bar with fully rounded ends, as the selection and the scroll indicator are drawn
    static func capsule(_ rect: CGRect) -> NSBezierPath {
        let radius = min(rect.width, rect.height) / 2
        return NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)
    }

    /// Draws a scroll indicator's bar and thumb
    static func drawScrollIndicator(track: CGRect, thumb: CGRect) {
        Self.scrollTrackColor.setFill()
        Self.capsule(track).fill()
        Self.scrollThumbColor.setFill()
        Self.capsule(thumb).fill()
    }

    // MARK: The horizontal window's rows

    static let rowHeight: CGFloat = 28
    /// Above the first row and below the last
    static let verticalPadding: CGFloat = 2
    /// From the row's sides to the selection bar
    static let selectionInset: CGFloat = 4
    /// From the row's sides to the separator below it
    static let separatorSideInset: CGFloat = 8
    /// From the window's left edge to the first thing in a row (the number, or the text when there is none)
    static let leadingInset: CGFloat = 12
    /// The numbers' column, up to where the text starts
    static let numberColumnWidth: CGFloat = 14
    static let annotationGap: CGFloat = 16
    static let trailingInset: CGFloat = 12
    static let minimumWidth: CGFloat = 96
    /// The scroll indicator's area at the right, which the rows leave free when there are more rows than shown
    static let scrollIndicatorAreaWidth: CGFloat = 12
    /// From the window's top and bottom edges to the scroll indicator's ends
    static let scrollIndicatorEndInset: CGFloat = 8
}

/// The candidate windows' background, in place of a material: the system's input method shows its candidates on a
/// plain light background
final class CandidateBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        CandidateWindowStyle.backgroundColor.setFill()
        dirtyRect.fill()
    }
}

/// The horizontal window's scroll indicator, down its right edge; it takes no clicks
final class CandidateScrollIndicatorView: NSView {
    /// The bar and the thumb in this view's coordinates; nil draws nothing
    var indicator: (track: CGRect, thumb: CGRect)? {
        didSet {
            self.needsDisplay = true
        }
    }

    override var isFlipped: Bool {
        true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        if let indicator = self.indicator {
            CandidateWindowStyle.drawScrollIndicator(track: indicator.track, thumb: indicator.thumb)
        }
    }
}

class NonClickableTableView: NSTableView {
    override func rightMouseDown(with event: NSEvent) {}
    override func mouseDown(with event: NSEvent) {}
    override func otherMouseDown(with event: NSEvent) {}
}

/// Draws the selected row as the system's input method does, a fully rounded bar in the accent color, and the thin
/// separator below a row that neither it nor the next row is selected. The candidate window never becomes the key
/// window, so the row always takes itself as emphasized: otherwise the selection would be gray
class CandidateTableRowView: NSTableRowView {
    /// Whether the separator below this row is drawn (`CandidateListGeometry.showsSeparator`); the controller sets it
    var showsSeparator = false {
        didSet {
            if oldValue != self.showsSeparator {
                self.needsDisplay = true
            }
        }
    }

    override var isEmphasized: Bool {
        get { true }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard self.showsSeparator else {
            return
        }
        let width = CandidateWindowStyle.separatorWidth
        let inset = CandidateWindowStyle.separatorSideInset
        CandidateWindowStyle.separatorColor.setFill()
        CGRect(
            x: self.bounds.minX + inset,
            y: self.isFlipped ? self.bounds.maxY - width : self.bounds.minY,
            width: max(self.bounds.width - 2 * inset, 0),
            height: width
        ).fill()
    }

    override func drawSelection(in dirtyRect: NSRect) {
        let rect = self.bounds.insetBy(
            dx: CandidateWindowStyle.selectionInset,
            dy: (self.bounds.height - CandidateWindowStyle.selectionThickness) / 2
        )
        CandidateWindowStyle.selectionColor.setFill()
        CandidateWindowStyle.capsule(rect).fill()
    }
}

/// A label drawn without font smoothing, which thickens the strokes: the candidates' text in the weight the vertical
/// list's Core Text draws and the system's input method shows
final class CandidateLabelCell: NSTextFieldCell {
    override func drawInterior(withFrame cellFrame: NSRect, in controlView: NSView) {
        guard let context = NSGraphicsContext.current?.cgContext else {
            super.drawInterior(withFrame: cellFrame, in: controlView)
            return
        }
        context.saveGState()
        context.setShouldSmoothFonts(false)
        super.drawInterior(withFrame: cellFrame, in: controlView)
        context.restoreGState()
    }
}

final class CandidateLabel: NSTextField {
    override class var cellClass: AnyClass? {
        get { CandidateLabelCell.self }
        set {}
    }
}

class CandidateTableCellView: NSTableCellView {
    let numberTextField: NSTextField
    let candidateTextField: NSTextField
    let candidateAnnotationTextField: NSTextField
    private lazy var candidateTextFieldLeadingConstraint: NSLayoutConstraint = {
        self.candidateTextField.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: CandidateWindowStyle.leadingInset)
    }()
    private lazy var candidateTextFieldTrailingToAnnotationConstraint: NSLayoutConstraint = {
        self.candidateTextField.trailingAnchor.constraint(
            lessThanOrEqualTo: self.candidateAnnotationTextField.leadingAnchor,
            constant: -CandidateWindowStyle.annotationGap
        )
    }()
    private lazy var candidateTextFieldTrailingToContainerConstraint: NSLayoutConstraint = {
        self.candidateTextField.trailingAnchor.constraint(lessThanOrEqualTo: self.trailingAnchor, constant: -CandidateWindowStyle.trailingInset)
    }()
    private lazy var candidateAnnotationTextFieldTrailingConstraint: NSLayoutConstraint = {
        self.candidateAnnotationTextField.trailingAnchor.constraint(equalTo: self.trailingAnchor, constant: -CandidateWindowStyle.trailingInset)
    }()

    override init(frame frameRect: NSRect) {
        self.numberTextField = Self.makeLabel(font: CandidateWindowStyle.numberFont)
        self.candidateTextField = Self.makeLabel(font: CandidateWindowStyle.font)
        self.candidateTextField.lineBreakMode = .byTruncatingTail
        self.candidateAnnotationTextField = Self.makeLabel(font: CandidateWindowStyle.annotationFont)
        self.candidateAnnotationTextField.alignment = .right
        super.init(frame: frameRect)
        for field in [self.numberTextField, self.candidateTextField, self.candidateAnnotationTextField] {
            field.translatesAutoresizingMaskIntoConstraints = false
            self.addSubview(field)
        }

        NSLayoutConstraint.activate([
            self.numberTextField.leadingAnchor.constraint(equalTo: self.leadingAnchor, constant: CandidateWindowStyle.leadingInset),
            // The small digits centered on the text's line: on its baseline they would look dropped
            self.numberTextField.centerYAnchor.constraint(equalTo: self.candidateTextField.centerYAnchor),
            self.candidateTextFieldLeadingConstraint,
            self.candidateTextField.centerYAnchor.constraint(equalTo: self.centerYAnchor),
            self.candidateAnnotationTextField.firstBaselineAnchor.constraint(equalTo: self.candidateTextField.firstBaselineAnchor)
        ])
        self.candidateTextField.setContentHuggingPriority(.defaultLow, for: .horizontal)
        self.candidateTextField.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.candidateAnnotationTextField.setContentHuggingPriority(.required, for: .horizontal)
        self.candidateAnnotationTextField.setContentCompressionResistancePriority(.required, for: .horizontal)

        self.showNumberColumn(false)
        self.showCandidateAnnotationTextField(false)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func makeLabel(font: NSFont) -> NSTextField {
        let field = CandidateLabel(labelWithString: "")
        field.font = font
        field.isEditable = false
        field.isBordered = false
        field.drawsBackground = false
        field.backgroundColor = .clear
        return field
    }

    /// The text color of a row, selected or not, for the text, the numbers and the annotations
    func applyColors(selected: Bool) {
        self.candidateTextField.textColor = selected ? CandidateWindowStyle.selectedTextColor : CandidateWindowStyle.textColor
        self.numberTextField.textColor = selected ? CandidateWindowStyle.selectedNumberColor : CandidateWindowStyle.numberColor
        self.candidateAnnotationTextField.textColor = selected
            ? CandidateWindowStyle.selectedAnnotationColor
            : CandidateWindowStyle.annotationColor
    }

    /// Whether the rows have the numbers' column before the text (the text moves right to make room for it)
    func showNumberColumn(_ show: Bool) {
        self.numberTextField.isHidden = !show
        self.candidateTextFieldLeadingConstraint.constant = CandidateWindowStyle.leadingInset
            + (show ? CandidateWindowStyle.numberColumnWidth : 0)
    }

    func showCandidateAnnotationTextField(_ show: Bool) {
        self.candidateTextFieldTrailingToContainerConstraint.isActive = !show
        self.candidateTextFieldTrailingToAnnotationConstraint.isActive = show
        self.candidateAnnotationTextFieldTrailingConstraint.isActive = show
        self.candidateAnnotationTextField.isHidden = !show
    }
}

class BaseCandidateViewController: NSViewController {
    internal var candidates: [CandidatePresentation] = []
    internal var tableView: NSTableView!
    internal var currentSelectedRow: Int = -1
    /// The horizontal list (the table) and the vertical one: one of them is shown, by the orientation of the client's
    /// text at the last update
    private var scrollView: NSScrollView!
    private var verticalView: VerticalCandidateView!
    /// The horizontal list's scroll indicator, right of the rows
    private var scrollIndicatorView: CandidateScrollIndicatorView!
    /// The rows end this far left of the window's right edge: the scroll indicator's area when it is shown
    private var scrollViewTrailingConstraint: NSLayoutConstraint!
    /// Whether the last update laid the window out for vertical text. Read again at every update: nothing is kept
    /// from one field or activation to the next
    private(set) var isVertical = false
    /// The client's line the last update placed the window for
    private var lastLineRect: CGRect = .zero

    override func loadView() {
        // Parent view (works like a ZStack)
        let containerView = NSView()
        containerView.translatesAutoresizingMaskIntoConstraints = false

        // The background, behind both lists
        let materialView = CandidateBackgroundView()
        materialView.translatesAutoresizingMaskIntoConstraints = false

        // Scroll view (foreground)
        let scrollView = NSScrollView()
        self.scrollView = scrollView
        self.tableView = NonClickableTableView()
        self.tableView.style = .plain
        scrollView.documentView = self.tableView
        // The list's own indicator (`CandidateScrollIndicatorView`) shows where the rows are, in place of a scroller
        scrollView.hasVerticalScroller = false
        scrollView.drawsBackground = false
        scrollView.backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false

        // The vertical list, in place of the scroll view in vertical text
        let verticalView = VerticalCandidateView()
        verticalView.translatesAutoresizingMaskIntoConstraints = false
        verticalView.isHidden = true
        self.verticalView = verticalView

        let scrollIndicatorView = CandidateScrollIndicatorView()
        scrollIndicatorView.translatesAutoresizingMaskIntoConstraints = false
        self.scrollIndicatorView = scrollIndicatorView

        // Add subviews in stacking order (back to front)
        containerView.subviews = [materialView, scrollView, scrollIndicatorView, verticalView]
        self.scrollViewTrailingConstraint = scrollView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor)

        // Constraints
        NSLayoutConstraint.activate([
            materialView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            materialView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            materialView.topAnchor.constraint(equalTo: containerView.topAnchor),
            materialView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            scrollView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            self.scrollViewTrailingConstraint,
            scrollView.topAnchor.constraint(equalTo: containerView.topAnchor, constant: CandidateWindowStyle.verticalPadding),
            scrollView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor, constant: -CandidateWindowStyle.verticalPadding),

            scrollIndicatorView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            scrollIndicatorView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            scrollIndicatorView.topAnchor.constraint(equalTo: containerView.topAnchor),
            scrollIndicatorView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor),

            verticalView.leadingAnchor.constraint(equalTo: containerView.leadingAnchor),
            verticalView.trailingAnchor.constraint(equalTo: containerView.trailingAnchor),
            verticalView.topAnchor.constraint(equalTo: containerView.topAnchor),
            verticalView.bottomAnchor.constraint(equalTo: containerView.bottomAnchor)
        ])

        self.tableView.backgroundColor = .clear
        self.tableView.gridStyleMask = []
        self.tableView.intercellSpacing = .zero

        // Table view setup
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("CandidatesColumn"))
        self.tableView.headerView = nil
        self.tableView.addTableColumn(column)
        self.tableView.delegate = self
        self.tableView.dataSource = self
        self.tableView.selectionHighlightStyle = .regular
        self.tableView.rowHeight = CandidateWindowStyle.rowHeight

        self.view = containerView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        configureWindowForRoundedCorners()
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        configureWindowForRoundedCorners()
    }

    internal func configureWindowForRoundedCorners() {
        guard let window = self.view.window else {
            return
        }

        window.contentView?.wantsLayer = true
        window.contentView?.layer?.masksToBounds = true

        window.styleMask = [.borderless, .resizable]
        window.isMovable = true
        window.hasShadow = true
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden

        window.contentView?.layer?.cornerRadius = CandidateWindowStyle.cornerRadius
        window.backgroundColor = .clear
        window.isOpaque = false
    }

    /// Shows the candidates for the text on `lineRect` (the client's line at the text, in screen coordinates), as a
    /// vertical list when the client's text is vertical there. The same candidates, page, selection and numbers either way
    func updateCandidatePresentations(
        _ candidates: [CandidatePresentation],
        selectionIndex: Int?,
        lineRect: CGRect,
        isVertical: Bool = false
    ) {
        self.candidates = candidates
        self.currentSelectedRow = selectionIndex ?? -1
        self.isVertical = isVertical
        self.lastLineRect = lineRect
        self.scrollView.isHidden = isVertical
        self.scrollIndicatorView.isHidden = isVertical
        self.verticalView.isHidden = !isVertical
        self.tableView.reloadData()
        if !isVertical {
            self.resizeWindowToFitContent(lineRect: lineRect)
        }
        // A selection change caused by redrawing is not a user action, so do not report it.
        self.updateSelection(to: selectionIndex ?? -1, notifySelectionChange: false)
        if isVertical {
            // After the selection, which decides the page of candidates the columns show
            self.layoutVerticalWindow(lineRect: lineRect)
        }
    }

    internal func updateSelection(to row: Int, notifySelectionChange: Bool = true) {
        if row == -1 {
            return
        }
        self.tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        self.tableView.scrollRowToVisible(row)
        self.updateSelectionCallback(row, notifySelectionChange: notifySelectionChange)
        self.currentSelectedRow = row
        self.updateVisibleRows()
        if self.isVertical, notifySelectionChange {
            self.layoutVerticalWindow(lineRect: self.lastLineRect)
        }
    }

    internal func updateSelectionCallback(_ row: Int, notifySelectionChange: Bool) {}

    internal func updateVisibleRows() {
        let visibleRows = self.tableView.rows(in: self.tableView.visibleRect)
        for row in visibleRows.lowerBound..<visibleRows.upperBound {
            if let cellView = self.tableView.view(atColumn: 0, row: row, makeIfNecessary: false) as? CandidateTableCellView {
                self.configureCellView(cellView, forRow: row)
            }
            if let rowView = self.tableView.rowView(atRow: row, makeIfNecessary: false) as? CandidateTableRowView {
                self.configureRowView(rowView, forRow: row)
            }
        }
        self.updateScrollIndicator()
    }

    internal func configureRowView(_ rowView: CandidateTableRowView, forRow row: Int) {
        rowView.showsSeparator = CandidateListGeometry.showsSeparator(
            after: row,
            count: self.candidates.count,
            selected: self.currentSelectedRow >= 0 ? self.currentSelectedRow : nil
        )
    }

    /// Whether the horizontal list has more rows than it shows, and so a scroll indicator
    private var hasMoreRowsThanShown: Bool {
        self.candidates.count > self.numberOfVisibleRows
    }

    /// Puts the horizontal list's scroll indicator where the rows are scrolled to
    private func updateScrollIndicator() {
        guard !self.isVertical, self.hasMoreRowsThanShown else {
            self.scrollIndicatorView.indicator = nil
            return
        }
        let rowHeight = self.tableView.rowHeight
        let first = rowHeight > 0 ? Int((self.scrollView.contentView.bounds.minY / rowHeight).rounded()) : 0
        let size = self.view.window?.frame.size ?? self.view.bounds.size
        let indicator = CandidateListGeometry.rowsScrollIndicator(
            windowSize: .init(width: Double(size.width), height: Double(size.height)),
            areaWidth: Double(CandidateWindowStyle.scrollIndicatorAreaWidth),
            thickness: Double(CandidateWindowStyle.scrollIndicatorThickness),
            endInset: Double(CandidateWindowStyle.scrollIndicatorEndInset),
            first: first,
            shown: self.numberOfVisibleRows,
            total: self.candidates.count
        )
        self.scrollIndicatorView.indicator = indicator.map { ($0.track.cgRect, $0.thumb.cgRect) }
    }

    func getMaxTextWidth(candidates: some Sequence<String>, font: NSFont = CandidateWindowStyle.font) -> CGFloat {
        candidates.reduce(0) { maxWidth, candidate in
            let attributedString = NSAttributedString(
                string: candidate,
                attributes: [.font: font]
            )
            return max(maxWidth, ceil(attributedString.size().width))
        }
    }

    var numberOfVisibleRows: Int {
        self.candidates.count
    }

    /// From the window's left edge to where the candidates' text starts, which goes under the start of the text they
    /// are for
    var textOffset: CGFloat {
        CandidateWindowStyle.leadingInset
    }

    func getWindowWidth(maxContentWidth: CGFloat) -> CGFloat {
        max(CandidateWindowStyle.minimumWidth, self.textOffset + maxContentWidth + CandidateWindowStyle.trailingInset)
    }

    func resizeWindowToFitContent(lineRect: CGRect) {
        guard let window = self.view.window else {
            return
        }
        // window.screen returns the screen the window is on now. With multiple displays,
        // right after the cursor moves to another display, this can differ from the
        // display that holds the cursor. So always prefer the screen that contains the
        // text's line.
        guard let screen = ScreenLookup.screen(containing: lineRect.origin, fallbackWindow: window) else {
            return
        }

        if self.numberOfVisibleRows == 0 {
            return
        }

        let height = CGFloat(self.numberOfVisibleRows) * self.tableView.rowHeight + 2 * CandidateWindowStyle.verticalPadding
        let maxWidth = self.getMaxTextWidth(candidates: self.candidates.lazy.map { $0.candidate.text })
        // The scroll indicator's area right of the rows, when there are more rows than shown
        let indicatorWidth = self.hasMoreRowsThanShown ? CandidateWindowStyle.scrollIndicatorAreaWidth : 0
        self.scrollViewTrailingConstraint.constant = -indicatorWidth
        let newWindowFrame = WindowPositioning.candidateWindowFrame(
            lineRect: .init(lineRect),
            textOffset: Double(self.textOffset),
            size: .init(width: Double(self.getWindowWidth(maxContentWidth: maxWidth) + indicatorWidth), height: Double(height)),
            screenRect: .init(screen.visibleFrame)
        ).cgRect
        if newWindowFrame != window.frame {
            window.setFrame(newWindowFrame, display: true, animate: false)
            // The shadow follows the rounded corners only when it is made again for the new size
            window.invalidateShadow()
        }
    }

    // MARK: - Vertical text

    /// The candidates the vertical list shows (the horizontal list's visible rows)
    var verticalRowRange: Range<Int> {
        0..<min(self.numberOfVisibleRows, self.candidates.count)
    }

    /// Whether the columns have the numbers' area at their top
    var showsVerticalLabels: Bool {
        false
    }

    /// What goes at the top of a candidate's column, when `showsVerticalLabels`
    func verticalLabel(forRow row: Int) -> VerticalCandidateEntry.Label? {
        nil
    }

    /// Lays the window out for vertical text: the candidates as columns, left of `lineRect` (the client's line at the
    /// clause's start, the anchor)
    func layoutVerticalWindow(lineRect: CGRect) {
        guard let window = self.view.window else {
            return
        }
        guard let screen = ScreenLookup.screen(containing: lineRect.origin, fallbackWindow: window) else {
            return
        }
        let rows = self.verticalRowRange
        if rows.isEmpty {
            return
        }
        let entries = rows.map { row in
            VerticalCandidateEntry(
                text: self.candidates[row].candidate.text,
                label: self.showsVerticalLabels ? self.verticalLabel(forRow: row) : nil,
                isSelected: row == self.currentSelectedRow
            )
        }
        let layout = VerticalCandidateLayout(
            textExtents: entries.map { Double(VerticalCandidateText.extent(of: $0.text)) },
            showsLabels: self.showsVerticalLabels,
            metrics: VerticalCandidateWindowStyle.metrics,
            maximumHeight: VerticalCandidateWindowStyle.maximumHeight(on: screen),
            scroll: .init(first: rows.lowerBound, total: self.candidates.count)
        )
        self.verticalView.update(entries: entries, layout: layout)
        let newWindowFrame = WindowPositioning.verticalCandidateWindowFrame(
            anchorRect: .init(lineRect),
            size: layout.size,
            screenRect: .init(screen.visibleFrame)
        ).cgRect
        if newWindowFrame != window.frame {
            window.setFrame(newWindowFrame, display: true, animate: false)
            // The shadow follows the rounded corners only when it is made again for the new size
            window.invalidateShadow()
        }
    }

    func getSelectedCandidate() -> Candidate? {
        guard currentSelectedRow >= 0 && currentSelectedRow < candidates.count else {
            return nil
        }
        return candidates[currentSelectedRow].candidate
    }

    func selectNextCandidate() {
        guard !candidates.isEmpty else {
            return
        }
        let nextRow = (currentSelectedRow + 1) % candidates.count
        updateSelection(to: nextRow)
    }

    func selectPrevCandidate() {
        guard !candidates.isEmpty else {
            return
        }
        let prevRow = (currentSelectedRow - 1 + candidates.count) % candidates.count
        updateSelection(to: prevRow)
    }

    internal func configureCellView(_ cell: CandidateTableCellView, forRow row: Int) {
        cell.candidateTextField.stringValue = candidates[row].candidate.text
        cell.showNumberColumn(false)
        cell.showCandidateAnnotationTextField(false)
        cell.candidateAnnotationTextField.stringValue = ""
        cell.applyColors(selected: row == self.currentSelectedRow)
    }
}

extension BaseCandidateViewController: NSTableViewDelegate, NSTableViewDataSource {
    func numberOfRows(in tableView: NSTableView) -> Int {
        candidates.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let cellIdentifier = NSUserInterfaceItemIdentifier("CandidateCell")
        var cell = tableView.makeView(withIdentifier: cellIdentifier, owner: nil) as? CandidateTableCellView

        if cell == nil {
            cell = CandidateTableCellView()
            cell?.identifier = cellIdentifier
        }

        if let cell = cell {
            configureCellView(cell, forRow: row)
        }

        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("CandidateRowView")
        var rowView = tableView.makeView(withIdentifier: identifier, owner: nil) as? CandidateTableRowView

        if rowView == nil {
            rowView = CandidateTableRowView()
            rowView?.identifier = identifier
        }
        if let rowView {
            self.configureRowView(rowView, forRow: row)
        }

        return rowView
    }
}
