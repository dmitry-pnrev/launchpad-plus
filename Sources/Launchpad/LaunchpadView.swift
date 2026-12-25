import SwiftUI

struct LaunchpadView: View {
    @Bindable var store: LaunchpadStore
    @FocusState private var searchFocused: Bool
    @Namespace private var morph
    @State private var dropTargeted = false
    private var prefs: Preferences { .shared }

    var body: some View {
        GeometryReader { geo in
            let available = geo.size
            let layout = GridLayout(size: available, insets: store.screenInsets, columns: store.gridColumns,
                                    rows: store.gridRows, maxIconSize: CGFloat(prefs.iconSize))
            ZStack {
                // The window itself is frosted glass over the screen. Tapping empty space closes the launcher.
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Like the original: a click on empty space first ends jiggle mode, then closes.
                        if store.selecting { store.cancelSelection() }
                        else if store.isEditing { withAnimation(.spring(duration: 0.3)) { store.isEditing = false } }
                        else { store.dismiss?() }
                    }
                    .contextMenu {
                        if store.selecting { Button(ui("Cancel Selection", "Отменить выбор")) { store.cancelSelection() } }
                        else if !store.showingList && !store.locked {
                            Button(ui("New Folder", "Новая папка")) { store.createFolder() }
                            Button(ui("Add App…", "Добавить приложение…")) { store.chooseApps?() }
                            if store.activeTab == nil {
                                Button(ui("Organize into Folders…", "Разложить по папкам…")) { withAnimation(.spring(duration: 0.35)) { store.showingOrganizer = true } }
                            }
                            Divider()
                        }
                        Button(ui("Settings…", "Настройки…")) { store.openSettings?() }
                    }

                VStack(spacing: 0) {
                    if store.selecting {
                        SelectionControls(store: store)
                            .padding(.top, layout.topInset)
                            .frame(height: layout.topInset + 98, alignment: .bottom)
                    } else {
                        SearchField(text: $store.query, focused: $searchFocused, focusRequest: store.searchFocusRequest)
                            .padding(.top, layout.topInset)
                            .frame(height: layout.topInset + 44, alignment: .bottom)

                        OrderBar(store: store).frame(height: 40).padding(.top, 14)

                    }

                    Group {
                        if !store.showingList {
                            if let tab = store.activeTab, !store.locked, store.entries.isEmpty {
                                Button(ui("Select Apps", "Выбрать приложения")) { store.editTab(tab) }.buttonStyle(.glass)
                                    .frame(maxWidth: .infinity)
                            } else {
                                PagedGrid(store: store, layout: layout)
                            }
                        } else {
                            SearchResults(store: store, layout: layout)
                                .padding(.leading, layout.sidebar).padding(.trailing, 18)
                                .id(store.showHidden ? "hidden" : store.order.rawValue)
                        }
                    }
                    .frame(maxHeight: .infinity)

                    PageDots(store: store)
                        .opacity(!store.showingList && store.pageCount > 1 ? 1 : 0)
                        .frame(height: layout.bottomInset)
                }
                .allowsHitTesting(store.openFolderID == nil)
                .scaleEffect(store.isShown ? 1 : 1.06)
                .opacity(store.isShown ? 1 : 0)
                // Keep the desktop blur and grid intact. Only the organizer needs a second backdrop.
                .opacity(Screenshots.isRendering && store.showingOrganizer ? 0.03 : 1)

                Rectangle()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .opacity(!Screenshots.isRendering && store.showingOrganizer ? 1 : 0)
                    .allowsHitTesting(false)
                    .ignoresSafeArea()

                if let folder = store.openFolder {
                    // The panel's glass and icons morph out of the folder icon (matched geometry);
                    // Remove the full-screen hit target immediately when closing.
                    FolderOverlay(store: store, folder: folder, layout: layout)
                        .transition(.asymmetric(insertion: .opacity, removal: .identity))
                        .zIndex(2)
                }

                if store.showingOrganizer {
                    OrganizeOverlay(store: store)
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                        .zIndex(3)
                }

                if store.undoEntries != nil && !store.showingOrganizer {
                    UndoToast(store: store)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .padding(.bottom, layout.bottomInset + 8)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .zIndex(4)
                }

                if !store.selecting && !store.showHidden && !store.showingOrganizer {
                    TabBar(store: store)
                        .frame(width: layout.sidebar - 18,
                               height: min(geo.size.height * 0.65, CGFloat(102 + 33 * store.tabs.count)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(.leading, 9)
                        .opacity(store.isShown && store.openFolderID == nil ? 1 : 0)
                        .allowsHitTesting(store.openFolderID == nil)
                        .accessibilityHidden(store.openFolderID != nil)
                }

                if let draft = store.tabDraft {
                    TabEditor(store: store, draft: draft).id(draft.id).zIndex(8)
                }

                HStack(spacing: geo.size.width < 960 ? 4 : 12) {
                    CircleButton(symbol: store.refreshState == .completed ? "checkmark" : "arrow.clockwise",
                                 help: ui("Refresh app list", "Обновить список приложений")) {
                        store.refreshInBackground(manual: true)
                    }
                    .accessibilityLabel(ui("Refresh app list", "Обновить список приложений"))
                    .opacity(store.refreshState == .scanning ? 0.15 : 1)
                    .disabled(store.refreshState == .scanning)
                    .overlay {
                        if store.refreshState == .scanning {
                            ProgressView().controlSize(.small).allowsHitTesting(false)
                        }
                    }
                    if !store.showingList {
                        CircleButton(symbol: "checkmark.circle", help: ui("Select apps or folders (⌘ + click)", "Выбрать приложения или папки (⌘ + клик)")) {
                            store.beginSelection()
                        }
                        if !store.locked {
                            CircleButton(symbol: "folder.badge.plus", help: ui("New Folder", "Новая папка")) {
                                store.createFolder()
                            }
                            if store.activeTab == nil {
                                CircleButton(symbol: "wand.and.sparkles", help: ui("Organize into Folders", "Разложить по папкам")) {
                                    withAnimation(.spring(duration: 0.35)) { store.showingOrganizer = true }
                                }
                            }
                        }
                    }
                    CircleButton(symbol: store.showHidden ? "eye.fill" : "eye.slash",
                                 help: store.showHidden ? ui("Back to apps", "Вернуться к приложениям") : ui("Show hidden apps", "Показать скрытые приложения")) {
                        store.toggleHidden()
                    }
                    CircleButton(symbol: "gearshape.fill", help: ui("Settings", "Настройки")) { store.openSettings?() }
                }
                // Top-right, centered on the search bar's row (field is 34pt tall at the bottom of a 44pt band).
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .scaleEffect(geo.size.width < 840 ? 0.8 : 1, anchor: .topTrailing)
                .padding(.trailing, geo.size.width < 960 ? 10 : 28)
                .padding(.top, layout.topInset + 44 - 14 - 20)
                .allowsHitTesting(!store.selecting)
                .opacity(store.isShown && !store.selecting && store.openFolderID == nil && !store.showingOrganizer ? 1 : 0)

                if let drag = store.drag {
                    DragGhost(store: store, drag: drag)
                        .zIndex(10)
                }

                if dropTargeted {
                    DropHint()
                        .padding(.top, layout.topInset + 60)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .allowsHitTesting(false)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(11)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .coordinateSpace(.named(launchpadSpace))
            // Apps dragged in from Finder join the grid, wherever they live on disk.
            .dropDestination(for: URL.self) { urls, _ in
                let apps = urls.filter { $0.pathExtension == "app" }
                guard !store.locked, !store.selecting, !store.showHidden, !apps.isEmpty, store.tabDraft == nil, store.openFolderID == nil, !store.showingOrganizer else { return false }
                store.query = ""
                withAnimation(.spring(duration: 0.35)) { _ = store.addApps(apps) }
                return true
            } isTargeted: { targeted in
                withAnimation(.snappy(duration: 0.2)) { dropTargeted = targeted }
            }
            .environment(\.launchpadNamespace, morph)
            .onAppear { store.viewportWidth = geo.size.width }
            .onChange(of: geo.size.width) { _, width in store.viewportWidth = width }
        }
        .ignoresSafeArea()
        // The field isn't focused up front, so no caret blinks in the empty bar; typing focuses it
        // (see LauncherController.typeIntoSearch) and clearing the search lets go again.
        .onChange(of: store.query) { _, query in if query.isEmpty { searchFocused = false } }
    }
}

/// Grid geometry derived from the screen size and preferences.
struct GridLayout {
    let columns: Int
    let rows: Int
    let iconSize: CGFloat
    let cell: CGSize
    let sidebar: CGFloat
    let gridSize: CGSize
    let topInset: CGFloat
    let bottomInset: CGFloat

    var labelSize: CGFloat { min(13.5, max(10.5, iconSize * 0.155)) }

    init(size: CGSize, insets: EdgeInsets, columns: Int, rows: Int, maxIconSize: CGFloat) {
        self.columns = columns
        self.rows = rows
        let area = Self.gridArea(size: size, insets: insets)
        topInset = area.top
        bottomInset = area.bottom
        sidebar = Self.rail(size.width)
        gridSize = area.size
        cell = CGSize(width: area.size.width / CGFloat(columns), height: area.size.height / CGFloat(rows))
        // Big displays get bigger icons rather than a denser grid.
        let screenScale = min(max(area.size.height / 730, 1), 1.4)
        iconSize = max(32, min(maxIconSize * screenScale * 1.25, cell.width * 0.79, (cell.height - 34) / 1.03))
    }

    private static func rail(_ width: CGFloat) -> CGFloat { max(124, min(166, width * 0.103)) }

    /// The space the icon grid gets after the search bar, page dots and screen edges.
    private static func gridArea(size: CGSize, insets: EdgeInsets) -> (size: CGSize, top: CGFloat, bottom: CGFloat) {
        let top = insets.top + max(28, size.height * 0.045)
        let bottom = insets.bottom + 56
        let sidePadding = rail(size.width) + 18
        let height = size.height - top - 44 - 40 - bottom - 30
        return (CGSize(width: max(200, size.width - sidePadding), height: max(150, height)), top, bottom)
    }

    /// Columns and rows for a screen: the Settings values, or a fit to the screen when "Fit grid to screen" is on.
    @MainActor static func fittingGrid(size: CGSize, insets: EdgeInsets) -> (columns: Int, rows: Int) {
        let prefs = Preferences.shared
        guard prefs.autoGrid else { return (prefs.columns, prefs.rows) }
        let area = gridArea(size: size, insets: insets)
        // Aim for roughly the classic 7 x 5 Launchpad; small screens drop columns/rows, big ones add a little.
        let columns = Int((area.size.width / 185).rounded())
        let rows = Int((area.size.height / 150).rounded())
        return (min(max(columns, 4), 8), min(max(rows, 3), 6))
    }
}

/// Shown while something is dragged in from Finder.
private struct DropHint: View {
    var body: some View {
        Label(ui("Drop apps to add them to Launchpad Plus", "Отпустите приложения, чтобы добавить их в Launchpad Plus"), systemImage: "plus.app")
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .launchpadGlass(.regular.tint(.white.opacity(0.14)), in: .capsule)
            .environment(\.colorScheme, .dark)
    }
}

// MARK: - Search

struct SearchField: View {
    @Binding var text: String
    var focused: FocusState<Bool>.Binding
    /// Changes when typing starts elsewhere; the field then takes focus with the caret after the typed text.
    var focusRequest: Int
    @State private var selection: TextSelection?
    @State private var hovering = false
    @Namespace private var glyph

    private var active: Bool { focused.wrappedValue || !text.isEmpty }

    var body: some View {
        // Launchpad's search: a compact rounded rectangle whose "Search" prompt sits centered while idle,
        // then slides to the leading edge once you click or type.
        ZStack {
            if !active {
                HStack(spacing: 5) {
                    magnifier
                    Text(ui("Search", "Поиск"))
                        .font(.system(size: 13, weight: .regular))
                }
                .foregroundStyle(.white.opacity(hovering ? 0.75 : 0.6))
                .allowsHitTesting(false)
            }
            HStack(spacing: 6) {
                if active {
                    magnifier.foregroundStyle(.white.opacity(0.8))
                }
                ZStack(alignment: .leading) {
                    if focused.wrappedValue && text.isEmpty {
                        Text(ui("Search", "Поиск"))
                            .font(.system(size: 13, weight: .regular))
                            .foregroundStyle(.white.opacity(0.45))
                            .allowsHitTesting(false)
                    }
                    TextField("", text: $text, selection: $selection)
                        .textFieldStyle(.plain)
                        .focused(focused)
                        .font(.system(size: 13, weight: .regular))
                        .foregroundStyle(.white)
                }
                if !text.isEmpty {
                    Button { text = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.6))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .help(ui("Clear search", "Очистить поиск"))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
            }
        }
        .padding(.horizontal, 9)
        .frame(width: 260, height: 30)
        .contentShape(.rect(cornerRadius: 9, style: .continuous))
        .launchpadGlass(.regular.tint(.white.opacity(active ? 0.16 : hovering ? 0.12 : 0.08)),
                        in: .rect(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(.white.opacity(active ? 0.28 : 0), lineWidth: 1)
        )
        .onHover { hovering = $0 }
        .animation(.snappy(duration: 0.22), value: active)
        .animation(.snappy(duration: 0.18), value: text.isEmpty)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onChange(of: focusRequest) { focusAtEnd() }
        // Focusing a text field selects its contents; put the caret after them so the next key appends.
        .onChange(of: focused.wrappedValue) { _, isFocused in if isFocused { selection = TextSelection(insertionPoint: text.endIndex) } }
        .environment(\.colorScheme, .dark)
    }

    private var magnifier: some View {
        Image(systemName: "magnifyingglass")
            .font(.system(size: 12, weight: .medium))
            .matchedGeometryEffect(id: "magnifier", in: glyph)
    }

    private func focusAtEnd() {
        selection = TextSelection(insertionPoint: text.endIndex)
        focused.wrappedValue = true
    }
}

struct SearchResults: View {
    @State private var scrolledFromTop = false
    private enum Anchor { case top }
    let store: LaunchpadStore
    let layout: GridLayout

    var body: some View {
        let results = store.searchResults
        if results.isEmpty {
            VStack(spacing: 6) {
                Text(store.showHidden && store.hiddenItems.isEmpty ? ui("No hidden apps", "Нет скрытых приложений") : ui("No results", "Нет результатов"))
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                Text(store.showHidden && store.hiddenItems.isEmpty ? ui("Click Done to go back", "Нажмите «Готово», чтобы вернуться") : ui("Try another search", "Попробуйте другой запрос"))
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
            }
            .frame(maxWidth: 400)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(layout.cell.width), spacing: 0), count: layout.columns), spacing: 0) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, app in
                            AppCell(store: store, app: app, iconSize: layout.iconSize, highlighted: index == store.selection)
                                .frame(width: layout.cell.width, height: layout.cell.height)
                                .contentShape(Rectangle())
                                .overlay(alignment: .topTrailing) {
                                    if store.showHidden {
                                        Image(systemName: "arrow.uturn.backward.circle.fill")
                                            .font(.title2).foregroundStyle(.white).padding(6).allowsHitTesting(false)
                                    }
                                }
                                .onTapGesture { if store.showHidden { store.restore(app) } else { store.launch(app) } }
                                .help(store.showHidden ? ui("Unhide in Launchpad Plus", "Вернуть в Launchpad Plus") : app.name)
                                .onHover { if $0 { store.selection = index } }
                                .contextMenu {
                                    if store.showHidden {
                                        Button(ui("Unhide in Launchpad Plus", "Вернуть в Launchpad Plus")) { store.restore(app) }
                                        Button(ui("Unblock App in Terminal…", "Разблокировать приложение в Терминале…")) { TerminalAction.confirm(app) }
                                    } else {
                                        AppMenu(store: store, app: app, folderID: nil)
                                    }
                                }
                                .modifier(HideControl(store: store, app: app, size: layout.iconSize))
                        }
                    }
                    .frame(width: layout.gridSize.width)
                    .padding(.top, 16)
                    .id(Anchor.top)
                }
                .scrollIndicators(.never)
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y > 0.5 } action: { _, moved in
                    scrolledFromTop = moved
                }
                .onChange(of: store.keyboardSelectionRequest) {
                    guard results.indices.contains(store.selection) else { return }
                    proxy.scrollTo(results[store.selection].id)
                }
                .onChange(of: store.query) {
                    if scrolledFromTop { proxy.scrollTo(Anchor.top, anchor: .top) }
                }
            }
        }
    }
}

