import AppKit
import SwiftUI

enum DeskSection: String, CaseIterable, Identifiable {
    case overview = "Genel bakış"
    case clipboard = "Pano"
    case screenshots = "Ekran görüntüleri"
    case usage = "Yapay zekâ limitleri"
    case settings = "Ayarlar"

    var id: Self { self }
    var icon: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .clipboard: "clipboard"
        case .screenshots: "camera.viewfinder"
        case .usage: "gauge.with.dots.needle.bottom.50percent"
        case .settings: "gearshape"
        }
    }
}

private let brand = Color(nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        ? NSColor(red: 0.42, green: 0.86, blue: 0.72, alpha: 1)
        : NSColor(red: 0.04, green: 0.42, blue: 0.35, alpha: 1)
})
private let surface = Color.primary.opacity(0.045)

struct MainView: View {
    @ObservedObject var model: DeskModel
    @State private var search = ""
    @State private var pendingRemoval: Entry?

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 10) {
                    Image(systemName: "square.stack.3d.up.fill")
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(brand)
                        .font(.title2)
                    Text("Kiriş").font(.system(size: 24, weight: .semibold, design: .rounded))
                }
                .padding(.bottom, 10)
                ForEach(DeskSection.allCases) { page in
                    Button {
                        model.route = page
                        search = ""
                    } label: {
                        Label(page.rawValue, systemImage: page.icon)
                            .font(.system(size: 13, weight: model.route == page ? .semibold : .medium))
                            .foregroundStyle(model.route == page ? brand : Color.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 8).padding(.horizontal, 9)
                            .background(model.route == page ? brand.opacity(0.1) : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(model.route == page ? .isSelected : [])
                }
                Spacer()
                Text("⌃⌥K  Hızlı panel")
                    .font(.callout.monospaced()).foregroundStyle(.secondary)
            }
            .padding(20)
            .frame(width: 205)
            .background(.regularMaterial)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    Text(model.route.rawValue).font(.system(size: 31, weight: .semibold, design: .rounded))
                        .accessibilityAddTraits(.isHeader)
                    if !model.issue.isEmpty {
                        HStack(alignment: .top) {
                            Label(model.issue, systemImage: "exclamationmark.circle")
                            Spacer()
                            Button { model.dismissIssue() } label: { Image(systemName: "xmark") }
                                .buttonStyle(.plain).accessibilityLabel("Bildirimi kapat")
                        }
                        .padding(12).background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if !model.message.isEmpty {
                        Label(model.message, systemImage: "checkmark.circle.fill").foregroundStyle(brand)
                    }
                    switch model.route {
                    case .overview: overview
                    case .clipboard: history(.clipboard)
                    case .screenshots: history(.screenshot)
                    case .usage: UsageView(model: model)
                    case .settings: SettingsView(model: model)
                    }
                }
                .padding(30)
                .frame(maxWidth: 850, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 690, minHeight: 470)
        .tint(brand)
        .alert("Öğe kalıcı olarak silinsin mi?", isPresented: Binding(
            get: { pendingRemoval != nil }, set: { if !$0 { pendingRemoval = nil } }
        ), presenting: pendingRemoval) { entry in
            Button("Sil", role: .destructive) { model.remove(entry); pendingRemoval = nil }
            Button("Vazgeç", role: .cancel) { pendingRemoval = nil }
        } message: { _ in Text("Öğe Kiriş geçmişinden ve yerel arşivden kaldırılacak.") }
    }

    private var overview: some View {
        VStack(alignment: .leading, spacing: 22) {
            LiveMetrics(sample: model.metrics)
            HStack(spacing: 12) {
                Button { model.takeScreenshot(selection: true) } label: {
                    Label("Alan yakala", systemImage: "viewfinder")
                }.buttonStyle(.borderedProminent)
                Button { model.takeScreenshot(selection: false) } label: {
                    Label("Ana ekranı yakala", systemImage: "display")
                }
            }
            .disabled(model.captureRunning)
            ForEach(HistoryKind.allCases, id: \.self) { kind in
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(kind.title).font(.headline)
                        Spacer()
                        Button("Tümünü gör") { model.route = kind == .clipboard ? .clipboard : .screenshots }
                            .buttonStyle(.link)
                    }
                    let latest = model.entries.filter { $0.kind == kind }.prefix(2)
                    if latest.isEmpty { EmptyHistory(kind: kind) }
                    ForEach(latest) { entry in EntryRow(entry: entry, model: model, compact: true) }
                }
            }
        }
    }

    private func history(_ kind: HistoryKind) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Geçmişte ara", text: $search).textFieldStyle(.roundedBorder)
                if kind == .screenshot {
                    Button("Alan yakala") { model.takeScreenshot(selection: true) }.disabled(model.captureRunning)
                }
            }
            let relevant = model.entries.filter {
                $0.kind == kind && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)
                    || $0.originalName?.localizedCaseInsensitiveContains(search) == true)
            }
            if relevant.isEmpty {
                if search.isEmpty { EmptyHistory(kind: kind) }
                else { Text("Aramanıza uyan öğe yok.").foregroundStyle(.secondary) }
            }
            LazyVStack(spacing: 8) {
                ForEach(relevant) { entry in
                    EntryRow(entry: entry, model: model, compact: false)
                        .contextMenu {
                            Button("Panoya al") { _ = model.copy(entry) }
                            if kind == .screenshot, let url = model.storage?.file(entry) {
                                Button("Finder’da göster") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                            }
                            Button("Sil…", role: .destructive) { pendingRemoval = entry }
                        }
                }
            }
        }
    }
}

