import Foundation

/// Emphasis by asterisk and underscore, paired the way CommonMark pairs
/// them: runs of marks that can open, runs that can close, matched from the
/// inside out. So `***both***`, `*a line with **bold** in it*` and
/// `**bold with *italic* in it**` all come out as written, which the
/// one-pattern-per-mark styling before this could not do — a line set in
/// italics lost them the moment a word in it was bold.
///
/// Two house rules on top, both for the sake of a page that is being typed:
///
/// - A single `*` straight after a letter or a digit opens nothing, so
///   `2*3*4` and `a*b` stay arithmetic.
/// - A run is used whole or not at all. `**bold*` is not an italic word
///   with a stray star in front of it, as CommonMark has it; it is a bold
///   word that has not been finished yet, and nothing lights up until it is.
///   And a run looks first for a partner its own size, so a mark left open
///   inside a finished pair does not take the pair apart.
///
/// The editor's styling, Review's HTML and the ⌘B / ⌘I toggles all read
/// their emphasis from here, so what is drawn, what is exported and what a
/// key undoes are the same spans.
enum Emphasis {
    struct Span: Equatable {
        /// The opening marks and the closing ones: one character each for
        /// emphasis, two for strong.
        let open: NSRange
        let close: NSRange
        let strong: Bool

        /// What the marks are round.
        var inner: NSRange {
            NSRange(location: open.location + open.length, length: close.location - open.location - open.length)
        }
        /// The marks and what they are round.
        var whole: NSRange {
            NSRange(location: open.location, length: close.location + close.length - open.location)
        }
    }

    private static let star: unichar = 42        // *
    private static let underscore: unichar = 95  // _
    private static let backslash: unichar = 92

    static func isMark(_ c: unichar) -> Bool { c == star || c == underscore }

    private static let whitespace = CharacterSet.whitespacesAndNewlines
    private static let punctuation = CharacterSet.punctuationCharacters.union(.symbols)
    private static let wordCharacters = CharacterSet.alphanumerics

    private static func isIn(_ set: CharacterSet, _ c: unichar) -> Bool {
        guard let scalar = Unicode.Scalar(c) else { return false }   // half of a pair: an emoji, say
        return set.contains(scalar)
    }

    private struct Run {
        let mark: unichar
        /// Where the marks not yet used begin, and how many are left.
        var start: Int
        var left: Int
        let length: Int
        /// Whether the run may open: by CommonMark's rule, and by the house's.
        let opensByTheBook: Bool
        let opens: Bool
        let closes: Bool
        /// Passed over by a pair made round it.
        var dead = false
    }

    /// The spans of emphasis in `text` — one paragraph, or one line of one —
    /// outermost first. Marks inside any of `excluding` (code spans, the
    /// address of a link) are text, and so is a mark behind a backslash.
    static func spans(in text: NSString, excluding: [NSRange] = []) -> [Span] {
        let length = text.length
        guard length > 1 else { return [] }
        var buffer = [unichar](repeating: 0, count: length)
        text.getCharacters(&buffer, range: NSRange(location: 0, length: length))
        guard buffer.contains(star) || buffer.contains(underscore) else { return [] }

        func excluded(_ i: Int) -> Bool {
            for r in excluding where i >= r.location && i < r.location + r.length { return true }
            return false
        }

        // The runs, with what each may do.
        var runs: [Run] = []
        var i = 0
        while i < length {
            let c = buffer[i]
            guard isMark(c), !excluded(i) else { i += 1; continue }
            // An odd count of backslashes before a mark makes it a character.
            var slashes = 0
            var b = i - 1
            while b >= 0, buffer[b] == backslash { slashes += 1; b -= 1 }
            if slashes % 2 == 1 { i += 1; continue }
            var end = i + 1
            while end < length, buffer[end] == c, !excluded(end) { end += 1 }
            let before: unichar? = i > 0 ? buffer[i - 1] : nil
            let after: unichar? = end < length ? buffer[end] : nil
            let spaceBefore = before.map { isIn(whitespace, $0) } ?? true
            let spaceAfter = after.map { isIn(whitespace, $0) } ?? true
            let punctBefore = before.map { isIn(punctuation, $0) } ?? false
            let punctAfter = after.map { isIn(punctuation, $0) } ?? false
            let leftFlanking = !spaceAfter && (!punctAfter || spaceBefore || punctBefore)
            let rightFlanking = !spaceBefore && (!punctBefore || spaceAfter || punctAfter)
            var opens: Bool, closes: Bool
            if c == star {
                opens = leftFlanking
                closes = rightFlanking
            } else {
                opens = leftFlanking && (!rightFlanking || punctBefore)
                closes = rightFlanking && (!leftFlanking || punctAfter)
            }
            let byTheBook = opens
            if c == star, end - i == 1, let before, isIn(wordCharacters, before) { opens = false }
            if byTheBook || closes {
                runs.append(Run(mark: c, start: i, left: end - i, length: end - i,
                                opensByTheBook: byTheBook, opens: opens, closes: closes))
            }
            i = end
        }
        // A run used in part is a run not finished, and it is left out of
        // the pairing rather than allowed to spoil it: in `*a line with **bol*`
        // the line stays in italics while the bold word is being typed.
        while runs.count > 1 {
            let (spans, unfinished) = pair(runs)
            if unfinished.isEmpty { return spans.sorted { $0.open.location < $1.open.location } }
            runs = runs.enumerated().filter { !unfinished.contains($0.offset) }.map(\.element)
        }
        return []
    }

