<p align="center">
  <img src="Resources/AppIcon-1024.png" width="176" alt="Glassine's icon: the wordmark's lowercase g in paper-white on the app's own glass — Midnight over Soft Sky — with ruled lines running in from the left">
</p>

<h1 align="center">Glassine</h1>

<p align="center"><a href="https://glassine.ink">glassine.ink</a> · <a href="https://docs.glassine.ink">the manual</a></p>

A quiet Markdown writing app for macOS. A translucent glass window, a caret that glides instead of jumps, a library that lives in iCloud Drive, autosave that never asks, and a Craft-style sidebar you can hide with one key.

Native Swift (SwiftUI + AppKit), one dependency — Sparkle, for the direct download's updates — and no Xcode project: a Swift package and a build script. MIT licensed.

<p align="center">
  <a href="https://glassine.ink/#film"><img src="docs/screenshots/film.jpg" alt="A still from the film: a new page in Glassine, the title On Writing Slowly and a first sentence on dark glass, the caret at the end of the line. A play button sits over it."></a><br>
  <sub>One page, start to finish, in 46 seconds, to a song — <a href="https://glassine.ink/#film">the film plays at glassine.ink</a>; sound is one click.</sub>
</p>

<table>
  <tr>
    <td><img src="docs/screenshots/focus.jpg" alt="Focus mode with typewriter scrolling: the paragraph being written stays put, everything else dims"></td>
    <td><img src="docs/screenshots/review.jpg" alt="Review: the same document rendered as a finished page in the Book Dark style"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/library.jpg" alt="All Documents: the library laid out as a wall of cards"></td>
    <td><img src="docs/screenshots/daily.jpg" alt="Timelapse: today's note in front, earlier days receding behind it"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/editor.jpg" alt="The editor with the sidebar open: the month as a calendar, the library under it, an essay on the page"></td>
    <td><img src="docs/screenshots/pages.jpg" alt="The open pages fanned out across the page as cards, the one before highlighted at the middle"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/writing.jpg" alt="The formatting bar over a selection, chips in capsules and a rule, with the Markdown syntax hidden"></td>
    <td><img src="docs/screenshots/slash.jpg" alt="The slash menu open under the caret"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/tables.jpg" alt="Two pipe tables drawn as tables in the editor: ruled, the header on a faint fill, a long cell wrapped under itself"></td>
    <td><img src="docs/screenshots/images.jpg" alt="A picture on the page, scaled to the column, its caption under it"></td>
  </tr>
  <tr>
    <td><img src="docs/screenshots/caret.jpg" alt="Settings, the Caret section, a caret gliding along a line of specimen text"></td>
    <td><img src="docs/screenshots/sync.jpg" alt="Settings, Library: Sync with GitHub connected and up to date"></td>
  </tr>
</table>

Focus mode and Review; All Documents and Timelapse; the sidebar, and the open pages fanned out; the formatting bar with the syntax hidden, and the slash menu; a table and a picture on the page; Settings, and sync with GitHub.

