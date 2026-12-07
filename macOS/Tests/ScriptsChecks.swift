import AppKit
import Carbon.HIToolbox
import Foundation

@main
struct ScriptsChecks {
    @MainActor static func main() async throws {
        _ = NSApplication.shared

        // 1. Default shortcut check: option+s -> scripts
        precondition(ShortcutDefinition.defaultScripts.keyCode == UInt32(kVK_ANSI_S), "Default scripts key must be S")
        precondition(ShortcutDefinition.defaultScripts.modifiers == UInt32(optionKey), "Default scripts modifiers must be Option")
        precondition(ShortcutDefinition.defaultScripts.prefill == "scripts", "Default scripts prefill must be scripts")
        precondition(ShortcutDefinition.defaultScripts.displayText == "⌥S", "Display text must be ⌥S")

        // 2. ANSI & semantic log parsing
        var ansiState = ANSIStyleState()
        let ansiLine = ANSILogParser.makeLogLine(
            rawLine: "\u{1B}[1;32mBuild succeeded\u{1B}[0m in 1.2s",
            stream: .stdout,
            state: &ansiState
        )
        precondition(ansiLine.plainText == "Build succeeded in 1.2s", "ANSI escape codes must be stripped from plainText")
        precondition(ansiLine.level == .success, "Semantic level should detect success")

        var plainState = ANSIStyleState()
        let warnLine = ANSILogParser.makeLogLine(rawLine: "[WARN] deprecated API", stream: .stdout, state: &plainState)
        precondition(warnLine.level == .warning, "Plain warning line must be detected as warning")
        let errLine = ANSILogParser.makeLogLine(rawLine: "something failed on stderr", stream: .stderr, state: &plainState)
        precondition(errLine.level == .error, "stderr must always be error level")

        // 2b. Command-line argument parsing & formatting
        precondition(ScriptArgumentParser.tokenize("deploy --env prod") == ["deploy", "--env", "prod"])
        precondition(ScriptArgumentParser.tokenize("deploy -m \"hello world\" 'a b' foo\\ bar \"\"") == ["deploy", "-m", "hello world", "a b", "foo bar", ""])
        precondition(ScriptArgumentParser.tokenize("deploy \"a\\\"b\\\\c\"") == ["deploy", "a\"b\\c"])
        precondition(ScriptArgumentParser.tokenize("deploy \"unclosed arg") == ["deploy", "unclosed arg"])
        precondition(ScriptArgumentParser.formatForDisplay(["--env", "hello world", ""]) == "--env \"hello world\" \"\"")

        // 3. Script storage, filename matching, and real-time execution
        let tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("scripts-check-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let persistenceURL = tempDir.appendingPathComponent("scripts.json")
        let helloScript = tempDir.appendingPathComponent("deploy_app.sh")
        let otherScript = tempDir.appendingPathComponent("cleanup.zsh")
        let failingScript = tempDir.appendingPathComponent("fail_test.sh")

        try """
        #!/bin/bash
        echo "[INFO] 开始部署"
        printf '\\033[32m绿色实时输出\\033[0m\\n'
        sleep 0.15
        echo "stderr warning detail" >&2
        echo "✓ 部署完成"
        """.write(to: helloScript, atomically: true, encoding: .utf8)

        try """
        #!/bin/zsh
        echo "cleanup ok"
        """.write(to: otherScript, atomically: true, encoding: .utf8)

        try """
        #!/bin/bash
        echo "about to fail" >&2
        exit 2
        """.write(to: failingScript, atomically: true, encoding: .utf8)

        // Note: intentionally NOT chmod +x to verify non-executable .sh scripts still run cleanly!
        let runner = ScriptRunner(persistenceURL: persistenceURL)
        precondition(runner.builtInScripts.count == 8, "Expected 8 built-in scripts")
        precondition(runner.matchingScripts(for: "ip").first?.stem == "ip", "ip built-in script must match first")
        precondition(runner.matchingScripts(for: "port").first?.stem == "port", "port built-in script must rank ahead of ports")
        precondition(runner.matchingScripts(for: "ports").first?.stem == "ports", "ports built-in script must match first")
        precondition(runner.matchingScripts(for: "kill").first?.stem == "kill", "kill built-in script must match first")
        precondition(runner.matchingScripts(for: "sysinfo").first?.stem == "sysinfo")
        precondition(runner.matchingScripts(for: "topcpu").first?.stem == "topcpu")
        precondition(runner.matchingScripts(for: "disk").first?.stem == "disk")
        precondition(runner.matchingScripts(for: "devcheck").first?.stem == "devcheck")

        // Verify PID extraction helper for port / ports output
        let extractedPort = ScriptRunner.extractProcess(from: "  45123    node               ryven      TCP    *:3000 (LISTEN)", scriptStem: "port")
        precondition(extractedPort == DetectedProcess(pid: "45123", processName: "node"), "Should extract PID and process name from port output")
        let extractedPorts = ScriptRunner.extractProcess(from: "  :8080    9876     python3                127.0.0.1", scriptStem: "ports")
        precondition(extractedPorts == DetectedProcess(pid: "9876", processName: "python3"), "Should extract PID and process name from ports output")

        // Verify built-in scripts cannot be removed
        if let ipBuiltIn = runner.matchingScripts(for: "ip").first {
            runner.removeScript(ipBuiltIn)
            precondition(runner.builtInScripts.count == 8, "Built-in scripts must not be removable")
        }

        let added = runner.addScripts(urls: [helloScript, otherScript, failingScript, helloScript])
        precondition(added == 3, "Should deduplicate scripts and add 3 unique files")
        precondition(runner.userScripts.count == 3)
        precondition(runner.scripts.count == 11)

        // Verify persistence reload keeps user scripts separate from built-in scripts
        let reloaded = ScriptRunner(persistenceURL: persistenceURL)
        precondition(reloaded.userScripts.count == 3, "Persisted user scripts must reload cleanly")
        precondition(reloaded.builtInScripts.count == 8, "Built-in scripts must remain available after reload")

        // Verify filename matching priority
        let matches = runner.matchingScripts(for: "deploy_app")
        precondition(matches.first?.fileName == "deploy_app.sh", "Exact stem should rank first")
        let extMatches = runner.matchingScripts(for: "deploy_app.sh")
        precondition(extMatches.first?.fileName == "deploy_app.sh", "Exact filename should rank first")

        // Verify AssistantStore routing for scripts tool
        let store = AssistantStore(registerShortcuts: false, scripts: runner)
        store.query = "scripts "
        precondition(store.isScriptsToolActive && store.hasResultPanel && store.results.isEmpty)
        store.query = "scripts deploy_app"
        precondition(store.filteredScripts.first?.fileName == "deploy_app.sh")

        // Execute via store.executeSelection() and verify real-time streaming output & exit code 0
        store.executeSelection()
        var sawIntermediateWhileRunning = false
        let deadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < deadline {
            if runner.runState.isRunning && runner.logs.contains(where: { $0.plainText.contains("开始部署") }) {
                sawIntermediateWhileRunning = true
            }
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .finished(_, let finishedName, let exitCode, _, let wasStopped) = runner.runState else {
            preconditionFailure("Script did not finish in time")
        }
        precondition(finishedName == "deploy_app.sh" && exitCode == 0 && !wasStopped, "Expected exitCode 0")
        precondition(sawIntermediateWhileRunning, "Expected stdout to stream in real time before script exited")
        precondition(runner.logs.contains(where: { $0.plainText.contains("绿色实时输出") && $0.stream == .stdout }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("stderr warning detail") && $0.stream == .stderr }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("部署完成") && $0.level == .success }))
        precondition(runner.hasLogSession, "Output overlay should be active after running a script")

        // Pressing Esc while output overlay is active returns to script list without hiding scripts tool
        store.dismissLauncher()
        precondition(!runner.hasLogSession, "Esc should close output panel and return to script list")
        precondition(store.isScriptsToolActive && store.query == "scripts ", "Esc from output panel should reset to full script list")

        // Execute failing script and verify non-zero exit code
        guard let failItem = runner.matchingScripts(for: "fail_test.sh").first else {
            preconditionFailure("Missing fail_test.sh")
        }
        runner.run(failItem)
        let failDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < failDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .finished(_, _, let failCode, _, false) = runner.runState else {
            preconditionFailure("Failing script did not finish")
        }
        precondition(failCode == 2, "Expected exit code 2, got \(failCode)")

        // Execute a long-running script and verify stopping terminates cleanly
        let longScript = tempDir.appendingPathComponent("long_wait.sh")
        try """
        #!/bin/bash
        echo "started long task"
        sleep 10
        echo "should not reach here"
        """.write(to: longScript, atomically: true, encoding: .utf8)
        runner.addScripts(urls: [longScript])
        guard let longItem = runner.matchingScripts(for: "long_wait").first else {
            preconditionFailure("Missing long_wait.sh")
        }
        runner.run(longItem)
        let startWait = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < startWait {
            if runner.logs.contains(where: { $0.plainText.contains("started long task") }) { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        runner.stop()
        let stopDeadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < stopDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .finished(_, _, _, _, let stopped) = runner.runState, stopped else {
            preconditionFailure("Stopped script did not report wasStopped == true")
        }

        // Execute scripts with command-line arguments (non-executable, 2-part shebang, and executable)
        let argsScript = tempDir.appendingPathComponent("echo_args.sh")
        try """
        #!/usr/bin/env bash
        echo "COUNT=$#"
        i=1
        for arg in "$@"; do
            echo "ARG${i}=[$arg]"
            i=$((i + 1))
        done
        """.write(to: argsScript, atomically: true, encoding: .utf8)

        let execArgsScript = tempDir.appendingPathComponent("exec_args.sh")
        try """
        #!/bin/bash
        echo "EXEC_COUNT=$#"
        echo "EXEC_1=[$1]"
        echo "EXEC_2=[$2]"
        """.write(to: execArgsScript, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execArgsScript.path)

        runner.addScripts(urls: [argsScript, execArgsScript])

        store.query = "scripts echo_args --env prod \"hello world\" 'a b' foo\\ bar"
        precondition(store.filteredScripts.first?.fileName == "echo_args.sh", "Script should match first token even when arguments follow")
        precondition(store.scriptArguments == ["--env", "prod", "hello world", "a b", "foo bar"], "Parsed arguments mismatch: \(store.scriptArguments)")

        store.executeSelection()
        let argsDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < argsDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .finished(_, _, let argsExitCode, _, false) = runner.runState, argsExitCode == 0 else {
            preconditionFailure("echo_args.sh failed to finish cleanly")
        }
        precondition(runner.activeArguments == ["--env", "prod", "hello world", "a b", "foo bar"])
        precondition(runner.logs.contains(where: { $0.plainText.contains("COUNT=5") }), "Expected COUNT=5")
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG1=[--env]") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG2=[prod]") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG3=[hello world]") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG4=[a b]") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG5=[foo bar]") }))

        // Re-running from log view via Enter must preserve activeArguments
        store.executeSelection()
        let rerunDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < rerunDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        precondition(runner.logs.contains(where: { $0.plainText.contains("ARG3=[hello world]") }), "Rerun should preserve arguments")

        // Verify executable script path with arguments
        store.dismissLauncher()
        store.query = "scripts exec_args.sh \"first arg\" --flag"
        store.executeSelection()
        let execDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < execDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(25))
        }
        guard case .finished(_, _, let execCode, _, false) = runner.runState, execCode == 0 else {
            preconditionFailure("exec_args.sh failed to finish cleanly")
        }
        precondition(runner.logs.contains(where: { $0.plainText.contains("EXEC_COUNT=2") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("EXEC_1=[first arg]") }))
        precondition(runner.logs.contains(where: { $0.plainText.contains("EXEC_2=[--flag]") }))
        store.dismissLauncher()

        // Execute built-in scripts to verify syntax, BSD macOS command compatibility, and clean exit
        for name in ["ip", "ports", "sysinfo", "topcpu", "devcheck"] {
            guard let builtIn = runner.matchingScripts(for: name).first, builtIn.isBuiltIn else {
                preconditionFailure("Missing built-in script \(name)")
            }
            runner.run(builtIn)
            let builtInDeadline = ContinuousClock.now + .seconds(10)
            while ContinuousClock.now < builtInDeadline {
                if case .finished = runner.runState { break }
                try await Task.sleep(for: .milliseconds(40))
            }
            guard case .finished(_, _, let code, _, false) = runner.runState else {
                preconditionFailure("Built-in script \(name) did not finish in time")
            }
            precondition(code == 0, "Built-in script \(name) exited with non-zero code \(code): \(runner.logs.map(\.plainText).joined(separator: "\n"))")
            precondition(runner.logs.count >= 3, "Built-in script \(name) produced unexpectedly little output")
        }

        // Verify built-in `port` script with valid & invalid arguments
        guard let portBuiltIn = runner.matchingScripts(for: "port").first, portBuiltIn.isBuiltIn else {
            preconditionFailure("Missing built-in port script")
        }
        runner.run(portBuiltIn, arguments: ["65431"])
        let portDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < portDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        guard case .finished(_, _, let portCode, _, false) = runner.runState, portCode == 0 else {
            preconditionFailure("Built-in port script failed for port 65431")
        }

        // Verify built-in `kill` script terminates a spawned sleep process
        let victim = Process()
        victim.executableURL = URL(fileURLWithPath: "/bin/sleep")
        victim.arguments = ["30"]
        try victim.run()
        let victimPID = "\(victim.processIdentifier)"
        guard let killBuiltIn = runner.matchingScripts(for: "kill").first, killBuiltIn.isBuiltIn else {
            preconditionFailure("Missing built-in kill script")
        }
        runner.run(killBuiltIn, arguments: [victimPID])
        let killDeadline = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < killDeadline {
            if case .finished = runner.runState { break }
            try await Task.sleep(for: .milliseconds(30))
        }
        guard case .finished(_, _, let killCode, _, false) = runner.runState, killCode == 0 else {
            victim.terminate()
            preconditionFailure("Built-in kill script failed to terminate PID \(victimPID)")
        }
        precondition(!victim.isRunning, "Victim process \(victimPID) should have been terminated by kill script")

        print("PASS: scripts default shortcut, built-in scripts (including port & kill), PID extraction, ANSI/semantic log parsing, persistence, filename search, real-time streaming, exit codes, and stop")
    }
}
