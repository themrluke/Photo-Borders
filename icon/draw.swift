// Draws the app icon. Run icon/make.sh to rebuild src/AppIcon.icns.
import AppKit
func c(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
let sp = CGColorSpace(name: CGColorSpace.sRGB)!
func fade(_ g: CGContext, _ cs: [CGColor], _ a: CGPoint, _ b: CGPoint) {
    g.drawLinearGradient(CGGradient(colorsSpace: sp, colors: cs as CFArray, locations: nil)!, start: a, end: b, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]) }
func rounded(_ r: CGRect, _ k: CGFloat) -> CGPath { CGPath(roundedRect: r, cornerWidth: k, cornerHeight: k, transform: nil) }
func clipped(_ g: CGContext, _ p: CGPath, _ f: () -> Void) { g.saveGState(); g.addPath(p); g.clip(); f(); g.restoreGState() }
func draw(_ g: CGContext) {     // on a 1024 square, y up
    let base = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0.3)); g.addPath(base); g.setFillColor(c(0x16504f)); g.fillPath(); g.restoreGState()
    clipped(g, base) {
        fade(g, [c(0x2f8f86), c(0x0f3d44)], CGPoint(x: 300, y: 924), CGPoint(x: 720, y: 100))
        // the next slide, tucked behind
        g.saveGState(); g.translateBy(x: 590, y: 500); g.rotate(by: -0.2)
        g.setShadow(offset: CGSize(width: 0, height: -12), blur: 30, color: c(0, 0.35))
        g.addPath(rounded(CGRect(x: -205, y: -273, width: 410, height: 546), 20)); g.setFillColor(c(0xe9efe9)); g.fillPath(); g.setShadow(offset: .zero, blur: 0)
        clipped(g, rounded(CGRect(x: -167, y: -235, width: 334, height: 470), 6)) { fade(g, [c(0xf6c65b), c(0xe5793f)], CGPoint(x: 0, y: 235), CGPoint(x: 0, y: -235)) }
        g.restoreGState()
        // the front slide: 3:4 with an even white border
        let f = CGRect(x: 212, y: 212, width: 450, height: 600), p = f.insetBy(dx: 42, dy: 42)
        g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -16), blur: 44, color: c(0, 0.45)); g.addPath(rounded(f, 20)); g.setFillColor(c(0xffffff)); g.fillPath(); g.restoreGState()
        clipped(g, rounded(p, 6)) {
            fade(g, [c(0xfbd9a0), c(0xf08a5d), c(0xd2495a)], CGPoint(x: 0, y: p.maxY), CGPoint(x: 0, y: p.minY + 60))
            g.setFillColor(c(0xfff3d6)); g.fillEllipse(in: CGRect(x: 420, y: 560, width: 124, height: 124))
            g.setFillColor(c(0x9c3a5c))
            for (x, w, h) in [(254, 70, 190), (396, 62, 250), (556, 64, 215)] { g.fill(CGRect(x: x, y: 254, width: w, height: h)) }
            g.setFillColor(c(0x35233f))
            for (x, w, h) in [(254, 44, 120), (312, 92, 330), (440, 54, 165), (486, 84, 250), (560, 60, 110)] { g.fill(CGRect(x: x, y: 254, width: w, height: h)) }
            g.move(to: CGPoint(x: 312, y: 584)); g.addLine(to: CGPoint(x: 358, y: 640)); g.addLine(to: CGPoint(x: 404, y: 584)); g.fillPath()
            g.setFillColor(c(0xfbd08a))
            for (x, y) in [(332, 530), (368, 480), (332, 430), (368, 380), (332, 330), (504, 450), (536, 400), (504, 350), (536, 300)] { g.fill(CGRect(x: x, y: y, width: 18, height: 26)) }
        }
    }
}
let out = CommandLine.arguments[1]
for n in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let s = n * k, g = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: sp, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high; g.scaleBy(x: CGFloat(s) / 1024, y: CGFloat(s) / 1024); draw(g)
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png"))
} }
