import AppKit
import ShimoCore

@main
struct ShimoVoice {
    @MainActor
    static func main() {
        let args = CommandLine.arguments.dropFirst()
        do {
            switch args.first {
            case "--self-test":
                try SelfCheck.run()
                try UILocalCheck.run()
            case "--render-settings":
                try UILocalCheck.renderSettings(args.dropFirst())
            case "--render-hud":
                try UILocalCheck.renderHUD(args.dropFirst())
            case "--check-access":
                SelfCheck.access()
            case "--assert-closed":
                let bundle = Bundle.main.bundleURL.resolvingSymlinksInPath().standardizedFileURL
                let running = NSRunningApplication.runningApplications(withBundleIdentifier: applicationID)
                if running.contains(where: {
                    $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                        && $0.bundleURL?.resolvingSymlinksInPath().standardizedFileURL == bundle
                }) {
                    throw VoiceError("请从菜单栏退出声墨，再重试。")
                }
            case "--source-status":
                print(InputSource.status())
            case "--assert-installable":
                try InputSource.assertInstallable()
            case "--register":
                switch try InputSource.register(Bundle.main.bundleURL) {
                case .registered:
                    print(InputSource.status())
                case .pending(let result):
                    print("\(InputSource.status())（注册返回 \(result)）")
                    exit(3)
                }
            case "--disable":
                try InputSource.disable()
                print(InputSource.status())
            default:
                let app = NSApplication.shared
                app.setActivationPolicy(.accessory)
                let runtime = VoiceRuntime()
                VoiceRuntime.current = runtime
                app.delegate = runtime
                app.run()
                VoiceRuntime.current = nil
            }
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            exit(EXIT_FAILURE)
        }
    }
}
