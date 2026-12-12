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
    @State private var projectsExpanded = false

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
    }

    private var setup: some View {
        Group {
            card("输入源") {
                Text(model.sourceStatus.isEmpty ? InputSource.status() : model.sourceStatus)
                caption("运行安装脚本后，点击启用。辅助输入源可与当前键盘输入源并用。若安装的是键盘版，请从系统输入菜单切到声墨。")
                Button("启用声墨输入源") { runtime.enableSource() }
                    .buttonStyle(.borderedProminent)
            }
            card("操作") {
                shortcutRow("按住说话", mode: .hold, shortcut: model.preferences.hold)
                Divider()
                shortcutRow("连续听写", mode: .toggle, shortcut: model.preferences.toggle)
                caption("按住说话键，松开即可定稿。连续听写键按第一次开始，按第二次定稿。Esc 取消。")
                if !model.shortcutStatus.isEmpty { caption(model.shortcutStatus) }
                Button("恢复默认快捷键") { runtime.resetShortcuts() }.buttonStyle(.link)
            }
            card("权限") {
                caption("第一次听写会请求麦克风权限。Apple 本机模式也会请求语音识别权限。若选择了拒绝，可在系统设置的「隐私与安全性」调整。首次授权后请回到输入框重新开始。")
                HStack {
                    Button("打开麦克风设置") { privacyPane("Privacy_Microphone") }
                    Button("打开语音识别设置") { privacyPane("Privacy_SpeechRecognition") }
                }
            }
        }
    }

    private var recognition: some View {
        Group {
            card("当前引擎") {
                Picker("识别引擎", selection: $model.preferences.provider) {
                    ForEach(Provider.allCases) { provider in Text(provider.label).tag(provider) }
                }
                .onChange(of: model.preferences.provider) { _ in
                    key = ""
                    keyStatus = ""
                }
                if model.preferences.provider == .apple {
                    Picker("语言", selection: $model.preferences.appleLanguage) {
                        ForEach(AppleLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    caption("在 Mac 上识别。中文和英语可以分别选择，是否可用取决于设备与系统语言资源。")
                } else {
                    caption("选用此引擎后，每次听写的音频与启用词表提示会发送给该服务，可能按量计费。应用只保留本机汇总用量。")
                }
            }
            if model.preferences.provider != .apple {
                card("云服务配置") {
                    if model.preferences.provider == .doubao {
                        Picker("计费资源", selection: $model.preferences.doubaoResource) {
                            Text("小时版").tag(DoubaoResource.duration)
                            Text("并发版").tag(DoubaoResource.concurrent)
                        }
                        caption("使用豆包语音新版控制台的 API Key 和流式语音识别 2.0 对应资源。")
                    } else {
                        TextField("业务空间 ID", text: $model.preferences.workspace, prompt: Text("例如 llm-0123456789"))
                        Picker("地域", selection: $model.preferences.region) {
                            ForEach(AliRegion.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        if model.preferences.provider == .qwen {
                            Toggle("开启千问润色", isOn: $model.preferences.polish)
                            caption("润色会去除语气词，并可能改写表达。")
                        } else {
                            caption("可在项目词表中填写已在百炼创建的 Fun-ASR vocabulary_id。启用的本机词表会作为领域词汇上下文。")
                        }
                    }
                    Divider()
                    SecureField("API Key", text: $key, prompt: Text("输入新密钥"))
                    HStack {
                        Button("保存至钥匙串") { updateKey(removing: false) }.disabled(key.isEmpty)
                        Button("删除已存密钥") { updateKey(removing: true) }
                    }
                    if !keyStatus.isEmpty { caption(keyStatus) }
                }
            }
        }
    }

    private var wordPreferences: some View {
        Group {
            card("常用词") {
                caption("每行一个人名、术语或短语。选中的项目词优先，随后加入常用词。")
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
                            TextField("词表名称", text: $model.preferences.lists[index].name)
                            TextField("Fun-ASR vocabulary_id", text: $model.preferences.lists[index].funVocabularyID)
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
            caption("点进输入框后按快捷键，或使用下方按钮。试用使用当前引擎与词表，内容在关闭进程后清除。")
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
            card("本机汇总") {
                caption("从开始听写计首字延迟，从结束录音计定稿延迟。音频时长按本机采集计算，服务商账单以其控制台为准。")
                ForEach(Provider.allCases) { provider in
                    let stats = model.summaries[provider.rawValue] ?? Summary()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(provider.label).font(.system(size: 13, weight: .semibold))
                        caption("\(stats.committed) 次定稿 / \(stats.attempts) 次听写   ·   \(Int(stats.audioSeconds.rounded())) 秒音频")
                        caption("平均首字 \(stats.first)   ·   平均定稿 \(stats.tail)")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if provider != .doubao { Divider() }
                }
            }
        }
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

    private func shortcutRow(_ title: String, mode: VoiceAppModel.Mode, shortcut: Hotkey) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(shortcut.label).monospaced().foregroundStyle(.secondary)
            Button("录制") { runtime.captureShortcut(for: mode) }
                .accessibilityLabel("录制\(title)快捷键")
        }
    }

    private func editor(_ value: Binding<String>, label: String, height: CGFloat) -> some View {
        TextEditor(text: value).font(.system(.body, design: .monospaced))
            .frame(minHeight: height)
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.25)))
            .accessibilityLabel(label)
    }

    private func privacyPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func updateKey(removing: Bool) {
        do {
            if removing { try Secrets.remove(model.preferences.provider) }
            else { try Secrets.write(model.preferences.provider, key: key) }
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
