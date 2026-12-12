import AppKit
import AVFoundation
import ShimoCore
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
    @State private var showVocabulary = false
    @State private var replacementSample = ""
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
    @State private var keyStatus = ""
    @State private var permissionStatus = ""
    @State private var projectsExpanded = false
    @State private var confirmKeyDeletion = false
    @State private var confirmListDeletion = false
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

                if page != .trial {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 18) {
                            Text(page.title)
                                .font(.system(size: 27, weight: .semibold))
                                .tracking(-0.5)
                                .accessibilityAddTraits(.isHeader)
                            switch page {
                            case .setup: setup
                            case .recognition: recognition
                            case .words: wordPreferences
                            case .statistics: statistics
                            case .trial: EmptyView()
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
        .background(palette.windowFill)
        .ignoresSafeArea()
        .foregroundStyle(palette.text)
        .tint(palette.ink)
        .onChange(of: navigation.page) { navigationChanged($0) }
        .onChange(of: model.preferences.provider) { _ in clearKeyDraft() }
        .onChange(of: engineExpanded) { if !$0 { clearKeyDraft() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            if let window = notification.object as? NSWindow, runtime.isSettingsWindow(window) {
                clearKeyDraft()
                clearDictionaryPreview()
                permissionStatus = ""
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshPermissions()
        }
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
                Circle().fill(model.phase == .idle ? palette.ready : palette.ink)
                    .frame(width: 8, height: 8)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(page == .trial ? model.phase.caption : model.status)
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(2)
                        .help(model.status)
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
                    DesktopMaterial()
                    palette.sidebarFill.opacity(palette.dark ? 0.78 : 0.72)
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

    private func navigationChanged(_ destination: SettingsPage) {
        clearKeyDraft()
        if destination != .words { clearDictionaryPreview() }
    }

    private func clearDictionaryPreview() {
        showVocabulary = false
        replacementSample = ""
        confirmListDeletion = false
    }

    private var setup: some View {
        Group {
            section("听写快捷键") {
                shortcutRow("按住说话", mode: .hold, shortcut: model.preferences.hold)
                Divider()
                shortcutRow("连续听写", mode: .toggle, shortcut: model.preferences.toggle)
                caption("按住说话键，松开即可定稿。连续听写键按第一次开始，按第二次定稿。Esc 取消。")
                caption("当前引擎单次最长 \(model.preferences.provider.maximumListenSeconds) 秒。达到时限后自动定稿。")
                if !model.shortcutStatus.isEmpty { caption(model.shortcutStatus) }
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
            } else {
                caption("听写时，音频和启用词表提示会发送给所选服务，可能按量计费。")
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

    private var wordPreferences: some View {
        let vocabulary = model.preferences.vocabulary
        return Group {
            section("常用词") {
                caption("每行一个词，最多 \(Vocabulary.maxWordLength) 字。项目词优先。")
                editor($model.preferences.words, label: "常用词", height: 125)
                DisclosureGroup("查看生效词汇 · \(vocabulary.words.count) / \(Vocabulary.maxWords)", isExpanded: $showVocabulary) {
                    caption(vocabulary.words.isEmpty ? "暂未添加词汇" : vocabulary.words.joined(separator: "  ·  "))
                        .textSelection(.enabled).padding(.top, 8)
                }
                if vocabulary.invalid > 0 || vocabulary.overLimit > 0 {
                    Label("已跳过 \(vocabulary.invalid) 个无效词条和 \(vocabulary.overLimit) 个超额词条。",
                          systemImage: "exclamationmark.circle").font(.callout)
                }
            }
            Divider()
            section("项目词表") {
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
            Divider()
            section("精确替换") {
                caption("每行一条规则，例如「声莫 => 声墨」。区分大小写，长规则优先，替换只执行一次。")
                editor($model.preferences.rules, label: "精确替换规则", height: 84)
                let invalid = invalidRuleLines(model.preferences.rules)
                if !invalid.isEmpty {
                    Label("未生效的规则行：\(invalid.map(String.init).joined(separator: "、"))",
                          systemImage: "exclamationmark.circle").font(.callout)
                }
                TextField("输入一段文字预览替换", text: $replacementSample)
                if !replacementSample.isEmpty {
                    LabeledContent("预览结果") {
                        Text(Replacements(model.preferences.rules).apply(replacementSample))
                            .textSelection(.enabled)
                    }
                }
            }
        }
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
                .frame(maxWidth: 260)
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
        HStack {
            Text(title)
            Spacer()
            Keycap(shortcut: shortcut, palette: palette)
            Button("更改快捷键") { runtime.captureShortcut(for: mode) }
                .accessibilityLabel("录制\(title)快捷键")
        }
    }

    private func editor(_ value: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: value).font(.body)
            .scrollContentBackground(.hidden)
            .padding(10)
            .frame(height: height)
            .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: palette.shadow.opacity(0.07), radius: 7, y: 3)
            .accessibilityLabel(label)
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

    private func invalidRuleLines(_ rules: String) -> [Int] {
        rules.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).enumerated()
            .compactMap { index, line in
                guard !line.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                if let separator = line.range(of: "=>"),
                   !line[..<separator.lowerBound].trimmingCharacters(in: .whitespaces).isEmpty { return nil }
                return index + 1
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
final class SettingsNavigation: ObservableObject {
    @Published var page: SettingsPage
    init(page: SettingsPage = .trial) { self.page = page }
}
