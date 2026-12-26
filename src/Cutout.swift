import AppKit
import CoreImage
import Vision

/// A found subject: a full-resolution mask and the box around it (Core Image coordinates, origin bottom left).
final class Subject {
    let mask: CIImage?      // nil when the file already has its own transparency
    let box: CGRect, size: CGSize, count: Int, isSky: Bool
    init(mask: CIImage?, box: CGRect, size: CGSize, count: Int, isSky: Bool = false) { self.isSky = isSky; self.mask = mask; self.box = box; self.size = size; self.count = count }
    var standsOnEdge: Bool { box.minY <= size.height * 0.01 }   // cut off by the bottom of the photo
}
/// Finished masks, newest last. Older ones go once they add up to about 300 MB.
enum Masks {
    static func clear() { lock.lock(); all = []; lock.unlock() }
    static var all: [(key: String, s: Subject)] = []
    static let lock = NSLock()
    // Photos where nothing was found, and why, so the slow search isn't repeated for every small change
    static var none: [String: String] = [:]
    static func missed(_ k: String) -> String? { lock.lock(); defer { lock.unlock() }; return none[k] }
    static func miss(_ k: String, _ why: String) -> Oops { lock.lock(); defer { lock.unlock() }; none[k] = why; return Oops(why) }
    static func bytes(_ s: Subject) -> Double { s.mask.map { $0.extent.width * $0.extent.height } ?? 0 }
    static func get(_ k: String) -> Subject? { lock.lock(); defer { lock.unlock() }
        guard let i = all.firstIndex(where: { $0.key == k }) else { return nil }; let x = all.remove(at: i); all.append(x); return x.s }
    static func keep(_ k: String, _ s: Subject) -> Subject { lock.lock(); defer { lock.unlock() }
        all.removeAll { $0.key == k }; all.append((k, s)); while all.count > 1, all.reduce(0, { $0 + bytes($1.s) }) > 300e6 { all.removeFirst() }; return s }
}

