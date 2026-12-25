import Foundation

/// Sorts apps into folders by what they are: well-known apps by name, everything else by the
/// App Store category in its Info.plist.
enum Organizer {
    static var other: String { title("Другое") }

    static func title(_ key: String) -> String {
        switch key {
        case "Другое": ui("Other", key)
        case "ИИ": ui("AI", key)
        case "Разработка": ui("Development", key)
        case "Дизайн": ui("Design", key)
        case "Общение": ui("Communication", key)
        case "Работа": ui("Work", key)
        case "Мультимедиа": ui("Media", key)
        case "Браузеры": ui("Browsers", key)
        case "Игры": ui("Games", key)
        case "Утилиты": ui("Utilities", key)
        case "Фото и изображения": ui("Photos & Images", key)
        case "Видеомонтаж": ui("Video Editing", key)
        case "Финансы": ui("Finance", key)
        case "Образование": ui("Education", key)
        case "Образ жизни": ui("Lifestyle", key)
        case "Маркетинг и реклама": ui("Marketing & Advertising", key)
        case "Создание музыки": ui("Music Production", key)
        case "Заметки и планирование": ui("Notes & Planning", key)
        case "Документы и офис": ui("Documents & Office", key)
        case "Облачные хранилища": ui("Cloud Storage", key)
        case "VPN и безопасность": ui("VPN & Security", key)
        case "Удалённый доступ": ui("Remote Access", key)
        case "Загрузки": ui("Downloads", key)
        case "Драйверы и оборудование": ui("Drivers & Hardware", key)
        case "Системные": ui("System", key)
        default: key
        }
    }

    /// Name / bundle-ID fragments for apps whose category is missing or too broad. Checked in order.
    private static let rules: [(folder: String, keywords: [String])] = [
        ("ИИ", ["claude", "chatgpt", "openai", "perplexity", "gemini", "copilot", "ollama", "lm studio", "msty", "jan.ai"]),
        ("Разработка", ["xcode", "visual studio", "vscode", "cursor", "zed", "terminal", "iterm", "warp", "ghostty", "github",
                       "gitkraken", "sourcetree", "tower", "docker", "postman", "insomnia", "simulator", "instruments",
                       "android studio", "intellij", "pycharm", "webstorm", "jetbrains", "sublime", "nova", "idle",
                       "python", "markchart", "testflight", "tableplus", "sequel", "dbeaver", "proxyman", "charles", "console", "script editor",
                       "developer", "reality composer", "sf symbols"]),
        ("Дизайн", ["adobe", "photoshop", "lightroom", "illustrator", "premiere", "after effects", "acrobat", "creative cloud",
                      "figma", "sketch", "blender", "affinity", "pixelmator", "canva", "procreate", "final cut", "motion",
                      "compressor", "davinci", "capcut", "logic pro", "garageband", "mainstage", "artcraft", "lightcraft", "cinema",
                      "addictive keys", "ilok", "heavyocity", "native instruments", "kontakt"]),
        ("Общение", ["slack", "discord", "whatsapp", "telegram", "signal", "messenger", "messages", "facetime", "zoom", "teams",
                    "skype", "webex", "mail", "spark", "outlook", "superhuman", "linkedin", "wechat", "line", "phone"]),
        ("Работа", ["notion", "obsidian", "bear", "craft", "things", "todoist", "omnifocus", "reminders", "notes", "calendar",
                          "fantastical", "linear", "clickup", "asana", "trello", "jira", "monday", "microsoft word", "excel",
                          "powerpoint", "onenote", "journal", "freeform", "pages", "numbers", "keynote", "google docs", "google sheets", "google slides",
                          "google drive", "dropbox", "onedrive", "box", "1password", "bitwarden", "raycast", "alfred", "contacts"]),
        ("Мультимедиа", ["music", "spotify", "tv", "podcasts", "vlc", "iina", "infuse", "plex", "netflix", "youtube", "photos",
                   "image capture", "photo booth", "quicktime", "books", "kindle", "audible", "news", "stocks", "dvd player",
                   "stremio", "image playground"]),
        ("Браузеры", ["safari", "chrome", "firefox", "brave", "arc", "microsoft edge", "opera", "vivaldi", "orion", "zen browser", "dia"]),
        ("Игры", ["steam", "epic games", "battle.net", "chess", "minecraft", "game center", "games", "x-plane", "whisky"]),
        ("Утилиты", ["utility", "utilities", "activity monitor", "disk", "system information", "migration", "keychain",
                       "bluetooth", "airport", "audio midi", "colorsync", "boot camp", "automator", "shortcuts", "screenshot",
                       "voiceover", "digital color", "font book", "preview", "textedit", "calculator", "clock", "weather",
                       "maps", "find my", "home", "passwords", "system settings", "app store", "stickies", "time machine",
                       "printer", "installer", "uninstall", "cleaner", "betterdisplay", "bartender", "rectangle", "magnet",
                       "logi", "focusrite", "karabiner", "amphetamine", "appcleaner", "the unarchiver", "keka", "uninstaller",
                       "iphone mirroring", "desk view", "feedback assistant", "folder actions", "license manager",
                       "screen sharing", "magnifier", "voice memos"]),
    ]

