import Foundation
import Observation

@Observable
final class InterfaceLanguage {
    static let shared = InterfaceLanguage()
    private static let key = "interfaceLanguage"
    private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var code: String {
        didSet {
            guard oldValue != code else { return }
            defaults.set(code, forKey: Self.key)
            onChange?()
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        code = defaults.string(forKey: Self.key) == "ru" ? "ru" : "en"
    }

    // Background app scans read the persisted value, never the observable UI state.
    static var current: String {
        if Thread.isMainThread { return shared.code }
        return UserDefaults.standard.string(forKey: key) == "ru" ? "ru" : "en"
    }
}

func ui(_ english: String, _ russian: String) -> String {
    InterfaceLanguage.current == "ru" ? russian : english
}
