import Foundation
import Testing
@testable import SidelightCore

/// Nachgestellte Antworten nach den Beispielen in der Dokumentation der Anbieter. Mit echten Schlüsseln ist hier nichts geprüft.
private func json(_ text: String) -> JSON { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! JSON }
private let responsesProviders: [Provider] = [.openai, .grok, .deepseek, .perplexity, .meta]
private let cloud = responsesProviders + [.gemini]
private let clickTool: JSON = ["name": "open_app", "description": "Öffnet", "input_schema": ["type": "object", "properties": ["name": ["type": "string"]], "required": ["name"]]]
private let plainTool: JSON = ["name": "screenshot", "description": "Bild", "input_schema": ["type": "object", "properties": JSON(), "required": [String]()]]

private func call(_ provider: Provider, _ name: String, _ args: String, id: String = "c1") -> String {
    provider == .gemini
        ? #"{"status":"requires_action","steps":[{"type":"thought","signature":"SIG"},{"type":"function_call","id":"\#(id)","name":"\#(name)","arguments":\#(args),"signature":"S2"}]}"#
        : #"{"status":"completed","error":null,"output":[{"type":"reasoning","id":"rs1","summary":[],"encrypted_content":"ENC"},{"type":"function_call","id":"fc1","status":"completed","call_id":"\#(id)","name":"\#(name)","arguments":\#(String(decoding: try! JSONSerialization.data(withJSONObject: args, options: .fragmentsAllowed), as: UTF8.self))}]}"#
}
private func text(_ provider: Provider, _ text: String) -> String {
    provider == .gemini
        ? #"{"status":"completed","steps":[{"type":"thought","signature":"SIG"},{"type":"model_output","content":[{"type":"text","text":"\#(text)"}]}]}"#
        : #"{"status":"completed","error":null,"output":[{"type":"message","id":"m1","status":"completed","role":"assistant","content":[{"type":"output_text","text":"\#(text)","annotations":[]}]}]}"#
}

private final class Server {
    var requests: [URLRequest] = [], answers: [(String, Int)]
    init(_ answers: [(String, Int)]) { self.answers = answers }
    convenience init(_ answers: String...) { self.init(answers.map { ($0, 200) }) }
    func api(_ provider: Provider, key: String = "geheim") -> CloudAPI {
        let api = CloudAPI(provider: provider, key: key)
        api.load = { self.requests.append($0); let a = self.answers.removeFirst(); return (Data(a.0.utf8), a.1) }
        return api
    }
    func body(_ i: Int) -> JSON { try! JSONSerialization.jsonObject(with: requests[i].httpBody!) as! JSON }
    func input(_ i: Int) -> [JSON] { body(i)["input"] as! [JSON] }
}
private func agent(_ s: Server, _ p: Provider, _ out: ToolOutput = ToolOutput("ok"), tools: [JSON] = [clickTool, plainTool],
                   onSearch: @escaping @MainActor (String) -> Void = { _ in }, onSources: @escaping @MainActor ([Source]) -> Void = { _ in }) -> Agent {
    Agent(transport: s.api(p), choice: p.choices[0], tools: tools, execute: { _ in out }, onSearch: onSearch, onSources: onSources)
}

