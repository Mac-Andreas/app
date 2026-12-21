import AppKit
let out = CommandLine.arguments[1]
let px = Int(CommandLine.arguments[2])!
let share = CGFloat(Double(CommandLine.arguments[3])!)
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)!
let s = CGFloat(px)
NSColor.black.setFill()
NSBezierPath(rect: NSRect(x: 0, y: 0, width: s, height: s)).fill()
let k = s * share / 18, ox = (s - 18 * k) / 2, oy = (s - 18 * k) / 2 - 0.7 * k
func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: ox + x * k, y: s - (oy + y * k)) }
let path = NSBezierPath()
path.move(to: p(2.2, 13.2)); path.line(to: p(2.2, 2.6)); path.line(to: p(9, 9.2)); path.line(to: p(15.8, 2.6)); path.line(to: p(15.8, 13.2))
path.move(to: p(4.6, 16)); path.line(to: p(9, 7.6)); path.line(to: p(13.4, 16))
path.move(to: p(6.4, 12.8)); path.line(to: p(11.6, 12.8))
path.lineWidth = 1.5 * k
path.lineJoinStyle = .round
path.lineCapStyle = .round
NSColor.white.setStroke()
path.stroke()
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
