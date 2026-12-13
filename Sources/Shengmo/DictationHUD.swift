import AppKit
import ShengmoCore
import SwiftUI

@MainActor
struct DictationHUD: View {
    @ObservedObject var model: VoiceAppModel
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let palette = InkPalette(dark: scheme == .dark, increasedContrast: contrast == .increased)
        HStack(spacing: 10) {
            if model.phase == .listening {
                InkWave(phase: model.phase, level: model.audioLevel, dark: palette.dark, compact: true)
                    .frame(width: 44, height: 24)
            } else if reduceMotion {
                Image(systemName: model.phase.symbol)
                    .frame(width: 44)
            } else {
                ProgressView().controlSize(.small).frame(width: 44)
            }
            Text(model.phase.caption)
                .font(.system(size: 13, weight: .semibold))
                .fixedSize()
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(duration)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(palette.secondary)
                    .lineLimit(1)
                    .frame(width: 40, alignment: .trailing)
                    .accessibilityLabel("持续时间 \(duration)")
            }
        }
        .padding(.horizontal, 13)
        .frame(width: 182, height: 38)
        .foregroundStyle(palette.text)
        .modifier(GlassSurface(palette: palette))
        .padding(6)
        .accessibilityElement(children: .combine)
    }

    private var duration: String {
        let seconds = Int(max(0, model.voiceDuration))
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    static func anchorOffset(in marked: NSRange) -> Int {
        guard marked.location >= 0, marked.location < NSNotFound, marked.length > 0,
              marked.length < NSNotFound - marked.location else { return 0 }
        return marked.length - 1
    }

    static func origin(avoiding caret: NSRect, on frame: NSRect, panel: NSRect, visible: Bool) -> NSPoint? {
        guard caret.width.isFinite, caret.height.isFinite, max(caret.width, caret.height) > 1,
              caret.midX.isFinite, caret.midY.isFinite else { return nil }
        let protected = caret.insetBy(dx: -20, dy: -20)
        if visible, frame.contains(panel), !panel.intersects(protected) { return panel.origin }
        let x = caret.midX > frame.midX ? frame.minX + 14 : frame.maxX - panel.width - 14
        let y = caret.midY > frame.midY ? frame.minY + 14 : frame.maxY - panel.height - 14
        let proposed = NSRect(origin: NSPoint(x: x, y: y), size: panel.size)
        guard frame.contains(proposed), !proposed.intersects(protected) else { return nil }
        return proposed.origin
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
