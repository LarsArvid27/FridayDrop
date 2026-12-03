import Foundation

/// App language. "system" follows the Mac (Spanish if the Mac is in Spanish, otherwise English).
enum Lang: String, CaseIterable, Identifiable {
    case system, english, spanish

    var id: String { rawValue }

    static var setting: Lang {
        Lang(rawValue: UserDefaults.standard.string(forKey: "language") ?? "system") ?? .system
    }

    static var isSpanish: Bool {
        switch setting {
        case .english: return false
        case .spanish: return true
        case .system: return (Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("es")
        }
    }

    static var locale: Locale { Locale(identifier: isSpanish ? "es_ES" : "en_GB") }

    var label: String {
        switch self {
        case .system: return L("Same as the Mac", "Igual que el Mac")
        case .english: return "English"
        case .spanish: return "Español"
        }
    }
}

/// Pick the English or Spanish text depending on the language setting.
func L(_ en: String, _ es: String) -> String { Lang.isSpanish ? es : en }

/// Simple "%@" replacement, in order.
func fmt(_ template: String, _ args: CVarArg...) -> String {
    String(format: template, arguments: args)
}
