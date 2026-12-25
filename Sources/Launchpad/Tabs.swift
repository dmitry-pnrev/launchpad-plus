import SwiftUI

struct LauncherTab: Codable, Identifiable, Equatable {
    let id: UUID
    var name: String
    var entries: [LayoutEntry]

    var paths: Set<String> {
        Set(entries.flatMap { $0.folder?.apps ?? [$0.id] })
    }
}

struct TabDraft: Identifiable {
    let id = UUID()
    var tab: LauncherTab?
    var paths: Set<String> = []
}

struct TabBar: View {
    let store: LaunchpadStore

    var body: some View {
        VStack(spacing: 5) {
            Text(ui("Tabs", "Вкладки"))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .frame(height: 17)
                .padding(.top, 4)
                .accessibilityAddTraits(.isHeader)
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    VStack(spacing: 3) {
                        tabButton(ui("All", "Все"), id: nil).id("all")
                        ForEach(store.tabs) { tab in
                            tabButton(tab.name, id: tab.id)
                                .id(tab.id.uuidString)
                                .contextMenu {
                                    let items = store.scenario(tab)
                                    Button(ui("Launch All", "Запустить все")) { store.startScenario(tab) }
                                        .disabled(!items.contains { !store.running.contains($0.id) })
                                    Button(ui("Quit All…", "Завершить все…")) { store.quitApps(Set(items.map(\.id))) }
                                        .disabled(!items.contains { store.running.contains($0.id) })
                                    Divider()
                                    Button(ui("Edit Tab…", "Изменить вкладку…")) { store.editTab(tab) }.disabled(store.locked)
                                }
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: CGFloat(33 * (store.tabs.count + 1)))
                .onChange(of: store.activeTab?.id, initial: true) { _, id in
                    reader.scrollTo(id?.uuidString ?? "all", anchor: .center)
                }
            }
            if !store.locked {
                HStack {
                    if let tab = store.activeTab {
                        icon("pencil", ui("Edit Tab", "Изменить вкладку")) { store.editTab(tab) }.disabled(store.locked)
                    }
                    icon("plus", ui("Create Tab", "Создать вкладку")) { store.editTab(nil) }
                }
            }
        }
        .onHover { store.overTabBar = $0 }
        .onDisappear { store.overTabBar = false }
        .padding(4)
        .launchpadGlass(.regular, in: .rect(cornerRadius: 19))
    }

    private func tabButton(_ name: String, id: UUID?) -> some View {
        Button { store.switchTab(id) } label: {
            Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                .truncationMode(.tail)
                .padding(.horizontal, 6).frame(maxWidth: .infinity).frame(height: 30)
                .background(.white.opacity(id == store.activeTab?.id ? 0.25 : 0), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).foregroundStyle(.white).help(name)
    }

    private func icon(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 30, height: 30).contentShape(Circle())
        }.buttonStyle(.plain).foregroundStyle(.white).help(title).accessibilityLabel(title)
    }
}

struct TabEditor: View {
    let store: LaunchpadStore
    let draft: TabDraft
    @State private var name: String
    @State private var selected: Set<String>
    @State private var filter = ""
    @State private var confirming = false
    @FocusState private var focused: Bool

    init(store: LaunchpadStore, draft: TabDraft) {
        self.store = store
        self.draft = draft
        _name = State(initialValue: draft.tab?.name ?? "")
        _selected = State(initialValue: draft.paths)
    }

    var body: some View {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = store.validTabName(title, except: draft.tab?.id)
        let excluded = store.unavailablePaths(for: draft.tab?.id)
        let queries = KeyboardLayout.queries(filter)
        let apps = store.apps.values
            .filter { !excluded.contains($0.id) && store.matches($0, queries: queries) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        ZStack {
            Color.black.opacity(0.36).onTapGesture { store.tabDraft = nil }
            VStack(alignment: .leading, spacing: 14) {
                Text(draft.tab == nil ? ui("New Tab", "Новая вкладка") : ui("Edit Tab", "Изменить вкладку")).font(.title2.bold()).foregroundStyle(.white)
                TextField(ui("Tab name", "Название вкладки"), text: $name).focused($focused)
                if !title.isEmpty && !valid { Text(ui("This name is already in use", "Это название уже занято")).foregroundStyle(.orange) }
                HStack {
                    TextField(ui("Search apps", "Поиск приложений"), text: $filter)
                    Text(ui("Selected  \(selected.count)", "Выбрано  \(selected.count)")).foregroundStyle(.white.opacity(0.8))
                }
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(apps) { app in
                            Button {
                                if !selected.insert(app.id).inserted { selected.remove(app.id) }
                            } label: {
                                HStack(spacing: 10) {
                                    Image(decorative: IconCache.shared.icon(for: app.id), scale: 2).resizable().frame(width: 32, height: 32).appleBadge(app, size: 32)
                                    Text(app.name).lineLimit(1).foregroundStyle(.white)
                                    Spacer()
                                    Image(systemName: selected.contains(app.id) ? "checkmark.circle.fill" : "circle")
                                        .foregroundStyle(selected.contains(app.id) ? Color.accentColor : .secondary)
                                }.padding(.horizontal, 8).frame(height: 38).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if apps.isEmpty { Text(ui("No matches", "Ничего не найдено")).padding() }
                    }
                }.frame(maxHeight: 320)
                HStack {
                    if let tab = draft.tab {
                        Button(ui("Delete", "Удалить"), role: .destructive) { confirming = true }
                            .alert(ui("Delete tab “\(tab.name)”?", "Удалить вкладку «\(tab.name)»?"), isPresented: $confirming) {
                                Button(ui("Delete", "Удалить"), role: .destructive) { store.deleteTab(tab.id) }
                                Button(ui("Cancel", "Отмена"), role: .cancel) {}
                            } message: { Text(ui("Apps will remain in the All tab.", "Приложения останутся во вкладке «Все».")) }
                    }
                    Spacer()
                    Button(ui("Cancel", "Отмена")) { store.tabDraft = nil }
                    Button(draft.tab == nil ? ui("Create", "Создать") : ui("Save", "Сохранить")) {
                        store.commitTab(name: title, paths: selected, id: draft.tab?.id)
                    }.buttonStyle(.glassProminent).disabled(!valid).keyboardShortcut(.defaultAction)
                }
            }
            .textFieldStyle(.roundedBorder).padding(24).frame(width: 460)
            .background(.black.opacity(0.52), in: .rect(cornerRadius: 28))
            .launchpadGlass(.regular, in: .rect(cornerRadius: 28))
            .environment(\.colorScheme, .dark)
            .onAppear { focused = true }
        }
    }
}
