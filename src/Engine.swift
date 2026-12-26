import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers

// ---------- Model ----------
enum Layout: String, Codable, CaseIterable { case single, stack, swipe, swap, boxes, over2, over3, cutout
    var title: String { self == .single ? "One photo" : self == .stack ? "Two stacked" : self == .swipe ? "Across two slides" : self == .swap ? "Swapped centres" : self == .boxes ? "Boxes, four photos" : self == .over2 ? "Two boxes on a photo" : self == .over3 ? "Three boxes on a photo" : "2x2 grid" }
    var boxed: Bool { self == .swap || self == .boxes }     // two halves with a box in each
    var over: Int { self == .over2 ? 2 : self == .over3 ? 3 : 0 }       // equal boxes, one above the other, on a background photo
    var holds: Int { over > 0 ? over + 1 : self == .cutout || self == .boxes ? 4 : self == .stack || self == .swap ? 2 : 1 }
    var box: (w: Double, h: Double, gap: Double) { self == .over2 ? (760, 500, 70) : self == .over3 ? (760, 360, 70) : (480, 480, 0) }   // defaults
    var outputs: Int { self == .swipe ? 2 : 1 }
}
struct Photo: Codable, Identifiable, Equatable {
    var id = UUID(); var path: String; var w: Double; var h: Double
    var zoom = 1.0; var cx = 0.0; var cy = 0.0          // cx, cy: -1...1, 0 = centred
    var fixes: [Stroke]?                                // brush strokes on this photo's mask
    var tilt: Double?                                   // degrees clockwise. Optional, so older posts still open
    var turn: Double { get { tilt ?? 0 } set { tilt = newValue == 0 ? nil : newValue } }
    var painted: Bool { fixes?.contains { $0.add } ?? false }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
    /// Wide and square photos are shown whole on their own slide. Tall ones fill it.
    var fits: Bool { w >= h }
}
struct Slide: Codable, Identifiable, Equatable {
    func photo(_ i: Int) -> Photo? { photos.indices.contains(i) ? photos[i] : nil }
    mutating func edit(_ i: Int, _ c: (inout Photo) -> Void) { if var ph = photo(i) { c(&ph); photos[i] = ph } }
    var id = UUID(); var layout: Layout; var photos: [Photo?]; var whole = false
    // How far a whole photo's frame has grown from showing all of it (0) towards filling its space (1). Nil is 0. Unused when `whole` is off.
    var grow: Double?
    var frameSize: Double { get { whole ? grow ?? 0 : 1 }
        set { let v = min(1, max(0, newValue)); whole = v < 1; grow = v > 0 && v < 1 ? v : nil } }
    var uncropped: Bool { get { frameSize == 0 } set { frameSize = newValue ? 0 : 1 } }
    var canResize: Bool { [.single, .stack, .swipe].contains(layout) }
    // Layouts with boxes only. Optional, so posts saved by older versions still open. Pixels on a 1080-wide slide.
    var boxW: Double?, boxH: Double?, split: Double?
    var bw: Double { get { boxW ?? layout.box.w } set { boxW = newValue } }
    var bh: Double { get { boxH ?? layout.box.h } set { boxH = newValue } }
    // 2x2 grid only (saved as "cutout"). Four photos, then a fifth space while a subject lies on top. Switched off, its photo waits in `parked`.
    var parked: Photo?
    var subject: Bool { get { layout == .cutout && photos.count > 4 }
        set { guard layout == .cutout, newValue != subject else { return }; if newValue { photos.append(parked); parked = nil } else { parked = photos[4]; photos.removeLast(photos.count - 4) } } }
    // Edge settings are in steps of half a slide pixel.
    var who: Int?, trim: Double?, soft: Double?, over: Bool?
    var whom: Int { get { who ?? 0 } set { who = newValue } }
    var trimStep: Double { get { trim ?? 2 } set { trim = newValue } }
    var softStep: Double { get { soft ?? 0 } set { soft = newValue } }
    var overlap: Bool { get { over ?? false } set { over = newValue } }
    // Boxes on a photo only: the background's subject stands in front of the boxes.
    var fore: Bool?
    var subjectOver: Bool { get { layout.over > 0 && fore ?? false } set { fore = newValue } }
    // Text, and what stands in front of it: "auto", "subject" or "sky" (everything but the sky)
    var words: [Words]?, front: String?, reach: Double?
    var texts: [Words] { get { words ?? [] } set { words = newValue } }
    var frontMode: String { get { subjectOver && front != "sky" ? "subject" : front ?? "auto" } set { front = newValue } }
    var skyReach: Double { get { reach ?? 0.4 } set { reach = newValue } }
    // This slide's own border on all four sides, and its own gap between stacked photos. Nil follows the whole post.
    var rim: Double?, seam: Double?
    var trimPx: Double { trimStep / 2 }
    var softPx: Double { softStep / 2 }
    var gap: Double { get { split ?? layout.box.gap } set { split = newValue } }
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
/// Equal boxes with equal gaps that always fit inside `f`, in whole pixels and centred to the exact pixel.
func overBox(_ s: Slide, _ f: CGRect, unit u: Double) -> (w: Double, h: Double, gap: Double) {
    let n = Double(s.layout.over)
    let w = f.width - 2 * max(0, ((f.width - s.bw * u) / 2).rounded())
    var g = min((s.gap * u).rounded(), ((f.height - n * 60 * u) / (n - 1)).rounded(.down))
    var h = min((s.bh * u).rounded(), ((f.height - (n - 1) * g) / n).rounded(.down))
    if (f.height - n * h - (n - 1) * g).truncatingRemainder(dividingBy: 2) != 0 { if n == 2 { g += 1 } else { h -= 1 } }
    return (w, h, g)
}
/// The boxes lying on top of photo `i`, which its subject must not cover.
func boxesOn(_ i: Int, _ s: Slide, _ f: [CGRect]) -> [CGRect] {
    s.layout.boxed && i < 2 ? [f[i + 2]] : s.layout.over > 0 && i == 0 && !s.subjectOver ? Array(f.dropFirst()) : []
}
func frames(_ s: Slide, _ p: Project, unit u: Double) -> [CGRect] {
    let c = canvasSize(s, p, unit: u)
    // Short shapes can't fit the thickest borders, so every photo keeps at least 60 px of height. Linked borders stay equal.
    let two = s.layout == .stack || s.layout.boxed || s.layout == .cutout, room = c.height - (s.layout.over > 0 ? 240 : two ? 120 : 60) * u
    var bx = ((s.rim ?? p.bx) * u).rounded(), by = ((s.rim ?? p.by) * u).rounded(), g = two ? ((s.layout == .stack ? s.seam ?? p.bg : s.gap) * u).rounded() : 0
    if p.linked || s.rim != nil {
        let same = s.layout == .stack && s.rim == nil && s.seam == nil      // the gap is the border's width too
        let most = (same ? room / 3 : (room - g) / 2).rounded(.down)
        if bx > most { bx = most; by = most; if same { g = most } }
    } else { by = min(by, ((room - g) / 2).rounded(.down)) }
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
    if s.layout.over > 0 {
        let f = out[0], n = Double(s.layout.over), (w, h, g) = overBox(s, f, unit: u)
        let y = f.minY + (f.height - n * h - (n - 1) * g) / 2
        return out + (0..<s.layout.over).map { CGRect(x: f.minX + (f.width - w) / 2, y: y + Double($0) * (h + g), width: w, height: h) }
    }
    guard s.whole else { return out }
    return out.enumerated().map { i, r in
        guard i < s.photos.count, let ph = s.photos[i] else { return r }
        let k = min(r.width / ph.w, r.height / ph.h), more = s.frameSize
        func grown(_ v: Double, _ full: Double) -> Double { v + (full - v) * more }
        // same parity as the frame, so the photo is centred to the exact pixel
        func fit(_ v: Double, _ full: Double) -> Double { let x = full - 2 * ((full - v) / 2).rounded(); return x > 0 ? x : full.truncatingRemainder(dividingBy: 2) == 0 ? 2 : 1 }
        let w = fit(grown(ph.w * k, r.width), r.width), h = fit(grown(ph.h * k, r.height), r.height)
        return CGRect(x: r.minX + (r.width - w) / 2, y: r.minY + (r.height - h) / 2, width: w, height: h)
    }
}
/// The size a turned photo must cover to fill `f`.
func spread(_ ph: Photo, _ f: CGRect) -> CGSize {
    let a = abs(ph.turn) * .pi / 180, c = cos(a), s = sin(a); return ph.turn == 0 ? f.size : CGSize(width: f.width * c + f.height * s, height: f.width * s + f.height * c)
}
/// Where the full photo lands so that it always covers `f`.
/// A turned photo is worked out unturned here, and then turned around the frame's middle. It zooms in just enough to leave no empty corners.
func placement(_ ph: Photo, _ f: CGRect) -> (scale: Double, rect: CGRect) {
    if ph.turn != 0 {
        let n = spread(ph, f), k = max(n.width / ph.w, n.height / ph.h) * max(1, ph.zoom), w = ph.w * k, h = ph.h * k
        return (k, CGRect(x: f.midX - w / 2 - (w - n.width) / 2 * ph.cx, y: f.midY - h / 2 - (h - n.height) / 2 * ph.cy, width: w, height: h))
    }
    let k = max(f.width / ph.w, f.height / ph.h) * max(1, ph.zoom)
    let w = ph.w * k, h = ph.h * k
    return (k, CGRect(x: f.minX - (w - f.width) / 2 * (1 + ph.cx), y: f.minY - (h - f.height) / 2 * (1 + ph.cy), width: w, height: h))
}

// ---------- Export: one resample, one JPEG save ----------
struct Oops: LocalizedError { var errorDescription: String?; init(_ s: String) { errorDescription = s } }
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
let ci = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!,
                             .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false, .highQualityDownsample: true])

