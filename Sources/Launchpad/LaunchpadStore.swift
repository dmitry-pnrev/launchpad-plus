import AppKit
import SwiftUI
import Observation

/// All launcher state: installed apps, the user's arrangement, and transient UI state.
@MainActor @Observable
final class LaunchpadStore {
    private(set) var apps: [String: AppInfo] = [:]
    private var filteredApps: [String: AppInfo] = [:]
    var hideBuiltIns = false {
        didSet {
            guard oldValue != hideBuiltIns else { return }
            if persistsLayout { UserDefaults.standard.set(hideBuiltIns, forKey: "hideBuiltIns") }
            cancelDrag()
            cancelSelection()
            clearUndo()
            closeFolder()
            tabDraft = nil
            showingOrganizer = false
            partitionApps(apps.merging(filteredApps) { first, _ in first })
            currentPage = 0
            swipeOffset = 0
            selection = 0
            scheduleBackup()
        }
    }

    private func partitionApps(_ installed: [String: AppInfo]) {
        filteredApps = hideBuiltIns ? installed.filter { $0.value.isBuiltIn } : [:]
        apps = hideBuiltIns ? installed.filter { !$0.value.isBuiltIn } : installed
    }

    // Only the visible projection participates in grid edits. The saved layout
    // also retains filtered slots, including entire folders and tab membership.
    private func visible(_ layout: [LayoutEntry]) -> [LayoutEntry] {
        guard !filteredApps.isEmpty else { return layout }
        return layout.compactMap { entry in
            guard var folder = entry.folder else { return filteredApps[entry.id] == nil ? entry : nil }
            folder.apps.removeAll { filteredApps[$0] != nil }
            return folder.apps.isEmpty && folder.id != openFolderID ? nil : .folder(folder)
        }
    }

    private func preservingFiltered(_ edited: [LayoutEntry], from original: [LayoutEntry]) -> [LayoutEntry] {
        guard !filteredApps.isEmpty else { return edited }
        var result = edited
        for (slot, entry) in original.enumerated() {
            if var folder = entry.folder {
                let hidden = folder.apps.enumerated().filter { filteredApps[$0.element] != nil }
                guard !hidden.isEmpty else { continue }
                if let i = result.firstIndex(where: { $0.folder?.id == folder.id }), var changed = result[i].folder {
                    for (index, path) in hidden { changed.apps.insert(path, at: min(index, changed.apps.count)) }
                    result[i] = .folder(changed)
                } else {
                    folder.apps = hidden.map(\.element)
                    result.insert(.folder(folder), at: min(slot, result.count))
                }
            } else if filteredApps[entry.id] != nil {
                result.insert(entry, at: min(slot, result.count))
            }
        }
        return result
    }

    var running = Set<String>()
    var extras = LauncherExtras() {
        didSet {
            guard persistsLayout, oldValue != extras, let data = try? JSONEncoder().encode(extras) else { return }
            UserDefaults.standard.set(data, forKey: "launcherExtras")
            scheduleBackup()
        }
    }

    private(set) var order: AppOrder = .manual
    private(set) var showHidden = false
    private(set) var hiddenItems: [AppInfo] = []
    private var usage: [String: AppUsage] = [:]
    var showingList: Bool { showHidden || order != .manual || !query.isEmpty }

    // nil means this is the first inventory, including upgrades from older versions.
    private var installations: [String: Installation]?
    @ObservationIgnored private var expiry: Task<Void, Never>?
    @ObservationIgnored private var launchedBeforeScan = Set<String>()

    func isNew(_ path: String, at now: Date = Date()) -> Bool {
        guard Preferences.shared.showNew, let date = installations?[path]?.discovered else { return false }
        return now.timeIntervalSince(date) < Double(Preferences.shared.newDays) * 86400
    }

    func dismissNew(_ path: String) {
        guard installations?[path]?.discovered != nil else { return }
        installations?[path]?.discovered = nil
        saveInstallations()
    }

    func didLaunch(_ url: URL) {
        guard Preferences.shared.clearNewOnLaunch else { return }
        let path = url.resolvingSymlinksInPath().path
        if installations?[path] == nil { launchedBeforeScan.insert(path) }
        dismissNew(path)
    }

    private func inventory(_ scanned: [AppInfo], now: Date = Date()) {
        let previous = installations ?? [:]
        let knownIDs = Set(previous.values.compactMap(\.bundleID))
        var next: [String: Installation] = [:]
        for app in scanned {
            if let old = previous[app.id], old.bundleID == app.bundleID || app.bundleID == nil || old.bundleID == nil {
                next[app.id] = old
            } else {
                let known = app.bundleID.map(knownIDs.contains) ?? false
                let fresh = installations != nil && !known && !launchedBeforeScan.contains(app.id)
                next[app.id] = Installation(bundleID: app.bundleID, discovered: fresh ? now : nil)
            }
        }
        launchedBeforeScan.removeAll()
        if installations != next {
            installations = next
            saveInstallations()
        } else { scheduleExpiry() }
    }

    private func saveInstallations() {
        if persistsLayout, let installations, let data = try? JSONEncoder().encode(installations) {
            UserDefaults.standard.set(data, forKey: "installations")
            scheduleBackup()
        }
        scheduleExpiry()
    }

