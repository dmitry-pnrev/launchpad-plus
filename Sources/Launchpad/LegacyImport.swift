import AppKit

/// Copy once, with consent, before either Preferences or LaunchpadStore is created.
enum LegacyImport {
    static let oldID = "com.shivvyas.Launchpad"
    static let marker = "plusImportResolved"
    static let keys: Set<String> = [
        "addedApps", "hiddenApps", "appUsage", "installations", "launcherExtras",
        "sortingChoices", "sortNewApps", "hideBuiltIns", "hotKeyCode", "hotKeyModifiers",
        "hotCorner", "pinchEnabled", "pinchFingers", "autoGrid", "columns", "rows",
        "showNew", "clearNewOnLaunch", "newDays", "showAppleBadge", "iconSize"
    ]

    static func importFiles(from source: URL, to destination: URL) throws {
        let fm = FileManager.default
        let staging = destination.deletingLastPathComponent().appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: staging) }
        func copyRegular(_ file: URL, into folder: URL) throws {
            let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard info.isRegularFile == true, info.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
            try fm.copyItem(at: file, to: folder.appendingPathComponent(file.lastPathComponent))
        }
        if fm.fileExists(atPath: source.path) {
            guard try source.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw CocoaError(.fileReadUnknown)
            }
            for name in ["layout.json", "tabs.json"] {
                let file = source.appendingPathComponent(name)
                if fm.fileExists(atPath: file.path) {
                    try copyRegular(file, into: staging)
                    guard try JSONSerialization.jsonObject(with: Data(contentsOf: file)) is [Any] else {
                        throw CocoaError(.fileReadCorruptFile)
                    }
                }
            }
            let backups = source.appendingPathComponent("Backups")
            if fm.fileExists(atPath: backups.path) {
                guard try backups.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                    throw CocoaError(.fileReadUnknown)
                }
                let target = staging.appendingPathComponent("Backups")
                try fm.createDirectory(at: target, withIntermediateDirectories: false,
                                       attributes: [.posixPermissions: 0o700])
                for file in try fm.contentsOfDirectory(at: backups, includingPropertiesForKeys: nil)
                    where file.pathExtension == "lpbackup" {
                    try copyRegular(file, into: target)
                }
            }
        }
        // moveItem fails if another instance has already created the destination.
        try fm.moveItem(at: staging, to: destination)
    }

    @MainActor static func prepare() -> Bool {
        let defaults = UserDefaults.standard
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let source = base.appendingPathComponent("Launchpad")
        let dest = base.appendingPathComponent("Launchpad Plus")
        guard !defaults.bool(forKey: marker), !fm.fileExists(atPath: dest.path),
              let id = Bundle.main.bundleIdentifier, id != oldID else { return true }
        let old = (defaults.persistentDomain(forName: oldID) ?? [:]).filter { keys.contains($0.key) }
        let existing = defaults.persistentDomain(forName: id) ?? [:]
        guard keys.isDisjoint(with: existing.keys) else { return true }
        if !old.isEmpty || fm.fileExists(atPath: source.appendingPathComponent("layout.json").path) {
            let alert = NSAlert()
            alert.messageText = ui("Import data from Launchpad?", "Перенести данные из Launchpad?")
            alert.informativeText = ui("Launchpad Plus will copy your layout, settings, usage history and backups. Your original data will stay in place. Quit the old Launchpad to avoid shortcut and gesture conflicts.", "Launchpad Plus скопирует раскладку, настройки, статистику и резервные копии. Исходные данные останутся на месте. Закройте старый Launchpad, чтобы сочетания клавиш и жесты не конфликтовали.")
            alert.addButton(withTitle: ui("Copy", "Скопировать"))
            alert.addButton(withTitle: ui("Start Fresh", "Начать с нуля"))
            alert.addButton(withTitle: ui("Quit", "Выйти"))
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                do {
                    try importFiles(from: source, to: dest)
                    for (key, value) in old { defaults.set(value, forKey: key) }
                } catch {
                    NSAlert(error: error).runModal()
                    return false
                }
            case .alertSecondButtonReturn: break
            default: return false
            }
        }
        defaults.set(true, forKey: marker)
        return true
    }
}
