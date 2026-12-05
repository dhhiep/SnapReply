import AppKit
import Carbon.HIToolbox
import Foundation

// M0 spike. Subcommands:
//   spike capture [out.png]            interactive region capture via screencapture
//   spike openai <image.png> [idea]    translate (+ draft if idea) via OpenAI API, prints latency
//   spike claude <image.png> [idea]    same via `claude -p` headless
//   spike hotkey                       global hotkey (Option+Shift+R) -> capture -> openai
//
// Secrets: OpenAI key is read from Keychain item "snapreply-openai" (never printed).

// MARK: - Shared prompt + schema

let systemPrompt = """
You help a Vietnamese user read and answer English chat messages at work.
Given a screenshot of a conversation: output the transcript, a Vietnamese translation, and short Vietnamese notes on idioms/tone.
If the user gave an idea (Vietnamese), also write 2 English reply options: (1) shortest possible, (2) slightly fuller. \
Style: short, simple, natural, polite and gentle. No filler like "I hope this finds you well". \
Do not add ideas the user did not say. Each option needs a Vietnamese back-translation.
"""

let schema: [String: Any] = [
    "type": "object",
    "properties": [
        "transcript": ["type": "string"],
        "translation_vi": ["type": "string"],
        "notes_vi": ["type": "array", "items": ["type": "string"]],
        "options": [
            "type": "array",
            "items": [
                "type": "object",
                "properties": [
                    "text_en": ["type": "string"],
                    "back_translation_vi": ["type": "string"],
                ],
                "required": ["text_en", "back_translation_vi"],
                "additionalProperties": false,
            ],
        ],
    ],
    "required": ["transcript", "translation_vi", "notes_vi", "options"],
    "additionalProperties": false,
]

func userText(idea: String?) -> String {
    if let idea { return "User idea (Vietnamese): \(idea)\nProduce translation AND 2 reply options." }
    return "No idea yet. Produce translation only; options must be an empty array."
}

// MARK: - Utilities

func now() -> Double { Date().timeIntervalSinceReferenceDate }
func log(_ s: String) { FileHandle.standardError.write(Data((s + "\n").utf8)) }

func keychainOpenAIKey() -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/security")
    p.arguments = ["find-generic-password", "-s", "snapreply-openai", "-w"]
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    guard (try? p.run()) != nil else { return nil }
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    let s = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines)
    return (s?.isEmpty == false) ? s : nil
}

func run(_ exe: String, _ args: [String], cwd: String? = nil, timeout: TimeInterval = 120) -> (code: Int32, out: String, err: String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: exe)
    p.arguments = args
    if let cwd { p.currentDirectoryURL = URL(fileURLWithPath: cwd) }
    let o = Pipe(), e = Pipe()
    p.standardOutput = o
    p.standardError = e
    do { try p.run() } catch { return (-1, "", "\(error)") }
    let killer = DispatchWorkItem { if p.isRunning { p.terminate() } }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
    let od = o.fileHandleForReading.readDataToEndOfFile()
    let ed = e.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    killer.cancel()
    return (p.terminationStatus, String(decoding: od, as: UTF8.self), String(decoding: ed, as: UTF8.self))
}

// MARK: - Capture

func capture(to path: String) -> Bool {
    // -i interactive region, -x no sound. Exit code != 0 or missing file = user cancelled.
    let r = run("/usr/sbin/screencapture", ["-i", "-x", path])
    return r.code == 0 && FileManager.default.fileExists(atPath: path)
}

// MARK: - OpenAI (Responses API, structured output)

func callOpenAI(imagePath: String, idea: String?) -> String {
    guard let key = keychainOpenAIKey() else {
        return "ERROR: no OpenAI key in Keychain (item 'snapreply-openai')"
    }
    guard let data = FileManager.default.contents(atPath: imagePath) else { return "ERROR: cannot read input" }
    // .txt input = transcript text only (no image) to measure the text-only draft path
    let isText = imagePath.hasSuffix(".txt")
    let model = ProcessInfo.processInfo.environment["OPENAI_MODEL"] ?? "gpt-4.1-mini"
    let b64 = data.base64EncodedString()
    var content: [[String: Any]] = [[
        "type": "input_text",
        "text": isText ? "Conversation transcript:\n" + String(decoding: data, as: UTF8.self) + "\n" + userText(idea: idea) : userText(idea: idea),
    ]]
    if !isText { content.append(["type": "input_image", "image_url": "data:image/png;base64,\(b64)"]) }
    let body: [String: Any] = [
        "model": model,
        "instructions": systemPrompt,
        "input": [[
            "role": "user",
            "content": content,
        ]],
        "text": ["format": ["type": "json_schema", "name": "reply", "strict": true, "schema": schema]],
    ]
    var req = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!)
    req.httpMethod = "POST"
    req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    req.timeoutInterval = 60

    let t0 = now()
    let sem = DispatchSemaphore(value: 0)
    var result = "ERROR: no response"
    URLSession.shared.dataTask(with: req) { d, resp, err in
        defer { sem.signal() }
        if let err { result = "ERROR: \(err.localizedDescription)"; return }
        guard let d, let http = resp as? HTTPURLResponse else { return }
        guard http.statusCode == 200 else {
            // Error bodies from the API do not echo the key.
            let body = String(decoding: d.prefix(400), as: UTF8.self)
            let redacted = body.replacingOccurrences(of: #"sk-[A-Za-z0-9_*\-]+"#, with: "sk-[redacted]", options: .regularExpression)
            result = "ERROR: HTTP \(http.statusCode) \(redacted)"
            return
        }
        // Responses API: output[].content[].text where type == output_text
        if let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
           let out = j["output"] as? [[String: Any]] {
            for item in out {
                for c in (item["content"] as? [[String: Any]]) ?? [] {
                    if c["type"] as? String == "output_text", let t = c["text"] as? String { result = t; return }
                }
            }
        }
        result = "ERROR: unexpected shape"
    }.resume()
    sem.wait()
    log(String(format: "[openai %@] %.2fs", model, now() - t0))
    return result
}

