// Draws the app icon: PB over misty Yangshuo peaks. Run icon/make.sh to rebuild src/AppIcon.icns and icon/icon.png.
import AppKit
import CoreText
func c(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255)/255, green: CGFloat(h >> 8 & 255)/255, blue: CGFloat(h & 255)/255, alpha: a) }
let sp = CGColorSpace(name: CGColorSpace.sRGB)!, W = c(0xffffff)
func fade(_ g: CGContext, _ a: Int, _ b: Int) { g.drawLinearGradient(CGGradient(colorsSpace: sp, colors: [c(a), c(b)] as CFArray, locations: nil)!, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: []) }
// A skyline through points, smoothed; steep sides, uneven shoulders, raised valleys.
func sky(_ q: [(CGFloat, CGFloat)], dy: CGFloat = 0, sy: CGFloat = 1, flip: Bool = false, dx: CGFloat = 0, closed: Bool = true) -> CGPath {
    var v = q.map { CGPoint(x: (flip ? 1024 - $0.0 : $0.0) + dx, y: $0.1 * sy + dy) }; if flip { v.reverse() }
    let m = CGMutablePath(); m.move(to: v[0]); let n = v.count
    for i in 0..<n-1 { let p0 = v[max(0,i-1)], p1 = v[i], p2 = v[i+1], p3 = v[min(n-1,i+2)], t: CGFloat = 1/5.5
        m.addCurve(to: p2, control1: CGPoint(x: p1.x+(p2.x-p0.x)*t, y: p1.y+(p2.y-p0.y)*t), control2: CGPoint(x: p2.x-(p3.x-p1.x)*t, y: p2.y-(p3.y-p1.y)*t)) }
    if closed { m.addLine(to: CGPoint(x: v[n-1].x, y: -400)); m.addLine(to: CGPoint(x: v[0].x, y: -400)); m.closeSubpath() }; return m }
// Back, middle and front mountains use B, A and C.
let A: [(CGFloat, CGFloat)] = [(0,420),(90,440),(135,520),(165,615),(205,655),(250,640),(285,560),(320,505),(355,520),(385,620),(410,735),(445,800),(490,815),(530,780),(560,690),(600,630),(625,560),(660,535),(695,570),(720,660),(755,715),(800,705),(835,630),(870,540),(930,490),(1024,470)]
let B: [(CGFloat, CGFloat)] = [(0,520),(80,560),(110,640),(150,690),(195,670),(230,590),(275,560),(310,600),(335,690),(375,735),(415,700),(450,620),(510,585),(560,610),(590,720),(615,820),(655,860),(700,835),(735,740),(775,680),(810,620),(850,630),(885,700),(925,720),(970,680),(1024,640)]
let C: [(CGFloat, CGFloat)] = [(0,300),(90,330),(150,420),(200,460),(260,440),(310,360),(380,320),(460,335),(520,400),(570,430),(630,400),(680,330),(740,330),(790,430),(830,520),(875,545),(920,500),(960,430),(1024,400)]
func fill(_ g: CGContext, _ p: CGPath, _ k: CGColor) { g.addPath(p); g.setFillColor(k); g.fillPath() }
func pb(_ g: CGContext, _ f: NSFont, _ s: CGFloat, _ x: CGFloat, _ y: CGFloat, track: CGFloat = 0, _ k: CGColor = W, text: String = "PB") {  // s = letter height; x, y = centre of the ink
    let l = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [.font: NSFont(descriptor: f.fontDescriptor, size: 1000)!, .kern: track])), m = CGMutablePath()
    for r in CTLineGetGlyphRuns(l) as! [CTRun] { let n = CTRunGetGlyphCount(r); var gs = [CGGlyph](repeating: 0, count: n), ps = [CGPoint](repeating: .zero, count: n); CTRunGetGlyphs(r, CFRange(), &gs); CTRunGetPositions(r, CFRange(), &ps)
        let ft = (CTRunGetAttributes(r) as NSDictionary)[kCTFontAttributeName] as! CTFont
        for i in 0..<n { if let q = CTFontCreatePathForGlyph(ft, gs[i], nil) { m.addPath(q, transform: .init(translationX: ps[i].x, y: ps[i].y)) } } }
    let b = m.boundingBoxOfPath, z = s / b.height
    g.saveGState(); g.translateBy(x: x, y: y); g.scaleBy(x: z, y: z); g.translateBy(x: -b.midX, y: -b.midY); g.addPath(m); g.setFillColor(k); g.fillPath(); g.restoreGState() }
func sys(_ w: NSFont.Weight, _ d: NSFontDescriptor.SystemDesign) -> NSFont { NSFont(descriptor: NSFont.systemFont(ofSize: 100, weight: w).fontDescriptor.withDesign(d)!, size: 100)! }
func named(_ n: String) -> NSFont { guard let f = NSFont(name: n, size: 100) else { fatalError("no font " + n) }; return f }
func draw(_ g: CGContext) {     // on a 1024 square, y up
    let b = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: c(0, 0.3)); fill(g, b, c(0xe56a19)); g.restoreGState()
    g.addPath(b); g.clip()
    fade(g, 0xffa650, 0xf58a35)
    fill(g, sky(B, dy: -10), c(0xf8944a))
    fill(g, sky(A, dy: -110, flip: true), c(0xee7a2c))
    fill(g, sky(C, dy: -40), c(0xdc6119))
    pb(g, sys(.heavy, .default), 260, 512, 390)
}
let out = CommandLine.arguments[1]
for n in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let s = n * k, g = CGContext(data: nil, width: s, height: s, bitsPerComponent: 8, bytesPerRow: 0, space: sp, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    g.interpolationQuality = .high; g.scaleBy(x: CGFloat(s) / 1024, y: CGFloat(s) / 1024); draw(g)
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(n)x\(n)\(k == 2 ? "@2x" : "").png"))
} }
