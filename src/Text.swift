import SwiftUI
import AppKit
import CoreImage

struct Words: Codable, Identifiable, Equatable {
    var id = UUID(); var text = "香港 Hong Kong"; var font = "PingFangSC-Semibold"
    var size = 170.0                        // pixels on a 1080-wide slide
    var color = [1.0, 1.0, 1.0]; var alpha = 1.0
    var x = 0.0, y = -0.5                   // centre, -1...1 across the slide
    var behind = true, vertical = false
    var spacing = 0.0, align = 1            // letter spacing in % of size; 0 left, 1 centre, 2 right
    var lines: Double?                      // extra space between lines, in % of a line. Optional, so older posts still open
    var lineGap: Double { get { lines ?? 0 } set { lines = newValue } }
}
private let textCache: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.totalCostLimit = 96_000_000; return c }()

/// The words as a picture at exactly the size they are needed. The preview and the export both use this.
func wordsImage(_ w: Words, unit u: Double) -> CGImage? {
    guard !w.text.isEmpty else { return nil }
    let key = "\(w.text)|\(w.font)|\(w.size)|\(w.color)|\(w.alpha)|\(w.vertical)|\(w.spacing)|\(w.align)|\(w.lineGap)|\(u)" as NSString
    if let c = textCache.object(forKey: key) { return c }
    let size = max(1, w.size * u), para = NSMutableParagraphStyle()
    para.alignment = w.vertical || w.align == 1 ? .center : w.align == 0 ? .left : .right
    let str = w.vertical ? w.text.filter { !$0.isNewline }.map(String.init).joined(separator: "\n") : w.text
    let a = NSMutableAttributedString(string: str, attributes: [.font: NSFont(name: w.font, size: size) ?? .systemFont(ofSize: size, weight: .bold), .paragraphStyle: para,
        .kern: w.vertical ? 0 : size * w.spacing / 100, .foregroundColor: NSColor(srgbRed: w.color[0], green: w.color[1], blue: w.color[2], alpha: 1)])
    // Only the lines after the first move, so the words stay where they are and nothing is cut off at the top.
    if w.lineGap != 0, let n = str.firstIndex(where: \.isNewline) {
        let wide = para.mutableCopy() as! NSMutableParagraphStyle; wide.lineHeightMultiple = max(0.3, 1 + w.lineGap / 100)
        a.addAttribute(.paragraphStyle, value: wide, range: NSRange(str.index(after: n)..<str.endIndex, in: str))
    }
    let b = a.boundingRect(with: NSSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading])
    // some script fonts reach far outside their own box
    var out = 0.0
    a.string.enumerateSubstrings(in: a.string.startIndex..., options: [.byLines, .substringNotRequired]) { _, r, _, _ in
        let line = CTLineCreateWithAttributedString(a.attributedSubstring(from: NSRange(r, in: a.string))), g = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
        if !g.isNull, !g.isInfinite { out = max(out, -g.minX, g.maxX - CTLineGetTypographicBounds(line, nil, nil, nil)) }
    }
    let pad = (size * 0.35).rounded(.up), side = max(pad, (out + 2).rounded(.up)), pw = Int(b.width.rounded(.up) + side * 2), ph = Int(b.height.rounded(.up) + pad * 2)
    guard pw < 40_000, ph < 40_000, pw * ph < 160_000_000, let c = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    c.setShouldSmoothFonts(false)
    c.setAlpha(w.alpha); c.beginTransparencyLayer(auxiliaryInfo: nil)      // all at once, so emoji fade too and overlapping lines don't show
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
    a.draw(with: NSRect(x: side, y: pad, width: b.width.rounded(.up), height: b.height.rounded(.up)), options: [.usesLineFragmentOrigin, .usesFontLeading])
    NSGraphicsContext.restoreGraphicsState(); c.endTransparencyLayer()
    guard let i = c.makeImage() else { return nil }
    textCache.setObject(i, forKey: key, cost: i.bytesPerRow * i.height); return i
}
/// How far the middle of the visible letters is from the middle of the picture, in its own pixels (right and down are positive).
private let inkCache = NSCache<CGImage, NSValue>()
func inkOffset(_ i: CGImage) -> CGPoint {
    if let v = inkCache.object(forKey: i) { return v.pointValue }
    let w = i.width, h = i.height; var a = [UInt8](repeating: 0, count: w * h)
    guard let c = CGContext(data: &a, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return .zero }
    c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
    guard let most = a.max(), most > 0 else { return .zero }
    var x0 = w, x1 = -1, y0 = h, y1 = -1
    for y in 0..<h { for x in 0..<w where a[y * w + x] > most / 2 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = y } }
    let p = CGPoint(x: Double(x0 + x1 + 1 - w) / 2, y: Double(y0 + y1 + 1 - h) / 2)
    inkCache.setObject(NSValue(point: p), forKey: i); return p
}
/// Where `v` (-1...1 across the slide) lands: on the nearest centre line when it is within `reach`. Also says which line it caught.
func snapped(_ v: Double, to lines: [Double], ink: Double, reach: Double) -> (v: Double, line: Double?) {
    if let l = lines.min(by: { abs($0 - ink - v) < abs($1 - ink - v) }), abs(l - ink - v) < reach { return (l - ink, l) }
    return (min(1.2, max(-1.2, v)), nil)
}
/// The lines words can catch: the slide's centre, and for a swipe pair the centre of each half too.
func centreLines(_ s: Slide) -> [Double] { s.layout == .swipe ? [-0.5, 0, 0.5] : [0] }
func wordsRect(_ w: Words, _ i: CGImage, canvas c: CGSize) -> CGRect {
    let s = CGSize(width: Double(i.width), height: Double(i.height))
    return CGRect(x: (c.width / 2 * (1 + w.x) - s.width / 2).rounded(), y: (c.height / 2 * (1 + w.y) - s.height / 2).rounded(), width: s.width, height: s.height)
}
/// Which photos have words passing behind their subject. A grid with a subject on top uses that subject instead.
func cellsBehindWords(_ s: Slide, _ p: Project) -> [Int] {
    guard !s.subject else { return [] }
    let c = canvasSize(s, p, unit: 1), r = s.texts.filter(\.behind).compactMap { w in wordsImage(w, unit: 1).map { wordsRect(w, $0, canvas: c) } }
    return frames(s, p, unit: 1).enumerated().compactMap { i, f in i < s.photos.count && s.photos[i] != nil && r.contains { $0.intersects(f) } ? i : nil }.sorted { a, b in s.subjectOver ? a > b : a < b }   // a subject over the boxes goes on last
}
/// What stands in front of the words in one photo.
func frontSubject(_ ph: Photo, _ s: Slide) throws -> Subject {
    do { return try foundInFront(ph, s) } catch { if ph.painted { return try emptySubject(ph.url) }; throw error }
}
private func foundInFront(_ ph: Photo, _ s: Slide) throws -> Subject {
    switch s.frontMode {
    case "subject": return try findSubject(ph.url, who: 0)
    case "sky": return try findNotSky(ph.url, reach: s.skyReach)
    default:
        if let a = try? findSubject(ph.url, who: 0) { return a }
        if let b = try? findNotSky(ph.url, reach: s.skyReach) { return b }
        throw Oops("No subject or sky found in \(ph.name), so the words are in front there.")
    }
}
struct FrontPreview { let image: NSImage, box: CGRect, usedSky: Bool }   // box in photo pixels, top-left origin
func frontPreview(_ ph: Photo, _ s: Slide, scale k: Double) throws -> FrontPreview {
    let sub = try frontSubject(ph, s), all = reach(sub, ph.fixes, soft: s.softPx / k), z = min(1, 2200 / max(all.width, all.height))
    let cut = try cutImage(ph.url, sub, trim: s.trimPx / k, soft: s.softPx / k, fixes: ph.fixes).transformed(by: .init(translationX: -all.minX, y: -all.minY)).clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": z])
    let size = CGRect(x: 0, y: 0, width: (all.width * z).rounded(.down), height: (all.height * z).rounded(.down))
    guard let cg = ci.createCGImage(cut, from: size, format: .RGBA8, colorSpace: sRGB) else { throw Oops("Mask failed") }
    return FrontPreview(image: NSImage(cgImage: cg, size: size.size), box: CGRect(x: all.minX, y: sub.size.height - all.maxY, width: all.width, height: all.height), usedSky: sub.isSky)
}