// MARK: - Paged grid

struct PagedGrid: View {
    let store: LaunchpadStore
    let layout: GridLayout

    var body: some View {
        LayerGrid(store: store, layout: layout, count: store.pageCount)
            .frame(width: layout.gridSize.width, height: layout.gridSize.height)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(launchpadSpace)) } action: { frame in
                store.gridViewport = frame
            }
            .padding(.leading, layout.sidebar).padding(.trailing, 18)
            .padding(.top, 16)
    }
}

private struct LayerGrid: NSViewRepresentable {
    let store: LaunchpadStore
    let layout: GridLayout
    let count: Int

    func makeNSView(context: Context) -> GridClip {
        GridClip(store: store, layout: layout)
    }

    func updateNSView(_ view: GridClip, context: Context) {
        view.configure(layout, count: count)
    }
}

// The AppKit clip owns the viewport. The entire strip, including live glass
// and labels, moves in one layer transaction without rebuilding SwiftUI cells.
final class GridClip: NSView {
    private let host = NSView()
    private var pages: [Int: NSHostingView<GridPage>] = [:]
    private var grid: GridLayout
    private var count = 0
    private var center = -1
    private var idleGeneration = 0
    private weak var store: LaunchpadStore?
    private var dimensions: [CGFloat] = []
    private var stride: CGFloat = 1
    private var base: CGFloat = 0

