import SwiftUI

struct TranslationView: View {
    @EnvironmentObject private var assistant: AssistantStore

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "character.book.closed")
                Text(assistant.translationLookup.map { $0.isChinese ? "中 → 英" : "英 → 中" } ?? "中英词典")
                Text("离线").font(.caption2).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: Capsule())
                Spacer()
                if assistant.translationLookup?.isSuggestion == true {
                    Text("↑↓ 选择 · ↵ 补全").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 8)

            if assistant.translationLoading {
                message("正在查询本地词库…", symbol: "magnifyingglass")
            } else if let error = assistant.translationError {
                message(error, symbol: "exclamationmark.circle")
            } else if (assistant.translationQuery ?? "").isEmpty {
                message("输入英文单词、短语或中文词语", symbol: "text.cursor")
            } else if let lookup = assistant.translationLookup, !lookup.entries.isEmpty {
                if lookup.isSuggestion {
                    Text("未找到完全匹配，以下为词头补全建议")
                        .font(.caption).foregroundStyle(.secondary).padding(.horizontal, 18).padding(.bottom, 6)
                }
                if lookup.entries.count > 1 {
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(Array(lookup.entries.enumerated()), id: \.element.id) { index, entry in
                                    Button(entry.word) {
                                        assistant.selectedIndex = index
                                        if lookup.isSuggestion { assistant.confirmTranslationSuggestion(lookup) }
                                    }
                                        .buttonStyle(.plain).font(.system(size: 13, weight: .medium))
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(index == assistant.selectedIndex ? Color.primary.opacity(0.12) : .clear, in: Capsule())
                                        .id(entry.id)
                                }
                            }.padding(.horizontal, 14)
                        }
                        .onChange(of: assistant.selectedIndex) {
                            if let entry = lookup.entries[safe: assistant.selectedIndex] { proxy.scrollTo(entry.id) }
                        }
                    }.padding(.bottom, 6)
                }
                if let entry = lookup.entries[safe: assistant.selectedIndex] {
                    ScrollView {
                        entryContent(entry)
                            .padding(.horizontal, 18).padding(.bottom, 16)
                    }
                    .id(entry.id)
                }
            } else {
                message("本地词库未收录此表达。试试更短的词语或检查拼写。", symbol: "text.magnifyingglass")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func message(_ text: String, symbol: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 24)).foregroundStyle(.tertiary)
            Text(text).font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func entryContent(_ entry: DictionaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(entry.word).font(.system(size: 23, weight: .semibold)).textSelection(.enabled)
                Spacer()
                copyButton(entry.translation, title: "复制译文")
            }
            if entry.pronunciations.isEmpty {
                Text("暂无音标").font(.caption).foregroundStyle(.tertiary)
            } else {
                ForEach(entry.pronunciations) { pronunciation in
                    HStack(spacing: 8) {
                        if pronunciation.word != entry.word { Text(pronunciation.word) }
                        Text("/\(pronunciation.phonetic.trimmingCharacters(in: CharacterSet(charactersIn: "/[]")))/")
                    }.font(.system(size: 14)).foregroundStyle(.secondary).textSelection(.enabled)
                }
            }
            Text(entry.translation).font(.system(size: 15)).lineSpacing(4).textSelection(.enabled)
            if !entry.definition.isEmpty {
                DisclosureGroup("英文释义") {
                    Text(entry.definition).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.font(.caption)
            }
            Text("词条来源：\(entry.source)").font(.caption2).foregroundStyle(.tertiary)
            Divider().opacity(0.5)
            Text("双语例句 · 按词语匹配，未按义项筛选").font(.caption).foregroundStyle(.secondary)
            if entry.examples.isEmpty {
                Text("暂无双语例句").font(.caption).foregroundStyle(.tertiary)
            }
            ForEach(entry.examples) { example in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .top) {
                        Text(example.english).font(.system(size: 14)).textSelection(.enabled)
                        Spacer(minLength: 8)
                        copyButton(example.english + "\n" + example.chinese, title: "复制")
                    }
                    Text(example.chinese).font(.system(size: 13)).foregroundStyle(.secondary).textSelection(.enabled)
                    HStack(spacing: 8) {
                        Link("英：\(example.englishAuthor)", destination: URL(string: "https://tatoeba.org/en/sentences/show/\(example.englishID)")!)
                        Link("中：\(example.chineseAuthor)", destination: URL(string: "https://tatoeba.org/en/sentences/show/\(example.chineseID)")!)
                        Text("Tatoeba · CC BY 2.0 FR")
                    }.font(.system(size: 10)).foregroundStyle(.secondary)
                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func copyButton(_ value: String, title: String) -> some View {
        Button { assistant.copyTranslation(value) } label: {
            Label(assistant.copiedTranslation == value ? "已复制" : title,
                  systemImage: assistant.copiedTranslation == value ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 9).padding(.vertical, 5)
                .background(.primary.opacity(0.06), in: Capsule())
        }.buttonStyle(.plain)
    }
}