// ---------- Fonts ----------
enum Fonts {
    static let split: (both: [String], latin: [String]) = {
        let all = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var a: [String] = [], b: [String] = []
        for f in all { guard let m = members(f).first, let n = NSFont(name: m.ps, size: 12) else { continue }
            let c = n.coveredCharacterSet
            if c.contains("的" as Unicode.Scalar) && c.contains("人" as Unicode.Scalar) { a.append(f) } else if c.contains("A" as Unicode.Scalar) && c.contains("e" as Unicode.Scalar) { b.append(f) } }
        return (a, b)
    }()
    static func members(_ family: String) -> [(ps: String, name: String)] {
        (NSFontManager.shared.availableMembers(ofFontFamily: family) ?? []).compactMap { m in (m[0] as? String).map { ($0, m[1] as? String ?? $0) } }
    }
    /// False for picture fonts, whose own names can't be read when drawn in them.
    static func readable(_ ps: String) -> Bool { !(NSFont(name: ps, size: 12)?.fontDescriptor.symbolicTraits.contains(.classSymbolic) ?? false) && !ps.contains("Ornament") && !ps.contains("Dingbat") }
    static func family(_ ps: String) -> String { NSFont(name: ps, size: 12)?.familyName ?? "" }
    /// A bold style if the family has one, since big words over photos read better bold.
    static func start(_ family: String) -> String { let m = members(family); return (m.first { $0.name == "Bold" } ?? m.first { $0.name == "Semibold" } ?? m.first)?.ps ?? "PingFangSC-Semibold" }
}

