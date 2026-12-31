import Foundation

/// Wer die KI-Aufträge beantwortet. Aufgenommen sind nur Modelle, die Werkzeuge aufrufen und Bilder ansehen können:
/// Ohne beides lässt sich der Mac nicht steuern. Namen und Adressen stammen aus der Dokumentation der Anbieter (Dezember 2026).
public enum Provider: String, CaseIterable, Sendable {
    case claude, claudeCode, openai, gemini, grok, deepseek, perplexity, meta, local

    public var title: String {
        switch self {
        case .claude: return "Claude (Anthropic)"
        case .claudeCode: return L("Claude subscription, through Claude Code (no API key)", "Claude-Abo, über Claude Code (ohne API-Key)")
        case .openai: return "ChatGPT (OpenAI)"
        case .gemini: return "Gemini (Google)"
        case .grok: return "Grok (xAI)"
        case .deepseek: return "DeepSeek"
        case .perplexity: return "Perplexity"
        case .meta: return "Muse (Meta)"
        case .local: return L("Local AI on this Mac (no API key)", "Lokale KI auf diesem Mac (ohne API-Key)")
        }
    }
    /// Firma, bei der der Schlüssel gilt und die abrechnet.
    public var company: String {
        switch self {
        case .claude, .claudeCode: return "Anthropic"
        case .openai: return "OpenAI"
        case .gemini: return "Google"
        case .grok: return "xAI"
        case .deepseek: return "DeepSeek"
        case .perplexity: return "Perplexity"
        case .meta: return "Meta"
        case .local: return ""
        }
    }

    /// Name des Eintrags im Schlüsselbund. Der von Claude heißt seit der ersten Version so.
    public var keyAccount: String { self == .claude ? "anthropic-api-key" : rawValue + "-api-key" }

    public var keyPage: URL? {
        switch self {
        case .claude: return URL(string: "https://platform.claude.com/settings/keys")
        case .openai: return URL(string: "https://platform.openai.com/api-keys")
        case .gemini: return URL(string: "https://aistudio.google.com/apikey")
        case .grok: return URL(string: "https://console.x.ai")
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")
        case .perplexity: return URL(string: "https://console.perplexity.ai/project/keys")
        case .meta: return URL(string: "https://dev.meta.ai")
        case .local, .claudeCode: return nil
        }
    }
    /// Braucht einen eigenen Schlüssel im Schlüsselbund.
    public var needsKey: Bool { self != .local && self != .claudeCode }

    var endpoint: URL? {
        switch self {
        case .openai: return URL(string: "https://api.openai.com/v1/responses")
        case .gemini: return URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")
        case .grok: return URL(string: "https://api.x.ai/v1/responses")
        case .deepseek: return URL(string: "https://api.deepseek.com/responses")
        case .perplexity: return URL(string: "https://api.perplexity.ai/v1/agent")
        case .meta: return URL(string: "https://api.meta.ai/v1/responses")
        case .claude, .claudeCode, .local: return nil
        }
    }

    /// Läuft beim Anbieter, ohne Browser.
    var searchTool: String {
        switch self {
        case .gemini: return "google_search"
        case .deepseek: return "deepseek_web_search"
        default: return "web_search"
        }
    }

    /// Modelle zur Auswahl. Das erste ist voreingestellt.
    public var choices: [ModelChoice] {
        func fixed(_ model: String) -> ModelChoice { ModelChoice(provider: self, id: model, model: model) }
        func auto(_ model: String, _ stronger: String) -> ModelChoice { ModelChoice(provider: self, id: "auto", model: model, stronger: stronger) }
        switch self {
        case .claude: return [.auto, .haiku, .sonnet]
        case .claudeCode: return [fixed("haiku"), fixed("sonnet"), fixed("opus")]
        case .openai: return [auto("gpt-6-luna", "gpt-6.2-sol"), fixed("gpt-6-luna"), fixed("gpt-6.1-terra"), fixed("gpt-6.2-sol")]
        // Neon und Carbon gibt es nicht mit kostenlosem Key, deshalb ist hier das feste Modell voreingestellt.
        case .gemini: return [fixed("gemini-helium"), auto("gemini-helium", "gemini-4-neon"), fixed("gemini-4-neon"), fixed("gemini-4-carbon")]
        case .grok: return [fixed("grok-4.7"), fixed("grok-4.3")]
        case .deepseek: return [fixed("deepseek-flash")]
        case .perplexity: return [auto("openai/gpt-6-luna", "openai/gpt-6.2-sol"), fixed("openai/gpt-6-luna"), fixed("openai/gpt-6.2-sol"),
                                  fixed("anthropic/claude-sonnet-5-6"), fixed("google/gemini-helium")]
        case .meta: return [auto("muse-ember-1.1", "muse-spark-1.3"), fixed("muse-ember-1.1"), fixed("muse-spark-1.3"), fixed("muse-wonder-1.0")]
        case .local: return [.local]
        }
    }

