import AppKit
import Foundation

enum Provider: String, CaseIterable, Identifiable {
    case codex, claude
    var id: String { rawValue }
    var title: String { self == .codex ? "Codex" : "Claude Code" }
    var docs: URL {
        URL(string: self == .codex ? "https://developers.openai.com/codex/cli/" :
            "https://code.claude.com/docs/en/setup")!
    }

    var executable: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let standard = ["/opt/homebrew/bin", "/usr/local/bin", home + "/.local/bin", home + "/.npm-global/bin"]
        let codex = ["/Applications/Codex.app/Contents/Resources", home + "/Applications/Codex.app/Contents/Resources"]
        let path = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":").map(String.init) ?? []
        return (standard + (self == .codex ? codex : []) + path).lazy
            .filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0).appending(path: rawValue) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    func openLogin(root: URL) throws {
        guard let executable else { throw UsageError.install(title) }
        let login = self == .codex ? "login" : "auth login"
        let url = root.appending(path: "\(rawValue)-login.command")
        let script = "#!/bin/zsh\nexec \(shellQuote(executable.path)) \(login)\n"
        try privateWrite(Data(script.utf8), to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        guard NSWorkspace.shared.open(url) else { throw UsageError.failed("Oturum açma komutu Terminal’de açılamadı.") }
    }
}

private func shellQuote(_ value: String) -> String {
    "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
}

struct QuotaWindow: Codable, Equatable {
    let used: Double
    let reset: Date?
    var remaining: Int { Int((100 - used).rounded(.down)) }
}

struct UsageSnapshot: Codable, Equatable {
    let fiveHour: QuotaWindow?
    let weekly: QuotaWindow?
    let readAt: Date

    static func codex(_ response: [String: Any]) -> Self {
        let buckets = response["rateLimitsByLimitId"] as? [String: [String: Any]]
        let bucket = buckets?["codex"] ?? response["rateLimits"] as? [String: Any] ?? [:]
        let windows = [bucket["primary"], bucket["secondary"]].compactMap { $0 as? [String: Any] }
        func extract(_ minutes: Int) -> QuotaWindow? {
            parseWindow(windows.first(where: { $0["windowDurationMins"] as? Int == minutes }),
                        usedKey: "usedPercent", resetKey: "resetsAt")
        }
        return .init(fiveHour: extract(300), weekly: extract(10_080), readAt: .now)
    }

    static func claude(_ response: [String: Any]) -> Self? {
        guard let limits = response["rate_limits"] as? [String: Any] else { return nil }
        let five = parseWindow(limits["five_hour"] as? [String: Any], usedKey: "used_percentage", resetKey: "resets_at")
        let week = parseWindow(limits["seven_day"] as? [String: Any], usedKey: "used_percentage", resetKey: "resets_at")
        guard five != nil || week != nil else { return nil }
        return .init(fiveHour: five, weekly: week, readAt: .now)
    }

    private static func parseWindow(_ object: [String: Any]?, usedKey: String, resetKey: String) -> QuotaWindow? {
        guard let used = object?[usedKey] as? Double, (0...100).contains(used) else { return nil }
        let reset = (object?[resetKey] as? Double).filterFiniteDate
        return .init(used: used, reset: reset)
    }
}

private extension Optional where Wrapped == Double {
    var filterFiniteDate: Date? {
        guard let self, self.isFinite, self > 0, self < 32_503_680_000 else { return nil }
        return Date(timeIntervalSince1970: self)
    }
}

enum UsageError: LocalizedError {
    case install(String), failed(String), login
    var errorDescription: String? {
        switch self {
        case .install(let name): return "\(name) komut satırı aracı bulunamadı."
        case .failed(let reason): return reason
        case .login: return "Limitleri görmek için Codex’e ChatGPT hesabınızla giriş yapın."
        }
    }
}