// ---------- In the window ----------
struct WordsLayer: View {
    @Environment(Store.self) var st
    let slide: Slide, behind: Bool, live: Bool, canvas: CGSize, u: Double
    var body: some View {
        // the open slide is drawn with as many pixels as a Retina screen shows, and no more
        let sharp = u <= 0.5 ? 1 : u <= 0.75 ? 1.5 : 2.0
        ForEach(slide.texts.filter { $0.behind == behind }) { w in
            if let i = wordsImage(w, unit: 1) { let r = wordsRect(w, i, canvas: CGSize(width: canvas.width / u, height: canvas.height / u))
                let n = live && st.sizing != w.id ? sharp : 1, j = n > 1 ? wordsImage(w, unit: n) ?? i : i, k = j === i ? u : u / n
                Image(decorative: j, scale: 1).resizable().interpolation(.high).frame(width: Double(j.width) * k, height: Double(j.height) * k).position(x: r.midX * u, y: r.midY * u) }
        }.allowsHitTesting(false)
    }
}
/// Invisible handles on top, so words can be dragged even when they sit behind someone.
struct WordsHandles: View {
    @Environment(Store.self) var st
    @GestureState var dragging = false      // resets itself even when a drag is cut short
    let slide: Slide, canvas: CGSize, u: Double
    var body: some View {
        ForEach(Array(slide.texts.enumerated()), id: \.element.id) { n, w in
            if let i = wordsImage(w, unit: 1) { let pad = w.size * 0.3, r = wordsRect(w, i, canvas: CGSize(width: canvas.width / u, height: canvas.height / u)).insetBy(dx: pad, dy: pad)
                Color.clear.contentShape(Rectangle()).frame(width: max(8, r.width * u), height: max(8, r.height * u))
                    .onHover { st.hover(slide.id, 10 + n, $0) }
                    .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).updating($dragging) { _, d, _ in d = true }.onChanged { g in
                        let b = st.fromWords.flatMap { $0.id == w.id ? $0 : nil } ?? w; st.fromWords = b
                        guard let k = st.index(slide.id), let j = st.p.slides[k].texts.firstIndex(where: { $0.id == w.id }) else { return }
                        // catches a centre line within 7 points on screen; holding Command moves freely
                        let hw = canvas.width / 2, hh = canvas.height / 2, ink = inkOffset(i), near = NSEvent.modifierFlags.contains(.command) ? 0.0 : 7.0
                        let x = snapped(b.x + g.translation.width / hw, to: centreLines(slide), ink: ink.x * u / hw, reach: near / hw)
                        let y = snapped(b.y + g.translation.height / hh, to: [0], ink: ink.y * u / hh, reach: near / hh)
                        st.p.slides[k].texts[j].x = x.v; st.p.slides[k].texts[j].y = y.v
                        st.guide(x.line, y.line)
                    }.onEnded { _ in st.fromWords = nil; st.guide(nil, nil) })
                    .position(x: r.midX * u, y: r.midY * u) }
        }.onChange(of: dragging) { _, on in if !on { st.fromWords = nil; st.guide(nil, nil) } }
    }
}
/// Lines shown only while dragged words sit exactly on a centre.
struct Guides: View {
    @Environment(Store.self) var st
    let canvas: CGSize
    var body: some View {
        ZStack {
            if let x = st.guides.x { line.frame(width: 1.5, height: canvas.height).position(x: canvas.width / 2 * (1 + x), y: canvas.height / 2).transition(.opacity) }
            if let y = st.guides.y { line.frame(width: canvas.width, height: 1.5).position(x: canvas.width / 2, y: canvas.height / 2 * (1 + y)).transition(.opacity) }
        }.frame(width: canvas.width, height: canvas.height).animation(.easeOut(duration: 0.15), value: st.guides).allowsHitTesting(false)
    }
    var line: some View { Rectangle().fill(Color(.sRGB, red: 1, green: 0.2, blue: 0.6).opacity(0.85)).shadow(color: .white.opacity(0.6), radius: 1) }
}
struct FrontLayer: View {
    @Environment(Store.self) var st
    let slide: Slide, i: Int, u: Double, look: Project
    var body: some View {
        let fr = frames(slide, look, unit: 1), f = fr[i]
        if let ph = slide.photos[i] {
            let key = Store.frontKey(ph, slide), pl = placement(ph, f)
            ZStack {
                Color.clear
                if let c = st.fronts[key] { let k = pl.scale * u
                    Image(nsImage: c.image).resizable().interpolation(.high).frame(width: c.box.width * k, height: c.box.height * k)
                        .position(x: (pl.rect.minX - f.minX) * u + c.box.midX * k, y: (pl.rect.minY - f.minY) * u + c.box.midY * k) }
            }
            .frame(width: f.width * u, height: f.height * u).rotationEffect(.degrees(ph.turn)).frame(width: f.width * u, height: f.height * u).clipped()
            .mask { let on = boxesOn(i, slide, fr); if !on.isEmpty {   // boxes stay on top
                Path { q in q.addRect(CGRect(x: 0, y: 0, width: f.width * u, height: f.height * u)); for b in on { q.addRect(CGRect(x: (b.minX - f.minX) * u, y: (b.minY - f.minY) * u, width: b.width * u, height: b.height * u)) } }.fill(style: FillStyle(eoFill: true)) } else { Rectangle() } }
            .position(x: f.midX * u, y: f.midY * u).allowsHitTesting(false)
            .onAppear { st.needFront(ph, slide, pl.scale) }
            .onChange(of: key + Store.frontStyle(ph, slide)) { _, _ in st.needFront(ph, slide, pl.scale) }
        }
    }
}
let swatches: [[Double]] = [[1, 1, 1], [0, 0, 0], [0.96, 0.9, 0.78], [0.99, 0.82, 0.2], [0.98, 0.5, 0.15], [0.85, 0.12, 0.14], [0.96, 0.45, 0.65], [0.5, 0.3, 0.75], [0.15, 0.4, 0.85], [0.35, 0.75, 0.9], [0.15, 0.5, 0.3]]
/// Every font drawn in its own style. Pointing at one shows it on the slide; only a click keeps it.
struct FontList: View {
    @Environment(Store.self) var st
    @Binding var w: Words
    var body: some View {
        @Bindable var st = st
        let now = Fonts.family(w.font), find = st.fontSearch.trimmingCharacters(in: .whitespaces)
        func some(_ a: [String]) -> [String] { find.isEmpty ? a : a.filter { $0.localizedCaseInsensitiveContains(find) } }
        let both = some(Fonts.split.both), latin = some(Fonts.split.latin)
        return VStack(spacing: 0) {
            TextField("Search fonts", text: $st.fontSearch).textFieldStyle(.roundedBorder).multilineTextAlignment(.leading).padding(8)
            ScrollViewReader { r in
                ScrollView { LazyVStack(alignment: .leading, spacing: 0) {
                    if !both.isEmpty { head("Chinese and English"); ForEach(both, id: \.self) { row($0, now, "你好") } }
                    if !latin.isEmpty { head("English"); ForEach(latin, id: \.self) { row($0, now, "") } }
                    if both.isEmpty && latin.isEmpty { Text("No fonts match").foregroundStyle(.secondary).padding(12) }
                }.padding(.bottom, 6) }
                .onAppear { r.scrollTo(now, anchor: .center) }.id(find)     // a new search starts from the top
            }
        }.frame(width: 280, height: 380).onDisappear { st.closeFonts() }
    }
    func head(_ t: String) -> some View { Text(t).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 2) }
    func row(_ f: String, _ now: String, _ more: String) -> some View {
        let ps = f == now ? w.font : Fonts.start(f), lit = st.tryFont?.font == ps
        return Button { w.font = ps; st.closeFonts() } label: {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").imageScale(.small).opacity(f == now ? 1 : 0)
                Text(f).font(Fonts.readable(ps) ? .custom(ps, fixedSize: 16) : .system(size: 14)).lineLimit(1)
                Spacer(minLength: 4)
                if !more.isEmpty { Text(more).font(.custom(ps, fixedSize: 16)).lineLimit(1) }
            }.padding(.horizontal, 8).frame(height: 28).background(lit ? AnyShapeStyle(Color.accentColor.opacity(0.3)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5)).contentShape(Rectangle())
        }.buttonStyle(.plain).padding(.horizontal, 4).id(f).accessibilityLabel(f).onHover { st.point(at: ps, w.id, $0) }
    }
}
struct WordsPanel: View {
    @Environment(Store.self) var st
    @Binding var s: Slide
    var body: some View {
        Section("Text") {
            Button("Add text") { var w = Words(); if let l = s.texts.last { w = l; w.id = UUID(); w.y = min(0.8, l.y + 0.3) }; s.texts.append(w) }
            if s.subjectOver || s.texts.contains(where: \.behind) && !s.subject {
                let cells = Array(Set(cellsBehindWords(s, st.look) + (s.subjectOver ? [0] : []))).sorted()
                Picker(s.subjectOver ? "Stands in front" : "In front of the text", selection: $s.frontMode) { if !s.subjectOver { Text("Automatic").tag("auto") }; Text("The subject").tag("subject"); Text("All but the sky").tag("sky") }
                ForEach(cells, id: \.self) { i in if let ph = s.photo(i) { let k = Store.frontKey(ph, s)
                    if let e = st.frontErrors[k] { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    else if st.fronts[k] == nil { Text("Finding the subject…").foregroundStyle(.secondary) }
                    Button(cells.count > 1 ? "Fix mask by hand, \(ph.name)…" : "Fix mask by hand…") { st.paint(s.id, i) } } }
                if s.frontMode == "sky" || cells.contains(where: { i in s.photo(i).flatMap { st.fronts[Store.frontKey($0, s)]?.usedSky } ?? false }) {
                    Knob(title: "Sky reach", v: Binding(get: { s.skyReach * 100 }, set: { s.skyReach = $0 / 100 }), range: 0...100, unit: "%", step: 5, normal: 40) }
                Knob(title: "Trim edge", v: $s.trimStep, range: 0...12, unit: "", normal: 2); Knob(title: "Soften edge", v: $s.softStep, range: 0...12, unit: "", normal: 0)
            }
        }
        ForEach(s.texts) { t in     // by identity, because a control may ask once more after its text is removed
            WordsRow(shown: t, s: $s, w: Binding(get: { s.texts.first { $0.id == t.id } ?? t }, set: { v in if let j = s.texts.firstIndex(where: { $0.id == t.id }) { s.texts[j] = v } })).equatable()
        }
    }
}
/// Rebuilt only when its own text changes, not whenever the border or a photo does.
struct WordsRow: View, Equatable {
    static func == (a: Self, b: Self) -> Bool { a.shown == b.shown }
    @Environment(Store.self) var st
    let shown: Words
    @Binding var s: Slide
    @Binding var w: Words
    func lighter(_ on: Bool) { st.resizing(shown.id, on) }
    var body: some View {
        Section {
            // a text editor, so Return always starts a new line, and confirms the characters when typing Chinese
            TextEditor(text: Binding(get: { w.text }, set: { w.text = $0.replacingOccurrences(of: "\t", with: " ") })).font(.body).scrollContentBackground(.hidden)
                .frame(height: Double(min(6, max(2, w.text.components(separatedBy: "\n").count))) * 17 + 6).padding(4)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6)).accessibilityLabel("Text")
            if !w.vertical {
                Picker("Align lines", selection: $w.align) {
                    Image(systemName: "text.alignleft").accessibilityLabel("Left").tag(0)
                    Image(systemName: "text.aligncenter").accessibilityLabel("Centre").tag(1)
                    Image(systemName: "text.alignright").accessibilityLabel("Right").tag(2)
                }.pickerStyle(.segmented).disabled(!w.text.contains("\n")).help(w.text.contains("\n") ? "Line up the left edges, middles or right edges" : "Press Return in the text to add a second line")
            }
            Toggle("Behind the subject", isOn: $w.behind)
            LabeledContent("Font") {
                Button { st.fontSearch = ""; st.fontsFor = w.id } label: { HStack(spacing: 5) { Text(Fonts.family(w.font)).lineLimit(1); Image(systemName: "chevron.up.chevron.down").imageScale(.small) } }
                    .popover(isPresented: Binding(get: { st.fontsFor == w.id }, set: { if !$0 { st.closeFonts() } }), arrowEdge: .bottom) { FontList(w: $w).environment(st) }
            }
            let m = Fonts.members(Fonts.family(w.font))
            if m.count > 1 { Picker("Style", selection: $w.font) { ForEach(m, id: \.ps) { Text($0.name).tag($0.ps) } } }
            Knob(title: "Size", v: $w.size, range: 20...900, normal: 170, watch: { _ = $0.p }, during: lighter)
            ColorPicker("Colour", selection: Binding(get: { Color(.sRGB, red: w.color[0], green: w.color[1], blue: w.color[2]) },
                set: { if let c = NSColor($0).usingColorSpace(.sRGB) { w.color = [c.redComponent, c.greenComponent, c.blueComponent].map { min(1, max(0, $0)) } } }), supportsOpacity: false)
            HStack(spacing: 5) { ForEach(swatches, id: \.self) { c in
                Button { w.color = c } label: { Circle().fill(Color(.sRGB, red: c[0], green: c[1], blue: c[2])).overlay(Circle().stroke(.gray.opacity(0.6))).frame(width: 17, height: 17) }.buttonStyle(.plain) } }
            Knob(title: "Opacity", v: Binding(get: { w.alpha * 100 }, set: { w.alpha = $0 / 100 }), range: 5...100, unit: "%", normal: 100, during: lighter)
            Toggle("Vertical", isOn: $w.vertical)
            if !w.vertical { Knob(title: "Letter spacing", v: $w.spacing, range: -20...100, unit: "%", normal: 0, during: lighter) }
                Knob(title: w.vertical ? "Letter spacing" : "Line spacing", v: $w.lineGap, range: -50...150, unit: "%", normal: 0, during: lighter)
                    .disabled(!w.vertical && !w.text.contains("\n")).help(w.vertical || w.text.contains("\n") ? "" : "Press Return in the text to add a second line")
            HStack { Button("Centre across") { w.x = wordsImage(w, unit: 1).map { -inkOffset($0).x / (canvasSize(s, st.look, unit: 1).width / 2) } ?? 0 }; Button("Remove", role: .destructive) { let id = w.id; s.texts.removeAll { $0.id == id } } }
        } header: { Text(w.text.isEmpty ? "Empty text" : w.text).lineLimit(1) }
    }
}

