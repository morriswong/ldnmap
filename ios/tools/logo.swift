import AppKit
// CanPark: a parking-sign P whose bowl holds a tick, "yes, you can park". Drawn on a 1024 grid, y down.
let out = CommandLine.arguments[1]
let space = CGColorSpace(name: CGColorSpace.sRGB)!
// No alpha: Apple refuses icons with transparency.
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
c.translateBy(x: 0, y: 1024); c.scaleBy(x: 1, y: -1)
func rgb(_ h: Int) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
let g = CGGradient(colorsSpace: space, colors: [rgb(0x2f66f2), rgb(0x1741b8)] as CFArray, locations: [0, 1])!
c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: 1024), options: [])
c.setFillColor(rgb(0xffffff))
c.addPath(CGPath(roundedRect: CGRect(x: 266, y: 190, width: 150, height: 660), cornerWidth: 60, cornerHeight: 60, transform: nil)); c.fillPath()
c.addPath(CGPath(roundedRect: CGRect(x: 266, y: 190, width: 300, height: 440), cornerWidth: 60, cornerHeight: 60, transform: nil)); c.fillPath()
c.fill(CGRect(x: 420, y: 190, width: 146, height: 440))
c.fillEllipse(in: CGRect(x: 346, y: 190, width: 440, height: 440))
c.setStrokeColor(rgb(0x1d4ed8)); c.setLineWidth(76); c.setLineCap(.round); c.setLineJoin(.round)
c.move(to: CGPoint(x: 432, y: 418)); c.addLine(to: CGPoint(x: 526, y: 510)); c.addLine(to: CGPoint(x: 684, y: 326)); c.strokePath()
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
