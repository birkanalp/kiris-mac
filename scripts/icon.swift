import AppKit

let folder = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        let tile = rect.insetBy(dx: rect.width * 0.08, dy: rect.width * 0.08)
        let path = NSBezierPath(roundedRect: tile, xRadius: rect.width * 0.21, yRadius: rect.height * 0.21)
        NSGradient(starting: NSColor(calibratedRed: 0.05, green: 0.29, blue: 0.25, alpha: 1),
                   ending: NSColor(calibratedRed: 0.12, green: 0.56, blue: 0.43, alpha: 1))?.draw(in: path, angle: 45)
        let blocks = [
            CGRect(x: 0.26, y: 0.57, width: 0.48, height: 0.13),
            CGRect(x: 0.31, y: 0.40, width: 0.38, height: 0.10),
            CGRect(x: 0.38, y: 0.25, width: 0.24, height: 0.08)
        ]
        for block in blocks {
            let bar = CGRect(x: block.minX * rect.width, y: block.minY * rect.height,
                             width: block.width * rect.width, height: block.height * rect.height)
            NSColor(calibratedRed: 0.91, green: 0.98, blue: 0.85, alpha: 1).setFill()
            NSBezierPath(roundedRect: bar, xRadius: bar.height / 3, yRadius: bar.height / 3).fill()
        }
        return true
    }
    guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
    if [16, 32, 128, 256, 512].contains(size) {
        try png.write(to: folder.appending(path: "icon_\(size)x\(size).png"))
    }
    if [32, 64, 256, 512, 1024].contains(size) {
        try png.write(to: folder.appending(path: "icon_\(size / 2)x\(size / 2)@2x.png"))
    }
}
