import AppKit
import AVFoundation
import ShengmoCore
import Speech
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case trial, words, recognition, setup, statistics
    var id: Self { self }
    var title: String {
        switch self {
        case .setup: "快捷键与权限"
        case .recognition: "识别引擎"
        case .words: "个人词典"
        case .trial: "听写"
        case .statistics: "用量统计"
        }
    }
    var symbol: String {
        switch self {
        case .setup: "keyboard"
        case .recognition: "slider.horizontal.3"
        case .words: "text.book.closed"
        case .trial: "waveform"
        case .statistics: "chart.bar"
        }
    }
}

@MainActor
struct SettingsView: View {
    @ObservedObject var model: VoiceAppModel
    let runtime: VoiceRuntime
    @ObservedObject private var navigation: SettingsNavigation
    @State private var engineExpanded = false
    @State private var dictionaryWindowGeneration = 0
    @State private var hudEnabled: Bool
    @State private var microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var speechAccess = SFSpeechRecognizer.authorizationStatus()
    @State private var hoveredPage: SettingsPage?
    @State private var hoveredEngine: Provider?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var colorScheme

    init(model: VoiceAppModel, runtime: VoiceRuntime, initialPage: SettingsPage = .trial,
         navigation: SettingsNavigation? = nil) {
        self.model = model
        self.runtime = runtime
        self.navigation = navigation ?? SettingsNavigation(page: initialPage)
        _hudEnabled = State(initialValue: runtime.showsDictationHUD)
    }

