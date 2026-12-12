import AppKit
import AVFoundation
import ShimoCore
import Speech
import SwiftUI

private enum SettingsPage: String, CaseIterable, Identifiable {
    case setup, recognition, words, trial, statistics
    var id: Self { self }
    var title: String {
        switch self {
        case .setup: "使用与快捷键"
        case .recognition: "识别引擎"
        case .words: "词表与替换"
        case .trial: "输入试用"
        case .statistics: "用量与延迟"
        }
    }
    var symbol: String {
        switch self {
        case .setup: "keyboard"
        case .recognition: "waveform"
        case .words: "text.book.closed"
        case .trial: "text.cursor"
        case .statistics: "chart.bar.xaxis"
        }
    }
}

@MainActor
struct SettingsView: View {
    @ObservedObject var model: VoiceAppModel
    let runtime: VoiceRuntime
    @State private var page = SettingsPage.setup
    @State private var key = ""
    @State private var keyStatus = ""
    @State private var permissionStatus = ""
    @State private var projectsExpanded = false
    @State private var confirmKeyDeletion = false
    @State private var confirmListDeletion = false
    @State private var usagePeriod = UsagePeriod.today

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 9) {
                    Image(systemName: "waveform")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("声墨").font(.system(size: 19, weight: .semibold))
                        Text("ShimoVoice").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(.bottom, 16)
                ForEach(SettingsPage.allCases) { item in
                    Button {
                        if page == .trial { runtime.cancel() }
                        if page == .recognition, item != .recognition { clearKeyDraft() }
                        page = item
                    } label: {
                        Label(item.title, systemImage: item.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8).padding(.horizontal, 9)
                            .background(page == item ? Color.accentColor.opacity(0.13) : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .foregroundStyle(page == item ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                HStack(alignment: .top, spacing: 7) {
                    Circle().fill(model.phase == .listening ? Color.red : Color.accentColor)
                        .frame(width: 6, height: 6).padding(.top, 4)
                    Text(model.status).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(15)
            .frame(width: 178)
            .background(.regularMaterial)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(page.title).font(.system(size: 26, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    switch page {
                    case .setup: setup
                    case .recognition: recognition
                    case .words: wordPreferences
                    case .trial: trial
                    case .statistics: statistics
                    }
                }
                .frame(maxWidth: 790, alignment: .leading)
                .padding(25)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 700, minHeight: 540)
        .onChange(of: model.preferences.provider) { _ in clearKeyDraft() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow, runtime.isSettingsWindow(window) { clearKeyDraft() }
        }
    }

    private var setup: some View {
        Group {
            card("输入源") {
                Text(model.sourceStatus)
                caption("首次使用，在「键盘 → 文本输入 → 编辑 → ＋」的「简体中文」中添加声墨。显示「待命」时可直接用快捷键听写，结束后会切回原输入法。")
                HStack {
                    Button("打开键盘设置") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?InputSources")!)
                    }.buttonStyle(.borderedProminent)
                    Button("刷新状态") { runtime.refreshSource() }
                }
            }
            card("操作") {
                shortcutRow("按住说话", mode: .hold, shortcut: model.preferences.hold)
                Divider()
                shortcutRow("连续听写", mode: .toggle, shortcut: model.preferences.toggle)
                caption("按住说话键，松开即可定稿。连续听写键按第一次开始，按第二次定稿。Esc 取消。")
                caption("每次连续听写最长为 Apple 本机 55 秒、云端 120 秒。达到时限时停止录音并定稿。")
                if !model.shortcutStatus.isEmpty { caption(model.shortcutStatus) }
                Button("恢复默认快捷键") { runtime.resetShortcuts() }.buttonStyle(.link)
            }
            card("权限") {
                caption("开始听写前请授权麦克风。使用 Apple 本机识别时，还需要语音识别权限。")
                HStack {
                    Button("授权麦克风") { requestMicrophone() }
                    Button("授权语音识别") { requestSpeech() }
                }
                if !permissionStatus.isEmpty { caption(permissionStatus) }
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
            card("当前引擎") {
                Picker("识别引擎", selection: $model.preferences.provider) {
                    ForEach(Provider.allCases) { provider in Text(provider.label).tag(provider) }
                }
                if provider == .apple {
                    Picker("语言", selection: $model.preferences.appleLanguage) {
                        ForEach(AppleLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    caption("在 Mac 上识别。中文和英语可以分别选择，是否可用取决于设备与系统语言资源。")
                } else {
                    caption("选用此引擎后，每次听写的音频与启用词表提示会发送给该服务，可能按量计费。应用只保留本机汇总用量。")
                }
            }
            if provider != .apple {
                card("云服务配置") {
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
                            caption("可在项目词表中填写已在百炼创建的 Fun-ASR vocabulary_id。启用的本机词表会作为领域词汇上下文。")
                        }
                    }
                    Divider()
                    field("API Key") {
                        SecureField("API Key", text: $key, prompt: Text("输入新密钥"))
                    }
                    if !isDoubao { caption("千问与 Fun-ASR 共用此密钥。请使用所选地域和业务空间的密钥。") }
                    Link(isDoubao ? "管理豆包 API Key" : "管理百炼北京 API Key", destination: management)
                    HStack {
                        Button("保存至钥匙串") { updateKey(provider, removing: false) }.disabled(key.isEmpty)
                        Button("删除已存密钥") { confirmKeyDeletion = true }
                            .alert("删除\(isDoubao ? "豆包" : "百炼")的 API Key？", isPresented: $confirmKeyDeletion) {
                                Button("取消", role: .cancel) {}
                                Button("删除密钥", role: .destructive) { updateKey(provider, removing: true) }
                            } message: {
                                Text(isDoubao ? "再次使用豆包听写时需要重新保存密钥。"
                                     : "千问和 Fun-ASR 共用此密钥。删除后，两种引擎都需要重新保存密钥。")
                            }
                    }
                    if !keyStatus.isEmpty { caption(keyStatus) }
                }
            }
        }
    }

    private var wordPreferences: some View {
        let vocabulary = model.preferences.vocabulary
        return Group {
            card("常用词") {
                caption("每行一个人名、术语或短语。选中的项目词优先，随后加入常用词。")
                caption("合并去重后最多使用 \(Vocabulary.maxWords) 项。每项最多 \(Vocabulary.maxWordLength) 个字符，含控制字符的词条会被跳过。")
                if vocabulary.invalid > 0 || vocabulary.overLimit > 0 {
                    Label("已跳过 \(vocabulary.invalid) 个无效词条和 \(vocabulary.overLimit) 个超额词条。",
                          systemImage: "exclamationmark.circle")
                        .font(.callout).foregroundStyle(.orange)
                }
                editor($model.preferences.words, label: "常用词", height: 92)
            }
            card("项目词表") {
                Picker("当前项目", selection: $model.preferences.activeList) {
                    Text("仅使用常用词").tag(UUID?.none)
                    ForEach(model.preferences.lists) { Text($0.name.isEmpty ? "未命名项目" : $0.name).tag(Optional($0.id)) }
                }
                if let index = model.preferences.lists.firstIndex(where: { $0.id == model.preferences.activeList }) {
                    DisclosureGroup("编辑当前项目", isExpanded: $projectsExpanded) {
                        VStack(alignment: .leading, spacing: 9) {
                            field("词表名称") {
                                TextField("词表名称", text: $model.preferences.lists[index].name)
                            }
                            field("Fun-ASR vocabulary_id") {
                                TextField("Fun-ASR vocabulary_id", text: $model.preferences.lists[index].funVocabularyID)
                            }
                            editor($model.preferences.lists[index].words, label: "项目词汇", height: 92)
                        }.padding(.top, 8)
                    }
                }
                HStack {
                    Button("新建项目词表") {
                        let list = WordList(name: "项目 \(model.preferences.lists.count + 1)")
                        var preferences = model.preferences
                        preferences.lists.append(list)
                        preferences.activeList = list.id
                        model.preferences = preferences
                        projectsExpanded = true
                    }
                    Button("取消项目选择") { model.preferences.activeList = nil }
                        .disabled(model.preferences.activeList == nil)
                    Button("删除所选词表") { confirmListDeletion = true }
                        .disabled(model.preferences.selectedList == nil)
                        .alert("删除所选项目词表？", isPresented: $confirmListDeletion,
                               presenting: model.preferences.selectedList) { list in
                            Button("取消", role: .cancel) {}
                            Button("删除词表", role: .destructive) {
                                var preferences = model.preferences
                                preferences.lists.removeAll { $0.id == list.id }
                                if preferences.activeList == list.id { preferences.activeList = nil }
                                model.preferences = preferences
                            }
                        } message: { list in
                            Text("将删除「\(list.name.isEmpty ? "未命名项目" : list.name)」的词汇和配置。")
                        }
                }
            }
            card("精确替换") {
                caption("每行写一条规则，例如「声莫 => 声墨」。匹配区分大小写，较长的匹配优先，替换结果不会再套用其他规则。")
                editor($model.preferences.rules, label: "精确替换规则", height: 84)
            }
        }
    }

    private var trial: some View {
        card("试用输入框") {
            let preferences = model.preferences
            let listName = preferences.selectedList.map { $0.name.isEmpty ? "未命名项目" : $0.name }
            LabeledContent("识别引擎", value: preferences.provider.label)
            LabeledContent("当前词表", value: listName.map { "\($0)与常用词" } ?? "仅常用词")
            LabeledContent("按住说话", value: preferences.hold.label)
            LabeledContent("连续听写", value: preferences.toggle.label)
            caption("点进输入框后按快捷键，或用下方按钮。单次最多 \(preferences.provider.maximumListenSeconds) 秒，Esc 取消。")
            TrialEditor(runtime: runtime)
                .frame(minHeight: 200)
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color.secondary.opacity(0.3)))
                .accessibilityLabel("声墨试用输入框")
            HStack {
                Button(model.phase == .idle ? "开始听写" : "结束并定稿") {
                    if model.phase == .idle { runtime.trialToggle() }
                    else { runtime.stop() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.phase == .finishing)
                Button("取消") { runtime.cancel() }.disabled(model.phase == .idle)
            }
        }
    }

    private var statistics: some View {
        Group {
            card("上一次听写") {
                if let latest = model.usage.latest {
                    Text(latest.provider.label).font(.system(size: 13, weight: .semibold))
                    caption("采集 \(seconds(latest.capturedSeconds))   ·   发送 \(seconds(latest.sentSeconds))")
                    caption("首字 \(latency(latest.firstLatency))   ·   收尾 \(latency(latest.tailLatency))")
                    if latest.provider == .qwen { caption(tokenLine(latest.tokens)) }
                    LabeledContent("参考费用", value: estimate(latest.estimatedCNY))
                } else {
                    caption("暂无听写明细")
                }
            }
            card("按引擎汇总") {
                Picker("统计时段", selection: $usagePeriod) {
                    ForEach(UsagePeriod.allCases) { period in
                        Text(period.label).tag(period)
                    }
                }
                .pickerStyle(.segmented)
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Provider.allCases) { provider in
                            let stats = model.usage.summary(for: provider, in: usagePeriod, at: context.date)
                            if provider != .apple { Divider() }
                            usageRow(provider, stats: stats)
                        }
                    }
                }
                caption("从开始听写计首字，从停止录音计收尾。发送时长按成功发送的原始 PCM 计算。升级前的数据只计入累计采集、次数和平均延迟。")
                caption("费用为粗估，未扣除免费额度和资源包。账单以服务商控制台为准。")
            }
        }
    }

    private func usageRow(_ provider: Provider, stats: UsageSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(provider.label).font(.system(size: 13, weight: .semibold))
            caption("\(stats.committed) 次定稿 / \(stats.attempts) 次听写")
            caption("采集 \(seconds(stats.capturedSeconds))   ·   已记录发送 \(seconds(stats.sentSeconds ?? (provider == .apple ? 0 : nil)))")
            caption("平均首字 \(latency(stats.averageFirstLatency))   ·   平均收尾 \(latency(stats.averageTailLatency))")
            if provider == .qwen {
                caption(tokenLine(stats.tokens))
                if stats.attempts > 0 { caption("完整 Token 回执 \(stats.tokenReceiptCount) / \(stats.attempts) 次") }
            }
            let label = stats.pricedAttempts < stats.attempts ? "参考费用（可估部分）" : "参考费用"
            LabeledContent(label, value: estimate(stats.estimatedCNY))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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

    private func card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.16)))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
            content().labelsHidden()
        }
    }

    private func shortcutRow(_ title: String, mode: VoiceAppModel.Mode, shortcut: Hotkey) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(shortcut.label).monospaced().foregroundStyle(.secondary)
            Button("更改快捷键") { runtime.captureShortcut(for: mode) }
                .accessibilityLabel("录制\(title)快捷键")
        }
    }

    private func editor(_ value: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: value).font(.system(.body, design: .monospaced))
            .frame(minHeight: height)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
            .accessibilityLabel(label)
    }

    private func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            Task { @MainActor in
                permissionStatus = await AVCaptureDevice.requestAccess(for: .audio)
                    ? "已允许麦克风。" : "未允许麦克风。可在系统设置中修改。"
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
        keyStatus = ""
        confirmKeyDeletion = false
    }

    private func updateKey(_ provider: Provider, removing: Bool) {
        do {
            if removing { try Secrets.remove(provider) }
            else { try Secrets.write(provider, key: key) }
            key = ""
            keyStatus = removing ? "已删除密钥。" : "已保存至钥匙串。"
        } catch {
            keyStatus = error.localizedDescription
        }
    }
}

@MainActor
private struct TrialEditor: NSViewRepresentable {
    let runtime: VoiceRuntime

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.font = .systemFont(ofSize: 18)
        view.textContainerInset = NSSize(width: 11, height: 11)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isAutomaticTextCompletionEnabled = false
        runtime.trialView = view
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}