@Test(arguments: cloud) func werkzeugSchleife(_ p: Provider) async throws {
    let s = Server(call(p, "open_app", #"{"name":"Safari"}"#), text(p, "Fertig."))
    var called: ToolCall?
    let result = try await Agent(transport: s.api(p), choice: p.choices[0], tools: [clickTool, plainTool], execute: { called = $0; return ToolOutput("Safari ist offen.") }).run("Safari")
    #expect(result == "Fertig.")
    #expect(called?.name == "open_app" && called?.input["name"] as? String == "Safari")
    #expect(s.requests.allSatisfy { $0.url == p.endpoint && $0.httpMethod == "POST" })
    #expect(s.requests[0].value(forHTTPHeaderField: p == .gemini ? "x-goog-api-key" : "authorization") == (p == .gemini ? "geheim" : "Bearer geheim"))
    #expect(!String(decoding: s.requests[0].httpBody!, as: UTF8.self).contains("geheim"))

    let first = s.body(0), input = s.input(1), tools = first["tools"] as! [JSON]
    #expect(first["model"] as? String == p.choices[0].model)
    #expect(first["store"] as? Bool == (p == .deepseek ? nil : false))
    #expect(tools.contains { $0["type"] as? String == p.searchTool })
    #expect((first[p == .gemini ? "system_instruction" : "instructions"] as? String)?.contains("mit \(p.searchTool), wenn") == true)
    #expect(tools.contains { $0["name"] as? String == "escalate" } == (p.choices[0].stronger != nil))
    if p == .gemini {
        #expect(input.map { $0["type"] as? String } == ["user_input", "thought", "function_call", "function_result"])
        #expect(input[1]["signature"] as? String == "SIG" && input[2]["signature"] as? String == "S2")
        #expect(input[3]["call_id"] as? String == "c1" && input[3]["name"] as? String == "open_app")
        #expect(tools.first { $0["name"] as? String == "screenshot" }?["parameters"] == nil)
    } else {
        // Perplexity nimmt keine Denkschritte zurück, alle anderen brauchen sie unverändert.
        let replay = p == .perplexity ? ["message", "function_call", "function_call_output"] : ["message", "reasoning", "function_call", "function_call_output"]
        #expect(input.map { $0["type"] as? String } == replay)
        if p != .perplexity { #expect(input[1]["encrypted_content"] as? String == "ENC") }
        else { #expect(input[1]["status"] == nil && input[2]["name"] as? String == "open_app" && first["max_steps"] as? Int == 4) }
        #expect(input.last?["call_id"] as? String == "c1" && input.last?["output"] as? String == "Safari ist offen.")
        #expect(tools.filter { $0["type"] as? String == "function" }.allSatisfy { $0["strict"] as? Bool == false })
    }
}

@Test(arguments: cloud) func screenshotKommtAn(_ p: Provider) async throws {
    let s = Server(call(p, "screenshot", "{}"), text(p, "Ein Bild."))
    #expect(try await agent(s, p, ToolOutput("Bild", jpegBase64: "QUJD")).run("x") == "Ein Bild.")
    let last = s.input(1).last!
    if p == .gemini {
        #expect((last["result"] as! [JSON])[1]["data"] as? String == "QUJD")
    } else if p == .grok {
        #expect(last["role"] as? String == "user" && (last["content"] as! [JSON]).last?["image_url"] as? String == "data:image/jpeg;base64,QUJD")
        #expect(s.input(1).dropLast().last?["output"] as? String == "Bild")
    } else {
        #expect((last["output"] as! [JSON])[1]["image_url"] as? String == "data:image/jpeg;base64,QUJD")
    }
}

@Test(arguments: cloud) func ausschnittUndVerlauf(_ p: Provider) async throws {
    let s = Server(text(p, "Ja."))
    _ = try await agent(s, p).run("und jetzt?", image: "QUJD", history: [.init(user: "Hallo", assistant: "Hi", image: nil)])
    let input = s.input(0), body = String(decoding: s.requests[0].httpBody!, as: UTF8.self)
    #expect(input.count == 3 && body.contains("Hallo") && body.contains("QUJD"))
    #expect(p == .gemini ? input[1]["type"] as? String == "model_output" : input[1]["role"] as? String == "assistant")
}

/// Danach fragt die App vor riskanten Aktionen nach. Das muss auch ohne bekannten Suchtext klappen.
@Test(arguments: [
    (Provider.openai, #"{"type":"web_search_call","id":"w","status":"completed","action":{"type":"search","queries":["wetter"]}}"#, "wetter"),
    (.meta, #"{"type":"web_search_call","id":"w","status":"completed"}"#, ""),
    (.grok, #"{"type":"web_search_call","id":"w","status":"completed","action":{"type":"open_page","url":"https://a.de"}}"#, ""),
    (.deepseek, #"{"type":"web_search_call","id":"w","kind":"search","signature":"SIG","action":{"type":"search","queries":["wetter"]}}"#, "wetter"),
    (.perplexity, #"{"type":"search_results","queries":["wetter"],"results":[{"url":"https://a.de","title":"A","snippet":"Regen"}]}"#, "wetter"),
    (.gemini, #"{"type":"google_search_call","id":"g","arguments":{"queries":["wetter"]},"signature":"SIG"}"#, "wetter"),
]) func sucheZaehltAlsFremderInhalt(_ p: Provider, _ item: String, _ query: String) async throws {
    let list = p == .gemini ? "steps" : "output"
    let withDone = call(p, "done", "{}").replacingOccurrences(of: "\"\(list)\":[", with: "\"\(list)\":[\(item),")
    let s = Server(withDone, text(p, "Es regnet."))
    var queries: [String] = []
    // `done` darf nicht vor der Antwort auf die Suche enden.
    #expect(try await agent(s, p, onSearch: { queries.append($0) }).run("Wetter?") == "Es regnet.")
    #expect(queries == [query] && s.requests.count == 2)
    let replay = s.input(1)
    if p == .perplexity { #expect(replay.contains { ($0["content"] as? String)?.contains("Regen") == true && $0["role"] as? String == "user" }) }
    else { #expect(NSDictionary(dictionary: replay[1]) == NSDictionary(dictionary: json(item))) }
}

@Test func quellenAllerFormate() throws {
    let part = #"[{"type":"output_text","text":"Es regnet. ([a.de](https://a.de/x)) Morgen[[1]](https://b.de) nicht.","annotations":[{"type":"url_citation","url":"https://a.de/x","title":"Wetter"},{"type":"url_citation","url":"https://b.de","title":"1"}]}]"#
    let r = try CloudAPI.responsesReply(json(#"{"status":"completed","output":[{"type":"message","content":\#(part)}]}"#), .grok)
    #expect(r.sources == [Source(url: "https://a.de/x", title: "Wetter"), Source(url: "https://b.de", title: "b.de")])
    #expect(r.text == "Es regnet. Morgen nicht.")
    // Auch nur an den Quellen erkennt die App fremden Inhalt.
    #expect(r.searches == [""])
    let plain = try CloudAPI.responsesReply(json(text(.openai, "Liste [1] bleibt.")), .openai)
    #expect(plain.text == "Liste [1] bleibt." && plain.searches.isEmpty)
}

@Test func abgebrochenUndAbgelehnt() throws {
    let cut = #"{"status":"incomplete","incomplete_details":{"reason":"max_output_tokens"},"output":[{"type":"function_call","call_id":"c","name":"open_app","arguments":"{\"na"}]}"#
    let r = try CloudAPI.responsesReply(json(cut), .openai)
    #expect(r.stopReason == "max_tokens" && r.toolCalls.isEmpty)
    #expect(try CloudAPI.responsesReply(json(#"{"status":"incomplete","incomplete_details":{"reason":"content_filter"},"output":[]}"#), .deepseek).stopReason == "refusal")
    #expect(try CloudAPI.responsesReply(json(#"{"status":"completed","output":[{"type":"message","content":[{"type":"refusal","refusal":"Nein"}]}]}"#), .meta).stopReason == "refusal")
    #expect(try CloudAPI.geminiReply(json(#"{"status":"incomplete","steps":[]}"#)).stopReason == "max_tokens")
    #expect(throws: CloudError.incomplete(.gemini)) { try CloudAPI.geminiReply(json(#"{"status":"cancelled","steps":[]}"#)) }
    #expect(throws: CloudError.incomplete(.openai)) { try CloudAPI.responsesReply(json(call(.openai, "open_app", #"{"na"#)), .openai) }
    // Zwischenrufe vor der eigentlichen Antwort gehören nicht dazu.
    let phases = #"{"status":"completed","output":[{"type":"message","phase":"commentary","content":[{"type":"output_text","text":"Moment."}]},{"type":"message","phase":"final_answer","content":[{"type":"output_text","text":"Da."}]}]}"#
    #expect(try CloudAPI.responsesReply(json(phases), .meta).text == "Da.")
}

@Test func fehlerSindVerstaendlichUndOhneSchluessel() async throws {
    func error(_ p: Provider, _ body: String, _ status: Int, key: String = "geheim") async -> CloudError? {
        do { _ = try await Server([(body, status)]).api(p, key: key).send(["messages": [JSON]()]); return nil } catch { return error as? CloudError }
    }
    // So antworteten die Server am 28.12.2026 auf einen falschen Schlüssel.
    #expect(await error(.openai, #"{"error":{"message":"Incorrect API key provided: geheim.","code":"invalid_api_key"}}"#, 401) == .badKey(.openai))
    #expect(await error(.grok, #"{"code":"invalid-argument","error":"Incorrect API key provided: ge***im."}"#, 400) == .badKey(.grok))
    #expect(await error(.gemini, #"{"error":{"code":400,"message":"API key not valid. Please pass a valid API key.","status":"INVALID_ARGUMENT"}}"#, 400) == .badKey(.gemini))
    #expect(await error(.openai, #"{"error":{"message":"You exceeded your current quota","code":"insufficient_quota"}}"#, 429) == .noCredit(.openai))
    #expect(await error(.deepseek, #"{"error":{"message":"Insufficient Balance"}}"#, 402) == .noCredit(.deepseek))
    #expect(await error(.meta, #"{"error":{"message":"slow down"}}"#, 429) == .tooMany(.meta))
    #expect(await error(.openai, #"{"error":{"message":"Bad key geheim here"}}"#, 500) == .api(.openai, 500, "Bad key [API-KEY] here"))
    #expect(await error(.openai, #"{"status":"failed","error":{"message":"kaputt"},"output":[]}"#, 200) == .api(.openai, 200, "kaputt"))
    #expect(await error(.perplexity, "<html>", 200) != nil)
}

@Test func kostenlosesGeminiGehtOhneSuche() async throws {
    let s = Server([(#"{"error":{"code":"quota_exceeded","message":"Quota for google_search"}}"#, 429), (call(.gemini, "open_app", #"{"name":"X"}"#), 200), (text(.gemini, "Fertig."), 200)])
    #expect(try await agent(s, .gemini).run("x") == "Fertig.")
    func searches(_ i: Int) -> Bool { (s.body(i)["tools"] as! [JSON]).contains { $0["type"] as? String == "google_search" } }
    func told(_ i: Int) -> Bool { (s.body(i)["system_instruction"] as! String).contains("Websuche ist gerade nicht verfügbar") }
    #expect(!told(0) && told(1) && told(2))
    #expect(s.requests.allSatisfy { $0.value(forHTTPHeaderField: "api-revision") == "2026-05-20" })
    #expect(searches(0) && !searches(1) && !searches(2) && s.requests.count == 3)
    // Ein falscher Schlüssel wird nicht noch einmal versucht.
    let bad = Server([(#"{"error":{"message":"API key not valid."}}"#, 400)])
    await #expect(throws: CloudError.badKey(.gemini)) { try await agent(bad, .gemini).run("x") }
}

@Test(arguments: cloud) func uebersetzenOhneWerkzeuge(_ p: Provider) async throws {
    let s = Server(text(p, "Hello"))
    let r = try await s.api(p).send(Translation.body("Hallo", to: "Englisch", provider: p))
    #expect(r.text == "Hello" && r.stopReason == "end_turn")
    #expect(s.body(0)["tools"] == nil && s.body(0)["max_steps"] == nil)
}

@Test func uebergabeBleibtBeimAnbieter() async throws {
    for p in cloud {
        guard let auto = p.choices.first(where: { $0.stronger != nil }) else { continue }
        let s = Server(call(p, "escalate", #"{"erledigt":"nichts"}"#), text(p, "Fertig."))
        _ = try await Agent(transport: s.api(p), choice: auto, tools: [], execute: { _ in ToolOutput("") }).run("x")
        #expect(s.body(1)["model"] as? String == auto.stronger)
        #expect(!(s.body(1)["tools"] as! [JSON]).contains { $0["name"] as? String == "escalate" })
    }
}

// MARK: - Einstellungen

private func withDefaults(_ name: String, _ body: (UserDefaults) -> Void) {
    let suite = "sidelight.test." + name, d = UserDefaults(suiteName: suite)!
    d.removePersistentDomain(forName: suite)
    body(d)
    d.removePersistentDomain(forName: suite)
}

@Test func bisherigeEinstellungenGeltenWeiter() {
    for (old, provider, choice) in [(nil, Provider.claude, ModelChoice.auto), ("auto", .claude, .auto), ("haiku", .claude, .haiku), ("sonnet", .claude, .sonnet), ("local", .local, .local)] as [(String?, Provider, ModelChoice)] {
        withDefaults("migration") { d in
            d.set(old, forKey: "model")
            #expect(ModelChoice.provider(d) == provider)
            #expect(ModelChoice.load(provider, d) == choice)
        }
    }
    #expect(Provider.claude.keyAccount == "anthropic-api-key")
    #expect(Set(Provider.allCases.map(\.keyAccount)).count == Provider.allCases.count)
}
@Test func jederAnbieterMerktSichSeinModell() {
    withDefaults("modelle") { d in
        d.set("sonnet", forKey: "model")
        let sol = Provider.openai.choices.last!
        sol.save(d)
        #expect(ModelChoice.provider(d) == .openai && ModelChoice.load(.openai, d) == sol)
        #expect(ModelChoice.load(.claude, d) == .sonnet && ModelChoice.load(.gemini, d) == Provider.gemini.choices[0])
        d.set("gibt-es-nicht", forKey: "model.openai")
        #expect(ModelChoice.load(.openai, d) == Provider.openai.choices[0])
    }
}
@Test func verwechselteSchluesselWerdenNichtGespeichert() {
    // Erst hier zusammengesetzt, damit die Prüfung vor dem Veröffentlichen nicht anschlägt.
    let tail = String(repeating: "a1", count: 16)
    let keys: [(String, [Provider])] = [("sk-ant-" + tail, [.claude]), ("sk-proj-" + tail, [.openai]), ("sk-" + tail, [.openai, .deepseek]), ("xai-" + tail, [.grok]),
                                        ("pplx-" + tail, [.perplexity]), ("LLM_" + tail, [.meta]), ("AIza" + tail, [.gemini]), ("AQ." + tail, [.gemini])]
    for (key, owners) in keys {
        for p in [Provider.claude] + cloud { #expect((p.mismatch(key) == nil) == owners.contains(p), "\(key.prefix(5)) \(p)") }
        #expect(ActionLog.redact("Key \(key) da") == "Key [API-KEY] da")
        #expect(owners[0].mismatch(key) == nil)
    }
    #expect(Provider.meta.mismatch("unbekannte-form") == nil)
    #expect(ActionLog.redact("task-management-application und disk-1") == "task-management-application und disk-1")
}
@Test(arguments: Provider.allCases) func texteInBeidenSprachen(_ p: Provider) {
    #expect(!p.choices.isEmpty && Set(p.choices.map(\.id)).count == p.choices.count)
    guard p != .local else { return }
    #expect((p.keyPage?.scheme == "https") == p.needsKey && p.privacyNote.contains(p.company))
    let en = p.costNote + p.privacyNote, de = inGerman { p.costNote + p.privacyNote }
    #expect(en != de && !en.contains("nicht") && de.contains("nicht"))
}