    /// Wie lange das Modell vorher nachdenkt. Die Voreinstellungen der Anbieter sind meist hoch und damit langsam.
    static func effort(_ model: String) -> String { ["deepseek-flash", "grok-4.3"].contains(model) ? "low" : "medium" }

    /// Übersetzen braucht weder ein starkes Modell noch Nachdenken.
    var translator: (model: String, effort: String) {
        switch self {
        case .openai: return ("gpt-6-luna", "none")
        case .gemini: return ("gemini-helium", "minimal")
        case .grok: return ("grok-4.3", "none")
        case .deepseek: return ("deepseek-flash", "none")
        case .perplexity: return ("openai/gpt-6-luna", "none")
        case .meta: return ("muse-ember-1.1", "minimal")
        case .claude, .local: return (ModelChoice.haiku.model, "")
        case .claudeCode: return ("haiku", "")
        }
    }

    // MARK: - Texte für die Einstellungen

    /// Abo und API sind bei allen Anbietern getrennt.
    public var costNote: String {
        switch self {
        case .claude: return L("Anthropic bills each request to your API account. A Claude subscription (Pro, Max) does not include this.",
                               "Anthropic rechnet jeden Auftrag über dein API-Konto ab. Ein Claude-Abo (Pro, Max) enthält das nicht.")
        case .claudeCode: return L("Uses the Claude Code app you installed and signed in to on this Mac. Requests count towards the limits of your Claude plan. Memories from the Claude app are not included.",
                                   "Nutzt das Programm Claude Code, das du auf diesem Mac installiert und angemeldet hast. Aufträge zählen zum Limit deines Claude-Abos. Erinnerungen aus der Claude-App sind nicht dabei.")
        case .openai: return L("OpenAI bills each request to your API account. ChatGPT Plus or Pro does not include this; you need separate API credit.",
                               "OpenAI rechnet jeden Auftrag über dein API-Konto ab. ChatGPT Plus oder Pro enthält das nicht, du brauchst eigenes API-Guthaben.")
        case .gemini: return L("There is a limited free tier for gemini-helium, without web search; in the EEA, Switzerland and the UK, Google’s terms require a paid key for apps like this. Everything else is billed by Google to your API account. A Google AI subscription in the Gemini app normally does not include this.",
                               "Für gemini-helium gibt es ein begrenztes kostenloses Kontingent, ohne Websuche. Im EWR, in der Schweiz und in Großbritannien verlangen Googles Bedingungen für Apps wie diese einen bezahlten Key. Alles andere rechnet Google über dein API-Konto ab. Ein Google-AI-Abo für die Gemini-App enthält das normalerweise nicht.")
        case .grok: return L("xAI bills each request to your API account. A SuperGrok or X Premium subscription normally does not include this.",
                             "xAI rechnet jeden Auftrag über dein API-Konto ab. Ein Abo wie SuperGrok oder X Premium enthält das normalerweise nicht.")
        case .deepseek: return L("DeepSeek bills each request to your API credit. The free DeepSeek chat does not include this.",
                                 "DeepSeek rechnet jeden Auftrag über dein API-Guthaben ab. Der kostenlose DeepSeek-Chat enthält das nicht.")
        case .perplexity: return L("Perplexity bills each request to your API credit. Do not count on a Perplexity Pro subscription covering it.",
                                   "Perplexity rechnet jeden Auftrag über dein API-Guthaben ab. Verlass dich nicht darauf, dass ein Perplexity-Pro-Abo das abdeckt.")
        case .meta: return L("Meta bills each request to your Meta Model API account. The Meta AI app does not include this.",
                             "Meta rechnet jeden Auftrag über dein Konto der Meta Model API ab. Die Meta-AI-App enthält das nicht.")
        case .local: return ""
        }
    }