    /// One pass of CommonMark's pairing: each run that can close looks back
    /// for the nearest that can open. Returns the spans made, and which runs
    /// gave some of their marks to one and were left with others over.
    private static func pair(_ pristine: [Run]) -> (spans: [Span], unfinished: Set<Int>) {
        var runs = pristine
        var spans: [Span] = []
        var used = Set<Int>()
        var closer = 0
        while closer < runs.count {
            let c = runs[closer]
            guard c.closes, c.left > 0, !c.dead else { closer += 1; continue }
            // The nearest that has exactly as many marks left comes first:
            // `**` closes `**` over a lone `*` between them, where CommonMark
            // would take the star and leave both runs half used. Failing
            // that, the nearest that can open at all.
            func fits(_ k: Int) -> Bool {
                let o = runs[k]
                guard o.opens, o.left > 0, !o.dead, o.mark == c.mark else { return false }
                // CommonMark's rule of three: a run that could do both does
                // not pair when the two lengths add up to a multiple of
                // three, unless each of them is one.
                let mismatched = (o.closes || c.opensByTheBook) && (o.length + c.length) % 3 == 0
                    && !(o.length % 3 == 0 && c.length % 3 == 0)
                return !mismatched
            }
            var opener = closer - 1
            while opener >= 0, !(fits(opener) && runs[opener].left == c.left) { opener -= 1 }
            if opener < 0 {
                opener = closer - 1
                while opener >= 0, !fits(opener) { opener -= 1 }
            }
            let found = opener >= 0
            guard found else { closer += 1; continue }
            let use = runs[opener].left >= 2 && runs[closer].left >= 2 ? 2 : 1
            let o = runs[opener]
            spans.append(Span(open: NSRange(location: o.start + o.left - use, length: use),
                              close: NSRange(location: c.start, length: use), strong: use == 2))
            used.insert(opener)
            used.insert(closer)
            runs[opener].left -= use
            runs[closer].start += use
            runs[closer].left -= use
            if opener + 1 < closer { for k in (opener + 1)..<closer { runs[k].dead = true } }
            if runs[closer].left == 0 { closer += 1 }
        }
        return (spans, used.filter { runs[$0].left > 0 })
    }

    /// The span of the kind asked for that lies round `range` with nothing
    /// between the two but other marks — `word`, `*word*` and `**word**` are
    /// all "round" the same word in `***word***`. It is what a key takes off.
    static func span(round range: NSRange, strong: Bool, in text: NSString, spans: [Span]) -> Span? {
        func onlyMarks(_ a: Int, _ b: Int) -> Bool {
            let lo = min(a, b), hi = max(a, b)
            guard lo >= 0, hi <= text.length else { return false }
            var i = lo
            while i < hi { if !isMark(text.character(at: i)) { return false }; i += 1 }
            return true
        }
        // The innermost that fits: the last one to open.
        return spans.last { s in
            s.strong == strong
                && onlyMarks(s.inner.location, range.location)
                && onlyMarks(s.inner.location + s.inner.length, range.location + range.length)
        }
    }
}
