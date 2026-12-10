import AppKit
import CoreText
import QuartzCore

/// NSTextView subclass (TextKit 1) with a smoothly animated caret, a centered
/// text column, typewriter scrolling, focus-mode dimming and Markdown helpers.
final class GlassineTextView: NSTextView {
    var config: StyleConfig {
        didSet { if config != oldValue { applyConfig(previous: oldValue) } }
    }
    let styler: MarkdownStyler

    /// Called after every user edit (including undo/redo).
    var onTextChanged: (() -> Void)?
    /// Called when the insertion point moves.
    var onSelectionChanged: (() -> Void)?
    /// Called when Escape is pressed with nothing else to cancel.
    var onEscape: (() -> Void)?

    /// The editor currently on screen (there is only ever one).
    static weak var current: GlassineTextView?

    /// How far the viewport is scrolled through the document, 0–1.
    var scrollFraction: Double {
        guard let clip = enclosingScrollView?.contentView else { return 0 }
        let maxY = frame.height - clip.bounds.height
        guard maxY > 0 else { return 0 }
        return Double(max(0, min(1, clip.bounds.origin.y / maxY)))
    }

    // Caret
    /// The caret: a box that glides and blinks, holding the shape itself —
    /// a solid path in the caret colour over a faint one — as sublayers, so
    /// a change of shape never touches the motion.
    private let caretLayer = CALayer()
    /// Between the box and the shape: the layer the idle tricks turn and
    /// toss. It pivots on the bar's centre, so a hop or a flip never touches
    /// the box's own glide.
    private let caretTrickLayer = CALayer()
    private var trickWork: DispatchWorkItem?
    private var lastTrick: CaretTrick?
    private let caretShapeLayer = CAShapeLayer()
    /// The faint piece: a tint, flat or fading along its length, cut to its path.
    private let caretFaintLayer = CAGradientLayer()
    private let caretFaintMask = CAShapeLayer()
    private var caretGeometryKey: CaretGeometryKey?
    /// Room around the bar for the pieces of a shape that reach past it.
    private static let caretReach: CGFloat = 32
    private var caretVisible = false
    private var lastCaretRect: CGRect = .zero
    private var isUpdatingCaret = false
    /// Set while updateInsets() measures or reflows. Measuring a line lays the
    /// text out, and the layout manager grows the view to fit as it goes, which
    /// comes back through setFrameSize — once per stretch of layout. Without
    /// the guard each of those calls measured again, laying out the rest of the
    /// document from inside the measurement before it: a long page took
    /// seconds to come up.
    private var isUpdatingInsets = false
    private var blinkWork: DispatchWorkItem?
    private var suppressAnimationOnce = false

    // Dragging a list item by its task box or marker
    private var listDrag: ListDrag?
    private let dragHighlight = CALayer()
    private let dropBar = CALayer()
    // Checked-off tasks waiting to sink, by their line text
    private var pendingSinks: [String: DispatchWorkItem] = [:]
    /// How long a checked task waits before it sinks. A self-shot can set it (`-glassine.sinkDelay`) to land on a beat.
    static let sinkDelay: TimeInterval = UserDefaults.standard.string(forKey: "glassine.sinkDelay").flatMap(Double.init) ?? 1.6

    // Editing bookkeeping
    private var pendingEditRange: NSRange?
    private var lastEditAt: CFTimeInterval = 0
    private var lastFocusRange = NSRange(location: NSNotFound, length: 0)
    /// Focus mode steps aside while the reader scrolls — the whole page comes
    /// back — and returns the moment the caret is placed or moved again.
    private var focusLifted = false
    private var clipObserver: NSObjectProtocol?
    private var windowObservers: [NSObjectProtocol] = []
    private var imageObserver: NSObjectProtocol?

    // Formatting over the text: a bar above a selection, a menu under a slash
    private var formatBar: QuietHostingView<FormatBar>?
    private var formatBarWork: DispatchWorkItem?
    private var slashMenu: QuietHostingView<SlashMenu>?
    /// Where the slash that opened the menu sits; nil while the menu is closed.
    private var slashAnchor: Int?
    private var slashSelection = 0
    private var slashItems: [SlashItem] = []
    /// With Markdown hidden, the stretch of text whose markers are showing.
    /// The stretch around the caret whose Markdown shows as written; the
    /// layout manager reads it to know whether a rule's dashes are on view.
    private(set) var syntaxRevealRange = NSRange(location: NSNotFound, length: 0)

    static let minimumSideMargin: CGFloat = 40

    // The text system holds these weakly; keep them alive here.
    private let ownedStorage: NSTextStorage
    private let ownedLayoutManager: NSLayoutManager

    // MARK: - Init

