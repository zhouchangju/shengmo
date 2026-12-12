import AppKit
import ShimoCore
import SwiftUI

struct InkPalette {
    let dark: Bool
    let increasedContrast: Bool
    var ink: Color { dark ? Color(red: 0.57, green: 0.94, blue: 0.85) : Color(red: 0.02, green: 0.36, blue: 0.33) }
    var secondary: Color {
        if increasedContrast { return .primary }
        return dark ? Color(red: 0.72, green: 0.82, blue: 0.81) : Color(red: 0.29, green: 0.37, blue: 0.38)
    }
    var paper: Color { dark ? Color(red: 0.09, green: 0.13, blue: 0.15) : Color(red: 0.95, green: 0.97, blue: 0.96) }
    var editor: Color { dark ? Color(red: 0.10, green: 0.16, blue: 0.17) : Color(red: 0.99, green: 1, blue: 0.99) }
    var edge: Color { secondary.opacity(increasedContrast ? 0.75 : 0.24) }
}

struct DesktopMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct GlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    let tint: Color

    @ViewBuilder func body(content: Content) -> some View {
        if solid || contrast == .increased {
            content.background(InkPalette(dark: scheme == .dark, increasedContrast: true).editor, in: Capsule())
                .overlay(Capsule().strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.24)))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                content.glassEffect(.regular.tint(tint), in: .capsule)
            } else {
                fallback(content)
            }
            #else
            fallback(content)
            #endif
        }
    }

    private func fallback(_ content: Content) -> some View {
        content.background(.regularMaterial, in: Capsule())
            .background(tint, in: Capsule())
            .overlay(Capsule().strokeBorder(.primary.opacity(0.18)))
    }
}

struct InkMark: View {
    var body: some View {
        Canvas { context, size in
            let bars: [(Double, Double, Double, Double)] = [
                (0.225, 0.55, 0.135, 0.066), (0.355, 0.49, 0.275, 0.074),
                (0.49, 0.45, 0.472, 0.088), (0.625, 0.52, 0.324, 0.076),
                (0.755, 0.56, 0.145, 0.063)
            ]
            let unit = min(size.width, size.height)
            for (x, y, height, width) in bars {
                var stroke = Path()
                stroke.move(to: CGPoint(x: (x - 0.024) * unit, y: (y + height / 2) * unit))
                stroke.addQuadCurve(to: CGPoint(x: (x + 0.024) * unit, y: (y - height / 2) * unit),
                                    control: CGPoint(x: (x - 0.018) * unit, y: y * unit))
                context.stroke(stroke, with: .color(Color(red: 0.81, green: 0.99, blue: 0.91)),
                               style: StrokeStyle(lineWidth: width * unit, lineCap: .round))
            }
        }
        .background {
            RoundedRectangle(cornerRadius: 12).fill(
                LinearGradient(colors: [Color(red: 0.08, green: 0.45, blue: 0.40),
                                        Color(red: 0.04, green: 0.17, blue: 0.22)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            )
        }
        .accessibilityHidden(true)
    }
}

extension DictationSession.Phase {
    var caption: String {
        switch self {
        case .idle: "就绪"
        case .starting: "准备听写"
        case .listening: "正在听写"
        case .finishing: "正在定稿"
        }
    }

    var symbol: String {
        switch self {
        case .idle: "waveform"
        case .starting: "ellipsis.circle"
        case .listening: "mic.fill"
        case .finishing: "text.badge.checkmark"
        }
    }
}

extension Provider {
    var shortTitle: String {
        switch self {
        case .apple: "Apple 本机"
        case .qwen: "千问语音"
        case .fun: "Fun-ASR"
        case .doubao: "豆包语音 2.0"
        }
    }

    var engineDetail: String {
        switch self {
        case .apple: "在此 Mac 上识别"
        case .qwen: "阿里云 · 即时热词"
        case .fun: "阿里云 · 项目词汇"
        case .doubao: "火山引擎 · 双遍识别"
        }
    }

    var symbol: String {
        switch self {
        case .apple: "laptopcomputer"
        case .qwen: "waveform"
        case .fun: "text.magnifyingglass"
        case .doubao: "waveform.badge.mic"
        }
    }
}

struct InkWave: View {
    let phase: DictationSession.Phase
    let level: Double
    let ink: Color
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Canvas { context, size in
            let count = compact ? 13 : 49
            let center = Double(count - 1) / 2
            let step = size.width / CGFloat(count)
            for index in 0..<count {
                let distance = abs(Double(index) - center) / center
                let envelope = pow(max(0, 1 - distance * distance), 2)
                let texture = 0.36 + 0.64 * abs(cos(Double(index) * 0.74 + 1.4))
                let intensity: Double
                switch phase {
                case .idle: intensity = 0.68
                case .starting, .finishing: intensity = 0.24
                case .listening: intensity = reduceMotion ? 0.2 : level
                }
                let minimum: CGFloat = compact ? 2 : 3
                let height = minimum + (size.height - minimum) * envelope * texture * intensity
                let width = min(step * 0.52, compact ? 2.2 : 3.9)
                let x = (CGFloat(index) + 0.5) * step - width / 2
                let rect = CGRect(x: x, y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2),
                             with: .color(ink.opacity(0.32 + envelope * 0.60)))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: level)
        .accessibilityHidden(true)
    }
}
