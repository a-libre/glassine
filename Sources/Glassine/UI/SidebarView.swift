import SwiftUI

/// Craft-style library sidebar: header, search, New Document, Recents, Starred,
/// Folders (tree), Tags.
struct SidebarView: View {
    @EnvironmentObject var state: AppState
    @FocusState private var searchFocused: Bool
    /// The coordinate space the carry works in — the whole sidebar, which
    /// does not move when the tree scrolls.
    static let space = "sidebar"
    /// The seam between rows of the tree; the carry's arithmetic uses it.
    static let rowSpacing: CGFloat = 2
    @State private var drag = SidebarDrag()
    /// How tall the tree's viewport is, so the ground under the rows reaches
    /// the footer and a press anywhere on it carries the window.
    @State private var groundHeight: CGFloat = 0
    @State private var recentsExpanded = true
    @State private var starredExpanded = true
    @State private var tagsExpanded = true
    /// The folder tree starts closed: All Documents is the better way to
    /// browse, and a closed tree is most of what keeps the sidebar short.
    /// Opening it is remembered, under a key no folder can be called.
    private static let documentsKey = "*documents"

    private var theme: Theme { state.theme }

    /// What the sidebar lists instead of the tree: a search's or a tag's
    /// results. A day's wall is the mosaic's business — the calendar stays,
    /// since it is how the day was reached and how the next one will be.
    private var sidebarResults: [DocumentRef]? {
        guard state.tagFilter != nil || !state.searchText.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return state.filteredDocuments
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
                .padding(.horizontal, 8)
                .padding(.top, 6)
                .padding(.bottom, 10)
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Self.rowSpacing) {
                    allDocumentsRow
                    timelapseRow
                    todayRow
                    newDocumentRow
                        .padding(.bottom, 12)
                    if sidebarResults == nil {
                        SidebarCalendar()
                            .padding(.bottom, 12)
                    }
                    if let loose = state.looseDocument {
                        SectionHeader(title: "Elsewhere", expanded: .constant(true))
                        LooseDocumentRow(doc: loose)
                            .padding(.bottom, 12)
                    }
                    if let filtered = sidebarResults {
                        filterHeader
                        if filtered.isEmpty {
                            emptyLabel("Nothing matches")
                        }
                        ForEach(keyed(filtered, "search")) { item in
                            DocumentRow(doc: item.doc, depth: 0, showsFolder: true)
                        }
                    } else {
                        if !state.recentDocuments.isEmpty {
                            SectionHeader(title: "Recents", expanded: $recentsExpanded)
                            if recentsExpanded {
                                ForEach(keyed(Array(state.recentDocuments.prefix(6)), "recent")) { item in
                                    DocumentRow(doc: item.doc, depth: 0, showsFolder: true)
                                }
                            }
                        }
                        if !state.starredDocuments.isEmpty {
                            SectionHeader(title: "Starred", expanded: $starredExpanded)
                                .padding(.top, 14)
                            if starredExpanded {
                                ForEach(keyed(state.starredDocuments, "starred")) { item in
                                    DocumentRow(doc: item.doc, depth: 0, showsFolder: true)
                                }
                            }
                        }
                        SectionHeader(title: "Documents", expanded: documentsExpanded, trailing: {
                            AnyView(HStack(spacing: 2) {
                                if !documentsExpanded.wrappedValue {
                                    Text("\(state.activeDocuments.count)")
                                        .font(Chrome.detail)
                                        .monospacedDigit()
                                        .opacity(0.35)
                                        .padding(.trailing, 4)
                                        .contentTransition(.numericText())
                                        .animation(.easeOut(duration: 0.25), value: state.activeDocuments.count)
                                        .transition(.opacity)
                                }
                                SidebarIconButton(systemName: "folder.badge.plus", help: "New Folder (⌘⇧N)") {
                                    state.promptNewFolder(in: "")
                                }
                                SortMenu()
                            })
                        })
                        .folderDropTarget("")
                        .padding(.top, 14)
                        if documentsExpanded.wrappedValue {
                            FolderContents(folder: state.library.root, depth: 0)
                        }
                        if let shelf = state.library.folder(withID: Shelf.folder),
                           !shelf.documents.isEmpty || !shelf.folders.isEmpty {
                            SectionHeader(title: "Shelf", expanded: shelfExpanded, trailing: {
                                AnyView(Text("\(shelf.allDocuments.count)")
                                    .font(Chrome.detail)
                                    .monospacedDigit()
                                    .opacity(0.35)
                                    .padding(.trailing, 6)
                                    .contentTransition(.numericText())
                                    .animation(.easeOut(duration: 0.25), value: shelf.allDocuments.count))
                            })
                            .padding(.top, 14)
                            .help("Documents set aside. Still here, still searchable; Unshelve puts one back where it was.")
                            if shelfExpanded.wrappedValue {
                                FolderContents(folder: shelf, depth: 0)
                                    .opacity(0.72)
                            }
                        }
                        if !state.library.tags.isEmpty {
                            SectionHeader(title: "Tags", expanded: $tagsExpanded)
                                .padding(.top, 14)
                            if tagsExpanded {
                                ForEach(state.library.tags) { tag in
                                    TagRow(tag: tag)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 24)
                }
                .padding(.horizontal, 8)
                // Rows arriving and leaving — a new document, a shelved one, a
                // finished search — slide rather than blink.
                .animation(.easeOut(duration: 0.22), value: state.library.generation)
                .animation(.easeOut(duration: 0.18), value: state.searchText.isEmpty && state.tagFilter == nil)
                .frame(maxWidth: .infinity, minHeight: groundHeight, alignment: .topLeading)
                // The ground under the rows carries the window.
                .background(Color.clear.dragsWindowByGround())
                .background(ScrollHostFinder { drag.scrollView = $0 })
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: { drag.viewport = $0; groundHeight = $0.height }
            footer
        }
        .coordinateSpace(name: Self.space)
        .environment(drag)
        .frame(maxHeight: .infinity)
        .foregroundStyle(theme.text.color)
        .onExitCommand { searchFocused = false; state.searchText = "" }
        .onAppear { takeSearchFocusIfAsked() }
        .onChange(of: state.searchFocusRequest) { _, _ in takeSearchFocusIfAsked() }
        .background(sidebarBackground)
    }

    private var documentsExpanded: Binding<Bool> {
        Binding(get: { state.settings.isExpanded(Self.documentsKey) },
                set: { state.settings.setExpanded(Self.documentsKey, $0) })
    }

    /// Closed unless opened, and remembered like a folder — the Shelf is
    /// there to be out of the way.
    private var shelfExpanded: Binding<Bool> {
        Binding(get: { state.settings.isExpanded(Shelf.folder) },
                set: { state.settings.setExpanded(Shelf.folder, $0) })
    }

    /// ⌘F lands here unless the mosaic is showing (it has its own box).
    private func takeSearchFocusIfAsked() {
        guard state.searchFocusPending, !state.galleryOnScreen else { return }
        state.searchFocusPending = false
        DispatchQueue.main.async { searchFocused = true }
    }

    // MARK: - Pieces

    private var header: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 68) // room for the traffic lights
            wordmark
            Spacer()
            SidebarIconButton(systemName: "sidebar.left", help: "Hide Sidebar (⌘S)") {
                state.toggleSidebar()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .padding(.top, 6)
    }