    init(store: LaunchpadStore, layout: GridLayout) {
        self.store = store
        grid = layout
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = true
        layer?.masksToBounds = true
        host.wantsLayer = true
        addSubview(host)
        store.gridClip = self
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard store?.openFolderID == nil else { return nil }
        return super.hitTest(point)
    }

    func configure(_ layout: GridLayout, count: Int) {
        guard let store else { return }
        let size = layout.gridSize
        let key = [size.width, size.height, layout.iconSize, layout.cell.width, layout.cell.height, CGFloat(count)]
        guard key != dimensions else { return }
        dimensions = key
        stride = size.width
        if self.count != 0 && (grid.gridSize != size || grid.cell != layout.cell || grid.iconSize != layout.iconSize) {
            for view in pages.values { view.removeFromSuperview() }
            pages.removeAll()
        }
        if self.count == 0 && count > 2 {
            // Load pixels ahead of the first long swipe or search. Actual
            // page views are mounted separately, only when needed or idle.
            let extra = (0..<count).filter { abs($0 - store.currentPage) > 1 }
            let paths = extra.prefix(3).flatMap { store.iconsOnPage($0) }
            IconCache.shared.prewarm(Array(paths.prefix(128)))
        }
        grid = layout
        self.count = count
        center = -1
        host.setFrameSize(NSSize(width: stride * CGFloat(count), height: size.height))
        move(to: store.currentPage, offset: store.swipeOffset)
    }

