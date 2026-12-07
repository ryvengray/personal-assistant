import SwiftUI

struct ScriptsView: View {
    @EnvironmentObject private var assistant: AssistantStore
    @ObservedObject var runner: ScriptRunner

    var body: some View {
        let matchedScripts = assistant.filteredScripts
        Group {
            if runner.hasLogSession {
                logConsoleSection
                    .padding(10)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    headerBar(matchedCount: matchedScripts.count)

                    if runner.scripts.isEmpty {
                        emptyScriptsView
                    } else {
                        scriptListSection(matchedScripts)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func headerBar(matchedCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "terminal")
                .foregroundStyle(Color(red: 0.44, green: 0.78, blue: 1.0))
            Text("本地脚本")
            Text("\(runner.scripts.count) 个")
                .font(.caption2)
                .padding(.horizontal, 6).padding(.vertical, 2.5)
                .background(.primary.opacity(0.06), in: Capsule())
            if assistant.scriptsSearchQuery?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false {
                Text("匹配 \(matchedCount)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            if !assistant.scriptArguments.isEmpty {
                Text("参数: \(ScriptArgumentParser.formatForDisplay(assistant.scriptArguments))")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(Color(red: 0.56, green: 0.84, blue: 1.0))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .padding(.horizontal, 7).padding(.vertical, 2.5)
                    .background(Color(red: 0.36, green: 0.74, blue: 1.0).opacity(0.14), in: Capsule())
            }
            Spacer()
            Button {
                assistant.pickScriptFiles()
            } label: {
                Label("选择脚本", systemImage: "plus")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.9))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            Text("↑↓ 选择 · ↵ 执行")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18).padding(.top, 13).padding(.bottom, 8)
    }

    private var emptyScriptsView: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(Color(red: 0.32, green: 0.72, blue: 1.0).opacity(0.12))
                    .frame(width: 54, height: 54)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 23))
                    .foregroundStyle(Color(red: 0.45, green: 0.80, blue: 1.0))
            }
            Text("尚未添加本地 Shell 脚本")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.primary.opacity(0.9))
            Text("通过选择本地文件添加脚本，之后输入文件名并按 ↵ 即可实时执行")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
            Button {
                assistant.pickScriptFiles()
            } label: {
                Label("选择本地脚本文件…", systemImage: "folder.badge.plus")
                    .font(.system(size: 13, weight: .medium))
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(Color(red: 0.28, green: 0.62, blue: 1.0).opacity(0.24), in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 0.45, green: 0.78, blue: 1.0).opacity(0.42), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func scriptListSection(_ matchedScripts: [LocalScript]) -> some View {
        if matchedScripts.isEmpty {
            let displayQuery = assistant.scriptMatchQuery.isEmpty
                ? (assistant.scriptsSearchQuery?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
                : assistant.scriptMatchQuery
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.tertiary)
                Text("没有匹配“\(displayQuery)”的脚本")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("添加脚本…") { assistant.pickScriptFiles() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Color(red: 0.46, green: 0.78, blue: 1.0))
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        } else {
            let hasArgs = !assistant.scriptArguments.isEmpty
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(Array(matchedScripts.enumerated()), id: \.element.id) { index, script in
                            Button {
                                assistant.selectedIndex = index
                                assistant.runScript(script)
                            } label: {
                                ScriptRow(
                                    script: script,
                                    selected: index == assistant.selectedIndex,
                                    isRunning: isScriptRunning(script),
                                    hasArguments: hasArgs,
                                    compact: false
                                )
                            }
                            .buttonStyle(.plain)
                            .id(script.id)
                            .contextMenu {
                                Button("执行脚本") { assistant.runScript(script) }
                                if !script.isBuiltIn {
                                    if script.fileExists {
                                        Button("在访达中显示") { runner.revealInFinder(script) }
                                    }
                                    Divider()
                                    Button("从列表移除", role: .destructive) { runner.removeScript(script) }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .onChange(of: assistant.selectedIndex) {
                    if let script = matchedScripts[safe: assistant.selectedIndex] {
                        proxy.scrollTo(script.id)
                    }
                }
            }
        }
    }

    private var logConsoleSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            logToolbar
            Divider().overlay(Color.white.opacity(0.08))
            logScrollView
            if !runner.detectedProcesses.isEmpty {
                Divider().overlay(Color.white.opacity(0.08))
                detectedProcessesBar
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.052, green: 0.058, blue: 0.076), in: RoundedRectangle(cornerRadius: 16))
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(consoleBorderColor, lineWidth: 1)
        )
    }

    private var detectedProcessesBar: some View {
        HStack(spacing: 8) {
            Label("进程号", systemImage: "number.square")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(runner.detectedProcesses) { proc in
                        let isCopied = runner.copiedPID == proc.pid
                        HStack(spacing: 0) {
                            Button {
                                runner.copyPID(proc.pid)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(isCopied ? "已复制 \(proc.pid)" : proc.pid)
                                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    if !isCopied, let name = proc.processName, !name.isEmpty {
                                        Text(name)
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                .foregroundStyle(isCopied ? Color(red: 0.39, green: 0.90, blue: 0.68) : Color(red: 0.56, green: 0.84, blue: 1.0))
                                .padding(.leading, 8)
                                .padding(.trailing, 7)
                                .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .help("点击复制进程号 \(proc.pid)")

                            Rectangle()
                                .fill(Color.white.opacity(0.10))
                                .frame(width: 1, height: 12)

                            Button {
                                runner.runKill(pid: proc.pid)
                            } label: {
                                Text("Kill")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.54))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 4)
                            }
                            .buttonStyle(.plain)
                            .help("结束进程 \(proc.pid)")
                        }
                        .background(
                            (isCopied ? Color(red: 0.28, green: 0.85, blue: 0.62).opacity(0.15) : Color.white.opacity(0.06)),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .stroke(
                                    isCopied ? Color(red: 0.36, green: 0.88, blue: 0.66).opacity(0.45) : Color.white.opacity(0.09),
                                    lineWidth: 1
                                )
                        )
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.white.opacity(0.025))
    }

    private var logToolbar: some View {
        HStack(spacing: 8) {
            Button {
                assistant.closeScriptOutput()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .semibold))
                    Text("列表")
                        .font(.system(size: 11, weight: .medium))
                    Text("Esc")
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                .foregroundStyle(.primary.opacity(0.86))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.white.opacity(0.07), in: Capsule())
            }
            .buttonStyle(.plain)
            .help("返回脚本列表 (Esc)")

            if let activeScript = runner.activeScript {
                Text(activeScript.displayTitle)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary.opacity(0.92))
                    .lineLimit(1)
                if !runner.activeArguments.isEmpty {
                    Text(ScriptArgumentParser.formatForDisplay(runner.activeArguments))
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            statusBadge
            Text("\(runner.logs.count) 行")
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary.opacity(0.8))
            Spacer()

            if runner.runState.isRunning {
                Button {
                    runner.stop()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.54))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(red: 1.0, green: 0.36, blue: 0.36).opacity(0.16), in: Capsule())
                }
                .buttonStyle(.plain)
            } else if let activeScript = runner.activeScript {
                Button {
                    runner.run(activeScript, arguments: runner.activeArguments)
                } label: {
                    Label("重跑", systemImage: "arrow.clockwise")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color(red: 0.50, green: 0.80, blue: 1.0))
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color(red: 0.36, green: 0.72, blue: 1.0).opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                runner.copyLogs()
            } label: {
                Label(runner.copiedLogs ? "已复制" : "复制", systemImage: runner.copiedLogs ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(runner.copiedLogs ? Color(red: 0.39, green: 0.90, blue: 0.68) : .secondary)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.white.opacity(0.06), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(runner.logs.isEmpty && runner.pendingLine == nil)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color.white.opacity(0.025))
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch runner.runState {
        case .idle:
            EmptyView()
        case .running(_, _, let startedAt):
            TimelineView(.periodic(from: startedAt, by: 0.1)) { context in
                let elapsed = max(0, context.date.timeIntervalSince(startedAt))
                HStack(spacing: 5) {
                    Circle()
                        .fill(Color(red: 0.36, green: 0.78, blue: 1.0))
                        .frame(width: 7, height: 7)
                    Text("运行中 · \(ScriptRunner.formatDuration(elapsed))")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color(red: 0.56, green: 0.84, blue: 1.0))
                }
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Color(red: 0.32, green: 0.72, blue: 1.0).opacity(0.14), in: Capsule())
            }
        case .finished(_, _, let exitCode, let duration, let wasStopped):
            let color: Color = wasStopped
                ? Color(red: 0.98, green: 0.78, blue: 0.42)
                : (exitCode == 0 ? Color(red: 0.36, green: 0.88, blue: 0.66) : Color(red: 1.0, green: 0.48, blue: 0.48))
            let label: String = wasStopped
                ? "已停止 · \(ScriptRunner.formatDuration(duration))"
                : (exitCode == 0 ? "成功 · \(ScriptRunner.formatDuration(duration))" : "失败 (\(exitCode)) · \(ScriptRunner.formatDuration(duration))")
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 7, height: 7)
                Text(label)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(color)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
        }
    }

    private var consoleBorderColor: Color {
        switch runner.runState {
        case .running:
            return Color(red: 0.36, green: 0.76, blue: 1.0).opacity(0.32)
        case .finished(_, _, let code, _, let stopped):
            if stopped { return Color(red: 0.98, green: 0.78, blue: 0.42).opacity(0.28) }
            return code == 0
                ? Color(red: 0.36, green: 0.88, blue: 0.66).opacity(0.26)
                : Color(red: 1.0, green: 0.46, blue: 0.46).opacity(0.32)
        case .idle:
            return Color.white.opacity(0.09)
        }
    }

    private var logScrollView: some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical]) {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(runner.logs) { line in
                        ScriptLogRow(line: line)
                    }
                    if let pending = runner.pendingLine {
                        ScriptLogRow(line: pending, isPending: true)
                    }
                    Color.clear
                        .frame(height: 1)
                        .id("log-bottom")
                }
                .padding(.vertical, 8)
                .padding(.horizontal, 8)
            }
            .onChange(of: runner.logs.count) {
                proxy.scrollTo("log-bottom", anchor: .bottom)
            }
            .onChange(of: runner.pendingLine?.id) {
                proxy.scrollTo("log-bottom", anchor: .bottom)
            }
        }
    }

    private func isScriptRunning(_ script: LocalScript) -> Bool {
        if case .running(let runningID, _, _) = runner.runState {
            return runningID == script.id
        }
        return false
    }
}

