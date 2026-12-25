import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

// ---------- Model ----------
enum Layout: String, Codable, CaseIterable { case single, stack, swipe, swap, boxes, cutout
    var title: String { self == .single ? "One photo" : self == .stack ? "Two stacked" : self == .swipe ? "Across two slides" : self == .swap ? "Swapped centres" : self == .boxes ? "Boxes, four photos" : "Cut-out on a grid" }
    var boxed: Bool { self == .swap || self == .boxes }     // two halves with a box in each
    var holds: Int { self == .cutout || self == .boxes ? 4 : self == .stack || self == .swap ? 2 : 1 }
    var outputs: Int { self == .swipe ? 2 : 1 }
}
struct Photo: Codable, Identifiable, Equatable {
    var id = UUID(); var path: String; var w: Double; var h: Double
    var zoom = 1.0; var cx = 0.0; var cy = 0.0          // cx, cy: -1...1, 0 = centred
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    var landscape: Bool { w > h }
}
struct Slide: Codable, Identifiable, Equatable {
    var id = UUID(); var layout: Layout; var photos: [Photo?]; var whole = false
    // Swapped centres and boxes only. Optional, so posts saved by older versions still open. Pixels on a 1080-wide slide.
    var boxW: Double?, boxH: Double?, split: Double?
    var bw: Double { get { boxW ?? 480 } set { boxW = newValue } }
    var bh: Double { get { boxH ?? 480 } set { boxH = newValue } }
    // Cut-out only. Four backgrounds, then the subject's photo last. Edge settings are in steps of half a slide pixel.
    var who: Int?, trim: Double?, soft: Double?, over: Bool?
    var whom: Int { get { who ?? 0 } set { who = newValue } }
    var trimStep: Double { get { trim ?? 2 } set { trim = newValue } }
    var softStep: Double { get { soft ?? 0 } set { soft = newValue } }
    var overlap: Bool { get { over ?? false } set { over = newValue } }
    // Text, and what stands in front of it: "auto", "subject" or "sky" (everything but the sky)
    var words: [Words]?, front: String?, reach: Double?
    var texts: [Words] { get { words ?? [] } set { words = newValue } }
    var frontMode: String { get { front ?? "auto" } set { front = newValue } }
    var skyReach: Double { get { reach ?? 0.4 } set { reach = newValue } }
    var trimPx: Double { trimStep / 2 }
    var softPx: Double { softStep / 2 }
    var gap: Double { get { split ?? 0 } set { split = newValue } }
}
/// Swapped centres has four cells: top, bottom, box on top, box on bottom. Each box holds the other half's photo.
let partner = [3, 2, 1, 0]
func swapCells(_ a: Photo?, _ b: Photo?) -> [Photo?] {
    func fresh(_ p: Photo?) -> Photo? { p.map { Photo(path: $0.path, w: $0.w, h: $0.h) } }
    return [a, b, fresh(b), fresh(a)]
}
/// Boxes has the same four cells, each with its own photo. In reading order: top, box on top, bottom, box on bottom.
func boxCells(_ a: [Photo?]) -> [Photo?] { [0, 2, 1, 3].map { $0 < a.count ? a[$0] : nil } }
struct Project: Codable, Equatable {
    var slides: [Slide] = []
    var linked = true
    var side = 24.0, top = 24.0, gap = 24.0             // pixels on a 1080-wide slide
    var color = [1.0, 1.0, 1.0]
    var ratioH = 1440                                   // 1440 = 3:4, 1350 = 4:5
    var outW = 1080
    var quality = 1.0
    var png = false
    var bx: Double { side }
    var by: Double { linked ? side : top }
    var bg: Double { linked ? side : gap }
}