    // Only the current page and neighbours are visible. Bound the total
    // number of hosts (including hidden ones for rapid reversals) to five.
    private func displayPages(around page: Int) {
        guard count > 0, let store else { return }
        let next = min(max(0, page), count - 1)
        guard next != center else { return }
        center = next
        // Changing NSView.isHidden forces SwiftUI to revalidate its view tree.
        // Cull the backing layer instead. GridClip clips all offscreen hits.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for index in Array(pages.keys) {
            if index >= count || abs(index - next) > 4 {
                pages.removeValue(forKey: index)?.removeFromSuperview()
            } else {
                let opacity: CGFloat = abs(index - next) > 1 ? 0 : 1
                if let view = pages[index], view.alphaValue != opacity { view.alphaValue = opacity }
            }
        }
        for index in max(0, next - 1)...min(count - 1, next + 1) where pages[index] == nil {
            mount(index, store: store)
        }
        while pages.count > 5, let far = pages.keys.max(by: { abs($0 - next) < abs($1 - next) }) {
            pages.removeValue(forKey: far)?.removeFromSuperview()
        }
    }

    private func mount(_ index: Int, store: LaunchpadStore) {
        let view = NSHostingView(rootView: GridPage(store: store, layout: grid, index: index))
        view.sizingOptions = []
        view.frame = CGRect(x: CGFloat(index) * stride, y: 0, width: stride, height: grid.gridSize.height)
        view.wantsLayer = true
        pages[index] = view
        host.addSubview(view)
    }

    // Prepare at most one hidden host per idle interval. Never wait for disk
    // or construct speculative pages in a swipe, drag or folder transition.
    private func prepareAhead(after delay: Double) {
        idleGeneration &+= 1
        let token = idleGeneration
        guard pages.count < min(5, count) else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.idleGeneration == token, let store = self.store,
                  self.canPrepare(store) else { return }
            let candidates = (2...4).flatMap { [self.center + $0, self.center - $0] }
            guard let index = candidates.first(where: { (0..<self.count).contains($0) && self.pages[$0] == nil }) else { return }
            IconCache.shared.prewarm(store.iconsOnPage(index)) { [weak self, weak store] in
                guard let self, let store, self.idleGeneration == token, self.canPrepare(store),
                      self.pages[index] == nil, self.pages.count < 5 else { return }
                self.mount(index, store: store)
                self.pages[index]?.layoutSubtreeIfNeeded()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.pages[index]?.alphaValue = 0
                CATransaction.commit()
                self.prepareAhead(after: 0.08)
            }
        }
    }

    private func canPrepare(_ store: LaunchpadStore) -> Bool {
        window != nil && store.gridClip === self && store.swipeOffset == 0 && store.drag == nil &&
            store.openFolderID == nil && !store.showingList && !store.showingOrganizer && !store.isEditing
    }

    // AppKit hit-testing uses view frames. Commit the visual translation before
    // a press so the icon under the pointer receives it even during deceleration.
    func syncHitTesting() {
        guard let store else { return }
        let x = -CGFloat(store.currentPage) * stride + store.swipeOffset
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        base = x
        host.layer?.transform = CATransform3DIdentity
        host.setFrameOrigin(NSPoint(x: x, y: 0))
        CATransaction.commit()
    }

    func move(to page: Int, offset: CGFloat) {
        let x = -CGFloat(page) * stride + offset
        // A normal one-page turn is exclusively a layer translation. Recycle
        // the trailing page after settling, or when a longer swipe crosses it.
        let position = max(0, -x / stride)
        if offset == 0 || abs(position - CGFloat(center)) > 1 {
            displayPages(around: Int(position.rounded()))
        }
        if offset == 0 {
            syncHitTesting()
            prepareAhead(after: 0.45)
            return
        }
        idleGeneration &+= 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        host.layer?.transform = CATransform3DMakeTranslation(x - base, 0, 0)
        CATransaction.commit()
    }
}