private struct ScriptRow: View {
    let script: LocalScript
    let selected: Bool
    let isRunning: Bool
    let hasArguments: Bool
    let compact: Bool

    var body: some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(badgeBackground)
                    .frame(width: compact ? 26 : 30, height: compact ? 26 : 30)
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(Color(red: 0.46, green: 0.82, blue: 1.0))
                } else {
                    Image(systemName: script.fileExists ? "terminal" : "exclamationmark.triangle")
                        .font(.system(size: compact ? 12 : 13, weight: .semibold))
                        .foregroundStyle(badgeForeground)
                }
            }

            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(script.displayTitle)
                        .font(.system(size: compact ? 13 : 14, weight: .medium))
                        .foregroundStyle(script.fileExists ? .primary : .secondary)
                        .lineLimit(1)
                    if script.isBuiltIn {
                        Text("内置")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.48, green: 0.84, blue: 0.94))
                            .padding(.horizontal, 5.5).padding(.vertical, 1.5)
                            .background(Color(red: 0.34, green: 0.78, blue: 0.90).opacity(0.15), in: Capsule())
                    }
                    if !script.fileExists {
                        Text("文件不存在")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.42))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    } else if isRunning {
                        Text("运行中")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Color(red: 0.48, green: 0.82, blue: 1.0))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(Color(red: 0.36, green: 0.76, blue: 1.0).opacity(0.16), in: Capsule())
                    }
                }
                Text(script.displaySubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(script.isBuiltIn ? .tail : .middle)
            }

            Spacer(minLength: 8)

            if selected {
                Text(hasArguments ? "↵ 带参执行" : "↵ 执行")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color(red: 0.56, green: 0.84, blue: 1.0))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(Color(red: 0.36, green: 0.74, blue: 1.0).opacity(0.14), in: Capsule())
            } else if let exitCode = script.lastExitCode {
                Circle()
                    .fill(exitCode == 0 ? Color(red: 0.36, green: 0.88, blue: 0.66) : Color(red: 1.0, green: 0.46, blue: 0.46))
                    .frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, compact ? 6 : 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(selected ? Color.primary.opacity(0.09) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
    }

    private var badgeBackground: Color {
        if !script.fileExists { return Color.orange.opacity(0.16) }
        if isRunning { return Color(red: 0.32, green: 0.74, blue: 1.0).opacity(0.18) }
        if let exitCode = script.lastExitCode {
            return exitCode == 0
                ? Color(red: 0.30, green: 0.84, blue: 0.62).opacity(0.14)
                : Color(red: 1.0, green: 0.42, blue: 0.42).opacity(0.14)
        }
        return Color.white.opacity(0.07)
    }

    private var badgeForeground: Color {
        if !script.fileExists { return Color(red: 1.0, green: 0.66, blue: 0.38) }
        if let exitCode = script.lastExitCode {
            return exitCode == 0
                ? Color(red: 0.39, green: 0.90, blue: 0.68)
                : Color(red: 1.0, green: 0.52, blue: 0.52)
        }
        return Color(red: 0.55, green: 0.80, blue: 1.0)
    }
}

private struct ScriptLogRow: View {
    let line: ScriptLogLine
    var isPending: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(line.level.accentColor)
                .frame(width: 2.5)
                .padding(.vertical, 2)

            Text(line.formattedTime)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(Color(red: 0.42, green: 0.48, blue: 0.57))
                .padding(.top, 1.5)
                .fixedSize()

            if line.stream == .stderr {
                Text("ERR")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color(red: 1.0, green: 0.58, blue: 0.56))
                    .padding(.horizontal, 4.5).padding(.vertical, 1)
                    .background(Color(red: 1.0, green: 0.38, blue: 0.38).opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                    .padding(.top, 1)
                    .fixedSize()
            }

            Text(line.attributedText)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(isPending ? 0.82 : 1.0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(line.level.rowTint, in: RoundedRectangle(cornerRadius: 6))
    }
}