// ---------- Geometry, shared by the preview and the export (top-left origin) ----------
func canvasSize(_ s: Slide, _ p: Project, unit: Double) -> CGSize {
    CGSize(width: 1080 * unit * Double(s.layout.outputs), height: Double(p.ratioH) * unit)
}
func frames(_ s: Slide, _ p: Project, unit u: Double) -> [CGRect] {
    let c = canvasSize(s, p, unit: u)
    let bx = (p.bx * u).rounded(), by = (p.by * u).rounded(), g = ((s.layout.boxed || s.layout == .cutout ? s.gap : p.bg) * u).rounded()
    var out: [CGRect]
    if s.layout == .cutout {
        let h = ((c.height - 2 * by - g) / 2).rounded(.down), w = ((c.width - 2 * bx - g) / 2).rounded(.down)
        return [by, c.height - by - h].flatMap { y in [bx, c.width - bx - w].map { CGRect(x: $0, y: y, width: w, height: h) } }
    }
    if s.layout == .stack || s.layout.boxed {
        let h = ((c.height - 2 * by - g) / 2).rounded(.down)
        out = [CGRect(x: bx, y: by, width: c.width - 2 * bx, height: h),
               CGRect(x: bx, y: c.height - by - h, width: c.width - 2 * bx, height: h)]
    } else {
        out = [CGRect(x: bx, y: by, width: c.width - 2 * bx, height: c.height - 2 * by)]
    }
    if s.layout.boxed {
        // same parity as the half, so the box is centred to the exact pixel
        func even(_ v: Double, _ full: Double) -> Double { full - 2 * max(0, ((full - v) / 2).rounded()) }
        out += out.map { r in let w = even(s.bw * u, r.width), h = even(s.bh * u, r.height)
            return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h) }
        return out
    }
    guard s.whole else { return out }
    return out.enumerated().map { i, r in
        guard i < s.photos.count, let ph = s.photos[i] else { return r }
        let k = min(r.width / ph.w, r.height / ph.h)
        // same parity as the frame, so the photo is centred to the exact pixel
        func fit(_ v: Double, _ full: Double) -> Double { full - 2 * ((full - v) / 2).rounded() }
        let w = fit(ph.w * k, r.width), h = fit(ph.h * k, r.height)
        return CGRect(x: r.minX + (r.width - w) / 2, y: r.minY + (r.height - h) / 2, width: w, height: h)
    }
}
/// Where the full photo lands so that it always covers `f`.
func placement(_ ph: Photo, _ f: CGRect) -> (scale: Double, rect: CGRect) {
    let k = max(f.width / ph.w, f.height / ph.h) * max(1, ph.zoom)
    let w = ph.w * k, h = ph.h * k
    return (k, CGRect(x: f.minX - (w - f.width) / 2 * (1 + ph.cx), y: f.minY - (h - f.height) / 2 * (1 + ph.cy), width: w, height: h))
}

// ---------- Export: one resample, one JPEG save ----------
struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                             .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false, .highQualityDownsample: true])