    private var page: SettingsPage { navigation.page }
    private var palette: InkPalette { InkPalette(dark: colorScheme == .dark, increasedContrast: contrast == .increased) }
    @State private var key = ""
    @State private var permissionStatus = ""
    @State private var confirmKeyDeletion = false
    @State private var deletionService: CredentialService?
    @State private var usagePeriod = UsagePeriod.today

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            ZStack {
                GeometryReader { viewport in
                    ScrollView {
                        TrialPage(model: model, runtime: runtime, palette: palette,
                                  viewportHeight: viewport.size.height, go: navigate)
                            .frame(maxWidth: 900)
                            .padding(.leading, 30)
                            .padding(.trailing, 32)
                            .frame(maxWidth: .infinity)
                    }
                }
                .opacity(page == .trial ? 1 : 0)
                .allowsHitTesting(page == .trial)
                .disabled(page != .trial)
                .accessibilityHidden(page != .trial)

                if page == .words {
                    DictionaryPage(model: model, palette: palette)
                        .id(dictionaryWindowGeneration)
                } else if page != .trial {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(page.title)
                                .font(.system(size: 27, weight: .semibold))
                                .tracking(-0.5)
                                .accessibilityAddTraits(.isHeader)
                            switch page {
                            case .setup: setup
                            case .recognition: recognition
                            case .statistics: statistics
                            case .trial, .words: EmptyView()
                            }
                        }
                        .frame(maxWidth: 790, alignment: .leading)
                        .padding(.leading, 30)
                        .padding(.trailing, 32)
                        .padding(.top, 39)
                        .padding(.bottom, 28)
                        .frame(maxWidth: .infinity)
                    }
                    .id(page)
                }
            }
        }
        .background {
            if reduceTransparency || palette.increasedContrast {
                palette.windowFill
            } else {
                DesktopMaterial().allowsHitTesting(false)
                palette.windowFill.opacity(palette.dark ? 0.78 : 0.68)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(palette.text)
        .tint(palette.ink)
        .onChange(of: navigation.page) { _ in clearKeyDraft() }
        .onChange(of: model.preferences.provider) { _ in clearKeyDraft() }
        .onChange(of: engineExpanded) { if !$0 { clearKeyDraft() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow, runtime.isSettingsWindow(window) {
                clearKeyDraft()
                dictionaryWindowGeneration += 1
                permissionStatus = ""
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
    }

    private var permissionNotice: String? {
        guard model.phase == .idle else { return nil }
        if microphoneAccess != .authorized { return "需允许麦克风" }
        if model.preferences.provider == .apple && speechAccess != .authorized { return "需允许语音识别" }
        if model.credentialBusy { return "等待钥匙串" }
        if model.needsCredential { return "云端密钥未解锁" }
        return nil
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                InkMark().frame(width: 39, height: 39)
                Text("声墨").font(.system(size: 22, weight: .semibold))
            }
            .padding(.leading, 10)
            .padding(.bottom, 21)

            ForEach(SettingsPage.allCases) { item in
                Button { navigate(item) } label: {
                    HStack(spacing: 11) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 15, weight: .medium))
                            .frame(width: 19)
                        Text(item.title).font(.system(size: 14, weight: page == item ? .semibold : .medium))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                    .contentShape(Capsule())
                    .background {
                        if page == item {
                            Color.clear.modifier(GlassSurface(palette: palette, selected: true))
                        } else if hoveredPage == item {
                            Capsule().fill(palette.selection.opacity(palette.dark ? 0.52 : 0.58))
                        }
                    }
                    .foregroundStyle(page == item ? palette.ink : palette.text)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == item ? .isSelected : [])
                .onHover { inside in hoveredPage = inside ? item : nil }
            }
            Spacer(minLength: 12)
            HStack(alignment: .top, spacing: 9) {
                Circle().fill(permissionNotice != nil ? palette.notice : model.phase == .idle ? palette.ready : palette.ink)
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(permissionNotice ?? (page == .trial ? model.phase.caption : model.status))
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .help(permissionNotice ?? model.status)
                    Text(model.preferences.provider.shortTitle).font(.system(size: 12))
                        .foregroundStyle(palette.text.opacity(0.85)).lineLimit(1)
                }
            }
            .accessibilityElement(children: .combine)
            .padding(.horizontal, 14)
        }
        .padding(.leading, 22)
        .padding(.trailing, 12)
        .padding(.top, 52)
        .padding(.bottom, 20)
        .frame(width: 200)
        .background {
            ZStack {
                if reduceTransparency || contrast == .increased {
                    palette.sidebarFill
                } else {
                    Rectangle().fill(.thinMaterial)
                    palette.sidebarFill.opacity(palette.dark ? 0.76 : 0.64)
                }
                RoundedRectangle(cornerRadius: 21)
                    .strokeBorder(LinearGradient(colors: [.clear, .white.opacity(palette.dark ? 0.10 : 0.50), .clear],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .clipShape(RoundedRectangle(cornerRadius: 21))
            .padding(.top, 32)
            .padding(.leading, 10)
            .allowsHitTesting(false)
        }
        .padding(.bottom, 10)
    }

    private func navigate(_ destination: SettingsPage) {
        guard page != destination else { return }
        runtime.leaveSettingsPage(page)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) { navigation.page = destination }
    }

    private var setup: some View {
        Group {
            section("听写快捷键") {
                shortcutRow("按住说话", mode: .hold, shortcut: model.preferences.hold)
                Divider()
                shortcutRow("连续听写", mode: .toggle, shortcut: model.preferences.toggle)
                caption("按住说话键，松开即可定稿。连续听写键按第一次开始，按第二次定稿。Esc 取消。")
                caption("当前引擎单次最长 \(model.preferences.provider.maximumListenSeconds) 秒。达到时限后自动定稿。")
                if model.shortcutCapture == nil, !model.shortcutStatus.isEmpty {
                    shortcutFeedback
                }
                Button("恢复默认快捷键") { runtime.resetShortcuts() }.buttonStyle(.link)
            }
            Divider()
            section("权限") {
                permissionRow("麦克风", symbol: "mic", status: microphoneLabel,
                              enabled: microphoneAccess == .authorized, request: requestMicrophone)
                permissionRow("语音识别", symbol: "waveform", status: speechLabel,
                              enabled: speechAccess == .authorized, request: requestSpeech)
                if !permissionStatus.isEmpty { caption(permissionStatus) }
            }
            Divider()
            section("跨应用听写") {
                Label(model.sourceStatus.isEmpty ? "输入源状态尚未刷新" : model.sourceStatus, systemImage: "keyboard")
                    .font(.callout.weight(.medium))
                caption("在「键盘 → 文本输入 → 编辑」的简体中文输入法中添加声墨。显示「待命」时，可以从当前键盘启动听写。")
                HStack {
                    Button("打开键盘设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?InputSources")!)
                    }.buttonStyle(.bordered)
                    Button("刷新状态") { runtime.refreshSource(); refreshPermissions() }
                }
                Toggle("外部听写时显示浮窗", isOn: $hudEnabled)
                    .onChange(of: hudEnabled) { runtime.setDictationHUD($0) }
            }
        }
    }

    private var recognition: some View {
        let provider = model.preferences.provider
        let isDoubao = provider == .doubao
        let management = URL(string: isDoubao
            ? "https://console.volcengine.com/speech/new/setting/apikeys"
            : "https://bailian.console.aliyun.com/cn-beijing/model/settings/api-key")!
        return Group {
            VStack(alignment: .leading, spacing: 13) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 9) {
                    ForEach(Provider.allCases) { option in
                        engineChoice(option, selected: provider == option)
                    }
                }
                caption(model.phase == .idle ? "切换从下一次听写生效。" : "本次听写结束后可切换引擎。")
            }
            Divider()
            if provider == .apple {
                section("识别语言") {
                    Picker("语言", selection: $model.preferences.appleLanguage) {
                        ForEach(AppleLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    .labelsHidden()
                    .accessibilityLabel("识别语言")
                    caption("所选语言需支持此 Mac 上的本机识别。使用前请在「快捷键与权限」授权语音识别。")
                }
            } else if let service = CredentialService(provider) {
                section("云端密钥") {
                    HStack(spacing: 10) {
                        Button("授权使用已存密钥") { runtime.updateCredential(.unlock, for: service) }
                            .buttonStyle(.bordered)
                            .disabled(model.credentialBusy || model.phase != .idle || !model.needsCredential)
                        caption(model.credentialStatus(for: service))
                    }
                    caption("请用日常输入法授权。在系统提示中选择「始终允许」后，声墨会在启动和唤醒时尝试自动解锁。失败时请在此重新授权。")
                }
                Divider()
                Toggle("向云端发送词典", isOn: Binding(
                    get: { model.preferences.sendDictionaryToCloud },
                    set: { model.setCloudDictionarySharing($0) }
                ))
                .disabled(model.phase != .idle)
                caption("三个云引擎共用此开关。开启后会发送常用词和项目词，Fun-ASR 还会收到已配置的词表 ID。关闭后仍会发送听写音频，可能按量计费。")
                DisclosureGroup("服务配置与密钥", isExpanded: $engineExpanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        if isDoubao {
                            Picker("计费资源", selection: $model.preferences.doubaoResource) {
                                Text("小时版").tag(DoubaoResource.duration)
                                Text("并发版").tag(DoubaoResource.concurrent)
                            }
                            caption("请使用豆包语音控制台的 API Key，开通流式语音识别 2.0。声墨边说边显示，句末再识别一次，技术词可在定稿时修正。")
                        } else {
                            Picker("地域", selection: $model.preferences.region) {
                                ForEach(AliRegion.allCases, id: \.self) { Text($0.label).tag($0) }
                            }
                            field("业务空间 ID") {
                                TextField("业务空间 ID", text: $model.preferences.workspace, prompt: Text("例如 llm-0123456789"))
                            }
                            caption("北京默认空间可留空或填写 default。专属空间和新加坡地域请填写业务空间 ID。")
                            if provider == .qwen {
                                Toggle("开启千问润色", isOn: $model.preferences.polish)
                                caption("润色会去除语气词，并可能改写表达。")
                            } else {
                                caption("开启词典发送后，Fun-ASR 会接收领域词汇和当前项目配置的 vocabulary_id。")
                            }
                        }
                        Divider()
                        field("API Key") {
                            SecureField("API Key", text: $key, prompt: Text("输入新密钥"))
                        }
                        if !isDoubao { caption("千问与 Fun-ASR 共用此密钥。请使用所选地域和业务空间的密钥。") }
                        Link(isDoubao ? "管理豆包 API Key" : "管理百炼北京 API Key", destination: management)
                        HStack {
                            Button("保存至钥匙串") {
                                if runtime.updateCredential(.save(key), for: service) { key = "" }
                            }.disabled(key.isEmpty)
                            Button("删除已存密钥") {
                                deletionService = service
                                confirmKeyDeletion = true
                            }
                            .alert("删除已存 API Key？", isPresented: $confirmKeyDeletion, presenting: deletionService) { service in
                                Button("取消", role: .cancel) {}
                                Button("删除密钥", role: .destructive) { runtime.updateCredential(.remove, for: service) }
                            } message: { service in
                                Text(service == .volcengine ? "删除豆包密钥后，需要重新保存密钥才能听写。"
                                     : "千问和 Fun-ASR 共用此密钥。删除后，两种引擎都需要重新保存密钥。")
                            }
                        }
                        .disabled(model.credentialBusy || model.phase != .idle)
                    }
                    .padding(.top, 12)
                }
                .font(.system(size: 14, weight: .medium))
            }
        }
    }

    private func engineChoice(_ option: Provider, selected: Bool) -> some View {
        Button {
            guard !selected, model.phase == .idle else { return }
            clearKeyDraft()
            model.selectProvider(option)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: option.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(palette.ink)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 4) {
                    Text(option.shortTitle).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(option.engineDetail).font(.system(size: 12)).foregroundStyle(palette.secondary).lineLimit(1)
                }
                Spacer(minLength: 2)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13))
                    .foregroundStyle(selected ? palette.ink : palette.secondary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 66)
            .background {
                RoundedRectangle(cornerRadius: 14)
                    .fill(palette.editorFill)
                    .overlay {
                        if selected || hoveredEngine == option {
                            RoundedRectangle(cornerRadius: 14)
                                .fill(palette.ink.opacity(selected ? 0.11 : 0.06))
                        }
                    }
                    .shadow(color: palette.shadow.opacity(selected ? 0.09 : 0.05), radius: 6, y: 3)
            }
            .overlay {
                if selected || palette.increasedContrast {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(palette.ink.opacity(palette.increasedContrast ? 0.8 : 0.34))
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(model.phase != .idle)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in hoveredEngine = inside ? option : nil }
    }

    private var statistics: some View {
        Group {
            section("按引擎汇总") {
                Picker("统计时段", selection: $usagePeriod) {
                    ForEach(UsagePeriod.allCases) { period in
                        Text(period.label).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TimelineView(.everyMinute) { context in
                    Grid(alignment: .leading, horizontalSpacing: 19, verticalSpacing: 14) {
                        GridRow {
                            Text("识别引擎").frame(maxWidth: .infinity, alignment: .leading)
                            Text("定稿 / 听写").gridColumnAlignment(.trailing)
                            Text("采集时长").gridColumnAlignment(.trailing)
                            Text("平均首字").gridColumnAlignment(.trailing)
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(palette.secondary)
                        Divider()
                        ForEach(Provider.allCases) { engine in
                            let stats = model.usage.summary(for: engine, in: usagePeriod, at: context.date)
                            GridRow {
                                Label(engine.shortTitle, systemImage: engine.symbol)
                                    .font(.system(size: 13, weight: .medium))
                                    .lineLimit(1)
                                Text("\(stats.committed) / \(stats.attempts)")
                                Text(seconds(stats.capturedSeconds))
                                Text(latency(stats.averageFirstLatency))
                            }
                            .font(.callout.monospacedDigit())
                        }
                    }
                    .padding(17)
                    .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 15))
                    .shadow(color: palette.shadow.opacity(0.07), radius: 8, y: 4)
                }
                DisclosureGroup("查看发送时长、收尾延迟与费用") {
                    TimelineView(.everyMinute) { context in
                        VStack(alignment: .leading, spacing: 15) {
                            ForEach(Provider.allCases) { engine in
                                usageDetail(engine, stats: model.usage.summary(for: engine, in: usagePeriod, at: context.date))
                            }
                        }
                        .padding(.top, 10)
                    }
                }
                caption("费用以服务商账单为准。升级前的数据只计入累计次数、采集时长和平均延迟。")
            }
            Divider()
            section("上一次听写") {
                if let latest = model.usage.latest {
                    Label(latest.provider.shortTitle, systemImage: latest.provider.symbol)
                        .font(.callout.weight(.semibold))
                    LabeledContent("采集 / 发送", value: "\(seconds(latest.capturedSeconds)) / \(seconds(latest.sentSeconds))")
                    LabeledContent("首字 / 收尾", value: "\(latency(latest.firstLatency)) / \(latency(latest.tailLatency))")
                    if latest.provider == .qwen { caption(tokenLine(latest.tokens)) }
                    LabeledContent("参考费用", value: estimate(latest.estimatedCNY))
                } else {
                    Label("暂无听写明细", systemImage: "clock").font(.callout).foregroundStyle(palette.secondary)
                }
            }
            .monospacedDigit()
        }
    }

    private func usageDetail(_ provider: Provider, stats: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(provider.shortTitle).font(.callout.weight(.semibold))
            LabeledContent("已记录发送", value: seconds(stats.sentSeconds ?? (provider == .apple ? 0 : nil)))
            LabeledContent("平均收尾", value: latency(stats.averageTailLatency))
            if provider == .qwen {
                caption(tokenLine(stats.tokens))
                if stats.attempts > 0 { caption("完整 Token 回执 \(stats.tokenReceiptCount) / \(stats.attempts) 次") }
            }
            let label = stats.pricedAttempts < stats.attempts ? "参考费用（可估部分）" : "参考费用"
            LabeledContent(label, value: estimate(stats.estimatedCNY))
        }
        .font(.callout.monospacedDigit())
    }

    private func seconds(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(0...3)))) 秒" } ?? "—"
    }

    private func latency(_ value: Double?) -> String {
        value.map { "\(($0 * 1_000).formatted(.number.precision(.fractionLength(0)))) ms" } ?? "—"
    }

    private func estimate(_ value: Double?) -> String {
        value.map { "\($0.formatted(.number.precision(.fractionLength(2...7)))) 元" } ?? "—"
    }

    private func tokenLine(_ tokens: QwenTokenUsage) -> String {
        let input = tokens.input?.formatted() ?? "未返回"
        let output = tokens.output?.formatted() ?? "未返回"
        return "输入 Token \(input)   ·   输出 Token \(output)"
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
            content().labelsHidden().textFieldStyle(.roundedBorder)
        }
    }

    private func shortcutRow(_ title: String, mode: VoiceAppModel.Mode, shortcut: Hotkey) -> some View {
        let capture = model.shortcutCapture.flatMap { $0.mode == mode ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(title)
                Spacer(minLength: 6)
                if let capture {
                    Keycap(keys: capture.preview, palette: palette)
                    Button("取消") { runtime.cancelShortcutCapture() }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .accessibilityLabel("取消录制\(title)快捷键")
                } else {
                    Button { runtime.captureShortcut(for: mode) } label: {
                        Keycap(shortcut: shortcut, palette: palette)
                            .padding(.horizontal, 4)
                            .frame(minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(title)快捷键 \(shortcut.label)")
                    .accessibilityHint("录制新快捷键")
                    Button("更改快捷键") { runtime.captureShortcut(for: mode) }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                        .accessibilityLabel("更改\(title)快捷键")
                }
            }
            .frame(minHeight: 36)
            if capture != nil {
                Text("正在录制\(title)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.ink)
                    .accessibilityAddTraits(.isHeader)
                shortcutFeedback
            }
        }
    }

    private var shortcutFeedback: some View {
        caption(model.shortcutStatus)
            .accessibilityAddTraits(.updatesFrequently)
    }

    private var microphoneLabel: String {
        switch microphoneAccess {
        case .authorized: "已允许"
        case .notDetermined: "待授权"
        case .denied: "未允许"
        case .restricted: "受系统限制"
        @unknown default: "状态未知"
        }
    }

    private var speechLabel: String {
        switch speechAccess {
        case .authorized: "已允许"
        case .notDetermined: model.preferences.provider == .apple ? "待授权" : "仅 Apple 本机需要"
        case .denied: "未允许"
        case .restricted: "受系统限制"
        @unknown default: "状态未知"
        }
    }

    private func refreshPermissions() {
        microphoneAccess = AVCaptureDevice.authorizationStatus(for: .audio)
        speechAccess = SFSpeechRecognizer.authorizationStatus()
    }

    private func permissionRow(_ title: String, symbol: String, status: String, enabled: Bool,
                               request: @escaping () -> Void) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol).foregroundStyle(palette.ink).frame(width: 18)
            Text(title).font(.callout)
            Spacer()
            Text(status)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(enabled ? palette.ink : palette.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(palette.control, in: Capsule())
            if enabled {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(palette.ink).accessibilityHidden(true)
            } else {
                Button(status == "待授权" || status == "仅 Apple 本机需要" ? "授权" : "系统设置", action: request)
                    .accessibilityLabel("管理\(title)权限")
            }
        }
    }

    private func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            Task { @MainActor in
                permissionStatus = await AVCaptureDevice.requestAccess(for: .audio)
                    ? "已允许麦克风。" : "未允许麦克风。可在系统设置中修改。"
                refreshPermissions()
            }
        case .authorized: permissionStatus = "已允许麦克风。"
        default: privacyPane("Privacy_Microphone")
        }
    }

    private func requestSpeech() {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .notDetermined:
            SFSpeechRecognizer.requestAuthorization { status in
                Task { @MainActor in
                    permissionStatus = status == .authorized
                        ? "已允许语音识别。" : "未允许语音识别。可在系统设置中修改。"
                    refreshPermissions()
                }
            }
        case .authorized: permissionStatus = "已允许语音识别。"
        default: privacyPane("Privacy_SpeechRecognition")
        }
    }

    private func privacyPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func clearKeyDraft() {
        key = ""
        confirmKeyDeletion = false
        deletionService = nil
    }
}


@MainActor
final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage
    init(page: SettingsPage = .trial) { self.page = page }
}