private extension EnvironmentValues {
    @Entry var isBackgroundGrid = false
}

private struct GridPage: View {
    let store: LaunchpadStore
    let layout: GridLayout
    let index: Int

    var body: some View {
        PageView(store: store, entries: Array(store.page(index)), layout: layout)
            .frame(width: layout.gridSize.width, height: layout.gridSize.height)
            .geometryGroup()
            .coordinateSpace(.named(launchpadSpace))
            .environment(\.colorScheme, .dark)
            .environment(\.isBackgroundGrid, true)
    }
}

struct PageView: View {
    let store: LaunchpadStore
    let entries: [LayoutEntry]
    let layout: GridLayout

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<layout.rows, id: \.self) { row in
                HStack(spacing: 0) {
                    ForEach(0..<layout.columns, id: \.self) { col in
                        let i = row * layout.columns + col
                        if i < entries.count {
                            EntryCell(store: store, entry: entries[i], layout: layout)
                        } else {
                            Color.clear.frame(width: layout.cell.width, height: layout.cell.height)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SelectionControls: View {
    @Bindable var store: LaunchpadStore

    var body: some View {
        VStack(spacing: 8) {
            if !store.locked {
                TextField(ui("Folder name", "Название папки"), text: $store.groupName)
                    .textFieldStyle(.roundedBorder).frame(width: 260)
            }
            HStack(spacing: 14) {
                Text(store.marked.isEmpty ? ui("Select apps or folders", "Выберите приложения или папки") : ui("Selected: \(store.marked.count)", "Выбрано: \(store.marked.count)"))
                    .foregroundStyle(.white)
                Button(ui("Cancel", "Отмена")) { store.cancelSelection() }.buttonStyle(.glass)
                if store.selectingFolders == false && !store.running.isDisjoint(with: store.marked) {
                    Button(ui("Quit Selected…", "Завершить выбранные…")) { store.quitApps(store.marked) }.buttonStyle(.glass)
                }
                if !store.locked {
                    Button(store.selectingFolders == true ? ui("Merge", "Объединить") : ui("Create Folder", "Создать папку")) {
                        store.groupMarked()
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(store.marked.count < 2)
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}

struct EntryCell: View {
    let store: LaunchpadStore
    let entry: LayoutEntry
    let layout: GridLayout

    var body: some View {
        let isTarget = store.folderTargetID == entry.id
        let isDragged = store.drag?.id == entry.id
        let selectable = store.selectingFolders.map { $0 == (entry.folder != nil) } ?? true
        let checked = store.marked.contains(entry.id)
        content(isTarget: isTarget)
            .wiggle(store.isEditing && !isDragged, seed: entry.id)
            .opacity(isDragged ? 0 : selectable ? 1 : 0.35) // the floating copy stands in while dragging
            .frame(width: layout.cell.width, height: layout.cell.height)
            .overlay {
                if store.selecting && selectable {
                    Image(systemName: checked ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22, weight: .semibold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, Color.accentColor)
                        .background(.black.opacity(0.35), in: Circle())
                        .offset(x: layout.iconSize * 0.37, y: -layout.iconSize * 0.45)
                        .allowsHitTesting(false)
                }
            }
            // Where the dragged icon will land when released.
            .overlay { if isDragged && store.folderTargetID == nil { LandingSlot(iconSize: layout.iconSize) } }
            .contentShape(Rectangle())
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                guard !store.locked, !store.selecting else { return }
                withAnimation(.spring(duration: 0.3)) { store.isEditing = true }
            })
            .arrangeGesture(store, id: entry.id, source: .grid, iconSize: layout.iconSize, activate: open)
            .contextMenu {
                if selectable {
                    Button(checked ? ui("Deselect", "Снять выделение") : ui("Select", "Выбрать")) { store.mark(entry) }
                    if !store.locked && checked && store.marked.count >= 2 {
                        Button(store.selectingFolders == true ? ui("Merge", "Объединить") : ui("Create Folder", "Создать папку")) { store.groupMarked() }
                    }
                }
                if !store.selecting { Divider(); menu }
            }
            .modifier(HideControl(store: store, app: store.apps[entry.id], size: layout.iconSize))
    }

    @ViewBuilder
    private func content(isTarget: Bool) -> some View {
        switch entry {
        case .app(let path):
            if let app = store.apps[path] {
                AppCell(store: store, app: app, iconSize: layout.iconSize, highlighted: false, mergeTarget: isTarget)
            }
        case .folder(let folder):
            FolderCell(store: store, folder: folder, iconSize: layout.iconSize, highlighted: isTarget,
                       isOpen: store.openFolderID == folder.id)
        }
    }

    private func open() {
        if store.selecting {
            store.mark(entry)
            return
        }
        switch entry {
        case .app(let path):
            if let app = store.apps[path] { store.launch(app) }
        case .folder(let folder):
            withAnimation(.spring(duration: 0.4, bounce: 0.12)) { store.openFolderID = folder.id }
        }
    }

    @ViewBuilder
    private var menu: some View {
        switch entry {
        case .app(let path):
            if let app = store.apps[path] { AppMenu(store: store, app: app, folderID: nil) }
        case .folder(let folder):
            Button(ui("Open", "Открыть")) { open() }
            Button(ui("Ungroup Folder", "Расформировать папку")) { withAnimation(.spring(duration: 0.3)) { store.ungroup(folder.id) } }.disabled(store.locked)
        }
    }
}

struct AppMenu: View {
    let store: LaunchpadStore
    let app: AppInfo
    let folderID: UUID?

    var body: some View {
        Button(ui("Open", "Открыть")) { store.launch(app) }
        Button(ui("Search Aliases…", "Псевдонимы для поиска…")) { store.editAliases(app) }
        if store.running.contains(app.id) {
            Button(ui("Restart…", "Перезапустить…")) { store.quitApps([app.id], restart: true) }
            Button(ui("Quit…", "Завершить…")) { store.quitApps([app.id]) }
        }
        if store.isNew(app.id) {
            Button(ui("Remove NEW Badge", "Снять пометку NEW")) { store.dismissNew(app.id) }
        }
        Button(ui("Show in Finder", "Показать в Finder")) { store.showInFinder(app) }
        Button(ui("Unblock App in Terminal…", "Разблокировать приложение в Терминале…")) { TerminalAction.confirm(app) }
        if !store.locked { layoutActions }
    }

    @ViewBuilder private var layoutActions: some View {
        let groups = store.folderGroups(for: app.id)
        if !groups.isEmpty {
            Menu(ui("Move to Folder", "Переместить в папку")) {
                ForEach(groups) { group in
                    Section(group.name) {
                        ForEach(group.folders, id: \.id) { folder in
                            Button(folder.name) { store.moveToFolder(folder.id, app: app.id, in: group.id) }
                        }
                    }
                }
            }
        }
        if !store.tabs.isEmpty && !store.unavailablePaths(for: nil).contains(app.id) {
            Menu(ui("Add to Tab", "Добавить во вкладку")) {
                ForEach(store.tabs) { tab in
                    Button(tab.name) { store.addToTab(app.id, id: tab.id) }
                }
            }
        }
        if let tab = store.activeTab, tab.paths.contains(app.id), folderID == nil {
            Button(ui("Remove from Tab", "Убрать из вкладки")) {
                store.commitTab(name: tab.name, paths: tab.paths.subtracting([app.id]), id: tab.id)
            }
        }
        if !store.showingList && folderID == nil && store.index(of: app.id) != nil {
            Button(ui("Create Folder with “\(app.name)”", "Создать папку с «\(app.name)»")) {
                withAnimation(.spring(duration: 0.35)) { store.createFolder(with: app.id) }
            }
        }
        if let folderID {
            Divider()
            Button(ui("Remove from Folder", "Убрать из папки")) {
                withAnimation(.spring(duration: 0.3)) { store.removeFromFolder(folderID, app: app.id) }
            }
        }
    }
}

// MARK: - Cells

struct AppCell: View {
    let store: LaunchpadStore
    let app: AppInfo
    let iconSize: CGFloat
    var highlighted = false
    var mergeTarget = false
    var matchID: String? = nil
    @Environment(\.isBackgroundGrid) private var isBackgroundGrid
    private var hoverEnabled: Bool { !isBackgroundGrid || store.openFolderID == nil }
    @State private var hovering = false
    @Environment(\.launchpadNamespace) private var morph

    var body: some View {
        VStack(spacing: 7) {
            ZStack {
                if mergeTarget {
                    // Same shape the new folder will have, so the icon sits concentrically inside it.
                    Color.clear
                        .frame(width: iconSize, height: iconSize)
                        .launchpadGlass(.regular, in: .rect(cornerRadius: iconSize * 0.24, style: .continuous))
                }
                Image(decorative: IconCache.shared.icon(for: app.id), scale: 2)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: iconSize, height: iconSize)
                    .appleBadge(app, size: iconSize)
                    .overlay(alignment: .topLeading) {
                        if store.isNew(app.id) {
                            Text("NEW").font(.system(size: iconSize < 60 ? 8 : 10, weight: .bold))
                                .foregroundStyle(Color(red: 0.53, green: 1, blue: 0.66))
                                .padding(.horizontal, 4).padding(.vertical, 2)
                                .background(Color(red: 0.01, green: 0.23, blue: 0.12).opacity(0.94), in: Capsule())
                                .accessibilityLabel(ui("New app", "Новое приложение"))
                                .allowsHitTesting(false)
                        }
                    }
                    .matched(matchID, in: morph)
                    .scaleEffect(mergeTarget ? 0.7 : (hovering && hoverEnabled ? 1.05 : 1))
            }
            .frame(width: iconSize * 1.03, height: iconSize * 1.03)
            Text(app.name)
                .font(.system(size: min(13, max(11, iconSize * 0.15)), weight: .regular))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: iconSize * 1.6)
        }
        .padding(6)
        .overlay(alignment: .bottom) {
            if store.running.contains(app.id) {
                Circle().fill(.white).frame(width: 4, height: 4)
                    .shadow(radius: 1).allowsHitTesting(false)
                    .accessibilityLabel(ui("Running", "Запущено"))
            }
        }
        .background {
            if highlighted {
                RoundedRectangle(cornerRadius: 18).fill(.white.opacity(0.18))
            }
        }
        .onChange(of: !hovering || hoverEnabled) { _, enabled in if !enabled { hovering = false } }
        .onHover { h in
            guard hoverEnabled else { return }
            withAnimation(.easeOut(duration: 0.12)) { hovering = h }
        }
        .animation(.spring(duration: 0.25), value: mergeTarget)
    }
}

struct FolderIcon: View {
    let store: LaunchpadStore
    let folder: Folder
    let size: CGFloat
    /// Whether this copy takes part in the open/close morph (the drag ghost doesn't).
    var matched = true
    @Environment(\.launchpadNamespace) private var morph

    var body: some View {
        // Concentric geometry: each tile's corner radius is the folder's radius minus the padding,
        // so the inner corners run parallel to the outer ones.
        // Solve for the padding p that makes both hold:
        //   tileRadius = outerRadius - p          (concentric corners)
        //   tileRadius = k * tile                 (tiles keep an app-icon squircle shape)
        //   tile = (side - 2p - 2 * gap) / 3
        let side = size * 0.86
        let outerRadius = side * 0.24
        let gap = side * 0.045
        let k: CGFloat = 0.33
        let padding = (outerRadius - k * (side - 2 * gap) / 3) / (1 - 2 * k / 3)
        let tile = (side - padding * 2 - gap * 2) / 3
        let tileRadius = outerRadius - padding
        let apps = Array(folder.apps.prefix(9))

        VStack(spacing: gap) {
            ForEach(0..<3, id: \.self) { row in
                HStack(spacing: gap) {
                    ForEach(0..<3, id: \.self) { col in
                        let i = row * 3 + col
                        if i < apps.count {
                            MiniIcon(path: apps[i], size: tile, radius: tileRadius)
                                .matched(matched ? "mini-" + folder.id.uuidString + apps[i] : nil, in: morph)
                        } else {
                            Color.clear.frame(width: tile, height: tile)
                        }
                    }
                }
            }
        }
        .frame(width: side, height: side) // grid fills from the top-left, like the original
        .background {
            Color.clear
                .matched(matched ? "folder-" + folder.id.uuidString : nil, in: morph)
                .launchpadGlass(.regular, in: .rect(cornerRadius: outerRadius, style: .continuous))
        }
        .frame(width: size, height: size)
    }
}

/// An app icon with its built-in transparent margin trimmed, clipped to a given corner radius.
struct MiniIcon: View {
    let path: String
    let size: CGFloat
    let radius: CGFloat

    var body: some View {
        Image(decorative: IconCache.shared.icon(for: path), scale: 2)
            .resizable()
            .interpolation(.high)
            // macOS icons draw their body in 824 of 1024 points; scale that body to fill the tile.
            .frame(width: size * 1024 / 824, height: size * 1024 / 824)
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: radius, style: .continuous))
    }
}

struct FolderCell: View {
    let store: LaunchpadStore
    let folder: Folder
    let iconSize: CGFloat
    var highlighted = false
    var isOpen = false
    @Environment(\.isBackgroundGrid) private var isBackgroundGrid
    private var hoverEnabled: Bool { !isBackgroundGrid || store.openFolderID == nil }
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 7) {
            Group {
                // While open, the icon lives on as the panel; leave its slot empty.
                if isOpen {
                    Color.clear.frame(width: iconSize, height: iconSize)
                } else {
                    FolderIcon(store: store, folder: folder, size: iconSize)
                        .overlay(alignment: .topLeading) {
                            if folder.apps.contains(where: { store.isNew($0) }) {
                                Circle().fill(.green).frame(width: 11, height: 11)
                                    .overlay(Circle().stroke(.white.opacity(0.85), lineWidth: 1.5))
                                    .shadow(radius: 2).allowsHitTesting(false)
                                    .accessibilityLabel(ui("Contains new apps", "Есть новые приложения"))
                            }
                        }
                }
            }
            .scaleEffect(highlighted ? 1.15 : (hovering && hoverEnabled ? 1.05 : 1))
            .frame(width: iconSize * 1.03, height: iconSize * 1.03)
            Text(folder.name)
                .font(.system(size: min(13, max(11, iconSize * 0.15)), weight: .regular))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: iconSize * 1.6)
        }
        .padding(6)
        .onChange(of: !hovering || hoverEnabled) { _, enabled in if !enabled { hovering = false } }
        .onHover { h in
            guard hoverEnabled else { return }
            withAnimation(.easeOut(duration: 0.12)) { hovering = h }
        }
        .animation(.spring(duration: 0.25), value: highlighted)
    }
}

