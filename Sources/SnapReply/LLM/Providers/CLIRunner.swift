import Foundation

/// Finds command-line tools (Claude Code, Codex) even though a menu-bar app has a minimal PATH.
enum CLIPaths {
    static var claude: String? { find("claude", extra: [NSHomeDirectory() + "/.claude/local/claude"]) }
    static var codex: String? { find("codex", extra: []) }

    /// PATH of the user's login shell (so npm/homebrew/nvm installs are found, and `node` works for the CLIs).
    static let loginPATH: String = {
        let r = runSync("/bin/zsh", ["-lc", "echo $PATH"])
        let p = r.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"
        let extra = ["/opt/homebrew/bin", "/usr/local/bin", NSHomeDirectory() + "/.local/bin", NSHomeDirectory() + "/.npm-global/bin"]
        return ([p] + extra + [base]).filter { !$0.isEmpty }.joined(separator: ":")
    }()

    private static var cache: [String: String] = [:]

    static func find(_ name: String, extra: [String]) -> String? {
        if let c = cache[name], FileManager.default.isExecutableFile(atPath: c) { return c }
        var candidates = extra + ["/opt/homebrew/bin/\(name)", "/usr/local/bin/\(name)",
                                  NSHomeDirectory() + "/.local/bin/\(name)", NSHomeDirectory() + "/.npm-global/bin/\(name)"]
        for dir in loginPATH.split(separator: ":") { candidates.append("\(dir)/\(name)") }
        if let hit = candidates.first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            cache[name] = hit
            return hit
        }
        return nil
    }

    private static func runSync(_ exe: String, _ args: [String]) -> String {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: exe)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        guard (try? p.run()) != nil else { return "" }
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(decoding: d, as: UTF8.self)
    }
}

/// Runs a CLI off the main thread; stdout/stderr are drained concurrently (no pipe deadlock), with timeout + cancellation.
enum CLIRunner {
    struct Result { let code: Int32; let out: String; let err: String }

    private final class ProcessBox: @unchecked Sendable { var process: Process? }

    static func run(_ exe: String, args: [String], cwd: URL? = nil, stdin: String? = nil, timeout: TimeInterval = 120) async throws -> Result {
        let box = ProcessBox()
        return try await withTaskCancellationHandler {
            try await Task.detached(priority: .userInitiated) { () -> Result in
                let p = Process()
                p.executableURL = URL(fileURLWithPath: exe)
                p.arguments = args
                p.currentDirectoryURL = cwd ?? FileManager.default.temporaryDirectory
                var env = ProcessInfo.processInfo.environment
                env["PATH"] = CLIPaths.loginPATH
                p.environment = env
                let out = Pipe(), err = Pipe(), inPipe = Pipe()
                p.standardOutput = out
                p.standardError = err
                p.standardInput = stdin == nil ? FileHandle.nullDevice : inPipe
                box.process = p
                do { try p.run() } catch { throw LLMError.network(error.localizedDescription) }

                if let stdin {
                    inPipe.fileHandleForWriting.write(Data(stdin.utf8))
                    try? inPipe.fileHandleForWriting.close()
                }
                var timedOut = false
                let killer = DispatchWorkItem { if p.isRunning { timedOut = true; p.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)

                let (outData, errData) = Self.drain(out: out, err: err)
                p.waitUntilExit()
                killer.cancel()
                if timedOut { throw LLMError.network(tr("Quá thời gian chờ (\(Int(timeout))s)", "Timed out (\(Int(timeout))s)")) }
                return Result(code: p.terminationStatus, out: String(decoding: outData, as: UTF8.self), err: String(decoding: errData, as: UTF8.self))
            }.value
        } onCancel: {
            if let p = box.process, p.isRunning { p.terminate() }
        }
    }

    /// Reads stdout and stderr concurrently to EOF. Synchronous on purpose:
    /// blocking waits are not allowed inside async contexts.
    private static func drain(out: Pipe, err: Pipe) -> (Data, Data) {
        let group = DispatchGroup()
        var errData = Data()
        group.enter()
        DispatchQueue.global().async {
            errData = err.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        return (outData, errData)
    }
}
