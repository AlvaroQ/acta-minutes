import Foundation

/// One value of `acta ajustes --json`: text, a number or a yes/no flag.
public enum SettingValue: Decodable, Equatable {
    case text(String), number(Int), flag(Bool)

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let flag = try? container.decode(Bool.self) {
            self = .flag(flag)
        } else if let number = try? container.decode(Int.self) {
            self = .number(number)
        } else {
            self = .text(try container.decode(String.self))
        }
    }

    /// The text `acta ajustes --poner clave=VALOR` parses back into the same value.
    public var argument: String {
        switch self {
        case let .text(text): return text
        case let .number(number): return String(number)
        case let .flag(flag): return flag ? "sí" : "no"
        }
    }
}

/// Output of `acta ajustes --json`: each setting with its value and where it comes from.
public struct SettingsListing: Decodable, Equatable {
    public struct Entry: Decodable, Equatable {
        public let valor: SettingValue
        public let origen: String
        public let variable: String
    }

    public let fichero: String
    public let error: String?
    public let ajustes: [String: Entry]

    public static func decode(_ data: Data) throws -> SettingsListing {
        try JSONDecoder().decode(SettingsListing.self, from: data)
    }

    public func text(_ key: String) -> String? {
        switch ajustes[key]?.valor {
        case let .text(text): return text
        case let .number(number): return String(number)
        case let .flag(flag): return flag ? "sí" : "no"
        case nil: return nil
        }
    }

    public func number(_ key: String) -> Int? {
        if case let .number(number) = ajustes[key]?.valor { return number }
        return nil
    }

    public func flag(_ key: String) -> Bool? {
        if case let .flag(flag) = ajustes[key]?.valor { return flag }
        return nil
    }

    /// A setting fixed by an environment variable: the file value would be ignored.
    public func isLocked(_ key: String) -> Bool { ajustes[key]?.origen == "entorno" }

    public func lockReason(_ key: String) -> String? {
        guard isLocked(key), let variable = ajustes[key]?.variable else { return nil }
        return L("Fijado por la variable \(variable)", "Fixed by the variable \(variable)")
    }
}