// MARK: - Claude Code CLI (headless)

func claudePath() -> String? {
    let candidates = [
        ProcessInfo.processInfo.environment["CLAUDE_BIN"],
        NSHomeDirectory() + "/.claude/local/claude",
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
    ].compactMap { $0 }
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
}

func callClaude(imagePath: String, idea: String?) -> String {
    guard let bin = claudePath() else { return "ERROR: claude binary not found" }
    let schemaJSON = String(decoding: try! JSONSerialization.data(withJSONObject: schema), as: UTF8.self)
    let dir = (imagePath as NSString).deletingLastPathComponent
    let prompt = "Read the image file at \(imagePath) (use the Read tool), then respond.\n\(userText(idea: idea))"
    let model = ProcessInfo.processInfo.environment["CLAUDE_MODEL"] ?? "haiku"
    let args = [
        "-p", prompt,
        "--model", model,
        "--output-format", "json",
        "--json-schema", schemaJSON,
        "--system-prompt", systemPrompt,
        "--tools", "Read",
        "--allowedTools", "Read",
        "--add-dir", dir,
        "--no-session-persistence",
        "--strict-mcp-config",
        "--setting-sources", "",
    ]
    let t0 = now()
    // cwd = temp dir so no project CLAUDE.md is loaded
    let r = run(bin, args, cwd: NSTemporaryDirectory(), timeout: 120)
    log(String(format: "[claude %@] %.2fs exit=%d", model, now() - t0, r.code))
    if r.code != 0 { return "ERROR: exit \(r.code)\n\(r.err.prefix(500))\n\(r.out.prefix(500))" }
    return r.out
}

// MARK: - Global hotkey (Carbon) : Option+Shift+R

var hotkeyHandler: (() -> Void)?

func installHotkey(handler: @escaping () -> Void) {
    hotkeyHandler = handler
    var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
        hotkeyHandler?()
        return noErr
    }, 1, &spec, nil, nil)
    var ref: EventHotKeyRef?
    let id = EventHotKeyID(signature: OSType(0x53505259), id: 1) // 'SPRY'
    let status = RegisterEventHotKey(UInt32(kVK_ANSI_R), UInt32(optionKey | shiftKey), id, GetApplicationEventTarget(), 0, &ref)
    log(status == noErr ? "hotkey registered: Option+Shift+R (Ctrl+C to quit)" : "hotkey FAILED status=\(status)")
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
guard let cmd = args.first else {
    print("usage: spike capture|openai|claude|hotkey ...")
    exit(2)
}

switch cmd {
case "capture":
    let out = args.count > 1 ? args[1] : NSTemporaryDirectory() + "spike-capture.png"
    print(capture(to: out) ? "saved \(out)" : "cancelled")

case "openai":
    guard args.count > 1 else { print("need image path"); exit(2) }
    print(callOpenAI(imagePath: args[1], idea: args.count > 2 ? args[2] : nil))

case "claude":
    guard args.count > 1 else { print("need image path"); exit(2) }
    print(callClaude(imagePath: args[1], idea: args.count > 2 ? args[2] : nil))

case "hotkey":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    installHotkey {
        DispatchQueue.global().async {
            let t0 = now()
            let path = NSTemporaryDirectory() + "spike-hotkey.png"
            try? FileManager.default.removeItem(atPath: path)
            guard capture(to: path) else { log("cancelled"); return }
            log(String(format: "[capture->file] %.2fs", now() - t0))
            let idea = "ok chiều nay mình gửi"
            let t1 = now()
            print(callOpenAI(imagePath: path, idea: idea))
            log(String(format: "[total after capture] %.2fs", now() - t1))
        }
    }
    app.run()

default:
    print("unknown command \(cmd)")
    exit(2)
}
