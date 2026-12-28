import AVFoundation
import SidelightCore
import Speech

/// Lokale Spracherkennung mit Apples SpeechAnalyzer, in der gewählten Sprache.
final class Dictation: @unchecked Sendable {
    static var locale: Locale { Locale(identifier: AppLanguage.speech == .de ? "de_DE" : "en_US") }
    var vocabulary: [String] = []

    private let engine = AVAudioEngine()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<String, Error>?
    private var format: AVAudioFormat?
    /// Sprache, für die `format` gilt.
    private var prepared: Locale?
    private let meter = Meter()

    /// Wird vom Audio-Thread geschrieben.
    final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0, peak: Float = 0
        func add(_ b: AVAudioPCMBuffer) -> Bool {
            var p: Float = 0
            if let data = b.floatChannelData { for i in 0..<Int(b.frameLength) { p = max(p, abs(data[0][i])) } }
            lock.lock(); defer { lock.unlock() }
            count += 1; peak = max(peak, p)
            return count == 1
        }
        func reset() { lock.lock(); count = 0; peak = 0; lock.unlock() }
        var values: (buffers: Int, peak: Float) { lock.lock(); defer { lock.unlock() }; return (count, peak) }
    }
    var stats: (buffers: Int, peak: Float) { meter.values }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    static func installed() async -> Bool {
        await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
    }

    /// Lädt das Modell der gewählten Sprache einmalig herunter.
    func prepare() async throws {
        let locale = Self.locale
        let t = Self.transcriber(locale)
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [t]) { try await request.downloadAndInstall() }
        format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [t])
        prepared = locale
    }

    func start(onReady: @escaping @MainActor () -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        meter.reset()
        if format == nil || prepared != Self.locale { try await prepare() }
        guard let format, let prepared else { throw Failure(L("The speech model is missing.", "Das Sprachmodell fehlt.")) }
        let transcriber = Self.transcriber(prepared)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer

        let (stream, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        input = continuation
        let node = engine.inputNode
        let source = node.outputFormat(forBus: 0)
        guard source.sampleRate > 0, let converter = AVAudioConverter(from: source, to: format) else { throw Failure(L("No microphone.", "Kein Mikrofon.")) }
        converter.primeMethod = .none
        node.removeTap(onBus: 0)
        node.installTap(onBus: 0, bufferSize: 2048, format: source) { [meter] buffer, _ in
            if meter.add(buffer) { Task { @MainActor in onReady() } }
            let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / source.sampleRate) + 16
            guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
            var fed = false
            converter.convert(to: out, error: nil) { _, status in
                status.pointee = fed ? .noDataNow : .haveData
                if fed { return nil }
                fed = true
                return buffer
            }
            continuation.yield(AnalyzerInput(buffer: out))
        }
        engine.prepare()
        try engine.start()

        results = Task {
            var done = "", open = ""
            for try await r in transcriber.results {
                if r.isFinal { done += String(r.text.characters); open = "" } else { open = String(r.text.characters) }
                let all = done + open
                await onText(all)
            }
            return done + open
        }
        // App-Namen als Hinweis, damit englische Namen erkannt werden.
        let context = AnalysisContext()
        context.contextualStrings[.general] = vocabulary
        try await analyzer.setContext(context)
        try await analyzer.start(inputSequence: stream)
    }

    private func stopAudio() {
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        input?.finish()
        input = nil
    }

    func finish() async throws -> String {
        // Der letzte Puffer ist beim Loslassen noch unterwegs: auf ihn warten (höchstens 0,25 s).
        let seen = meter.values.buffers
        let start = Date()
        while meter.values.buffers <= seen, Date().timeIntervalSince(start) < 0.25 {
            try await Task.sleep(for: .milliseconds(10))
        }
        stopAudio()
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        let text = try await results?.value ?? ""
        analyzer = nil
        results = nil
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func cancel() {
        stopAudio()
        results?.cancel()
        let a = analyzer
        analyzer = nil
        results = nil
        Task { await a?.cancelAndFinishNow() }
    }
}
