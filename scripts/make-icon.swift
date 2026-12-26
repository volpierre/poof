// Draws Resources/AppIcon.icns. Run from the project folder: swift scripts/make-icon.swift
import AppKit

func draw(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels, pixelsHigh: pixels, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(pixels) / 1024
    NSGraphicsContext.current!.cgContext.scaleBy(x: scale, y: scale)

    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 186, yRadius: 186)
    NSGradient(starting: NSColor(srgbRed: 1.0, green: 0.47, blue: 0.36, alpha: 1),
               ending: NSColor(srgbRed: 0.86, green: 0.16, blue: 0.27, alpha: 1))!.draw(in: tile, angle: -90)

    // A puff of smoke, with a few bits flying off.
    NSColor.white.setFill()
    for (x, y, r) in [(512, 500, 170), (365, 470, 115), (660, 465, 120), (430, 610, 120), (600, 610, 125),
                      (450, 390, 105), (585, 385, 105),
                      (255, 640, 34), (330, 745, 24), (770, 650, 36), (705, 765, 26), (512, 800, 30),
                      (235, 340, 24), (795, 335, 26)] as [(CGFloat, CGFloat, CGFloat)] {
        NSBezierPath(ovalIn: NSRect(x: x - r, y: y - r, width: r * 2, height: r * 2)).fill()
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(UUID().uuidString).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    try draw(size).write(to: set.appendingPathComponent("icon_\(size)x\(size).png"))
    try draw(size * 2).write(to: set.appendingPathComponent("icon_\(size)x\(size)@2x.png"))
}
let tool = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"),
                           arguments: ["-c", "icns", set.path, "-o", "Resources/AppIcon.icns"])
tool.waitUntilExit()
try FileManager.default.removeItem(at: set)