    /// The wordmark picture, read from the bundle once. (Asked of the bundle
    /// on every pass of the sidebar's body, it was read from the disk again
    /// each time — on the main thread, at animation rate.)
    static let wordmarkImage: NSImage? = Bundle.main.image(forResource: "wordmark")

    /// The hand-made wordmark, tinted with the theme's text color — the foil
    /// grain lives in the image's alpha. Type stands in if the asset is missing.
    @ViewBuilder
    private var wordmark: some View {
        if let image = SidebarView.wordmarkImage {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(height: 14)
                .foregroundStyle(theme.text.color)
                .opacity(0.62)
        } else {
            Text("Glassine")
                .font(Chrome.title(15))
                .opacity(0.6)
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .opacity(0.5)
            TextField("Search", text: $state.searchText)
                .textFieldStyle(.plain)
                .font(Chrome.text(13))
                .focused($searchFocused)
                .onSubmit {
                    if let first = state.filteredDocuments?.first { state.open(first) }
                }
            if !state.searchText.isEmpty {
                Button {
                    state.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).opacity(0.45)
                }
                .buttonStyle(.plain)
            } else if !searchFocused {
                Text("⌘F")
                    .font(Chrome.detail)
                    .opacity(0.3)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .help("Search titles, tags and text (⌘F)")
        .background(
            RoundedRectangle(cornerRadius: Chrome.fieldRadius, style: .continuous)
                .fill(theme.text.color.opacity(searchFocused ? (theme.isDark ? 0.11 : 0.08) : (theme.isDark ? 0.06 : 0.045)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Chrome.fieldRadius, style: .continuous)
                .strokeBorder(theme.text.color.opacity(searchFocused ? 0.14 : 0.06), lineWidth: 1)
        )
        .animation(.easeOut(duration: 0.15), value: searchFocused)
    }

    // The four rows at the top: the two views, today's note and a new page,
    // each a key away, drawn alike.
    private var allDocumentsRow: some View {
        SidebarActionRow(symbol: "square.grid.2x2", title: "All Documents", keys: "⌘1",
                         selected: state.galleryOnScreen) { state.showGallery() }
    }

    private var timelapseRow: some View {
        SidebarActionRow(symbol: "calendar", title: "Timelapse", keys: "⌘2",
                         selected: state.showingDaily) { state.showDaily() }
            .help("Timelapse — today's note in front, earlier days receding behind it (⌘2).")
    }

    /// Today's note, made on first use: the third numbered row, so the day's
    /// page is one key away like the two views above it.
    private var todayRow: some View {
        SidebarActionRow(symbol: "sun.max", title: "Today", keys: "⌘3",
                         selected: state.todaysNoteOnScreen) { state.openTodaysNote() }
            .help("Today's note — in the Daily folder, started for you if the day has none yet (⌘3 or ⌘D).")
    }

    private var newDocumentRow: some View {
        SidebarActionRow(symbol: "square.and.pencil", title: "New Document", keys: "⌘N",
                         selected: false) { state.newDocument() }
    }

    private var filterHeader: some View {
        HStack(spacing: 6) {
            if let tag = state.tagFilter {
                Text("#\(tag)")
                    .font(Chrome.text(12, .medium))
                    .foregroundStyle(theme.accent.color)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
                Button {
                    state.tagFilter = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).opacity(0.45)
                }
                .buttonStyle(.plain)
            } else {
                Text("Results")
                    .chromeLabel()
            }
            Spacer()
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
    }

    private func emptyLabel(_ text: String) -> some View {
        Text(text)
            .font(Chrome.text(12.5))
            .italic()
            .opacity(0.4)
            .padding(.horizontal, 10)
            .frame(height: 28)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Image(systemName: state.library.isInICloud ? "icloud" : "folder")
                .font(.system(size: 11.5))
                .opacity(0.42)
            Text(state.library.isInICloud ? "iCloud Drive" : state.library.rootURL.lastPathComponent)
                .font(Chrome.detail)
                .opacity(0.42)
                .lineLimit(1)
            Spacer()
            if state.sync.isConnected {
                SyncGlyph()
            }
            Text("\(state.library.allDocuments.count)")
                .font(Chrome.detail)
                .monospacedDigit()
                .opacity(0.38)
                .contentTransition(.numericText())
                .animation(.easeOut(duration: 0.25), value: state.library.allDocuments.count)
            // Settings is an overlay in this window, not a window of its own, so
            // this is a plain button: a SettingsLink asks for a Settings scene
            // the app no longer has, and does nothing.
            SidebarIconButton(systemName: "gearshape", help: "Settings (⌘,)") {
                state.showingSettings = true
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
    }

    @ViewBuilder
    private var sidebarTint: Color { theme.sidebarTintColor.asColor }
    private var dividerLine: Color { theme.text.color.opacity(theme.isDark ? 0.09 : 0.08) }

    private var sidebarBackground: some View {
        ZStack {
            // Over a backdrop there is nothing to frost — the folds are smooth
            // already, and the blur materials cannot see a Metal layer anyway —
            // so the sidebar is a veil over the colour rather than a blur of it.
            if state.settings.data.backdrop == BackdropPreset.desktopID {
                VisualEffectBackground(material: .sidebar)
            } else {
                (theme.isDark ? Color.black : Color.white).opacity(0.18)
            }
            LinearGradient(
                colors: [sidebarTint.opacity(theme.sidebarOpacity), sidebarTint.opacity(theme.sidebarOpacity * 0.7)],
                startPoint: .top, endPoint: .bottom
            )
            HStack {
                Spacer()
                LinearGradient(
                    stops: [.init(color: .clear, location: 0), .init(color: dividerLine, location: 0.1),
                            .init(color: dividerLine, location: 0.9), .init(color: .clear, location: 1)],
                    startPoint: .top, endPoint: .bottom
                )
                .frame(width: 1)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Rows

/// One of the rows at the top of the sidebar: a symbol, a name, and — under
/// the pointer — the key that opens it from anywhere. The symbol is drawn
/// in the text's own colour, stepped back; the accent is kept for what the
/// writer made (the days of the calendar, a star, a tag).
struct SidebarActionRow: View {
    @EnvironmentObject var state: AppState
    let symbol: String
    let title: String
    let keys: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .opacity(selected || hovering ? 0.92 : 0.62)
                    .frame(width: 20)
                Text(title)
                    .font(Chrome.row)
                Spacer()
                Text(keys)
                    .font(Chrome.detail)
                    .opacity(hovering ? 0.42 : 0)
            }
            .padding(.horizontal, 10)
            .frame(height: Chrome.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle(theme: state.theme, selected: selected))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}


/// The same document can appear in several sidebar sections; SwiftUI needs
/// distinct identities for each appearance.
struct KeyedDoc: Identifiable {
    let section: String
    let doc: DocumentRef
    var id: String { section + "|" + doc.id }
}

func keyed(_ docs: [DocumentRef], _ section: String) -> [KeyedDoc] {
    docs.map { KeyedDoc(section: section, doc: $0) }
}

/// The name over a group of rows, in sentence case and stepped back. Its
/// chevron shows while the group is closed or the pointer is over the name:
/// an open group needs no mark to say so.
struct SectionHeader: View {
    let title: String
    @Binding var expanded: Bool
    var trailing: (() -> AnyView)? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 5) {
                    Text(title)
                        .font(Chrome.label)
                        .opacity(hovering ? 0.75 : 0.5)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0))
                        .opacity(hovering ? 0.5 : (expanded ? 0 : 0.35))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: hovering)
            Spacer()
            if let trailing { trailing() }
        }
        .padding(.horizontal, 10)
        .frame(height: 26)
    }
}

struct FolderContents: View {
    @EnvironmentObject var state: AppState
    let folder: LibraryFolder
    let depth: Int