/// Rounding in the resize leaves photos up to 0.05% see-through, which let the border colour tint dark pixels. This makes them solid again.
/// Real transparency in a PNG is kept.
func solid(_ i: CIImage) -> CIImage {
    i.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.002)])
        .applyingFilter("CIColorClamp", parameters: ["inputMinComponents": CIVector(x: -8, y: -8, z: -8, w: 0), "inputMaxComponents": CIVector(x: 8, y: 8, z: 8, w: 1)])
}
/// Lays one picture over another the way the window does, so see-through words and soft edges export with the strength you saw.
func lay(_ top: CIImage, over under: CIImage) -> CIImage {
    let e = top.extent.intersection(under.extent); guard !e.isEmpty else { return under }
    let t = top.cropped(to: e), plain = t.composited(over: under)
    let soft = t.applyingFilter("CILinearToSRGBToneCurve").composited(over: under.cropped(to: e).applyingFilter("CILinearToSRGBToneCurve")).applyingFilter("CISRGBToneCurveToLinear")
    // only where the top is partly see-through, so that every other pixel stays exactly as it was
    func mask(_ k: Double, _ add: Double) -> CIImage { let z = CIVector(x: 0, y: 0, z: 0, w: 0)
        return t.applyingFilter("CIColorMatrix", parameters: ["inputRVector": z, "inputGVector": z, "inputBVector": z, "inputAVector": CIVector(x: 0, y: 0, z: 0, w: k), "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: add)]).applyingFilter("CIColorClamp") }
    let some = soft.applyingFilter("CIBlendWithAlphaMask", parameters: ["inputBackgroundImage": plain, "inputMaskImage": mask(500, 0)])
    return some.applyingFilter("CIBlendWithAlphaMask", parameters: ["inputBackgroundImage": plain, "inputMaskImage": mask(-500, 500)]).cropped(to: e).composited(over: under)
}
func render(_ s: Slide, _ p: Project) throws -> [CGImage] {
    let u = Double(p.outW) / 1080, size = canvasSize(s, p, unit: u), full = CGRect(origin: .zero, size: size)
    var canvas = CIImage(color: CIColor(red: p.color[0], green: p.color[1], blue: p.color[2], colorSpace: sRGB)!).cropped(to: full)
    var puts: [(Double, (CIImage) throws -> CIImage)?] = [], backdrop = canvas      // backdrop: the slide before any boxes
    let all = frames(s, p, unit: u)
    func flip(_ f: CGRect) -> CGRect { CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height) }
    func write(_ behind: Bool) throws {
        for w in s.texts where w.behind == behind && !w.text.isEmpty {
            guard let i = wordsImage(w, unit: u) else { throw Oops("The text “\(w.text.prefix(20))” is too big to export at this size. Make it smaller, or pick a smaller export size.") }
            let r = flip(wordsRect(w, i, canvas: size))
            canvas = lay(CIImage(cgImage: i).transformed(by: .init(translationX: r.minX, y: r.minY)).cropped(to: full), over: canvas) }
    }
    for (i, f) in all.enumerated() {
        guard i < s.photos.count, let ph = s.photos[i] else { puts.append(nil); continue }
        guard let src = CIImage(contentsOf: ph.url, options: [.applyOrientationProperty: true]) else { throw Oops("Could not open \(ph.name)") }
        let img = src.transformed(by: .init(translationX: -src.extent.minX, y: -src.extent.minY))
        var now = ph; now.w = img.extent.width; now.h = img.extent.height
        let (k, r) = placement(now, f)
        let put: (CIImage) throws -> CIImage = now.turn != 0
            ? { try turned($0, scale: k, at: CGPoint(x: r.minX, y: size.height - r.maxY), degrees: now.turn, around: CGPoint(x: f.midX, y: size.height - f.midY), within: flip(f)) }
            : { let l = CIFilter.lanczosScaleTransform(); l.inputImage = $0; l.scale = Float(k); l.aspectRatio = 1
                // whole-pixel move, so nothing is interpolated a second time
                return l.outputImage!.transformed(by: .init(translationX: r.minX.rounded(), y: (size.height - r.maxY).rounded())) }
        puts.append((k, put))
        let scaled = solid(try put(img.clampedToExtent()))
        canvas = scaled.cropped(to: CGRect(x: f.minX, y: size.height - f.maxY, width: f.width, height: f.height)).composited(over: canvas)
        if i == 0 { backdrop = canvas }
    }
    /// Photo `i`'s subject, using the photo's own pixels as already rendered in `from`. Only the mask is scaled.
    func standing(_ i: Int, from: CIImage) throws -> CIImage? {
        guard let ph = s.photos[i], let (k, put) = puts[i], let sub = try? frontSubject(ph, s) else { return nil }
        // the mask carries on past the photo's edges, as the photo does, so nothing shows through along them
        let whole = CGRect(origin: .zero, size: sub.size)
        let mask = try put(edgeMask(ph.url, sub, trim: s.trimPx * u / k, soft: s.softPx * u / k, fixes: ph.fixes).composited(over: CIImage(color: .black).cropped(to: whole)).cropped(to: whole).clampedToExtent())
        let black = CIImage(color: .black).cropped(to: full)
        let m = mask.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.002, y: 0, z: 0, w: 0)]).applyingFilter("CIColorClamp").cropped(to: flip(all[i])).composited(over: black)
        return solid(from.applyingFilter("CIBlendWithRedMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m])).cropped(to: flip(all[i]))
    }
    if s.subjectOver, let top = try standing(0, from: backdrop) { canvas = lay(top, over: canvas) }
    let plain = canvas
    try write(true)
    for i in cellsBehindWords(s, p) {   // put each photo's subject back over the words, on exactly the same pixels
        guard var top = try standing(i, from: plain) else { continue }
        for b in boxesOn(i, s, all) { top = top.applyingFilter("CISourceOutCompositing", parameters: ["inputBackgroundImage": CIImage(color: .white).cropped(to: flip(b))]) }
        canvas = lay(top, over: canvas)
    }
    if s.subject, let ph = s.photos[4] {
        let f = inner(s, p, unit: u), sub = try cutSubject(ph, s)
        let (k, r) = subjectRect(ph, box: sub.box.size, stands: sub.standsOnEdge, in: f)
        let whole = try cutImage(ph.url, sub, trim: s.trimPx * u / k, soft: s.softPx * u / k, fixes: ph.fixes).transformed(by: .init(translationX: -sub.box.minX, y: -sub.box.minY)), up: CIImage
        if ph.turn != 0 { up = try turned(whole, scale: k, at: CGPoint(x: r.minX, y: size.height - r.maxY), degrees: ph.turn, around: CGPoint(x: r.midX, y: size.height - r.midY), within: full) }
        else { let l = CIFilter.lanczosScaleTransform(); l.inputImage = whole; l.scale = Float(k); l.aspectRatio = 1
            up = l.outputImage!.transformed(by: .init(translationX: r.minX.rounded(), y: (size.height - r.maxY).rounded())) }
        canvas = lay(up.cropped(to: s.overlap ? full : flip(f)), over: canvas)
    }
    try write(false)
    guard let cg = ci.createCGImage(canvas, from: full, format: .RGBA8, colorSpace: sRGB) else { throw Oops("Rendering failed") }
    if s.layout != .swipe { return [cg] }
    return [0, 1].map { cg.cropping(to: CGRect(x: $0 * p.outW, y: 0, width: p.outW, height: Int(size.height)))! }
}
func opaque(_ i: CGImage) -> CGImage {
    let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    c.interpolationQuality = .none; c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return c.makeImage()!
}
/// `date` is stored in the file, so that a phone sorts the slides in posting order.
func write(_ img: CGImage, to url: URL, _ p: Project, date: Date = Date()) throws {
    let type = p.png ? UTType.png : .jpeg
    guard let d = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil) else { throw Oops("Cannot write \(url.lastPathComponent)") }
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy:MM:dd HH:mm:ss"; let day = f.string(from: date)
    var info: [CFString: Any] = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: day, kCGImagePropertyExifDateTimeDigitized: day]]
    if !p.png { info[kCGImageDestinationLossyCompressionQuality] = p.quality }
    CGImageDestinationAddImage(d, opaque(img), info as CFDictionary)
    guard CGImageDestinationFinalize(d) else { throw Oops("Cannot write \(url.lastPathComponent)") }
}
/// Each file is saved while the next slide renders. At most three finished pictures wait at once.
func exportAll(_ p: Project, to dir: URL, progress: (Int) -> Void = { _ in }) throws -> [URL] {
    var out: [URL] = [], failed: Error?; let start = Date()
    let saving = DispatchQueue(label: "saving", qos: .userInitiated), room = DispatchSemaphore(value: 3)
    // found out before anything is written, rather than halfway through
    for s in p.slides { for ph in s.photos.compactMap({ $0 }) where !FileManager.default.isReadableFile(atPath: ph.path) { throw Oops("\(ph.name) can't be opened. It may have been moved or renamed.") } }
    do {
        for (i, s) in p.slides.enumerated() {
            progress(i)
            try autoreleasepool {
                for img in try render(s, p) {
                    let u = dir.appendingPathComponent(String(format: "%02d.%@", out.count + 1, p.png ? "png" : "jpg")), date = start.addingTimeInterval(Double(out.count))
                    guard !FileManager.default.fileExists(atPath: u.path) else { throw Oops("\(u.lastPathComponent) is already in that folder, and nothing is ever overwritten.") }
                    out.append(u); room.wait()
                    saving.async { defer { room.signal() }; if failed == nil { do { try autoreleasepool { try write(img, to: u, p, date: date) } } catch { failed = error } } }
                }
            }
            if i % 4 == 3, let e = saving.sync(execute: { failed }) { throw e }     // no point rendering the rest
        }
    } catch { saving.sync {}; throw error }
    if let e = saving.sync(execute: { failed }) { throw e }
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
/// Where a missing photo is now, if only the ending of its name changed, as in .heic to .HIF. It must be the same size, so a different picture is never used.
/// Each name is tried directly, because macOS lets the app open photos in folders it may not list.
func renamed(_ ph: Photo) -> String? {
    let fm = FileManager.default, base = ph.url.deletingPathExtension(), was = ph.url.pathExtension.lowercased(), all = [["HIF", "hif"], ["heic", "HEIC"], ["heif", "HEIF"]]
    guard all.contains(where: { $0.contains(was) }), !fm.fileExists(atPath: ph.path) else { return nil }
    let there = all.compactMap { $0.map { base.appendingPathExtension($0) }.first { fm.fileExists(atPath: $0.path) } }
    guard there.count == 1, let new = loadPhoto(there[0]), new.w == ph.w, new.h == ph.h else { return nil }
    return there[0].path
}
extension Project {
    mutating func move(_ old: String, to new: String) { for i in slides.indices { for c in slides[i].photos.indices where slides[i].photos[c]?.path == old { slides[i].photos[c]!.path = new }; if slides[i].parked?.path == old { slides[i].parked!.path = new } } }
}
/// Changes whenever the file is saved again, so nothing old is reused.
func saved(_ url: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }
func previewImage(_ url: URL) -> CGImage? {
    guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
    return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: 2600, kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
}
func shrink(_ g: CGImage, to most: Int) -> CGImage? {
    let k = min(1, Double(most) / Double(max(g.width, g.height))), w = max(1, Int(Double(g.width) * k)), h = max(1, Int(Double(g.height) * k))
    let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    c?.interpolationQuality = .high; c?.draw(g, in: CGRect(x: 0, y: 0, width: w, height: h)); return c?.makeImage()
}
/// Without a layout every photo gets its own slide: tall ones fill it, wide ones are shown whole with the same side borders.
func arrange(_ photos: [Photo], as l: Layout?) -> [Slide] {
    if l == .boxes { return stride(from: 0, to: photos.count, by: 4).map { Slide(layout: .boxes, photos: boxCells(Array(photos[$0..<min($0 + 4, photos.count)]))) } }
    if l == .cutout { return stride(from: 0, to: photos.count, by: 4).map { a in Slide(layout: .cutout, photos: (a..<a + 4).map { $0 < photos.count ? photos[$0] : nil }, split: 0, rim: 0) } }     // starts with no borders
    if let l, l.over > 0 { return stride(from: 0, to: photos.count, by: l.holds).map { a in Slide(layout: l, photos: (a..<a + l.holds).map { $0 < photos.count ? photos[$0] : nil }) } }
    var out: [Slide] = [], held: Photo?, spot = 0
    for ph in photos {
        if l == .swap {
            if let a = held { out[spot].photos = swapCells(a, ph); held = nil }
            else { held = ph; spot = out.count; out.append(Slide(layout: .swap, photos: swapCells(ph, nil))) }
        } else if l == .stack {
            if let a = held { out[spot] = Slide(layout: .stack, photos: [a, ph]); held = nil }
            else { held = ph; spot = out.count; out.append(Slide(layout: .stack, photos: [ph, nil])) }
        } else { out.append(Slide(layout: l ?? .single, photos: [ph], whole: l == nil && ph.fits)) }
    }
    return out
}
