import AppKit
import ShengmoCore
import SwiftUI

func inkColor(_ hex: Int) -> Color {
    Color(red: Double((hex >> 16) & 255) / 255,
          green: Double((hex >> 8) & 255) / 255,
          blue: Double(hex & 255) / 255)
}

struct InkPalette {
    let dark: Bool
    let increasedContrast: Bool

    func tone(_ light: Int, _ dark: Int) -> Color { inkColor(self.dark ? dark : light) }

    var text: Color { tone(0x152e37, 0xe8f4f8) }
    var ink: Color { tone(0x056b67, 0x8bead9) }
    var secondary: Color { increasedContrast ? text : tone(0x506877, 0xacbfcc) }
    var ready: Color { tone(0x138863, 0x55d8ab) }
    var notice: Color { tone(0x825224, 0xffcd9c) }
    var edge: Color { text.opacity(increasedContrast ? 0.68 : 0.13) }
    var shadow: Color { tone(0x143045, 0x010814) }
    var control: Color { tone(0xf6fbfe, 0x2c3b4d) }
    var selection: Color { tone(0xfdffff, 0x334e5c) }
    var keycap: Color { tone(0xf9ffff, 0x2c4450) }
    var ring: Color { tone(0xecfafa, 0x243d46) }

    var editorFill: LinearGradient {
        LinearGradient(colors: [tone(0xfeffff, 0x1e303a), tone(0xf7fafc, 0x192533)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var sidebarFill: LinearGradient {
        LinearGradient(colors: [tone(0xe9f8f7, 0x243c43), tone(0xc6e5e4, 0x183039), tone(0xaed9de, 0x182b3c)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var windowFill: some View {
        ZStack {
            LinearGradient(colors: [tone(0xe3f1f4, 0x122429), tone(0xf2f6fa, 0x1c2934), tone(0xe3edf8, 0x111e30)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [tone(0xacdfd8, 0x225959), .clear],
                           center: .bottomLeading, startRadius: 5, endRadius: 570)
            RadialGradient(colors: [tone(0xc2d4ec, 0x173b5f), .clear],
                           center: .topTrailing, startRadius: 0, endRadius: 440)
        }
        .accessibilityHidden(true)
    }
}

struct DesktopMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct GlassSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var solid
    let palette: InkPalette
    var selected = false
    var color: Color?

    @ViewBuilder func body(content: Content) -> some View {
        if solid || palette.increasedContrast {
            finish(content)
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26, *) {
                content.glassEffect(.regular.tint(fill.opacity(palette.dark ? 0.57 : 0.53)), in: .capsule)
            } else {
                finish(content.background(.regularMaterial, in: Capsule()))
            }
            #else
            finish(content.background(.regularMaterial, in: Capsule()))
            #endif
        }
    }

    private var fill: Color { color ?? (selected ? palette.selection : palette.control) }

    private func finish(_ content: some View) -> some View {
        content.background {
            Capsule().fill(fill)
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(palette.dark ? 0.16 : 0.85), .clear],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                }
                .shadow(color: palette.shadow.opacity(selected ? 0.10 : 0.06), radius: 5, y: 2)
        }
        .overlay {
            if palette.increasedContrast {
                Capsule().strokeBorder(palette.edge).allowsHitTesting(false)
            }
        }
    }
}

struct InkMark: View {
    var body: some View {
        Image(systemName: "waveform")
            .font(.system(size: 21, weight: .medium))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 12).fill(
                    LinearGradient(colors: [inkColor(0x19a6a3), inkColor(0x143b58)],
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
    let dark: Bool
    var compact = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var amplitude: Double {
        switch phase {
        case .idle: 1
        case .starting, .finishing: reduceMotion ? 1 : 0.63
        case .listening: reduceMotion ? 1 : 0.62 + 0.60 * level
        }
    }

    var body: some View {
        WaveCanvas(dark: dark, compact: compact)
            .equatable()
            .scaleEffect(x: 1, y: amplitude, anchor: UnitPoint(x: 0.5, y: 0.51))
            .animation(reduceMotion || phase != .listening ? nil : .easeInOut(duration: 0.14), value: amplitude)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

private struct WaveCanvas: View, Equatable {
    let dark: Bool
    let compact: Bool

    private struct Stroke {
        let path: Path
        let intensity: Double
    }

    private struct Band {
        let colors: [Color]
        let strokes: [Stroke]
    }

    private static let fullBands = bands(lines: 26, samples: 220)
    private static let compactBands = bands(lines: 8, samples: 44)

    var body: some View {
        Canvas { context, size in
            let transform = CGAffineTransform(a: size.width, b: 0, c: 0, d: size.height,
                                              tx: 0, ty: size.height * 0.51)
            let end = CGPoint(x: size.width, y: 0)
            for band in compact ? Self.compactBands : Self.fullBands {
                let gradient = GraphicsContext.Shading.linearGradient(Gradient(colors: band.colors),
                                                                     startPoint: .zero, endPoint: end)
                for stroke in band.strokes {
                    context.opacity = (compact ? 0.62 : (dark ? 0.33 : 0.29)) * stroke.intensity
                    context.stroke(stroke.path.applying(transform), with: gradient, lineWidth: compact ? 0.75 : 0.9)
                }
            }
        }
    }

    private static func bands(lines: Int, samples: Int) -> [Band] {
        let colors = [[0x84bace, 0x198ab0, 0x51c7b9],
                      [0x46beaa, 0x2d8c9c, 0x4775b1],
                      [0x558cb0, 0x5fe6c6, 0x329a95]]
        let pi = Double.pi
        let xCoordinates = (0...samples).map { Double($0) / Double(samples) }
        let envelope = xCoordinates.map { x in
            pow(abs(sin(pi * x)), 1.12) * (0.4 + 0.6 * abs(sin(2 * pi * x)))
        }

        return colors.enumerated().map { band, hex in
            let strokes = (0..<lines).map { line in
                let t = Double(line) / Double(lines - 1)
                var path = Path()
                for (index, x) in xCoordinates.enumerated() {
                    let y: Double
                    switch band {
                    case 0:
                        y = sin((4.8 * x + 0.42 * t + 0.18) * pi) * 0.29
                            + cos((x * 9.0 - t * 0.34) * pi) * 0.065
                    case 1:
                        y = cos((5.8 * x - 0.2 * t + 0.18) * pi) * 0.295
                            + sin((x * 11 + t * 0.8) * pi) * 0.075
                    default:
                        y = cos((8.5 * x + t * 0.57 - 0.39) * pi) * 0.18
                            + sin((4.2 * x - t * 0.5) * pi) * 0.14
                    }
                    let point = CGPoint(x: x, y: (y + (t - 0.5) * 0.22) * envelope[index])
                    if index == 0 { path.move(to: point) }
                    else { path.addLine(to: point) }
                }
                return Stroke(path: path, intensity: 0.4 + 0.6 * sin(pi * t))
            }
            return Band(colors: hex.map(inkColor), strokes: strokes)
        }
    }
}
