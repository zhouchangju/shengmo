import Foundation

public enum MarkedTextReadback {
    case document
    case relativeIfUnreadable
    case inlineOnly
}

@MainActor
public protocol TextTarget: AnyObject {
    var selection: NSRange { get }
    var marked: NSRange { get }
    var isCurrent: Bool { get }
    var markedTextReadback: MarkedTextReadback { get }
    func substring(in range: NSRange) -> NSAttributedString?
    func mark(_ text: String, selected: NSRange, replacing: NSRange)
    func insert(_ text: Any, replacing: NSRange)
    func restore(_ text: NSAttributedString, replacing: NSRange, selection: NSRange)
}

extension TextTarget {
    public var markedTextReadback: MarkedTextReadback { .document }

    public func restore(_ text: NSAttributedString, replacing: NSRange, selection: NSRange) {
        insert(text, replacing: replacing)
    }
}

@MainActor
private final class Composition {
    let target: TextTarget
    let originalRange: NSRange
    let original: NSAttributedString
    var draft: String?
    private enum MarkCoordinates: Equatable {
        case document
        case composition
        case inline(selectionStart: Int?)
    }
    private var coordinates: MarkCoordinates?
    private static let automatic = NSRange(location: NSNotFound, length: 0)

    init(_ target: TextTarget) throws {
        let selection = target.selection
        guard target.isCurrent, Self.valid(selection) else {
            throw VoiceError("请先将光标放在可编辑的输入框内。")
        }
        let marked = target.marked
        guard marked.location == NSNotFound || marked.length == 0 else {
            throw VoiceError("请先确认或取消当前输入法的组字。")
        }
        if selection.length == 0 {
            original = NSAttributedString(string: "")
        } else if let selected = target.substring(in: selection), selected.length == selection.length {
            original = NSAttributedString(attributedString: selected)
        } else {
            throw VoiceError("这个输入框无法安全恢复选区，请取消选中后再试。")
        }
        self.target = target
        originalRange = selection
    }

    private static func valid(_ range: NSRange) -> Bool {
        range.location >= 0 && range.length >= 0 && range.location < NSNotFound
            && range.length < NSNotFound - range.location
    }

    private var ownMark: NSRange? {
        guard let draft else { return nil }
        let expected = NSRange(location: originalRange.location, length: draft.utf16.count)
        guard target.marked == expected else { return nil }
        if case .inline(let start) = coordinates {
            let selected = NSRange(location: start ?? expected.location, length: expected.length)
            guard target.selection == selected, target.marked == expected, target.isCurrent else { return nil }
            return expected
        }
        if let actual = target.substring(in: expected) {
            guard actual.string == draft else { return nil }
        } else {
            guard coordinates == .composition, target.selection == expected,
                  target.marked == expected, target.isCurrent else { return nil }
        }
        return expected
    }

    private var replacement: NSRange? {
        guard target.isCurrent else { return nil }
        if draft != nil {
            guard let ownMark else { return nil }
            if case .inline = coordinates { return Self.automatic }
            let selection = target.selection
            let caret = NSRange(location: NSMaxRange(ownMark), length: 0)
            guard selection == caret || selection == ownMark, target.isCurrent else { return nil }
            return coordinates == .composition ? Self.automatic : ownMark
        }
        let marked = target.marked
        guard marked.location == NSNotFound || marked.length == 0,
              originalRange.length == 0 || target.substring(in: originalRange)?.isEqual(to: original) == true,
              target.selection == originalRange, target.isCurrent else { return nil }
        return Self.automatic
    }

    var valid: Bool { replacement != nil }

    func update(_ text: String) -> Bool {
        guard let range = replacement else { return false }
        if text.isEmpty && draft == nil { return true }
        let next = text.isEmpty ? original.string : text
        if next == draft { return true }
        if next.isEmpty {
            restore()
            return valid
        }
        draft = next
        target.mark(next, selected: NSRange(location: next.utf16.count, length: 0), replacing: range)
        if coordinates == .inline(selectionStart: nil) {
            let selection = target.selection
            guard Self.valid(selection), selection.length == next.utf16.count else { return false }
            coordinates = .inline(selectionStart: selection.location)
        } else if coordinates == nil && target.markedTextReadback == .inlineOnly {
            coordinates = .inline(selectionStart: originalRange.location == 0 ? nil : originalRange.location)
        } else if coordinates == nil {
            let local = NSRange(location: 0, length: next.utf16.count)
            let relative = target.markedTextReadback == .relativeIfUnreadable && originalRange == NSRange(location: 0, length: 0)
                && target.marked == local && target.selection == local && target.substring(in: local) == nil
            coordinates = relative ? .composition : .document
        }
        return valid
    }