    init(config: StyleConfig) {
        self.config = config
        self.styler = MarkdownStyler(config: config)

        let storage = NSTextStorage()
        let layoutManager = GlassineLayoutManager()
        ownedStorage = storage
        ownedLayoutManager = layoutManager
        layoutManager.typesetter = GlassineTypesetter()
        layoutManager.allowsNonContiguousLayout = false
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 600, height: CGFloat.greatestFiniteMagnitude))
        // The column's width is set in updateInsets and nowhere else. Left to
        // track the view, the container took the view's new width less the
        // old margins every time the view was resized — a wrap at a width
        // nobody asked for, then a second one back, for every frame of the
        // sidebar's slide.
        container.widthTracksTextView = false
        container.lineFragmentPadding = 0
        layoutManager.addTextContainer(container)

        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        layoutManager.delegate = self
        commonInit()
        GlassineTextView.current = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private func commonInit() {
        wantsLayer = true
        isEditable = true
        isSelectable = true
        isRichText = true
        importsGraphics = false
        allowsImageEditing = false
        allowsUndo = true
        usesFontPanel = false
        usesRuler = false
        isRulerVisible = false
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        drawsBackground = false
        backgroundColor = .clear
        focusRingType = .none
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        smartInsertDeleteEnabled = true
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextReplacementEnabled = true
        isGrammarCheckingEnabled = false
        insertionPointColor = .clear   // the system caret is hidden; we draw our own

        caretLayer.anchorPoint = CGPoint(x: 0, y: 0)
        caretLayer.opacity = 0
        caretLayer.zPosition = 10
        caretLayer.shadowOffset = .zero
        caretLayer.shadowRadius = 6
        caretLayer.shadowOpacity = 0
        caretTrickLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        caretLayer.addSublayer(caretTrickLayer)
        for l in [caretFaintLayer, caretShapeLayer] {
            l.anchorPoint = CGPoint(x: 0, y: 0)
            caretTrickLayer.addSublayer(l)
        }
        caretFaintLayer.startPoint = CGPoint(x: 0, y: 0.5)
        caretFaintLayer.endPoint = CGPoint(x: 1, y: 0.5)
        caretFaintMask.anchorPoint = CGPoint(x: 0, y: 0)
        caretFaintLayer.mask = caretFaintMask
        layer?.addSublayer(caretLayer)
        for l in [dragHighlight, dropBar] {
            l.anchorPoint = CGPoint(x: 0, y: 0)
            l.opacity = 0
            l.zPosition = 9
            layer?.addSublayer(l)
        }
        dragHighlight.cornerRadius = 5
        dropBar.cornerRadius = 1.5

        applyConfig(previous: nil)
        updateDragTypeRegistration()
        // A picture decoded off the main thread: its paragraph is drawn again.
        imageObserver = NotificationCenter.default.addObserver(forName: ImageStore.loaded, object: nil, queue: .main) { [weak self] note in
            guard let self, let url = note.object as? URL else { return }
            self.pictureArrived(url)
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        for o in windowObservers { NotificationCenter.default.removeObserver(o) }
        windowObservers.removeAll()
        guard let window else { return }
        let nc = NotificationCenter.default
        windowObservers.append(nc.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
            self?.updateCaret(animated: false)
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            self?.updateCaret(animated: false)
            self?.hideFormatBar()
            self?.closeSlashMenu()
        })
        windowObservers.append(nc.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: window, queue: .main) { [weak self] _ in
            self?.setCaretScale(window.backingScaleFactor)
        })
        setCaretScale(window.backingScaleFactor)
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let o = clipObserver { NotificationCenter.default.removeObserver(o) }
        clipObserver = nil
        if let clip = superview as? NSClipView {
            clip.postsFrameChangedNotifications = true
            clipObserver = NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
                self?.updateInsets()
            }
            updateInsets()
        }
    }

    deinit {
        if let o = clipObserver { NotificationCenter.default.removeObserver(o) }
        if let o = imageObserver { NotificationCenter.default.removeObserver(o) }
        for o in windowObservers { NotificationCenter.default.removeObserver(o) }
        motionTimer?.invalidate()
    }

    // MARK: - Config

    private func applyConfig(previous: StyleConfig?) {
        styler.config = config
        let theme = config.theme
        selectedTextAttributes = [.backgroundColor: theme.selectionColor]
        caretShapeLayer.fillColor = theme.caretColor.cgColor
        caretLayer.shadowColor = theme.caretColor.cgColor
        caretGeometryKey = nil
        dragHighlight.backgroundColor = theme.caretColor.withAlphaComponent(0.10).cgColor
        dropBar.backgroundColor = theme.caretColor.cgColor
        linkTextAttributes = [.foregroundColor: theme.linkColor]
        typingAttributes = config.baseAttributes
        defaultParagraphStyle = config.baseParagraphStyle()
        isContinuousSpellCheckingEnabled = config.spellCheck
        isAutomaticQuoteSubstitutionEnabled = config.smartQuotes
        isAutomaticDashSubstitutionEnabled = config.smartDashes
        isAutomaticSpellingCorrectionEnabled = config.autocorrect
        isAutomaticTextCompletionEnabled = config.inlinePredictions
        if let scroll = enclosingScrollView {
            scroll.scrollerKnobStyle = theme.isDark ? .light : .dark
        }

        let typographyChanged: Bool = {
            guard let p = previous else { return true }
            return p.theme != config.theme || p.fontFamily != config.fontFamily || p.fontSize != config.fontSize
                || p.lineHeightMultiple != config.lineHeightMultiple || p.paragraphSpacingEm != config.paragraphSpacingEm
                || p.paragraphIndentEm != config.paragraphIndentEm
                || p.letterSpacing != config.letterSpacing || p.scaledHeadings != config.scaledHeadings
        }()
        if typographyChanged, let storage = textStorage, storage.length > 0 {
            let sel = selectedRange()
            styler.restyle(storage, range: NSRange(location: 0, length: storage.length))
            setSelectedRange(sel.clamped(to: storage.length))
        }
        updateInsets()
        if let p = previous, p.focus != config.focus {
            // Focus mode coming on settles over the page; going off, it lifts.
            focusLifted = false
            if config.focus { updateFocusDimming(force: false, fadeIn: true) } else { fadeOutFocusDimming() }
        } else {
            updateFocusDimming(force: true)
        }
        hideFormatBar()
        closeSlashMenu()
        if let p = previous, p.hideSyntax != config.hideSyntax, let lm = layoutManager, let storage = textStorage, storage.length > 0 {
            syntaxRevealRange = NSRange(location: NSNotFound, length: 0)
            let full = NSRange(location: 0, length: storage.length)
            lm.invalidateGlyphs(forCharacterRange: full, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: full, actualCharacterRange: nil)
            lm.invalidateDisplay(forCharacterRange: full)
            updateSyntaxReveal()
        }
        updateCaret(animated: false)
        if config.typewriter && previous?.typewriter == false {
            typewriterScroll(animated: true)
        }
    }

    // MARK: - Document swapping

    func load(text: String, caretAt position: Int?) {
        guard let storage = textStorage else { return }
        suppressAnimationOnce = true
        hideFormatBar()
        closeSlashMenu()
        undoManager?.removeAllActions()
        pendingSinks.values.forEach { $0.cancel() }
        pendingSinks.removeAll()
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: text, attributes: config.baseAttributes))
        storage.endEditing()
        styler.restyle(storage, range: NSRange(location: 0, length: storage.length))
        let loc = min(max(0, position ?? storage.length), storage.length)
        setSelectedRange(NSRange(location: loc, length: 0))
        lastFocusRange = NSRange(location: NSNotFound, length: 0)
        updateFocusDimming(force: true)
        // Give layout a moment, then place the caret and scroll without animation.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateInsets()
            self.scrollRangeToVisible(self.selectedRange())
            if self.config.typewriter { self.typewriterScroll(animated: false) }
            self.updateCaret(animated: false)
            self.suppressAnimationOnce = false
        }
    }

    /// Replaces the text after an external change while trying to keep the caret in place.
    func replaceText(with text: String) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        storage.beginEditing()
        storage.setAttributedString(NSAttributedString(string: text, attributes: config.baseAttributes))
        storage.endEditing()
        styler.restyle(storage, range: NSRange(location: 0, length: storage.length))
        setSelectedRange(sel.clamped(to: storage.length))
        updateFocusDimming(force: true)
        updateCaret(animated: false)
    }

    // MARK: - Layout: centered column + insets

    func updateInsets() {
        guard !isUpdatingInsets else { return }
        isUpdatingInsets = true
        defer { isUpdatingInsets = false }
        // The view is exactly as wide as the clip view. Autoresizing only adds
        // the clip's change in width to whatever width the view began with, so a
        // scroll view that starts at zero size — as SwiftUI's hosting makes it —
        // leaves the text view wider than the clip by that first width, and the
        // column centred in a width nobody sees: to the right of the middle,
        // and by a different amount once the sidebar has come or gone.
        if let clip = superview as? NSClipView, clip.bounds.width > 0, frame.width != clip.bounds.width {
            super.setFrameSize(NSSize(width: clip.bounds.width, height: frame.height))
        }
        let width = bounds.width
        guard width > 0 else { return }
        let usable = max(0, width - 2 * GlassineTextView.minimumSideMargin)
        let column = min(usable, config.columnWidth)
        let side = ((width - column) / 2).rounded(.down)

        var top = config.topInset
        if config.typewriter, let clip = enclosingScrollView?.contentView {
            top = max(top, (clip.bounds.height / 2 - config.bodyLineHeight / 2).rounded())
        }
        let newInset = NSSize(width: side, height: top)
        let oldInset = textContainerInset
        let oldColumn = textContainer?.containerSize.width
        guard newInset != oldInset || oldColumn != column else { return }

        // A new column width rewraps the text, and a new top inset moves all
        // of it: either way every line below the top of the document lands
        // somewhere else. The line being looked at is held where it is, so
        // the page reflows around it rather than sliding under the window.
        let moves = oldColumn != column || newInset.height != oldInset.height
        let anchor = moves ? viewportAnchor() : nil
        textContainerInset = newInset
        if oldColumn != column {
            textContainer?.containerSize = NSSize(width: column, height: CGFloat.greatestFiniteMagnitude)
            // A table is laid out to the width it has, and a picture sized to it.
            if let storage = textStorage { styler.restyleTables(storage); styler.restyleImages(storage) }
        }
        if let anchor { hold(anchor) }
        needsDisplay = true
        updateCaret(animated: false)
    }

    /// The line the eye is on — the caret's when it is in view, otherwise the
    /// first one showing — and how far down the viewport it sits.
    private func viewportAnchor() -> (char: Int, offset: CGFloat)? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0,
              let clip = enclosingScrollView?.contentView, clip.bounds.height > 0 else { return nil }
        let visible = clip.bounds
        let caret = selectedRange().location
        let caretTop = lineTop(of: caret)
        if caretTop >= visible.minY, caretTop < visible.maxY { return (caret, caretTop - visible.minY) }
        let glyph = lm.glyphIndex(for: NSPoint(x: 0, y: max(0, visible.minY - textContainerOrigin.y)), in: tc)
        let char = lm.characterIndexForGlyph(at: glyph)
        return (char, lineTop(of: char) - visible.minY)
    }

    /// Where the top of a character's line is, in the view.
    private func lineTop(of char: Int) -> CGFloat {
        guard let lm = layoutManager, let storage = textStorage, storage.length > 0 else { return 0 }
        let glyph = lm.glyphIndexForCharacter(at: min(max(0, char), storage.length - 1))
        return lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + textContainerOrigin.y
    }

    /// Lays the text out as it now stands and scrolls so the anchored line is
    /// as far down the viewport as it was — within the same pass, so no frame
    /// is drawn with the page somewhere else.
    private func hold(_ anchor: (char: Int, offset: CGFloat)) {
        guard let lm = layoutManager, let tc = textContainer, let clip = enclosingScrollView?.contentView else { return }
        lm.ensureLayout(for: tc)
        sizeToFit()
        let maxY = max(0, frame.height - clip.bounds.height)
        let y = max(0, min((lineTop(of: anchor.char) - anchor.offset).rounded(), maxY))
        guard y != clip.bounds.origin.y else { return }
        clip.setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: y))
        enclosingScrollView?.reflectScrolledClipView(clip)
    }

    /// A capsule reaches a few points past its glyphs, and a chip at the start
    /// or end of a line reaches past the text container. The text system
    /// invalidates only the container's part of a line, so the overhang would
    /// be drawn once and never again — a flat left edge on a chip that starts a
    /// line. Every invalidation is widened by the reach, so the whole capsule
    /// is always repainted with its line.
    override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        super.setNeedsDisplay(rect.insetBy(dx: -(DateToken.capsulePadding + 2), dy: -2), avoidAdditionalLayout: flag)
    }

    override func setNeedsDisplay(_ invalidRect: NSRect) {
        super.setNeedsDisplay(invalidRect.insetBy(dx: -(DateToken.capsulePadding + 2), dy: -2))
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateInsets()
        updateCaret(animated: false)
    }

    // MARK: - Editing hooks

    override func shouldChangeText(in affectedCharRange: NSRange, replacementString: String?) -> Bool {
        let ok = super.shouldChangeText(in: affectedCharRange, replacementString: replacementString)
        if ok, let s = replacementString {
            pendingEditRange = NSRange(location: affectedCharRange.location, length: (s as NSString).length)
            lastEditAt = CACurrentMediaTime()
        }
        return ok
    }

    override func shouldChangeText(inRanges affectedRanges: [NSValue], replacementStrings: [String]?) -> Bool {
        let ok = super.shouldChangeText(inRanges: affectedRanges, replacementStrings: replacementStrings)
        if ok, let first = affectedRanges.first?.rangeValue, let last = affectedRanges.last?.rangeValue {
            let total = (replacementStrings ?? []).reduce(0) { $0 + ($1 as NSString).length }
            pendingEditRange = NSRange(location: first.location, length: max(total, last.upperBoundValue - first.location))
            lastEditAt = CACurrentMediaTime()
        }
        return ok
    }

    /// Shown in an empty document, at the caret, in the syntax colour.
    var placeholder = "Start writing"

    override func draw(_ dirtyRect: NSRect) {
        // Capsules go down first, under everything the text system draws, and
        // outside its clip: one at the start of a line reaches into the margin.
        (layoutManager as? GlassineLayoutManager)?.drawCapsules(in: dirtyRect, origin: textContainerOrigin)
        super.draw(dirtyRect)
        guard string.isEmpty, !placeholder.isEmpty else { return }
        let font = config.bodyFont
        let color = config.theme.syntax.withAlpha(config.theme.isDark ? 0.45 : 0.5)
        let origin = NSPoint(x: textContainerOrigin.x + (textContainer?.lineFragmentPadding ?? 0) + config.paragraphIndent + 1,
                             y: textContainerOrigin.y + (config.bodyLineHeight - font.ascender + font.descender) / 2)
        (placeholder as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: color])
    }

    override func didChangeText() {
        super.didChangeText()
        if (textStorage?.length ?? 0) <= 1 { needsDisplay = true }
        if let storage = textStorage {
            let range = pendingEditRange ?? NSRange(location: selectedRange().location, length: 0)
            pendingEditRange = nil
            styler.restyle(storage, range: range)
            syncTypingAttributes()
        }
        updateSyntaxReveal()
        lastEditAt = CACurrentMediaTime()
        onTextChanged?()
        let wasLifted = focusLifted
        focusLifted = false
        updateFocusDimming(force: false, fadeIn: wasLifted)
        updateCaret(animated: config.smoothWhileTyping)
        if config.typewriter { typewriterScroll(animated: true) }
        if slashAnchor != nil { refreshSlashMenu() }
        if selectedRange().length == 0 { hideFormatBar() }
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        let byKeyboard = NSApp.currentEvent?.type == .keyDown
        let justEdited = pendingEditRange != nil || CACurrentMediaTime() - lastEditAt < 0.05
        updateCaret(animated: !stillSelectingFlag && (config.smoothWhileTyping || !justEdited))
        if !stillSelectingFlag {
            onSelectionChanged?()
            // A click or a caret move after scrolling brings focus back, there.
            let wasLifted = focusLifted
            focusLifted = false
            updateFocusDimming(force: false, fadeIn: wasLifted)
            // While a keystroke is still landing the text is not styled yet;
            // didChangeText scrolls once it is, from the line as it will be drawn.
            updateSyntaxReveal()
            if config.typewriter && (byKeyboard || config.typewriterOnClick) && pendingEditRange == nil {
                typewriterScroll(animated: true)
            }
            if pendingEditRange == nil {
                if slashAnchor != nil { refreshSlashMenu() }
                updateFormatBar(delay: byKeyboard)
            }
        }
    }

    /// AppKit refreshes the typing attributes when the selection moves, which
    /// during typing is before the styler has run. Left there they lag a step
    /// behind the text: a heading typed from scratch keeps receiving body-sized
    /// characters that the styler then enlarges, and everything measured in
    /// between — the caret, the typewriter line — sees a line that is not the
    /// one that ends up on screen. So after each restyle they follow the
    /// character before the caret; at the start of a paragraph, the base.
    private func syncTypingAttributes() {
        guard let storage = textStorage else { return }
        let loc = selectedRange().location
        var attrs = config.baseAttributes
        if loc > 0, loc <= storage.length, (storage.ns).character(at: loc - 1) != 10 {
            let styled = storage.attributes(at: loc - 1, effectiveRange: nil)
            for key in [NSAttributedString.Key.font, .foregroundColor, .paragraphStyle, .kern] {
                if let value = styled[key] { attrs[key] = value }
            }
        }
        typingAttributes = attrs
    }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        updateCaret(animated: false)
        return ok
    }

    override func resignFirstResponder() -> Bool {
        let ok = super.resignFirstResponder()
        updateCaret(animated: false)
        hideFormatBar()
        closeSlashMenu()
        return ok
    }

    /// A paste keeps the shape of what was copied: the rich flavour of the
    /// clipboard, read for its lists, headings, weights and links, written
    /// as the Markdown the editor would have written (PasteMarkdown). Text
    /// copied out of Glassine goes in as it is.
    override func paste(_ sender: Any?) {
        if linkSelectionFromClipboard() { return }
        if insertPictures(from: .general) { return }
        guard let text = PasteMarkdown.text(from: .general) else { pasteAsPlainText(sender); return }
        insertVerbatim(text)
    }

    /// Pasted text goes in exactly as it is. Through insertText it would be
    /// treated as typing, and the smart-dash pass that follows typing turned a
    /// table's `| --- |` rule into em dashes a moment later — the table came
    /// apart. Written straight to the storage, as one undoable step, it stays
    /// Markdown. More than one line is a block — paragraphs, a list, a table
    /// — and a block lands on lines of its own: a paste into the middle of a
    /// sentence does not weld its first row onto the words before the caret
    /// or its last onto the words after.
    private func insertVerbatim(_ text: String) {
        guard let storage = textStorage else { return }
        let range = selectedRange()
        var block = text
        var lead = 0
        if text.contains("\n") {
            let ns = storage.ns
            let before: unichar = range.location > 0 ? ns.character(at: range.location - 1) : 10
            let after: unichar = range.upperBoundValue < ns.length ? ns.character(at: range.upperBoundValue) : 10
            if before != 10, !text.hasPrefix("\n") { block = "\n" + block; lead = 1 }
            if after != 10, !text.hasSuffix("\n") { block += "\n" }
        }
        guard shouldChangeText(in: range, replacementString: block) else { return }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: block, attributes: typingAttributes))
        didChangeText()
        let end = NSRange(location: range.location + lead + (text as NSString).length, length: 0)
        setSelectedRange(end)
        scrollRangeToVisible(end)
        undoManager?.setActionName("Paste")
    }

    /// Text dropped on the page, or handed over by a service, goes through
    /// the same reading as a paste: the rich flavour read for its shape,
    /// the plain one tidied. Files and pictures take NSTextView's own road.
    override func readSelection(from pboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        if Self.pictureFlavours.contains(type) {
            // A picture, or image files, dropped on the page: written into
            // the library and set on lines of their own. Any other file is
            // not the page's business.
            if insertPictures(from: pboard) { return true }
            if type == .fileURL { return false }
        }
        if Self.textFlavours.contains(type), let text = PasteMarkdown.text(from: pboard) {
            insertVerbatim(text)
            return true
        }
        return super.readSelection(from: pboard, type: type)
    }

    /// Pictures and files come first, so a drop of an image file is read as
    /// one rather than as the path's text.
    override var readablePasteboardTypes: [NSPasteboard.PasteboardType] {
        ImageEmbed.pasteboardTypes + super.readablePasteboardTypes.filter { !ImageEmbed.pasteboardTypes.contains($0) }
    }

    override var acceptableDragTypes: [NSPasteboard.PasteboardType] {
        ImageEmbed.pasteboardTypes + super.acceptableDragTypes.filter { !ImageEmbed.pasteboardTypes.contains($0) }
    }

    /// A picture or an image file over the page is copied in, so the
    /// pointer says so.
    override func dragOperation(for dragInfo: NSDraggingInfo, type: NSPasteboard.PasteboardType) -> NSDragOperation {
        if Self.pictureFlavours.contains(type) {
            if type == .fileURL, ImageEmbed.imageFileURLs(on: dragInfo.draggingPasteboard).isEmpty { return [] }
            return .copy
        }
        return super.dragOperation(for: dragInfo, type: type)
    }

    private static let textFlavours: Set<NSPasteboard.PasteboardType> = [.string, .rtf, .rtfd, .html,
                                                                          NSPasteboard.PasteboardType("public.utf8-plain-text")]
    private static let pictureFlavours = Set(ImageEmbed.pasteboardTypes)

    /// Edit → Paste as Plain Text (⌥⇧⌘V): the clipboard's plain string,
    /// nothing read into it, for the time the conversion is not what was wanted.
    @objc func pasteRaw(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        insertVerbatim(text)
    }

    /// Copies out of the editor carry a mark, so a paste back in is never
    /// converted: the text is Markdown already.
    override func copy(_ sender: Any?) {
        super.copy(sender)
        markOwnClipboard()
    }

    override func cut(_ sender: Any?) {
        super.cut(sender)
        markOwnClipboard()
    }

    private func markOwnClipboard() {
        let pb = NSPasteboard.general
        pb.addTypes([PasteMarkdown.ownType], owner: nil)
        pb.setString("1", forType: PasteMarkdown.ownType)
    }

    /// The same mark on a drag's pasteboard, so words dragged across the page
    /// — Markdown already, styled as the page styles them — are not read for
    /// their style and written out a second time.
    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        let ok = super.writeSelection(to: pboard, types: types)
        if ok {
            pboard.addTypes([PasteMarkdown.ownType], owner: nil)
            pboard.setString("1", forType: PasteMarkdown.ownType)
        }
        return ok
    }

    /// A URL pasted over selected words links them instead of replacing them:
    /// select "the docs", paste, and the text reads [the docs](https://…).
    /// Only when the clipboard is one address and nothing else, and the
    /// selection is words on one line — an address pasted over an address,
    /// or over text with brackets already in it, still replaces it.
    private func linkSelectionFromClipboard() -> Bool {
        guard let storage = textStorage else { return false }
        let sel = selectedRange()
        guard sel.length > 0,
              let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              Self.isBareURL(clip) else { return false }
        let selected = (storage.ns).substring(with: sel)
        // Any spaces at the ends stay outside the link.
        let core = selected.trimmingCharacters(in: .whitespaces)
        let lead = String(selected.prefix(while: { $0 == " " || $0 == "\t" }))
        let trail = String(selected.reversed().prefix(while: { $0 == " " || $0 == "\t" }).reversed())
        guard !core.isEmpty, !core.contains("\n"), !core.contains("["), !core.contains("]"),
              !Self.isBareURL(core) else { return false }
        let text = "\(lead)[\(core)](\(clip))\(trail)"
        guard shouldChangeText(in: sel, replacementString: text) else { return false }
        storage.replaceCharacters(in: sel, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: sel.location + text.nsLength - trail.nsLength, length: 0))
        pulse(charRange: NSRange(location: sel.location + lead.nsLength, length: text.nsLength - lead.nsLength - trail.nsLength),
              color: config.theme.linkColor, scale: 1.1, duration: 0.45)
        return true
    }

    /// One web or mail address, with nothing around it.
    private static func isBareURL(_ s: String) -> Bool {
        guard !s.isEmpty, s.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return false }
        let lower = s.lowercased()
        return lower.hasPrefix("http://") || lower.hasPrefix("https://") || lower.hasPrefix("mailto:")
    }

    /// Escape. NSTextView would start word completion here; ⌥Esc still does that.
    override func cancelOperation(_ sender: Any?) {
        if slashAnchor != nil { closeSlashMenu(); return }
        if formatBar != nil {
            hideFormatBar()
            setSelectedRange(NSRange(location: selectedRange().upperBoundValue, length: 0))
            return
        }
        if let onEscape {
            onEscape()
        } else {
            super.cancelOperation(sender)
        }
    }

    override func insertNewline(_ sender: Any?) {
        if slashAnchor != nil { pickSlashItem(slashSelection); return }
        expandDateShortcutIfNeeded()
        straightenSeparatorLine()
        if config.continueLists, continueListIfNeeded() { return }
        super.insertNewline(sender)
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        var replacementRange = replacementRange
        // A finished "@today" / "@yesterday" / "@tomorrow" becomes a date when the next
        // space or punctuation mark arrives. The date is longer than the word, so a
        // range the caller worked out beforehand no longer points at the caret: the
        // character goes where the expansion left the selection.
        if let s = string as? String, s.count == 1, let ch = s.first,
           ch == " " || ch == "\t" || ",.;:!?)]".contains(ch), expandDateShortcutIfNeeded() {
            replacementRange = NSRange(location: NSNotFound, length: 0)
        }
        // Three hyphens are a rule, not an em dash and a hyphen: while a line
        // holds nothing but dashes the smart-dash substitution stands down, and
        // an em dash it has already made turns back into the hyphens it came from.
        // A table's separator row is dashes between pipes, and there the
        // substitution stands down for every keystroke — the space and the
        // pipe after the dashes are what used to turn them into em dashes.
        let typedDash = (string as? String) == "-"
        let dashLine = (typedDash && lineBeforeCaretIsDashes()) || lineBeforeCaretIsSeparator()
        let smartDashes = isAutomaticDashSubstitutionEnabled
        if dashLine { isAutomaticDashSubstitutionEnabled = false }
        super.insertText(string, replacementRange: replacementRange)
        if dashLine {
            isAutomaticDashSubstitutionEnabled = smartDashes
            straightenDashLine()
            straightenSeparatorLine()
            if typedDash { dropBelowRuleIfComplete() }
        }
        // A slash on its own — at the start of a line or after a space — opens
        // the menu; one inside a word or an address is just a slash.
        if let s = string as? String, s == "/", slashAnchor == nil, let storage = textStorage {
            let ns = storage.ns
            let loc = selectedRange().location - 1
            if loc >= 0, loc < ns.length, ns.character(at: loc) == 47 {
                let before: unichar = loc > 0 ? ns.character(at: loc - 1) : 10
                if before == 10 || before == 32 || before == 9 { openSlashMenu(at: loc) }
            }
        }
    }

    private static let dashes: Set<Character> = ["-", "\u{2013}", "\u{2014}"]

    /// The line so far, up to the caret, is dashes and nothing else.
    private func lineBeforeCaretIsDashes() -> Bool {
        let head = lineBeforeCaret()
        return !head.isEmpty && head.allSatisfy { Self.dashes.contains($0) }
    }

    /// The line so far is a table's separator row in the making: pipes,
    /// dashes, colons and spaces, with at least one pipe among them.
    private func lineBeforeCaretIsSeparator() -> Bool {
        let head = lineBeforeCaret()
        return head.contains("|") && head.allSatisfy { Self.dashes.contains($0) || Self.separatorFill.contains($0) }
    }

    private static let separatorFill: Set<Character> = ["|", ":", " ", "\t"]

    private func lineBeforeCaret() -> String {
        guard let storage = textStorage else { return "" }
        let ns = storage.ns
        let sel = selectedRange()
        let para = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
        return ns.substring(with: NSRange(location: para.location, length: sel.location - para.location))
    }

    /// A separator row with an em or en dash in it gets its hyphens back,
    /// so the table reads as one here and everywhere else the file goes.
    private func straightenSeparatorLine() {
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let sel = selectedRange()
        var para = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
        if para.length > 0, ns.character(at: para.upperBoundValue - 1) == 10 { para.length -= 1 }
        let line = ns.substring(with: para)
        guard line.contains("|"), line.contains(where: { $0 == "\u{2013}" || $0 == "\u{2014}" }),
              line.allSatisfy({ Self.dashes.contains($0) || Self.separatorFill.contains($0) }) else { return }
        let straight = line.replacingOccurrences(of: "\u{2014}", with: "---").replacingOccurrences(of: "\u{2013}", with: "--")
        let caretFromEnd = para.upperBoundValue - sel.location
        guard shouldChangeText(in: para, replacementString: straight) else { return }
        storage.replaceCharacters(in: para, with: straight)
        didChangeText()
        setSelectedRange(NSRange(location: max(para.location, para.location + straight.nsLength - caretFromEnd), length: 0))
    }

    /// A line of dashes with an em or en dash in it becomes the plain hyphens
    /// it stands for — two per long dash — so `---` is `---` in the file.
    private func straightenDashLine() {
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let sel = selectedRange()
        var para = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
        if para.length > 0, ns.character(at: para.upperBoundValue - 1) == 10 { para.length -= 1 }
        let line = ns.substring(with: para)
        guard !line.isEmpty, line.allSatisfy({ Self.dashes.contains($0) }), line.contains(where: { $0 != "-" }) else { return }
        let count = line.reduce(0) { $0 + ($1 == "-" ? 1 : 2) }
        let straight = String(repeating: "-", count: count)
        guard shouldChangeText(in: para, replacementString: straight) else { return }
        storage.replaceCharacters(in: para, with: straight)
        didChangeText()
        setSelectedRange(NSRange(location: para.location + straight.nsLength, length: 0))
    }

    /// The third dash of `---` finishes the rule: the caret goes to a fresh
    /// line under it without a Return, since nothing is ever written on a
    /// rule and the next thing typed is the paragraph after it. Only the
    /// exact three, at the end of the line, so a longer line of dashes and
    /// a rule being edited are left alone.
    private func dropBelowRuleIfComplete() {
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let sel = selectedRange()
        guard sel.length == 0 else { return }
        var para = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
        if para.length > 0, ns.character(at: para.upperBoundValue - 1) == 10 { para.length -= 1 }
        guard para.length == 3, sel.location == para.upperBoundValue, ns.substring(with: para) == "---" else { return }
        let at = NSRange(location: sel.location, length: 0)
        guard shouldChangeText(in: at, replacementString: "\n") else { return }
        storage.replaceCharacters(in: at, with: "\n")
        didChangeText()
        setSelectedRange(NSRange(location: at.location + 1, length: 0))
    }

    /// Replaces a shortcut word right before the caret with the actual date. Returns true if it did.
    @discardableResult
    private func expandDateShortcutIfNeeded() -> Bool {
        guard let storage = textStorage else { return false }
        let sel = selectedRange()
        guard sel.length == 0, sel.location > 0 else { return false }
        let ns = storage.ns
        let paragraphStart = ns.paragraphRange(for: sel).location
        let start = max(paragraphStart, sel.location - 12)
        let lookback = NSRange(location: start, length: sel.location - start)
        let tail = ns.substring(with: lookback)
        let tailNS = tail as NSString
        guard let m = DateToken.shortcutRegex.firstMatch(in: tail, options: [], range: NSRange(location: 0, length: tailNS.length)),
              let date = DateToken.date(for: tailNS.substring(with: m.range(at: 1))) else { return false }
        let token = "@" + DateToken.format(date)
        let range = NSRange(location: lookback.location + m.range.location, length: m.range.length)
        guard shouldChangeText(in: range, replacementString: token) else { return false }
        storage.replaceCharacters(in: range, with: token)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + token.nsLength, length: 0))
        pulse(charRange: NSRange(location: range.location, length: token.nsLength), color: config.theme.accent.nsColor, scale: 1.25, duration: 0.4)
        return true
    }

    /// Markdown list continuation: Return on "- item" starts "- ", Return on an
    /// empty "- " removes the marker.
    private func continueListIfNeeded() -> Bool {
        guard let storage = textStorage else { return false }
        let ns = storage.ns
        let sel = selectedRange()
        guard sel.length == 0 else { return false }
        let para = ns.paragraphRange(for: sel)
        var lineRange = para
        if lineRange.length > 0 && ns.character(at: lineRange.upperBoundValue - 1) == 10 { lineRange.length -= 1 }
        // Only act when the caret is at the end of the line.
        guard sel.location == lineRange.upperBoundValue else { return false }
        let line = ns.substring(with: lineRange)
        guard let m = Self.listLineRx.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) else { return false }
        let lineNS = line as NSString
        let indent = lineNS.substring(with: m.range(at: 1))
        let marker = lineNS.substring(with: m.range(at: 2))
        let gap = lineNS.substring(with: m.range(at: 4))
        let hasTask = m.range(at: 5).location != NSNotFound
        let content = lineNS.substring(with: m.range(at: 6))
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            // An empty nested item steps out a level; an empty top-level item
            // ends the list by clearing the marker.
            if !indent.isEmpty, shiftListItems(deeper: false) { return true }
            if shouldChangeText(in: lineRange, replacementString: "") {
                textStorage?.replaceCharacters(in: lineRange, with: "")
                didChangeText()
            }
            return true
        }
        var nextMarker = marker
        if m.range(at: 3).location != NSNotFound, let n = Int(lineNS.substring(with: m.range(at: 3))) {
            nextMarker = "\(n + 1)" + marker.suffix(1)
        }
        let insertion = "\n" + indent + nextMarker + gap + (hasTask ? "[ ] " : "")
        insertText(insertion, replacementRange: sel)
        return true
    }

    // MARK: - List nesting

    private static let listLineRx = try! NSRegularExpression(pattern: "^([ \\t]*)([-*+]|(\\d{1,3})[.)])([ \\t]+)(\\[[ xX]\\][ \\t]+)?(.*)$")
    private static let indentUnit = "    "

    static func indentWidth(_ s: String) -> Int {
        s.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
    }

    /// Tab on a list item nests it one level deeper; Shift-Tab brings it back out.
    /// Anywhere else both keys keep their usual meaning.
    override func insertTab(_ sender: Any?) {
        if slashAnchor != nil { pickSlashItem(slashSelection); return }
        if moveBetweenCells(backward: false) { return }
        if config.continueLists, shiftListItems(deeper: true) { return }
        super.insertTab(sender)
    }

    override func insertBacktab(_ sender: Any?) {
        if moveBetweenCells(backward: true) { return }
        if config.continueLists, shiftListItems(deeper: false) { return }
        super.insertBacktab(sender)
    }

    /// Tab inside a table: the next cell, its words selected; from the last
    /// cell, a new row. ⇧Tab goes the other way.
    private func moveBetweenCells(backward: Bool) -> Bool {
        guard let storage = textStorage, slashAnchor == nil,
              let move = MarkdownTable.nextCell(from: selectedRange().location, in: storage, backward: backward) else { return false }
        if let insert = move.insert {
            let at = NSRange(location: insert.at, length: 0)
            guard shouldChangeText(in: at, replacementString: insert.text) else { return false }
            storage.replaceCharacters(in: at, with: insert.text)
            didChangeText()
        }
        setSelectedRange(move.selection)
        scrollRangeToVisible(move.selection)
        return true
    }

    /// The number a numbered item should carry at `width`, judged by the item
    /// just above it at the same depth (1 when it starts a fresh list).
    func nextNumber(before location: Int, width: Int) -> Int {
        guard let ns = textStorage?.ns else { return 1 }
        var p = location
        while p > 0 {
            let lr = ns.lineRange(for: NSRange(location: p - 1, length: 0))
            var r = lr
            if r.length > 0, ns.character(at: r.upperBoundValue - 1) == 10 { r.length -= 1 }
            let line = ns.substring(with: r)
            if line.trimmingCharacters(in: .whitespaces).isEmpty { return 1 }
            let lineNS = line as NSString
            guard let m = Self.listLineRx.firstMatch(in: line, options: [], range: NSRange(location: 0, length: lineNS.length)) else { return 1 }
            let w = Self.indentWidth(lineNS.substring(with: m.range(at: 1)))
            if w == width {
                if m.range(at: 3).location != NSNotFound, let n = Int(lineNS.substring(with: m.range(at: 3))) { return n + 1 }
                return 1
            }
            if w < width { return 1 }
            p = lr.location
        }
        return 1
    }

    /// Nests (or un-nests) every list item the selection touches by one level,
    /// renumbering numbered items to fit their new neighbors. Returns false when
    /// no touched line is a list item, so Tab can keep its ordinary meaning.
    @discardableResult
    private func shiftListItems(deeper: Bool) -> Bool {
        guard let storage = textStorage else { return false }
        var sel = selectedRange()
        let ns = storage.ns
        let para = ns.paragraphRange(for: sel)
        var lineRanges: [NSRange] = []
        var loc = para.location
        repeat {
            let lr = ns.lineRange(for: NSRange(location: loc, length: 0))
            var r = lr
            if r.length > 0, ns.character(at: r.upperBoundValue - 1) == 10 { r.length -= 1 }
            lineRanges.append(r)
            if lr.length == 0 { break }
            loc = lr.upperBoundValue
        } while loc < para.upperBoundValue
        let isList: (NSRange) -> Bool = { r in
            let line = ns.substring(with: r)
            return Self.listLineRx.firstMatch(in: line, options: [], range: NSRange(location: 0, length: (line as NSString).length)) != nil
        }
        guard lineRanges.contains(where: isList) else { return false }

        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        var shift = 0   // how far earlier edits in this pass have moved later text
        for original in lineRanges {
            let r = NSRange(location: original.location + shift, length: original.length)
            let current = storage.ns
            let line = current.substring(with: r)
            let lineNS = line as NSString
            guard let m = Self.listLineRx.firstMatch(in: line, options: [], range: NSRange(location: 0, length: lineNS.length)) else { continue }
            let indent = lineNS.substring(with: m.range(at: 1))
            let marker = lineNS.substring(with: m.range(at: 2))
            let gap = lineNS.substring(with: m.range(at: 4))
            let task = m.range(at: 5).location == NSNotFound ? "" : lineNS.substring(with: m.range(at: 5))
            let content = lineNS.substring(with: m.range(at: 6))
            let newIndent: String
            if deeper {
                newIndent = Self.indentUnit + indent
            } else if indent.hasPrefix("\t") {
                newIndent = String(indent.dropFirst())
            } else {
                newIndent = String(indent.dropFirst(min(4, indent.prefix { $0 == " " }.count)))
            }
            if newIndent == indent { continue }
            var newMarker = marker
            if m.range(at: 3).location != NSNotFound {
                newMarker = "\(nextNumber(before: r.location, width: Self.indentWidth(newIndent)))" + marker.suffix(1)
            }
            let newLine = newIndent + newMarker + gap + task + content
            guard shouldChangeText(in: r, replacementString: newLine) else { continue }
            storage.replaceCharacters(in: r, with: newLine)
            didChangeText()
            let oldPrefix = (indent + marker + gap).nsLength
            let newPrefix = (newIndent + newMarker + gap).nsLength
            let delta = newLine.nsLength - line.nsLength
            // Keep the selection on the same characters it covered before.
            func adjust(_ p: Int) -> Int {
                if p < r.location { return p }
                if p > r.upperBoundValue { return p + delta }
                let off = p - r.location
                return r.location + (off >= oldPrefix ? off + (newPrefix - oldPrefix) : newPrefix)
            }
            let end = adjust(sel.upperBoundValue)
            let start = adjust(sel.location)
            sel = NSRange(location: start, length: max(0, end - start))
            shift += delta
        }
        setSelectedRange(sel)
        return true
    }

    // MARK: - Formatting commands (menu / shortcuts)

    /// The span an inline mark makes, with its inner text as group 1: what the
    /// styler recognises, so toggling agrees with what is drawn. Bold and
    /// italic are not here — Emphasis pairs those, since one can sit inside
    /// the other.
    private static func spanRegex(for prefix: String) -> NSRegularExpression {
        let pattern: String
        switch prefix {
        case "`": pattern = "`([^`\\n]+?)`"
        case "==": pattern = "==(?=\\S)([^=\\n]+?)(?<=\\S)=="
        default:
            let m = NSRegularExpression.escapedPattern(for: prefix)
            pattern = m + "(?=\\S)(.+?)(?<=\\S)" + m
        }
        return try! NSRegularExpression(pattern: pattern)
    }

    /// Where a mark opens and closes in one line, as the styler draws it,
    /// in the order the spans open.
    private static func markSpans(_ prefix: String, in text: String) -> [(open: NSRange, close: NSRange)] {
        if prefix == "*" || prefix == "**" {
            return MarkdownStyler.emphasis(in: text).filter { $0.strong == (prefix == "**") }.map { ($0.open, $0.close) }
        }
        return spanRegex(for: prefix).matches(in: text, options: [], range: NSRange(location: 0, length: text.nsLength)).map { m in
            let inner = m.range(at: 1)
            return (NSRange(location: m.range.location, length: inner.location - m.range.location),
                    NSRange(location: inner.upperBoundValue, length: m.range.upperBoundValue - inner.upperBoundValue))
        }
    }

    /// A character that is one of the inline marks: between a span's own
    /// marks and a selection there may be others — `word` is inside the
    /// italics of `***word***` though the bold's stars stand between.
    private static func isInlineMark(_ c: unichar) -> Bool {
        c == 42 || c == 95 || c == 126 || c == 61 || c == 96   // * _ ~ = `
    }

    /// The stretches of a selection an inline mark goes round: one for each
    /// line it touches, after the line's own marker (a heading's hashes, a
    /// list's bullet, a task's box, a quote's mark) and inside the spaces at
    /// either end. `*word *` is emphasis to no Markdown reader, a mark never
    /// runs over a line's end, and `*- item*` is no longer a list.
    private func inlinePieces(of sel: NSRange, in ns: NSString) -> [NSRange] {
        var pieces: [NSRange] = []
        let end = sel.upperBoundValue
        var at = sel.location
        func isSpace(_ c: unichar) -> Bool { c == 32 || c == 9 || c == 0xA0 }
        func isBreak(_ c: unichar) -> Bool { c == 10 || c == 13 || c == 0x2028 || c == 0x2029 }
        while at < end {
            let para = ns.paragraphRange(for: NSRange(location: at, length: 0))
            var lineEnd = para.upperBoundValue
            while lineEnd > para.location, isBreak(ns.character(at: lineEnd - 1)) { lineEnd -= 1 }
            let line = ns.substring(with: NSRange(location: para.location, length: lineEnd - para.location))
            var start = max(at, para.location + Self.blockHeadLength(of: line))
            var stop = min(end, lineEnd)
            while start < stop, isSpace(ns.character(at: start)) { start += 1 }
            while stop > start, isSpace(ns.character(at: stop - 1)) { stop -= 1 }
            // A rule, a fence, the line under a table's header: nothing there to mark.
            let furniture = !line.isEmpty && line.unicodeScalars.allSatisfy { "-*_=`~|: \t".unicodeScalars.contains($0) }
            if stop > start, !furniture { pieces.append(NSRange(location: start, length: stop - start)) }
            at = max(para.upperBoundValue, at + 1)
        }
        return pieces
    }

    /// Several edits made as one change, so one ⌘Z takes them all back.
    /// Hands back where a place in the old text is in the new one; `after`
    /// picks the far side of anything put in exactly there.
    private func applyTogether(_ edits: [(range: NSRange, text: String)]) -> ((Int, Bool) -> Int)? {
        guard let storage = textStorage, !edits.isEmpty else { return nil }
        let edits = edits.sorted { $0.range.location < $1.range.location }
        let ns = storage.ns
        let span = NSRange(location: edits[0].range.location,
                           length: edits[edits.count - 1].range.upperBoundValue - edits[0].range.location)
        var text = ""
        var at = span.location
        for e in edits {
            text += ns.substring(with: NSRange(location: at, length: e.range.location - at))
            text += e.text
            at = e.range.upperBoundValue
        }
        guard shouldChangeText(in: span, replacementString: text) else { return nil }
        storage.replaceCharacters(in: span, with: text)
        didChangeText()
        return { place, after in
            var delta = 0
            for e in edits {
                let upper = e.range.upperBoundValue
                if upper < place || (upper == place && (e.range.length > 0 || after)) {
                    delta += e.text.nsLength - e.range.length
                } else if e.range.location < place {
                    return e.range.location + delta + e.text.nsLength
                }
            }
            return place + delta
        }
    }

    /// Inline marks, the way a rich-text key behaves. With a selection: the
    /// mark goes round what is selected — on each line of it, inside its
    /// spaces — or comes off, if all of it is marked already. With a caret:
    /// inside a span, the key turns the mark off — at the end of the span the
    /// caret steps out past the closing mark, at the start it steps out before
    /// the opening one, in the middle the span splits around the caret. Between
    /// two marks with nothing inside, both go. Anywhere else, a placeholder
    /// arrives between fresh marks, selected, ready to be typed over.
    private func wrapSelection(prefix: String, suffix: String? = nil, placeholder: String) {
        let suffix = suffix ?? prefix
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let sel = selectedRange()
        func replace(_ range: NSRange, with text: String, thenSelect selection: NSRange) {
            guard shouldChangeText(in: range, replacementString: text) else { return }
            storage.replaceCharacters(in: range, with: text)
            didChangeText()
            setSelectedRange(selection)
        }
        /// The line a place is in, without its line break.
        func line(at location: Int) -> NSRange {
            var para = ns.paragraphRange(for: NSRange(location: location, length: 0))
            while para.length > 0, [10, 13, 0x2028, 0x2029].contains(Int(ns.character(at: para.upperBoundValue - 1))) { para.length -= 1 }
            return para
        }

        if sel.length == 0 {
            // Between two marks with nothing inside: the marks go — when they
            // are exactly these and not part of a longer run (a single * is
            // never mistaken for half of **).
            let before = NSRange(location: sel.location - prefix.nsLength, length: prefix.nsLength)
            let after = NSRange(location: sel.location, length: suffix.nsLength)
            if before.location >= 0, after.upperBoundValue <= ns.length,
               ns.substring(with: before) == prefix, ns.substring(with: after) == suffix {
                var exact = true
                if prefix.nsLength == 1, let mark = prefix.unicodeScalars.first?.value {
                    if before.location > 0, ns.character(at: before.location - 1) == mark { exact = false }
                    if after.upperBoundValue < ns.length, ns.character(at: after.upperBoundValue) == mark { exact = false }
                }
                if exact {
                    let whole = NSRange(location: before.location, length: prefix.nsLength + suffix.nsLength)
                    replace(whole, with: "", thenSelect: NSRange(location: whole.location, length: 0))
                    return
                }
            }
            // Inside a span — the innermost, if one is inside another: the
            // mark comes off here.
            let para = line(at: sel.location)
            let text = ns.substring(with: para)
            let at = sel.location - para.location
            let spans = Self.markSpans(prefix, in: text)
            if let span = spans.last(where: { at >= $0.open.upperBoundValue && at <= $0.close.location }) {
                if at == span.close.location {
                    setSelectedRange(NSRange(location: para.location + span.close.upperBoundValue, length: 0))
                } else if at == span.open.upperBoundValue {
                    setSelectedRange(NSRange(location: para.location + span.open.location, length: 0))
                } else {
                    replace(sel, with: suffix + prefix, thenSelect: NSRange(location: sel.location + suffix.nsLength, length: 0))
                }
                return
            }
            // Fresh marks with a placeholder to type over.
            replace(sel, with: prefix + placeholder + suffix,
                    thenSelect: NSRange(location: sel.location + prefix.nsLength, length: placeholder.nsLength))
            return
        }

        let pieces = inlinePieces(of: sel, in: ns)
        guard let first = pieces.first, let last = pieces.last else { return }
        // The span that is round a stretch already: its marks may be inside
        // the selection, just outside it, or beyond other marks either way.
        func marks(round piece: NSRange) -> (open: NSRange, close: NSRange)? {
            let para = line(at: piece.location)
            let text = ns.substring(with: para)
            func onlyMarks(_ a: Int, _ b: Int) -> Bool {
                var i = min(a, b)
                while i < max(a, b) { if !Self.isInlineMark(ns.character(at: i)) { return false }; i += 1 }
                return true
            }
            for span in Self.markSpans(prefix, in: text).reversed() {
                let innerStart = para.location + span.open.upperBoundValue, innerEnd = para.location + span.close.location
                if onlyMarks(innerStart, piece.location), onlyMarks(innerEnd, piece.upperBoundValue) {
                    return (NSRange(location: para.location + span.open.location, length: span.open.length),
                            NSRange(location: para.location + span.close.location, length: span.close.length))
                }
            }
            return nil
        }
        let existing = pieces.map(marks(round:))
        var edits: [(range: NSRange, text: String)] = []
        if existing.allSatisfy({ $0 != nil }) {
            // Marked everywhere: the marks come off.
            for case let found? in existing { edits += [(found.open, ""), (found.close, "")] }
        } else {
            // Marked nowhere, or only here and there: the mark goes on wherever it is missing.
            for (piece, found) in zip(pieces, existing) where found == nil {
                edits += [(NSRange(location: piece.location, length: 0), prefix),
                          (NSRange(location: piece.upperBoundValue, length: 0), suffix)]
            }
        }
        guard let moved = applyTogether(edits) else { return }
        // The same words stay selected, without their marks, so the key can be pressed again.
        let start = moved(first.location, true)
        setSelectedRange(NSRange(location: start, length: max(0, moved(last.upperBoundValue, false) - start)))
    }

    @objc func markdownBold(_ sender: Any?) { wrapSelection(prefix: "**", placeholder: "bold") }
    @objc func markdownItalic(_ sender: Any?) { wrapSelection(prefix: "*", placeholder: "italic") }
    @objc func markdownCode(_ sender: Any?) { wrapSelection(prefix: "`", placeholder: "code") }
    @objc func markdownStrike(_ sender: Any?) { wrapSelection(prefix: "~~", placeholder: "text") }
    /// `==word==`: a capsule around a word, the way a date gets one.
    @objc func markdownChip(_ sender: Any?) { wrapSelection(prefix: "==", placeholder: "chip") }

    @objc func markdownLink(_ sender: Any?) {
        guard let storage = textStorage else { return }
        let sel = selectedRange()
        let ns = storage.ns
        let selected = sel.length > 0 ? ns.substring(with: sel) : "link text"
        var urlText = "https://"
        if let clip = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
           Self.isBareURL(clip) {
            urlText = clip
        }
        let text = "[\(selected)](\(urlText))"
        if shouldChangeText(in: sel, replacementString: text) {
            storage.replaceCharacters(in: sel, with: text)
            didChangeText()
            if sel.length > 0 {
                setSelectedRange(NSRange(location: sel.location + selected.nsLength + 3, length: urlText.nsLength))
            } else {
                setSelectedRange(NSRange(location: sel.location + 1, length: selected.nsLength))
            }
        }
    }

    @objc func markdownHeading1(_ sender: Any?) { setHeadingLevel(1) }
    @objc func markdownHeading2(_ sender: Any?) { setHeadingLevel(2) }
    @objc func markdownHeading3(_ sender: Any?) { setHeadingLevel(3) }
    @objc func markdownClearHeading(_ sender: Any?) { setHeadingLevel(0) }

    private func setHeadingLevel(_ level: Int) {
        setBlock(level == 0 ? .paragraph : .heading(level))
    }

    @objc func markdownToggleTask(_ sender: Any?) {
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let sel = selectedRange()
        var para = ns.paragraphRange(for: sel)
        if para.length > 0 && ns.character(at: para.upperBoundValue - 1) == 10 { para.length -= 1 }
        let line = ns.substring(with: para)
        var newLine: String
        if line.range(of: "^([ \\t]*[-*+][ \\t]+)\\[ \\]", options: .regularExpression) != nil {
            newLine = line.replacingOccurrences(of: "^([ \\t]*[-*+][ \\t]+)\\[ \\]", with: "$1[x]", options: .regularExpression)
        } else if line.range(of: "^([ \\t]*[-*+][ \\t]+)\\[[xX]\\]", options: .regularExpression) != nil {
            newLine = line.replacingOccurrences(of: "^([ \\t]*[-*+][ \\t]+)\\[[xX]\\]", with: "$1[ ]", options: .regularExpression)
        } else if line.range(of: "^[ \\t]*[-*+][ \\t]+", options: .regularExpression) != nil {
            newLine = line.replacingOccurrences(of: "^([ \\t]*[-*+][ \\t]+)", with: "$1[ ] ", options: .regularExpression)
        } else {
            newLine = "- [ ] " + line
        }
        if shouldChangeText(in: para, replacementString: newLine) {
            storage.replaceCharacters(in: para, with: newLine)
            didChangeText()
            setSelectedRange(NSRange(location: min(sel.location + (newLine.nsLength - line.nsLength), storage.length), length: 0))
        }
    }

    // MARK: - Hidden Markdown

    /// What stays as written while the syntax is hidden: the sentence the
    /// caret is in — finish it and move on, and its marks go too. A selection
    /// keeps its whole paragraph span open. A rule's line is a sentence of its own.
    private func revealRange(in storage: NSTextStorage) -> NSRange {
        let ns = storage.ns
        let sel = selectedRange().clamped(to: storage.length)
        let para = ns.paragraphRange(for: sel)
        guard sel.length == 0 else { return para }
        var found: NSRange?
        ns.enumerateSubstrings(in: para, options: [.bySentences, .substringNotRequired]) { _, _, enclosing, stop in
            if NSLocationInRange(sel.location, enclosing) || sel.location == enclosing.upperBoundValue {
                found = enclosing
                stop.pointee = true
            }
        }
        return found ?? para
    }

    /// With the syntax hidden, markers stay in the file and leave the page —
    /// except around the caret, in the sentence being written, where they show
    /// so the text can be worked on as written. Moving on to the next sentence
    /// or another paragraph swaps which stretch is open. Typing within the
    /// sentence changes nothing here.
    private func updateSyntaxReveal() {
        guard let lm = layoutManager, let storage = textStorage else { return }
        let ns = storage.ns
        let new = revealRange(in: storage)
        let old = syntaxRevealRange
        syntaxRevealRange = new
        func paragraphs(_ r: NSRange) -> Int {
            guard r.location != NSNotFound, r.length > 0 else { return 0 }
            return ns.substring(with: r.clamped(to: storage.length)).components(separatedBy: "\n").count
        }
        guard new.location != old.location || paragraphs(new) != paragraphs(old) else { return }
        // Only a paragraph whose glyphs change with the reveal is worth
        // re-laying out; a rule's dashes change only in whether they are drawn.
        func has(_ key: NSAttributedString.Key, in r: NSRange) -> Bool {
            var found = false
            storage.enumerateAttribute(key, in: r, options: []) { value, _, stop in
                if value != nil { found = true; stop.pointee = true }
            }
            return found
        }
        for r in [old, new] where r.location != NSNotFound {
            let range = r.clamped(to: storage.length)
            guard range.length > 0 else { continue }
            if has(Syntax.ruleKey, in: range) { lm.invalidateDisplay(forCharacterRange: range) }
            guard config.hideSyntax, has(Syntax.hiddenKey, in: range) || has(Syntax.bulletKey, in: range) else { continue }
            lm.invalidateGlyphs(forCharacterRange: range, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            lm.invalidateDisplay(forCharacterRange: range)
            lm.ensureLayout(forCharacterRange: range)
        }
        updateCaret(animated: false)
    }

    // MARK: - The bar over a selection

    /// Shows the bar over a selection made with the mouse at once and, after a
    /// beat, over one made with the keyboard, so shift-arrowing does not flicker.
    private func updateFormatBar(delay: Bool) {
        formatBarWork?.cancel()
        formatBarWork = nil
        let sel = selectedRange()
        guard sel.length > 0, isEditable, window?.isKeyWindow == true, window?.firstResponder === self, slashAnchor == nil else {
            hideFormatBar()
            return
        }
        if delay {
            let work = DispatchWorkItem { [weak self] in self?.showFormatBar() }
            formatBarWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
        } else {
            showFormatBar()
        }
    }

    private func showFormatBar() {
        guard selectedRange().length > 0 else { hideFormatBar(); return }
        let host: QuietHostingView<FormatBar>
        if let existing = formatBar {
            host = existing
        } else {
            host = QuietHostingView(rootView: FormatBar(theme: config.theme, perform: { [weak self] in self?.perform($0) }))
            host.wantsLayer = true
            host.layer?.zPosition = 20
            host.alphaValue = 0
            addSubview(host)
            formatBar = host
        }
        guard let frame = formatBarFrame(size: host.fittingSize) else { hideFormatBar(); return }
        host.frame = frame
        if host.alphaValue < 1 {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                host.animator().alphaValue = 1
            }
        }
    }

    /// Centred over the selection's first line, or under its last when the top
    /// of the viewport is in the way.
    private func formatBarFrame(size: NSSize) -> NSRect? {
        guard let lm = layoutManager, let tc = textContainer else { return nil }
        let glyphs = lm.glyphRange(forCharacterRange: selectedRange(), actualCharacterRange: nil)
        var rects: [NSRect] = []
        lm.enumerateEnclosingRects(forGlyphRange: glyphs, withinSelectedGlyphRange: glyphs, in: tc) { r, _ in rects.append(r) }
        guard let first = rects.first, let last = rects.last else { return nil }
        let origin = textContainerOrigin
        let visible = visibleRect
        var x = first.midX + origin.x - size.width / 2
        x = max(visible.minX + 8, min(x, visible.maxX - size.width - 8))
        var y = first.minY + origin.y - size.height - 8
        if y < visible.minY + 6 { y = last.maxY + origin.y + 8 }
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private func hideFormatBar() {
        formatBarWork?.cancel()
        formatBarWork = nil
        guard let host = formatBar else { return }
        formatBar = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            host.animator().alphaValue = 0
        }, completionHandler: { host.removeFromSuperview() })
    }

    private func perform(_ action: FormatAction) {
        switch action {
        case .bold: markdownBold(nil)
        case .italic: markdownItalic(nil)
        case .strike: markdownStrike(nil)
        case .code: markdownCode(nil)
        case .chip: markdownChip(nil)
        case .link: markdownLink(nil)
        case .h1: setBlock(.heading(1))
        case .h2: setBlock(.heading(2))
        case .h3: setBlock(.heading(3))
        case .bullet: setBlock(.bullet)
        case .numbered: setBlock(.numbered)
        case .task: setBlock(.task)
        case .quote: setBlock(.quote)
        }
        window?.makeFirstResponder(self)
        updateFormatBar(delay: false)
    }

    // MARK: - The slash menu

    /// A "/" at the start of a line or after a space opens the menu; what is
    /// typed after it filters the list. Return or Tab takes the highlighted
    /// item and removes the slash and the query; Esc leaves them as typed.
    private func openSlashMenu(at anchor: Int) {
        hideFormatBar()
        slashAnchor = anchor
        slashSelection = 0
        refreshSlashMenu()
    }

    private func refreshSlashMenu() {
        guard let anchor = slashAnchor, let storage = textStorage else { return }
        let sel = selectedRange()
        let ns = storage.ns
        guard sel.length == 0, sel.location > anchor, anchor < ns.length, ns.character(at: anchor) == 47 else { closeSlashMenu(); return }
        let query = ns.substring(with: NSRange(location: anchor + 1, length: sel.location - anchor - 1))
        guard !query.contains("\n") else { closeSlashMenu(); return }
        let items = SlashItem.matching(query)
        guard !items.isEmpty else { closeSlashMenu(); return }
        slashItems = items
        slashSelection = max(0, min(slashSelection, items.count - 1))
        let view = SlashMenu(theme: config.theme, items: items, selection: slashSelection,
                             pick: { [weak self] i in self?.pickSlashItem(i) },
                             hover: { [weak self] i in
                                 guard let self, self.slashSelection != i else { return }
                                 self.slashSelection = i
                                 self.refreshSlashMenu()
                             })
        let host: QuietHostingView<SlashMenu>
        if let existing = slashMenu {
            host = existing
            host.rootView = view
        } else {
            host = QuietHostingView(rootView: view)
            host.wantsLayer = true
            host.layer?.zPosition = 20
            addSubview(host)
            slashMenu = host
        }
        host.frame = slashMenuFrame(size: NSSize(width: SlashMenu.width, height: SlashMenu.height(for: items.count)))
    }

    /// Under the caret, or above it when the bottom of the viewport is in the way.
    private func slashMenuFrame(size: NSSize) -> NSRect {
        let caret = caretRect() ?? NSRect(x: textContainerOrigin.x, y: textContainerOrigin.y, width: 1, height: config.bodyLineHeight)
        let visible = visibleRect
        var x = caret.minX - 10
        x = max(visible.minX + 8, min(x, visible.maxX - size.width - 8))
        var y = caret.maxY + 6
        if y + size.height > visible.maxY - 6 { y = caret.minY - size.height - 6 }
        return NSRect(x: x.rounded(), y: y.rounded(), width: size.width, height: size.height)
    }

    private func closeSlashMenu() {
        slashAnchor = nil
        slashItems = []
        guard let host = slashMenu else { return }
        slashMenu = nil
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.1
            host.animator().alphaValue = 0
        }, completionHandler: { host.removeFromSuperview() })
    }

    private func pickSlashItem(_ index: Int) {
        guard let anchor = slashAnchor, index >= 0, index < slashItems.count, let storage = textStorage else { return }
        let item = slashItems[index]
        let sel = selectedRange()
        let query = sel.location > anchor + 1 ? (storage.ns).substring(with: NSRange(location: anchor + 1, length: sel.location - anchor - 1)) : ""
        closeSlashMenu()
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        let range = NSRange(location: anchor, length: max(0, sel.location - anchor))
        if range.length > 0, shouldChangeText(in: range, replacementString: "") {
            storage.replaceCharacters(in: range, with: "")
            didChangeText()
            setSelectedRange(NSRange(location: anchor, length: 0))
        }
        switch item.action {
        case .block(let kind): setBlock(kind)
        case .codeBlock: insertOwnLine("```\n\n```", caretOffset: 4)
        case .divider: insertOwnLine("---", caretOffset: 4)
        case .table:
            // "/table" is two columns and a row under the header; "/table 3x4"
            // is three columns and four rows, the header among them.
            let size = SlashItem.tableSize(SlashItem.argument(of: query)) ?? (columns: 2, rows: 2)
            let header = "|" + Array(repeating: " Column |", count: size.columns).joined()
            let rule = "|" + Array(repeating: " --- |", count: size.columns).joined()
            let empty = "|" + Array(repeating: "  |", count: size.columns).joined()
            let lines = [header, rule] + Array(repeating: empty, count: size.rows - 1)
            insertOwnLine(lines.joined(separator: "\n"), caretOffset: 2)
            setSelectedRange(NSRange(location: selectedRange().location, length: 6))   // the first heading, ready to be typed over
        case .link: markdownLink(nil)
        case .chip: markdownChip(nil)
        case .image: insertImage(nil)
        case .date(let days): insertDate(daysFromToday: days)
        }
        window?.makeFirstResponder(self)
    }

    private func slashMove(_ step: Int) {
        guard slashAnchor != nil, !slashItems.isEmpty else { return }
        slashSelection = (slashSelection + step + slashItems.count) % slashItems.count
        refreshSlashMenu()
    }

    override func moveUp(_ sender: Any?) {
        if slashAnchor != nil { slashMove(-1); return }
        super.moveUp(sender)
    }

    override func moveDown(_ sender: Any?) {
        if slashAnchor != nil { slashMove(1); return }
        super.moveDown(sender)
    }

    // MARK: - The end of the line

    /// A hidden marker is a glyph that takes no room, and the typesetter lays
    /// such glyphs at the start of a paragraph — a task's `- `, a heading's
    /// `# `, a quote's `>` — into the line *before* it, after that line's
    /// newline. AppKit's own ⌘→ goes to the end of the line's glyphs, so with
    /// the syntax hidden it stepped over the newline and the marker and came
    /// out at the start of the next line. The end of a line is worked out here
    /// instead, and never lies past the end of the caret's own paragraph.
    private func endOfVisualLine(at location: Int, upstream: Bool) -> (index: Int, wrapped: Bool)? {
        guard let lm = layoutManager, let storage = textStorage, storage.length > 0 else { return nil }
        let ns = storage.ns
        let loc = min(max(0, location), ns.length)
        var paraStart = 0, contentsEnd = 0
        ns.getParagraphStart(&paraStart, end: nil, contentsEnd: &contentsEnd, for: NSRange(location: loc, length: 0))
        guard loc < contentsEnd else { return (contentsEnd, false) }
        func lineY(_ c: Int) -> CGFloat {
            lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: c), effectiveRange: nil).minY
        }
        // Drawn at the end of a soft-wrapped line already: that is where it stays.
        if upstream, loc > paraStart, lineY(loc) != lineY(loc - 1) { return (loc, true) }
        // A hidden glyph may belong to the line above; ask the first one that is drawn.
        var probe = loc
        while probe < contentsEnd, lm.propertyForGlyph(at: lm.glyphIndexForCharacter(at: probe)) == .null { probe += 1 }
        guard probe < contentsEnd else { return (contentsEnd, false) }
        var glyphs = NSRange()
        _ = lm.lineFragmentRect(forGlyphAt: lm.glyphIndexForCharacter(at: probe), effectiveRange: &glyphs)
        let end = NSMaxRange(lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil))
        return end >= contentsEnd ? (contentsEnd, false) : (end, true)
    }

    private func moveToEndOfVisualLine() -> Bool {
        let sel = selectedRange()
        guard let target = endOfVisualLine(at: NSMaxRange(sel), upstream: sel.length == 0 && selectionAffinity == .upstream) else { return false }
        let range = NSRange(location: target.index, length: 0)
        setSelectedRanges([NSValue(range: range)], affinity: target.wrapped ? .upstream : .downstream, stillSelecting: false)
        scrollRangeToVisible(range)
        return true
    }

    /// ⌘⇧→ stays AppKit's, so the end that ⇧← then moves is the one it always
    /// was; only a selection that ran on past the end of the line is brought
    /// back to it.
    private func extendToEndOfVisualLine(_ sender: Any?, stock: (Any?) -> Void) {
        let sel = selectedRange()
        let target = endOfVisualLine(at: NSMaxRange(sel), upstream: sel.length == 0 && selectionAffinity == .upstream)
        stock(sender)
        guard let target else { return }
        let limit = max(target.index, NSMaxRange(sel))
        guard NSMaxRange(selectedRange()) > limit else { return }
        var steps = 0
        while NSMaxRange(selectedRange()) > limit, steps < 64 {
            let before = selectedRange()
            super.moveLeftAndModifySelection(sender)
            steps += 1
            if NSMaxRange(selectedRange()) >= NSMaxRange(before) { break }   // the moving end is the other one
        }
        let now = selectedRange()
        if now.location != sel.location || NSMaxRange(now) != limit {
            setSelectedRanges([NSValue(range: NSRange(location: sel.location, length: limit - sel.location))],
                              affinity: target.wrapped ? .upstream : .downstream, stillSelecting: false)
        }
    }

    override func moveToRightEndOfLine(_ sender: Any?) {
        if !moveToEndOfVisualLine() { super.moveToRightEndOfLine(sender) }
    }

    override func moveToEndOfLine(_ sender: Any?) {
        if !moveToEndOfVisualLine() { super.moveToEndOfLine(sender) }
    }

    override func moveToRightEndOfLineAndModifySelection(_ sender: Any?) {
        extendToEndOfVisualLine(sender) { super.moveToRightEndOfLineAndModifySelection($0) }
    }

    override func moveToEndOfLineAndModifySelection(_ sender: Any?) {
        extendToEndOfVisualLine(sender) { super.moveToEndOfLineAndModifySelection($0) }
    }

    // MARK: - Typewriter scrolling

    func typewriterScroll(animated: Bool) {
        guard let scroll = enclosingScrollView, let rect = caretRect() else { return }
        let clip = scroll.contentView
        let viewport = clip.bounds.height
        guard viewport > 0 else { return }
        var target = rect.midY - viewport / 2
        let maxY = max(0, frame.height - viewport)
        target = max(0, min(target, maxY))
        if abs(target - clip.bounds.origin.y) < 0.5 { return }
        let origin = NSPoint(x: clip.bounds.origin.x, y: target)
        if animated && !GlassineTextView.reduceMotion {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.16
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(origin)
            }
        } else {
            clip.setBoundsOrigin(origin)
        }
        scroll.reflectScrolledClipView(clip)
    }

    // MARK: - Focus mode

    /// Scrolling is reading, so the dimming lifts and the whole page is there
    /// to read. It comes back with the next click or keystroke, wherever the
    /// caret lands. Only a hand on the wheel or trackpad counts — the tail of
    /// a flick doesn't re-lift focus that a keystroke just restored.
    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        guard config.focus, !focusLifted, event.momentumPhase == [],
              event.scrollingDeltaY != 0 || event.scrollingDeltaX != 0 else { return }
        focusLifted = true
        fadeOutFocusDimming()
    }

    /// Applies the dimming for the caret's position. `force` redoes everything
    /// at once (a theme change, a new document); `fadeIn` settles the dimming
    /// over the page gradually (focus mode just turned on, or returning after a
    /// scroll); otherwise only the paragraph the caret left and the one it
    /// entered change, crossfading.
    func updateFocusDimming(force: Bool, fadeIn: Bool = false) {
        guard let lm = layoutManager, let storage = textStorage else { return }
        let full = NSRange(location: 0, length: storage.length)
        guard config.focus, !focusLifted else {
            if lastFocusRange.location != NSNotFound || force {
                cancelMotions(.focus)
                lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
                lastFocusRange = NSRange(location: NSNotFound, length: 0)
            }
            return
        }
        let sel = selectedRange()
        let ns = storage.ns
        var focusRange = ns.paragraphRange(for: NSRange(location: sel.location, length: 0))
        if config.focusScope == .sentence {
            var found: NSRange?
            ns.enumerateSubstrings(in: focusRange, options: [.bySentences, .substringNotRequired]) { _, r, enclosing, stop in
                if NSLocationInRange(sel.location, enclosing) || sel.location == enclosing.upperBoundValue {
                    found = r
                    stop.pointee = true
                }
            }
            if let f = found { focusRange = f }
        }
        guard force || fadeIn || !NSEqualRanges(focusRange, lastFocusRange) else { return }
        let previous = lastFocusRange
        lastFocusRange = focusRange
        cancelMotions(.focus)
        let before = NSRange(location: 0, length: focusRange.location)
        let after = NSRange(location: focusRange.upperBoundValue, length: max(0, storage.length - focusRange.upperBoundValue))
        if fadeIn {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            run(.focus, duration: 0.28, step: { [weak self] k in
                self?.applyDim(k, to: before)
                self?.applyDim(k, to: after)
            })
        } else if force || previous.location == NSNotFound {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            applyDim(1, to: before)
            applyDim(1, to: after)
        } else {
            // The caret moved: what it left goes quiet, what it entered lights up,
            // and the rest of the page stays as it was.
            let newlyDimmed = Self.subtract(previous, focusRange).map { $0.clamped(to: storage.length) }.filter { $0.length > 0 }
            let newlyLit = Self.subtract(focusRange, previous).map { $0.clamped(to: storage.length) }.filter { $0.length > 0 }
            guard !newlyDimmed.isEmpty else {
                for r in newlyLit { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r) }
                return
            }
            run(.focus, duration: 0.22, step: { [weak self] k in
                for r in newlyDimmed { self?.applyDim(k, to: r) }
                for r in newlyLit { self?.applyDim(1 - k, to: r) }
            }, finish: { [weak self] in
                guard let self, let lm = self.layoutManager, let storage = self.textStorage else { return }
                for r in newlyLit { lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r.clamped(to: storage.length)) }
            })
        }
    }

    /// The dimming lifts from the whole page — after a scroll, or when focus
    /// mode is turned off — over a beat rather than at once.
    private func fadeOutFocusDimming() {
        guard let lm = layoutManager, let storage = textStorage else { return }
        cancelMotions(.focus)
        let full = NSRange(location: 0, length: storage.length)
        guard lastFocusRange.location != NSNotFound else {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: full)
            return
        }
        let focus = lastFocusRange.clamped(to: storage.length)
        let before = NSRange(location: 0, length: focus.location)
        let after = NSRange(location: focus.upperBoundValue, length: max(0, storage.length - focus.upperBoundValue))
        lastFocusRange = NSRange(location: NSNotFound, length: 0)
        run(.focus, duration: 0.28, step: { [weak self] k in
            self?.applyDim(1 - k, to: before)
            self?.applyDim(1 - k, to: after)
        }, finish: { [weak self] in
            guard let self, let lm = self.layoutManager, let storage = self.textStorage else { return }
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        })
    }

    /// Dims a range by `k`: 0 leaves it as styled, 1 is fully dimmed. The rest
    /// of the page keeps its styling — headings, syntax marks, links, code,
    /// quotes — each colour going quiet in its own hue rather than all of them
    /// collapsing into one, so the shape of the document stays readable.
    private func applyDim(_ k: CGFloat, to range: NSRange) {
        guard let lm = layoutManager, let storage = textStorage else { return }
        let range = range.clamped(to: storage.length)
        guard range.length > 0 else { return }
        if k <= 0 {
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            return
        }
        let floor = CGFloat(max(0, min(1, config.focusDimming)))
        let body = config.theme.text.nsColor
        storage.enumerateAttribute(.foregroundColor, in: range, options: []) { value, run, _ in
            let color = (value as? NSColor) ?? body
            lm.addTemporaryAttribute(.foregroundColor, value: Self.dimmed(color, amount: k, floor: floor), forCharacterRange: run)
        }
    }

    /// The same colour, stepped back by `amount`: at 1, saturation down to 60%
    /// and alpha down to the focus-dimming setting (over dark glass that reads
    /// as darker; over paper, lighter).
    private static func dimmed(_ color: NSColor, amount k: CGFloat, floor: CGFloat) -> NSColor {
        let alphaScale = 1 - k * (1 - floor)
        guard let c = color.usingColorSpace(.deviceRGB) else { return color.withAlphaComponent(color.alphaComponent * alphaScale) }
        var h: CGFloat = 0, s: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 1
        c.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        return NSColor(hue: h, saturation: s * (1 - 0.4 * k), brightness: b, alpha: a * alphaScale)
    }

    /// The parts of `a` that are not in `b`.
    private static func subtract(_ a: NSRange, _ b: NSRange) -> [NSRange] {
        guard a.length > 0 else { return [] }
        let inter = NSIntersectionRange(a, b)
        guard inter.length > 0 else { return [a] }
        var out: [NSRange] = []
        if inter.location > a.location { out.append(NSRange(location: a.location, length: inter.location - a.location)) }
        if inter.upperBoundValue < a.upperBoundValue { out.append(NSRange(location: inter.upperBoundValue, length: a.upperBoundValue - inter.upperBoundValue)) }
        return out
    }

    // MARK: - Motion

    /// The small animations the text system cannot do on its own — a strike
    /// sweeping across a finished task, a paragraph going quiet as the caret
    /// leaves it, a line fading out and back in as it sinks — driven by one
    /// timer, eased out, and skipped altogether under Reduce Motion.
    private enum MotionKind { case focus, task }
    private struct Motion {
        let kind: MotionKind
        let start: CFTimeInterval
        let duration: CFTimeInterval
        let step: (CGFloat) -> Void
        let finish: () -> Void
    }
    private var motions: [Motion] = []
    private var motionTimer: Timer?

    private func run(_ kind: MotionKind, duration: CFTimeInterval, step: @escaping (CGFloat) -> Void, finish: @escaping () -> Void = {}) {
        if GlassineTextView.reduceMotion { step(1); finish(); return }
        step(0)
        motions.append(Motion(kind: kind, start: CACurrentMediaTime(), duration: duration, step: step, finish: finish))
        if motionTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tickMotions() }
            RunLoop.main.add(timer, forMode: .common)
            motionTimer = timer
        }
    }

    private func cancelMotions(_ kind: MotionKind) {
        motions.removeAll { $0.kind == kind }
        if motions.isEmpty { motionTimer?.invalidate(); motionTimer = nil }
    }

    private func tickMotions() {
        let now = CACurrentMediaTime()
        var live: [Motion] = []
        var done: [Motion] = []
        for m in motions {
            let t = CGFloat(min(1, max(0, (now - m.start) / m.duration)))
            m.step(1 - pow(1 - t, 3))
            if t >= 1 { done.append(m) } else { live.append(m) }
        }
        motions = live
        done.forEach { $0.finish() }
        if motions.isEmpty { motionTimer?.invalidate(); motionTimer = nil }
    }

    /// A soft ring that swells out from a range and fades — a checkbox toggled,
    /// a date capsule appearing, a link made — then removes itself.
    func pulse(charRange: NSRange, color: NSColor, scale: CGFloat, duration: CFTimeInterval) {
        guard !GlassineTextView.reduceMotion, let lm = layoutManager, let tc = textContainer, let host = layer,
              let storage = textStorage else { return }
        let range = charRange.clamped(to: storage.length)
        guard range.length > 0 else { return }
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var rect = lm.boundingRect(forGlyphRange: glyphs, in: tc)
        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        rect = rect.insetBy(dx: -3, dy: -2)
        let ring = CALayer()
        ring.frame = rect
        ring.cornerRadius = min(7, rect.height / 2)
        ring.borderColor = color.withAlphaComponent(0.9).cgColor
        ring.borderWidth = 1.5
        ring.backgroundColor = color.withAlphaComponent(0.14).cgColor
        ring.zPosition = 8
        host.addSublayer(ring)
        let grow = CABasicAnimation(keyPath: "transform.scale")
        grow.fromValue = 1
        grow.toValue = scale
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let group = CAAnimationGroup()
        group.animations = [grow, fade]
        group.duration = duration
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.isRemovedOnCompletion = false
        group.fillMode = .forwards
        CATransaction.begin()
        CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
        ring.add(group, forKey: "pulse")
        CATransaction.commit()
    }

    /// Fades the words in a range between visible and not, by way of the
    /// temporary colour the layout manager draws with.
    private func fade(_ range: NSRange, from: CGFloat, to: CGFloat, duration: CFTimeInterval, finish: @escaping () -> Void = {}) {
        run(.task, duration: duration, step: { [weak self] p in
            guard let self, let lm = self.layoutManager, let storage = self.textStorage else { return }
            let r = range.clamped(to: storage.length)
            guard r.length > 0 else { return }
            let alpha = from + (to - from) * p
            let body = self.config.theme.text.nsColor
            storage.enumerateAttribute(.foregroundColor, in: r, options: []) { value, run, _ in
                let c = (value as? NSColor) ?? body
                lm.addTemporaryAttribute(.foregroundColor, value: c.withAlphaComponent(c.alphaComponent * alpha), forCharacterRange: run)
            }
            // A finished task's strike fades with its words.
            if let glm = lm as? GlassineLayoutManager {
                storage.enumerateAttribute(TaskBox.doneKey, in: r, options: []) { value, run, _ in
                    if value != nil { glm.strikeAlpha[run.location] = alpha }
                }
                glm.invalidateDisplay(forCharacterRange: r)
            }
        }, finish: { [weak self] in
            if let self, let lm = self.layoutManager, let storage = self.textStorage {
                let r = range.clamped(to: storage.length)
                lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r)
                if let glm = lm as? GlassineLayoutManager {
                    glm.strikeAlpha.removeAll()
                    glm.invalidateDisplay(forCharacterRange: r)
                }
            }
            finish()
        })
    }

    /// A task checked off: the box pulses, and the strike sweeps across the
    /// words over half a second while they fade to the muted colour.
    private func animateCompletion(boxAt boxRange: NSRange) {
        guard let storage = textStorage else { return }
        pulse(charRange: boxRange, color: config.theme.accent.nsColor, scale: 1.7, duration: 0.45)
        // The struck text begins after the box and its space; the styler marks it.
        let paragraph = (storage.ns).paragraphRange(for: boxRange)
        var probe = boxRange.upperBoundValue
        var doneRange = NSRange(location: NSNotFound, length: 0)
        while probe < paragraph.upperBoundValue {
            var r = NSRange(location: 0, length: 0)
            if storage.attribute(TaskBox.doneKey, at: probe, longestEffectiveRange: &r, in: paragraph) != nil { doneRange = r; break }
            probe += 1
        }
        guard doneRange.location != NSNotFound, doneRange.length > 0 else { return }
        let start = doneRange.location
        let from = config.theme.text.nsColor
        let muted = config.theme.syntax.nsColor
        run(.task, duration: 0.5, step: { [weak self] p in
            guard let self, let lm = self.layoutManager as? GlassineLayoutManager, let storage = self.textStorage else { return }
            let r = doneRange.clamped(to: storage.length)
            lm.strikeProgress[start] = p
            lm.addTemporaryAttribute(.foregroundColor, value: from.blended(withFraction: p, of: muted) ?? muted, forCharacterRange: r)
            lm.invalidateDisplay(forCharacterRange: r)
        }, finish: { [weak self] in
            guard let self, let lm = self.layoutManager as? GlassineLayoutManager, let storage = self.textStorage else { return }
            let r = doneRange.clamped(to: storage.length)
            lm.strikeProgress[start] = nil
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: r)
            lm.invalidateDisplay(forCharacterRange: r)
            self.updateFocusDimming(force: true)
        })
    }

    /// A task reopened: a quieter pulse, and the words brighten back.
    private func animateReopen(boxAt boxRange: NSRange) {
        guard let storage = textStorage else { return }
        pulse(charRange: boxRange, color: config.theme.syntax.nsColor, scale: 1.4, duration: 0.3)
        let paragraph = (storage.ns).paragraphRange(for: boxRange)
        let rest = NSRange(location: boxRange.upperBoundValue, length: max(0, paragraph.upperBoundValue - boxRange.upperBoundValue))
        guard rest.length > 0 else { return }
        let muted = config.theme.syntax.nsColor
        let body = config.theme.text.nsColor
        run(.task, duration: 0.3, step: { [weak self] p in
            guard let self, let lm = self.layoutManager, let storage = self.textStorage else { return }
            lm.addTemporaryAttribute(.foregroundColor, value: muted.blended(withFraction: p, of: body) ?? body, forCharacterRange: rest.clamped(to: storage.length))
        }, finish: { [weak self] in
            guard let self, let lm = self.layoutManager, let storage = self.textStorage else { return }
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: rest.clamped(to: storage.length))
            self.updateFocusDimming(force: true)
        })
    }

    // MARK: - Smooth caret

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        // Intentionally empty: the caret is drawn by `caretLayer` and its shape.
    }

    override func updateInsertionPointStateAndRestartTimer(_ restartFlag: Bool) {
        super.updateInsertionPointStateAndRestartTimer(restartFlag)
        let justEdited = pendingEditRange != nil || CACurrentMediaTime() - lastEditAt < 0.05
        updateCaret(animated: config.smoothWhileTyping || !justEdited)
    }

    private func caretFont(at location: Int) -> NSFont {
        guard let storage = textStorage, storage.length > 0 else {
            return (typingAttributes[.font] as? NSFont) ?? config.bodyFont
        }
        let idx = min(max(0, location - 1), storage.length - 1)
        // Use the following character's font at the very start of a paragraph.
        let ns = storage.ns
        let useNext = location == 0 || (location < storage.length && ns.character(at: idx) == 10)
        let probe = useNext ? min(location, storage.length - 1) : idx
        return (storage.attribute(.font, at: probe, effectiveRange: nil) as? NSFont) ?? config.bodyFont
    }

    /// Insertion point rectangle in view coordinates (TextKit 1).
    func caretRect() -> CGRect? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return nil }
        let sel = selectedRange()
        let loc = sel.location
        let length = storage.length
        let font = caretFont(at: loc)
        let glyphHeight = (font.ascender - font.descender).rounded(.up)
        var rect: CGRect

        if length == 0 || loc >= length {
            let extra = lm.extraLineFragmentRect
            if length == 0 || (extra != .zero && lm.numberOfGlyphs > 0 && (storage.ns).hasSuffix("\n")) {
                // Empty document, or caret on the empty line after a trailing newline.
                let line = extra != .zero ? extra : CGRect(x: 0, y: 0, width: 1, height: config.bodyLineHeight)
                let y = line.minY + ((line.height - glyphHeight) / 2).rounded()
                rect = CGRect(x: line.minX + tc.lineFragmentPadding, y: y, width: 1, height: glyphHeight)
            } else {
                // After the last glyph.
                let g = max(0, lm.numberOfGlyphs - 1)
                let line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                let glyphRect = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
                let baseline = lm.location(forGlyphAt: g).y
                rect = CGRect(x: glyphRect.maxX, y: line.minY + baseline - font.ascender, width: 1, height: glyphHeight)
            }
        } else {
            var g = lm.glyphIndexForCharacter(at: loc)
            var line = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            var x = line.minX + lm.location(forGlyphAt: g).x
            if selectionAffinity == .upstream && loc > 0 {
                let pg = lm.glyphIndexForCharacter(at: loc - 1)
                let prevLine = lm.lineFragmentRect(forGlyphAt: pg, effectiveRange: nil)
                let ns = storage.ns
                if prevLine.minY != line.minY && ns.character(at: loc - 1) != 10 {
                    // Caret sits at the end of the previous (soft-wrapped) line.
                    g = pg
                    line = prevLine
                    x = lm.boundingRect(forGlyphRange: NSRange(location: pg, length: 1), in: tc).maxX
                }
            }
            let baseline = lm.location(forGlyphAt: g).y
            rect = CGRect(x: x, y: line.minY + baseline - font.ascender, width: 1, height: glyphHeight)
        }

        rect.origin.x += textContainerOrigin.x
        rect.origin.y += textContainerOrigin.y
        rect.size.width = config.caretWidth
        rect.size.height = glyphHeight + 2
        rect.origin.y -= 1
        let scale = window?.backingScaleFactor ?? 2
        rect.origin.x = (rect.origin.x * scale).rounded() / scale
        rect.origin.y = (rect.origin.y * scale).rounded() / scale
        return rect
    }

    func updateCaret(animated: Bool) {
        guard !isUpdatingCaret else { return }
        isUpdatingCaret = true
        defer { isUpdatingCaret = false }

        let shouldShow = window?.isKeyWindow == true
            && window?.firstResponder === self
            && selectedRange().length == 0
            && isEditable
        guard shouldShow, let rect = caretRect() else {
            hideCaret()
            return
        }
        let wasVisible = caretVisible
        caretVisible = true
        let previous = lastCaretRect
        let moved = !rect.equalTo(lastCaretRect)
        lastCaretRect = rect

        let animate = animated && wasVisible && moved && config.smoothCaret && !GlassineTextView.reduceMotion && !suppressAnimationOnce
        // Typing that carries the caret to another line — a word wrapping at
        // the margin, a Return — gets a quarter more glide: the long diagonal
        // back to the left is a bigger move than a step to the next letter,
        // and the extra beat lets it read as one motion rather than a jump.
        let typedToAnotherLine = moved && wasVisible && abs(rect.minY - previous.minY) > 1
            && (pendingEditRange != nil || CACurrentMediaTime() - lastEditAt < 0.05)
        // Sublayers of a flipped NSView's backing layer use the view's own (top-down)
        // coordinates, whatever `isGeometryFlipped` reports.
        let layerRect = rect
        if moved { cancelTrick() }
        CATransaction.begin()
        if animate {
            CATransaction.setAnimationDuration(config.caretDuration * (typedToAnotherLine ? 1.25 : 1))
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.25, 0.8, 0.3, 1.0))
        } else {
            CATransaction.setDisableActions(true)
        }
        caretLayer.frame = layerRect
        if caretTrickLayer.bounds.size != rect.size {
            caretTrickLayer.bounds = CGRect(origin: .zero, size: rect.size)
            caretTrickLayer.position = CGPoint(x: rect.width / 2, y: rect.height / 2)
        }
        layoutCaretShape(in: rect)
        CATransaction.commit()

        if moved || !wasVisible {
            restartBlink()
            scheduleTrick()
        }
    }

    private func setCaretScale(_ scale: CGFloat) {
        for l in [caretLayer, caretTrickLayer, caretShapeLayer, caretFaintLayer, caretFaintMask] { l.contentsScale = scale }
    }

    private struct CaretGeometryKey: Equatable {
        var shape: CaretShape
        var width: CGFloat
        var height: CGFloat
        var baseline: CGFloat
        var slot: CGFloat
    }

    /// The shape, fitted to the bar the caret would be: rebuilt only when the
    /// shape, the bar's size or (for a ghost) the next character's width has
    /// changed. Inside the caller's transaction, so a change of size glides
    /// along with the box.
    private func layoutCaretShape(in rect: CGRect) {
        let shape = config.caretShape
        let font = caretFont(at: selectedRange().location)
        let key = CaretGeometryKey(shape: shape, width: rect.width, height: rect.height,
                                   baseline: font.ascender + 1, slot: shape == .ghost ? nextSlotWidth() : 0)
        guard key != caretGeometryKey else { return }
        caretGeometryKey = key
        let g = shape.geometry(barWidth: key.width, height: key.height, baseline: key.baseline, slot: key.slot)
        // The sublayers are larger than the box on every side, so the pieces
        // that reach past the bar are never at the mercy of a clip.
        let reach = GlassineTextView.caretReach
        var shift = CGAffineTransform(translationX: reach, y: reach)
        let frame = CGRect(x: -reach, y: -reach, width: key.width + 2 * reach, height: key.height + 2 * reach)
        caretShapeLayer.frame = frame
        caretFaintLayer.frame = frame
        caretFaintMask.frame = CGRect(origin: .zero, size: frame.size)
        caretShapeLayer.path = g.solid.copy(using: &shift)
        let tint = config.theme.caretColor
        if let faint = g.faint?.copy(using: &shift) {
            caretFaintMask.path = faint
            if g.fades {
                // From nothing at the far end of the piece to its full strength at the bar.
                let box = faint.boundingBox
                caretFaintLayer.colors = [tint.withAlphaComponent(0).cgColor, tint.withAlphaComponent(CaretShape.fadePeakAlpha).cgColor]
                caretFaintLayer.startPoint = CGPoint(x: box.minX / frame.width, y: 0.5)
                caretFaintLayer.endPoint = CGPoint(x: box.maxX / frame.width, y: 0.5)
            } else {
                let flat = tint.withAlphaComponent(CaretShape.faintAlpha).cgColor
                caretFaintLayer.colors = [flat, flat]
            }
            caretFaintLayer.isHidden = false
        } else {
            caretFaintLayer.isHidden = true
        }
        caretLayer.shadowOpacity = g.halo ? 0.9 : 0
    }

    /// The width of the character after the caret, for a shape that sits
    /// over it, or a stand-in — half an em — at the end of a line, before a
    /// tab, or where the next glyph is one of the hidden marks.
    private func nextSlotWidth() -> CGFloat {
        let fallback = (config.fontSize * 0.5).rounded()
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage else { return fallback }
        let loc = selectedRange().location
        guard loc < storage.length else { return fallback }
        let ch = (storage.ns).character(at: loc)
        guard ch != 10, ch != 9 else { return fallback }
        let g = lm.glyphIndexForCharacter(at: loc)
        if selectionAffinity == .upstream, loc > 0 {
            // At the end of a wrapped line the next character is on the line below.
            let pg = lm.glyphIndexForCharacter(at: loc - 1)
            if lm.lineFragmentRect(forGlyphAt: pg, effectiveRange: nil).minY != lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil).minY {
                return fallback
            }
        }
        guard lm.propertyForGlyph(at: g) != .null else { return fallback }
        let width = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc).width
        return width > 1 ? width : fallback
    }

    private func hideCaret() {
        guard caretVisible || caretLayer.opacity != 0 else { return }
        caretVisible = false
        blinkWork?.cancel()
        cancelTrick()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caretLayer.removeAllAnimations()
        caretLayer.opacity = 0
        CATransaction.commit()
    }

    private func restartBlink() {
        blinkWork?.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caretLayer.removeAnimation(forKey: "blink")
        caretLayer.opacity = 1
        CATransaction.commit()
        guard config.caretBlink != .none else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.caretVisible else { return }
            let anim = CAKeyframeAnimation(keyPath: "opacity")
            switch self.config.caretBlink {
            case .soft:
                anim.values = [1.0, 1.0, 0.12, 0.12, 1.0]
                anim.keyTimes = [0, 0.35, 0.55, 0.75, 1.0]
                anim.calculationMode = .cubic
                anim.duration = 1.25
            case .hard:
                anim.values = [1.0, 1.0, 0.0, 0.0]
                anim.keyTimes = [0, 0.5, 0.5, 1.0]
                anim.calculationMode = .discrete
                anim.duration = 1.0
            case .none:
                return
            }
            anim.repeatCount = .infinity
            self.caretLayer.add(anim, forKey: "blink")
        }
        blinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    // MARK: - Idle tricks

    /// What the caret gets up to while nobody is typing: a few seconds after
    /// it last moved it does one of these, and another every several seconds
    /// until it moves again. Never the same one twice running. Any keystroke,
    /// click or move ends the show at once.
    enum CaretTrick: String, CaseIterable {
        case hop, bounce, flip, wiggle, stretch, lean

        /// Runs the trick on the layer and says how long it takes. The layer
        /// pivots on its centre; y grows downward, so "up" is negative.
        @discardableResult
        func run(on layer: CALayer, height: CGFloat) -> TimeInterval {
            let up = -max(8, height * 0.9)
            let easeOut = CAMediaTimingFunction(name: .easeOut)
            let easeIn = CAMediaTimingFunction(name: .easeIn)
            let ease = CAMediaTimingFunction(name: .easeInEaseOut)
            let linear = CAMediaTimingFunction(name: .linear)
            let duration: TimeInterval
            let anims: [CAKeyframeAnimation]
            switch self {
            case .hop:
                // Crouch, jump, land with a squash.
                duration = 0.8
                anims = [
                    Self.frames("transform.translation.y", [0, up, 0, 0], [0, 0.4, 0.8, 1], [easeOut, easeIn, linear]),
                    Self.frames("transform.scale.y", [1, 0.78, 1.12, 1, 1, 0.8, 1], [0, 0.08, 0.28, 0.5, 0.8, 0.88, 1]),
                ]
            case .bounce:
                // Three, each smaller, like a dropped ball.
                duration = 1.15
                anims = [
                    Self.frames("transform.translation.y", [0, up, 0, up * 0.5, 0, up * 0.22, 0, 0],
                                [0, 0.2, 0.4, 0.56, 0.72, 0.82, 0.92, 1],
                                [easeOut, easeIn, easeOut, easeIn, easeOut, easeIn, linear]),
                    Self.frames("transform.scale.y", [1, 0.78, 1, 1, 0.84, 1, 1, 0.9, 1, 1, 0.94, 1, 1],
                                [0, 0.04, 0.1, 0.38, 0.42, 0.46, 0.7, 0.73, 0.76, 0.905, 0.925, 0.945, 1]),
                ]
            case .flip:
                // A cartwheel in the air.
                duration = 0.95
                anims = [
                    Self.frames("transform.translation.y", [0, up * 1.2, 0, 0], [0, 0.42, 0.84, 1], [easeOut, easeIn, linear]),
                    Self.frames("transform.rotation.z", [0, .pi * 2, .pi * 2], [0, 0.84, 1], [ease, linear]),
                ]
            case .wiggle:
                // A shake of the head.
                duration = 0.75
                anims = [
                    Self.frames("transform.rotation.z", [0, 0.26, -0.22, 0.17, -0.11, 0.05, 0],
                                [0, 0.15, 0.32, 0.5, 0.68, 0.85, 1], cubic: true),
                ]
            case .stretch:
                // A yawn: tall, held, settled.
                duration = 1.0
                anims = [
                    Self.frames("transform.scale.y", [1, 1.38, 1.38, 0.9, 1.04, 1], [0, 0.3, 0.5, 0.75, 0.9, 1], cubic: true),
                ]
            case .lean:
                // A look ahead at the next word.
                duration = 0.95
                anims = [
                    Self.frames("transform.rotation.z", [0, 0.32, 0.32, 0], [0, 0.3, 0.65, 1], [ease, linear, ease]),
                    Self.frames("transform.translation.x", [0, 6, 6, 0], [0, 0.3, 0.65, 1], [ease, linear, ease]),
                ]
            }
            for a in anims {
                a.duration = duration
                layer.add(a, forKey: "trick.\(a.keyPath ?? "")")
            }
            return duration
        }

        private static func frames(_ keyPath: String, _ values: [CGFloat], _ times: [Double],
                                   _ timing: [CAMediaTimingFunction]? = nil, cubic: Bool = false) -> CAKeyframeAnimation {
            let a = CAKeyframeAnimation(keyPath: keyPath)
            a.values = values
            a.keyTimes = times.map { NSNumber(value: $0) }
            if cubic { a.calculationMode = .cubic } else if let timing { a.timingFunctions = timing }
            a.isRemovedOnCompletion = true
            return a
        }
    }

    /// The next trick — two and a half to four seconds after the caret settles,
    /// four to nine between one and the next — unless the caret moves first.
    /// The self-photographing mode can ask for a particular trick at a
    /// particular moment: `-glassine.trickAfter 2 -glassine.trick flip`.
    /// A self-shot's fixed wait before a trick (`-glassine.trickAfter`), read once.
    private static let trickAfterOverride: TimeInterval? = UserDefaults.standard.string(forKey: "glassine.trickAfter").flatMap(Double.init)

    private func scheduleTrick(after delay: TimeInterval? = nil) {
        trickWork?.cancel()
        trickWork = nil
        guard config.caretTricks, !GlassineTextView.reduceMotion else { return }
        let work = DispatchWorkItem { [weak self] in self?.performTrick() }
        trickWork = work
        let wait = delay ?? Self.trickAfterOverride ?? .random(in: 2.5...4)
        ScreenshotMode.note("trick in \(wait)s")
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: work)
    }

    private func cancelTrick() {
        trickWork?.cancel()
        trickWork = nil
        guard caretTrickLayer.animationKeys()?.isEmpty == false else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caretTrickLayer.removeAllAnimations()
        CATransaction.commit()
    }

    private func performTrick() {
        trickWork = nil
        ScreenshotMode.note("trick? visible=\(caretVisible) key=\(window?.isKeyWindow ?? false) first=\(window?.firstResponder === self) on=\(config.caretTricks) reduce=\(GlassineTextView.reduceMotion)")
        guard caretVisible, window?.isKeyWindow == true, window?.firstResponder === self,
              config.caretTricks, !GlassineTextView.reduceMotion else { return }
        var choices = CaretTrick.allCases
        if let last = lastTrick, choices.count > 1 { choices.removeAll { $0 == last } }
        let asked = UserDefaults.standard.string(forKey: "glassine.trick").flatMap(CaretTrick.init(rawValue:))
        guard let trick = asked ?? choices.randomElement() else { return }
        lastTrick = trick
        // Steady while it performs: a flip at the low ebb of a blink would go unseen.
        blinkWork?.cancel()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        caretLayer.removeAnimation(forKey: "blink")
        caretLayer.opacity = 1
        CATransaction.commit()
        let duration = trick.run(on: caretTrickLayer, height: caretLayer.bounds.height)
        ScreenshotMode.note("trick \(trick.rawValue) \(duration)s h=\(caretLayer.bounds.height) frame=\(caretLayer.frame) trick=\(caretTrickLayer.frame)")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak self] in
            guard let self, self.caretVisible else { return }
            self.restartBlink()
        }
        scheduleTrick(after: .random(in: 4...9))
    }

    override func mouseDown(with event: NSEvent) {
        closeSlashMenu()
        if event.clickCount == 1,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty,
           let handle = listHandle(at: event) {
            // Settled on mouse up: a click toggles or places the caret, a drag moves the item.
            listDrag = ListDrag(handle: handle, start: event.locationInWindow)
            return
        }
        if event.clickCount == 1,
           event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.shift).isEmpty,
           isInMargin(event) {
            // The glass beside the column is a handle for the window. Settled
            // on mouse up too: a press that moves carries the window, a press
            // that stays puts the caret where a click there always did.
            marginPress = event
            return
        }
        super.mouseDown(with: event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let press = marginPress {
            guard hypot(event.locationInWindow.x - press.locationInWindow.x,
                        event.locationInWindow.y - press.locationInWindow.y) >= 4 else { return }
            marginPress = nil
            ScreenshotMode.note("glass drag from the editor's margin")
            window?.performDrag(with: press)
            return
        }
        guard var drag = listDrag else { super.mouseDragged(with: event); return }
        if !drag.dragging {
            guard abs(event.locationInWindow.y - drag.start.y) >= 4 else { return }
            drag.dragging = true
            NSCursor.closedHand.push()
        }
        _ = autoscroll(with: event)
        showDropTarget(for: drag.handle, at: event)
        listDrag = drag
    }

    override func mouseUp(with event: NSEvent) {
        if let press = marginPress {
            marginPress = nil
            placeCaret(from: press)
            return
        }
        guard let drag = listDrag else { super.mouseUp(with: event); return }
        listDrag = nil
        if drag.dragging {
            NSCursor.pop()
            hideDropTarget()
            dropListItem(handleAt: drag.handle.index, toward: linePosition(at: event))
            return
        }
        switch drag.handle {
        case .box(let index):
            toggleTaskBox(at: index)
        case .marker:
            let index = characterIndexForInsertion(at: convert(event.locationInWindow, from: nil))
            setSelectedRange(NSRange(location: index, length: 0))
        }
    }

    // MARK: - Pictures

    /// The pictures a pasteboard holds — image files, or a picture as data
    /// — written into the library and set on lines of their own. False when
    /// it holds none, so the paste goes on as text.
    @discardableResult
    func insertPictures(from pb: NSPasteboard) -> Bool {
        let files = ImageEmbed.imageFileURLs(on: pb)
        if !files.isEmpty { return insertPictures(fileURLs: files) }
        guard let picture = ImageEmbed.imageData(on: pb) else { return false }
        return insertPicture(data: picture.data, ext: picture.ext)
    }

    /// File → Insert Image… and `/image`: the pictures chosen in a panel.
    @objc func insertImage(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.message = "The picture is copied into the library's Images folder and set on its own line."
        panel.prompt = "Insert"
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        insertPictures(fileURLs: panel.urls)
        window?.makeFirstResponder(self)
    }

    /// Where a picture pasted into this page is written, and the page's
    /// own file to write the link relative to. A page from outside the
    /// library keeps its pictures beside it.
    private var pictureHome: (document: URL, folder: URL)? {
        guard let document = styler.documentURL else { return nil }
        let folder = ImageEmbed.targetFolder(for: document, libraryRoot: styler.libraryRoot, isLoose: styler.libraryRoot == nil)
        return (document, folder)
    }

    /// Image files, copied into the library — one already inside it is
    /// linked where it is — and set on lines of their own, in order.
    @discardableResult
    func insertPictures(fileURLs: [URL]) -> Bool {
        guard let home = pictureHome else { return false }
        let fm = FileManager.default
        let root = styler.libraryRoot?.standardizedFileURL.path
        var lines: [String] = []
        for source in fileURLs {
            let inside = root.map { source.standardizedFileURL.path.hasPrefix($0 + "/") } ?? false
            var target = source
            if !inside {
                try? fm.createDirectory(at: home.folder, withIntermediateDirectories: true)
                let stem = source.deletingPathExtension().lastPathComponent.sanitizedFileStem
                    .lowercased().replacingOccurrences(of: " ", with: "-")
                target = ImageEmbed.newFileURL(in: home.folder, documentTitle: "", ext: source.pathExtension.lowercased(), preferredStem: stem)
                do { try fm.copyItem(at: source, to: target) } catch { continue }
            }
            lines.append("![](\(ImageEmbed.relativePath(to: target, fromDocumentAt: home.document)))")
        }
        guard !lines.isEmpty else { return false }
        setPictureLines(lines)
        return true
    }

    /// A picture as data — a screenshot, a copy out of another app — written
    /// as a file of its own, named for the page and the moment, and shown
    /// at once: the store holds it while the write lands.
    @discardableResult
    func insertPicture(data: Data, ext: String) -> Bool {
        guard let home = pictureHome else { return false }
        try? FileManager.default.createDirectory(at: home.folder, withIntermediateDirectories: true)
        let title = home.document.deletingPathExtension().lastPathComponent
        let target = ImageEmbed.newFileURL(in: home.folder, documentTitle: title, ext: ext)
        ImageStore.shared.prime(target, data: data)
        DispatchQueue.global(qos: .userInitiated).async {
            try? data.write(to: target, options: .atomic)
            DispatchQueue.main.async {
                ImageStore.shared.settle(target)
                NotificationCenter.default.post(name: ImageStore.loaded, object: target)
            }
        }
        setPictureLines(["![](\(ImageEmbed.relativePath(to: target, fromDocumentAt: home.document)))"])
        return true
    }

    /// Image lines set as paragraphs of their own — a blank line on each side
    /// where there is not one already, so that in any Markdown app the picture
    /// is a block and not the tail of the line above — in place of an empty
    /// line or after the line the caret is in, the caret on a fresh line a
    /// blank line under the last. One step for ⌘Z.
    private func setPictureLines(_ lines: [String]) {
        guard let storage = textStorage else { return }
        let ns = storage.ns
        let block = lines.joined(separator: "\n\n")
        func ch(_ i: Int) -> unichar? { i >= 0 && i < ns.length ? ns.character(at: i) : nil }
        var para = ns.paragraphRange(for: NSRange(location: selectedRange().location, length: 0))
        let hasNewline = para.length > 0 && ch(para.upperBoundValue - 1) == 10
        if hasNewline { para.length -= 1 }
        let empty = ns.substring(with: para).trimmingCharacters(in: .whitespaces).isEmpty
        var range = empty ? NSRange(location: para.location, length: para.length + (hasNewline ? 1 : 0))
                          : NSRange(location: para.upperBoundValue, length: 0)
        let at = range.location
        let prefix = at == 0 ? "" : ch(at - 1) == 10 ? (at == 1 || ch(at - 2) == 10 ? "" : "\n") : "\n\n"
        // One blank line after the caret's line is enough; a second is taken up.
        if ch(range.upperBoundValue) == 10, ch(range.upperBoundValue + 1) == 10 { range.length += 1 }
        let end = range.upperBoundValue
        let after = end >= ns.length || ch(end) == 10 ? "" : "\n"
        let lead = prefix + block + "\n\n"
        let text = lead + after
        guard shouldChangeText(in: range, replacementString: text) else { return }
        storage.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: range.location + lead.nsLength, length: 0))
        undoManager?.setActionName(lines.count == 1 ? "Insert Image" : "Insert Images")
        scrollRangeToVisible(selectedRange())
    }

    /// A picture has been decoded (or has landed on the disk): its lines are
    /// styled again, so one that was a link while the file was on its way
    /// becomes a picture, and drawn.
    private func pictureArrived(_ url: URL) {
        guard let storage = textStorage, let lm = layoutManager, storage.length > 0 else { return }
        var touched = false
        storage.enumerateAttribute(ImageEmbed.key, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let p = value as? ImageEmbed.Placement, p.url == url else { return }
            lm.invalidateDisplay(forCharacterRange: range)
            touched = true
        }
        if !touched {
            // Not placed yet — the file was not there when the line was styled.
            let sel = selectedRange()
            styler.restyleImages(storage)
            setSelectedRange(sel.clamped(to: storage.length))
            updateCaret(animated: false)
        }
    }

    // MARK: - The margins

    /// A press on the glass beside the column, waiting to be a click or a drag.
    private var marginPress: NSEvent?

    /// The pointer is on the margin: clear of the column of text on either
    /// side, with a few points of grace so a click just beside a line still
    /// lands in it. The band above the first line and below the last is
    /// part of the column, where a click goes to its ends.
    private func isInMargin(_ event: NSEvent) -> Bool {
        guard let tc = textContainer, !isHiddenOrHasHiddenAncestor else { return false }
        let p = convert(event.locationInWindow, from: nil)
        let left = textContainerInset.width
        let right = left + tc.containerSize.width
        let grace = DateToken.capsulePadding + 6
        return p.x < left - grace || p.x > right + grace
    }

    /// The caret where a click on the margin always put it: the nearest
    /// position on the line beside the pointer, or the selection stretched
    /// to it with ⇧ held.
    private func placeCaret(from press: NSEvent) {
        let index = characterIndexForInsertion(at: convert(press.locationInWindow, from: nil))
        if press.modifierFlags.contains(.shift) {
            let anchor = selectedRange()
            let lo = min(anchor.location, index), hi = max(anchor.upperBoundValue, index)
            setSelectedRange(NSRange(location: lo, length: hi - lo))
        } else {
            setSelectedRange(NSRange(location: index, length: 0))
        }
        window?.makeFirstResponder(self)
    }

    // MARK: - Task boxes and list handles

    private enum ListHandle {
        case box(Int), marker(Int)
        var index: Int { switch self { case .box(let i), .marker(let i): return i } }
    }

    private struct ListDrag {
        let handle: ListHandle
        let start: NSPoint
        var dragging = false
    }

    /// The character under the mouse, only when the pointer is really on its glyph.
    private func characterIndex(under event: NSEvent) -> Int? {
        guard let layoutManager, let textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        var fraction: CGFloat = 0
        let glyph = layoutManager.glyphIndex(for: point, in: textContainer, fractionOfDistanceThroughGlyph: &fraction)
        guard glyph < layoutManager.numberOfGlyphs else { return nil }
        // glyphIndex(for:) snaps to the nearest glyph; only count a click that is really on it.
        let rect = layoutManager.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: textContainer)
        guard rect.insetBy(dx: -2, dy: -1).contains(point) else { return nil }
        let index = layoutManager.characterIndexForGlyph(at: glyph)
        return index < storage.length ? index : nil
    }

    /// The task box or list marker under the mouse: what you click to toggle, or
    /// grab to move the item within its list.
    private func listHandle(at event: NSEvent) -> ListHandle? {
        guard let storage = textStorage, let index = characterIndex(under: event) else { return nil }
        if storage.attribute(TaskBox.attributeKey, at: index, effectiveRange: nil) != nil { return .box(index) }
        let ns = storage.ns
        let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
        let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)
        guard let marker = TaskReorder.markerRange(in: line), NSLocationInRange(index - lineRange.location, marker) else { return nil }
        return .marker(index)
    }

    /// `[ ]` ↔ `[x]` without moving the caret. Typing an x by hand still works, of course.
    /// The n-th task box toggled, as a click on it would — for the promo's self-shots.
    func toggleTask(ordinal: Int) {
        guard let storage = textStorage else { return }
        var seen = 0, hit: Int?
        storage.enumerateAttribute(TaskBox.attributeKey, in: NSRange(location: 0, length: storage.length)) { value, range, stop in
            guard value != nil else { return }
            if seen == ordinal { hit = range.location; stop.pointee = true }
            seen += 1
        }
        if let i = hit { toggleTaskBox(at: i) }
    }

    private func toggleTaskBox(at index: Int) {
        guard let storage = textStorage else { return }
        var range = NSRange(location: 0, length: 0)
        guard let checked = storage.attribute(TaskBox.attributeKey, at: index, longestEffectiveRange: &range,
                                              in: NSRange(location: 0, length: storage.length)) as? Bool,
              range.length == 3 else { return }
        let replacement = checked ? "[ ]" : "[x]"
        let selection = selectedRange()
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        guard shouldChangeText(in: range, replacementString: replacement) else { return }
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        setSelectedRange(selection.clamped(to: storage.length))
        if checked { animateReopen(boxAt: range) } else { animateCompletion(boxAt: range) }
        guard config.moveCompletedTasks else { return }
        if checked { riseUncheckedTask(boxAt: range.location) } else { scheduleSink(ofTaskAt: range.location) }
    }

    /// A task you check off waits a moment before sinking, so the check itself
    /// registers first. If the line is edited or unchecked meanwhile, it stays.
    private func scheduleSink(ofTaskAt location: Int) {
        guard let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let (lineIndex, _) = Self.line(containing: location, in: lines)
        let text = lines[lineIndex]
        pendingSinks[text]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSinks[text] = nil
            self.sinkTask(reading: text, near: lineIndex)
        }
        pendingSinks[text] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.sinkDelay, execute: work)
    }

    private func sinkTask(reading text: String, near line: Int) {
        guard config.moveCompletedTasks, let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let index: Int
        if line < lines.count, lines[line] == text { index = line }
        else if let found = lines.firstIndex(of: text) { index = found }
        else { return }
        guard let result = TaskReorder.afterToggle(lines: lines, at: index) else { return }
        guard result.movedTo != index else { return }
        // The line fades where it is, moves, and fades back in where it landed.
        let oldLine = NSRange(location: Self.charOffset(ofLine: index, in: lines), length: (text as NSString).length)
        let snapshot = storage.string
        fade(oldLine, from: 1, to: 0, duration: 0.16) { [weak self] in
            guard let self, let storage = self.textStorage else { return }
            guard storage.string == snapshot else { self.sinkTaskNow(reading: text, near: line); return }
            let caret = self.selectedRange().location
            guard self.apply(result, from: lines) else { return }
            self.setSelectedRange(NSRange(location: Self.carriedCaret(caret, from: lines, to: result), length: 0))
            let newLine = NSRange(location: Self.charOffset(ofLine: result.movedTo, in: result.lines),
                                  length: (result.lines[result.movedTo] as NSString).length)
            self.fade(newLine, from: 0, to: 1, duration: 0.32) { [weak self] in self?.updateFocusDimming(force: true) }
        }
    }

    /// The move without the fades, for when the text changed under them.
    private func sinkTaskNow(reading text: String, near line: Int) {
        guard config.moveCompletedTasks, let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let index: Int
        if line < lines.count, lines[line] == text { index = line }
        else if let found = lines.firstIndex(of: text) { index = found }
        else { return }
        guard let result = TaskReorder.afterToggle(lines: lines, at: index) else { return }
        let caret = selectedRange().location
        guard apply(result, from: lines) else { return }
        setSelectedRange(NSRange(location: Self.carriedCaret(caret, from: lines, to: result), length: 0))
    }

    /// An unchecked task rises straight away, back to where it came from.
    private func riseUncheckedTask(boxAt location: Int) {
        guard let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let (lineIndex, lineStart) = Self.line(containing: location, in: lines)
        let checkedForm = (lines[lineIndex] as NSString).replacingCharacters(in: NSRange(location: location - lineStart + 1, length: 1), with: "x")
        pendingSinks.removeValue(forKey: checkedForm)?.cancel()
        guard let result = TaskReorder.afterToggle(lines: lines, at: lineIndex) else { return }
        let caret = selectedRange().location
        guard apply(result, from: lines) else { return }
        setSelectedRange(NSRange(location: Self.carriedCaret(caret, from: lines, to: result), length: 0))
    }

    /// Where a caret ends up after a reorder permutes a block: on the same line
    /// (found by text) at the same column; text after the block shifts with any renumbering.
    private static func carriedCaret(_ caret: Int, from lines: [String], to result: TaskReorder.Result) -> Int {
        let bs = charOffset(ofLine: result.blockStart, in: lines)
        let be = charOffset(ofLine: result.blockEnd + 1, in: lines) - 1
        if caret < bs { return caret }
        if caret > be { return caret + (charOffset(ofLine: result.blockEnd + 1, in: result.lines) - charOffset(ofLine: result.blockEnd + 1, in: lines)) }
        let (li, lineStart) = line(containing: caret, in: lines)
        let text = lines[li], col = caret - lineStart
        var nth = 0
        for i in result.blockStart..<li where lines[i] == text { nth += 1 }
        var target = li
        for j in result.blockStart...result.blockEnd where result.lines[j] == text {
            if nth == 0 { target = j; break }
            nth -= 1
        }
        return charOffset(ofLine: target, in: result.lines) + min(col, (result.lines[target] as NSString).length)
    }

    private static func charOffset(ofLine line: Int, in lines: [String]) -> Int {
        lines.prefix(line).reduce(0) { $0 + ($1 as NSString).length + 1 }
    }

    // MARK: - Dragging list items

    /// Drops the item whose handle is at `handle` where the pointer is (`y` in
    /// line units, see `TaskReorder.Siblings`), leaving the caret on the handle.
    private func dropListItem(handleAt handle: Int, toward y: Double) {
        guard let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let (lineIndex, lineStart) = Self.line(containing: handle, in: lines)
        guard let result = TaskReorder.drag(lines: lines, itemLine: lineIndex, toward: y), apply(result, from: lines) else { return }
        let landed = Self.charOffset(ofLine: result.movedTo, in: result.lines) + (handle - lineStart)
        setSelectedRange(NSRange(location: min(landed, storage.length), length: 0))
    }

    /// Tints the item being dragged and draws a bar where it would land.
    private func showDropTarget(for handle: ListHandle, at event: NSEvent) {
        guard let storage = textStorage else { return }
        let lines = (storage.ns).components(separatedBy: "\n")
        let (lineIndex, _) = Self.line(containing: handle.index, in: lines)
        guard let siblings = TaskReorder.siblings(lines: lines, at: lineIndex) else { hideDropTarget(); return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragHighlight.frame = rect(forLines: siblings.spans[siblings.index], in: lines).insetBy(dx: -6, dy: -1)
        dragHighlight.opacity = 1
        let slot = siblings.slot(toward: linePosition(at: event))
        if slot == siblings.index {
            dropBar.opacity = 0
        } else {
            let dropLine = siblings.dropLine(for: slot)
            let y = dropLine == 0
                ? rect(forLines: 0...0, in: lines).minY
                : rect(forLines: (dropLine - 1)...(dropLine - 1), in: lines).maxY
            let x = rect(forCharacters: NSRange(location: handle.index, length: 1)).minX - 4
            let right = textContainerOrigin.x + (textContainer?.size.width ?? bounds.width)
            dropBar.frame = CGRect(x: x, y: y - 1.5, width: max(0, right - x), height: 3)
            dropBar.opacity = 1
        }
        CATransaction.commit()
    }

    private func hideDropTarget() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        dragHighlight.opacity = 0
        dropBar.opacity = 0
        CATransaction.commit()
    }

    /// Where the pointer is, in line units: the line under it plus how far down that line.
    private func linePosition(at event: NSEvent) -> Double {
        guard let storage = textStorage else { return 0 }
        let point = convert(event.locationInWindow, from: nil)
        let ns = storage.ns
        let index = min(characterIndexForInsertion(at: point), ns.length)
        let lineRange = ns.lineRange(for: NSRange(location: index, length: 0))
        let line = Self.lineNumber(before: lineRange.location, in: ns)
        let rect = rect(forCharacters: lineRange)
        guard rect.height > 0 else { return Double(line) + 0.5 }
        return Double(line) + Double(min(max((point.y - rect.minY) / rect.height, 0), 1))
    }

    /// The layout rectangle of a run of lines, in view coordinates.
    private func rect(forLines span: ClosedRange<Int>, in lines: [String]) -> CGRect {
        let start = lines[..<span.lowerBound].reduce(0) { $0 + ($1 as NSString).length + 1 }
        let length = lines[span].reduce(0) { $0 + ($1 as NSString).length + 1 } - 1
        return rect(forCharacters: NSRange(location: start, length: max(length, 0)))
    }

    private func rect(forCharacters range: NSRange) -> CGRect {
        guard let layoutManager, let textContainer else { return .zero }
        let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        var r = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        r.origin.x += textContainerOrigin.x
        r.origin.y += textContainerOrigin.y
        return r
    }

    /// The line holding character `location`, and where that line starts.
    private static func line(containing location: Int, in lines: [String]) -> (index: Int, start: Int) {
        var lineStart = 0
        for (i, l) in lines.enumerated() {
            let len = (l as NSString).length
            if location <= lineStart + len { return (i, lineStart) }
            lineStart += len + 1
        }
        return (max(lines.count - 1, 0), max(lineStart - (lines.last ?? "").utf16.count - 1, 0))
    }

    private static func lineNumber(before location: Int, in ns: NSString) -> Int {
        var count = 0, i = 0
        while i < location {
            let r = ns.range(of: "\n", options: [], range: NSRange(location: i, length: location - i))
            if r.location == NSNotFound { break }
            count += 1
            i = r.location + 1
        }
        return count
    }

    /// Replaces the lines a reorder changed, as one undoable edit.
    private func apply(_ result: TaskReorder.Result, from lines: [String]) -> Bool {
        guard let storage = textStorage else { return false }
        let blockStart = Self.charOffset(ofLine: result.blockStart, in: lines)
        let blockLength = Self.charOffset(ofLine: result.blockEnd + 1, in: lines) - 1 - blockStart
        let newBlock = result.lines[result.blockStart...result.blockEnd].joined(separator: "\n")
        let blockRange = NSRange(location: blockStart, length: blockLength)
        guard shouldChangeText(in: blockRange, replacementString: newBlock) else { return false }
        storage.replaceCharacters(in: blockRange, with: newBlock)
        didChangeText()
        return true
    }

    // MARK: - Diagnostics

    @objc func copyDebugInfo(_ sender: Any?) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(debugDescription, forType: .string)
    }

    override var debugDescription: String {
        let sel = selectedRange()
        let rect = caretRect().map { "\($0)" } ?? "nil"
        let clip = enclosingScrollView?.contentView.bounds ?? .zero
        return """
        editor
        selection: \(sel) affinity: \(selectionAffinity == .upstream ? "upstream" : "downstream")
        caretRect: \(rect) layerFrame: \(caretLayer.frame) opacity: \(caretLayer.opacity) visible: \(caretVisible)
        layerFlipped: \(layer?.isGeometryFlipped ?? false) firstResponder: \(window?.firstResponder === self) key: \(window?.isKeyWindow ?? false)
        textView frame: \(frame) inset: \(textContainerInset) container: \(textContainer?.containerSize ?? .zero)
        clip bounds: \(clip) length: \(textStorage?.length ?? -1) glyphs: \(layoutManager?.numberOfGlyphs ?? -1)
        extraLineFragment: \(layoutManager?.extraLineFragmentRect ?? .zero)
        config: font=\(config.fontFamily) \(config.fontSize)pt lh=\(config.lineHeightMultiple) col=\(config.columnWidth) top=\(config.topInset)
        caret: smooth=\(config.smoothCaret) dur=\(config.caretDuration) typing=\(config.smoothWhileTyping) blink=\(config.caretBlink) w=\(config.caretWidth) shape=\(config.caretShape) tricks=\(config.caretTricks)
        modes: typewriter=\(config.typewriter) focus=\(config.focus) reduceMotion=\(GlassineTextView.reduceMotion)
        """
    }

    // MARK: - Menu validation

    override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        let markdownActions: [Selector] = [
            #selector(markdownBold(_:)), #selector(markdownItalic(_:)), #selector(markdownCode(_:)),
            #selector(markdownStrike(_:)), #selector(markdownLink(_:)), #selector(markdownHeading1(_:)),
            #selector(markdownHeading2(_:)), #selector(markdownHeading3(_:)), #selector(markdownClearHeading(_:)),
            #selector(markdownToggleTask(_:)), #selector(markdownChip(_:)), #selector(copyDebugInfo(_:)),
        ]
        if let action = item.action, markdownActions.contains(action) { return isEditable }
        return super.validateUserInterfaceItem(item)
    }
}

