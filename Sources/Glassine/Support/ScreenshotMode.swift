import AppKit
import QuartzCore
import ImageIO

/// Lets the app photograph itself, for the App Store listing.
///
/// docs/appstore/screenshots.sh launches the sandboxed build once per picture:
///
///     open -n Glassine.app --args -glassine.shoot 1-editor.png \
///         -glassine.launchSettings <base64 JSON> -glassine.launchView review \
///         -glassine.launchCaret 224 -glassine.shootDelay 3
///
/// The app then sizes its window, waits for the view to settle, asks the
/// window server for a picture of that one window — named by its number, and
/// nothing else — so the glass comes out as the glass, writes an opaque PNG
/// into its own tmp folder, and quits. Only the app's own window is ever
/// named in the request, which is what keeps it clear of the Screen Recording
/// permission: nothing on the machine needs granting, and no other app's
/// window is ever touched.
///
/// A plain check never takes the keyboard: the window is put in front without
/// activating the app, so typing elsewhere on the Mac carries on unharmed.
/// The composite pictures, and any that ask for the caret's company (a
/// selection, a slash), do activate, since those need the window to be key.
///
/// The store pictures pass `-glassine.shootCapture 1` and get the fuller
/// composite instead — the window and everything beneath it, the backdrop
/// included, so the glass carries the backdrop's colour the way it does on
/// screen. macOS treats that request as screen recording and says so with a
/// notice each time, which is why it is not the default: the layout checks
/// that run all day never need it.
///
/// The glass needs something behind it to be glass, and a window captured on its
/// own has nothing behind it. So a backdrop window — a soft, generated wallpaper
/// — is put directly beneath the app's window, and both are captured together:
/// the blur is real, and the picture does not depend on whatever desktop the
/// machine happens to have.
///
/// Every setting arrives with the launch and is never saved (see AppSettings),
/// so a run leaves the real preferences alone.
enum ScreenshotMode {
    /// Read once: it is asked on every note, some of them from the caret's
    /// own path through a keystroke.
    static let isActive: Bool = UserDefaults.standard.string(forKey: "glassine.shoot") != nil
    private static var backdrop: NSWindow?