    private static let categories: [String: String] = [
        "developer-tools": "Разработка",
        "graphics-design": "Дизайн", "photography": "Фото и изображения", "video": "Видеомонтаж",
        "music": "Мультимедиа", "entertainment": "Мультимедиа", "books": "Мультимедиа", "news": "Мультимедиа",
        "social-networking": "Общение",
        "productivity": "Работа", "business": "Работа",
        "utilities": "Утилиты",
        "games": "Игры",
        "finance": "Финансы",
        "education": "Образование", "reference": "Образование",
        "lifestyle": "Образ жизни", "travel": "Образ жизни", "health-fitness": "Образ жизни", "medical": "Образ жизни",
        "weather": "Образ жизни", "sports": "Образ жизни", "food-and-drink": "Образ жизни", "navigation": "Образ жизни",
        "shopping": "Образ жизни",
    ]

    // Exact names and identifiers outrank broad App Store categories.
    private static let catalog: [String: String] = {
        let groups: [String: [String]] = [
            "ИИ": ["ChatGPT", "Claude", "Gemini", "Perplexity", "Ollama", "LM Studio", "superwhisper", "vibe", "com.openai.codex", "com.anthropic.claudefordesktop"],
            "Маркетинг и реклама": ["Direct Commander", "Директ Коммандер", "Scrutiny", "Integrity Plus", "Screaming Frog SEO Spider", "Google Ads Editor", "ru.yandex.name"],
            "Дизайн": ["Figma", "RightFont", "FontBase", "Open Design", "Sketch", "Canva", "Blender", "Compositor", "com.figma.desktop"],
            "Видеомонтаж": ["CapCut", "VN", "Edits", "iShowU Studio 2", "Final Cut Pro", "DaVinci Resolve", "iMovie", "Permute 3", "com.lemon.lvoverseas"],
            "Создание музыки": ["Logic Pro", "GarageBand", "EZkeys 2", "XO", "Ableton Live", "MainStage", "Kontakt", "com.apple.logic10"],
            "Фото и изображения": ["PhotoCraft", "ExifCleaner", "Upscayl", "XnConvert", "Image Converter", "RAW Converter Ultimate", "mu-dng-converter", "iMazing Converter", "ImaginePlus", "Photos", "Image Capture", "Photo Booth", "Image Playground"],
            "Заметки и планирование": ["Obsidian", "Anytype", "Xmind", "AppFlowy", "Tot", "iA Writer", "Notepad - Text Editor", "Sticky Notepad", "Stickies", "Notes", "Calendar", "Reminders", "Freeform", "Journal", "Notion", "Microsoft OneNote"],
            "Документы и офис": ["Pages", "Numbers", "Keynote", "PDFgear", "Microsoft Excel", "Microsoft Word", "Microsoft PowerPoint", "TextEdit", "Preview", "Переводчик"],
            "Облачные хранилища": ["OneDrive", "Яндекс Диск", "Yandex.Disk.2", "Dropbox", "Google Drive", "Rclone UI", "ru.yandex.desktop.disk2"],
            "VPN и безопасность": ["WireGuard", "AmneziaVPN", "Streisand", "Happ", "G2FA", "Planet VPN", "Bitwarden", "1Password", "Passwords", "Keychain Access", "Госключ"],
            "Удалённый доступ": ["AnyDesk", "RuDesktop", "Screen Sharing", "TeamViewer", "iPhone Mirroring", "Windows App"],
            "Браузеры": ["Yandex", "Яндекс Браузер", "BitBrowser Global", "DICloak", "Dolphin Anty", "ru.yandex.desktop.yandex-browser"],
            "Игры": ["GOG Galaxy", "GameHub", "Albion-Online", "CrossOver", "com.gog.galaxy"],
            "Мультимедиа": ["mpv", "io.mpv", "FBReader", "MediaHuman Audio Converter", "QuickTime Player", "VoiceMemos"],
            "Финансы": ["Tonkeeper", "Wealthfolio", "Debit & Credit", "Stocks"],
            "Загрузки": ["Free Download Manager", "qBittorrent", "FileZilla", "MDownloader", "Transmission"],
            "Драйверы и оборудование": ["M-Audio Oxygen Pro 25 Preset Editor", "MOTU M Series System Extension", "Oxygen Pro 25 Firmware Updater v1.0.0", "Audio MIDI Setup", "Audio Plugin Uninstaller", "ActivationManager3"],
            "Системные": ["System Settings", "Activity Monitor", "System Information", "Disk Utility", "Time Machine", "Print Center", "Migration Assistant", "App Store", "Directory Utility", "Font Book", "Screenshot", "Bluetooth File Exchange", "VoiceOver Utility", "Feedback Assistant", "Automator", "Shortcuts", "Mission Control"],
            "Разработка": ["CotEditor", "Swift Playground", "Xcode", "Visual Studio Code", "PyCharm", "Antigravity", "GitHub Desktop"],
            "Общение": ["TenChat", "Сетка", "Contacts", "Telegram Lite", "WhatsApp", "Telegram"],
            "Утилиты": ["DevCleaner", "Sideloadly", "Launchie", "iMazing", "rustyfiles", "Launchpad"]
        ]
        return Dictionary(uniqueKeysWithValues: groups.flatMap { category, names in names.map { ($0.lowercased(), category) } })
    }()