// MARK: - Vertically centered lines

extension GlassineTextView: NSLayoutManagerDelegate {
    /// TextKit 1 puts the extra space from `lineHeightMultiple` above the glyphs.
    /// Shift the baseline so the text (and therefore the caret) sits centered in
    /// its line, the way Paper does.
    func layoutManager(_ layoutManager: NSLayoutManager,
                       shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<NSRect>,
                       lineFragmentUsedRect: UnsafeMutablePointer<NSRect>,
                       baselineOffset: UnsafeMutablePointer<CGFloat>,
                       in textContainer: NSTextContainer,
                       forGlyphRange glyphRange: NSRange) -> Bool {
        let multiple = config.lineHeightMultiple
        guard multiple > 1.0 else { return false }
        let used = lineFragmentUsedRect.pointee.height
        let natural = used / multiple
        let extra = used - natural
        guard extra > 0 else { return false }
        baselineOffset.pointee -= (extra / 2).rounded()
        return true
    }

    /// Hidden Markdown: a marker outside the sentence being written becomes a
    /// glyph that is not drawn and takes no room, so `**bold**` reads as bold
    /// and `# Title` as a title. A bullet's `-` is drawn as a bullet. The
    /// characters are all still there; only their glyphs change.
    ///
    /// A marker at the start of a paragraph — a heading's `## `, a quote's
    /// `>`, a task's `- ` — is a control glyph of no advance rather than a
    /// null glyph. The typesetter lays null glyphs at the start of a
    /// paragraph into the line before it, after that line's newline, and
    /// then counts that line as neither the end of its paragraph nor the
    /// start of the next: a heading pasted in lost the room above it, on
    /// both sides, until the caret's visit laid its line out again from its
    /// own boundary. A control glyph starts the paragraph's own line.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
                       properties props: UnsafePointer<NSLayoutManager.GlyphProperty>, characterIndexes: UnsafePointer<Int>,
                       font: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        guard glyphRange.length > 0, let storage = textStorage else { return 0 }
        let count = glyphRange.length
        let first = characterIndexes[0], last = characterIndexes[count - 1]
        let charRange = NSRange(location: first, length: last - first + 1)
        var hidden: [NSRange] = []
        var bullets: [NSRange] = []
        // A horizontal rule's dashes keep their glyphs and are simply not
        // drawn (the layout manager's drawGlyphs): as glyphs that took no
        // room, their line was measured differently by a full layout and by
        // a partial one, and the rule moved when the caret passed through.
        if config.hideSyntax {
            // The stretch whose marks show is the one updateSyntaxReveal
            // keeps; worked out afresh here it was found again for every
            // chunk of glyphs, a walk through the caret's paragraph each.
            let reveal = syntaxRevealRange.location == NSNotFound ? revealRange(in: storage) : syntaxRevealRange
            storage.enumerateAttribute(Syntax.hiddenKey, in: charRange, options: []) { value, r, _ in
                if value != nil, !NSLocationInRange(r.location, reveal) { hidden.append(r) }
            }
            storage.enumerateAttribute(Syntax.bulletKey, in: charRange, options: []) { value, r, _ in
                if value != nil, !NSLocationInRange(r.location, reveal) { bullets.append(r) }
            }
        }
        guard !hidden.isEmpty || !bullets.isEmpty else { return 0 }
        var newGlyphs = Array(UnsafeBufferPointer(start: glyphs, count: count))
        var newProps = Array(UnsafeBufferPointer(start: props, count: count))
        var bullet: CGGlyph = 0
        if !bullets.isEmpty {
            var dot: UniChar = 0x2022
            CTFontGetGlyphsForCharacters(unsafeBitCast(font, to: CTFont.self), &dot, &bullet, 1)
        }
        let ns = storage.ns
        let leading = hidden.filter { $0.location == 0 || ns.character(at: $0.location - 1) == 10 }
        for i in 0..<count {
            let c = characterIndexes[i]
            if hidden.contains(where: { NSLocationInRange(c, $0) }) {
                newProps[i] = leading.contains(where: { NSLocationInRange(c, $0) }) ? .controlCharacter : .null
            } else if bullet != 0, bullets.contains(where: { NSLocationInRange(c, $0) }) {
                newGlyphs[i] = bullet
            }
        }
        layoutManager.setGlyphs(newGlyphs, properties: newProps, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return count
    }

    /// A hidden marker at the start of a paragraph takes no room (see
    /// shouldGenerateGlyphs); a real control character keeps its own action.
    func layoutManager(_ layoutManager: NSLayoutManager, shouldUse action: NSLayoutManager.ControlCharacterAction,
                       forControlCharacterAt charIndex: Int) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = textStorage, charIndex < storage.length else { return action }
        let c = (storage.ns).character(at: charIndex)
        if c != 9, c != 10, c != 13, c != 0x2028, c != 0x2029,
           storage.attribute(Syntax.hiddenKey, at: charIndex, effectiveRange: nil) != nil {
            return .zeroAdvancement
        }
        return action
    }
}