func openImage(_ url: URL) throws -> CIImage {
    guard let i = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { throw Oops("Could not open \(url.lastPathComponent)") }
    return i.transformed(by: .init(translationX: -i.extent.minX, y: -i.extent.minY))
}
private func filter(_ n: String, _ i: CIImage, _ p: [String: Any] = [:]) -> CIImage { i.applyingFilter(n, parameters: p) }
private func detect(_ area: CIImage) throws -> (VNInstanceMaskObservation, VNImageRequestHandler)? {
    let h = VNImageRequestHandler(ciImage: area.transformed(by: .init(translationX: -area.extent.minX, y: -area.extent.minY)))
    let r = VNGenerateForegroundInstanceMaskRequest()
    try h.perform([r])      // a passing fault is reported, and not remembered as "nothing found"
    guard let o = r.results?.first, !o.allInstances.isEmpty else { return nil }
    return (o, h)
}
private func matte(_ o: VNInstanceMaskObservation, _ h: VNImageRequestHandler, _ who: IndexSet, at: CGPoint) -> CIImage? {
    guard let b = try? o.generateScaledMaskForImage(forInstances: who, from: h) else { return nil }
    return CIImage(cvPixelBuffer: b, options: [.colorSpace: NSNull()]).transformed(by: .init(translationX: at.x, y: at.y))
}
/// Box around everything above 40% (channel 0 = red, 3 = alpha), and how much area it covers.
private func bounds(_ m: CIImage, channel: Int) -> (CGRect, Double)? {
    let e = m.extent, k = min(1, 512 / max(e.width, e.height)), w = Int(e.width * k), h = Int(e.height * k)
    guard w > 0, h > 0 else { return nil }
    let s = m.transformed(by: .init(translationX: -e.minX, y: -e.minY)).transformed(by: .init(scaleX: k, y: k))
    var b = [UInt8](repeating: 0, count: w * h * 4)
    ci.render(s, toBitmap: &b, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: nil)
    var x0 = w, x1 = -1, y0 = h, y1 = -1, n = 0.0
    for y in 0..<h { for x in 0..<w where b[(y * w + x) * 4 + channel] > 100 { n += 1; x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, h - 1 - y); y1 = max(y1, h - 1 - y) } }
    guard x1 >= x0 else { return nil }
    let r = CGRect(x: Double(x0 - 1) / k, y: Double(y0 - 1) / k, width: Double(x1 - x0 + 3) / k, height: Double(y1 - y0 + 3) / k)
    return (r.offsetBy(dx: e.minX, dy: e.minY).intersection(e).integral.intersection(e), n / (k * k))
}
/// `who`: 0 = everyone found, 1... = one of them. Runs on this Mac only.
func findSubject(_ url: URL, who: Int) throws -> Subject {
    let key = "\(url.path)|\(saved(url)?.timeIntervalSince1970 ?? 0)|\(who)"
    if let hit = Masks.get(key) { return hit }
    if let why = Masks.missed(key) { throw Oops(why) }
    let img = try openImage(url), full = img.extent
    func keep(_ s: Subject) -> Subject { Masks.keep(key, s) }

    // A PNG that was already cut out elsewhere: use its own transparency.
    if let s = CGImageSourceCreateWithURL(url as CFURL, nil), let d = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
       d[kCGImagePropertyHasAlpha] as? Bool == true, let (b, n) = bounds(img, channel: 3), n < full.width * full.height * 0.98 {
        return keep(Subject(mask: nil, box: b, size: full.size, count: 1))
    }
    guard let (o, h) = try detect(img) else { throw Masks.miss(key, "No clear subject found in \(url.lastPathComponent)") }
    let pick = who > 0 && o.allInstances.contains(who) ? IndexSet(integer: who) : o.allInstances
    guard let rough = matte(o, h, pick, at: .zero), let (b1, n1) = bounds(rough, channel: 0) else { throw Masks.miss(key, "No clear subject found in \(url.lastPathComponent)") }
    // Look again at just the subject. The detector works at a fixed size, so this gives much finer edges.
    let area = b1.insetBy(dx: -b1.width * 0.12, dy: -b1.height * 0.12).intersection(full).integral.intersection(full)
    var m = rough.cropped(to: area)
    if let (o2, h2) = try? detect(img.cropped(to: area)), var fine = matte(o2, h2, o2.allInstances, at: area.origin) {
        if pick.count < o.allInstances.count {   // keep only the chosen person
            let r = max(area.width, area.height) * 0.012
            let near = filter("CIMorphologyMaximum", rough.clampedToExtent(), ["inputRadius": r]).cropped(to: area)
            fine = filter("CIMultiplyCompositing", fine, ["inputBackgroundImage": near])
        }
        if let (_, n2) = bounds(fine, channel: 0), n2 > n1 * 0.5 { m = fine }
    }
    // Pull the edge onto the real detail in the photo, then clear faint haze.
    m = filter("CIGuidedFilter", m, ["inputGuideImage": img.cropped(to: area), "inputRadius": 12, "inputEpsilon": 0.0005]).cropped(to: area)
    m = filter("CIColorMatrix", m, ["inputRVector": CIVector(x: 1.12, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1.12, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 1.12, y: 0, z: 0, w: 0),
                                     "inputBiasVector": CIVector(x: -0.06, y: -0.06, z: -0.06, w: 0)])
    m = filter("CIColorClamp", m).cropped(to: area)
    // Work it out once and keep the pixels.
    guard let cg = ci.createCGImage(m, from: area, format: .L8, colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!) else { throw Oops("Cut-out failed") }
    m = CIImage(cgImage: cg, options: [.colorSpace: NSNull()]).transformed(by: .init(translationX: area.minX, y: area.minY))
    guard let (box, _) = bounds(m, channel: 0) else { throw Masks.miss(key, "No clear subject found in \(url.lastPathComponent)") }
    return keep(Subject(mask: m, box: box, size: full.size, count: o.allInstances.count))
}
/// The subject on a transparent background, full resolution. `trim` and `soft` are in photo pixels.
func cutImage(_ url: URL, _ s: Subject, trim: Double, soft: Double, fixes: [Stroke]? = nil) throws -> CIImage {
    let img = try openImage(url), box = reach(s, fixes, soft: soft)
    if s.mask == nil && fixes == nil { return img.cropped(to: box) }
    let m = s.mask == nil ? painted(CIImage(color: .white).cropped(to: img.extent), s, fixes) : try edgeMask(url, s, trim: trim, soft: soft, fixes: fixes)
    return filter("CIBlendWithRedMask", img.cropped(to: m.extent), ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m]).cropped(to: box)
}
/// A mask with the brush strokes laid over it, in the order they were made.
func painted(_ m: CIImage, _ s: Subject, _ fixes: [Stroke]?) -> CIImage {
    guard let fixes, !fixes.isEmpty, let l = strokeLayer(fixes, CGRect(origin: .zero, size: s.size)) else { return m }
    let e = m.extent.union(reach(s, fixes))
    return l.cropped(to: e).composited(over: m.composited(over: CIImage(color: .black).cropped(to: e))).cropped(to: e)
}
/// Just the mask, white where the subject is.
func edgeMask(_ url: URL, _ s: Subject, trim: Double, soft: Double, fixes: [Stroke]? = nil) throws -> CIImage {
    let a = CIVector(x: 0, y: 0, z: 0, w: 1)
    guard var m = s.mask else {     // the file's own transparency is used as it is; strokes can hide parts, but can't fill empty ones
        let own = try filter("CIColorMatrix", openImage(url), ["inputRVector": a, "inputGVector": a, "inputBVector": a, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBiasVector": a])
        return fixes == nil ? own : filter("CIMultiplyCompositing", painted(CIImage(color: .white).cropped(to: own.extent), s, fixes), ["inputBackgroundImage": own])
    }
    var e = m.extent
    if let fixes, !fixes.isEmpty {      // strokes go on first, so Trim and Soften treat them like the rest
        m = painted(m, s, fixes)
        if trim > 0.4 || soft > 0.2 { e = e.union(reach(s, fixes, soft: soft)); let all = CGRect(origin: .zero, size: s.size); m = m.composited(over: CIImage(color: .black).cropped(to: all)).cropped(to: all) } else { e = m.extent }
    }
    if trim > 0.4 { m = filter("CIMorphologyMinimum", m.clampedToExtent(), ["inputRadius": trim]).cropped(to: e) }
    if soft > 0.2 { m = filter("CIGaussianBlur", m.clampedToExtent(), ["inputRadius": soft]).cropped(to: e) }
    return m
}

// ---------- Placement ----------
/// Where the subject's box goes. At 100% it is 90% of the height. Someone cut off by the photo's bottom edge stands on the bottom.
func subjectRect(_ ph: Photo, box: CGSize, stands: Bool, in f: CGRect) -> (scale: Double, rect: CGRect) {
    let k = min(f.height * 0.9 / box.height, f.width * 0.95 / box.width) * ph.zoom, w = box.width * k, h = box.height * k
    let x = f.midX + ph.cx * f.width / 2 - w / 2, y = (stands ? f.maxY + f.height * 0.004 - h : f.midY - h / 2) + ph.cy * f.height / 2
    return (k, CGRect(x: x, y: y, width: w, height: h))
}
func inner(_ s: Slide, _ p: Project, unit: Double) -> CGRect { frames(s, p, unit: unit).reduce(CGRect.null) { $0.union($1) } }

/// What the window shows: a smaller cut-out, plus its outline so clicks beside the person reach the photos behind.
struct CutPreview { let image: NSImage, box: CGSize, area: CGRect, stands: Bool, count: Int, own: Bool, rows: [CGRect] }
func cutPreview(_ ph: Photo, _ s: Slide, _ p: Project) throws -> CutPreview {
    let sub = try cutSubject(ph, s), base = subjectRect(ph, box: sub.box.size, stands: sub.standsOnEdge, in: inner(s, p, unit: 1)).scale, all = reach(sub, ph.fixes, soft: s.softPx / base)
    let k = base, cut = try cutImage(ph.url, sub, trim: s.trimPx / k, soft: s.softPx / k, fixes: ph.fixes)
    let z = min(1, 1800 / max(all.width, all.height))
    let small = cut.transformed(by: .init(translationX: -all.minX, y: -all.minY)).applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": z])
    let size = CGRect(x: 0, y: 0, width: (all.width * z).rounded(.down), height: (all.height * z).rounded(.down))
    guard let cg = ci.createCGImage(small, from: size, format: .RGBA8, colorSpace: sRGB) else { throw Oops("Cut-out failed") }
    let n = 80; var a = [UInt8](repeating: 0, count: n * n * 4), rows: [CGRect] = []
    let c = CGContext(data: &a, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
    for y in 0..<n { var x = 0; while x < n { if a[(y * n + x) * 4 + 3] < 60 { x += 1; continue }; let from = x; while x < n, a[(y * n + x) * 4 + 3] >= 60 { x += 1 }
        rows.append(CGRect(x: Double(from) / 80, y: Double(y) / 80, width: Double(x - from) / 80, height: 1 / 80.0)) } }
    return CutPreview(image: NSImage(cgImage: cg, size: size.size), box: sub.box.size, area: CGRect(x: all.minX - sub.box.minX, y: sub.box.maxY - all.maxY, width: all.width, height: all.height), stands: sub.standsOnEdge, count: sub.count, own: sub.mask == nil, rows: rows)
}

// ---------- Everything except the sky ----------
/// Grows a region down from the top edge while the picture stays smooth and close to the sky's own colour. `reach` 0...1 sets how readily it spreads.
func findNotSky(_ url: URL, reach: Double) throws -> Subject {
    let key = "\(url.path)|\(saved(url)?.timeIntervalSince1970 ?? 0)|sky|\(reach)"
    if let hit = Masks.get(key) { return hit }
    if let why = Masks.missed(key) { throw Oops(why) }
    let img = try openImage(url), full = img.extent, k = min(1, 900 / max(full.width, full.height))
    let w = Int(full.width * k), h = Int(full.height * k), n = w * h
    let small = img.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": k]).clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 1.0])
    var px = [UInt8](repeating: 0, count: n * 4)
    ci.render(small, toBitmap: &px, rowBytes: w * 4, bounds: CGRect(x: 0, y: 0, width: w, height: h), format: .RGBA8, colorSpace: sRGB)
    func at(_ i: Int) -> (Double, Double, Double) { (Double(px[i * 4]), Double(px[i * 4 + 1]), Double(px[i * 4 + 2])) }
    func far(_ a: (Double, Double, Double), _ b: (Double, Double, Double)) -> Double { max(abs(a.0 - b.0), abs(a.1 - b.1), abs(a.2 - b.2)) }
    // Seeds: top-row pixels that are fairly bright or blue, as sky is
    var sky = [Bool](repeating: false, count: n), from = [Int32](repeating: 0, count: n), queue: [Int32] = []
    let tops = (0..<w).map { at($0) }, lum = tops.map { 0.3 * $0.0 + 0.6 * $0.1 + 0.1 * $0.2 }.sorted()
    let bright = max(60, lum[w * 9 / 10] * 0.6)
    for x in 0..<w { let c = tops[x], l = 0.3 * c.0 + 0.6 * c.1 + 0.1 * c.2
        if l >= bright || (c.2 > c.0 + 25 && c.2 > 70) { sky[x] = true; from[x] = Int32(x); queue.append(Int32(x)) } }
    guard queue.count > w / 12 else { throw Masks.miss(key, "No sky found in \(url.lastPathComponent)") }
    let step = 3 + 8 * reach, drift = 22 + 90 * reach
    var q = 0
    while q < queue.count { let i = Int(queue[q]); q += 1; let x = i % w, y = i / w, c = at(i), seed = at(Int(from[i]))
        for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] { let nx = x + dx, ny = y + dy; guard nx >= 0, nx < w, ny >= 0, ny < h else { continue }
            let j = ny * w + nx; if sky[j] { continue }
            let d = at(j); if far(c, d) <= step && far(seed, d) <= drift { sky[j] = true; from[j] = from[i]; queue.append(Int32(j)) } } }
    guard queue.count > n / 50 else { throw Masks.miss(key, "No sky found in \(url.lastPathComponent)") }
    guard queue.count < n * 97 / 100 else { throw Masks.miss(key, "Couldn't tell the sky apart in \(url.lastPathComponent)") }
    var m = [UInt8](repeating: 255, count: n * 4); for i in 0..<n where sky[i] { m[i * 4] = 0; m[i * 4 + 1] = 0; m[i * 4 + 2] = 0 }
    let raw = CIImage(bitmapData: Data(m), bytesPerRow: w * 4, size: CGSize(width: w, height: h), format: .RGBA8, colorSpace: nil)
    // close pinholes, shrink back to the real edge, then snap to full-resolution detail
    var big = raw.clampedToExtent().applyingFilter("CIMorphologyMinimum", parameters: ["inputRadius": 1.0]).cropped(to: raw.extent)
        .transformed(by: .init(scaleX: full.width / Double(w), y: full.height / Double(h))).clampedToExtent()
        .applyingFilter("CIGaussianBlur", parameters: ["inputRadius": 0.9 / k]).cropped(to: full)   // no stair-steps from the smaller size
    big = big.applyingFilter("CIGuidedFilter", parameters: ["inputGuideImage": img, "inputRadius": 24, "inputEpsilon": 0.0008]).cropped(to: full)
    big = big.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.5, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 1.5, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 1.5, y: 0, z: 0, w: 0),
                                                           "inputBiasVector": CIVector(x: -0.25, y: -0.25, z: -0.25, w: 0)]).applyingFilter("CIColorClamp").cropped(to: full)
    guard let cg = ci.createCGImage(big, from: full, format: .L8, colorSpace: CGColorSpace(name: CGColorSpace.linearGray)!) else { throw Oops("Mask failed") }
    return Masks.keep(key, Subject(mask: CIImage(cgImage: cg, options: [.colorSpace: NSNull()]), box: full, size: full.size, count: 1, isSky: true))
}