struct PanelView: View {
    @ObservedObject var model: DeskModel
    let close: () -> Void
    let open: (DeskSection) -> Void
    @State private var kind: HistoryKind = .clipboard

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Kiriş", systemImage: "square.stack.3d.up.fill")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                    .foregroundStyle(brand)
                Spacer()
                Button { model.takeScreenshot(selection: true) } label: { Image(systemName: "viewfinder") }
                    .help("Alan yakala · ⌥⇧4").accessibilityLabel("Alan yakala")
                Button { open(.settings) } label: { Image(systemName: "gearshape") }
                    .help("Ayarlar").accessibilityLabel("Ayarlar")
            }
            .buttonStyle(.borderless)
            Picker("Geçmiş", selection: $kind) {
                ForEach(HistoryKind.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            let items = model.entries.filter { $0.kind == kind }
            if items.isEmpty {
                EmptyHistory(kind: kind)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(items) { EntryRow(entry: $0, model: model, compact: true, copied: close) }
                    }
                }
                .defaultScrollAnchor(.top)
            }
            Divider()
            if !model.issue.isEmpty {
                Text(model.issue).font(.caption).foregroundStyle(.orange).lineLimit(3)
            }
            HStack {
                Text("CPU \(metricPercent(model.metrics?.cpu))")
                Spacer()
                Text("RAM \(metricPercent(model.metrics?.memoryPercent))")
                Spacer()
                Button("Pencereyi aç") { open(.overview) }.buttonStyle(.link)
            }
            .font(.callout).monospacedDigit()
        }
        .padding(15)
        .frame(width: 385, height: 420)
        .tint(brand)
        .onExitCommand(perform: close)
    }
}

private struct EntryRow: View {
    let entry: Entry
    @ObservedObject var model: DeskModel
    let compact: Bool
    var copied: () -> Void = {}

