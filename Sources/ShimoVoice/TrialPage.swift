import AppKit
import Carbon
import ShimoCore
import SwiftUI

@MainActor
struct TrialPage: View {
    @ObservedObject var model: VoiceAppModel
    let runtime: VoiceRuntime
    let palette: InkPalette
    let viewportHeight: CGFloat
    let go: (SettingsPage) -> Void

    @State private var characterCount = 0
    @State private var copied = false

    private var compact: Bool { viewportHeight < 575 }
    private var gap: CGFloat { compact ? 14 : 19 }
    private var waveHeight: CGFloat { compact ? 91 : 106 }
    private var hasResult: Bool { model.phase == .idle && model.status != "就绪" }
    private var canEditDraft: Bool { characterCount > 0 && model.phase == .idle }

    var body: some View {
        VStack(alignment: .leading, spacing: gap) {
            header
            editor
            ZStack {
                InkWave(phase: model.phase, level: model.audioLevel, dark: palette.dark)
                    .frame(height: compact ? 99 : 112)
                recordButton
            }
            .frame(maxWidth: .infinity)
            .frame(height: waveHeight)

            if model.phase == .idle {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 20) { shortcutHints }.fixedSize()
                    HStack(spacing: 8) { shortcutHints }.fixedSize()
                    VStack(spacing: 8) { shortcutHints }
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 24)
            } else {
                HStack(spacing: 12) {
                    Text(model.phase.caption)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .accessibilityAddTraits(.updatesFrequently)
                    Button("取消") { runtime.cancelTrial() }
                        .buttonStyle(.borderless)
                        .foregroundStyle(palette.secondary)
                        .help("取消听写（Esc）")
                }
                .frame(maxWidth: .infinity)
                .frame(minHeight: 24)
            }
        }
        .padding(.top, 39)
        .padding(.bottom, compact ? 22 : 28)
        .onChange(of: model.phase) { _ in copied = false }
    }

    private var header: some View {
        HStack(spacing: 18) {
            Text("听写")
                .font(.system(size: 27, weight: .semibold))
                .tracking(-0.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Menu {
                ForEach(Provider.allCases) { provider in
                    Button {
                        model.selectProvider(provider)
                    } label: {
                        Label(provider.shortTitle, systemImage: provider == model.preferences.provider ? "checkmark" : provider.symbol)
                    }
                    .accessibilityAddTraits(provider == model.preferences.provider ? .isSelected : [])
                }
                Divider()
                Button("识别引擎设置…") { go(.recognition) }
            } label: {
                HStack(spacing: 7) {
                    Label(model.preferences.provider.shortTitle, systemImage: "waveform")
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .contentShape(Capsule())
            }
            .disabled(model.phase != .idle)
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(palette.text)
            .fixedSize()
            .modifier(GlassSurface(palette: palette))
            .help(model.phase == .idle ? "切换识别引擎" : "本次听写结束后可切换引擎")
            .accessibilityLabel("识别引擎")
            .accessibilityValue(model.preferences.provider.shortTitle)
        }
        .frame(height: 34)
    }

    private var recordButton: some View {
        Button {
            copied = false
            if model.phase == .idle { runtime.trialToggle() }
            else { runtime.stop() }
        } label: {
            Image(systemName: recordSymbol)
                .font(.system(size: model.phase == .idle ? 28 : 23, weight: .medium))
                .accessibilityHidden(true)
        }
        .buttonStyle(InkRecordButtonStyle(palette: palette, phase: model.phase))
        .disabled(model.phase == .starting || model.phase == .finishing)
        .accessibilityLabel(recordTitle)
        .help(recordTitle)
    }

    private var recordSymbol: String {
        switch model.phase {
        case .idle: "mic.fill"
        case .listening: "stop.fill"
        case .starting, .finishing: model.phase.symbol
        }
    }

    private var recordTitle: String {
        switch model.phase {
        case .idle: "开始听写"
        case .starting, .finishing: model.phase.caption
        case .listening: "结束并定稿"
        }
    }

    private var editor: some View {
        let totalHeight = viewportHeight - 39 - (compact ? 22 : 28) - gap * 3 - 34 - waveHeight - 24
        return VStack(spacing: 0) {
            TrialEditor(runtime: runtime) { count in characterCount = count; copied = false }
                .frame(height: max(118, totalHeight - (hasResult ? 81 : 57)))
            if hasResult {
                Label(model.status, systemImage: model.status == "已输入" ? "checkmark.circle" : "info.circle")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(model.status == "已输入" ? palette.ink : palette.notice)
                    .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                    .padding(.horizontal, 23)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.updatesFrequently)
            }
            editorToolbar
        }
        .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 22))
        .shadow(color: palette.shadow.opacity(0.085), radius: 15, x: 0, y: 7)
    }

    private var editorToolbar: some View {
        HStack(spacing: 18) {
            Text("\(characterCount) 字").monospacedDigit().fontWeight(.medium)
            Spacer()
            Button {
                guard let view = runtime.trialView, !view.hasMarkedText(), !view.string.isEmpty else { return }
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(view.string, forType: .string)
            } label: {
                Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .disabled(!canEditDraft)
            .opacity(canEditDraft ? 1 : 0.66)
            Button {
                copied = false
                runtime.trialView?.clearDraft()
            } label: {
                Label("清空", systemImage: "trash")
            }
            .disabled(!canEditDraft)
            .opacity(canEditDraft ? 1 : 0.66)
        }
        .buttonStyle(.borderless)
        .font(.system(size: 13))
        .foregroundStyle(palette.secondary)
        .padding(.horizontal, 23)
        .frame(height: 57)
    }

    @ViewBuilder private var shortcutHints: some View {
        shortcutHint("按住说话", shortcut: model.preferences.hold)
        shortcutHint("连续听写", shortcut: model.preferences.toggle)
    }

    private func shortcutHint(_ title: String, shortcut: Hotkey) -> some View {
        Button { go(.setup) } label: {
            HStack(spacing: 6) {
                Text(title).font(.system(size: 12)).foregroundStyle(palette.secondary)
                Keycap(shortcut: shortcut, palette: palette)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("更改\(title)快捷键")
        .accessibilityLabel("\(title) \(shortcut.label)")
        .accessibilityHint("打开快捷键与权限")
    }
}

struct Keycap: View {
    let shortcut: Hotkey
    let palette: InkPalette

    private var keys: [String] {
        let mask = UInt32(controlKey | optionKey | shiftKey | cmdKey)
        let modifiers = (shortcut.modifiers & mask).nonzeroBitCount
        let label = shortcut.label
        return label.prefix(modifiers).map { String($0) } + [String(label.dropFirst(modifiers))]
    }

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(palette.text)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 22, minHeight: 22)
                    .background {
                        RoundedRectangle(cornerRadius: 5).fill(palette.keycap)
                            .shadow(color: palette.shadow.opacity(0.10), radius: 1, y: 1)
                    }
                    .fixedSize()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shortcut.label)
    }
}

