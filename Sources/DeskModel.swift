import AppKit
import CoreGraphics
import Foundation
import SwiftUI

@MainActor final class DeskModel: ObservableObject {
    @Published private(set) var entries: [Entry] = []
    @Published private(set) var metrics: SystemSample?
    @Published private(set) var message = ""
    @Published private(set) var issue = ""
    @Published private(set) var clipboardLimit: Int
    @Published private(set) var screenshotLimit: Int
    @Published var clipboardEnabled: Bool {
        didSet {
            defaults.set(clipboardEnabled, forKey: "clipboardEnabled")
            if clipboardEnabled { startClipboardAtCurrentChange() }
        }
    }
    @Published var autoCopy: Bool {
        didSet { defaults.set(autoCopy, forKey: "autoCopy") }
    }
    @Published private(set) var codex: UsageSnapshot?
    @Published private(set) var claude: UsageSnapshot?
    @Published private(set) var codexStatus = "Yenile’ye basarak yerel Codex oturumunu kullanın."
    @Published private(set) var claudeStatus = "Claude Code oturumunu açın ve veri paylaşımını etkinleştirin."
    @Published private(set) var codexLoading = false
    @Published private(set) var captureRunning = false
    @Published var route: DeskSection = .overview
    var metricsChanged: ((SystemSample) -> Void)?
    var captureWillStart: (() -> Void)?
    private let defaults: UserDefaults
    let storage: History?
    private let sampler = SystemSampler()
    private let thumbnails = NSCache<NSUUID, NSImage>()
    private let board: NSPasteboard
    private var seen = 0
    private var heartbeat: Timer?
    private var cycle = 0
    private var sources: [URL: InboxFile] = [:]
    private var capturedThisRun = Set<URL>()
    private var failed = Set<URL>()
    private var messageRevision = UUID()

    private struct InboxFile: Equatable {
        let size: Int
        let modified: Date
    }

    init(root: URL = History.root, defaults: UserDefaults = .standard, board: NSPasteboard = .general) {
        self.defaults = defaults
        self.board = board
        defaults.register(defaults: ["clipboardLimit": 10, "screenshotLimit": 20,
                                     "clipboardEnabled": true, "autoCopy": true])
        clipboardLimit = max(1, min(500, defaults.integer(forKey: "clipboardLimit")))
        screenshotLimit = max(1, min(500, defaults.integer(forKey: "screenshotLimit")))
        clipboardEnabled = defaults.bool(forKey: "clipboardEnabled")
        autoCopy = defaults.bool(forKey: "autoCopy")
        do {
            let history = try History(root: root)
            storage = history
            entries = history.entries
        } catch {
            storage = nil
            issue = "Yerel arşiv açılamadı. Kiriş klasörünün erişimini kontrol edin."
        }
    }

    func start() {
        startClipboardAtCurrentChange()
        updateMetrics()
        refreshClaude()
        if defaults.bool(forKey: "codexEnabled") { refreshCodex() }
        heartbeat = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        checkClipboard()
        checkInbox()
        cycle += 1
        if cycle.isMultiple(of: 6) { updateMetrics() }
        if cycle.isMultiple(of: 15) { refreshClaude() }
        if cycle.isMultiple(of: 857), defaults.bool(forKey: "codexEnabled") { refreshCodex() }
    }

    private func startClipboardAtCurrentChange() { seen = board.changeCount }

    func checkClipboard() {
        guard let storage, clipboardEnabled, seen != board.changeCount else { return }
        seen = board.changeCount
        let data = Pasteboard.read(board)
        guard !data.isEmpty else { return }
        do {
            try storage.addClipboard(data, limit: clipboardLimit)
            entries = storage.entries
        } catch { issue = "Pano öğesi kaydedilemedi." }
    }