func render(_ s: Slide, _ p: Project) throws -> [CGImage] {
    let u = Double(p.outW) / 1080, size = canvasSize(s, p, unit: u), full = CGRect(origin: .zero, size: size)
    var canvas = CIImage(color: CIColor(red: p.color[0], green: p.color[1], blue: p.color[2], colorSpace: sRGB)!).cropped(to: full)
    var shifts: [(Double, CGAffineTransform)?] = []
    let all = frames(s, p, unit: u)
    func flip(_ f: CGRect) -> CGRect { CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height) }
    func write(_ behind: Bool) {
        for w in s.texts where w.behind == behind { if let i = wordsImage(w, unit: u) { let r = flip(wordsRect(w, i, canvas: size))
            canvas = CIImage(cgImage: i).transformed(by: .init(translationX: r.minX, y: r.minY)).cropped(to: full).composited(over: canvas) } }
    }
    for (i, f) in all.enumerated() {
        guard i < s.photos.count, let ph = s.photos[i] else { shifts.append(nil); continue }
        guard let src = CIImage(contentsOf: ph.url, options: [.applyOrientationProperty: true]) else { throw Oops("Could not open \(ph.name)") }
        let img = src.transformed(by: .init(translationX: -src.extent.minX, y: -src.extent.minY))
        var now = ph; now.w = img.extent.width; now.h = img.extent.height
        let (k, r) = placement(now, f)
        let l = CIFilter.lanczosScaleTransform()
        l.inputImage = img.clampedToExtent(); l.scale = Float(k); l.aspectRatio = 1
        shifts.append((k, CGAffineTransform(translationX: r.minX.rounded(), y: (size.height - r.maxY).rounded())))
        // whole-pixel move, so nothing is interpolated a second time
        let scaled = l.outputImage!.transformed(by: .init(translationX: r.minX.rounded(), y: (size.height - r.maxY).rounded()))
        canvas = scaled.cropped(to: CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height)).composited(over: canvas)
    }
    let plain = canvas
    write(true)
    for i in cellsBehindWords(s, p) {   // put each photo's subject back over the words, on exactly the same pixels
        guard let ph = s.photos[i], let (k, move) = shifts[i], let sub = try? frontSubject(ph, s) else { continue }
        // Only the mask is scaled. The photo's own pixels come from the slide as already rendered.
        let l = CIFilter.lanczosScaleTransform()
        l.inputImage = try edgeMask(ph.url, sub, trim: s.trimPx * u / k, soft: s.softPx * u / k); l.scale = Float(k); l.aspectRatio = 1
        let black = CIImage(color: .black).cropped(to: full)
        let m = l.outputImage!.applyingFilter("CIColorClamp").transformed(by: move).cropped(to: flip(all[i])).composited(over: black)
        var top = plain.applyingFilter("CIBlendWithRedMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m]).cropped(to: flip(all[i]))
        if s.layout.boxed && i < 2 { top = top.applyingFilter("CISourceOutCompositing", parameters: ["inputBackgroundImage": CIImage(color: .white).cropped(to: flip(all[i + 2]))]) }
        canvas = top.composited(over: canvas)
    }
    if s.layout == .cutout, s.photos.count > 4, let ph = s.photos[4] {
        let f = inner(s, p, unit: u), sub = try findSubject(ph.url, who: s.whom)
        let (k, r) = subjectRect(ph, box: sub.box.size, stands: sub.standsOnEdge, in: f)
        let l = CIFilter.lanczosScaleTransform()
        l.inputImage = try cutImage(ph.url, sub, trim: s.trimPx * u / k, soft: s.softPx * u / k).transformed(by: .init(translationX: -sub.box.minX, y: -sub.box.minY))
        l.scale = Float(k); l.aspectRatio = 1
        let up = l.outputImage!.transformed(by: .init(translationX: r.minX.rounded(), y: (size.height - r.maxY).rounded()))
        canvas = up.cropped(to: s.overlap ? full : CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height)).composited(over: canvas)
    }
    write(false)
    guard let cg = ci.createCGImage(canvas, from: full, format: .RGBA8, colorSpace: sRGB) else { throw Oops("Rendering failed") }
    if s.layout != .swipe { return [cg] }
    return [0, 1].map { cg.cropping(to: CGRect(x: $0 * p.outW, y: 0, width: p.outW, height: Int(size.height)))! }
}
func opaque(_ i: CGImage) -> CGImage {
    let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return c.makeImage()!
}
func write(_ img: CGImage, to url: URL, _ p: Project) throws {
    let type = p.png ? UTType.png : .jpeg
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Oops("Cannot write \(url.lastPathComponent)") }
    CGImageDestinationAddImage(d, opaque(img), p.png ? nil : [kCGImageDestinationLossyCompressionQuality: p.quality] as CFDictionary)
    guard CGImageDestinationFinalize(d) else { throw Oops("Cannot write \(url.lastPathComponent)") }
}
func exportAll(_ p: Project, to dir: URL, progress: (Int) -> Void = { _ in }) throws -> [URL] {
    var out: [URL] = []
    for (i, s) in p.slides.enumerated() {
        progress(i)
        try autoreleasepool {
            for img in try render(s, p) {
                let u = dir.appendingPathComponent(String(format: "%02d.%@", out.count + 1, p.png ? "png" : "jpg"))
                try write(img, to: u, p); out.append(u)
            }
        }
    }
    return out
}

// ---------- Loading ----------
func loadPhoto(_ url: URL) -> Photo? {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
          let d = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
          let w = d[kCGImagePropertyPixelWidth] as? Double, let h = d[kCGImagePropertyPixelHeight] as? Double else { return nil }
    let turned = ((d[kCGImagePropertyOrientation] as? Int) ?? 1) >= 5
    return Photo(path: url.path, w: turned ? h : w, h: turned ? w : h)
}
func previewImage(_ url: URL) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2600, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
}
/// Portraits get a slide each, landscapes pair up, a leftover landscape goes across two slides.
func arrange(_ photos: [Photo], as l: Layout?) -> [Slide] {
    if l == .boxes { return stride(from: 0, to: photos.count, by: 4).map { Slide(layout: .boxes, photos: boxCells(Array(photos[$0..<min($0 + 4, photos.count)]))) } }
    var out: [Slide] = [], held: Photo?, spot = 0
    for ph in photos {
        if l == .swap {
            if let a = held { out[spot].photos = swapCells(a, ph); held = nil }
            else { held = ph; spot = out.count; out.append(Slide(layout: .swap, photos: swapCells(ph, nil))) }
        } else if l == .stack || (l == nil && ph.landscape) {
            if let a = held { out[spot] = Slide(layout: .stack, photos: [a, ph]); held = nil }
            else { held = ph; spot = out.count; out.append(Slide(layout: l == .stack ? .stack : .swipe, photos: l == .stack ? [ph, nil] : [ph])) }
        } else { out.append(Slide(layout: l ?? .single, photos: [ph])) }
    }
    return out
}