    /// The Shelf is a folder on disk but a section of its own in the sidebar.
    private var subfolders: [LibraryFolder] {
        folder.isRoot ? folder.folders.filter { $0.id != Shelf.folder } : folder.folders
    }

    var body: some View {
        ForEach(subfolders) { sub in
            FolderRow(folder: sub, depth: depth)
        }
        let shown = state.sorted(folder.documents)
        ForEach(Array(keyed(shown, "tree").enumerated()), id: \.element.id) { i, item in
            DocumentRow(doc: item.doc, depth: depth, slot: ReorderSlot(folder: folder.id, index: i, shown: shown))
        }
        if folder.isRoot && subfolders.isEmpty && folder.documents.isEmpty {
            Text("No documents yet")
                .font(Chrome.text(12.5)).italic().opacity(0.4)
                .padding(.horizontal, 10).frame(height: 28)
        }
    }
}

struct FolderRow: View {
    @EnvironmentObject var state: AppState
    let folder: LibraryFolder
    let depth: Int
    @State private var hovering = false

    private var expanded: Bool { state.settings.isExpanded(folder.id) }
    private var isTarget: Bool { state.newDocumentFolder == folder.id }

    var body: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                state.settings.setExpanded(folder.id, !expanded)
            }
            state.selectedFolder = folder.id
        } label: {
            HStack(spacing: 0) {
                // The chevron stands in the row's margin, so a folder's
                // symbol and name line up with the documents' beside it.
                Image(systemName: "chevron.right")
                    .font(.system(size: 7.5, weight: .semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                    .opacity(hovering ? 0.6 : 0.32)
                    .frame(width: 10)
                Image(systemName: "folder")
                    .font(.system(size: 13))
                    .opacity(expanded || hovering ? 0.92 : 0.62)
                    .frame(width: 20)
                Text(folder.name)
                    .font(Chrome.row)
                    .lineLimit(1)
                    .padding(.leading, 10)
                Spacer(minLength: 6)
                Text("\(folder.allDocuments.count)")
                    .font(Chrome.detail)
                    .monospacedDigit()
                    .opacity(hovering ? 0 : 0.35)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: folder.allDocuments.count)
                if hovering {
                    SidebarIconButton(systemName: "plus", help: "New Document in \(folder.name)") {
                        state.newDocument(in: folder.id)
                    }
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .padding(.leading, CGFloat(depth) * Chrome.indent)
            .padding(.trailing, 8)
            .frame(height: Chrome.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle(theme: state.theme, selected: false, emphasized: isTarget))
        .folderDropTarget(folder.id)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .transition(.opacity.combined(with: .offset(y: -4)))
        .contextMenu {
            Button("New Document Here") { state.newDocument(in: folder.id) }
            Button("New Subfolder…") { state.promptNewFolder(in: folder.id) }
            Divider()
            Button("Rename…") { state.promptRename(folder.id, isFolder: true) }
            Button("Reveal in Finder") { state.library.revealInFinder(folder.id) }
            Divider()
            Button(Shelf.holds(folder.id) ? "Unshelve" : "Shelve") { state.toggleShelved(folder.id) }
            Button("Move to Trash", role: .destructive) { state.trash(folder.id) }
        }
        if expanded {
            FolderContents(folder: folder, depth: depth + 1)
        }
    }
}

/// A file from outside the library, for as long as it is open: its name,
/// where it lives, and the two things that can be done with it.
struct LooseDocumentRow: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var doc: DocumentModel

    private var place: String {
        (doc.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    var body: some View {
        Button { } label: {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .font(.system(size: 13))
                    .opacity(0.9)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 1) {
                    Text(doc.title)
                        .font(Chrome.row)
                        .lineLimit(1)
                    Text(place)
                        .font(Chrome.detail)
                        .opacity(0.42)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 10)
            .frame(height: Chrome.tallRowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle(theme: state.theme, selected: true))
        .transition(.opacity.combined(with: .offset(y: -4)))
        .help("Open from outside the library; edited and saved where it is")
        .contextMenu {
            Button("Add to Library") { state.addLooseDocumentToLibrary() }
            Button("Reveal in Finder") { state.revealCurrentDocument() }
        }
    }
}

struct DocumentRow: View {
    @EnvironmentObject var state: AppState
    @Environment(SidebarDrag.self) private var drag: SidebarDrag?
    let doc: DocumentRef
    let depth: Int
    var showsFolder: Bool = false
    /// Set for the rows of the folder tree, which can be picked up and carried.
    var slot: ReorderSlot? = nil
    @State private var hovering = false
    @State private var pressed = false
    /// This row is the one under the pointer, lifted.
    @State private var carrying = false
    /// Let go, and gliding into its gap before the order is written down.
    @State private var settling = false

    /// A tree row's height; the carry steps by this plus the seam.
    static let treeHeight: CGFloat = Chrome.rowHeight

    private var selected: Bool { state.selection == doc.id }
    private var starred: Bool { state.settings.isStarred(doc.id) }

    var body: some View {
        Group {
            if slot != nil {
                carriedRow
            } else {
                Button {
                    state.open(doc)
                } label: {
                    label
                }
                .buttonStyle(HoverRowStyle(theme: state.theme, selected: selected))
            }
        }
        .onHover { hovering = $0 }
        .transition(.opacity.combined(with: .offset(y: -4)))
        .help(doc.modified.shortRelative)
        .contextMenu {
            Button(starred ? "Unstar" : "Star") { state.toggleStar(doc.id) }
            Button("Rename…") { state.promptRename(doc.id, isFolder: false) }
            Button("Duplicate") { state.duplicate(doc.id) }
            Divider()
            Button("Copy as Markdown") { state.copyDocument(doc, asMarkdown: true) }
            Button("Copy as Rich Text") { state.copyDocument(doc, asMarkdown: false) }
            Divider()
            Menu("Move To") {
                Button("Documents (top level)") { state.move(doc.id, toFolder: "") }
                ForEach(state.moveTargets) { f in
                    Button(f.id.replacingOccurrences(of: "/", with: " / ")) { state.move(doc.id, toFolder: f.id) }
                }
            }
            Button(Shelf.holds(doc.id) ? "Unshelve" : "Shelve") { state.toggleShelved(doc.id) }
            Divider()
            Button("Reveal in Finder") { state.library.revealInFinder(doc.id) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(doc.url.path, forType: .string)
            }
            Divider()
            Button("Move to Trash", role: .destructive) { state.trash(doc.id) }
        }
        .zIndex(carrying ? 1 : 0)
    }

    private var label: some View {
        HStack(spacing: 10) {
            Image(systemName: "doc.text")
                .font(.system(size: 13))
                .opacity(selected || hovering ? 0.92 : 0.55)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(doc.title)
                    .font(Chrome.row)
                    .lineLimit(1)
                if showsFolder && !doc.folder.isEmpty {
                    Text(doc.folder)
                        .font(Chrome.detail)
                        .opacity(0.42)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if starred {
                Image(systemName: "star.fill")
                    .font(.system(size: 9))
                    .foregroundStyle(state.theme.accent.color.opacity(0.8))
                    .transition(.scale(scale: 0.3).combined(with: .opacity))
            }
        }
        .animation(Motion.quiet(.spring(response: 0.32, dampingFraction: 0.55)), value: starred)
        .padding(.leading, CGFloat(depth) * Chrome.indent + 10)
        .padding(.trailing, 10)
        .frame(height: showsFolder && !doc.folder.isEmpty ? Chrome.tallRowHeight : Self.treeHeight)
        .contentShape(Rectangle())
    }

    // MARK: - Carrying

    /// A tree row: pressed, it is a button; moved, it lifts and travels with
    /// the pointer while its neighbours step aside (SidebarReorder.swift).
    private var carriedRow: some View {
        let dark = state.theme.isDark
        return label
            .background(
                // A plate under the lifted row, so the rows it crosses do not
                // show through it.
                RoundedRectangle(cornerRadius: Chrome.rowRadius, style: .continuous)
                    .fill(state.theme.sidebarTintColor.asColor.opacity(carrying ? (dark ? 0.72 : 0.9) : 0))
            )
            .modifier(HoverRowChrome(theme: state.theme, selected: selected || carrying, pressed: pressed))
            .offset(y: shift)
            .animation(Motion.quiet(.spring(response: 0.3, dampingFraction: 0.78)), value: shift)
            .offset(y: carrying ? (drag?.lift ?? 0) : 0)
            .scaleEffect(carrying ? 1.025 : 1)
            .shadow(color: .black.opacity(carrying ? (dark ? 0.45 : 0.18) : 0), radius: carrying ? 9 : 0, y: carrying ? 4 : 0)
            .animation(.easeOut(duration: 0.16), value: carrying)
            .gesture(carryGesture)
    }

    /// How far this row steps aside for the one being carried past it.
    private var shift: CGFloat {
        guard let drag, let slot, drag.active, !carrying, drag.folder == slot.folder else { return 0 }
        let i = slot.index
        if drag.from < drag.to, i > drag.from, i <= drag.to { return -SidebarDrag.pitch }
        if drag.to < drag.from, i >= drag.to, i < drag.from { return SidebarDrag.pitch }
        return 0
    }

    private var carryGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .named(SidebarView.space))
            .onChanged { v in
                let moved = hypot(v.translation.width, v.translation.height)
                if !carrying {
                    if moved < 4 { pressed = true; return }
                    guard let drag, let slot, !drag.active, !settling else { return }
                    pressed = false
                    carrying = true
                    drag.begin(id: doc.id, folder: slot.folder, index: slot.index, count: slot.count, at: v.startLocation)
                }
                drag?.update(to: v.location)
            }
            .onEnded { v in
                pressed = false
                if carrying {
                    letGo()
                } else if hypot(v.translation.width, v.translation.height) < 4 {
                    state.open(doc)
                }
            }
    }

    private func letGo() {
        guard let drag, let slot else { carrying = false; return }
        switch drag.outcome() {
        case .move(let folder):
            carrying = false
            drag.clear()
            state.move(doc.id, toFolder: folder)
        case .place(let to):
            let target = CGFloat(to - slot.index) * SidebarDrag.pitch
            let commit = {
                // The row is drawn exactly where the new order puts it, so the
                // order can change under it without a flicker.
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) {
                    if to != slot.index { state.placeDocument(doc.id, at: to, in: slot.folder, shown: slot.shown) }
                    carrying = false
                    settling = false
                    drag.clear()
                }
            }
            if GlassineTextView.reduceMotion || abs(drag.lift - target) < 1 { commit(); return }
            settling = true
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { drag.lift = target }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.27, execute: commit)
        }
    }
}

