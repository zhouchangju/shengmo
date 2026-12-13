import ShengmoCore
import SwiftUI

@MainActor
struct DictionaryPage: View {
    private enum Section: String, CaseIterable {
        case common = "常用词"
        case projects = "项目词表"
        case replacements = "精确替换"
    }

    @ObservedObject var model: VoiceAppModel
    let palette: InkPalette
    @State private var section = Section.common
    @State private var showVocabulary = false
    @State private var showProjectSettings = false
    @State private var confirmListDeletion = false
    @State private var replacementSample = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("个人词典")
                    .font(.system(size: 27, weight: .semibold))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
                Picker("词典分段", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { section in
                        Text(section.rawValue).tag(section)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("词典分段")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 39)
            .padding(.bottom, 13)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch section {
                    case .common:
                        WordEditor(words: $model.preferences.words, kind: "常用词", palette: palette)
                    case .projects:
                        projects
                    case .replacements:
                        replacements
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 1)
                .padding(.vertical, 3)
            }
            .id(section)

            if section != .replacements { vocabularyFooter }
        }
        .frame(maxWidth: 790)
        .padding(.leading, 30)
        .padding(.trailing, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var projects: some View {
        let selected = model.preferences.selectedList
        return Group {
            HStack(spacing: 8) {
                Picker("当前项目", selection: $model.preferences.activeList) {
                    Text("仅使用常用词").tag(UUID?.none)
                    ForEach(model.preferences.lists) { list in
                        Text(projectName(list)).lineLimit(1).tag(Optional(list.id))
                    }
                }
                .accessibilityLabel("当前项目")
                .frame(maxWidth: .infinity, alignment: .leading)

                Button { addProject() } label: { Label("新建", systemImage: "plus") }
                    .accessibilityLabel("新建项目词表")

                Menu {
                    Button("取消项目选择") { model.preferences.activeList = nil }
                    Button("删除项目词表…", role: .destructive) { confirmListDeletion = true }
                } label: {
                    Label("操作", systemImage: "ellipsis.circle")
                }
                .fixedSize()
                .disabled(selected == nil)
                .help("项目操作")
                .accessibilityLabel("项目操作")
                .alert("删除所选项目词表？", isPresented: $confirmListDeletion, presenting: selected) { list in
                    Button("取消", role: .cancel) {}
                    Button("删除词表", role: .destructive) { deleteProject(list.id) }
                } message: { list in
                    Text("将删除「\(projectName(list))」的词汇和配置。")
                }
            }

            if let list = selected {
                DisclosureGroup("项目设置", isExpanded: $showProjectSettings) {
                    HStack(alignment: .top, spacing: 12) {
                        projectField("词表名称", projectField(list.id, \.name))
                        projectField("Fun-ASR vocabulary_id", projectField(list.id, \.funVocabularyID))
                    }
                    .padding(.top, 7)
                    note("使用 Fun-ASR 并开启「向云端发送词典」时，才会发送这个 ID。")
                }
                WordEditor(words: projectField(list.id, \.words), kind: "项目词", palette: palette)
                    .id(list.id)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.preferences.lists.isEmpty ? "还没有项目词表" : "未选择项目词表")
                        .font(.body.weight(.semibold))
                    note(model.preferences.lists.isEmpty
                         ? "新建词表，为特定项目添加词汇。启用后，项目词优先。"
                         : "当前仅使用常用词。在上方选择词表后，可以编辑项目词。")
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private func projectName(_ list: WordList) -> String { list.name.isEmpty ? "未命名项目" : list.name }

    private func projectField(_ label: String, _ value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            note(label)
                .accessibilityHidden(true)
            TextField(label, text: value).textFieldStyle(.roundedBorder)
                .accessibilityLabel(label)
        }
    }

    private func projectField(_ id: UUID, _ key: WritableKeyPath<WordList, String>) -> Binding<String> {
        Binding {
            model.preferences.lists.first(where: { $0.id == id })?[keyPath: key] ?? ""
        } set: { value in
            guard let index = model.preferences.lists.firstIndex(where: { $0.id == id }) else { return }
            model.preferences.lists[index][keyPath: key] = value
        }
    }

    private func addProject() {
        let list = WordList(name: "项目 \(model.preferences.lists.count + 1)")
        var preferences = model.preferences
        preferences.lists.append(list)
        preferences.activeList = list.id
        model.preferences = preferences
        showProjectSettings = true
    }

    private func deleteProject(_ id: UUID) {
        var preferences = model.preferences
        preferences.lists.removeAll { $0.id == id }
        if preferences.activeList == id { preferences.activeList = nil }
        model.preferences = preferences
    }

    private var vocabularyFooter: some View {
        let vocabulary = model.preferences.vocabulary
        let provider = model.preferences.provider
        let use = provider == .apple ? "Apple 本机识别会使用这些词"
            : model.preferences.sendDictionaryToCloud ? "云端词典发送已开启" : "云端词典发送已关闭"
        return VStack(alignment: .leading, spacing: 8) {
            Divider()
            HStack {
                note(use)
                Spacer(minLength: 8)
                Button {
                    showVocabulary.toggle()
                } label: {
                    Label("词汇预览 \(vocabulary.words.count) / \(Vocabulary.maxWords)", systemImage: "eye")
                        .font(.callout.monospacedDigit())
                }
                .help("预览合并去重后的词汇。项目词优先。")
                .accessibilityLabel("查看词汇预览，\(vocabulary.words.count) 项，上限 \(Vocabulary.maxWords) 项")
                .popover(isPresented: $showVocabulary, arrowEdge: .bottom) {
                    VStack(alignment: .leading, spacing: 9) {
                        Text("词汇预览").font(.headline).accessibilityAddTraits(.isHeader)
                        note("项目词优先。\(use)。")
                        if vocabulary.words.isEmpty {
                            note("暂未添加词汇")
                        } else {
                            let preview = Text(vocabulary.words.joined(separator: "  ·  "))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            ViewThatFits(in: .vertical) {
                                preview
                                ScrollView { preview }.frame(height: 160)
                            }
                            .frame(maxHeight: 160)
                        }
                    }
                    .padding(16)
                    .frame(width: 330)
                    .background(palette.editorFill)
                }
            }
            if vocabulary.invalid > 0 || vocabulary.overLimit > 0 {
                Label("已跳过 \(vocabulary.invalid) 个无效词条和 \(vocabulary.overLimit) 个超额词条。",
                      systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(palette.notice)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 17)
    }

    private var replacements: some View {
        let rules = model.preferences.rules
        let invalid = invalidRuleLines(rules)
        return Group {
            note("每行一条规则，例如「声莫 => 声墨」。区分大小写，长规则优先，替换只执行一次。")
            DictionaryTextEditor(text: $model.preferences.rules, label: "精确替换规则", palette: palette)
                .frame(height: 124)
            if !invalid.isEmpty {
                Label("未生效的规则行：\(invalid.map(String.init).joined(separator: "、"))",
                      systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(palette.notice)
            }
            Divider()
            TextField("输入一段文字预览替换", text: $replacementSample)
                .textFieldStyle(.roundedBorder)
            if !replacementSample.isEmpty {
                Text("预览结果").font(.headline).accessibilityAddTraits(.isHeader)
                Text(Replacements(rules).apply(replacementSample))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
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

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(palette.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

private struct WordEditor: View {
    @Binding var words: String
    let kind: String
    let palette: InkPalette

    @State private var query = ""
    @State private var input = ""
    @State private var error: WordEntries.AdditionError?
    @State private var showBatch = false
    @State private var draft = ""
    @State private var confirmDeletion = false
    @State private var deletion: PendingDeletion?
    @FocusState private var focus: Field?

    private enum Field { case search, add }

    private struct PendingDeletion {
        let entry: WordEntries.Entry
        let source: String
    }

    var body: some View {
        let entries = WordEntries(words).entries
        let search = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = search.isEmpty ? entries : entries.filter { $0.word.localizedCaseInsensitiveContains(search) }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(palette.secondary)
                        .accessibilityHidden(true)
                    TextField("查找\(kind)", text: $query)
                        .textFieldStyle(.plain)
                        .focused($focus, equals: .search)
                        .accessibilityLabel("查找\(kind)")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(palette.secondary)
                            .accessibilityLabel("清除查找")
                            .help("清除查找")
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 27)
                .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(focus == .search ? palette.ink : palette.edge)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                Button {
                    draft = words
                    showBatch = true
                } label: {
                    Label("批量编辑", systemImage: "square.and.pencil")
                }
                .fixedSize()
                .help("逐行编辑或粘贴多个词条")
            }

            HStack(spacing: 7) {
                TextField("添加\(kind)", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("添加\(kind)")
                    .focused($focus, equals: .add)
                    .onSubmit(addWord)
                    .onChange(of: input) { _ in error = nil }
                Button(action: addWord) {
                    Image(systemName: "plus").frame(minWidth: 15)
                }
                .accessibilityLabel("添加词条")
                .help("添加词条（回车）")
                .disabled(input.isEmpty)
            }

            if let error {
                Label(message(for: error), systemImage: "exclamationmark.circle")
                    .font(.callout)
                    .foregroundStyle(palette.notice)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Text(search.isEmpty ? "\(entries.count) 个词条" : "\(matches.count) / \(entries.count) 个词条")
                    .font(.callout.weight(.medium).monospacedDigit())
                Spacer()
                Text("每词最多 \(Vocabulary.maxWordLength) 字")
                    .font(.caption)
            }
            .foregroundStyle(palette.secondary)
            .padding(.top, 2)

            if matches.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(search.isEmpty ? "还没有\(kind)" : "没有匹配的词条")
                        .font(.body.weight(.semibold))
                    Text(search.isEmpty ? "在上方输入一个词，或用批量编辑粘贴多个词。" : "试试其他关键词，或清除查找。")
                        .font(.callout)
                        .foregroundStyle(palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 14))
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 152, maximum: 290), spacing: 8, alignment: .leading)],
                          alignment: .leading, spacing: 8) {
                    ForEach(matches) { entry in wordRow(entry) }
                }
            }
        }
        .sheet(isPresented: $showBatch) {
            VStack(alignment: .leading, spacing: 12) {
                Text("批量编辑\(kind)").font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Text("每行一个词，可以直接粘贴多行。词条按这里的顺序保存。")
                    .font(.callout).foregroundStyle(palette.secondary)
                DictionaryTextEditor(text: $draft, label: "批量编辑\(kind)", palette: palette)
                    .frame(height: 180)
                HStack {
                    Spacer()
                    Button("取消") { showBatch = false }.keyboardShortcut(.cancelAction)
                    Button("保存") {
                        if !draft.utf8.elementsEqual(words.utf8) { words = draft }
                        showBatch = false
                    }.keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
            .frame(width: 445)
            .background(palette.windowFill)
            .foregroundStyle(palette.text)
        }
        .alert("删除这个词条？", isPresented: $confirmDeletion, presenting: deletion) { item in
            Button("取消", role: .cancel) {}
            Button("删除词条", role: .destructive) {
                guard words.utf8.elementsEqual(item.source.utf8) else { return }
                words = WordEntries(item.source).deleting(line: item.entry.line)
            }
        } message: { item in
            Text("将删除第 \(item.entry.line) 行的「\(item.entry.word)」。")
        }
    }

    private func wordRow(_ entry: WordEntries.Entry) -> some View {
        HStack(spacing: 7) {
            Text(entry.word)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            if !entry.isValid {
                Image(systemName: "exclamationmark.circle")
                    .foregroundStyle(palette.notice)
                    .accessibilityLabel("无效词条")
                    .help("无效词条")
            }
            Button {
                deletion = PendingDeletion(entry: entry, source: words)
                confirmDeletion = true
            } label: {
                Image(systemName: "minus.circle").font(.system(size: 13))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(palette.secondary)
            .accessibilityLabel("删除词条 \(entry.word)，第 \(entry.line) 行")
            .help("删除词条")
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 9))
        .overlay {
            RoundedRectangle(cornerRadius: 9).strokeBorder(palette.edge)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private func addWord() {
        do {
            words = try WordEntries(words).adding(input)
            input = ""
            query = ""
            error = nil
        } catch let issue as WordEntries.AdditionError {
            error = issue
        } catch {
            return
        }
        focus = .add
    }

    private func message(for error: WordEntries.AdditionError) -> String {
        switch error {
        case .empty: "输入一个词条。"
        case .multipleLines: "一次添加一个词。请用批量编辑粘贴多行。"
        case .tooLong: "词条最多 \(Vocabulary.maxWordLength) 字。"
        case .controlCharacter: "词条不能包含控制字符。"
        case .duplicate: "这个词条已在当前词表中。"
        }
    }
}

private struct DictionaryTextEditor: View {
    @Binding var text: String
    let label: String
    let palette: InkPalette

    var body: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .padding(10)
            .background(palette.editorFill, in: RoundedRectangle(cornerRadius: 14))
            .accessibilityLabel(label)
    }
}
