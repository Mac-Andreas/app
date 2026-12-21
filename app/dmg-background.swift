import AppKit

let args = CommandLine.arguments
guard args.count == 3, let scale = Double(args[2]) else {
  FileHandle.standardError.write("usage: dmg-background.swift OUT.png SCALE\n".data(using: .utf8)!)
  exit(2)
}
let w = 660.0, h = 400.0
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(w * scale), pixelsHigh: Int(h * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = NSSize(width: w, height: h)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

NSGradient(colors: [NSColor(white: 0.98, alpha: 1), NSColor(white: 0.91, alpha: 1)])!
  .draw(in: NSRect(x: 0, y: 0, width: w, height: h), angle: -90)

let y = h - 190.0
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: 262, y: y))
arrow.line(to: NSPoint(x: 382, y: y))
arrow.lineWidth = 6
arrow.lineCapStyle = .round
NSColor(calibratedRed: 0.27, green: 0.55, blue: 0.95, alpha: 1).setStroke()
arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: 404, y: y))
head.line(to: NSPoint(x: 380, y: y + 16))
head.line(to: NSPoint(x: 380, y: y - 16))
head.close()
NSColor(calibratedRed: 0.27, green: 0.55, blue: 0.95, alpha: 1).setFill()
head.fill()

let para = NSMutableParagraphStyle()
para.alignment = .center
let title: [NSAttributedString.Key: Any] = [
  .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
  .foregroundColor: NSColor(white: 0.15, alpha: 1), .paragraphStyle: para,
]
let note: [NSAttributedString.Key: Any] = [
  .font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor(white: 0.40, alpha: 1), .paragraphStyle: para,
]
("Drag MacAndreas to Applications" as NSString).draw(in: NSRect(x: 0, y: 64, width: w, height: 28), withAttributes: title)
("Then open it from Applications, and compile your game from its Build tab." as NSString)
  .draw(in: NSRect(x: 0, y: 40, width: w, height: 20), withAttributes: note)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[1]))
