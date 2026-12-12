import AppKit
import ShimoCore
import SwiftUI

@MainActor
struct DictationHUD: View {
    @ObservedObject var model: VoiceAppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let palette = InkPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
        HStack(spacing: 11) {
            if model.phase == .listening {
                InkWave(phase: model.phase, level: model.audioLevel, ink: palette.ink, compact: true)
                    .frame(width: 40, height: 24)
            } else if reduceMotion {
                Image(systemName: model.phase.symbol)
                    .frame(width: 40)
            } else {
                ProgressView().controlSize(.small).frame(width: 40)
            }
            Text(model.phase.caption)
                .font(.system(size: 12, weight: .semibold))
                .fixedSize()
            Spacer(minLength: 3)
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(duration)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .accessibilityLabel("持续时间 \(duration)")
            }
        }
        .padding(.horizontal, 13)
        .frame(width: 182, height: 38)
        .modifier(GlassSurface(tint: palette.ink.opacity(0.14)))
        .padding(6)
        .accessibilityElement(children: .combine)
    }

    private var duration: String {
        let seconds = Int(max(0, model.voiceDuration))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static func makePanel(model: VoiceAppModel) -> NSPanel {
        let panel = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 194, height: 50),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: DictationHUD(model: model))
        return panel
    }
}

private final class HUDPanel: NSPanel {
    override var canBecomeMain: Bool { false }
    override var canBecomeKey: Bool { false }
}