// MARK: - Folder overlay

struct FolderOverlay: View {
    let store: LaunchpadStore
    let folder: Folder
    let layout: GridLayout
    @FocusState private var nameFocused: Bool
    @State private var addingApps: Bool

    init(store: LaunchpadStore, folder: Folder, layout: GridLayout) {
        self.store = store
        self.folder = folder
        self.layout = layout
        _addingApps = State(initialValue: folder.apps.isEmpty)
    }
    @Environment(\.launchpadNamespace) private var morph

    var body: some View {
        // Square-ish rows, at least 3 across: 7 apps → 3 + 3 + 1, 16 → 4 x 4, 30 → 6 x 5.
        let count = max(folder.apps.count, 1)
        let maxColumns = max(3, min(6, layout.columns - 1))
        let columns = min(count, min(maxColumns, max(3, Int(Double(count).squareRoot().rounded(.up)))))
        let cell = CGSize(width: min(layout.cell.width, 150), height: min(layout.cell.height, 150))
        let totalRows = (folder.apps.count + columns - 1) / columns
        let visibleRows = max(1, min(totalRows, Int(layout.gridSize.height * 0.7 / cell.height)))
        ZStack {
            Color.black.opacity(0.56)
                .contentShape(Rectangle())
                .onTapGesture { withAnimation(.spring(duration: 0.34, bounce: 0.05)) { store.closeFolder() } }

            VStack(spacing: 18) {
                TextField(ui("Folder name", "Название папки"), text: Binding(
                    get: { folder.name },
                    set: { name in store.updateFolder(folder.id) { $0.name = name } }
                ))
                .textFieldStyle(.plain)
                .multilineTextAlignment(.center)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.white)
                .focused($nameFocused)
                .frame(maxWidth: 360)
                .overlay(alignment: .trailing) {
                    Button { withAnimation(.spring(duration: 0.3)) { addingApps.toggle() } } label: {
                        Image(systemName: addingApps ? "checkmark" : "plus")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .launchpadGlass(.regular.interactive(), in: .circle)
                    .help(addingApps ? ui("Finish adding apps", "Завершить добавление") : ui("Add apps", "Добавить приложения"))
                    .offset(x: 44)
                }

                .disabled(store.locked)

                if addingApps && !store.locked {
                    AddAppsPicker(store: store, folderID: folder.id) {
                        withAnimation(.spring(duration: 0.3)) { addingApps = false }
                    }
                    .transition(.opacity)
                } else if folder.apps.isEmpty {
                    Text(ui("Drag apps here or click “+”.", "Перетащите приложения сюда или нажмите «+»."))
                        .foregroundStyle(.secondary)
                        .frame(height: 80)
                }

                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(cell.width), spacing: 0), count: columns), spacing: 0) {
                        ForEach(folder.apps, id: \.self) { path in
                            if let app = store.apps[path] {
                                let size = min(layout.iconSize, cell.width * 0.7)
                                AppCell(store: store, app: app, iconSize: size, matchID: "app-" + path)
                                    .wiggle(store.isEditing && store.drag?.id != path, seed: path)
                                    .opacity(store.drag?.id == path ? 0 : 1)
                                    .frame(width: cell.width, height: cell.height)
                                    .overlay { if store.drag?.id == path { LandingSlot(iconSize: size) } }
                                    .contentShape(Rectangle())
                                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                                        guard !store.locked else { return }
                                        withAnimation(.spring(duration: 0.3)) { store.isEditing = true }
                                    })
                                    .arrangeGesture(store, id: path, source: .folder(folder.id), iconSize: size) { store.launch(app) }
                                    .reportsFrame(LaunchpadStore.frameKey(path, inFolder: true), to: store)
                                    .contextMenu { AppMenu(store: store, app: app, folderID: folder.id) }
                                    .modifier(HideControl(store: store, app: app, size: size))
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .frame(height: CGFloat(visibleRows) * cell.height)
            }
            .padding(30)
            .frame(width: min(max(CGFloat(columns) * cell.width + 60, addingApps ? 600 : 420), layout.gridSize.width + 160))
            .background {
                // Grows out of the folder icon's glass when opening, and shrinks back into it when closing.
                Color.clear
                    .matched("folder-" + folder.id.uuidString, in: morph)
                    .launchpadGlass(.regular, in: .rect(cornerRadius: 40, style: .continuous))
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(launchpadSpace)) } action: { store.folderPanelFrame = $0 }
            .onDisappear { store.folderPanelFrame = .zero }
            .environment(\.colorScheme, .dark)
        }
        .onChange(of: nameFocused) { _, focused in store.editingFolderName = focused }
        .onAppear {
            // A brand-new folder starts with its name selected and the app picker open.
            if folder.name == ui("New Folder", "Новая папка") && folder.apps.count <= 1 {
                nameFocused = true
            }
        }
    }
}

