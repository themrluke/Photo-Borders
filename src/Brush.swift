import SwiftUI
import AppKit
import CoreImage

/// One brush stroke on a photo's mask. It adds to the mask or takes away from it. Places run from 0 to 1 across the photo, from the top left.
struct Stroke: Codable, Hashable {
    var add = true
    var r = 0.01                // radius, as a share of the photo's longer side
    var pts: [Double] = []      // x, y, x, y...
    var feather: Double?        // 0 to 1: how much of the brush fades out. Nil in older posts, which had a hard brush.
    /// The solid part, and the blur that fades it out to about the brush's full size. The middle stays at full strength.
    var core: Double { r * (1 - 0.4 * (feather ?? 0)) }
    var blur: Double { r * 0.2 * (feather ?? 0) }
    var spread: Double { core + 3 * blur }
    func path(_ s: CGSize) -> CGPath {
        let q = CGMutablePath(); guard pts.count > 1 else { return q }
        q.move(to: CGPoint(x: pts[0] * s.width, y: pts[1] * s.height))
        if pts.count < 4 { q.addLine(to: CGPoint(x: pts[0] * s.width + 0.01, y: pts[1] * s.height)) }    // a single click leaves a dot
        for i in stride(from: 2, to: pts.count - 1, by: 2) { q.addLine(to: CGPoint(x: pts[i] * s.width, y: pts[i + 1] * s.height)) }
        return q
    }
}
/// All strokes as one picture to lay over a mask: white adds, black takes away, clear leaves it alone.
func strokeLayer(_ all: [Stroke], _ full: CGRect) -> CIImage? {
    let long = max(full.width, full.height), k = min(1, 3000 / long), w = Int((full.width * k).rounded()), h = Int((full.height * k).rounded())
    guard w > 0, h > 0, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.translateBy(x: 0, y: Double(h)); c.scaleBy(x: 1, y: -1); c.setLineCap(.round); c.setLineJoin(.round)
    for s in all {
        let colour = s.add ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1), d = Double(max(w, h)), b = s.blur * d
        c.saveGState(); c.setStrokeColor(colour); c.setLineWidth(max(1, 2 * s.core * d))
        // a feathered stroke is the shadow of one drawn out of sight, so a stroke that crosses itself doesn't build up
        if b > 0.3 { c.setShadow(offset: CGSize(width: 4 * d, height: 0), blur: 2 * b, color: colour); c.translateBy(x: -4 * d, y: 0) }
        c.addPath(s.path(CGSize(width: w, height: h))); c.strokePath(); c.restoreGState()
    }
    return c.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]).transformed(by: .init(scaleX: full.width / Double(w), y: full.height / Double(h)))
        .clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": long * 0.0006])
        // the blur leaves solid parts a fraction short of full strength
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.01)]).applyingFilter("CIColorClamp").cropped(to: full) }      // about as soft as the found edges
}
/// The part of the photo a mask covers once it is fixed by hand. The subject's own box still decides its size and place.
func reach(_ s: Subject, _ fixes: [Stroke]?, soft: Double = 0) -> CGRect {
    let room = soft > 0.2 && s.mask != nil ? 3 * soft : 0       // for a softened edge to fade out
    var b = s.box.insetBy(dx: -room, dy: -room)
    let long = max(s.size.width, s.size.height)
    for f in fixes ?? [] where f.add {
        let e = f.path(s.size).boundingBoxOfPath.insetBy(dx: -f.spread * long - long * 0.003 - room, dy: -f.spread * long - long * 0.003 - room)
        if !e.isNull { b = b.union(CGRect(x: e.minX, y: s.size.height - e.maxY, width: e.width, height: e.height)) }
    }
    return b == s.box ? b : b.integral.intersection(CGRect(origin: .zero, size: s.size))
}
/// For a photo where nothing was found, so the mask is made only by hand.
func emptySubject(_ url: URL) throws -> Subject {
    let e = try openImage(url).extent
    return Subject(mask: CIImage(color: .black).cropped(to: e), box: e, size: e.size, count: 1)
}
func cutSubject(_ ph: Photo, _ s: Slide) throws -> Subject {
    do { return try findSubject(ph.url, who: s.whom) } catch { if ph.painted { return try emptySubject(ph.url) }; throw error }
}
/// The finished mask, strokes included, as a tint to lay over the photo while painting. Nothing when there is no mask yet.
func maskTint(_ ph: Photo, _ s: Slide, cut: Bool, scale k: Double) -> CGImage? {
    guard let sub = try? (cut ? cutSubject(ph, s) : frontSubject(ph, s)), let m = try? edgeMask(ph.url, sub, trim: s.trimPx / k, soft: s.softPx / k, fixes: ph.fixes) else { return nil }
    let z = min(1, 2600 / max(sub.size.width, sub.size.height)), full = CGRect(origin: .zero, size: sub.size)
    let tint = CIImage(color: CIColor(red: 1, green: 0.2, blue: 0.6, colorSpace: sRGB)!).cropped(to: full)
    let i = tint.applyingFilter("CIBlendWithRedMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m.composited(over: CIImage(color: .black).cropped(to: full))])
        .transformed(by: .init(scaleX: z, y: z), highQualityDownsample: true)
    return ci.createCGImage(i, from: CGRect(x: 0, y: 0, width: (full.width * z).rounded(.down), height: (full.height * z).rounded(.down)), format: .RGBA8, colorSpace: sRGB)
}

struct Painting: Identifiable, Equatable { let slide: UUID, cell: Int; var id: String { "\(slide)\(cell)" } }
/// Each part of the window redraws only for what it reads here. `ObservableObject` is only so that `@StateObject` can hold it.
@Observable final class Brush: ObservableObject {
    var zoom = 1.0
    var look = CGPoint(x: 0.5, y: 0.5)    // the place in the photo at the middle of the view
    var size = 36.0                       // on screen, so zooming in gives a finer brush
    var feather = 0.5
    var adding = true
    var now: Stroke?
    var at: CGPoint?
    var tint: CGImage?
    var done: [Stroke] = []                          // the strokes already in the tint
    @ObservationIgnored var busy = false
    @ObservationIgnored var again = false
    /// Strokes to draw on top until the tint has them. After an undo there are none, and the tint follows a moment later.
    func waiting(_ all: [Stroke]) -> [Stroke] { all.starts(with: done) ? Array(all.dropFirst(done.count)) : [] }
    var ready = false
    var view = CGSize.zero
    var photo = CGSize(width: 1, height: 1)
    @ObservationIgnored var start: CGPoint?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private(set) static weak var shown: Brush?       // so the tests can look at the open window
    var scale: Double { min(view.width / photo.width, view.height / photo.height) * zoom }
    var rect: CGRect { let k = scale; return CGRect(x: view.width / 2 - look.x * photo.width * k, y: view.height / 2 - look.y * photo.height * k, width: photo.width * k, height: photo.height * k) }
    func place(_ p: CGPoint) -> CGPoint { let r = rect; return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
    func keepInView() {
        func fit(_ v: Double, _ full: Double, _ seen: Double) -> Double { let half = seen / full / 2; return half >= 0.5 ? 0.5 : min(1 - half, max(half, v)) }
        look = CGPoint(x: fit(look.x, photo.width * scale, view.width), y: fit(look.y, photo.height * scale, view.height))
    }
    /// The place under `p` stays where it is.
    func zoom(to z: Double, about p: CGPoint?) {
        let p = p ?? CGPoint(x: view.width / 2, y: view.height / 2), was = place(p); zoom = min(12, max(1, z)); let now = place(p); follow()
        look = CGPoint(x: look.x + was.x - now.x, y: look.y + was.y - now.y); keepInView()
    }
    /// Where the Zoom slider stands. Redrawing it is most of the work of a zoom, so it follows about 15 times a second and catches up at the end.
    private(set) var dial = 1.0
    @ObservationIgnored private var due = false
    private func follow() { guard !due else { return }; due = true; DispatchQueue.main.asyncAfter(deadline: .now() + 0.066) { [weak self] in guard let self else { return }; self.due = false; self.dial = self.zoom } }
    func turn(to z: Double) { zoom(to: z, about: nil); dial = zoom }      // the slider itself is being dragged
    func pan(_ dx: Double, _ dy: Double) { let r = rect; guard r.width > 0 else { return }; look = CGPoint(x: look.x - dx / r.width, y: look.y - dy / r.height); keepInView() }
    func open() {
        guard monitor == nil else { return }; Self.shown = self
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .magnify]) { [weak self] e in
            guard let self else { return e }
            // each pinch event says how much was added since the last one
            if e.type == .magnify { guard e.window?.sheetParent != nil else { return e }; self.zoom(to: self.zoom * (1 + e.magnification), about: self.at); return nil }
            guard self.at != nil else { return e }
            // a trackpad moves around the photo, a mouse wheel zooms
            if e.hasPreciseScrollingDeltas && !e.modifierFlags.contains(.command) { self.pan(e.scrollingDeltaX, e.scrollingDeltaY) } else { self.zoom(to: self.zoom * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)), about: self.at) }
            return nil
        }
    }
    func close() { if let m = monitor { NSEvent.removeMonitor(m); monitor = nil } }
    deinit { close() }
}
/// Painting on a photo's mask. Pink is what stays in front.
struct MaskEditor: View {
    @Environment(Store.self) var st
    @StateObject var b = Brush()
    let t: Painting
    /// Nearly the whole screen, for room to work.
    static var room: CGSize {
        let s = (NSApp.mainWindow?.screen ?? NSScreen.main)?.visibleFrame.size ?? CGSize(width: 1280, height: 800)
        return CGSize(width: max(916, (s.width * 0.95).rounded()), height: max(620, (s.height * 0.93).rounded()))
    }
    var body: some View {
        if let i = st.index(t.slide), let ph = st.p.slides[i].photo(t.cell) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fix the mask by hand").font(.title3).bold()
                    Text(t.cell == 4 ? "Pink is the part that is cut out." : "Pink is the part that stands in front.").foregroundStyle(.secondary)
                }
                GeometryReader { g in canvas(ph).onAppear { size(g.size, ph) }.onChange(of: g.size) { _, n in size(n, ph) } }
                    .background(Color(white: 0.12)).clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay { if !b.ready { ProgressView("Finding the subject…").padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) } }
                HStack(spacing: 14) {
                    BrushDials(b: b)
                    Spacer()
                    Button { st.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!st.canUndo).help("Undo").accessibilityLabel("Undo")
                    Button { st.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!st.canRedo).help("Redo").accessibilityLabel("Redo")
                    Button("Clear all") { change { $0.fixes = nil } }.disabled(ph.fixes == nil).help("Go back to the mask the app found")
                    Button("Done") { st.painting = nil }.keyboardShortcut(.defaultAction)
                }
                Text("Hold Option to swap between adding and removing. Scroll to move around, and pinch to zoom.").font(.callout).foregroundStyle(.secondary)
            }.padding(18).frame(width: Self.room.width, height: Self.room.height)
            .onAppear { b.open(); st.need(ph.path, large: true); load() }.onDisappear { b.close() }
            .onChange(of: ph.fixes) { _, _ in load() }
        } else { Color.clear.frame(width: 10, height: 10).onAppear { st.painting = nil } }
    }
    func canvas(_ ph: Photo) -> some View {
        ZStack {
            BrushPhoto(b: b, image: st.previews[ph.path] ?? st.thumbs[ph.path])
            BrushTint(b: b, all: ph.fixes ?? [])
            BrushRing(b: b)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onContinuousHover { if case .active(let p) = $0 { b.at = p } else { b.at = nil } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            guard b.ready else { return }; b.at = g.location
            if b.start != g.startLocation || b.now == nil {
                b.start = g.startLocation; let p = b.place(g.startLocation)
                b.now = Stroke(add: b.adding != NSEvent.modifierFlags.contains(.option), r: b.size / 2 / max(b.rect.width, b.rect.height), pts: [tidy(p.x), tidy(p.y)], feather: b.feather < 0.02 ? nil : (b.feather * 100).rounded() / 100)
            }
            let p = b.place(g.location), q = b.now!.pts.suffix(2), r = b.rect
            if hypot((p.x - q.first!) * r.width, (p.y - q.last!) * r.height) >= max(1.5, b.size * 0.06) { b.now!.pts += [tidy(p.x), tidy(p.y)] }
        }.onEnded { _ in if let s = b.now { b.now = nil; change { $0.fixes = ($0.fixes ?? []) + [s] } } })
    }
    func tidy(_ v: Double) -> Double { (v * 100_000).rounded() / 100_000 }      // keeps the saved post small
    func size(_ s: CGSize, _ ph: Photo) { b.view = s; b.photo = CGSize(width: ph.w, height: ph.h); b.keepInView() }
    func change(_ f: (inout Photo) -> Void) { st.step(); if let i = st.index(t.slide) { st.p.slides[i].edit(t.cell, f) } }
    /// Works out the finished mask, with Trim and Soften, and shows it. One at a time, and then the newest.
    func load() {
        guard !b.busy else { b.again = true; return }
        guard let i = st.index(t.slide), let ph = st.p.slides[i].photo(t.cell) else { return }
        b.busy = true; let s = st.p.slides[i], p = st.p, cut = t.cell == 4
        DispatchQueue.global(qos: .userInitiated).async {
            let fr = frames(s, p, unit: 1), k = cut ? 1 : placement(ph, fr[min(t.cell, fr.count - 1)]).scale
            let real = cut ? ((try? cutSubject(ph, s)).map { subjectRect(ph, box: $0.box.size, stands: $0.standsOnEdge, in: inner(s, p, unit: 1)).scale } ?? 1) : k
            let m = maskTint(ph, s, cut: cut, scale: real); DispatchQueue.main.async {
                b.done = ph.fixes ?? []; b.tint = m; b.ready = true; b.busy = false; if b.again { b.again = false; load() } }
        }
    }
}
/// Lays a finished picture over the photo's place. Zooming and moving only change where it goes, so nothing is drawn again.
struct Placed: ViewModifier {
    let b: Brush
    func body(content: Content) -> some View {
        let k = min(b.view.width / b.photo.width, b.view.height / b.photo.height), z = b.zoom
        content.frame(width: max(1, b.photo.width * k), height: max(1, b.photo.height * k)).scaleEffect(z)
            .offset(x: (0.5 - b.look.x) * b.photo.width * k * z, y: (0.5 - b.look.y) * b.photo.height * k * z)
    }
}
struct BrushPhoto: View {
    let b: Brush, image: NSImage?
    var body: some View { if let image { Image(nsImage: image).resizable().modifier(Placed(b: b)) } }
}
/// The mask in pink, with any strokes it doesn't have yet.
struct BrushTint: View {
    let b: Brush, all: [Stroke]
    var body: some View {
        let new = b.waiting(all) + [b.now].compactMap { $0 }
        if new.isEmpty { tint.opacity(0.55) } else {
            ZStack {
                tint
                ForEach(Array(new.enumerated()), id: \.offset) { _, f in BrushStroke(b: b, f: f).blendMode(f.add ? .normal : .destinationOut) }
            }.frame(width: b.view.width, height: b.view.height).clipped().compositingGroup().opacity(0.55)
        }
    }
    @ViewBuilder var tint: some View { if let m = b.tint { Image(decorative: m, scale: 1).resizable().modifier(Placed(b: b)) } }
}
struct BrushStroke: View {
    let b: Brush, f: Stroke
    var body: some View {
        Canvas { c, _ in
            let r = b.rect, d = max(r.width, r.height)
            if f.blur > 0 { c.addFilter(.blur(radius: f.blur * d)) }
            c.stroke(Path(f.path(r.size)).offsetBy(dx: r.minX, dy: r.minY), with: .color(Color(.sRGB, red: 1, green: 0.2, blue: 0.6)), style: StrokeStyle(lineWidth: 2 * f.core * d, lineCap: .round, lineJoin: .round))
        }
    }
}
struct BrushRing: View {
    let b: Brush
    var body: some View {
        if let a = b.at {
            ZStack { Circle().stroke(.black.opacity(0.6), lineWidth: 3); Circle().stroke(.white, lineWidth: 1.3) }.frame(width: b.size, height: b.size)
                .offset(x: a.x - b.view.width / 2, y: a.y - b.view.height / 2).allowsHitTesting(false)
        }
    }
}
struct BrushDials: View {
    @Bindable var b: Brush
    var body: some View {
        Picker("Brush", selection: $b.adding) { Text("Add").tag(true); Text("Remove").tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 150).help("Hold Option to swap while you paint")
        HStack(spacing: 6) { Text("Brush size").fixedSize(); Slider(value: $b.size, in: 4...160).frame(width: 90) }
        HStack(spacing: 6) { Text("Feather").fixedSize(); Slider(value: $b.feather, in: 0...1).frame(width: 70) }.help("How softly the brush's edge fades out")
        HStack(spacing: 6) { Text("Zoom").fixedSize(); ZoomDial(b: b) }
    }
}
struct ZoomDial: View {
    let b: Brush
    var body: some View { Slider(value: Binding(get: { log2(b.dial) }, set: { b.turn(to: pow(2, $0)) }), in: 0...log2(12)).frame(width: 70) }
}
extension Project {
    /// The post with every position and zoom set back, to tell whether anything else changed.
    var still: Project { var q = self
        for i in q.slides.indices { for c in q.slides[i].photos.indices where q.slides[i].photos[c] != nil { q.slides[i].photos[c]!.cx = 0; q.slides[i].photos[c]!.cy = 0; q.slides[i].photos[c]!.zoom = 1; q.slides[i].photos[c]!.tilt = nil; q.slides[i].photos[c]!.fixes = nil }
            if let w = q.slides[i].words { for j in w.indices { q.slides[i].words![j].x = 0; q.slides[i].words![j].y = 0; q.slides[i].words![j].size = 1 } } }
        return q }
}