    var body: some View {
        Button {
            if model.copy(entry) { copied() }
        } label: {
            HStack(spacing: 11) {
                Group {
                    if let preview = model.preview(entry) {
                        Image(nsImage: preview).resizable().scaledToFill()
                    } else {
                        Image(systemName: entry.image ? "photo" : "doc.on.clipboard")
                            .foregroundStyle(brand).font(.title3)
                    }
                }
                .frame(width: compact ? 48 : 90, height: compact ? 36 : 62)
                .background(brand.opacity(0.09))
                .clipShape(RoundedRectangle(cornerRadius: 6))
                VStack(alignment: .leading, spacing: 4) {
                    Text(entry.title).lineLimit(2).font(.callout.weight(.medium))
                    Text(entry.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "doc.on.doc").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(8).background(surface, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Panoya alır. Hedef uygulamada Command V ile yapıştırabilirsiniz.")
        .help("Panoya al")
    }
}

private struct EmptyHistory: View {
    let kind: HistoryKind
    var body: some View {
        Label(kind == .clipboard ? "Bir şey kopyaladığınızda burada görünür." :
                "İlk ekran görüntünüz burada görünecek.", systemImage: kind.icon)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14).background(surface, in: RoundedRectangle(cornerRadius: 10))
    }
}

func metricPercent(_ fraction: Double?) -> String {
    guard let fraction else { return "—" }
    return "%\(Int((fraction * 100).rounded()))"
}

private struct LiveMetrics: View {
    let sample: SystemSample?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                meter("CPU", value: sample?.cpu, icon: "cpu")
                meter("Bellek", value: sample?.memoryPercent, icon: "memorychip",
                      details: sample?.memoryUsed.map {
                          String(format: "%.1f GiB", Double($0) / 1_073_741_824)
                      })
            }
            if let date = sample?.date {
                Text("Son ölçüm \(date.formatted(date: .omitted, time: .standard))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    func meter(_ name: String, value: Double?, icon: String, details: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(name, systemImage: icon).foregroundStyle(brand).font(.callout.weight(.semibold))
            HStack(alignment: .firstTextBaseline) {
                Text(metricPercent(value)).font(.system(size: 33, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                if let details { Text(details).foregroundStyle(.secondary).font(.caption) }
            }
            if let value { ProgressView(value: value).accessibilityLabel(name) }
            else { Text("Ölçüm bekleniyor").font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct SettingsView: View {
    @ObservedObject var model: DeskModel
    @State private var clipboard = 10
    @State private var screenshots = 20
    @State private var approveTrim = false

    private var removed: Int {
        max(0, model.entries.filter { $0.kind == .clipboard }.count - clipboard) +
        max(0, model.entries.filter { $0.kind == .screenshot }.count - screenshots)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            group("Geçmiş") {
                Toggle("Pano değişikliklerini kaydet", isOn: $model.clipboardEnabled)
                Stepper("Pano öğesi sınırı · \(clipboard)", value: $clipboard, in: 1...500)
                Stepper("Ekran görüntüsü sınırı · \(screenshots)", value: $screenshots, in: 1...500)
                Button("Sınırları kaydet") {
                    if removed > 0 { approveTrim = true } else { save() }
                }
                .disabled(clipboard == model.clipboardLimit && screenshots == model.screenshotLimit)
            }
            group("Ekran görüntüleri") {
                Toggle("Yeni ekran görüntüsünü otomatik olarak panoya al", isOn: $model.autoCopy)
                Text("Yeni çekim, panodaki mevcut içeriğin yerini alır. Ardından destekleyen bir uygulamada ⌘V ile yapıştırabilirsiniz.")
                    .foregroundStyle(.secondary)
                Text("Kiriş kısayolları")
                    .font(.callout.weight(.semibold))
                Text("⌥⇧4  Alan veya pencere yakala    ⌥⇧3  Ana ekranı yakala")
                    .font(.callout.monospaced())
                Text("macOS kısayollarını kullanmak için ⌘⇧5 tuşlarına basın. Seçenekler → Diğer Konum’da aşağıdaki klasörü seçin ve Kayan Küçük Resmi Göster’i kapatın. Finder konum alanında ⇧⌘G ve ⌘V ile yolu açabilirsiniz.")
                    .foregroundStyle(.secondary)
                if let storage = model.storage {
                    HStack {
                        Button("Klasör yolunu kopyala") { model.copyInboxPath() }
                        Button("Arşivi göster") { NSWorkspace.shared.open(storage.screenshots) }
                    }
                }
                Link("Apple ekran görüntüsü seçenekleri", destination: URL(string: "https://support.apple.com/guide/mac-help/mh26782/mac")!)
            }
            group("Klavye ve depolama") {
                Text("⌃⌥K  Hızlı panel    ⌘C  Kopyala    ⌘V  Yapıştır")
                    .font(.callout.monospaced())
                Text("Kiriş açıkken yeni öğeler yerel geçmişe alınır. Şifre yöneticilerinin gizli olarak işaretlediği pano içeriği atlanır.")
                    .foregroundStyle(.secondary)
                if let location = model.storage?.root {
                    Button("Kiriş veri klasörünü göster") { NSWorkspace.shared.open(location) }
                }
            }
        }
        .onAppear { clipboard = model.clipboardLimit; screenshots = model.screenshotLimit }
        .alert("\(removed) eski öğe silinsin mi?", isPresented: $approveTrim) {
            Button("Sınırları uygula", role: .destructive, action: save)
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Sınırları aşan en eski öğeler yerel arşivden kalıcı olarak silinecek.")
        }
    }

    private func save() {
        model.setLimit(.clipboard, value: clipboard)
        model.setLimit(.screenshot, value: screenshots)
    }

    private func group<Content: View>(_ name: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text(name).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct UsageView: View {
    @ObservedObject var model: DeskModel
    @State private var authorizeClaude = false

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            ForEach(Provider.allCases) { provider in
                let data = provider == .codex ? model.codex : model.claude
                VStack(alignment: .leading, spacing: 12) {
                    Text(provider.title).font(.headline).accessibilityAddTraits(.isHeader)
                    Text(provider == .codex ? model.codexStatus : model.claudeStatus)
                        .foregroundStyle(.secondary)
                    if let data {
                        quota("5 saat", data.fiveHour)
                        quota("7 gün", data.weekly)
                        Text("Son güncelleme \(data.readAt.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button("Oturum aç") { model.providerLogin(provider) }
                        if provider == .codex {
                            Button("Yenile") { model.refreshCodex() }.disabled(model.codexLoading)
                        } else {
                            Button("Veri paylaşımını etkinleştir") { authorizeClaude = true }
                            Button("Bağlantıyı kaldır") { model.setClaudeBridge(false) }
                        }
                        Link("Kurulum", destination: provider.docs)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(15).background(surface, in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .alert("Claude Code limitleri Kiriş’te gösterilsin mi?", isPresented: $authorizeClaude) {
            Button("Etkinleştir") { model.setClaudeBridge(true) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Claude Code ayarlarına bir durum satırı komutu eklenir. Kiriş yalnızca limit yüzdelerini ve yenilenme zamanlarını yerel olarak kaydeder.")
        }
    }

    private func quota(_ title: String, _ value: QuotaWindow?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let value, value.reset.map({ $0 > Date() }) ?? true {
                Text("\(title) · %\(value.remaining) kaldı").monospacedDigit()
                ProgressView(value: Double(value.remaining), total: 100).accessibilityLabel("\(title) kalan limit")
                if let reset = value.reset {
                    Text("Yenilenme \(reset.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text(value == nil ? "\(title) · Veri yok" : "\(title) · Yeni veri bekleniyor")
                    .foregroundStyle(.secondary)
            }
        }
    }
}