enum CodexUsage {
    static func load(root: URL, executable: URL? = Provider.codex.executable) throws -> UsageSnapshot {
        guard let executable else { throw UsageError.install("Codex") }
        let worker = Process()
        let input = Pipe()
        let output = Pipe()
        worker.executableURL = executable
        worker.arguments = ["app-server", "--listen", "stdio://"]
        worker.currentDirectoryURL = root
        worker.standardInput = input
        worker.standardOutput = output
        worker.standardError = FileHandle.nullDevice
        // Keep provider configuration on the user's machine without forwarding API tokens inherited by the app.
        worker.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                              "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
                              "LANG": "en_US.UTF-8", "TMPDIR": NSTemporaryDirectory()]
        try worker.run()
        let deadline = DispatchWorkItem { if worker.isRunning { worker.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 12, execute: deadline)
        defer {
            deadline.cancel()
            try? input.fileHandleForWriting.close()
            if worker.isRunning { worker.terminate() }
        }

        func send(_ message: [String: Any]) throws {
            var line = try JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes])
            line.append(10)
            try input.fileHandleForWriting.write(contentsOf: line)
        }
        try send(["id": 0, "method": "initialize", "params": ["clientInfo": [
            "name": "kiris", "title": "Kiriş", "version": "1.0.0"
        ]]])
        var buffer = Data()
        while true {
            let chunk = output.fileHandleForReading.availableData
            guard !chunk.isEmpty else { break }
            buffer.append(chunk)
            guard buffer.count <= 2_000_000 else { break }
            while let newline = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: newline)
                buffer.removeSubrange(...newline)
                guard let value = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any],
                      let id = value["id"] as? Int else { continue }
                guard let response = value["result"] as? [String: Any] else {
                    throw UsageError.failed("Codex limit verisi alınamadı. Oturumu ve bağlantıyı kontrol edin.")
                }
                switch id {
                case 0:
                    try send(["method": "initialized", "params": [:]])
                    try send(["id": 1, "method": "account/read", "params": ["refreshToken": false]])
                case 1:
                    guard let account = response["account"] as? [String: Any],
                          let type = account["type"] as? String, type != "apiKey" else { throw UsageError.login }
                    try send(["id": 2, "method": "account/rateLimits/read"])
                case 2:
                    return .codex(response)
                default:
                    continue
                }
            }
        }
        throw UsageError.failed("Codex yanıt vermedi. Komut satırı sürümünü ve bağlantıyı kontrol edin.")
    }
}

struct ClaudeBridge {
    static let cacheName = "ClaudeUsage.json"
    let settings: URL
    let binary: URL
    let root: URL

    init(root: URL, settings: URL? = nil, binary: URL? = Bundle.main.executableURL) {
        self.root = root
        self.settings = settings ?? FileManager.default.homeDirectoryForCurrentUser.appending(path: ".claude/settings.json")
        self.binary = binary ?? URL(fileURLWithPath: CommandLine.arguments[0])
    }

    private var bridgeCommand: String {
        "\(shellQuote(binary.path)) --claude-statusline \(shellQuote(root.path))"
    }

    private var original: URL { root.appending(path: "ClaudeStatusLine.json") }

    func readSettings() throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: settings.path) else { return [:] }
        let values = try settings.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true,
              let object = try JSONSerialization.jsonObject(with: Data(contentsOf: settings)) as? [String: Any] else {
            throw UsageError.failed("Claude Code ayar dosyası düzenlenemedi.")
        }
        return object
    }

    func install() throws {
        var config = try readSettings()
        let status = config["statusLine"] as? [String: Any]
        if status?["command"] as? String == bridgeCommand { return }
        guard config["statusLine"] == nil else {
            throw UsageError.failed("Mevcut Claude durum satırını korumak için ayar değiştirilmedi. Kiriş bağlantısını o komuta eklemek için kurulum kılavuzunu kullanın.")
        }
        try secureFolder(settings.deletingLastPathComponent())
        try privateWrite(Data(bridgeCommand.utf8), to: original)
        config["statusLine"] = ["type": "command", "command": bridgeCommand]
        try privateWrite(JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]),
                         to: settings)
    }

    func uninstall() throws {
        var config = try readSettings()
        let prior = (try? String(contentsOf: original, encoding: .utf8)) ?? bridgeCommand
        if (config["statusLine"] as? [String: Any])?["command"] as? String == prior {
            config.removeValue(forKey: "statusLine")
            try privateWrite(JSONSerialization.data(withJSONObject: config, options: [.prettyPrinted, .sortedKeys]),
                             to: settings)
        }
        for url in [original, root.appending(path: Self.cacheName)] {
            if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
        }
    }

    func snapshot() -> UsageSnapshot? {
        let url = root.appending(path: Self.cacheName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(UsageSnapshot.self, from: data)
    }

    static func capture(input: Data, root: URL) throws -> UsageSnapshot? {
        guard let object = try JSONSerialization.jsonObject(with: input) as? [String: Any],
              let snapshot = UsageSnapshot.claude(object) else { return nil }
        try secureFolder(root)
        try privateWrite(JSONEncoder().encode(snapshot), to: root.appending(path: cacheName))
        return snapshot
    }
}