struct TagRow: View {
    @EnvironmentObject var state: AppState
    let tag: TagInfo

    var body: some View {
        Button {
            state.tagFilter = tag.name
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "number")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(state.theme.accent.color.opacity(0.85))
                    .frame(width: 20)
                Text(tag.name)
                    .font(Chrome.row)
                    .lineLimit(1)
                Spacer()
                Text("\(tag.count)")
                    .font(Chrome.detail)
                    .monospacedDigit()
                    .opacity(0.35)
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.25), value: tag.count)
            }
            .padding(.horizontal, 10)
            .frame(height: Chrome.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle(theme: state.theme, selected: false))
        .transition(.opacity.combined(with: .offset(y: -4)))
    }
}

struct SortMenu: View {
    @EnvironmentObject var state: AppState
    @State private var hovering = false

    var body: some View {
        Menu {
            Picker("Sort by", selection: Binding(
                get: { state.settings.data.sortDocumentsBy },
                set: { state.settings.data.sortDocumentsBy = $0 }
            )) {
                ForEach(SortMode.allCases) { m in Text(m.label).tag(m) }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: "arrow.up.arrow.down")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.08 : 0))
                )
                .contentShape(Rectangle())
        }
        // Drawn as the small buttons beside it are — the borderless menu
        // style set its own, heavier, glyph.
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .opacity(hovering ? 0.9 : 0.5)
        .onHover { hovering = $0 }
        .help("Sort documents")
    }
}

