import Foundation

public enum GateError: LocalizedError, Equatable {
    case denied(String), rejected, stepLimit
    public var errorDescription: String? {
        switch self {
        case .denied(let why): return why
        case .rejected: return L("Declined by the user.", "Vom Benutzer abgelehnt.")
        case .stepLimit: return L("At most \(Gate.maxSteps) steps per request.", "Maximal \(Gate.maxSteps) Schritte pro Auftrag.")
        }
    }
}

/// Der einzige Weg, eine Aktion auszuführen: prüfen, ggf. nachfragen, protokollieren.
public final class Gate {
    public static let maxSteps = 25
    private let confirm: (Action) async -> Bool
    private let perform: (Action) async throws -> String
    private let log: ActionLog?
    private let limit: Int
    private let permissions: Permissions
    public private(set) var steps = 0

    public init(log: ActionLog?, limit: Int = Gate.maxSteps, permissions: Permissions = Permissions(), confirm: @escaping (Action) async -> Bool, perform: @escaping (Action) async throws -> String) {
        self.log = log; self.confirm = confirm; self.perform = perform
        self.limit = limit; self.permissions = permissions
    }

    public func countStep() throws {
        guard steps < limit else { throw GateError.stepLimit }
        steps += 1
    }

    @MainActor
    public func run(_ action: Action, sawContent: Bool = false) async throws -> String {
        try Task.checkCancellation()
        try countStep()
        switch Safety.assess(action, sawContent: sawContent, permissions: permissions) {
        case .deny(let why):
            log?.write("blocked", action.logSummary(done: false)); throw GateError.denied(why)
        case .confirm:
            guard await confirm(action) else { log?.write("declined", action.logSummary(done: false)); throw GateError.rejected }
            try Task.checkCancellation()
        case .allow:
            break
        }
        let start = Date()
        do {
            let result = try await perform(action)
            log?.write("ok", action.logSummary(done: true), ms: Int(Date().timeIntervalSince(start) * 1000))
            return result
        } catch {
            log?.write("error", "\(action.logSummary(done: false)) – \(error: error)", ms: Int(Date().timeIntervalSince(start) * 1000))
            throw error
        }
    }
}
