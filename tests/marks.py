#!/usr/bin/env python3
"""The cases for tests/marks.sh: a stretch of a page selected, an inline-mark
key pressed, and what the lines should come to.

    marks.py write <file>   writes the page and prints the script for -glassine.shootScript
    marks.py check <file>   compares the page as the app saved it

A case is (lines, what is selected, the key, the lines afterwards). What is
selected is "all" (the lines, end to end), "all+nl" (and the line break after
them, as a triple-click takes), or a piece of the text, which is found in it.
"""
import sys

CASES = [
    # The one that was reported: a space at the end of the line.
    (["A line with a space at its end "], "all", "italic", ["*A line with a space at its end* "]),
    (["A triple-clicked line "], "all+nl", "italic", ["*A triple-clicked line* "]),
    (["  spaces at both ends  "], "all", "bold", ["  **spaces at both ends**  "]),
    (["a word then a space"], "word ", "italic", ["a *word* then a space"]),
    (["struck, with a space "], "all", "strike", ["~~struck, with a space~~ "]),
    (["code "], "all", "code", ["`code` "]),
    (["chip "], "all", "chip", ["==chip== "]),
    # And off again, from the same selection.
    (["*already italic* "], "all", "italic", ["already italic "]),
    (["*word*"], "all", "italic", ["word"]),
    (["*word*"], "word", "italic", ["word"]),
    (["~~struck~~ "], "all", "strike", ["struck "]),
    (["`code`"], "code", "code", ["code"]),
    # A line's own marker stays in front of the mark.
    (["- a list item "], "all", "italic", ["- *a list item* "]),
    (["# A heading"], "all", "italic", ["# *A heading*"]),
    (["- [ ] a task"], "all", "bold", ["- [ ] **a task**"]),
    (["> a quote"], "all", "italic", ["> *a quote*"]),
    (["12. numbered"], "all", "bold", ["12. **numbered**"]),
    # Bold and italic together, and one inside the other.
    (["**word**"], "word", "italic", ["***word***"]),
    (["*word*"], "word", "bold", ["***word***"]),
    (["***word***"], "word", "italic", ["**word**"]),
    (["***word***"], "word", "bold", ["*word*"]),
    (["***word***"], "all", "italic", ["**word**"]),
    (["Remember to **always** push."], "all", "italic", ["*Remember to **always** push.*"]),
    (["*Remember to **always** push.*"], "all", "italic", ["Remember to **always** push."]),
    (["*Remember to **always** push.*"], "always", "bold", ["*Remember to always push.*"]),
    (["_underscored_"], "underscored", "italic", ["underscored"]),
    # Several lines: each gets its own marks; all marked, they come off; some marked, the rest follow.
    (["one ", "two", "- three"], "all", "italic", ["*one* ", "*two*", "- *three*"]),
    (["*one*", "*two*"], "all", "italic", ["one", "two"]),
    (["*one*", "two"], "all", "italic", ["*one*", "*two*"]),
    (["before", "---", "after"], "all", "bold", ["**before**", "---", "**after**"]),
    # Nothing to mark.
    (["   "], "all", "italic", ["   "]),
    (["---"], "all", "bold", ["---"]),
]

HEAD = "# Marks\n\n"


def page():
    return HEAD + "\n\n".join("\n".join(c[0]) for c in CASES) + "\n"


def write(path):
    open(path, "w").write(page())
    steps = []
    at = len(HEAD)
    spots = []
    for lines, what, key, _ in CASES:
        block = "\n".join(lines)
        if what == "all":
            spots.append((at, len(block), key))
        elif what == "all+nl":
            spots.append((at, len(block) + 1, key))
        else:
            spots.append((at + block.index(what), len(what), key))
        at += len(block) + 2
    # From the last case to the first, so nothing above a case has moved when its turn comes.
    t = 1.0
    for start, length, key in reversed(spots):
        steps.append("%.2f:select:%d,%d" % (t, start, length))
        steps.append("%.2f:mark:%s" % (t + 0.04, key))
        t += 0.1
    steps.append("%.2f:save" % (t + 0.2))
    print(";".join(steps))
    print("%.1f" % (t + 1.2), file=sys.stderr)


def check(path):
    got = open(path).read()
    if not got.startswith(HEAD):
        print("marks: the page lost its heading"); return 1
    blocks = got[len(HEAD):].rstrip("\n").split("\n\n")
    failed = 0
    if len(blocks) != len(CASES):
        print("marks: %d blocks on the page, %d cases" % (len(blocks), len(CASES)))
        failed += 1
    for i, (lines, what, key, after) in enumerate(CASES):
        have = blocks[i] if i < len(blocks) else "(missing)"
        # A block of spaces loses them to the rstrip above only at the very end; compare loosely there.
        want = "\n".join(after)
        if have != want and not (i == len(CASES) - 1 and have.rstrip() == want.rstrip()):
            failed += 1
            print("x %s on %r of %r\n    got      %r\n    expected %r" % (key, what, "\n".join(lines), have, want))
    print("marks: all %d cases pass" % len(CASES) if failed == 0 else "marks: %d failed" % failed)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(write(sys.argv[2]) if sys.argv[1] == "write" else check(sys.argv[2]))