    /// Where the pictures go: the app's own temporary folder, which is inside
    /// its sandbox container and so the one place it can always write.
    static var outputFolder: URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("glassine-shots", isDirectory: true)
    }

    static func runIfRequested() {
        let defaults = UserDefaults.standard
        guard let name = defaults.string(forKey: "glassine.shoot") else { return }
        let size = parseSize(defaults.string(forKey: "glassine.launchWindow")) ?? NSSize(width: 1440, height: 900)
        let delay = defaults.string(forKey: "glassine.shootDelay").flatMap(Double.init) ?? 3
        let composite = defaults.bool(forKey: "glassine.shootCapture")
        // Two beats: one for SwiftUI to finish sizing the window, then the
        // real wait for the content — a web view in Review, a scan of the library.
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            guard let window = mainWindow() else { finish(name: name, error: "no main window"); return }
            place(window, size: size)
            // The composite pictures, and any that need the caret or the
            // formatting helpers, take the keyboard: the app comes to the
            // front and its window becomes key. A plain layout check does
            // not, so whoever is typing at the Mac keeps their keystrokes.
            let needsKeyboard = composite || defaults.string(forKey: "glassine.shootSelect") != nil
                || defaults.bool(forKey: "glassine.shootSlash")
            if needsKeyboard {
                NSApp.activate(ignoringOtherApps: true)
                window.makeKeyAndOrderFront(nil)
            } else {
                window.orderFrontRegardless()
            }
            showBackdrop(behind: window, dark: AppState.shared.theme.isDark)
            // The editor's floating helpers, for a picture of them: a selection
            // (`-glassine.shootSelect 12,20`) brings the formatting bar; a typed
            // slash (`-glassine.shootSlash 1`) opens the slash menu.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                guard let editor = GlassineTextView.current else { return }
                if let spec = defaults.string(forKey: "glassine.shootSelect") {
                    let parts = spec.split(separator: ",").compactMap { Int($0) }
                    if parts.count == 2 { editor.setSelectedRange(NSRange(location: parts[0], length: parts[1])) }
                }
                if defaults.bool(forKey: "glassine.shootSlash") {
                    editor.insertText("/", replacementRange: editor.selectedRange())
                }
                // Tab pressed so many times (`-glassine.shootTab 3`), a beat apart,
                // for what Tab does where the caret is — a table's cells, say.
                if let n = defaults.string(forKey: "glassine.shootTab").flatMap(Int.init), n > 0 {
                    for i in 0..<n {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3 + Double(i) * 0.25) {
                            GlassineTextView.current?.insertTab(nil)
                            if i == n - 1 { AppState.shared.document?.saveNow(); note("tabbed \(n)") }
                        }
                    }
                }
                // A paste of whatever is on the clipboard (`-glassine.shootPaste 1`),
                // saved at once, so a test can read what it became.
                if defaults.bool(forKey: "glassine.shootPaste") {
                    editor.paste(nil)
                    AppState.shared.document?.saveNow()
                    note("pasted")
                }
                // A second selection a beat later (`-glassine.shootSelectThen 12,0`),
                // for what happens when the caret leaves a line; and a trip
                // through Review and back (`-glassine.shootBounce review`).
                if let spec = defaults.string(forKey: "glassine.shootSelectThen") {
                    let parts = spec.split(separator: ",").compactMap { Int($0) }
                    if parts.count == 2 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                            GlassineTextView.current?.setSelectedRange(NSRange(location: parts[0], length: parts[1]))
                        }
                    }
                }
                if defaults.string(forKey: "glassine.shootBounce") == "review" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { AppState.shared.toggleReview() }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { AppState.shared.toggleReview() }
                }
            }
            // A row picked up and carried (`-glassine.shootDrag x,y,dx,dy`, in
            // points from the window's top left): the mouse goes down at the
            // point, travels the distance in small steps, and is still held
            // when the picture is taken; a second picture, "<name>-dropped",
            // follows the release. The events are sent to the window
            // directly, so the Mac's own pointer never moves.
            if let spec = defaults.string(forKey: "glassine.shootDrag") {
                let parts = spec.split(separator: ",").compactMap { Double($0) }
                if parts.count == 4 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        startDrag(in: window, x: parts[0], y: parts[1], dx: parts[2], dy: parts[3])
                    }
                }
            }
            // The sidebar shown and hidden in quick succession
            // (`-glassine.shootToggle 6,0.12`: how many times, how far apart),
            // for what the page does while it is pushed about.
            if let spec = defaults.string(forKey: "glassine.shootToggle") {
                let parts = spec.split(separator: ",").compactMap { Double($0) }
                if parts.count == 2 {
                    // From the middle of the document, where a reflow has
                    // text above the window to move it by.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        guard let editor = GlassineTextView.current, let length = editor.textStorage?.length else { return }
                        editor.setSelectedRange(NSRange(location: length / 2, length: 0))
                        editor.scrollRangeToVisible(editor.selectedRange())
                        editor.typewriterScroll(animated: false)
                    }
                    for i in 0..<Int(parts[0]) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2 + Double(i) * parts[1]) {
                            note("toggle \(i)")
                            AppState.shared.toggleSidebar()
                        }
                    }
                }
            }
            // A timed script and a run of frames, for the promo film: the app
            // performs its own motion and photographs it.
            //   -glassine.shootScript "0.5:type:Hello;2.0:cmd:review;3.0:key:esc"
            //   -glassine.shootFrames 72 -glassine.shootFPS 24
            // Each action fires at its time (seconds after the window is placed);
            // the frames start at the shoot delay, one every 1/fps, named
            // <name>-000.png on, and the app quits once the last is written.
            if let script = defaults.string(forKey: "glassine.shootScript") { schedule(script) }
            if let n = defaults.string(forKey: "glassine.shootFrames").flatMap(Int.init), n > 0 {
                let fps = defaults.string(forKey: "glassine.shootFPS").flatMap(Double.init) ?? 24
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { captureRun(window, name: name, count: n, fps: fps) }
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                if let held = heldDrag {
                    capture(window, name: name, composite: composite, andQuit: false)
                    post(.leftMouseUp, at: held, in: window)
                    heldDrag = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                        capture(window, name: (name as NSString).deletingPathExtension + "-dropped.png", composite: composite, andQuit: true)
                    }
                } else {
                    capture(window, name: name, composite: composite, andQuit: true)
                }
            }
        }
    }

    // MARK: - A script of actions, and a run of frames

    /// One clock for the whole run: the script's times and every frame's time are
    /// seconds since the window was placed, read from the same host clock, and both
    /// are written to <name>-times.txt so the film can be put together to the frame.
    private static var clockStart: CFTimeInterval = CACurrentMediaTime()
    private static var timeLog: [String] = []
    private static func now() -> Double { CACurrentMediaTime() - clockStart }

    /// A stopwatch for a check shot: `mark("gallery")` when a view is asked
    /// for, `lap("gallery", "up")` when it has drawn — the time between goes
    /// to log.txt, in milliseconds. Nothing outside a shot.
    private static var marks: [String: CFTimeInterval] = [:]
    static func mark(_ name: String) {
        guard isActive else { return }
        marks[name] = CACurrentMediaTime()
    }
    static func lap(_ name: String, _ what: String) {
        guard isActive, let start = marks[name] else { return }
        note(String(format: "%@ %@ after %.0f ms", name, what, (CACurrentMediaTime() - start) * 1000))
    }

    private static func schedule(_ script: String) {
        clockStart = CACurrentMediaTime()
        let base = DispatchTime.now()
        for step in script.split(separator: ";") {
            let parts = step.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 2, let t = Double(parts[0].trimmingCharacters(in: .whitespaces)) else { continue }
            let kind = parts[1], arg = parts.count > 2 ? parts[2] : ""
            // Every deadline from the one base, so nothing accumulates.
            DispatchQueue.main.asyncAfter(deadline: base + t) {
                timeLog.append(String(format: "a %.4f %.4f %@ %@", now(), t, kind, arg))
                perform(kind, arg, due: base + t)
            }
        }
    }

    /// What a page copied from the web carries: a list, or a table.
    private static let clipboards: [String: (html: String, plain: String)] = [
        "shopping": ("<h2>Shopping</h2><ul><li>Milk</li><li><b>Eggs</b>, a dozen</li></ul>", "Shopping\nMilk\nEggs, a dozen"),
        "table": ("<table><tr><th>Book</th><th>Pages</th></tr><tr><td>The Peregrine</td><td>191</td></tr><tr><td>Pilgrim at Tinker Creek</td><td>290</td></tr></table>",
                  "Book\tPages\nThe Peregrine\t191\nPilgrim at Tinker Creek\t290"),
    ]

    private static func perform(_ kind: String, _ arg: String, due: DispatchTime = .now()) {
        let app = AppState.shared
        note("script \(kind) \(arg)")
        switch kind {
        case _ where kind.hasPrefix("type"):
            // Characters at a typist's pace ("type@30" for 30 ms each, "type@0" all at
            // once); "\n" in the text is Return. Each is due at the step's own
            // time plus its place, not at now plus its place: a stall that
            // held the step back then delays the characters by the same
            // amount as the steps after them, and nothing lands out of order.
            let text = arg.replacingOccurrences(of: "\\n", with: "\n")
            let pace = (kind.split(separator: "@").dropFirst().first.flatMap { Double($0) } ?? 55) / 1000
            let put: (Character) -> Void = { ch in
                guard let editor = GlassineTextView.current else { return }
                let before = editor.selectedRange()
                if ch == "\n" { editor.insertNewline(nil) } else { editor.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0)) }
                // Where each character went, for a check of the editing path.
                note("typed \(ch == "\n" ? "⏎" : String(ch)) at \(before.location)+\(before.length) → \(editor.selectedRange().location)")
            }
            if pace == 0 { text.forEach(put); return }
            for (i, ch) in text.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: due + pace * Double(i)) { put(ch) }
            }
        case "paste": GlassineTextView.current?.paste(nil)
        case "warm":
            // Rich-text conversion is slow the first time; do it once, off camera.
            if let clip = clipboards["shopping"] {
                _ = try? NSAttributedString(data: Data(clip.html.utf8), options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue], documentAttributes: nil)
            }
        case "pastehtml":
            guard let clip = clipboards[arg] else { return }
            let pb = NSPasteboard.general
            pb.clearContents(); pb.declareTypes([.html, .string], owner: nil)
            pb.setData(Data(clip.html.utf8), forType: .html); pb.setString(clip.plain, forType: .string)
            GlassineTextView.current?.paste(nil)
        case "click":
            // A click at a point in the window, in points from its top left.
            let parts = arg.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2, let window = mainWindow() {
                let p = NSPoint(x: parts[0], y: window.frame.height - parts[1])
                window.makeKey(); post(.leftMouseDown, at: p, in: window)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { post(.leftMouseUp, at: p, in: window) }
            }
        case "drag":
            // A press at one point in the window carried to another, in points
            // from the top left: "drag:x1,y1,x2,y2" over half a second, or
            // "drag:x1,y1,x2,y2,s" over s seconds, eased in and out the way a
            // hand moves, let go exactly s seconds after the press (a film
            // lands the drop on a beat).
            let parts = arg.split(separator: ",").compactMap { Double($0) }
            if parts.count >= 4, let window = mainWindow() {
                let h = window.frame.height
                let from = NSPoint(x: parts[0], y: h - parts[1]), to = NSPoint(x: parts[2], y: h - parts[3])
                let slow = parts.count >= 5
                let span = slow ? max(0.1, parts[4]) : 0.48
                let steps = slow ? max(12, Int(span * 60)) : 12
                let travel = slow ? span - 0.12 : span
                window.makeKey(); post(.leftMouseDown, at: from, in: window)
                let start = DispatchTime.now()
                for i in 1...steps {
                    let f = Double(i) / Double(steps)
                    var e = slow ? (f < 0.5 ? 4 * f * f * f : 1 - pow(-2 * f + 2, 3) / 2) : f
                    // A slow carry lifts at once: the first move clears the
                    // few points a press may wobble before it is a drag.
                    let length = hypot(to.x - from.x, to.y - from.y)
                    if slow, length > 0 { e = max(e, min(1, 6 / length)) }
                    let p = NSPoint(x: from.x + (to.x - from.x) * e, y: from.y + (to.y - from.y) * e)
                    DispatchQueue.main.asyncAfter(deadline: start + travel * f) { post(.leftMouseDragged, at: p, in: window) }
                }
                DispatchQueue.main.asyncAfter(deadline: start + (slow ? span : travel + 0.1)) {
                    timeLog.append(String(format: "a %.4f %.4f %@ %@", now(), 0.0, "drop", arg))
                    post(.leftMouseUp, at: to, in: window)
                }
            }
        case "key":
            guard let editor = GlassineTextView.current else { return }
            switch arg {
            case "return": editor.insertNewline(nil)
            case "tab": editor.insertTab(nil)
            case "backtab": editor.insertBacktab(nil)
            case "esc": app.escapeFromEditor()
            default: break
            }
        case "cmd": app.availableCommands.first(where: { $0.id == arg })?.action()
        case "task": GlassineTextView.current?.toggleTask(ordinal: Int(arg) ?? 0)
        case "mark":
            // An inline mark put on the selection or taken off it, as its key
            // does: "mark:italic". What the text and the selection came to
            // goes to log.txt, for tests/marks.sh.
            guard let editor = GlassineTextView.current else { return }
            switch arg {
            case "bold": editor.markdownBold(nil)
            case "italic": editor.markdownItalic(nil)
            case "code": editor.markdownCode(nil)
            case "strike": editor.markdownStrike(nil)
            case "chip": editor.markdownChip(nil)
            default: break
            }
            let sel = editor.selectedRange()
            note("marked \(arg): selection \(sel.location),\(sel.length) \((editor.string as NSString).substring(with: sel).debugDescription)")
        case "save": app.document?.saveNow()
        case "select":
            let parts = arg.split(separator: ",").compactMap { Int($0) }
            if parts.count == 2 { GlassineTextView.current?.setSelectedRange(NSRange(location: parts[0], length: parts[1])) }
            else if let p = parts.first { GlassineTextView.current?.setSelectedRange(NSRange(location: p, length: 0)) }
        case "end":
            if let editor = GlassineTextView.current, let n = editor.textStorage?.length { editor.setSelectedRange(NSRange(location: n, length: 0)) }
        case "pages": for ref in app.library.allDocuments.reversed() { app.open(ref) }
        case "open": app.open(relativePath: arg)
        case "card": if let ref = app.library.document(withID: arg) { app.open(ref, fromCard: true) }
        case "step": app.stepCarousel(backward: arg == "back")
        case "commit": app.commitCarousel()
        case "prev": app.switchToPreviousPage()
        case "gallery": mark("gallery"); app.showGallery()
        case "nav":
            // The wall's selection moved as by an arrow key: "nav:down", a count after a comma ("nav:down,8").
            let parts = arg.split(separator: ",")
            let dir: GalleryNavigator.Direction = switch parts.first.map(String.init) { case "up": .up; case "left": .left; case "right": .right; default: .down }
            for _ in 0..<(parts.dropFirst().first.flatMap { Int($0) } ?? 1) { GalleryNavigator.current?.move(dir) }
        case "wallframes":
            // Where every card of the wall is, in window points from the top
            // left, for a film that moves the cards itself: "wallframes" in log.txt.
            if let nav = GalleryNavigator.current, let plan = nav.plan, let window = mainWindow(), let view = window.contentView {
                let origin = nav.wallOrigin
                var sv: NSView? = nav.scrollView
                var base = CGPoint.zero
                if let scroll = sv { let r = scroll.convert(scroll.bounds, to: view); base = CGPoint(x: r.minX, y: view.isFlipped ? r.minY : view.bounds.height - r.maxY) }
                sv = nil
                for doc in plan.items {
                    guard let f = plan.frames[doc.id] else { continue }
                    note(String(format: "wallframe %@|%@|%.1f|%.1f|%.1f|%.1f", doc.id, doc.title, base.x + origin.x + f.minX, base.y + origin.y + f.minY, f.width, f.height))
                }
            }
        case "order":
            // The wall's order as it stands, and the sort that makes it, for a check.
            note("order (\(app.settings.data.sortDocumentsBy.rawValue)): " + app.sorted(app.activeDocuments).map(\.title).joined(separator: " | "))
        case "daily": app.showDaily()
        case "day": if let k = Int(arg) { app.showDay(AppState.date(forDayKey: k)) }   // a day's wall, by its key (20261015)
        case "scope": app.settings.data.timelapseScope = arg == "everything" ? .everything : .notes
        case "look": if let l = app.looks.look(id: arg) { app.applyLook(l) }
        case "hover":
            // The pointer moved to a point in the window, in points from its top left.
            let parts = arg.split(separator: ",").compactMap { Double($0) }
            if parts.count == 2, let window = mainWindow() {
                post(.mouseMoved, at: NSPoint(x: parts[0], y: window.frame.height - parts[1]), in: window)
            }
        case "walk": TimelineWalker.current?.walk(by: Double(arg) ?? 1)
        case "stall":
            // The main thread held for so many seconds, to see the watchdog write it up.
            Thread.sleep(forTimeInterval: Double(arg) ?? 2)
            note("stalled on purpose for \(arg)s")
        case "esc": app.escapeFromEditor()
        case "review": app.toggleReview()
        case "beside": app.toggleReviewBeside()
        case "style": if let st = ReviewStyle(rawValue: arg) { app.settings.data.reviewStyle = st }
        case "theme": app.chooseTheme(arg)
        case "backdrop": app.settings.data.backdrop = arg
        case "frost": if let v = Double(arg) { app.settings.data.backdropFrost = v }
        case "shape": if let sh = CaretShape(rawValue: arg) { app.settings.data.caretShape = sh }
        case "syntax": app.toggleHideSyntax()
        case "focus": app.toggleFocus()
        case "typewriter": app.toggleTypewriter()
        case "sidebar": app.toggleSidebar()
        case "search":
            app.focusSearch()
            for (i, ch) in arg.enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35 + 0.06 * Double(i)) { app.searchText.append(ch) }
            }
        case "settings": app.showingSettings = true
        case "commandbar": app.commandQuery = arg; app.showingCommandBar = true
        case "shortcuts": app.showingShortcuts = true
        case "newfolder": app.promptNewFolder(in: arg)
        default: break
        }
    }

    private static let writers = DispatchQueue(label: "glassine.shots", qos: .userInitiated, attributes: .concurrent)
    private static let bookkeeping = DispatchQueue(label: "glassine.shots.count")

    /// Frames until the clock reads `until` (or `count` frames), each stamped with
    /// its time; JPEG unless `-glassine.shootPNG 1`.
    private static func captureRun(_ window: NSWindow, name: String, count: Int, fps: Double) {
        let id = CGWindowID(window.windowNumber)
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let f = window.frame
        let rect = CGRect(x: f.minX, y: screenHeight - f.maxY, width: f.width, height: f.height)
        let slot = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: 1)
        slot[0] = UnsafeRawPointer(bitPattern: UInt(id))
        guard let array = CFArrayCreate(kCFAllocatorDefault, slot, 1, nil) else { finish(name: name, error: "no window array"); return }
        let stem = (name as NSString).deletingPathExtension
        let until = UserDefaults.standard.string(forKey: "glassine.shootUntil").flatMap(Double.init)
        let png = UserDefaults.standard.bool(forKey: "glassine.shootPNG")
        let type = (png ? "public.png" : "public.jpeg") as CFString
        let ext = png ? "png" : "jpg"
        let options = [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary
        var taken = 0, written = 0, done = false
        var timer: Timer?
        let close: () -> Void = {
            let log = outputFolder.appendingPathComponent(stem + "-times.txt")
            try? (timeLog.joined(separator: "\n") + "\n").write(to: log, atomically: true, encoding: .utf8)
            note(String(format: "frames %d, last at %.3f", taken, now()))
            finish(name: name, error: nil)
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / fps, repeats: true) { tm in
            if done { return }
            let i = taken
            let t = now()
            guard let image = CGImage(windowListFromArrayScreenBounds: rect, windowArray: array, imageOption: [.bestResolution]) else { return }
            taken += 1
            timeLog.append(String(format: "f %d %.4f", i, t))
            let last = (until.map { t >= $0 } ?? false) || taken >= count
            if last { done = true; tm.invalidate(); timer = nil }
            let total = taken
            writers.async {
                let url = outputFolder.appendingPathComponent(String(format: "%@-%04d.%@", stem, i, ext))
                if let dest = CGImageDestinationCreateWithURL(url as CFURL, type, 1, nil) {
                    CGImageDestinationAddImage(dest, image, png ? nil : options); CGImageDestinationFinalize(dest)
                }
                let w = bookkeeping.sync { () -> Int in written += 1; return written }
                if done && w == total { DispatchQueue.main.async { close() } }
            }
            if last {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    if bookkeeping.sync(execute: { written }) == total { close() }
                }
            }
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    // MARK: - A synthetic drag

    private static var heldDrag: NSPoint?

    private static func startDrag(in window: NSWindow, x: Double, y: Double, dx: Double, dy: Double) {
        let h = window.frame.height
        let from = NSPoint(x: x, y: h - y)
        let to = NSPoint(x: x + dx, y: h - (y + dy))
        // A click in a window that is not key only makes it key; this one
        // is made key first, without bringing the app forward.
        window.makeKey()
        post(.leftMouseDown, at: from, in: window)
        let steps = 24
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let p = NSPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02 * Double(i)) {
                post(.leftMouseDragged, at: p, in: window)
            }
        }
        heldDrag = to
    }

    private static func post(_ type: NSEvent.EventType, at p: NSPoint, in window: NSWindow) {
        guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                         pressure: type == .leftMouseUp ? 0 : 1) else { return }
        NSApp.sendEvent(e)
    }

    /// With the screen locked the window server hands back black. The view
    /// hierarchy can still draw itself into a bitmap — without the glass, which
    /// is the window server's, but with everything the views draw. That is the
    /// fallback when the session is locked, and the whole method with
    /// `-glassine.shootOffscreen 1`.
    private static var screenIsLocked: Bool {
        guard let d = CGSessionCopyCurrentDictionary() as? [String: Any] else { return false }
        return (d["CGSSessionScreenIsLocked"] as? Bool) ?? false
    }

    private static func offscreen(_ window: NSWindow) -> CGImage? {
        guard let view = window.contentView else { return nil }
        let bounds = view.bounds
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else { return nil }
        view.cacheDisplay(in: bounds, to: rep)
        return rep.cgImage
    }

    private static func capture(_ window: NSWindow, name: String, composite: Bool, andQuit: Bool) {
        if UserDefaults.standard.bool(forKey: "glassine.shootOffscreen") || screenIsLocked {
            guard let image = offscreen(window) else { finish(name: name, error: "the view drew no image"); return }
            note("offscreen: the views drew themselves; the screen was locked or -glassine.shootOffscreen was set")
            write(image, name: name, andQuit: andQuit)
            return
        }
        do {
                // The window alone, asked for by its number: the one window of ours,
                // and nothing else. The backdrop beneath it is still on screen, so the
                // glass has it to blur. Screen coordinates here have their origin at
                // the top left of the main display.
                let id = CGWindowID(window.windowNumber)
                let screenHeight = NSScreen.screens.first?.frame.height ?? 0
                let f = window.frame
                let rect = CGRect(x: f.minX, y: screenHeight - f.maxY, width: f.width, height: f.height)
                if composite {
                    let below = CGWindowListCreateImage(rect, [.optionOnScreenBelowWindow, .optionIncludingWindow], id, [.bestResolution])
                    guard let image = below ?? CGWindowListCreateImage(rect, .optionIncludingWindow, id, [.bestResolution]),
                          image.width > 1, image.height > 1 else {
                        finish(name: name, error: "the window server returned no image for window \(id)"); return
                    }
                    write(image, name: name, andQuit: andQuit)
                    return
                }
                // The array holds the window number itself, pointer-sized, not a boxed number.
                let slot = UnsafeMutablePointer<UnsafeRawPointer?>.allocate(capacity: 1)
                defer { slot.deallocate() }
                slot[0] = UnsafeRawPointer(bitPattern: UInt(id))
                guard let array = CFArrayCreate(kCFAllocatorDefault, slot, 1, nil),
                      let image = CGImage(windowListFromArrayScreenBounds: rect, windowArray: array, imageOption: [.bestResolution]),
                      image.width > 1, image.height > 1 else {
                    finish(name: name, error: "the window server returned no image for window \(id)"); return
                }
                write(image, name: name, andQuit: andQuit)
        }
    }

    private static func mainWindow() -> NSWindow? {
        NSApp.windows.first(where: { AppDelegate.isMainWindow($0) && $0.isVisible })
            ?? NSApp.windows.first(where: AppDelegate.isMainWindow)
    }

    /// The window at exactly this many points, centred on the screen. At the
    /// display's backing scale that is the pixel size App Store Connect wants:
    /// 1440×900 points is 2880×1800 pixels on any Retina Mac.
    private static func place(_ window: NSWindow, size: NSSize) {
        let screen = (window.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1920, height: 1080)
        let origin = NSPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2)
        window.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    /// A full-screen sheet of colour directly beneath the app's window, so the
    /// glass has something to blur. Dark for dark themes, light for light ones.
    private static func showBackdrop(behind window: NSWindow, dark: Bool) {
        let screen = window.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        w.isOpaque = true
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.stationary, .ignoresCycle]
        w.contentView = BackdropView(dark: dark)
        w.orderFront(nil)
        w.order(.below, relativeTo: window.windowNumber)
        backdrop = w
    }

    /// Opaque RGB, because App Store Connect refuses an alpha channel.
    private static func write(_ image: CGImage, name: String, andQuit: Bool = true) {
        let folder = outputFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        guard let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            finish(name: name, error: "could not make a bitmap context"); return
        }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard let flat = ctx.makeImage(),
              let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            finish(name: name, error: "could not encode the image"); return
        }
        CGImageDestinationAddImage(dest, flat, nil)
        guard CGImageDestinationFinalize(dest) else { finish(name: name, error: "could not write \(url.path)"); return }
        finish(name: name, error: nil, quit: andQuit)
    }

    /// A companion file says how it went, so the script never waits on a
    /// picture that is not coming.
    private static func finish(name: String, error: String?, quit: Bool = true) {
        let folder = outputFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let note = folder.appendingPathComponent(name + ".status")
        try? (error ?? "ok").write(to: note, atomically: true, encoding: .utf8)
        if quit || error != nil { NSApp.terminate(nil) }
    }

    /// A line in the run's log, for the script to show when a picture fails.
    /// The line is built only in a run that keeps a log: outside one, the
    /// notes along the keystroke's path cost nothing.
    static func note(_ line: @autoclosure () -> String) {
        guard isActive else { return }
        let line = line()
        let url = outputFolder.appendingPathComponent("log.txt")
        try? FileManager.default.createDirectory(at: outputFolder, withIntermediateDirectories: true)
        let text = "\(Date()) \(line)\n"
        if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(Data(text.utf8)); h.closeFile() }
        else { try? text.write(to: url, atomically: true, encoding: .utf8) }
    }

    /// A quiet wallpaper: one deep field with a few soft blooms of colour.
    final class BackdropView: NSView {
        let dark: Bool
        init(dark: Bool) { self.dark = dark; super.init(frame: .zero) }
        required init?(coder: NSCoder) { nil }

        override func draw(_ dirtyRect: NSRect) {
            let b = bounds
            let base: NSColor
            let blooms: [(NSColor, CGFloat, CGFloat, CGFloat)]   // colour, centre x, centre y (0–1), radius (of width)
            if dark {
                base = NSColor(red: 0.07, green: 0.08, blue: 0.15, alpha: 1)
                blooms = [(NSColor(red: 0.42, green: 0.31, blue: 0.82, alpha: 0.55), 0.22, 0.72, 0.55),
                          (NSColor(red: 0.18, green: 0.62, blue: 0.76, alpha: 0.35), 0.82, 0.22, 0.45),
                          (NSColor(red: 0.88, green: 0.54, blue: 0.37, alpha: 0.22), 0.66, 0.88, 0.40)]
            } else {
                base = NSColor(red: 0.95, green: 0.94, blue: 0.92, alpha: 1)
                blooms = [(NSColor(red: 0.62, green: 0.77, blue: 0.91, alpha: 0.6), 0.2, 0.75, 0.55),
                          (NSColor(red: 0.95, green: 0.76, blue: 0.63, alpha: 0.5), 0.8, 0.3, 0.45),
                          (NSColor(red: 0.79, green: 0.72, blue: 0.92, alpha: 0.4), 0.6, 0.9, 0.40)]
            }
            base.setFill()
            b.fill()
            for (color, cx, cy, r) in blooms {
                let radius = b.width * r
                let center = NSPoint(x: b.minX + b.width * cx, y: b.minY + b.height * cy)
                let rect = NSRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                NSGradient(starting: color, ending: color.withAlphaComponent(0))?
                    .draw(in: NSBezierPath(ovalIn: rect), relativeCenterPosition: .zero)
            }
        }
    }

    private static func parseSize(_ text: String?) -> NSSize? {
        guard let text, let x = text.firstIndex(of: "x"),
              let w = Double(text[..<x]), let h = Double(text[text.index(after: x)...]) else { return nil }
        return NSSize(width: w, height: h)
    }
}
