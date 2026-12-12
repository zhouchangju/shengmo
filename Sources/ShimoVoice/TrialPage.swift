import AppKit
import ShimoCore
import SwiftUI

@MainActor
struct TrialPage: View {
    @ObservedObject var model: VoiceAppModel
    let runtime: VoiceRuntime
    let palette: InkPalette
    let editorHeight: CGFloat
    let go: (SettingsPage) -> Void
    @State private var hasDraft = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            header
            editor
            HStack(spacing: 13) {
                Button {
                    copied = false
                    if model.phase == .idle { runtime.trialToggle() }
                    else { runtime.stop() }
                } label: {
                    Label(primaryTitle, systemImage: model.phase == .listening ? "stop.fill" : "mic.fill")
                        .font(.system(size: 13, weight: .semibold))
                }
                .buttonStyle(InkRecordButtonStyle())
                .disabled(model.phase == .starting || model.phase == .finishing)

                if model.phase != .idle {
                    Button("取消") { runtime.cancelTrial() }.buttonStyle(.bordered)
                }
                Spacer(minLength: 4)
                if model.phase == .idle {
                    shortcutHint("按住", shortcut: model.preferences.hold)
                    shortcutHint("连续", shortcut: model.preferences.toggle)
                }
            }
            if model.status != "就绪" && model.status != model.phase.caption && model.phase == .idle {
                Label(model.status, systemImage: model.status == "已输入" ? "checkmark.circle" : "info.circle")
                    .font(.callout).foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            Divider()
            HStack(spacing: 15) {
                quickLink(model.preferences.provider.shortTitle, page: .recognition, icon: "waveform")
                quickLink(model.preferences.selectedList.flatMap { $0.name.isEmpty ? nil : $0.name } ?? "个人词典",
                          page: .words, icon: "text.book.closed")
                Spacer(minLength: 0)
                Button { go(.setup) } label: {
                    Image(systemName: "keyboard")
                        .frame(minWidth: 26, minHeight: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(palette.secondary)
                .help("快捷键与权限")
                .accessibilityLabel("快捷键与权限")
            }
        }
        .onChange(of: model.phase) { _ in copied = false }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("听写")
                    .font(.system(size: 36, weight: .semibold))
                    .tracking(-1)
                    .accessibilityAddTraits(.isHeader)
                Label(model.phase == .idle ? "在这里试用声墨" : model.phase.caption, systemImage: model.phase.symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(model.phase == .idle ? palette.secondary : palette.ink)
            }
            .fixedSize()
            InkWave(phase: model.phase, level: model.audioLevel, ink: palette.ink)
                .frame(height: 69)
        }
    }

    private var primaryTitle: String {
        switch model.phase {
        case .idle: "开始听写"
        case .starting, .finishing: model.phase.caption + "…"
        case .listening: "结束并定稿"
        }
    }

    private var editor: some View {
        VStack(spacing: 0) {
            HStack {
                Label("试用输入框", systemImage: "text.alignleft")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    guard let view = runtime.trialView, !view.hasMarkedText(), !view.string.isEmpty else { return }
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(view.string, forType: .string)
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .disabled(!hasDraft || model.phase != .idle)
                .opacity(hasDraft && model.phase == .idle ? 1 : 0.56)
                Button {
                    guard let view = runtime.trialView else { return }
                    copied = false
                    view.clearDraft()
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .disabled(!hasDraft || model.phase != .idle)
                .opacity(hasDraft && model.phase == .idle ? 1 : 0.56)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(palette.secondary)
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 15)
            .frame(height: 38)
            Divider()
            TrialEditor(runtime: runtime) { hasText in hasDraft = hasText; copied = false }
                .frame(height: editorHeight)
        }
        .background(palette.editor, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(palette.edge).allowsHitTesting(false))
    }

    private func shortcutHint(_ title: String, shortcut: Hotkey) -> some View {
        HStack(spacing: 5) {
            Text(title).font(.caption).foregroundStyle(palette.secondary)
            Keycap(shortcut: shortcut, palette: palette)
        }
        .accessibilityElement(children: .combine)
    }

    private func quickLink(_ title: String, page: SettingsPage, icon: String) -> some View {
        Button { go(page) } label: {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundStyle(palette.ink)
                Text(title).lineLimit(1)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .foregroundStyle(palette.secondary)
    }
}

struct Keycap: View {
    let shortcut: Hotkey
    let palette: InkPalette

    var body: some View {
        Text(shortcut.label)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(palette.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(palette.editor, in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.edge))
            .fixedSize()
    }
}

@MainActor
struct TrialEditor: NSViewRepresentable {
    let runtime: VoiceRuntime
    let draftChanged: (Bool) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.horizontalScrollElasticity = .none
        let view = TrialTextView(frame: .zero)
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = .systemFont(ofSize: 17)
        view.textColor = .labelColor
        view.insertionPointColor = .labelColor
        view.textContainerInset = NSSize(width: 14, height: 15)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        view.setAccessibilityLabel("声墨试用输入框")
        view.setAccessibilityHelp("可以打字，或按快捷键开始听写")
        scroll.documentView = view
        view.draftChanged = draftChanged
        runtime.trialView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        // AppKit owns the text, marked range, selection, and undo stack.
        (scroll.documentView as? TrialTextView)?.draftChanged = draftChanged
    }
}

@MainActor
final class TrialTextView: NSTextView {
    var draftChanged: ((Bool) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        let origin = textContainerOrigin
        let point = NSPoint(x: origin.x + (textContainer?.lineFragmentPadding ?? 0), y: origin.y)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let placeholder = dark
            ? NSColor(srgbRed: 0.66, green: 0.77, blue: 0.76, alpha: 1)
            : NSColor(srgbRed: 0.31, green: 0.39, blue: 0.39, alpha: 1)
        ("在此键入文字，或开始听写。" as NSString).draw(at: point, withAttributes: [
            .font: NSFont.systemFont(ofSize: 15), .foregroundColor: placeholder
        ])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        draftChanged?(!string.isEmpty)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
    }

    func clearDraft() {
        guard !hasMarkedText(), !string.isEmpty else { return }
        let entire = NSRange(location: 0, length: string.utf16.count)
        breakUndoCoalescing()
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        insertText("", replacementRange: entire)
        breakUndoCoalescing()
        undoManager?.setActionName("清空试用文本")
        window?.makeFirstResponder(self)
    }
}

private struct InkRecordButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = configuration.isPressed
            ? Color(red: 0.02, green: 0.28, blue: 0.25)
            : Color(red: 0.04, green: hovered ? 0.43 : 0.36, blue: 0.32)
        configuration.label
            .foregroundStyle(enabled ? .white : Color.secondary)
            .padding(.horizontal, 15)
            .frame(height: 34)
            .background(enabled ? ink : Color.secondary.opacity(0.12), in: Capsule())
            .contentShape(Capsule())
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovered)
    }
}