// ---------- Export presets ----------
struct Preset: Codable, Equatable { var name: String, ratioH: Int, outW: Int, png: Bool, quality: Double }
let builtIn = [Preset(name: "Instagram 3:4, tallest", ratioH: 1440, outW: 1080, png: false, quality: 1), Preset(name: "Instagram 4:5", ratioH: 1350, outW: 1080, png: false, quality: 1),
               Preset(name: "Instagram square 1:1", ratioH: 1080, outW: 1080, png: false, quality: 1), Preset(name: "Instagram landscape 1.91:1", ratioH: 566, outW: 1080, png: false, quality: 1),
               Preset(name: "Instagram Story 9:16", ratioH: 1920, outW: 1080, png: false, quality: 1), Preset(name: "Archive 3:4, large lossless", ratioH: 1440, outW: 3240, png: true, quality: 1)]
let shapes: [(Int, String)] = [(1440, "3:4"), (1350, "4:5"), (1080, "Square 1:1"), (566, "Landscape 1.91:1"), (1920, "Story 9:16")]
struct ExportSheet: View {
    @Environment(Store.self) var st
    var body: some View {
        VStack(spacing: 0) {
            if let b = st.busy { Spacer(); ProgressView(); Text(b).padding(.top, 10); Spacer() }
            else if st.made.isEmpty { options } else { finished }
            if let q = st.problem { Label(q, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 16).padding(.top, 8) }
            HStack {
                if st.made.isEmpty { Button("Cancel") { st.exporting = false }.keyboardShortcut(.cancelAction); Spacer(); Button("Export…") { DispatchQueue.main.async { st.export() } }.keyboardShortcut(.defaultAction) }
                else { Button("Change options") { st.made = []; st.problem = nil }; Spacer(); Button("Done") { st.exporting = false }.keyboardShortcut(.cancelAction) }
            }.padding(16).disabled(st.busy != nil)
        }.frame(width: 460, height: 560).interactiveDismissDisabled(st.busy != nil)
    }
    var finished: some View {
        VStack(spacing: 14) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 44)).foregroundStyle(.green)
            Text("\(st.made.count) \(st.made.count == 1 ? "picture" : "pictures") exported").font(.title2)
            Text("Saved in “\(st.made[0].deletingLastPathComponent().lastPathComponent)”").foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button { st.airdrop() } label: { Label(st.made.count == 1 ? "AirDrop it" : "AirDrop all \(st.made.count)", systemImage: "square.and.arrow.up").frame(minWidth: 170) }.controlSize(.large).keyboardShortcut(.defaultAction)
            Button { NSWorkspace.shared.activateFileViewerSelecting(st.made) } label: { Text("Show in Finder").frame(minWidth: 170) }.controlSize(.large)
            Spacer()
        }.padding(.horizontal, 24)
    }
    var options: some View {
            @Bindable var st = st
            return Form {
                Section {
                    Picker("Preset", selection: Binding(get: { st.current?.name ?? "" }, set: { n in if let q = (builtIn + st.presets).first(where: { $0.name == n }) { st.apply(q) } })) {
                        if st.current == nil { Text("Custom").tag("") }
                        Section("Built in") { ForEach(builtIn, id: \.name) { Text($0.name).tag($0.name) } }
                        if !st.presets.isEmpty { Section("Yours") { ForEach(st.presets, id: \.name) { Text($0.name).tag($0.name) } } }
                    }
                    if let c = st.current, st.presets.contains(c) { Button("Delete this preset", role: .destructive) { st.presets.removeAll { $0 == c }; st.savePresets() } }
                }
                Section("Options") {
                    Picker("Shape", selection: $st.p.ratioH) { ForEach(shapes, id: \.0) { Text($0.1).tag($0.0) } }
                    Picker("Width", selection: $st.p.outW) { Text("1080, Instagram's maximum").tag(1080); Text("2160").tag(2160); Text("3240").tag(3240) }
                    Picker("Format", selection: $st.p.png) { Text("JPEG").tag(false); Text("PNG, lossless").tag(true) }
                    if !st.p.png { Knob(title: "JPEG quality", v: Binding(get: { st.p.quality * 100 }, set: { st.p.quality = $0 / 100 }), range: 60...100, unit: "%", normal: 100)
                        if st.p.quality < 0.995 { Text("Below 100%, fine colour detail is halved to save space.").font(.callout).foregroundStyle(.secondary) } }
                    Picker("Slides", selection: $st.onlyThis) { Text("All").tag(false); Text(st.picked.count > 1 ? "Only the \(st.picked.count) selected" : "Only the selected one").tag(true) }
                    let n = st.onlyThis ? st.chosen.reduce(0) { $0 + $1.layout.outputs } : st.outputs
                    LabeledContent("Result", value: "\(n) \(n == 1 ? "file" : "files"), \(st.p.outW) × \(st.p.ratioH * st.p.outW / 1080) pixels, sRGB")
                    if st.p.outW > 1080 { Text("Good for keeping or printing. Instagram shrinks anything wider than 1080 itself.").font(.callout).foregroundStyle(.secondary) }
                    if st.p.ratioH == 1920 { Text("For Stories. Instagram crops this shape in a normal post.").font(.callout).foregroundStyle(.secondary) }
                }
                Section("Save these options as a preset") {
                    HStack { TextField("Name", text: $st.presetName).labelsHidden(); Button("Save") { st.addPreset() }.disabled(st.presetName.trimmingCharacters(in: .whitespaces).isEmpty) }
                }
            }.formStyle(.grouped)
    }
}