// MARK: - Chrome

struct PageDots: View {
    let store: LaunchpadStore

    var body: some View {
        HStack(spacing: 10) {
            ForEach(0..<store.pageCount, id: \.self) { page in
                Circle()
                    .fill(.white.opacity(page == store.currentPage ? 0.95 : 0.4))
                    .frame(width: 7, height: 7)
                    .contentShape(Rectangle().inset(by: -6))
                    .onTapGesture {
                        store.navigate(to: page)
                    }
            }
        }
        .shadow(color: .black.opacity(0.25), radius: 2)
    }
}

struct CircleButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .launchpadGlass(.regular.interactive(), in: .circle)
        .help(help)
    }
}

extension View {
    /// matchedGeometryEffect when both an id and a namespace are available.
    @ViewBuilder
    func matched(_ id: String?, in namespace: Namespace.ID?) -> some View {
        if let id, let namespace {
            matchedGeometryEffect(id: id, in: namespace)
        } else {
            self
        }
    }
}

/// A soft outline marking the slot a dragged icon will snap into.
struct LandingSlot: View {
    let iconSize: CGFloat

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: iconSize * 0.225, style: .continuous)
        shape
            .fill(.white.opacity(0.1))
            .overlay(shape.strokeBorder(.white.opacity(0.35), lineWidth: 1.5))
            .frame(width: iconSize * 0.84, height: iconSize * 0.84)
            // Same spot as the icon in a cell (the label sits below it).
            .offset(y: -(7 + iconSize * 0.155 * 1.25) / 2)
            .transition(.opacity)
            .allowsHitTesting(false)
    }
}

