import Foundation

/// Sprache der Oberfläche. Englisch ist Standard, Deutsch lässt sich in den Einstellungen wählen.
public enum AppLanguage: String, CaseIterable, Sendable {
    case en, de

    /// Nur für Tests: Sie laufen gleichzeitig und dürfen sich nicht gegenseitig umstellen.
    @TaskLocal static var override: AppLanguage?

    private static let key = "language", speechKey = "speechLanguage"

    public static var current: AppLanguage {
        get { override ?? stored(key) ?? .en }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    /// Eigene Sprache für die Spracherkennung. nil: wie die App.
    public static var speechChoice: AppLanguage? {
        get { stored(speechKey) }
        set { UserDefaults.standard.set(newValue?.rawValue, forKey: speechKey) }
    }
    public static var speech: AppLanguage { speechChoice ?? current }

    private static func stored(_ key: String) -> AppLanguage? {
        UserDefaults.standard.string(forKey: key).flatMap(AppLanguage.init)
    }

    public var title: String { self == .en ? "English" : "Deutsch" }

    /// Für Uhrzeiten: Region und 12/24-Stunden-Anzeige bleiben wie am Mac eingestellt.
    public var locale: Locale {
        var parts = Locale.Components(locale: .current)
        parts.languageComponents = Locale.Language.Components(languageCode: Locale.LanguageCode(rawValue))
        return Locale(components: parts)
    }
    public static func time(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, locale: current.locale))
    }
}

/// Jeder sichtbare Text steht in beiden Sprachen direkt nebeneinander.
public func L(_ english: @autoclosure () -> String, _ german: @autoclosure () -> String) -> String {
    AppLanguage.current == .de ? german() : english()
}