    func commit(_ text: String) -> Bool {
        guard let range = replacement else { return false }
        target.insert(text, replacing: range)
        draft = nil
        return true
    }

    func restore() {
        defer {
            draft = nil
            coordinates = nil
        }
        if let ownMark {
            switch coordinates {
            case .inline:
                if originalRange.length == 0 {
                    target.mark("", selected: NSRange(location: 0, length: 0), replacing: Self.automatic)
                } else {
                    target.insert(original, replacing: Self.automatic)
                }
            case .composition:
                guard target.isCurrent, target.selection == ownMark,
                      target.marked == ownMark, target.isCurrent else { return }
                target.mark("", selected: NSRange(location: 0, length: 0), replacing: Self.automatic)
            case .document, nil:
                target.restore(original, replacing: ownMark, selection: originalRange)
            }
        }
    }
}

@MainActor
public final class DictationSession {
    public enum Phase: Equatable { case idle, starting, listening, finishing }

    @MainActor
    private final class Run {
        let id: UUID
        let composition: Composition
        let config: RecognitionConfiguration
        let started = ProcessInfo.processInfo.systemUptime
        var firstText: TimeInterval?
        var stopTime: TimeInterval?

        init(id: UUID, composition: Composition, config: RecognitionConfiguration) {
            self.id = id
            self.composition = composition
            self.config = config
        }
    }

    private enum State {
        case idle, starting(Run), listening(Run), finishing(Run)

        var run: Run? {
            switch self {
            case .idle: nil
            case .starting(let run), .listening(let run), .finishing(let run): run
            }
        }
    }

    private var state = State.idle
    public var phase: Phase {
        switch state {
        case .idle: .idle
        case .starting: .starting
        case .listening: .listening
        case .finishing: .finishing
        }
    }

    public var onStatus: ((Phase, String) -> Void)?
    public var onEnd: ((UUID, Provider, Bool, TimeInterval?, TimeInterval?) -> Void)?

    public init() {}

    public func begin(target: TextTarget, config: RecognitionConfiguration, id: UUID = UUID()) throws -> UUID {
        guard state.run == nil else { throw VoiceError("上一段听写尚未结束。") }
        let run = Run(id: id, composition: try Composition(target), config: config)
        state = .starting(run)
        onStatus?(.starting, "准备开始…")
        return run.id
    }

    public func listening(_ id: UUID) {
        guard case .starting(let run) = state, run.id == id else { return }
        guard checkTarget(id) else { return }
        state = .listening(run)
        onStatus?(.listening, "正在听写 · Esc 取消")
    }

    public func stop(_ id: UUID) {
        guard let run = state.run, run.id == id, phase != .finishing, checkTarget(id) else { return }
        run.stopTime = ProcessInfo.processInfo.systemUptime
        state = .finishing(run)
        onStatus?(.finishing, "正在定稿…")
    }

    @discardableResult
    public func checkTarget(_ id: UUID) -> Bool {
        guard let run = state.run, run.id == id else { return false }
        if run.composition.valid { return true }
        end(run, message: "输入位置已变，本次听写已取消。")
        return false
    }

    public func receive(_ event: RecognitionEvent, id: UUID) {
        guard let run = state.run, run.id == id, checkTarget(id) else { return }
        switch event {
        case .text(let text):
            guard phase != .starting else { return }
            if !text.isEmpty, run.firstText == nil {
                run.firstText = ProcessInfo.processInfo.systemUptime - run.started
            }
            if !run.composition.update(run.config.replacements.apply(text)) {
                end(run, message: "此输入框没有接受可验证的预编辑，已取消。")
            }
        case .completed(let text):
            guard phase != .starting else { return }
            let outcome = run.config.replacements.apply(text).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !outcome.isEmpty else {
                end(run, message: "没有识别到可输入的文字。")
                return
            }
            if run.firstText == nil {
                run.firstText = ProcessInfo.processInfo.systemUptime - run.started
            }
            let tail = run.stopTime.map { ProcessInfo.processInfo.systemUptime - $0 }
            state = .idle
            let committed = run.composition.commit(outcome)
            if !committed { run.composition.restore() }
            onEnd?(id, run.config.backend.provider, committed, run.firstText, tail)
            onStatus?(.idle, committed ? "已输入" : "输入位置已变，本次听写已取消。")
        case .failed(let message):
            end(run, message: message)
        }
    }

    public func cancel(target: TextTarget? = nil, message: String = "听写已取消。") {
        guard let run = state.run, target == nil || run.composition.target === target else { return }
        end(run, message: message)
    }

    private func end(_ run: Run, message: String) {
        state = .idle
        run.composition.restore()
        onEnd?(run.id, run.config.backend.provider, false, run.firstText, nil)
        onStatus?(.idle, message)
    }
}
