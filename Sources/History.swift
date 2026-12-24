import AppKit
import Foundation
import Darwin
import ImageIO
import UniformTypeIdentifiers

enum HistoryKind: String, Codable, CaseIterable {
    case clipboard, screenshot
    var title: String { self == .clipboard ? "Pano" : "Ekran görüntüleri" }
    var icon: String { self == .clipboard ? "clipboard" : "camera.viewfinder" }
}

struct Representation: Codable, Equatable {
    let type: String
    let bytes: Data
}

struct Entry: Codable, Identifiable {
    let id: UUID
    let kind: HistoryKind
    let date: Date
    let title: String
    let image: Bool
    let originalName: String?
}

func secureFolder(_ url: URL) throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                           attributes: [.posixPermissions: 0o700])
    let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
    guard values.isDirectory == true, values.isSymbolicLink != true else {
        throw CocoaError(.fileWriteInvalidFileName)
    }
}

func privateWrite(_ data: Data, to url: URL) throws {
    let pending = url.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).tmp")
    let descriptor = open(pending.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR)
    guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    defer { try? FileManager.default.removeItem(at: pending) }
    let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    try handle.write(contentsOf: data)
    try handle.close()
    guard rename(pending.path, url.path) == 0 else {
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}

final class History {
    static let root = URL.applicationSupportDirectory.appending(path: "Kiris", directoryHint: .isDirectory)
    static let maxItemBytes = 96 * 1_024 * 1_024
    let root: URL
    let inbox: URL
    let screenshots: URL
    private let clips: URL
    private var index: URL { root.appending(path: "History.json") }
    private let fm = FileManager.default
    private(set) var entries: [Entry]

    init(root: URL = History.root) throws {
        self.root = root
        inbox = root.appending(path: "Gelen Ekran Görüntüleri", directoryHint: .isDirectory)
        screenshots = root.appending(path: "Ekran Görüntüleri", directoryHint: .isDirectory)
        clips = root.appending(path: "Pano Öğeleri", directoryHint: .isDirectory)
        for location in [root, inbox, screenshots, clips] { try secureFolder(location) }
        let index = root.appending(path: "History.json")
        if fm.fileExists(atPath: index.path) {
            entries = try JSONDecoder().decode([Entry].self, from: Data(contentsOf: index))
        } else {
            entries = []
        }
        try? excludeFromBackup()
        discardOrphans()
    }

    private func excludeFromBackup() throws {
        var folder = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
    }

    func file(_ entry: Entry) -> URL {
        let folder = entry.kind == .clipboard ? clips : screenshots
        return folder.appending(path: entry.id.uuidString + (entry.kind == .clipboard ? ".plist" : ".png"))
    }

    func clipboardData(for entry: Entry) throws -> [[Representation]] {
        let data = try Data(contentsOf: file(entry))
        if entry.kind == .clipboard {
            return try PropertyListDecoder().decode([[Representation]].self, from: data)
        }
        var parts = [Representation(type: NSPasteboard.PasteboardType.png.rawValue, bytes: data)]
        if let tiff = NSImage(data: data)?.tiffRepresentation {
            parts.append(Representation(type: NSPasteboard.PasteboardType.tiff.rawValue, bytes: tiff))
        }
        return [parts]
    }

