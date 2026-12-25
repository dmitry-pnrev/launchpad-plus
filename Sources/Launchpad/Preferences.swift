import AppKit
import Carbon.HIToolbox
import Observation

enum ScreenCorner: String, CaseIterable, Identifiable {
    case none, topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var label: String {
        switch self {
        case .none: ui("Off", "Выкл.")
        case .topLeft: ui("Top left", "Верхний левый")
        case .topRight: ui("Top right", "Верхний правый")
        case .bottomLeft: ui("Bottom left", "Нижний левый")
        case .bottomRight: ui("Bottom right", "Нижний правый")
        }
    }
}

struct HotKeyCombo: Equatable {
    var keyCode: UInt32
    var modifiers: NSEvent.ModifierFlags

    static let `default` = HotKeyCombo(keyCode: UInt32(kVK_Space), modifiers: [.option])

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    var displayString: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + Self.keyName(keyCode)
    }

    static func keyName(_ code: UInt32) -> String {
        let special: [Int: String] = [
            kVK_Space: ui("Space", "Пробел"), kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋",
            kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
            kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
            kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
            kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        ]
        if let name = special[Int(code)] { return name }
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let ptr = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "#\(code)" }
        let data = Unmanaged<CFData>.fromOpaque(ptr).takeUnretainedValue() as Data
        var deadKeys: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = data.withUnsafeBytes { raw in
            UCKeyTranslate(raw.bindMemory(to: UCKeyboardLayout.self).baseAddress, UInt16(code), UInt16(kUCKeyActionDisplay),
                           0, UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeys, 4, &length, &chars)
        }
        guard status == noErr, length > 0 else { return "#\(code)" }
        return String(utf16CodeUnits: chars, count: length).uppercased()
    }
}

/// User settings, persisted in UserDefaults.
@MainActor @Observable
final class Preferences {
    static let shared = Preferences()
    private let defaults = UserDefaults.standard

    var hotKey: HotKeyCombo {
        didSet {
            defaults.set(Int(hotKey.keyCode), forKey: "hotKeyCode")
            defaults.set(Int(hotKey.modifiers.rawValue), forKey: "hotKeyModifiers")
        }
    }
    var hotCorner: ScreenCorner { didSet { defaults.set(hotCorner.rawValue, forKey: "hotCorner") } }
    var pinchEnabled: Bool { didSet { defaults.set(pinchEnabled, forKey: "pinchEnabled") } }
    var pinchFingers: Int { didSet { defaults.set(pinchFingers, forKey: "pinchFingers") } }
    var autoGrid: Bool { didSet { defaults.set(autoGrid, forKey: "autoGrid") } }
    var columns: Int { didSet { defaults.set(columns, forKey: "columns") } }
    var rows: Int { didSet { defaults.set(rows, forKey: "rows") } }
    var showNew: Bool { didSet { defaults.set(showNew, forKey: "showNew") } }
    var clearNewOnLaunch: Bool { didSet { defaults.set(clearNewOnLaunch, forKey: "clearNewOnLaunch") } }
    var newDays: Int { didSet { defaults.set(newDays, forKey: "newDays") } }
    static let newDurations = [1, 3, 7, 14, 30]
    var showAppleBadge: Bool { didSet { defaults.set(showAppleBadge, forKey: "showAppleBadge") } }
    var iconSize: Double { didSet { defaults.set(iconSize, forKey: "iconSize") } }

    private init() {
        defaults.register(defaults: [
            "hotKeyCode": Int(HotKeyCombo.default.keyCode),
            "hotKeyModifiers": Int(HotKeyCombo.default.modifiers.rawValue),
            "hotCorner": ScreenCorner.none.rawValue,
            "pinchEnabled": true,
            "pinchFingers": 4,
            "autoGrid": true,
            "columns": 7,
            "rows": 5,
            "iconSize": 88.0,
            "showNew": true, "clearNewOnLaunch": true, "newDays": 7,
            "showAppleBadge": true,
        ])
        hotKey = HotKeyCombo(keyCode: UInt32(defaults.integer(forKey: "hotKeyCode")),
                             modifiers: NSEvent.ModifierFlags(rawValue: UInt(defaults.integer(forKey: "hotKeyModifiers"))))
        hotCorner = ScreenCorner(rawValue: defaults.string(forKey: "hotCorner") ?? "") ?? .none
        pinchEnabled = defaults.bool(forKey: "pinchEnabled")
        pinchFingers = defaults.integer(forKey: "pinchFingers")
        autoGrid = defaults.bool(forKey: "autoGrid")
        columns = defaults.integer(forKey: "columns")
        rows = defaults.integer(forKey: "rows")
        showNew = defaults.bool(forKey: "showNew")
        clearNewOnLaunch = defaults.bool(forKey: "clearNewOnLaunch")
        let days = defaults.integer(forKey: "newDays")
        newDays = Self.newDurations.contains(days) ? days : 7
        showAppleBadge = defaults.bool(forKey: "showAppleBadge")
        iconSize = defaults.double(forKey: "iconSize")
    }
}