    func checkInbox() {
        guard let storage else { return }
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: storage.inbox, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles])
        } catch {
            issue = "Gelen ekran görüntüleri klasörü okunamadı."
            return
        }
        var current: [URL: InboxFile] = [:]
        for url in urls {
            guard ["png", "jpg", "jpeg", "heic", "tiff"].contains(url.pathExtension.lowercased()),
                  let info = try? url.resourceValues(forKeys: Set(keys)),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size > 0, let modified = info.contentModificationDate else { continue }
            current[url] = .init(size: size, modified: modified)
        }
        capturedThisRun.formIntersection(current.keys)
        failed.formIntersection(current.keys)
        let ready = current.filter { url, state in
            sources[url] == state && !capturedThisRun.contains(url) && !failed.contains(url)
        }.sorted { first, second in
            if first.value.modified == second.value.modified { return first.key.path < second.key.path }
            return first.value.modified < second.value.modified
        }
        for (url, state) in ready {
            if state.size > History.maxItemBytes {
                issue = "Bir ekran görüntüsü 96 MB sınırını aştı ve gelen klasöründe kaldı."
                failed.insert(url)
                continue
            }
            do {
                let data = try Data(contentsOf: url)
                let info = try url.resourceValues(forKeys: Set(keys))
                guard info.fileSize == state.size, info.contentModificationDate == state.modified else { continue }
                let entry = try storage.addScreenshot(data, from: url, limit: screenshotLimit)
                capturedThisRun.insert(url)
                entries = storage.entries
                if autoCopy, Date().timeIntervalSince(state.modified) < 30 { _ = copy(entry, shot: true) }
                do { try FileManager.default.removeItem(at: url) }
                catch { issue = "Görüntü arşivlendi. Gelen klasöründeki kopya kaldırılamadı." }
            } catch {
                if Date().timeIntervalSince(state.modified) >= 5 {
                    issue = "Bir ekran görüntüsü okunamadı ve gelen klasöründe kaldı."
                    failed.insert(url)
                }
            }
        }
        for (url, state) in current where sources[url] != state { failed.remove(url) }
        sources = current
    }

    func copy(_ entry: Entry, shot: Bool = false) -> Bool {
        guard let storage else { return false }
        do {
            let items = try storage.clipboardData(for: entry)
            guard Pasteboard.write(items, to: board) else {
                issue = "Öğe panoya alınamadı."
                return false
            }
            seen = board.changeCount
            notify(shot ? "Ekran görüntüsü hazır · ⌘V" : "Panoya alındı · ⌘V ile yapıştırın")
            return true
        } catch {
            issue = "Öğe panoya alınamadı. Arşiv dosyası okunamadı."
            return false
        }
    }

    func preview(_ entry: Entry) -> NSImage? {
        guard entry.image else { return nil }
        let key = entry.id as NSUUID
        if let image = thumbnails.object(forKey: key) { return image }
        guard let image = storage?.thumbnail(entry) else { return nil }
        thumbnails.setObject(image, forKey: key)
        return image
    }

    func setLimit(_ kind: HistoryKind, value: Int) {
        guard (1...500).contains(value), let storage else { return }
        do {
            try storage.trim(kind, limit: value)
            entries = storage.entries
            if kind == .clipboard { clipboardLimit = value } else { screenshotLimit = value }
            defaults.set(value, forKey: kind == .clipboard ? "clipboardLimit" : "screenshotLimit")
            notify("Geçmiş sınırı kaydedildi.")
        } catch { issue = "Geçmiş sınırı kaydedilemedi." }
    }

    func remove(_ entry: Entry) {
        do {
            try storage?.remove(entry.id)
            entries = storage?.entries ?? []
            thumbnails.removeObject(forKey: entry.id as NSUUID)
        } catch { issue = "Öğe silinemedi." }
    }

    func copyInboxPath() {
        guard let storage else { return }
        board.clearContents()
        guard board.setString(storage.inbox.path, forType: .string) else {
            issue = "Klasör yolu panoya alınamadı."
            return
        }
        seen = board.changeCount
        notify("Klasör yolu panoya alındı.")
    }

    func takeScreenshot(selection: Bool) {
        guard let storage, !captureRunning else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            issue = "Kiriş ile çekim için Sistem Ayarları > Gizlilik ve Güvenlik > Ekran Kaydı bölümünden izin verin. macOS’un kendi kısayolları için Ayarlar’daki klasör kurulumunu kullanabilirsiniz."
            return
        }
        captureWillStart?()
        captureRunning = true
        let target = storage.inbox.appending(path: UUID().uuidString + ".png")
        Task { @MainActor [self] in
            try? await Task.sleep(for: .milliseconds(220))
            let tool = Process()
            tool.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            tool.arguments = (selection ? ["-i"] : ["-m"]) + ["-x", "-tpng", target.path]
            tool.standardOutput = FileHandle.nullDevice
            tool.standardError = FileHandle.nullDevice
            tool.terminationHandler = { [weak self] process in
                let status = process.terminationStatus
                Task { @MainActor in
                    guard let self else { return }
                    self.captureRunning = false
                    if FileManager.default.fileExists(atPath: target.path) {
                        self.checkInbox()
                    } else if !selection || status != 0 {
                        self.issue = "Ekran görüntüsü kaydedilemedi. Ekran kaydı iznini kontrol edin."
                    }
                }
            }
            do { try tool.run() }
            catch {
                captureRunning = false
                issue = "macOS ekran görüntüsü aracı başlatılamadı."
            }
        }
    }

    private func updateMetrics() {
        let sample = sampler.sample()
        metrics = sample
        metricsChanged?(sample)
    }

    func providerLogin(_ provider: Provider) {
        guard let storage else { return }
        do { try provider.openLogin(root: storage.root) }
        catch { issue = error.localizedDescription }
    }

    func refreshCodex() {
        guard !codexLoading, let root = storage?.root else { return }
        codexLoading = true
        codexStatus = "Codex oturumu okunuyor…"
        Task {
            let result = await Task.detached(priority: .utility) {
                Result { try CodexUsage.load(root: root) }
            }.value
            codexLoading = false
            switch result {
            case .success(let snapshot):
                codex = snapshot
                defaults.set(true, forKey: "codexEnabled")
                codexStatus = snapshot.fiveHour == nil && snapshot.weekly == nil
                    ? "Codex bu hesap için 5 saatlik veya haftalık pencere bildirmedi."
                    : "Codex kullanım verisi alındı."
            case .failure(let error):
                codex = nil
                codexStatus = error.localizedDescription
            }
        }
    }

    func refreshClaude() {
        guard let root = storage?.root else { return }
        let snapshot = ClaudeBridge(root: root).snapshot()
        if claude != snapshot { claude = snapshot }
        if snapshot != nil, claudeStatus != "Claude Code’un son bildirdiği kullanım." {
            claudeStatus = "Claude Code’un son bildirdiği kullanım."
        }
    }

    func setClaudeBridge(_ enabled: Bool) {
        guard let root = storage?.root else { return }
        do {
            let bridge = ClaudeBridge(root: root)
            if enabled { try bridge.install() } else { try bridge.uninstall() }
            refreshClaude()
            claudeStatus = enabled ? "Claude Code’u yeniden açın. İlk yanıttan sonra limit burada görünür."
                : "Claude Code veri paylaşımı kaldırıldı."
        } catch { issue = error.localizedDescription }
    }

    func dismissIssue() { issue = "" }

    private func notify(_ text: String) {
        message = text
        let revision = UUID()
        messageRevision = revision
        Task {
            try? await Task.sleep(for: .seconds(3))
            if messageRevision == revision { message = "" }
        }
    }
}