@MainActor
struct TrialEditor: NSViewRepresentable {
    let runtime: VoiceRuntime
    let draftChanged: (Int) -> Void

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
        view.textContainer?.lineFragmentPadding = 0
        view.textContainerInset = NSSize(width: 23, height: 19)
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
        (scroll.documentView as? TrialTextView)?.draftChanged = draftChanged
    }
}

@MainActor
final class TrialTextView: NSTextView {
    var draftChanged: ((Int) -> Void)?

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty, !hasMarkedText() else { return }
        let origin = textContainerOrigin
        let point = NSPoint(x: origin.x + (textContainer?.lineFragmentPadding ?? 0), y: origin.y)
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let placeholder = dark
            ? NSColor(srgbRed: 0.67, green: 0.75, blue: 0.80, alpha: 1)
            : NSColor(srgbRed: 0.31, green: 0.41, blue: 0.47, alpha: 1)
        ("在这里输入，或开始听写…" as NSString).draw(at: point, withAttributes: [
            .font: NSFont.systemFont(ofSize: 17), .foregroundColor: placeholder
        ])
    }

    override func didChangeText() {
        super.didChangeText()
        needsDisplay = true
        draftChanged?(string.count)
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        needsDisplay = true
        draftChanged?(self.string.count)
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
    let palette: InkPalette
    let phase: DictationSession.Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var fill: LinearGradient {
        let colors: [Color]
        switch phase {
        case .idle: colors = [inkColor(hovered ? 0x12b7ae : 0x11a6a0), inkColor(0x006662)]
        case .listening: colors = [inkColor(0x24968a), inkColor(0x05494c)]
        case .starting, .finishing: colors = [inkColor(0x428a89), inkColor(0x25585f)]
        }
        return LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.white)
            .frame(width: 70, height: 70)
            .background {
                Circle().fill(fill)
                    .overlay {
                        Circle().strokeBorder(
                            LinearGradient(colors: [.white.opacity(0.48), .clear, .black.opacity(0.18)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    }
                    .shadow(color: inkColor(0x073330).opacity(0.22), radius: 7, y: 4)
            }
            .frame(width: 86, height: 86)
            .background {
                Color.clear.modifier(GlassSurface(palette: palette, color: palette.ring))
            }
            .contentShape(Circle())
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.93 : 1)
            .onHover { hovered = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: hovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: phase)
    }
}