There's an older [45-second walkthrough](docs/demo.mp4), from the app's first weeks, of the editor, Review mode and the All Documents mosaic as well, and the full manual is at [docs.glassine.ink](https://docs.glassine.ink).

*Glassine is the thin, translucent paper used to protect prints.*

## Install

Requirements: macOS 14 or later and Xcode (free, from the App Store). Then:

```bash
git clone https://github.com/a-libre/glassine.git
cd glassine
./build.sh --install    # compiles, copies Glassine.app to /Applications, opens it
```

Other options: `./build.sh` (build only, into `build/Glassine.app`), `./build.sh --run` (build and open without installing), `./build.sh --debug` (faster compile while hacking). To update later: `git pull && ./build.sh --install`.

The first launch asks for permission to access iCloud Drive. Say yes — that's where the library lives.

You can also open `Package.swift` in Xcode and press Run, which is handy for debugging; the assembled `.app` from `build.sh` is what you want for daily use (it has the icon and a stable identity for macOS permissions).

**Direct download:** [Glassine.dmg](https://github.com/a-libre/glassine/releases/latest/download/Glassine.dmg) — notarized, macOS 14 or later, drag to Applications; it checks for a new version once a day and installs it itself. Every version is under [Releases](https://github.com/a-libre/glassine/releases). **[Glassine Writer](https://apps.apple.com/us/app/glassine-writer/id6808032066?mt=12)** is the same app on the Mac App Store, free; the store updates it. Both routes are described in [RELEASING.md](RELEASING.md): `release.sh` makes the `.dmg`, `appstore.sh` the store package. `./build.sh --appstore` builds the store flavor locally: sandboxed, with its own iCloud folder instead of reading iCloud Drive directly.

## What it does

- **Glass.** The window is a blur of whatever is behind it, tinted by the page's colours — or, behind the glass, deep, slowly moving folds of colour of the app's own, with drift, frost and grain to taste. The page and what lies behind it are one setting, a **look**: eight built in, Soft Sky first; duplicate one and change any colour, with live preview, and export it as one file.
- **Smooth caret.** The insertion point glides between positions instead of jumping. Speed, blink style, width and shape are adjustable — eight shapes, from a plain bar to a pin, a proofreader's wedge, a ghost block and a comet.
- **A library, not a file picker.** Documents live in `iCloud Drive/Glassine` as plain `.md` files and folders. New document is ⌘N; the file takes its name from the first line as you write.
- **Autosave** half a second after you stop typing, and at least every few seconds while you type.
- **Sidebar** with the month as a calendar — a cell a day, shaded by how much of that day's note there is — then recents, starred, folders and tags, hidden and shown with ⌘S — and a Shelf at the bottom for what isn't current, out of the way without being archived. Rows drag into an order of your own, and onto folders.
- **All Documents** (⌘1 or ⌘P): a mosaic of every document with rendered previews, navigable with the arrow keys.
- **Daily notes and the Timelapse.** ⌘3 (or ⌘D) opens today's note, started for you if the day has none; ⌘2 is the Timelapse — today in front, earlier days receding behind it — over the daily notes alone or everything written each day.
- **Open pages.** A document stays open as a page until you close it (⌘W); hold ⌥ and press Tab and the open pages fan out to choose from. No row of tabs.
- **Review** (⌘↩ or ⌘⇧S): the document rendered as HTML in one of fourteen styles — Glass, GitHub, Book, Book Dark, Editorial, Mono, Reader, Gallery, Newspaper, Typewriter, Notebook, Thesis, Verse, Blueprint. Or beside the editor (⌘⇧↩), live, following the caret.
- **Typewriter scrolling, focus mode, word count and reading time.**
- **Markdown, lightly styled.** Syntax stays visible but steps back: headings, emphasis, code, quotes, lists, tasks, links, tags. Or hide it (⌃⌘M): the marks leave the page except in the sentence you're writing.
- **Formatting as you go.** A bar over whatever you select; a menu under a `/` for headings, lists, tasks, quotes, tables, images, code blocks, dividers and dates; chips (⌘⇧H) that put a word in a capsule like a date's. ⌘B and ⌘I put their marks round the words themselves and work together: `***both***` is bold and italic, and an italic line can hold a bold word.
- **Tables.** A pipe table is drawn as a table — a grid, the header on a faint fill, cells that wrap — and Tab moves between its cells; the file keeps every pipe and dash.
- **A paste that keeps its shape.** Rich text from a browser, Word, Notes or Google Docs arrives as Markdown: lists, headings, bold, links, tables.
- **Copy the whole document** as Markdown (⌘⇧C) or rich text (⌥⌘C); export it as a PDF in the current Review style (⌘⇧E).
- **Pictures.** Paste a screenshot, drop an image file, or `/image`: the picture goes into an `Images` folder in the library as a file of its own, the document gets a plain `![](../Images/name.png)` line, and the editor draws the picture in place, scaled to the column. Review, the PDF and a rich-text copy carry it inside the page.
- **The ⌘K command bar** lists what makes sense where you are, and ⌘/ shows every key on one sheet.
- **Sync with GitHub**, for a Mac you'd rather not sign into iCloud on: the library in a private repository of yours, every version kept.
- **A quiet window.** Everything round the page — the sidebar, the headers, Settings, the cards — is set in Avenir Next and New York, in sentence case, with soft rounded rows and buttons. The page keeps the font you chose.

## Where your writing lives

`~/Library/Mobile Documents/com~apple~CloudDocs/Glassine/` — that's the "Glassine" folder at the top level of iCloud Drive in Finder. Every document is a plain `.md` file, folders are folders. Anything you drop in there from Finder or another Mac shows up in the sidebar within a few seconds; anything Glassine writes syncs the usual iCloud way.

Change the location under Settings → Library if you'd rather use a different folder (a Dropbox or Obsidian vault works fine).

The App Store build is sandboxed, so it cannot read iCloud Drive directly; it keeps its documents in an iCloud folder of its own, which Finder also shows as "Glassine" in iCloud Drive (with the app's icon). Pointing it at the folder above through Settings → Library works too, and the permission is remembered.

## Sync with GitHub

For a Mac you'd rather not sign into iCloud on — a work laptop — Settings → Library → Sync keeps the library in a private GitHub repository of yours instead: a fine-grained token for that one repository (Contents: read and write) is all the Mac needs, and nothing else about your accounts touches it. Glassine talks to GitHub's API itself — no git installed, no daemon — pushing each round of changes as one commit a few seconds after each save and pulling every half minute and on coming to the front, so the repository keeps every version of every note. A file changed on both Macs between rounds keeps this Mac's version and writes the other beside it as "… (conflict).md". [The manual page](https://docs.glassine.ink/library/sync) has the click-by-click.

## Saving

Always on. Glassine writes about half a second after you stop typing, at least every four seconds while you type continuously, when you switch documents, when the app loses focus, and on quit. The small dot at the bottom-left tells you what's happening: grey means clean, accent-colored means unsaved edits are pending, and a brief "Saved" with an iCloud check appears after each write. File → Save Now forces a write if you want the reassurance. A document iCloud has not brought down yet says *Coming down from iCloud…* at the foot and stays read-only until the file lands.

If a file changes on disk while it's open and you have no unsaved edits, Glassine reloads it. If both sides changed, your edits win and the other version is kept next to it as "… (conflict).md". Glassine compares file *contents* to decide this, not timestamps — iCloud rewrites modification dates after upload, and trusting them produced phantom conflict copies in the very first build. Any "(conflict)" files from that build are safe to delete.

## Naming

New documents start as "Untitled" and take their file name from the first line as you write (leading `#` and Markdown marks stripped). Rename a file yourself (⌘R or the sidebar's context menu) and Glassine stops touching its name. Turn the whole behavior off in Settings → Library.

## Keyboard

| | |
|---|---|
| ⌘N / ⌘⇧N | New document / new folder |
| ⌘O | Open a Markdown or text file from anywhere, in place |
| ⌘1 ⌘2 ⌘3 | The three numbered rows at the top of the sidebar — All Documents, Timelapse, Today — for the left hand alone while the right is on the mouse. New Document, the row under them, is ⌘N |
| ⌘D (or ⌘3) | Today's note, started for you if the day has none yet. ⌘2 is Timelapse — today in front, earlier days receding behind it; there, ↑ ↓ walk the days, ↩ opens the one in front, ⇥ switches to everything written each day |
| ⌘⇧E | Export the document as a PDF in the current Review style |
| ⌘⇧I | Insert an image from a file (⌘V with a picture on the clipboard, or a drop, does the same) |
| ⌘/ | The shortcut sheet |
| ⌘K | The command bar — what makes sense where you are: Review styles in Review, sorting in the mosaic, modes in the editor |
| ⌘S (or ⌘\) | Show or hide the sidebar |
| ⌘P (or ⌘1) | All Documents — the mosaic view of the whole library |
| ⌘↩ or ⌘⇧S | Review — the document rendered read-only in a chosen style (Esc or the same key leaves) |
| ⌘⇧↩ | The page beside the editor — Review to the right of the text, redrawn as you write and following the caret |
| ⌘⇧C / ⌥⌘C | Copy the whole document as Markdown / as rich text |
| ⌘V / ⌥⇧⌘V | Paste (rich text from anywhere becomes Markdown — lists, headings, bold, links, tables) / paste the plain string as it is |
| Esc | Zoom out one level: Review → editor → wherever the document was opened from (All Documents, or Timelapse for a note opened from a day there), the page shrinking back into its card. In All Documents, Esc clears a search, a tag or a day first, then goes to the Timelapse; in the Timelapse it goes to All Documents |
| ↑↓←→ and ↩ | In All Documents: move between cards and open the selected one (⌘↩ opens it in Review) |
| ⌃⌘T | Typewriter scrolling |
| ⌃⌘F | Focus mode (paragraph or sentence, pick in Settings). Scrolling lifts the dimming so you can read; the next click or keystroke brings it back where the caret lands |
| ⌘B ⌘I ⌘E ⌘⇧X ⌘⇧K | Bold, italic, inline code, strikethrough, link. The marks go round the selected words — inside a space at either end, after a list item's bullet, on each line of several — and the same key takes them off |
| ⌘⇧H | Chip — the selected words in a capsule, `==like this==` |
| `/` | At the start of a line: the slash menu — headings, lists, task, quote, table, image, code block, divider, link, chip, today/tomorrow/yesterday |
| — | Select text and a formatting bar appears over it |
| ⌃⌘M | Hide Markdown syntax — the marks leave the page except in the sentence being written |
| ⌘V over a selection | With a web address on the clipboard, links the selected words instead of replacing them |
| ⌘⌥1 ⌘⌥2 ⌘⌥3 ⌘⌥0 | Heading level / body text |
| ⌘⇧L | Toggle a task checkbox (or click the `[ ]`) |
| ⌘F | Search the library — titles, tags and full text |
| ⌘⇧F | Find in the open document (⌘G for next) |
| ⇥ / ⇧⇥ | Nest or un-nest a list item — bullets, numbers, and tasks; numbered items renumber to fit, and Return on an empty nested item steps back out |
| ⌘R / ⌘⇧R | Rename / reveal the document in Finder |
| ⌘⇧⌫ | Shelve — out of the sidebar, Recents and All Documents, into the Shelf section at the bottom; Unshelve puts it back where it was |
| ⌘⌫ | Move to Trash (asks first; it goes to the macOS Trash, so it's recoverable) |
| ⌥⇥ / ⌥⇧⇥ (or ⌃⇥) | Open pages fanned out across the window: hold ⌥, Tab steps, ⇧Tab back, 1–9 jump, the pointer moves the highlight, ⌫ closes one, Esc leaves them; let go of ⌥, press ↩ or click to open. A tap flips to the page before |
| ⌘W | Close the page; the one under it comes up |
| ⌥⌘W / ⌥⇧⌘W | Close the other pages / close all pages |
| — | Check a task (click its box in the editor or in Review) and, a moment later, it sinks below the last unfinished item in its list, nested items in tow; uncheck it and it rises back to where it was. Settings → Typing turns that off |
| — | Drag a task box or a list bullet or number up or down to reorder the list, nested items in tow |
| ⌘Z ⇧⌘Z | Undo and redo — typing first, then file operations: a new document, a rename, a move, a duplicate, a trash |
| ⌘+ ⌘− ⌘0 | Text size |
| ⌘. | Float on top — the window stays over other apps' windows, and stays on screen when Stage Manager switches to another app. Again to stop; a pin in the footer shows while it floats |
| ⌘, | Settings |
| ⌘⌥⇧D | Copy Debug Info (also in the Help menu) — caret geometry, layout and settings in one paste, for bug reports |

Help → Check for Updates… reads the update feed at glassine.ink and, when there is a newer version, downloads it from GitHub Releases, checks its signature and installs it; the app also checks once a day unless you turn that off in Settings → About. The App Store copy is updated by the store.

Return inside a list continues the list; Return on an empty item ends it.

## Caret

Settings → Caret, with a live line to watch it on. Smooth movement on or off, glide time (default 270 ms, up to 500), whether to also glide while typing or only for arrow keys and clicks, blink style (soft fade, classic, or never), width, and shape: Bar, Pin, Serif, Wedge, Ghost, Comet, Glow or Hollow. Left alone for a few seconds the caret does a trick — a hop, a bounce, a flip, a wiggle — unless you turn that off. The caret takes its color from the look. If Reduce Motion is on in System Settings, gliding and the tricks are disabled automatically.

## Looks

How the window looks is one setting: a **look** — the colours of the page, the glass it is set in, and the folds of colour (or the desktop) behind the glass. Eight come built in, Soft Sky first (a cool page on a deep violet-blue night; the default): Slate, Deep Water, Pine, Plum, Umber, Linen (light) and Desktop. Settings → Look shows them as tiles; pick one and the whole window follows. Under the tiles, the makings of the look on screen — its name, nine colours, the glass material and tint, the folds' three to five colours with drift, frost and grain, or the desktop instead. A built-in look is for looking at; **Duplicate** makes one that is yours, edited in place with everything live behind the card. **Export…** writes a look to a `.glassinelook.json` file with everything inside, and **Import…** reads one. View → Look and the ⌘K command bar apply one from anywhere; ⌘Z in Settings takes a whole look back.

Glass materials, roughly: *Soft glass* is the standard window blur, *Deep glass* is darker and blurrier, *Sidebar glass* is the blur macOS uses for sidebars, *Thin glass* lets more of the desktop through, *Frosted* is a light haze, and *Opaque* turns the blur off entirely.

## All Documents

The mosaic view (⌘1 or ⌘P, the grid row at the top of the sidebar, Esc from the editor, or automatically when nothing is open) lays every document out as a card with its title and a small rendered preview, Craft-style. Cards are arranged shortest-column-first so the grid stays balanced; the current document gets a thin accent outline. The arrow keys move a selection between cards (left/right jump to the nearest card in the next column), Return opens the selected one and ⌘↩ opens it in Review. Search, tag filters and the sort order apply here too, and the right-click menu is the same as in the sidebar. A card can be picked up and carried to another place on the wall; the order you make is *Your order*, the same one the sidebar's rows are dragged into. The sidebar's own Documents tree starts collapsed for the same reason — this is the better way to browse — and remembers it if you open it.

## Review

⌘↩ swaps the editor for a read-only rendering of the document — real HTML in a web view, so tables, nested lists, task lists, code blocks and images all appear the way another Markdown app would show them. Fourteen styles, under View → Review Style or the pill at the top-right: **Glass** (your look's colors, transparent over the blur), **GitHub** (github.com's rendering, light or dark with the look), **Book** (a cream page with drop caps and small-cap headings), **Book Dark** (the same page on warm charcoal, with a terracotta drop cap), **Editorial** (magazine typography: heavy headlines, pull-quotes), **Mono** (a terminal), **Reader**, **Gallery**, **Newspaper**, **Typewriter**, **Notebook**, **Thesis**, **Verse** and **Blueprint** — [the manual shows each](https://docs.glassine.ink/review/review#styles). ⇥ and ⇧⇥ walk the styles. ⌘+ / ⌘− scale the text in Review independently of the editor. Links open in your browser. Esc or ⌘↩ returns to editing at roughly the same place. ⌘⇧↩ keeps the page beside the editor instead, redrawn a beat after you stop typing and following the caret.

## Copying a document

⌘⇧C copies the whole document as Markdown; ⌥⌘C copies it as rich text (RTF and HTML go on the clipboard, so Mail, Notes, Slack and Google Docs keep headings, bold, lists and links). The copy button at the bottom-right of the editor does Markdown on click, with rich text one click-and-hold away, and both are in the right-click menus in the sidebar and All Documents.

## The tour

The first launch opens the tour: not cards to read but a small prompt at the foot of the page that asks for one key at a time and watches you press it — type a few words, ⌘1, ⌘2, Esc, ↩, ⌘↩, ⌘3, ⌥⇥, ⌘K, and a look to pick by eye. Each step lights up when its thing has happened, says in a line what it was, and slides on; twelve steps, about a minute, the page yours throughout. ⇥ skips a step, ⇧⇥ goes back, ✕ ends it (Esc is never taken — it is one of the keys). Help → Tour of Glassine brings it back.

## Open pages

A document stays open as a page until you close it (⌘W), and the pages sit in a stack with the one you are writing on top — no row of tabs. The pips in the footer are the pages; rest the pointer on one for a small picture of it. Hold ⌥ (or ⌃, if that is where your thumb goes) and press Tab: the page steps back and the open pages fan out across it as cards, each the page in little, in the order they were last used, the page before this one already highlighted. Tab steps, ⇧Tab steps back, ⌫ closes one, Esc leaves things, and letting go of the modifier opens the highlighted page, sliding in as the other slides aside — so a tap of ⌥Tab flips to the page you were on before. A row of pips in the footer shows the open pages; the ⌘K command bar lists them by name. ⌥⌘W closes the other pages and ⌥⇧⌘W all of them. The stack is kept between launches. Settings → Library → Keep pages open, off, gives one document at a time.

## Images

⌘V with a picture on the clipboard — a screenshot, a copy out of Preview or a browser — writes it as a PNG into `Images/` at the top of the library and puts `![](../Images/…)` in the document as a paragraph of its own, where the editor draws the picture scaled to the column, its line under it as a caption. Dropping image files on the page copies them in as they are; `/image` and File → Insert Image… (⌘⇧I) open a panel. The `Images` folder shows in Finder and syncs (iCloud and GitHub both), but not in the sidebar — it holds no documents. Moving a document to another folder rewrites its links to match. [The manual page](https://docs.glassine.ink/editor/images).

## Tables

A pipe table shows as a table in the editor: a border with rounded corners, a line under every row and at every column, the header in bold on a faint fill — and the file keeps every pipe and dash, laid out but never shown. Each column is as wide as its widest cell, in any font; a table is never wider than the page, and a cell longer than its column wraps under it. Tab moves to the next cell and selects it; ⇧Tab goes back; Tab from the last cell adds a row. `/table` starts one, and `/table 3x4` one of three columns and four rows. A table pasted from a web page or a spreadsheet arrives as a pipe table already. Review, the PDF and the cards in All Documents draw it as a table too. [The manual page](https://docs.glassine.ink/editor/tables).

## Pasting

⌘V reads the rich flavour of the clipboard — what a browser, Word, Pages, Notes or Google Docs actually put there — and writes it as the Markdown the editor would have written: `-` and `1.` for the lists, nested by their depth and numbered from one; `#` for a heading that was one; `**`, `*`, `~~` and `` ` `` for the weights; `[text](url)` for a link; a pipe table for a table; a fence round a block of code. The plain flavour, which most apps strip of its bullets and numbers, is used only when there is nothing richer. Text copied out of Glassine itself is Markdown already and goes in untouched. ⌥⇧⌘V (Edit → Paste as Plain Text) pastes the plain string as it is.

## Tasks

`- [ ] ` starts a task. Click the brackets to check it off: the line goes strikethrough and fades, and the file gets a `[x]` that any Markdown app understands. Click again to reopen it. ⌘⇧L does the same from the keyboard and turns an ordinary line into a task when there is no box yet. The checkboxes in Review are live too, and a click there writes the `[x]` straight into the file.

## Daily notes

⌘2, or the Timelapse row in the sidebar, opens Timelapse: today's note lying readable at the front, earlier days receding up the corridor behind it — tilted back, smaller and fainter toward the vanishing point. Scroll, or press ↑ and ↓, to walk back through the days; click a card or press ↩ to open it; Esc goes to All Documents and Esc there comes back. ⇥ (or the switch in the header) changes the corridor from the daily notes alone to **everything**: each day holds every document made or last edited then, the day's note first, in a row that recedes like the rest; a day's name opens the day's wall — All Documents narrowed to that day — as does a click on a day in the sidebar's calendar (right-click for the note). ⌘D and ⌘3 — the Today row in the sidebar — skip the corridor and open today's note directly, titled with the date and kept in a `Daily` folder created on first use. Press it again tomorrow and you get tomorrow's.

## Headings

Headings are centered by default, in the editor and in Review alike; Settings → Type turns that off (and switches off the larger heading sizes separately).

## Appearance

Settings → Look → Appearance can follow the system: pick one light look and one dark look and Glassine switches with macOS. Otherwise the chosen look stays put.

![Glassine in the Linen look: a launch checklist on a light page](docs/screenshots/light.jpg)

## Dates

Type `@today`, `@yesterday` or `@tomorrow` followed by a space (or punctuation, or Return) and it becomes the actual date — `@September 1, 2026` in the file, drawn as a small capsule in the editor and in Review. Typing an ISO date like `@2026-09-01` gets the capsule too. Made for daily notes; the file stays plain text that any other app can read.

## Search

⌘F glides the search box from its spot in the mosaic header to the middle of the window and gives it the keyboard, with the mosaic filtering live behind it. Every word you type has to appear somewhere in a document's title, tags or text, ignoring case and accents; documents whose titles match are listed first. In the mosaic, the top result is selected as you type, so Return opens it, and the arrow keys walk the results. Esc clears the search.

## Tags

Write `#tag` anywhere in a document and it appears under Tags in the sidebar. Click a tag to filter the list. Hex colors like `#FFF` are ignored.

## Shelf

For documents that aren't current but aren't finished with either. Right-click one (or a folder) → Shelve, or ⌘⇧⌫ on the open document. It leaves Recents, Starred, the folder tree and All Documents, and appears in a Shelf section at the bottom of the sidebar, collapsed, with a count. Search still finds it. Unshelve puts it back exactly where it was.

On disk it's a plain move into a `Shelf` folder at the top of the library that mirrors the structure underneath (`Essays/Draft.md` becomes `Shelf/Essays/Draft.md`), so it syncs like everything else and nothing about the file changes but where it sits. Undo works on it like any other move.

## Documentation

The full manual — every feature, setting, key and small delight — is at **[docs.glassine.ink](https://docs.glassine.ink)**. It lives in [`docs/site`](docs/site) and is published by Mintlify on every push. `docs/site/docs.json` is the navigation, the pages are `.mdx`, and `mint dev` in that folder previews it. A change someone using Glassine would notice updates the page it belongs to and the changelog in the same commit.

## Project layout

```
Sources/Glassine/
  App/        GlassineApp (scenes, menus), AppState, Settings, Theme, Look (a theme and a backdrop as one), Pages (the open pages)
  Library/    Library (iCloud folder scanning + file operations), Document (autosave, renaming), GitHubSync
  Editor/     GlassineTextView (smooth caret, layout, typewriter, focus), MarkdownStyler, Emphasis (how * and _ pair), MarkdownTable, ImageEmbed, PasteMarkdown, Formatting (the bar over a selection and the slash menu), MarkdownHTML (the page Review shows), StyleConfig, EditorView bridge
  UI/         ContentView, SidebarView, SidebarCalendar, GalleryView (All Documents), DailyTimelineView (the Timelapse), PageCarouselView (the fanned pages), ReviewView, EditorContainerView, SettingsView, TourView, Overlays (the command bar, the prompts), Glass (one recipe for every card), GlassBackground, Chrome (the interface's type and measures, in one place)
  Support/    Distribution (sandbox / App Store differences), DailyNotes, Shelf, Updater (Sparkle), PDFExporter, DemoLibrary, ScreenshotMode (the app photographs itself), HexColor, small extensions
Resources/    Info.plist, icon (make_icon.py draws it), entitlements for each build flavor
docs/appstore/  the store listing, a showcase library, and the script that takes the screenshots
docs/site/    the documentation site (Mintlify): docs.json plus one .mdx per page
site/         glassine.ink, the one-page site (static HTML, served by Vercel; vercel.json holds the redirects; api/appcast.js serves feed/appcast.xml and counts the update checks; screenshots.sh takes the README's and the manual's pictures; the landing page's own are taken by hand in Glassine Demo and brought in by from-store-shots.sh)
tests/        synctest.sh (the merge, with no network), shot-views.sh (the Timelapse in both scopes, a day's wall, the fanned pages, Settings → Look, the tour's steps, the command bar, the shortcut sheet, a prompt), shot-syntax.sh (the editor with the Markdown shown and hidden, tables, emphasis), shot-sidebar.sh (the calendar and a row carried through the tree, on a temp library), shot-toggle.sh (the sidebar shown and hidden in quick succession over a long document), shot-review.sh (one document in every Review style, light and dark, and contact sheets of them), shot-images.sh (a picture on the page, pasted, hidden-syntax, on a card and in Review; pasteboard-image.swift puts one on the clipboard), pastetest.sh (what a paste of HTML or RTF becomes, with no app), keys.sh (real key presses sent to a scratch copy: the fanned pages, ⌘W), emphasis.sh (the pairing of * and _, with no app), marks.sh (⌘B, ⌘I and the other inline marks, driven through the app over a page of selections)
build.sh      assembles and signs Glassine.app (--appstore for the sandboxed flavor, --demo for Glassine Demo.app: sample pages for a library, for pictures and recordings)
release.sh    notarized .dmg for direct download;  appstore.sh  signed .pkg for the Mac App Store
```

## Rebuilding after you change something

Edit anything under `Sources/Glassine/`, then `./build.sh --run`. Incremental builds take a few seconds. If a change misbehaves, Help → Copy Debug Info gives a snapshot of the editor's state that is easy to paste into a chat.

## Known limits (v1)

- One window. Glassine is a single-library app by design.
- Export is PDF only (File → Export as PDF…); the files are plain Markdown, so any converter works on them directly for other formats.
- A picture that is a web address is not drawn in the editor (Review shows it); pictures are not resized by dragging; a picture whose line is deleted stays in the Images folder.
- Tested on macOS 26/27 with Xcode 26. Minimum deployment target is macOS 14.

## Credits

Built by Alex Libre with Claude (Anthropic's Cowork) over an evening in September 2026, starting from a wish list of two things loved about [Paper](https://apps.apple.com/us/app/paper-writing-app-notes/id1143513744) — the glass and the caret — and a few things it lacked. The sidebar and mosaic take their cues from [Craft](https://www.craft.do). No code from either.