    static func preview(from data: Data) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 300
              ] as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: .zero)
    }

    func thumbnail(_ entry: Entry) -> NSImage? {
        guard entry.image else { return nil }
        if entry.kind == .screenshot {
            guard let data = try? Data(contentsOf: file(entry)) else { return nil }
            return Self.preview(from: data)
        }
        let part = (try? clipboardData(for: entry))?.lazy.flatMap { $0 }.first {
            [.png, .tiff].contains(NSPasteboard.PasteboardType($0.type))
        }
        return part.flatMap { Self.preview(from: $0.bytes) }
    }

    func addClipboard(_ items: [[Representation]], limit: Int) throws {
        let part = items.lazy.flatMap { $0 }
        let image = part.contains { [.png, .tiff].contains(NSPasteboard.PasteboardType($0.type)) }
        let text = part.first { $0.type == NSPasteboard.PasteboardType.string.rawValue }
            .flatMap { String(data: $0.bytes, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let files = part.filter { $0.type == NSPasteboard.PasteboardType.fileURL.rawValue }
        let name = files.first.flatMap { String(data: $0.bytes, encoding: .utf8) }
            .flatMap { URL(string: $0)?.lastPathComponent }
        let title = [text, name, image ? "Kopyalanan görsel" : nil, "Kopyalanan içerik"]
            .compactMap { $0 }.first { !$0.isEmpty } ?? "Pano öğesi"
        let entry = Entry(id: UUID(), kind: .clipboard, date: .now,
                          title: String(title.prefix(260)), image: image, originalName: nil)
        let previous = entries.first(where: { $0.kind == .clipboard })
        if let previous, (try? clipboardData(for: previous)) == items { return }
        let encoder = PropertyListEncoder()
        try append(entry, data: encoder.encode(items), limit: limit)
    }

    @discardableResult
    func addScreenshot(_ data: Data, from source: URL, limit: Int) throws -> Entry {
        guard data.count <= Self.maxItemBytes,
              let input = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(input) == .statusComplete else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let output: Data
        if CGImageSourceGetType(input) == (UTType.png.identifier as CFString) {
            output = data
        } else {
            let png = NSMutableData()
            guard let image = CGImageSourceCreateImageAtIndex(input, 0, nil),
                  let target = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileReadCorruptFile) }
            CGImageDestinationAddImage(target, image, nil)
            guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
            output = png as Data
        }
        let entry = Entry(id: UUID(), kind: .screenshot, date: .now,
                          title: "Ekran görüntüsü", image: true, originalName: source.lastPathComponent)
        try append(entry, data: output, limit: limit)
        return entry
    }

    private func append(_ entry: Entry, data: Data, limit: Int) throws {
        try privateWrite(data, to: file(entry))
        do {
            let candidate = [entry] + entries
            let evicted = Set(candidate.filter { $0.kind == entry.kind }.dropFirst(limit).map(\.id))
            try commit(candidate.filter { !evicted.contains($0.id) })
        } catch {
            try? fm.removeItem(at: file(entry))
            throw error
        }
    }

    func trim(_ kind: HistoryKind, limit: Int) throws {
        let evicted = Set(entries.filter { $0.kind == kind }.dropFirst(limit).map(\.id))
        guard !evicted.isEmpty else { return }
        try commit(entries.filter { !evicted.contains($0.id) })
    }

    func remove(_ id: UUID) throws {
        try commit(entries.filter { $0.id != id })
    }

    private func commit(_ candidate: [Entry]) throws {
        let retained = Set(candidate.map(\.id))
        let obsolete = entries.filter { !retained.contains($0.id) }
        try privateWrite(JSONEncoder().encode(candidate), to: index)
        entries = candidate
        for entry in obsolete { try? fm.removeItem(at: file(entry)) }
    }

    private func discardOrphans() {
        for (kind, folder, ext) in [(HistoryKind.clipboard, clips, "plist"), (.screenshot, screenshots, "png")] {
            let live = Set(entries.filter { $0.kind == kind }.map(\.id))
            guard let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { continue }
            for url in files where url.pathExtension == ext {
                if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), !live.contains(id) {
                    try? fm.removeItem(at: url)
                }
            }
        }
    }
}

enum Pasteboard {
    static let ignored = Set(["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType",
        "org.nspasteboard.AutoGeneratedType", "com.agilebits.onepassword",
        "com.typeit4me.clipping", "de.petermaurer.TransientPasteboardType"])
    static let supported: [NSPasteboard.PasteboardType] = [.fileURL, .png, .tiff, .rtf, .html, .URL, .string]

    static func read(_ board: NSPasteboard) -> [[Representation]] {
        guard let items = board.pasteboardItems, !items.isEmpty,
              !items.contains(where: { $0.types.contains { ignored.contains($0.rawValue) } }) else { return [] }
        var size = 0
        var result: [[Representation]] = []
        for item in items {
            var parts: [Representation] = []
            for type in supported where item.types.contains(type) {
                guard let data = item.data(forType: type), !data.isEmpty else { continue }
                size += data.count
                guard size <= History.maxItemBytes else { return [] }
                parts.append(.init(type: type.rawValue, bytes: data))
            }
            // Some browsers expose JPEG/GIF without providing PNG/TIFF.
            if !parts.contains(where: { [NSPasteboard.PasteboardType.png.rawValue,
                                          NSPasteboard.PasteboardType.tiff.rawValue].contains($0.type) }),
               !item.types.contains(.fileURL),
               let source = item.types.first(where: { UTType($0.rawValue)?.conforms(to: .image) == true }),
               let bytes = item.data(forType: source) {
                guard bytes.count <= History.maxItemBytes - size else { return [] }
                if let tiff = NSImage(data: bytes)?.tiffRepresentation {
                    size += tiff.count
                    guard size <= History.maxItemBytes else { return [] }
                    parts.append(.init(type: NSPasteboard.PasteboardType.tiff.rawValue, bytes: tiff))
                }
            }
            if !parts.isEmpty { result.append(parts) }
        }
        return result
    }

    static func write(_ data: [[Representation]], to board: NSPasteboard) -> Bool {
        let items = data.compactMap { parts -> NSPasteboardItem? in
            let item = NSPasteboardItem()
            for part in parts { item.setData(part.bytes, forType: .init(part.type)) }
            return item.types.isEmpty ? nil : item
        }
        guard !items.isEmpty else { return false }
        board.clearContents()
        return board.writeObjects(items)
    }
}
