import Foundation

public struct InputHandoff {
    public enum Mode: Equatable { case hold, toggle }
    public enum Selection: Equatable { case original, shengmo, other, unknown }
    public enum Ending: Equatable { case none, completed, returnSource, waitForSelection }

    public struct Operation: Equatable {
        public let id: UUID
        public let mode: Mode
        public let originalID: String?

        public init(id: UUID = UUID(), mode: Mode, originalID: String? = nil) {
            self.id = id
            self.mode = mode
            self.originalID = originalID
        }
    }

    public enum Phase: Equatable {
        case idle, waiting(Operation), recording(Operation), finishing(Operation)
        case returning(Operation, observedShengmo: Bool), restoring(Operation)
    }

    public private(set) var phase = Phase.idle
    private var observedShengmo = false
    private var userChangedSource = false
    public init() {}

    public var operation: Operation? {
        switch phase {
        case .idle: nil
        case .waiting(let operation), .recording(let operation), .finishing(let operation),
             .returning(let operation, _), .restoring(let operation): operation
        }
    }

    public mutating func start(_ operation: Operation) {
        guard case .idle = phase else { return }
        observedShengmo = false
        userChangedSource = false
        phase = operation.originalID == nil ? .recording(operation) : .waiting(operation)
    }

    public mutating func activate(_ id: UUID, selection: Selection, matchingClient: Bool) -> Bool {
        guard case .waiting(let operation) = phase, operation.id == id,
              selection == .shengmo, matchingClient else { return false }
        observedShengmo = true
        phase = .recording(operation)
        return true
    }

    public mutating func sourceChanged(_ selection: Selection, id: UUID) -> Bool {
        guard let operation, operation.id == id, operation.originalID != nil else { return false }
        switch phase {
        case .waiting, .recording, .finishing:
            if selection == .shengmo {
                observedShengmo = true
            } else if selection == .other || (selection == .original && observedShengmo) {
                userChangedSource = true
                return true
            }
        default: break
        }
        return false
    }

    public func stops(_ mode: Mode, pressed: Bool) -> Bool {
        let operation: Operation
        switch phase {
        case .waiting(let current), .recording(let current): operation = current
        default: return false
        }
        return operation.mode == mode && (mode == .hold ? !pressed : pressed)
    }

    public mutating func finish(_ id: UUID) {
        guard case .recording(let operation) = phase, operation.id == id else { return }
        phase = .finishing(operation)
    }

    public mutating func end(_ id: UUID, canRestore: Bool = true) -> Bool {
        guard let operation, operation.id == id else { return false }
        switch phase {
        case .waiting, .recording, .finishing: break
        default: return false
        }
        if operation.originalID != nil, canRestore, !userChangedSource {
            phase = .returning(operation, observedShengmo: observedShengmo)
        } else {
            phase = .idle
        }
        return true
    }

    public mutating func completeRestore(_ id: UUID) {
        guard case .restoring(let operation) = phase, operation.id == id else { return }
        phase = .idle
    }

    public mutating func resolveReturn(_ id: UUID, selection: Selection, expired: Bool = false) -> Ending {
        guard case .returning(let operation, let observedShengmo) = phase, operation.id == id else { return .none }
        switch selection {
        case .shengmo:
            phase = .restoring(operation)
            return .returnSource
        case .other:
            phase = .idle
            return .completed
        case .original where observedShengmo:
            phase = .idle
            return .completed
        case .original, .unknown:
            if expired {
                phase = .idle
                return .completed
            }
            return .waitForSelection
        }
    }
}
