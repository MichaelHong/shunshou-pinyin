import AppKit

let destinations = CommandLine.arguments.dropFirst()
guard destinations.count == 3 else { exit(2) }
let paths = Array(destinations)
let iconset = URL(fileURLWithPath: paths[2]).appendingPathComponent("Shunshou.iconset")
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

let brandBlue = NSColor(srgbRed: 0.027, green: 0.223, blue: 0.940, alpha: 1)

func drawHand(in rect: NSRect, color: NSColor) {
    func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
        NSPoint(x: rect.minX + x * rect.width / 100, y: rect.minY + y * rect.height / 100)
    }
    let mark = NSBezierPath()
    mark.lineWidth = rect.width * 0.13
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round

    mark.move(to: point(22, 18))
    mark.curve(to: point(80, 7), controlPoint1: point(42, 17), controlPoint2: point(65, 12))
    mark.move(to: point(23, 42))
    mark.curve(to: point(80, 36), controlPoint1: point(43, 41), controlPoint2: point(64, 38))
    mark.move(to: point(7, 67))
    mark.curve(to: point(93, 59), controlPoint1: point(36, 66), controlPoint2: point(69, 62))
    mark.move(to: point(56, 17))
    mark.curve(to: point(52, 74), controlPoint1: point(56, 35), controlPoint2: point(54, 59))
    mark.curve(to: point(47, 91), controlPoint1: point(51, 82), controlPoint2: point(50, 89))
    mark.curve(to: point(31, 93), controlPoint1: point(44, 95), controlPoint2: point(36, 94))

    color.setStroke()
    mark.stroke()
}

func bitmap(for image: NSImage) throws -> NSBitmapImageRep {
    guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else {
        throw CocoaError(.fileWriteUnknown)
    }
    return bitmap
}

func writePNG(_ image: NSImage, to url: URL) throws {
    guard let png = try bitmap(for: image).representation(using: .png, properties: [:]) else {
        throw CocoaError(.fileWriteUnknown)
    }
    try png.write(to: url)
}

for dimension in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let pixels = dimension * scale
        let w = CGFloat(pixels)
        let image = NSImage(size: NSSize(width: w, height: w), flipped: true) { rect in
            let badge = rect.insetBy(dx: w * 0.08, dy: w * 0.08)
            NSColor(srgbRed: 0.986, green: 0.990, blue: 1, alpha: 1).setFill()
            NSBezierPath(roundedRect: badge, xRadius: w * 0.19, yRadius: w * 0.19).fill()
            drawHand(in: rect.insetBy(dx: w * 0.24, dy: w * 0.24), color: brandBlue)
            return true
        }
        let name = "icon_\(dimension)x\(dimension)\(scale == 2 ? "@2x" : "").png"
        try writePNG(image, to: iconset.appendingPathComponent(name))
    }
}
let brandMark = NSImage(size: NSSize(width: 256, height: 256), flipped: true) { rect in
    drawHand(in: rect.insetBy(dx: 11, dy: 11), color: brandBlue)
    return true
}
try writePNG(brandMark, to: URL(fileURLWithPath: paths[0]).appendingPathComponent("ShunshouMark.png"))

let menuSize = NSSize(width: 18, height: 18)
let menu = NSImage(size: menuSize)
for scale in [1.0, 2.0] {
    let size = NSSize(width: menuSize.width * scale, height: menuSize.height * scale)
    let icon = NSImage(size: size, flipped: true) { rect in
        drawHand(in: rect.insetBy(dx: 1.7 * scale, dy: 1.7 * scale), color: .black)
        return true
    }
    let rep = try bitmap(for: icon)
    rep.size = menuSize
    menu.addRepresentation(rep)
}
guard let menuData = menu.tiffRepresentation else { exit(3) }
try menuData.write(to: URL(fileURLWithPath: paths[1]).appendingPathComponent("InputMenu.tiff"))
let iconFile = URL(fileURLWithPath: paths[0]).appendingPathComponent("Shunshou.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", iconFile.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0 else { exit(iconutil.terminationStatus) }
let inputIcon = URL(fileURLWithPath: paths[1]).appendingPathComponent("Shunshou.icns")
try? FileManager.default.removeItem(at: inputIcon)
try FileManager.default.copyItem(at: iconFile, to: inputIcon)