    static func confidentCategory(_ app: AppInfo) -> String? {
        categoryKey(app).map(title)
    }

    private static func categoryKey(_ app: AppInfo) -> String? {
        for key in [app.bundleID ?? "", app.originalName, app.name] {
            if let result = catalog[key.lowercased()] { return result }
        }
        let name = app.originalName.lowercased()
        for (prefix, category) in [("adobe premiere", "Видеомонтаж"), ("adobe after effects", "Видеомонтаж"),
            ("adobe photoshop", "Фото и изображения"), ("adobe lightroom", "Фото и изображения"),
            ("adobe acrobat", "Документы и офис"), ("adobe illustrator", "Дизайн"), ("adobe indesign", "Дизайн")] {
            if name.hasPrefix(prefix) { return category }
        }
        let publisher = app.bundleID?.lowercased() ?? ""
        for (prefix, category) in [("com.jetbrains.", "Разработка"), ("com.native-instruments.", "Создание музыки"),
                                   ("com.motu.", "Драйверы и оборудование"), ("com.toontrack.", "Создание музыки")] {
            if publisher.hasPrefix(prefix) { return category }
        }
        return nil
    }

    static func folderName(for app: AppInfo) -> String {
        if let category = confidentCategory(app) { return category }
        // Match both "QuickTime" as written and camel-split ("ClaudeCodeMonitor" → "claude code monitor").
        let plain = words(app.originalName, splitCamelCase: false), split = words(app.originalName, splitCamelCase: true) + words(app.name, splitCamelCase: false)
        let names = [plain.joined(separator: " "), split.joined(separator: " ")]
        let nameWords = Set(plain + split)
        // The app's name is the strongest signal; its bundle ID is a fallback (web apps share their browser's ID).
        for rule in rules where rule.keywords.contains(where: { keyword in
            keyword.contains(" ") || keyword.contains(".") || keyword.contains("-")
                ? names.contains { $0.contains(keyword) } : nameWords.contains(keyword)
        }) {
            return title(rule.folder)
        }
        let bundleParts = Set((app.bundleID?.lowercased() ?? "").split(separator: ".").dropFirst().map(String.init))
        for rule in rules where rule.keywords.contains(where: bundleParts.contains) {
            return title(rule.folder)
        }
        if let info = Bundle(url: app.url)?.infoDictionary,
           let category = info["LSApplicationCategoryType"] as? String {
            let key = category.replacingOccurrences(of: "public.app-category.", with: "")
            if key.hasSuffix("-games") { return title("Игры") }
            if let folder = categories[key] { return title(folder) }
        }
        if app.id.contains("/Utilities/") { return title("Утилиты") }
        return other
    }