    private func scheduleExpiry() {
        expiry?.cancel()
        let now = Date()
        let duration = Double(Preferences.shared.newDays) * 86400
        guard var records = installations else { return }
        var delay: TimeInterval?
        var changed = false
        for (path, record) in records {
            guard let date = record.discovered else { continue }
            let remaining = duration - now.timeIntervalSince(date)
            if remaining <= 0 {
                records[path]?.discovered = nil
                changed = true
            } else { delay = min(delay ?? remaining, remaining) }
        }
        if changed {
            installations = records
            saveInstallations()
            return
        }
        guard let delay else { return }
        expiry = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(min(delay, 86400))) } catch { return }
            self?.scheduleExpiry()
        }
    }

    func recordActivation(_ url: URL, at date: Date = Date()) {
        let path = url.resolvingSymlinksInPath().path
        didLaunch(url)
        guard apps[path] != nil else { return }
        var item = usage[path] ?? AppUsage()
        item.count += 1
        item.last = date
        usage[path] = item
        if persistsLayout, let data = try? JSONEncoder().encode(usage) {
            UserDefaults.standard.set(data, forKey: "appUsage")
            if date.timeIntervalSince(backups.first?.date ?? .distantPast) >= 3600 { scheduleBackup() }
        }
    }

    func setOrder(_ value: AppOrder) {
        guard drag == nil else { return }
        order = value
        selection = 0
        swipeOffset = 0
        isEditing = false
    }

    func toggleHidden() {
        guard drag == nil else { return }
        showHidden.toggle()
        query = ""
        selection = 0
        swipeOffset = 0
        isEditing = false
        if showHidden { refreshHidden() }
    }

    private func refreshHidden() {
        hiddenItems = hiddenApps.compactMap { AppScanner.app(at: URL(fileURLWithPath: $0)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func restore(_ app: AppInfo) {
        guard hiddenApps.remove(app.id) != nil else { return }
        skipAutoSort.insert(app.id)
        defer { skipAutoSort.remove(app.id) }
        selection = 0
        reload()
    }

    private func candidates(sorted: Bool) -> [AppInfo] {
        if showHidden { return hiddenItems }
        if order == .manual { return Array(apps.values) }
        let items = activeTab?.paths.compactMap { apps[$0] } ?? Array(apps.values)
        let visible = order == .running ? items.filter { running.contains($0.id) } : items
        guard sorted else { return visible }
        return visible.sorted { a, b in
            let left = usage[a.id] ?? AppUsage(), right = usage[b.id] ?? AppUsage()
            if order == .newest {
                if a.added != b.added { return a.added > b.added }
            } else {
                if order == .frequent && left.count != right.count { return left.count > right.count }
                if left.last != right.last { return left.last > right.last }
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private var allEntries: [LayoutEntry] = []
    private(set) var tabs: [LauncherTab] = []
    private var tabIndex: Int?
    var activeTab: LauncherTab? { tabIndex.map { tabs[$0] } }
    var tabDraft: TabDraft?
    @ObservationIgnored var overTabBar = false
    private(set) var entries: [LayoutEntry] {
        get { visible(activeTab?.entries ?? allEntries) }
        set {
            let layout = preservingFiltered(newValue, from: activeTab?.entries ?? allEntries)
            if let tabIndex { tabs[tabIndex].entries = layout }
            else { allEntries = layout }
        }
    }

    private var tabsURL: URL { layoutURL.deletingLastPathComponent().appendingPathComponent("tabs.json") }

    func switchTab(_ id: UUID?) {
        guard drag == nil, openFolderID == nil, !showingOrganizer else { return }
        cancelSelection()
        tabIndex = tabs.firstIndex { $0.id == id }
        query = ""
        currentPage = 0
        swipeOffset = 0
        isEditing = false
        clearUndo()
    }

    func editTab(_ tab: LauncherTab?) {
        guard !locked else { return }
        guard drag == nil, openFolderID == nil, !showingOrganizer else { return }
        tabDraft = TabDraft(tab: tab, paths: (tab?.paths ?? []).subtracting(filteredApps.keys))
    }

    func validTabName(_ name: String, except id: UUID?) -> Bool {
        !name.isEmpty && !["All", "Все"].contains { name.localizedCaseInsensitiveCompare($0) == .orderedSame } &&
            !tabs.contains { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    func commitTab(name: String, paths: Set<String>, id: UUID?) {
        guard !locked else { return }
        guard validTabName(name, except: id) else { return }
        let index = tabs.firstIndex { $0.id == id }
        if id != nil && index == nil { return }
        var tab = index.map { tabs[$0] } ?? LauncherTab(id: UUID(), name: name, entries: [])
        tab.name = name
        let available = paths.intersection(apps.keys).subtracting(unavailablePaths(for: id))
            .union(tab.paths.intersection(filteredApps.keys))
        let additions = available.subtracting(tab.paths).compactMap { apps[$0] }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        tab.entries = tab.entries.compactMap { entry in
            guard var folder = entry.folder else { return available.contains(entry.id) ? entry : nil }
            folder.apps.removeAll { !available.contains($0) }
            return folder.apps.isEmpty ? nil : .folder(folder)
        }
        tab.entries += additions.map { .app($0.id) }
        if let index { tabs[index] = tab } else { tabs.append(tab) }
        tabDraft = nil
        switchTab(tab.id)
        saveTabs()
    }

    func deleteTab(_ id: UUID) {
        guard !locked else { return }
        if persistsLayout && !backupNow() { return }
        let next = activeTab?.id == id ? nil : activeTab?.id
        tabDraft = nil
        tabIndex = nil
        tabs.removeAll { $0.id == id }
        switchTab(next)
        saveTabs()
    }

    // "All" is an independent layout. Keep legacy duplicates editable in their existing tabs.
    func unavailablePaths(for tabID: UUID?) -> Set<String> {
        var occupied = Set<String>()
        var existing = Set<String>()
        for tab in tabs {
            if tab.id == tabID { existing = tab.paths }
            else { occupied.formUnion(tab.paths) }
        }
        return occupied.subtracting(existing)
    }

    struct FolderGroup: Identifiable {
        let id: UUID?
        let name: String
        let folders: [Folder]
    }

    func folderGroups(for path: String) -> [FolderGroup] {
        func destinations(_ layout: [LayoutEntry]) -> [Folder] {
            visible(layout).compactMap(\.folder).filter { !$0.apps.contains(path) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let assigned = unavailablePaths(for: nil).contains(path)
        var groups = [FolderGroup(id: nil, name: ui("All", "Все"), folders: destinations(allEntries))]
        for tab in tabs where !assigned || tab.paths.contains(path) {
            groups.append(FolderGroup(id: tab.id, name: tab.name, folders: destinations(tab.entries)))
        }
        return groups.filter { !$0.folders.isEmpty }
    }

    func moveToFolder(_ folderID: UUID, app path: String, in tabID: UUID?) {
        guard !locked else { return }
        guard apps[path] != nil else { return }
        let index = tabs.firstIndex { $0.id == tabID }
        if tabID != nil && (index == nil || unavailablePaths(for: tabID).contains(path)) { return }
        let layout = index.map { tabs[$0].entries } ?? allEntries
        guard let target = layout.compactMap(\.folder).first(where: { $0.id == folderID }),
              !target.apps.contains(path) else { return }

        // Build and persist the complete move once, including removal of an emptied source.
        let updated: [LayoutEntry] = layout.compactMap { entry in
            guard var folder = entry.folder else { return entry.id == path ? nil : entry }
            if folder.id == folderID { folder.apps.append(path) }
            else if folder.apps.contains(path) {
                folder.apps.removeAll { $0 == path }
                if folder.apps.isEmpty { return nil }
            }
            return .folder(folder)
        }
        if let index {
            tabs[index].entries = updated
            saveTabs()
        } else {
            allEntries = updated
            remember([path], folder: target.name)
            saveMain()
        }
        if activeTab?.id == tabID {
            if let openFolderID, !updated.contains(where: { $0.folder?.id == openFolderID }) {
                self.openFolderID = nil
                editingFolderName = false
            }
            currentPage = min(currentPage, pageCount - 1)
        }
    }

    func addToTab(_ path: String, id: UUID) {
        guard !locked else { return }
        guard apps[path] != nil, let i = tabs.firstIndex(where: { $0.id == id }),
              !unavailablePaths(for: nil).contains(path) else { return }
        tabs[i].entries.append(.app(path))
        saveTabs()
    }

    private func saveTabs() {
        guard persistsLayout else { return }
        scheduleBackup()
        do { try JSONEncoder().encode(tabs).write(to: tabsURL, options: .atomic) }
        catch { NSLog("Could not save tabs: %@", error.localizedDescription) }
    }


    // Transient UI state
    var query = "" { didSet { if query != oldValue { selection = 0 } } }
    var selection = 0
    /// Bumped when typing starts while the search field isn't focused; the view focuses it in response.
    var searchFocusRequest = 0
    @ObservationIgnored weak var gridClip: GridClip?
    var currentPage = 0 {
        didSet { gridClip?.move(to: currentPage, offset: swipeOffset) }
    }
    @ObservationIgnored var swipeOffset: CGFloat = 0 {
        didSet { gridClip?.move(to: currentPage, offset: swipeOffset) }
    }
    // Keep the grid stable while edits are saved to the live layout.
    private var frozenGrid: [LayoutEntry]?
    var openFolderID: UUID? {
        didSet {
            if openFolderID == nil { frozenGrid = nil }
            else if frozenGrid == nil { frozenGrid = entries }
        }
    }
    var folderTargetID: String?
    /// The icon being dragged, if any (see Arranging.swift).
    var drag: DragState?
    /// Jiggle mode: icons wiggle and clicks don't launch, like the original Launchpad.
    var isEditing = false

    // Geometry the drag engine hit-tests against. Not observed: views never read these.
    @ObservationIgnored let pointer = DragPointer()
    @ObservationIgnored var cellFrames: [String: CGRect] = [:]
    // All pages share the same stationary viewport; only the strip inside it moves.
    @ObservationIgnored var gridViewport: CGRect?
    func gridFrame(for page: Int) -> CGRect? {
        gridViewport?.offsetBy(dx: CGFloat(page - currentPage) * (gridViewport?.width ?? viewportWidth) + swipeOffset, dy: 0)
    }
    @ObservationIgnored var folderPanelFrame: CGRect = .zero
    @ObservationIgnored var viewportWidth: CGFloat = 1440
    @ObservationIgnored var pendingWork: DispatchWorkItem?
    @ObservationIgnored var pendingKey: String?
    var isShown = false
    var screenInsets = EdgeInsets()

    /// Apps the user chose to hide from the grid and search.
    private(set) var hiddenApps: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenApps") ?? []) {
        didSet { UserDefaults.standard.set(Array(hiddenApps), forKey: "hiddenApps"); scheduleBackup() }
    }
    /// Apps outside the scanned folders that the user added from Finder (see `addApps`).
    private(set) var addedApps: [String] = UserDefaults.standard.stringArray(forKey: "addedApps") ?? [] {
        didSet { UserDefaults.standard.set(addedApps, forKey: "addedApps"); scheduleBackup() }
    }
    var editingFolderName = false
    var showingOrganizer = false

    var dismiss: (() -> Void)?
    var openSettings: (() -> Void)?
    var chooseApps: (() -> Void)?

    private let layoutURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Launchpad Plus", isDirectory: true)
        if !Screenshots.isRendering { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        return dir.appendingPathComponent("layout.json")
    }()

    // MARK: Local recovery points

    private var archive: BackupArchive {
        BackupArchive(directory: layoutURL.deletingLastPathComponent().appendingPathComponent("Backups", isDirectory: true))
    }
    private(set) var backups: [BackupFile] = []
    private(set) var backupError: String?
    @ObservationIgnored private var pendingBackup: Task<Void, Never>?

    private func snapshot() -> LauncherSnapshot {
        LauncherSnapshot(version: 1, layout: allEntries, tabs: tabs, hidden: hiddenApps.sorted(),
                         added: addedApps, usage: usage, settings: BackupSettings(.shared),
                         choices: sortingChoices, automaticSorting: sortNewApps, hideBuiltIns: hideBuiltIns,
                         installations: installations, extras: extras)
    }

    private func observeBackupSettings() {
        withObservationTracking {
            _ = BackupSettings(.shared)
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.scheduleBackup()
                self?.scheduleExpiry()
                self?.observeBackupSettings()
            }
        }
    }

    private func scheduleBackup() {
        guard persistsLayout else { return }
        pendingBackup?.cancel()
        pendingBackup = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.backupNow()
        }
    }

    @discardableResult
    func backupNow(force: Bool = false) -> Bool {
        guard persistsLayout else { return false }
        pendingBackup?.cancel()
        pendingBackup = nil
        do {
            backups = try archive.write(snapshot(), force: force)
            backupError = nil
            return true
        } catch {
            backupError = error.localizedDescription
            return false
        }
    }

    func showBackupDirectory() {
        do {
            backups = try archive.files()
            NSWorkspace.shared.open(archive.directory)
        } catch { backupError = error.localizedDescription }
    }

    func restoreBackup(_ file: BackupFile) {
        guard persistsLayout, drag == nil else { return }
        do {
            let saved = try archive.read(file)
            let encoder = JSONEncoder()
            let grid = try encoder.encode(saved.layout)
            let tabData = try encoder.encode(saved.tabs)
            let statistics = try encoder.encode(saved.usage)
            let previous = try encoder.encode(allEntries)
            guard backupNow(force: true) else { return }
            try grid.write(to: layoutURL, options: .atomic)
            do { try tabData.write(to: tabsURL, options: .atomic) }
            catch {
                do { try previous.write(to: layoutURL, options: .atomic) }
                catch { throw BackupError.rollback }
                throw error
            }
            openFolderID = nil
            showingOrganizer = false
            tabDraft = nil
            showHidden = false
            switchTab(nil)
            setOrder(.manual)
            allEntries = saved.layout
            tabs = saved.tabs
            hiddenApps = Set(saved.hidden)
            addedApps = saved.added
            sortingChoices = saved.choices ?? [:]
            hideBuiltIns = saved.hideBuiltIns ?? false
            sortNewApps = saved.automaticSorting ?? false
            persistChoices()
            usage = saved.usage
            UserDefaults.standard.set(statistics, forKey: "appUsage")
            extras = saved.extras ?? LauncherExtras()
            installations = saved.installations
            UserDefaults.standard.removeObject(forKey: "installations")
            saved.settings.apply(to: .shared)
            saveInstallations()
            reload()
            scheduleBackup()
        } catch { backupError = error.localizedDescription }
    }

    /// Grid size for the current screen (see `GridLayout.fittingGrid`).
    private(set) var gridColumns = 7
    private(set) var gridRows = 5
    var perPage: Int { max(1, gridColumns * gridRows) }

    func setGrid(columns: Int, rows: Int) {
        guard columns != gridColumns || rows != gridRows else { return }
        // Keep the first app of the current page on screen.
        let firstVisible = currentPage * perPage
        gridColumns = columns
        gridRows = rows
        currentPage = min(firstVisible / perPage, pageCount - 1)
    }
    private var gridEntries: [LayoutEntry] { frozenGrid ?? entries }
    var pageCount: Int { max(1, Int(ceil(Double(gridEntries.count) / Double(perPage)))) }

    func page(_ index: Int) -> ArraySlice<LayoutEntry> {
        let entries = gridEntries
        let start = index * perPage
        guard start < entries.count else { return [] }
        return entries[start..<min(entries.count, start + perPage)]
    }

    var openFolder: Folder? {
        guard let id = openFolderID else { return nil }
        return entries.lazy.compactMap(\.folder).first { $0.id == id }
    }

    // MARK: Loading

    /// False for throwaway stores (screenshots) that must never overwrite the user's layout.
    let persistsLayout: Bool

    init(persistsLayout: Bool = true) {
        self.persistsLayout = persistsLayout
        refreshRunning()
        if persistsLayout, let data = UserDefaults.standard.data(forKey: "launcherExtras"),
           let loaded = try? JSONDecoder().decode(LauncherExtras.self, from: data) {
            extras = loaded
        }
        if persistsLayout {
            if let data = UserDefaults.standard.data(forKey: "installations") {
                installations = try? JSONDecoder().decode([String: Installation].self, from: data)
            }
            hideBuiltIns = UserDefaults.standard.bool(forKey: "hideBuiltIns")
            sortingChoices = UserDefaults.standard.dictionary(forKey: "sortingChoices") as? [String: String] ?? [:]
            sortNewApps = UserDefaults.standard.bool(forKey: "sortNewApps")
        }
        if persistsLayout, let data = UserDefaults.standard.data(forKey: "appUsage"),
           let saved = try? JSONDecoder().decode([String: AppUsage].self, from: data) {
            usage = saved
        }
        if persistsLayout, let data = try? Data(contentsOf: tabsURL),
           let saved = try? JSONDecoder().decode([LauncherTab].self, from: data) {
            tabs = saved
        }
        if persistsLayout, let data = try? Data(contentsOf: layoutURL),
           let saved = try? JSONDecoder().decode([LayoutEntry].self, from: data) {
            entries = saved
            if persistsLayout { backupNow() }
        }
        reload()
        if persistsLayout {
            backupNow()
            observeBackupSettings()
            prewarmGrid()
        }
    }

    /// Rescans the disk and reconciles the saved layout: drops uninstalled apps, appends new ones.
    func changeLanguage() {
        searchIndex.removeAll()
        refreshInBackground()
    }

    func reload() {
        if Screenshots.isRendering {
            apply(AppScanner.scan().filter { $0.id.hasPrefix("/System/Applications/") })
            running = []
        } else {
            apply(Self.installedApps(added: addedApps))
        }
    }

    @ObservationIgnored private var refreshGeneration = 0
    enum RefreshState { case idle, scanning, completed }
    private(set) var refreshState: RefreshState = .idle

    /// Rescans off the main thread so opening the launcher never waits on the disk; the saved layout shows
    /// immediately and any newly installed or removed apps appear a moment later.
    func refreshInBackground(manual: Bool = false) {
        if manual && refreshState == .scanning { return }
        refreshState = manual ? .scanning : .idle
        refreshGeneration += 1
        let generation = refreshGeneration
        let added = addedApps
        DispatchQueue.global(qos: .userInitiated).async {
            let scanned = Self.installedApps(added: added)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    // A newer refresh or a synchronous reload supersedes this one; never reshuffle mid-drag.
                    guard generation == self.refreshGeneration else { return }
                    guard self.drag == nil, !self.showingOrganizer else { self.refreshState = .idle; return }
                    self.apply(scanned)
                    if manual {
                        self.refreshState = .completed
                        let completed = self.refreshGeneration
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
                            guard self.refreshGeneration == completed else { return }
                            self.refreshState = .idle
                        }
                    }
                    self.prewarmGrid()
                }
            }
        }
    }

    nonisolated private static func installedApps(added: [String]) -> [AppInfo] {
        var seen = Set<String>()
        return (AppScanner.scan() + added.compactMap { AppScanner.app(at: URL(fileURLWithPath: $0)) })
            .filter { seen.insert($0.id).inserted }
    }

    func iconsOnPage(_ index: Int) -> [String] {
        page(index).flatMap { entry in
            entry.folder.map { Array($0.apps.prefix(9)) } ?? [entry.id]
        }
    }

    private func prewarmGrid() {
        let pages = [currentPage, currentPage + 1, currentPage - 1].filter { (0..<pageCount).contains($0) }
        IconCache.shared.prewarm(Array(pages.flatMap { iconsOnPage($0) }.prefix(128)))
    }

    private func apply(_ all: [AppInfo], fullScan: Bool = true) {
        if fullScan {
            inventory(all)
            if !Screenshots.isRendering { IconCache.shared.updateInventory(all) }
            let paths = Set(all.map(\.id))
            searchIndex = searchIndex.filter { paths.contains($0.key) }
        }
        let scanned = all.filter { !hiddenApps.contains($0.id) }
        refreshState = .idle
        if showHidden { refreshHidden() }
        refreshGeneration += 1 // results of any in-flight background scan are now stale
        let installed = Dictionary(scanned.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })

        partitionApps(installed)

        func reconcile(_ layout: [LayoutEntry], includeNew: Bool) -> [LayoutEntry] {
            var placed = Set<String>()
            var reconciled: [LayoutEntry] = []
            for entry in layout {
                switch entry {
                case .app(let path):
                    if installed[path] != nil, placed.insert(path).inserted { reconciled.append(entry) }
                case .folder(var folder):
                    folder.apps = folder.apps.filter { installed[$0] != nil && placed.insert($0).inserted }
                    if !folder.apps.isEmpty || folder.id == openFolderID { reconciled.append(.folder(folder)) }
                }
            }
            if includeNew {
                let newApps = scanned.filter { !placed.contains($0.id) }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                placeNewApps(newApps, in: &reconciled)
            }
            return reconciled
        }
        let main = reconcile(allEntries, includeNew: true)
        if main != allEntries {
            allEntries = main
            saveMain()
        }
        var changed = false
        for i in tabs.indices {
            let updated = reconcile(tabs[i].entries, includeNew: false)
            if updated != tabs[i].entries {
                tabs[i].entries = updated
                changed = true
            }
        }
        if changed { saveTabs() }
        if selecting { marked.formIntersection(entries.map(\.id)) }
        currentPage = min(currentPage, pageCount - 1)
    }

    /// Replaces the arrangement in memory (screenshots use this with a non-persisting store).
    func showLayout(_ layout: [LayoutEntry]) {
        entries = layout
        currentPage = 0
        save()
    }

    func save() {
        if tabIndex != nil { saveTabs() } else { saveMain() }
    }

    private func saveMain() {
        guard persistsLayout, let data = try? JSONEncoder().encode(allEntries) else { return }
        scheduleBackup()
        try? data.write(to: layoutURL, options: .atomic)
    }

    /// Puts apps from anywhere on disk (dropped from Finder, opened with Launchpad, or picked in a panel) on the
    /// grid, and turns to the page of the last one. Returns the paths that were added or were already there.
    @discardableResult
    func addApps(_ urls: [URL]) -> [String] {
        guard !locked else { return [] }
        let me = Bundle.main.bundleURL.resolvingSymlinksInPath().path
        let excluded = activeTab.map { unavailablePaths(for: $0.id) } ?? []
        let ids = urls.compactMap { AppScanner.app(at: $0)?.id }.filter { $0 != me && !excluded.contains($0) }
        guard !ids.isEmpty else { return [] }
        cancelSelection()
        hiddenApps.subtract(ids)
        let scanned = Set(AppScanner.scan().map(\.id))
        for id in ids where !scanned.contains(id) && !addedApps.contains(id) { addedApps.append(id) }
        reload()
        if let tab = activeTab { for id in ids { addToTab(id, id: tab.id) } }
        if let last = ids.last,
           let index = entries.firstIndex(where: { $0.id == last || $0.folder?.apps.contains(last) == true }) {
            currentPage = index / perPage
        }
        return ids
    }

    func hide(_ app: AppInfo) {
        guard !locked else { return }
        hiddenApps.insert(app.id)
        if openFolder?.apps == [app.id] { closeFolder() }
        apply(apps.values.filter { $0.id != app.id } + filteredApps.values, fullScan: false)
    }

    func unhideAll() {
        skipAutoSort = hiddenApps
        defer { skipAutoSort = [] }
        hiddenApps = []
        reload()
    }

    func resetLayout() {
        guard !locked else { return }
        if persistsLayout && !backupNow() { return }
        allEntries = []
        openFolderID = nil
        currentPage = 0
        reload()
        saveMain()
    }

    // MARK: Search

    // Keep only the last result. Read the source values even on hits so SwiftUI
    // continues observing the query, inventory, aliases and current sort mode.
    private struct SearchInput: Equatable {
        let query: String
        let order: AppOrder
        let apps: [String: AppInfo]
        let hidden: [AppInfo]?
        let tab: LauncherTab?
        let running: Set<String>?
        let usage: [String: AppUsage]?
        let aliases: [String: String]
    }

    @ObservationIgnored private var searchIndex: [String: (app: AppInfo, custom: String, fields: [SearchFieldIndex])] = [:]
    @ObservationIgnored private var lastSearch: (input: SearchInput, results: [AppInfo])?
    var keyboardSelectionRequest = 0

    var searchResults: [AppInfo] {
        let input = SearchInput(query: query, order: order, apps: apps,
                                hidden: showHidden ? hiddenItems : nil,
                                tab: order == .manual ? nil : activeTab,
                                running: order == .running ? running : nil,
                                usage: order == .manual || order == .newest ? nil : usage,
                                aliases: extras.aliases)
        if let lastSearch, lastSearch.input == input { return lastSearch.results }
        let results = rankedResults()
        lastSearch = (input, results)
        return results
    }

    private func rankedResults() -> [AppInfo] {
        let queries = KeyboardLayout.queries(query)
        guard let direct = queries.first else { return showingList ? candidates(sorted: true) : [] }
        let fuzzy = queries.filter { (4...64).contains($0.count) }.map { Array($0) }
        let scored: [(app: AppInfo, rank: Int)] = candidates(sorted: false).compactMap { app in
            let custom = extras.aliases[app.id] ?? ""
            let fields: [SearchFieldIndex]
            if let cached = searchIndex[app.id], cached.app == app, cached.custom == custom {
                fields = cached.fields
            } else {
                var built = [SearchFieldIndex(app.name, priority: 0)]
                if app.originalName != app.name { built.append(SearchFieldIndex(app.originalName, priority: 1)) }
                built += aliases(for: app).map { SearchFieldIndex($0, priority: 2) }
                built += app.spokenNames.map { SearchFieldIndex($0, priority: 2, spoken: true) }
                searchIndex[app.id] = (app, custom, built)
                fields = built
            }
            var best = 30
            for (priority, q) in queries.enumerated() {
                for field in fields {
                    if let rank = field.score(q) { best = min(best, rank * 6 + priority * 3 + field.priority) }
                }
            }
            if best < 30 { return (app, best) }
            if fuzzy.contains(where: { q in fields.contains { $0.near(q) } }) { return (app, 30) }
            return app.bundleID?.lowercased().contains(direct) == true ? (app, 31) : nil
        }
        return scored.sorted { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            return a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
        }.map(\.app)
    }

    // MARK: Actions

    func launch(_ app: AppInfo) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { [weak self] _, error in
            if let error { NSLog("Launch failed: \(error.localizedDescription)") }
            else { Task { @MainActor in self?.didLaunch(app.url) } }
        }
        dismiss?()
    }

    func launchSelection() {
        let results = searchResults
        guard results.indices.contains(selection) else { return }
        if showHidden { restore(results[selection]) } else { launch(results[selection]) }
    }

    func showInFinder(_ app: AppInfo) {
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
        dismiss?()
    }

    @ObservationIgnored var animatePage: ((Int) -> Void)?
    func navigate(to page: Int) {
        if let animatePage { animatePage(page) } else { goToPage(page) }
    }

    func goToPage(_ page: Int) {
        currentPage = max(0, min(pageCount - 1, page))
    }

    // Selection belongs to the current manual layout, including its off-screen pages.
    private(set) var selecting = false
    private(set) var marked: Set<String> = []
    var groupName = ""
    var selectingFolders: Bool? {
        marked.first.map { $0.hasPrefix("folder:") }
    }

    func beginSelection() {
        guard !showingList, drag == nil, openFolderID == nil, !showingOrganizer, tabDraft == nil else { return }
        clearUndo()
        isEditing = false
        selecting = true
    }

    func cancelSelection() {
        selecting = false
        marked.removeAll()
        groupName = ""
    }

    func mark(_ entry: LayoutEntry) {
        if !selecting { beginSelection() }
        guard selecting, entries.contains(where: { $0.id == entry.id }),
              selectingFolders == nil || selectingFolders == (entry.folder != nil) else { return }
        if !marked.insert(entry.id).inserted { marked.remove(entry.id) }
    }

    func groupMarked() {
        guard !locked else { return }
        guard selecting, marked.count >= 2, !showingList, openFolderID == nil,
              let first = entries.firstIndex(where: { marked.contains($0.id) }) else { return }
        let selected = entries.filter { marked.contains($0.id) }
        guard selected.count == marked.count,
              selected.allSatisfy({ ($0.folder != nil) == selectingFolders }) else { return }
        var seen = Set<String>()
        let paths = selected.flatMap { $0.folder?.apps ?? [$0.id] }.filter { seen.insert($0).inserted }
        guard !paths.isEmpty else { return }
        let title = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = Folder(id: UUID(), name: title.isEmpty ? ui("New Folder", "Новая папка") : title, apps: paths)
        var updated = entries.filter { !marked.contains($0.id) }
        updated.insert(.folder(folder), at: first)
        undoSnapshot = entries
        undoChoices = sortingChoices
        if activeTab == nil { remember(paths, folder: folder.name) }
        undoMessage = selectingFolders == true ? ui("Folders merged", "Папки объединены") : ui("Folder created", "Папка создана")
        entries = updated
        undoResult = entries
        cancelSelection()
        currentPage = first / perPage
        swipeOffset = 0
        save()
    }

    // MARK: Arranging

    func index(of id: String) -> Int? { entries.firstIndex { $0.id == id } }

    /// Moves the dragged top-level entry to the slot currently held by `targetID`.
    /// Moves a top-level entry to a slot index (clamped to the end of the list).
    func moveEntry(_ id: String, toIndex target: Int) {
        guard !locked else { return }
        guard let from = index(of: id) else { return }
        let to = max(0, min(target, entries.count - 1))
        guard from != to else { return }
        let entry = entries.remove(at: from)
        entries.insert(entry, at: to)
    }

    func move(_ id: String, to targetID: String) {
        guard !locked else { return }
        guard id != targetID, let from = index(of: id), let to = index(of: targetID) else { return }
        let entry = entries.remove(at: from)
        entries.insert(entry, at: to)
    }

    /// Drops the dragged app onto another app (creating a folder) or onto a folder (adding to it).
    func merge(_ id: String, into targetID: String) {
        guard !locked else { return }
        guard id != targetID, let fromIndex = index(of: id), case .app(let path) = entries[fromIndex],
              let targetIndex = index(of: targetID) else { return }
        switch entries[targetIndex] {
        case .app(let targetPath):
            let name = suggestedFolderName(for: [targetPath, path])
            entries[targetIndex] = .folder(Folder(id: UUID(), name: name, apps: [targetPath, path]))
        case .folder(var folder):
            folder.apps.append(path)
            entries[targetIndex] = .folder(folder)
        }
        if activeTab == nil, let destination = entries[targetIndex].folder {
            remember(destination.apps, folder: destination.name)
        }
        entries.remove(at: fromIndex)
        save()
    }

    func updateFolder(_ id: UUID, _ change: (inout Folder) -> Void) {
        guard let i = entries.firstIndex(where: { $0.folder?.id == id }), var folder = entries[i].folder else { return }
        let previousName = folder.name
        change(&folder)
        if activeTab == nil, previousName != folder.name, !folder.name.isEmpty {
            remember(folder.apps, folder: folder.name)
        }
        if folder.apps.isEmpty && openFolderID != id {
            entries.remove(at: i) // an empty folder disappears once it's closed
        } else {
            entries[i] = .folder(folder)
        }
        save()
    }

    func moveInFolder(_ folderID: UUID, app: String, to target: String) {
        guard !locked else { return }
        updateFolder(folderID) { folder in
            guard let from = folder.apps.firstIndex(of: app), let to = folder.apps.firstIndex(of: target), from != to else { return }
            folder.apps.insert(folder.apps.remove(at: from), at: to)
        }
    }

    /// Pulls an app out of a folder and places it right after the folder.
    func removeFromFolder(_ folderID: UUID, app: String) {
        guard !locked else { return }
        guard let i = entries.firstIndex(where: { $0.folder?.id == folderID }) else { return }
        if activeTab == nil { remember([app], folder: "") }
        entries.insert(.app(app), at: i + 1)
        updateFolder(folderID) { $0.apps.removeAll { $0 == app } }
    }

    func closeFolder() {
        guard let id = openFolderID else { return }
        openFolderID = nil
        editingFolderName = false
        updateFolder(id) { _ in }
        currentPage = min(currentPage, pageCount - 1)
    }

    /// Creates a folder (optionally around an app, taking its slot) and opens it for naming.
    func createFolder(with app: String? = nil) {
        guard !locked else { return }
        let folder = Folder(id: UUID(), name: ui("New Folder", "Новая папка"), apps: app.map { [$0] } ?? [])
        if let app, let i = index(of: app) {
            entries[i] = .folder(folder)
            if activeTab == nil { remember([app], folder: folder.name) }
        } else {
            frozenGrid = entries
            let end = min(entries.count, (currentPage + 1) * perPage - 1)
            entries.insert(.folder(folder), at: end)
        }
        openFolderID = folder.id
        save()
    }

    /// Moves an app into a folder, from the grid or from another folder.
    func addToFolder(_ folderID: UUID, app: String) {
        guard !locked else { return }
        moveToFolder(folderID, app: app, in: activeTab?.id)
    }

    /// Apps sitting directly on the grid, i.e. not inside any folder.
    var looseApps: [AppInfo] {
        entries.compactMap { entry in
            if case .app(let path) = entry { return apps[path] }
            return nil
        }
    }

    // Overrides apply only to "All". Custom tabs have independent layouts.
    private(set) var sortingChoices: [String: String] = [:]
    var sortNewApps = false {
        didSet {
            guard persistsLayout else { return }
            UserDefaults.standard.set(sortNewApps, forKey: "sortNewApps")
            scheduleBackup()
        }
    }

    private func remember(_ paths: [String], folder: String) {
        for path in paths { sortingChoices[path] = folder }
        persistChoices()
    }

    private func persistChoices() {
        guard persistsLayout else { return }
        UserDefaults.standard.set(sortingChoices, forKey: "sortingChoices")
        scheduleBackup()
    }

    func organizationDraft(keep: Bool) -> OrganizationDraft {
        OrganizationDraft(apps: keep ? looseApps : Array(apps.values), preferences: sortingChoices,
                          existing: keep ? entries.compactMap(\.folder) : [])
    }

    private func placeNewApps(_ newApps: [AppInfo], in grid: inout [LayoutEntry]) {
        var backedUp = false
        for app in newApps {
            guard !locked, sortNewApps, !allEntries.isEmpty, !showingOrganizer, openFolderID == nil,
                  !skipAutoSort.contains(app.id),
                  let name = sortingChoices[app.id] ?? Organizer.confidentCategory(app), !name.isEmpty else {
                grid.append(.app(app.id))
                continue
            }
            if !backedUp {
                guard !persistsLayout || backupNow() else { grid.append(.app(app.id)); continue }
                backedUp = true
            }
            if let i = grid.firstIndex(where: { $0.folder?.name.localizedCaseInsensitiveCompare(name) == .orderedSame }),
               var folder = grid[i].folder {
                folder.apps.append(app.id)
                grid[i] = .folder(folder)
            } else {
                grid.append(.folder(Folder(id: UUID(), name: name, apps: [app.id])))
            }
        }
    }

    @ObservationIgnored private var skipAutoSort = Set<String>()
    private var undoChoices: [String: String]?

    // MARK: Organize assistant

    private(set) var undoMessage = ui("Apps organized into folders", "Приложения распределены по папкам")
    private var undoResult: [LayoutEntry]?
    private var undoSnapshot: [LayoutEntry]?
    var undoEntries: [LayoutEntry]? { undoResult == entries ? undoSnapshot : nil }

    /// Replaces the layout with the given folders, then every remaining app alphabetically.
    func applyOrganization(_ draft: OrganizationDraft, keepExistingFolders: Bool) -> Bool {
        guard !locked, activeTab == nil, !persistsLayout || backupNow(force: true) else { return false }
        var plan = draft.folders.filter { !$0.apps.isEmpty }
        for i in plan.indices {
            plan[i].name = plan[i].name.trimmingCharacters(in: .whitespacesAndNewlines)
            plan[i].apps.removeAll { apps[$0] == nil }
        }
        undoChoices = sortingChoices
        sortingChoices.merge(draft.edits) { _, new in new }
        persistChoices()
        undoMessage = ui("Apps organized into folders", "Приложения распределены по папкам")
        undoSnapshot = entries
        var folders: [Folder] = keepExistingFolders ? entries.compactMap(\.folder) : []
        let planned = Set(plan.flatMap(\.apps))
        for i in folders.indices { folders[i].apps.removeAll { planned.contains($0) } }
        for proposal in plan {
            if let i = folders.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(proposal.name) == .orderedSame }) {
                folders[i].apps += proposal.apps
            } else {
                folders.append(proposal)
            }
        }
        folders.removeAll { $0.apps.isEmpty }
        folders.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let inFolders = Set(folders.flatMap(\.apps))
        let loose = apps.values.filter { !inFolders.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        entries = folders.map { .folder($0) } + loose.map { .app($0.id) }
        undoResult = entries
        currentPage = 0
        save()
        return true
    }

    func undoOrganization() {
        guard !locked else { return }
        guard let previous = undoEntries else { return }
        entries = previous
        if let undoChoices { sortingChoices = undoChoices; persistChoices() }
        clearUndo()
        currentPage = min(currentPage, pageCount - 1)
        reload()
        save()
    }

    func clearUndo() { undoSnapshot = nil; undoResult = nil; undoChoices = nil }

    func ungroup(_ folderID: UUID) {
        guard !locked else { return }
        guard let i = entries.firstIndex(where: { $0.folder?.id == folderID }), let folder = entries[i].folder else { return }
        if activeTab == nil { remember(folder.apps, folder: "") }
        entries.replaceSubrange(i...i, with: folder.apps.map { .app($0) })
        if openFolderID == folderID { openFolderID = nil }
        save()
    }

    func folderContaining(_ app: String) -> Folder? {
        entries.lazy.compactMap(\.folder).first { $0.apps.contains(app) }
    }

    private func suggestedFolderName(for paths: [String]) -> String {
        let names = Set(paths.compactMap { apps[$0] }.map(Organizer.folderName(for:)))
        if names.count == 1, let name = names.first, name != Organizer.other { return name }
        return ui("Folder", "Папка")
    }

}
