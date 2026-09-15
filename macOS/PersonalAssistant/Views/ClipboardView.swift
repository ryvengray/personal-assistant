import SwiftUI

struct ClipboardView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @ObservedObject var clipboard: ClipboardMonitor

    var body: some View {
        let entries = assistant.filteredClipboardEntries
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "clipboard")
                Text("剪贴板历史")
                Text(clipboard.persistenceEnabled ? "已保存" : "本次运行")
                    .font(.caption2).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: Capsule())
                if assistant.clipboardSearchQuery?.isEmpty == false {
                    Text("\(entries.count) / \(clipboard.entries.count)")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer()
                Text("↑↓ 选择 · ↵ 复制").font(.caption2).foregroundStyle(.tertiary)
            }
            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 8)

            if clipboard.entries.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 25)).foregroundStyle(.tertiary)
                    Text("尚未捕获文字或图片")
                    Text("复制内容后会自动出现在这里")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if entries.isEmpty {
                VStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").font(.system(size: 22)).foregroundStyle(.tertiary)
                    Text("没有匹配的剪贴板内容")
                    Text("英文搜索不区分大小写")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                                Button {
                                    assistant.selectedIndex = index
                                    assistant.copyClipboard(entry)
                                } label: {
                                    ClipboardRow(entry: entry, selected: index == assistant.selectedIndex,
                                                 copied: clipboard.copiedEntryID == entry.id)
                                }
                                .buttonStyle(.plain)
                                .id(entry.id)
                            }
                        }.padding(10)
                    }
                    .onChange(of: assistant.selectedIndex) {
                        if let entry = entries[safe: assistant.selectedIndex] { proxy.scrollTo(entry.id) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct ClipboardRow: View {
    let entry: ClipboardEntry
    let selected: Bool
    let copied: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            if let image = entry.content.image {
                Image(nsImage: image)
                    .resizable().scaledToFill().frame(width: 50, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "doc.text")
                    .font(.system(size: 18)).foregroundStyle(.secondary)
                    .frame(width: 50, height: 42)
            }
            VStack(alignment: .leading, spacing: 4) {
                if entry.isImage {
                    Text("图片").font(.system(size: 14, weight: .medium))
                    Text(imageMetadata).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(entry.preview).font(.system(size: 14)).lineLimit(3).multilineTextAlignment(.leading)
                    Text("\(entry.characterCount ?? 0) 个字符 · 完整内容将被复制")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.primary.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 15))
        .contentShape(RoundedRectangle(cornerRadius: 15))
    }

    private var imageMetadata: String {
        guard let image = entry.content.image else { return "图片" }
        return "\(Int(image.size.width)) × \(Int(image.size.height)) · 点击复制"
    }
}
