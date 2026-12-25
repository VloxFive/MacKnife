import Foundation

public enum GateError: LocalizedError, Equatable {
    case denied(String), rejected, stepLimit
    public var errorDescription: String? {
        switch self {
        case .denied(let why): return why
        case .rejected: return "Vom Benutzer abgelehnt."
        case .stepLimit: return "Maximal \(Gate.maxSteps) Schritte pro Auftrag."
        }
    }
}

/// Der einzige Weg, eine Aktion auszuführen: prüfen, ggf. nachfragen, protokollieren.
public final class Gate {
    public static let maxSteps = 25
    private let confirm: (Action) async -> Bool
    private let perform: (Action) async throws -> String
    private let log: ActionLog?
    public private(set) var steps = 0

    public init(log: ActionLog?, confirm: @escaping (Action) async -> Bool, perform: @escaping (Action) async throws -> String) {
        self.log = log; self.confirm = confirm; self.perform = perform
    }

    public func countStep() throws {
        guard steps < Self.maxSteps else { throw GateError.stepLimit }
        steps += 1
    }

    @MainActor
    public func run(_ action: Action, sawContent: Bool = false) async throws -> String {
        try Task.checkCancellation()
        try countStep()
        switch Safety.assess(action, sawContent: sawContent) {
        case .deny(let why):
            log?.write("gesperrt", action.summary); throw GateError.denied(why)
        case .confirm:
            guard await confirm(action) else { log?.write("abgelehnt", action.summary); throw GateError.rejected }
            try Task.checkCancellation()
        case .allow:
            break
        }
        let start = Date()
        do {
            let result = try await perform(action)
            log?.write("ok", action.summary, ms: Int(Date().timeIntervalSince(start) * 1000))
            return result
        } catch {
            log?.write("fehler", "\(action.summary) – \(error.localizedDescription)")
            throw error
        }
    }
}