struct SidebarIconButton: View {
    let systemName: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .opacity(hovering ? 0.9 : 0.5)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.primary.opacity(hovering ? 0.08 : 0))
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

/// The state of the sync with GitHub, in the sidebar's footer: two arrows,
/// turning while a round runs, dim between rounds, warm when GitHub can't
/// be reached or has said no. Click for a round now; hover for the words.
struct SyncGlyph: View {
    @EnvironmentObject var state: AppState
    @State private var turning = false

    private var theme: Theme { state.theme }

    private var syncing: Bool { if case .syncing = state.sync.status { return true } else { return false } }
    private var troubled: Bool {
        switch state.sync.status {
        case .offline, .failed: return true
        default: return false
        }
    }

    var body: some View {
        Button {
            state.sync.sync()
        } label: {
            Image(systemName: troubled ? "exclamationmark.arrow.triangle.2.circlepath" : "arrow.triangle.2.circlepath")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(troubled ? Color(nsColor: .systemOrange).opacity(0.85) : theme.text.color.opacity(syncing ? 0.8 : 0.35))
                .rotationEffect(.degrees(turning ? 360 : 0))
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("GitHub: \(state.sync.statusText). Click to sync now.")
        .onChange(of: syncing) { _, now in spin(now) }
        .onAppear { spin(syncing) }
    }

    private func spin(_ on: Bool) {
        if on {
            withAnimation(.linear(duration: 1.1).repeatForever(autoreverses: false)) { turning = true }
        } else {
            withAnimation(.easeOut(duration: 0.3)) { turning = false }
        }
    }
}

/// A row's plate: a soft rounded highlight when selected, fainter on hover.
struct HoverRowStyle: ButtonStyle {
    let theme: Theme
    let selected: Bool
    var emphasized: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(HoverRowChrome(theme: theme, selected: selected, emphasized: emphasized, pressed: configuration.isPressed))
    }
}

/// The highlight behind a row, for buttons and for the carried rows alike.
/// While a row is being carried the others keep still: no hover glow under
/// the one passing over them.
struct HoverRowChrome: ViewModifier {
    let theme: Theme
    let selected: Bool
    var emphasized: Bool = false
    let pressed: Bool
    @State private var hovering = false
    @Environment(SidebarDrag.self) private var drag: SidebarDrag?

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: Chrome.rowRadius, style: .continuous)
                    .fill(theme.text.color.opacity(fillOpacity))
            )
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }

    private var fillOpacity: Double {
        let dark = theme.isDark
        if selected { return dark ? 0.12 : 0.09 }
        if pressed { return dark ? 0.10 : 0.08 }
        if hovering, !(drag?.active ?? false) { return dark ? 0.065 : 0.05 }
        if emphasized { return dark ? 0.035 : 0.025 }
        return 0
    }
}

extension NSColor {
    var asColor: Color { Color(nsColor: self) }
}
