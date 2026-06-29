import SwiftUI
import UniformTypeIdentifiers

/// 个人词典管理：待确认词审查 + 词典浏览/删除 + CSV/TXT 导入 + 手动添加。
struct DictionaryManagerView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var terms: [PersonalTerm] = []
    @State private var pending: [PendingTerm] = []
    @State private var searchText = ""
    @State private var showImporter = false
    @State private var showAddSheet = false
    @State private var importResult: String?
    @State private var selectedPending: Set<UUID> = []
    @State private var tab: Tab = .pending

    enum Tab: String, CaseIterable {
        case pending = "待确认"
        case dictionary = "词典"
    }

    private var filteredTerms: [PersonalTerm] {
        guard !searchText.isEmpty else { return terms }
        let q = searchText.lowercased()
        return terms.filter {
            $0.canonical.lowercased().contains(q)
            || ($0.pinyin?.lowercased().contains(q) ?? false)
            || $0.aliases.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Tab 切换
                Picker("视图", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { t in
                        Text(t == .pending && !pending.isEmpty ? "待确认 (\(pending.count))" : t.rawValue)
                            .tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.top, 8)

                if tab == .pending {
                    pendingSection
                } else {
                    dictionarySection
                }
            }
            .navigationTitle("个人词典")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            showAddSheet = true
                        } label: {
                            Label("手动添加", systemImage: "plus")
                        }
                        Button {
                            showImporter = true
                        } label: {
                            Label("导入词库", systemImage: "doc.badge.arrow.up")
                        }
                    } label: {
                        Image(systemName: "plus.circle")
                    }
                }
            }
            .sheet(isPresented: $showAddSheet) {
                AddTermSheet { canonical, pinyin in
                    PersonalDictionary.add(canonical: canonical, pinyin: pinyin, isManual: true)
                    reload()
                }
            }
            .fileImporter(
                isPresented: $showImporter,
                allowedContentTypes: [
                    UTType.commaSeparatedText,
                    UTType.plainText,
                    UTType(filenameExtension: "csv") ?? .plainText,
                    UTType(filenameExtension: "txt") ?? .plainText
                ],
                allowsMultipleSelection: false
            ) { result in
                handleImport(result)
            }
            .onAppear { reload() }
        }
    }

    // MARK: - Pending section (B方案核心)

    @ViewBuilder
    private var pendingSection: some View {
        if pending.isEmpty {
            VStack(spacing: 16) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 40))
                    .foregroundStyle(.green)
                Text("没有待确认的词")
                    .font(.headline)
                Text("当你用 说说 插入文本后，切到其他输入法修改了内容，再次激活 说说 键盘时会自动检测并显示在这里。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 32)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List {
                Section {
                    Button("全部选中") {
                        selectedPending = Set(pending.map(\.id))
                    }
                    .font(.caption)

                    ForEach(pending) { item in
                        HStack {
                            Image(systemName: selectedPending.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedPending.contains(item.id) ? .blue : .secondary)
                                .onTapGesture {
                                    toggleSelection(item.id)
                                }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 4) {
                                    Text(item.original)
                                        .foregroundStyle(.red)
                                        .strikethrough()
                                    Image(systemName: "arrow.right")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Text(item.corrected)
                                        .foregroundStyle(.green)
                                        .fontWeight(.medium)
                                }
                                if !item.context.isEmpty {
                                    Text(item.context)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                } header: {
                    Text("键盘检测到的修改")
                } footer: {
                    Text("选择后点\u{201c}确认入词典\u{201d}，这些词会作用于下次 AI 归纳。")
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 12) {
                    Button {
                        let selected = pending.filter { selectedPending.contains($0.id) }
                        if !selected.isEmpty {
                            PersonalDictionary.dismissPending(selected)
                            reload()
                        }
                    } label: {
                        Text("忽略选中")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedPending.isEmpty)

                    Button {
                        let selected = pending.filter { selectedPending.contains($0.id) }
                        if !selected.isEmpty {
                            PersonalDictionary.confirmPending(selected)
                            reload()
                        }
                    } label: {
                        Text("确认入词典")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(selectedPending.isEmpty)
                }
                .padding()
                .background(.bar)
            }
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedPending.contains(id) {
            selectedPending.remove(id)
        } else {
            selectedPending.insert(id)
        }
    }

    // MARK: - Dictionary section

    @ViewBuilder
    private var dictionarySection: some View {
        List {
            // 统计
            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("共 \(terms.count) 条")
                            .font(.headline)
                        let manualCount = terms.filter(\.isManual).count
                        if manualCount > 0 {
                            Text("手动/确认 \(manualCount) 条 · 导入 \(terms.count - manualCount) 条")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text("按需注入")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            // 词条列表
            Section {
                if filteredTerms.isEmpty {
                    Text(searchText.isEmpty ? "词典为空" : "没有匹配的词条")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(filteredTerms) { term in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(term.canonical)
                                    .fontWeight(term.isManual ? .medium : .regular)
                                HStack(spacing: 8) {
                                    if let pinyin = term.pinyin {
                                        Text(pinyin)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if !term.aliases.isEmpty {
                                        Text("别名: \(term.aliases.joined(separator: "、"))")
                                            .font(.caption2)
                                            .foregroundStyle(.tertiary)
                                            .lineLimit(1)
                                    }
                                }
                            }
                            Spacer()
                            if term.isManual {
                                Image(systemName: "hand.thumbsup.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.blue)
                            }
                        }
                    }
                    .onDelete { offsets in
                        PersonalDictionary.remove(at: offsets, from: filteredTerms)
                        reload()
                    }
                }
            } header: {
                if !searchText.isEmpty {
                    Text("搜索结果 (\(filteredTerms.count))")
                }
            } footer: {
                Text("左滑删除。只有在 ASR 文本中匹配到的词条才会注入 Prompt，词典越大覆盖越广，不影响性能。")
            }

            // 清空
            if !terms.isEmpty {
                Section {
                    Button("清空词典", role: .destructive) {
                        PersonalDictionary.save([])
                        reload()
                    }
                    Button("清空待确认队列", role: .destructive) {
                        PersonalDictionary.clearPending()
                        reload()
                    }
                }
            }
        }
        .searchable(text: $searchText, prompt: "搜索词语或拼音")
    }

    // MARK: - Import

    private func handleImport(_ result: Result<[URL], Error>) {
        do {
            guard let url = try result.get().first else { return }
            let added = try PersonalDictionary.importFrom(url: url)
            importResult = "成功导入 \(added) 条新词条"
            reload()
        } catch {
            importResult = "导入失败：\(error.localizedDescription)"
        }
    }

    private func reload() {
        terms = PersonalDictionary.terms
        pending = PersonalDictionary.pendingTerms
        selectedPending = selectedPending.filter { id in pending.contains(where: { $0.id == id }) }
    }
}

// MARK: - Manual add sheet

struct AddTermSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var canonical = ""
    @State private var pinyin = ""
    var onSave: (String, String?) -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("正确写法") {
                    TextField("如：郭睿祺", text: $canonical)
                        .textInputAutocapitalization(.never)
                }
                Section {
                    TextField("如：guo rui qi（可选）", text: $pinyin)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("拼音（可选）")
                } footer: {
                    Text("填写拼音有助于 AI 更准确地还原同音错字。")
                }
            }
            .navigationTitle("添加词条")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        let trimmed = canonical.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        let py = pinyin.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(trimmed, py.isEmpty ? nil : py)
                        dismiss()
                    }
                    .disabled(canonical.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}

#Preview {
    DictionaryManagerView()
}
