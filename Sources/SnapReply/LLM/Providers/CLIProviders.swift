import Foundation

/// Claude Code CLI in headless mode (`claude -p`), using whatever account the CLI is logged in with.
enum ClaudeCLI {
    struct Output { let text: String; let structured: Any? }

    static func run(system: String, prompt: String, model: String, imageDirs: [URL] = [], schema: [String: Any]? = nil,
                    agentFolders: [URL] = []) async throws -> Output {
        guard let bin = CLIPaths.claude else { throw LLMError.provider(tr("Chưa cài Claude Code CLI.", "Claude Code CLI is not installed.")) }
        var args = ["-p", prompt, "--output-format", "json", "--system-prompt", system,
                    "--no-session-persistence", "--strict-mcp-config", "--setting-sources", ""]
        if model != ProviderID.defaultModel { args += ["--model", model] }
        if !agentFolders.isEmpty {
            // /scout: read-only agent. Only Read/Grep/Glob exist; secrets are denied by rule, not just by instruction.
            args += ["--tools", "Read,Grep,Glob", "--allowedTools", "Read,Grep,Glob",
                     "--disallowedTools", ScoutPolicy.claudeDenyRules.joined(separator: ",")]
            for d in agentFolders.dropFirst() { args += ["--add-dir", d.path] }
        } else if imageDirs.isEmpty {
            args += ["--tools", ""]                                  // pure text: no tools → fewer turns, faster
        } else {
            args += ["--tools", "Read", "--allowedTools", "Read"]    // lets the model open the screenshot file
            for d in imageDirs { args += ["--add-dir", d.path] }
        }
        if let schema, let data = try? JSONSerialization.data(withJSONObject: schema) {
            args += ["--json-schema", String(decoding: data, as: UTF8.self)]
        }
        let r = try await CLIRunner.run(bin, args: args, cwd: agentFolders.first, timeout: agentFolders.isEmpty ? 150 : 300)
        guard let data = r.out.data(using: .utf8),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.provider(CLIError.summary(r))
        }
        if (j["is_error"] as? Bool) == true || r.code != 0 {
            throw LLMError.provider((j["result"] as? String).map { String($0.prefix(300)) } ?? CLIError.summary(r))
        }
        let u = j["usage"] as? [String: Any]
        UsageTracker.shared.record(.claude, input: (u?["input_tokens"] as? Int) ?? 0, output: (u?["output_tokens"] as? Int) ?? 0,
                                   costUSD: (j["total_cost_usd"] as? Double) ?? 0)
        return Output(text: (j["result"] as? String) ?? "", structured: j["structured_output"])
    }
}

/// Codex CLI (`codex exec`), using the ChatGPT account the CLI is logged in with.
/// NOTE: flags follow the documented `codex exec` interface but could not be verified on this Mac (CLI not installed yet).
enum CodexCLI {
    static func run(system: String, prompt: String, model: String, imagePaths: [String] = [], workingRoot: URL? = nil) async throws -> String {
        guard let bin = CLIPaths.codex else { throw LLMError.provider(tr("Chưa cài Codex CLI.", "Codex CLI is not installed.")) }
        let outFile = FileManager.default.temporaryDirectory.appendingPathComponent("snapreply-codex-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: outFile) }
        var args = ["exec", "--skip-git-repo-check", "-s", "read-only", "--output-last-message", outFile.path]
        if model != ProviderID.defaultModel { args += ["-m", model] }
        if let workingRoot { args += ["-C", workingRoot.path] }
        for p in imagePaths { args += ["-i", p] }
        args.append("-")                                              // read the prompt from stdin
        let full = "<instructions>\n\(system)\n</instructions>\n\n\(prompt)"
        let r = try await CLIRunner.run(bin, args: args, stdin: full, timeout: workingRoot == nil ? 180 : 300)
        let fileText = (try? String(contentsOf: outFile, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let text = fileText.isEmpty ? r.out.trimmingCharacters(in: .whitespacesAndNewlines) : fileText
        if r.code != 0 && text.isEmpty { throw LLMError.provider(CLIError.summary(r)) }
        UsageTracker.shared.record(.codex)          // Codex does not report tokens in a stable way: count calls only
        return text
    }
}

enum CLIError {
    /// Short, readable failure text. CLIs echo the whole prompt and warnings on stderr, so prefer their ERROR lines.
    static func summary(_ r: CLIRunner.Result) -> String {
        let raw = (r.err.isEmpty ? r.out : r.err).trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.isEmpty { return "exit \(r.code)" }
        var seen = Set<String>()
        let errors = raw.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.range(of: #"^(error|ERROR)\b"#, options: .regularExpression) != nil && seen.insert($0).inserted }
        let text = errors.isEmpty ? String(raw.suffix(400)) : errors.joined(separator: "\n")
        return String(text.prefix(500))
    }
}

/// What /scout may never read. Claude Code enforces these as deny rules; Codex only gets the instruction
/// plus its read-only sandbox (it cannot be told per-file rules).
enum ScoutPolicy {
    static let claudeDenyRules = [
        "Read(**/.env*)", "Read(**/*.pem)", "Read(**/*.key)", "Read(**/*.p12)", "Read(**/id_rsa*)", "Read(**/id_ed25519*)",
        "Read(**/*credentials*)", "Read(**/secrets*)", "Read(**/.aws/**)", "Read(**/.ssh/**)", "Read(**/.npmrc)", "Read(**/.netrc)",
    ]
}