    /// Lowercased words of a name, splitting camel case: "ClaudeCodeMonitor" → ["claude", "code", "monitor"].
    private static func words(_ name: String, splitCamelCase: Bool) -> [String] {
        var spaced = ""
        var previous: Character?
        for char in name {
            if splitCamelCase, let previous, char.isUppercase, previous.isLowercase { spaced.append(" ") }
            spaced.append(char)
            previous = char
        }
        return spaced.lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber && $0 != "-" && $0 != "." })
            .map(String.init)
    }

    /// Proposed folders for the given apps. Groups of one stay loose, as does anything unrecognised.
    static func plan(for apps: [AppInfo]) -> [Folder] {
        let grouped = Dictionary(grouping: apps, by: folderName(for:))
        return grouped
            .filter { $0.key != other && $0.value.count >= 2 }
            .map { name, apps in
                Folder(id: UUID(), name: name,
                       apps: apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.id))
            }
            .sorted { $0.name < $1.name }
    }
}

/// Only edited choices override future suggestions. An empty value means "leave loose".
struct OrganizationDraft {
    var folders: [Folder] = []
    var loose: [String] = []
    private var original: [String: String] = [:]
    private(set) var uncertain = Set<String>()

    init(apps: [AppInfo] = [], preferences: [String: String] = [:], existing: [Folder] = []) {
        let sorted = apps.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let groups = Dictionary(grouping: sorted) { app -> String in
            if let choice = preferences[app.id] { return choice }
            let name = Organizer.folderName(for: app)
            if name == Organizer.other {
                uncertain.insert(app.id)
                return ""
            }
            return name
        }
        for name in groups.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
            let paths = groups[name]!.map(\.id)
            let known = existing.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
            if name.isEmpty {
                loose += paths
            } else if paths.count == 1 && !known && preferences[paths[0]] == nil {
                loose += paths
                uncertain.formUnion(paths)
            } else {
                folders.append(Folder(id: UUID(), name: name, apps: paths))
            }
        }
        original = assignments
    }

    var assignments: [String: String] {
        var result = Dictionary(uniqueKeysWithValues: loose.map { ($0, "") })
        for folder in folders {
            for path in folder.apps { result[path] = folder.name.trimmingCharacters(in: .whitespacesAndNewlines) }
        }
        return result
    }

    var edits: [String: String] { assignments.filter { original[$0.key] != $0.value } }

    mutating func move(_ paths: [String], to id: UUID?) {
        guard id == nil || folders.contains(where: { $0.id == id }) else { return }
        var unique = Set<String>()
        let allowed = assignments
        let valid = paths.filter { allowed[$0] != nil && unique.insert($0).inserted }
        loose.removeAll { unique.contains($0) }
        for i in folders.indices { folders[i].apps.removeAll { unique.contains($0) } }
        if let i = folders.firstIndex(where: { $0.id == id }) { folders[i].apps += valid }
        else { loose += valid }
    }
}
