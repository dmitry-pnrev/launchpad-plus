import AppKit

let russian = CommandLine.arguments.last == "ru"
let size = NSSize(width: 1600, height: 470)
let bounds = NSRect(origin: .zero, size: size)
let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 470,
    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
    colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}
NSGradient(colors: [color(0.033,0.06,0.14), color(0.08,0.12,0.29), color(0.21,0.13,0.44)])!
    .draw(in: bounds, angle: 8)
for (x,y,r,c) in [(260,390,580,color(0.06,0.65,0.86,0.37)), (1390,60,640,color(0.49,0.29,1,0.64))] {
    NSGradient(starting: c, ending: c.withAlphaComponent(0))!.draw(
        fromCenter: NSPoint(x:x,y:y), radius:0, toCenter:NSPoint(x:x,y:y), radius:CGFloat(r), options:[])
}
for i in 0..<15 {
    let curve = NSBezierPath()
    curve.move(to: NSPoint(x: 635, y: -135-i*13))
    curve.curve(to: NSPoint(x: 1680, y: 470-i*17), controlPoint1: NSPoint(x: 1370, y: 270-i*20),
                controlPoint2: NSPoint(x: 1350+i*19, y: -90))
    color(0.57,0.88,1,0.18).setStroke()
    curve.lineWidth = 1.3
    curve.stroke()
}
let icon = NSImage(contentsOfFile: "docs/icon.png")!
icon.draw(in: NSRect(x: 63, y: 39, width: 392, height: 392))
func label(_ title: String, x: CGFloat, y: CGFloat, size: CGFloat, weight: NSFont.Weight,
           ink: NSColor, spacing: CGFloat) {
    (title as NSString).draw(at: NSPoint(x:x,y:y), withAttributes: [
        .font: NSFont.systemFont(ofSize: size, weight: weight), .kern: spacing, .foregroundColor: ink
    ])
}
label(russian ? "ЛАУНЧЕР  /  macOS 26+" : "LAUNCHER  /  macOS 26+", x:486,y:335,size:25,weight:.semibold,ink:color(0.44,0.93,0.96),spacing:4)
label("Launchpad Plus",x:478,y:185,size:118,weight:.bold,ink:.white,spacing:-4)
label(russian ? "Вкладки, папки и быстрый поиск на двух языках" : "Tabs, folders and fast bilingual search",x:486,y:119,size:40,weight:.regular,ink:color(0.81,0.88,1),spacing:0)
NSGraphicsContext.restoreGraphicsState()
try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: russian ? "docs/ru/banner.png" : "docs/banner.png"))
