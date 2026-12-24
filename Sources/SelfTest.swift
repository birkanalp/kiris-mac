import AppKit
import Foundation

enum SelfTest {
    struct Failure: Error, CustomStringConvertible { let description: String }

    static func expect(_ condition: Bool, _ description: String) throws {
        if !condition { throw Failure(description: description) }
    }

    @MainActor static func run() throws {
        let root = URL.temporaryDirectory.appending(path: "Kiris-test-\(UUID().uuidString)")
        try secureFolder(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaultsID = "Kiris.test.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: defaultsID)!
        defer { defaults.removePersistentDomain(forName: defaultsID) }
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        let model = DeskModel(root: root, defaults: defaults, board: board)
        guard let history = model.storage else { throw Failure(description: "History store") }
        model.setLimit(.clipboard, value: 2)
        model.setLimit(.screenshot, value: 1)

        for value in ["eski", "Türkçe", "yeni"] {
            board.clearContents()
            board.setString(value, forType: .string)
            model.checkClipboard()
        }
        try expect(model.entries.map(\.title) == ["yeni", "Türkçe"], "Clipboard ordering and limit")
        let selected = model.copy(model.entries[1])
        try expect(selected && board.string(forType: .string) == "Türkçe", "Copy/restoration in real pasteboard")
        let hidden = NSPasteboardItem()
        hidden.setString("hidden-test-only", forType: .string)
        hidden.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        board.clearContents()
        board.writeObjects([hidden])
        model.checkClipboard()
        try expect(model.entries.map(\.title) == ["yeni", "Türkçe"], "Private items skipped")

        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 10,
              bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
              bytesPerRow: 0, bitsPerPixel: 0) else { throw Failure(description: "PNG fixture") }
        for x in 0..<16 { for y in 0..<10 { bitmap.setColor(NSColor(deviceRed: 0.15, green: 0.65, blue: 0.55, alpha: 1), atX: x, y: y) } }
        guard let png = bitmap.representation(using: .png, properties: [:]) else { throw Failure(description: "PNG encoding") }
        for number in 1...2 {
            let inbox = history.inbox.appending(path: "test-\(number).png")
            try png.write(to: inbox)
            model.checkInbox()
            model.checkInbox()
            try expect(!FileManager.default.fileExists(atPath: inbox.path), "Inbox import and cleanup")
        }
        try expect(model.entries.filter { $0.kind == .screenshot }.count == 1, "Independent screenshot limit")
        try expect(board.data(forType: .png) == png, "Latest screenshot immediately on pasteboard")
        try expect(model.preview(model.entries[0]) != nil, "Screenshot thumbnail")
        let reloaded = try History(root: root)
        try expect(reloaded.entries.count == 3, "History survives reload")
        let files = try FileManager.default.contentsOfDirectory(atPath: history.screenshots.path)
        try expect(files == [history.file(model.entries[0]).lastPathComponent], "Expired file pruned (\(files), expected \(history.file(model.entries[0]).lastPathComponent))")
        let sample = SystemSampler()
        _ = sample.sample()
        Thread.sleep(forTimeInterval: 0.1)
        let metrics = sample.sample()
        try expect(metrics.cpu != nil && metrics.memoryPercent != nil && metrics.memoryTotal > 0, "Native CPU and RAM sampling")

        let settings = root.appending(path: ".claude/settings.json")
        let bridge = ClaudeBridge(root: root, settings: settings)
        try secureFolder(settings.deletingLastPathComponent())
        try privateWrite(Data("{\"existing\":true}".utf8), to: settings)
        try bridge.install()
        let config = try bridge.readSettings()
        try expect(config["existing"] as? Bool == true && config["statusLine"] != nil, "Claude settings preserved")
        let snapshot = try ClaudeBridge.capture(input: Data("""
            {"session_id":"synthetic","rate_limits":{"five_hour":{"used_percentage":25,"resets_at":1900000000},"seven_day":{"used_percentage":40}}}
            """.utf8), root: root)
        try expect(snapshot?.fiveHour?.remaining == 75 && snapshot?.weekly?.remaining == 60, "Claude quota values")
        let cache = try String(contentsOf: root.appending(path: ClaudeBridge.cacheName), encoding: .utf8)
        try expect(!cache.contains("synthetic"), "Claude caches only quota fields")
        try bridge.uninstall()
        let cleared = try bridge.readSettings()
        try expect(cleared["existing"] as? Bool == true && cleared["statusLine"] == nil, "Claude uninstall preserves settings")

        let mock = root.appending(path: "codex-test")
        let script = """
            #!/bin/sh
            while IFS= read -r line; do
              case "$line" in
              *'"initialize"'*) echo '{"id":0,"result":{}}' ;;
              *'"account/read"'*) echo '{"id":1,"result":{"account":{"type":"chatgpt"}}}' ;;
              *'"account/rateLimits/read"'*) echo '{"id":2,"result":{"rateLimits":{"primary":{"windowDurationMins":300,"usedPercent":20},"secondary":{"windowDurationMins":10080,"usedPercent":38,"resetsAt":1900000000}}}}'; exit 0 ;;
              esac
            done
            """
        try privateWrite(Data(script.utf8), to: mock)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: mock.path)
        let codex = try CodexUsage.load(root: root, executable: mock)
        try expect(codex.fiveHour?.remaining == 80 && codex.weekly?.remaining == 62, "Codex handshake with documented JSON")
        print("OK · Pano, görsel alma, arşiv, CPU/RAM ve iki kota okuyucusu")
    }
}