private struct HideControl: ViewModifier {
    let store: LaunchpadStore
    let app: AppInfo?
    let size: CGFloat
    @Environment(\.isBackgroundGrid) private var isBackgroundGrid
    private var hoverEnabled: Bool { !isBackgroundGrid || store.openFolderID == nil }
    @State private var hovering = false

    func body(content: Content) -> some View {
        content.overlay {
            if let app, !store.locked, hovering, hoverEnabled, !store.showHidden, !store.selecting, store.drag == nil {
                Button {
                    withAnimation(.easeOut(duration: 0.18)) { store.hide(app) }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, .black.opacity(0.78))
                        .frame(width: 24, height: 24).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(ui("Hide in Launchpad Plus", "Скрыть в Launchpad Plus"))
                .accessibilityLabel(ui("Hide “\(app.name)”", "Скрыть «\(app.name)»"))
                .offset(x: size * 0.38, y: -size * 0.38 - 12)
            }
        }
        .onChange(of: !hovering || hoverEnabled) { _, enabled in if !enabled { hovering = false } }
        .onHover { hovering = hoverEnabled && $0 }
    }
}

extension View {
    func appleBadge(_ app: AppInfo?, size: CGFloat) -> some View {
        overlay(alignment: .bottomTrailing) {
            if app?.isBuiltIn == true && Preferences.shared.showAppleBadge {
                let diameter = min(23, max(12, size * 0.26))
                Image(systemName: "apple.logo")
                    .font(.system(size: diameter * 0.62))
                    .foregroundStyle(.white)
                    .frame(width: diameter, height: diameter)
                    .background(.black.opacity(0.66), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.48), lineWidth: 0.8))
                    .shadow(color: .black.opacity(0.22), radius: 1, y: 1)
                    .padding(size * 0.035)
                    .help(ui("Built-in macOS app", "Встроенное приложение macOS"))
                    .accessibilityLabel(ui("Built-in macOS app", "Встроенное приложение macOS"))
            }
        }
    }
}
