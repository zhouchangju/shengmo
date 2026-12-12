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
            case "--register":
                try InputSource.register(Bundle.main.bundleURL)
                print(InputSource.status())
            case "--enable":
                print(try InputSource.enable())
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
