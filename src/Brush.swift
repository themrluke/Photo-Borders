import SwiftUI
import AppKit
import CoreImage

/// One brush stroke on a photo's mask. It adds to the mask or takes away from it. Places run from 0 to 1 across the photo, from the top left.
struct Stroke: Codable, Hashable {
    var add = true
    var r = 0.01                // radius, as a share of the photo's longer side
    var pts: [Double] = []      // x, y, x, y...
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
        c.setStrokeColor(s.add ? CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1) : CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        c.setLineWidth(max(1, 2 * s.r * Double(max(w, h)))); c.addPath(s.path(CGSize(width: w, height: h))); c.strokePath()
    }
    return c.makeImage().map { CIImage(cgImage: $0, options: [.colorSpace: NSNull()]).transformed(by: .init(scaleX: full.width / Double(w), y: full.height / Double(h)))
        .clampedToExtent().applyingFilter("CIGaussianBlur", parameters: ["inputRadius": long * 0.0006])
        // the blur leaves solid parts a fraction short of full strength
        .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 1.01)]).applyingFilter("CIColorClamp").cropped(to: full) }      // about as soft as the found edges
}
/// The part of the photo a mask covers once it is fixed by hand. The subject's own box still decides its size and place.
func reach(_ s: Subject, _ fixes: [Stroke]?, soft: Double = 0) -> CGRect {
    var b = soft > 0.2 && s.mask != nil ? s.box.insetBy(dx: -3 * soft, dy: -3 * soft) : s.box       // room for a softened edge to fade out
    let long = max(s.size.width, s.size.height)
    for f in fixes ?? [] where f.add {
        let e = f.path(s.size).boundingBoxOfPath.insetBy(dx: -f.r * long - long * 0.003, dy: -f.r * long - long * 0.003)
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
/// The mask before any strokes, as a tint to lay over the photo while painting. Nothing when no subject was found.
func maskTint(_ ph: Photo, _ s: Slide, cut: Bool, scale k: Double) -> CGImage? {
    var bare = ph; bare.fixes = nil
    guard let sub = try? (cut ? cutSubject(bare, s) : frontSubject(bare, s)), let m = try? edgeMask(ph.url, sub, trim: s.trimPx / k, soft: s.softPx / k) else { return nil }
    let z = min(1, 2600 / max(sub.size.width, sub.size.height)), full = CGRect(origin: .zero, size: sub.size)
    let tint = CIImage(color: CIColor(red: 1, green: 0.2, blue: 0.6, colorSpace: sRGB)!).cropped(to: full)
    let i = tint.applyingFilter("CIBlendWithRedMask", parameters: ["inputBackgroundImage": CIImage.empty(), "inputMaskImage": m.composited(over: CIImage(color: .black).cropped(to: full))])
        .transformed(by: .init(scaleX: z, y: z), highQualityDownsample: true)
    return ci.createCGImage(i, from: CGRect(x: 0, y: 0, width: (full.width * z).rounded(.down), height: (full.height * z).rounded(.down)), format: .RGBA8, colorSpace: sRGB)
}

struct Painting: Identifiable, Equatable { let slide: UUID, cell: Int; var id: String { "\(slide)\(cell)" } }
final class Brush: ObservableObject {
    @Published var zoom = 1.0
    @Published var look = CGPoint(x: 0.5, y: 0.5)    // the place in the photo at the middle of the view
    @Published var size = 36.0                       // on screen, so zooming in gives a finer brush
    @Published var adding = true
    @Published var now: Stroke?
    @Published var at: CGPoint?
    @Published var tint: CGImage?
    @Published var ready = false
    var view = CGSize.zero, photo = CGSize(width: 1, height: 1), start: CGPoint?
    private var monitor: Any?
    var scale: Double { min(view.width / photo.width, view.height / photo.height) * zoom }
    var rect: CGRect { let k = scale; return CGRect(x: view.width / 2 - look.x * photo.width * k, y: view.height / 2 - look.y * photo.height * k, width: photo.width * k, height: photo.height * k) }
    func place(_ p: CGPoint) -> CGPoint { let r = rect; return CGPoint(x: (p.x - r.minX) / r.width, y: (p.y - r.minY) / r.height) }
    func keepInView() {
        func fit(_ v: Double, _ full: Double, _ seen: Double) -> Double { let half = seen / full / 2; return half >= 0.5 ? 0.5 : min(1 - half, max(half, v)) }
        look = CGPoint(x: fit(look.x, photo.width * scale, view.width), y: fit(look.y, photo.height * scale, view.height))
    }
    /// The place under `p` stays where it is.
    func zoom(to z: Double, about p: CGPoint?) {
        let p = p ?? CGPoint(x: view.width / 2, y: view.height / 2), was = place(p); zoom = min(12, max(1, z)); let now = place(p)
        look = CGPoint(x: look.x + was.x - now.x, y: look.y + was.y - now.y); keepInView()
    }
    func pan(_ dx: Double, _ dy: Double) { let r = rect; guard r.width > 0 else { return }; look = CGPoint(x: look.x - dx / r.width, y: look.y - dy / r.height); keepInView() }
    func open() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, self.at != nil else { return e }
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
    @GestureState var pinch: Double?
    let t: Painting
    var body: some View {
        if let i = st.index(t.slide), let ph = st.p.slides[i].photo(t.cell) {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fix the mask by hand").font(.title3).bold()
                    Text(t.cell == 4 ? "Pink is the part that is cut out." : "Pink is the part that stands in front.").foregroundStyle(.secondary)
                }
                GeometryReader { g in canvas(ph).onAppear { size(g.size, ph) }.onChange(of: g.size) { _, n in size(n, ph) } }
                    .frame(minWidth: 880, minHeight: 500).background(Color(white: 0.12)).clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay { if !b.ready { ProgressView("Finding the subject…").padding(14).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8)) } }
                HStack(spacing: 14) {
                    Picker("Brush", selection: $b.adding) { Text("Add").tag(true); Text("Remove").tag(false) }.pickerStyle(.segmented).labelsHidden().frame(width: 150).help("Hold Option to swap while you paint")
                    HStack(spacing: 6) { Text("Brush size").fixedSize(); Slider(value: $b.size, in: 4...160).frame(width: 130) }
                    HStack(spacing: 6) { Text("Zoom").fixedSize(); Slider(value: Binding(get: { log2(b.zoom) }, set: { b.zoom(to: pow(2, $0), about: nil) }), in: 0...log2(12)).frame(width: 110) }
                    Spacer()
                    Button { st.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!st.canUndo).help("Undo").accessibilityLabel("Undo")
                    Button { st.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!st.canRedo).help("Redo").accessibilityLabel("Redo")
                    Button("Clear all") { change { $0.fixes = nil } }.disabled(ph.fixes == nil).help("Go back to the mask the app found")
                    Button("Done") { st.painting = nil }.keyboardShortcut(.defaultAction)
                }
                Text("Hold Option to swap between adding and removing. Scroll to move around, and pinch to zoom.").font(.callout).foregroundStyle(.secondary)
            }.padding(18)
            .onAppear { b.open(); load(ph, st.p.slides[i]) }.onDisappear { b.close() }
        } else { Color.clear.frame(width: 10, height: 10).onAppear { st.painting = nil } }
    }
    func canvas(_ ph: Photo) -> some View {
        Canvas { c, _ in
            let r = b.rect, pink = GraphicsContext.Shading.color(Color(.sRGB, red: 1, green: 0.2, blue: 0.6))
            if let n = st.previews[ph.path] ?? st.thumbs[ph.path] { c.draw(Image(nsImage: n), in: r) }
            c.opacity = 0.55
            c.drawLayer { l in
                if let m = b.tint { l.draw(Image(decorative: m, scale: 1), in: r) }
                for f in (ph.fixes ?? []) + [b.now].compactMap({ $0 }) {
                    l.blendMode = f.add ? .normal : .destinationOut
                    l.stroke(Path(f.path(r.size)).offsetBy(dx: r.minX, dy: r.minY), with: pink, style: StrokeStyle(lineWidth: 2 * f.r * max(r.width, r.height), lineCap: .round, lineJoin: .round))
                }
            }
            if let a = b.at {
                c.opacity = 1; let ring = Path(ellipseIn: CGRect(x: a.x - b.size / 2, y: a.y - b.size / 2, width: b.size, height: b.size))
                c.stroke(ring, with: .color(.black.opacity(0.6)), lineWidth: 3); c.stroke(ring, with: .color(.white), lineWidth: 1.3)
            }
        }
        .contentShape(Rectangle())
        .onContinuousHover { if case .active(let p) = $0 { b.at = p } else { b.at = nil } }
        .gesture(DragGesture(minimumDistance: 0).onChanged { g in
            guard b.ready else { return }; b.at = g.location
            if b.start != g.startLocation || b.now == nil {
                b.start = g.startLocation; let p = b.place(g.startLocation)
                b.now = Stroke(add: b.adding != NSEvent.modifierFlags.contains(.option), r: b.size / 2 / max(b.rect.width, b.rect.height), pts: [tidy(p.x), tidy(p.y)])
            }
            let p = b.place(g.location), q = b.now!.pts.suffix(2), r = b.rect
            if hypot((p.x - q.first!) * r.width, (p.y - q.last!) * r.height) >= max(1.5, b.size * 0.06) { b.now!.pts += [tidy(p.x), tidy(p.y)] }
        }.onEnded { _ in if let s = b.now { b.now = nil; change { $0.fixes = ($0.fixes ?? []) + [s] } } })
        .simultaneousGesture(MagnifyGesture().updating($pinch) { g, was, _ in was = g.magnification }.onChanged { g in b.zoom(to: b.zoom * g.magnification / (pinch ?? 1), about: b.at) })
    }
    func tidy(_ v: Double) -> Double { (v * 100_000).rounded() / 100_000 }      // keeps the saved post small
    func size(_ s: CGSize, _ ph: Photo) { b.view = s; b.photo = CGSize(width: ph.w, height: ph.h); b.keepInView() }
    func change(_ f: (inout Photo) -> Void) { st.step(); if let i = st.index(t.slide) { st.p.slides[i].edit(t.cell, f) } }
    func load(_ ph: Photo, _ s: Slide) {
        st.need(ph.path, large: true); let p = st.p, cut = t.cell == 4
        DispatchQueue.global(qos: .userInitiated).async {
            let fr = frames(s, p, unit: 1), k = cut ? 1 : placement(ph, fr[min(t.cell, fr.count - 1)]).scale
            let real = cut ? ((try? cutSubject(ph, s)).map { subjectRect(ph, box: $0.box.size, stands: $0.standsOnEdge, in: inner(s, p, unit: 1)).scale } ?? 1) : k
            let m = maskTint(ph, s, cut: cut, scale: real); DispatchQueue.main.async { b.tint = m; b.ready = true }
        }
    }
}
extension Project {
    /// The post with every position and zoom set back, to tell whether anything else changed.
    var still: Project { var q = self
        for i in q.slides.indices { for c in q.slides[i].photos.indices where q.slides[i].photos[c] != nil { q.slides[i].photos[c]!.cx = 0; q.slides[i].photos[c]!.cy = 0; q.slides[i].photos[c]!.zoom = 1; q.slides[i].photos[c]!.tilt = nil; q.slides[i].photos[c]!.fixes = nil }
            if let w = q.slides[i].words { for j in w.indices { q.slides[i].words![j].x = 0; q.slides[i].words![j].y = 0; q.slides[i].words![j].size = 1 } } }
        return q }
}
