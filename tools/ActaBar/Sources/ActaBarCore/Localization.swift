import Foundation

/// The interface language of the app: Spanish or English. Each text stays next to its code as
/// `L("texto", "text")`; there are no external catalogs.
public enum InterfaceLanguage: String, CaseIterable, Equatable {
    case es, en

    /// The values of the `interface_language` setting.
    public static let systemChoice = "sistema"

    /// `sistema` (or anything unknown, or no value yet) follows the system: English when the first
    /// preferred language starts with "en", otherwise Spanish. `es` and `en` are explicit.
    public static func resolve(setting: String?, preferred: [String] = Locale.preferredLanguages) -> InterfaceLanguage {
        if let setting, let explicit = InterfaceLanguage(rawValue: setting.lowercased()) { return explicit }
        return preferred.first?.lowercased().hasPrefix("en") == true ? .en : .es
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = InterfaceLanguage.es

    /// The language every `L` and every `acta` run uses. Spanish until the app resolves it.
    public static var current: InterfaceLanguage {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); defer { lock.unlock() }; stored = newValue }
    }
}

/// Spanish or English text, depending on the current interface language.
public func L(_ es: String, _ en: String) -> String {
    InterfaceLanguage.current == .en ? en : es
}
