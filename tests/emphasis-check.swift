import Foundation

// A check of Editor/Emphasis.swift on its own: tests/emphasis.sh compiles
// the two files together and runs this. Each case is a line of Markdown and
// what its emphasis should come to, written as tags.

func render(_ s: String, excluding: [NSRange] = []) -> String {
    let ns = s as NSString
    var edits: [(Int, Int, String)] = []
    for span in Emphasis.spans(in: ns, excluding: excluding) {
        edits.append((span.open.location, span.open.length, span.strong ? "<strong>" : "<em>"))
        edits.append((span.close.location, span.close.length, span.strong ? "</strong>" : "</em>"))
    }
    let out = NSMutableString(string: s)
    for e in edits.sorted(by: { $0.0 > $1.0 }) { out.replaceCharacters(in: NSRange(location: e.0, length: e.1), with: e.2) }
    return out as String
}

var failed = 0
func check(_ input: String, _ expected: String, excluding: [NSRange] = [], line: Int = #line) {
    let got = render(input, excluding: excluding)
    if got != expected { failed += 1; print("✗ line \(line): \(input)\n    got      \(got)\n    expected \(expected)") }
}

// The plain cases.
check("*a*", "<em>a</em>")
check("**a**", "<strong>a</strong>")
check("_a_", "<em>a</em>")
check("__a__", "<strong>a</strong>")
check("a plain line", "a plain line")
check("*a* and *b*", "<em>a</em> and <em>b</em>")
check("**a** and *b*", "<strong>a</strong> and <em>b</em>")
check("\"*quoted*\" and (*bracketed*).", "\"<em>quoted</em>\" and (<em>bracketed</em>).")
check("*foo*bar", "<em>foo</em>bar")
check("*hi 😀*", "<em>hi 😀</em>")

// Both at once, and one inside the other.
check("***a***", "<em><strong>a</strong></em>")
check("****a****", "<strong><strong>a</strong></strong>")
check("*Remember to **always** push.*", "<em>Remember to <strong>always</strong> push.</em>")
check("**bold with *italic* in it**", "<strong>bold with <em>italic</em> in it</strong>")
check("*a **b***", "<em>a <strong>b</strong></em>")
check("***a** b*", "<em><strong>a</strong> b</em>")
check("**a *b***", "<strong>a <em>b</em></strong>")
check("***a* b**", "<strong><em>a</em> b</strong>")
check("_a **b** c_", "<em>a <strong>b</strong> c</em>")
check("**a*b**", "<strong>a*b</strong>")

// A space inside the marks is not emphasis to any Markdown reader.
check("*word *", "*word *")
check("* word*", "* word*")
check("**word **", "**word **")
check("* item", "* item")
check("* item with *emph*", "* item with <em>emph</em>")

// The house rules: arithmetic stays arithmetic, and a run is used whole.
check("2*3*4", "2*3*4")
check("a*b*c", "a*b*c")
check("un**frigging**believable", "un<strong>frigging</strong>believable")
check("snake_case_name", "snake_case_name")
check("snake__case__name", "snake__case__name")
check("_a_b", "_a_b")
check("**bold*", "**bold*")
check("*italic**", "*italic**")
check("***both*", "***both*")
check("***both**", "***both**")
check("*a line with **bol*", "<em>a line with **bol</em>")
check("**a line with *ital**", "<strong>a line with *ital</strong>")
check("*a*b*c*", "<em>a</em>b*c*")

// Escapes and exclusions.
check("\\*not\\*", "\\*not\\*")
check("\\\\*yes*", "\\\\<em>yes</em>")
check("*a `*` b*", "<em>a `*` b</em>", excluding: [NSRange(location: 3, length: 3)])
check("see https://x.io/_private_/y", "see https://x.io/_private_/y", excluding: [NSRange(location: 4, length: 24)])

// What a key takes off: the span round a range, through other marks.
do {
    let text = "***word***" as NSString
    let spans = Emphasis.spans(in: text)
    let word = NSRange(location: 3, length: 4)
    let all = NSRange(location: 0, length: 10)
    let em = Emphasis.span(round: word, strong: false, in: text, spans: spans)
    let strong = Emphasis.span(round: word, strong: true, in: text, spans: spans)
    if em?.open != NSRange(location: 0, length: 1) || em?.close != NSRange(location: 9, length: 1) { failed += 1; print("✗ em round word in ***word***: \(String(describing: em))") }
    if strong?.open != NSRange(location: 1, length: 2) || strong?.close != NSRange(location: 7, length: 2) { failed += 1; print("✗ strong round word in ***word***: \(String(describing: strong))") }
    if Emphasis.span(round: all, strong: false, in: text, spans: spans) != em { failed += 1; print("✗ em round the whole of ***word***") }
    let line = "*Remember to **always** push.*" as NSString
    let lineSpans = Emphasis.spans(in: line)
    let always = NSRange(location: 15, length: 6)
    if Emphasis.span(round: always, strong: false, in: line, spans: lineSpans) != nil { failed += 1; print("✗ the line's italics are not round one word of it") }
    if Emphasis.span(round: always, strong: true, in: line, spans: lineSpans)?.inner != always { failed += 1; print("✗ strong round always") }
    if Emphasis.span(round: NSRange(location: 0, length: line.length), strong: false, in: line, spans: lineSpans)?.whole != NSRange(location: 0, length: line.length) { failed += 1; print("✗ em round the whole line") }
}

print(failed == 0 ? "emphasis: all cases pass" : "emphasis: \(failed) failed")
exit(failed == 0 ? 0 : 1)