    public var privacyNote: String {
        let sent = L("AI requests, the window text they need, screenshots and selections go to \(company).",
                     "KI-Aufträge, der dafür nötige Fenstertext, Screenshots und Ausschnitte gehen an \(company).")
        switch self {
        case .gemini: return sent + L(" With a free key, Google may use this content to improve its products outside the EEA, Switzerland and the UK.",
                                      " Mit einem kostenlosen Key darf Google diese Inhalte außerhalb von EWR, Schweiz und Großbritannien zur Verbesserung seiner Produkte nutzen.")
        case .deepseek: return sent + L(" DeepSeek stores data on servers in China. Better not use it for confidential content.",
                                        " DeepSeek speichert Daten auf Servern in China. Für Vertrauliches besser nicht verwenden.")
        case .perplexity: return sent + L(" Perplexity passes them on to the maker of the chosen model (OpenAI, Anthropic or Google) and may store them.",
                                          " Perplexity gibt sie an den Hersteller des gewählten Modells weiter (OpenAI, Anthropic oder Google) und kann sie speichern.")
        case .local: return ""
        default: return sent
        }
    }

    // MARK: - Schlüssel

    /// Verwechselte Schlüssel gar nicht erst speichern: Sonst ginge der Key eines Anbieters an einen anderen.
    /// `nil`, wenn der Key passen könnte.
    public func mismatch(_ key: String) -> String? {
        let owners: [Provider]
        if key.hasPrefix("sk-ant-") { owners = [.claude] }
        else if key.hasPrefix("xai-") { owners = [.grok] }
        else if key.hasPrefix("pplx-") { owners = [.perplexity] }
        else if key.hasPrefix("LLM_") || key.hasPrefix("LLM|") { owners = [.meta] }
        else if key.hasPrefix("AIza") || key.hasPrefix("AQ.") { owners = [.gemini] }
        else if ["sk-proj-", "sk-svcacct-", "sk-admin-"].contains(where: key.hasPrefix) { owners = [.openai] }
        else if key.hasPrefix("sk-") { owners = [.openai, .deepseek] }
        else { return nil }
        guard !owners.contains(self) else { return nil }
        let names = owners.map(\.title).joined(separator: L(" or ", " oder "))
        return L("Not saved: this looks like a key for \(names), not for \(title).", "Nicht gespeichert: Das sieht nach einem Key für \(names) aus, nicht für \(title).")
    }
}

/// Eine Zeile der Modellauswahl.
public struct ModelChoice: Hashable, Sendable {
    public let provider: Provider
    /// So steht die Wahl in den Einstellungen.
    public let id: String
    public let model: String
    /// Dorthin darf das erste Modell schwierige Aufträge übergeben.
    let stronger: String?

    init(provider: Provider, id: String, model: String, stronger: String? = nil) {
        self.provider = provider; self.id = id; self.model = model; self.stronger = stronger
    }

    public static let auto = ModelChoice(provider: .claude, id: "auto", model: "claude-haiku-5-5", stronger: "claude-sonnet-5-6")
    public static let haiku = ModelChoice(provider: .claude, id: "haiku", model: "claude-haiku-5-5")
    public static let sonnet = ModelChoice(provider: .claude, id: "sonnet", model: "claude-sonnet-5-6")
    public static let local = ModelChoice(provider: .local, id: "local", model: "")

    public var title: String {
        if self == .auto { return L("Automatic (Haiku, Sonnet when needed)", "Automatisch (Haiku, bei Bedarf Sonnet)") }
        // Bei Perplexity steht der Hersteller davor („openai/…“). Zwei davon passen nicht in die Zeile.
        func short(_ name: String) -> String { name.components(separatedBy: "/").last ?? name }
        if let stronger { return L("Automatic (\(short(model)), \(short(stronger)) when needed)", "Automatisch (\(short(model)), bei Bedarf \(short(stronger)))") }
        return provider == .local ? provider.title : L("Always \(short(model))", "Immer \(short(model))")
    }

    // MARK: - Speichern

    /// Bis 0.7 gab es nur `model` mit auto, haiku, sonnet oder local. Wer das gespeichert hat, muss nichts neu einstellen.
    public static func provider(_ defaults: UserDefaults = .standard) -> Provider {
        if let saved = defaults.string(forKey: "provider").flatMap(Provider.init) { return saved }
        return defaults.string(forKey: "model") == "local" ? .local : .claude
    }
    /// Jeder Anbieter merkt sich sein eigenes Modell.
    public static func load(_ provider: Provider, _ defaults: UserDefaults = .standard) -> ModelChoice {
        let id = defaults.string(forKey: "model." + provider.rawValue) ?? (provider == .claude ? defaults.string(forKey: "model") : nil)
        return provider.choices.first { $0.id == id } ?? provider.choices[0]
    }
    public func save(_ defaults: UserDefaults = .standard) {
        defaults.set(provider.rawValue, forKey: "provider")
        defaults.set(id, forKey: "model." + provider.rawValue)
    }
}
