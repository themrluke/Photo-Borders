import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Testing only: PB_SNAP="project.json|picture.png" saves a picture of the window, then quits.
let snap = ProcessInfo.processInfo.environment["PB_SNAP"].map { $0.components(separatedBy: "|") }

final class Store: ObservableObject {
    @Published var p = Project() { didSet { if p != oldValue { scheduleSave() } } }
    @Published var sel: UUID?
    @Published var previews: [String: NSImage] = [:]
    @Published var failed: Set<String> = []
    @Published var busy: String?
    @Published var message: String?
    var hover: (UUID, Set<Int>)?      // boxes sit above halves, so the highest cell wins
    var from: Photo?                 // photo as it was when a drag or pinch began
    @Published var asking = false
    private var loading: Set<String> = [], timer: Timer?, monitor: Any?
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated; return q }()
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Photo Borders/last.json")

    init(open: URL? = nil) {
        if let d = try? Data(contentsOf: open ?? Self.file), let q = try? JSONDecoder().decode(Project.self, from: d) { p = q; sel = q.slides.first?.id }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, let (s, cells) = self.hover, let c = cells.max(), let i = self.index(s) else { return e }
            if c >= 10 { guard self.p.slides[i].texts.indices.contains(c - 10) else { return e }
                let z = self.p.slides[i].texts[c - 10].size * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.05)); self.p.slides[i].texts[c - 10].size = min(900, max(20, z)); return nil }
            guard self.p.slides[i].photos.indices.contains(c), self.p.slides[i].photos[c] != nil else { return e }
            let z = self.p.slides[i].photos[c]!.zoom * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.05))
            self.p.slides[i].photos[c]!.zoom = self.p.slides[i].layout == .cutout && c == 4 ? min(4, max(0.2, z)) : min(6, max(1, z)); return nil
        }
    }
    func index(_ id: UUID?) -> Int? { p.slides.firstIndex { $0.id == id } }
    var outputs: Int { p.slides.reduce(0) { $0 + $1.layout.outputs } }
    func scheduleSave() { timer?.invalidate(); timer = .scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.save() } }
    func save() {
        guard snap == nil else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(p).write(to: Self.file, options: .atomic)
    }
    func need(_ path: String) {
        guard previews[path] == nil, !failed.contains(path), loading.insert(path).inserted else { return }
        queue.addOperation { let g = previewImage(URL(fileURLWithPath: path)); DispatchQueue.main.async {
            self.loading.remove(path)
            if let g { self.previews[path] = NSImage(cgImage: g, size: .init(width: g.width, height: g.height)) } else { self.failed.insert(path) } } }
    }
    func retry() { let f = failed; failed = []; f.forEach(need) }
    // Cut-outs, worked out in the background one at a time
    @Published var cuts: [String: CutPreview] = [:]
    @Published var cutErrors: [String: String] = [:]
    private var cutWanted: [String: String] = [:], cutBusy: Set<String> = []
    private let cutQueue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q }()
    static func cutKey(_ ph: Photo, _ s: Slide) -> String { "\(s.id)|\(ph.path)|\(s.whom)" }
    static func cutStyle(_ ph: Photo, _ s: Slide) -> String { s.trimStep == 0 && s.softStep == 0 ? "plain" : "\(s.trimStep)|\(s.softStep)|\((ph.zoom * 10).rounded())" }
    func needCut(_ ph: Photo, _ s: Slide) {
        let key = Self.cutKey(ph, s), style = Self.cutStyle(ph, s)
        guard cutWanted[key] != style else { return }
        cutWanted[key] = style; runCut(ph, s, key, style)
    }
    private func runCut(_ ph: Photo, _ s: Slide, _ key: String, _ style: String) {
        guard cutBusy.insert(key).inserted else { return }
        let q = p
        cutQueue.addOperation { let r = Result { try cutPreview(ph, s, q) }; DispatchQueue.main.async {
            self.cutBusy.remove(key)
            switch r { case .success(let c): self.cuts[key] = c; self.cutErrors[key] = nil
            case .failure(let e): self.cutErrors[key] = e.localizedDescription }
            // settings moved on while this was running
            if self.cutWanted[key] != style, let i = self.index(s.id), self.p.slides[i].photos.count > 4, let now = self.p.slides[i].photos[4], Self.cutKey(now, self.p.slides[i]) == key {
                let t = Self.cutStyle(now, self.p.slides[i]); self.cutWanted[key] = t; self.runCut(now, self.p.slides[i], key, t) } } }
    }
    func clearCuts() { cuts = [:]; cutErrors = [:]; cutWanted = [:]; fronts = [:]; frontErrors = [:]; frontWanted = [:] }
    // What stands in front of text, per photo. The newest settings win.
    @Published var fronts: [String: FrontPreview] = [:]
    @Published var frontErrors: [String: String] = [:]
    private var frontWanted: [String: (String, Photo, Slide, Double)] = [:], frontBusy: Set<String> = []
    static func frontKey(_ ph: Photo, _ s: Slide) -> String { "\(s.id)|\(ph.id)|\(ph.path)|\(s.frontMode)|\(s.skyReach)" }
    static func frontStyle(_ ph: Photo, _ s: Slide) -> String { s.trimStep == 0 && s.softStep == 0 ? "plain" : "\(s.trimStep)|\(s.softStep)|\((ph.zoom * 5).rounded())" }
    func needFront(_ ph: Photo, _ s: Slide, _ k: Double) {
        let key = Self.frontKey(ph, s), style = Self.frontStyle(ph, s)
        guard frontWanted[key]?.0 != style else { return }
        frontWanted[key] = (style, ph, s, k); runFront(key)
    }
    private func runFront(_ key: String) {
        guard let (style, ph, s, k) = frontWanted[key], frontBusy.insert(key).inserted else { return }
        cutQueue.addOperation { let r = Result { try frontPreview(ph, s, scale: k) }; DispatchQueue.main.async {
            self.frontBusy.remove(key)
            switch r { case .success(let c): self.fronts[key] = c; self.frontErrors[key] = nil
            case .failure(let e): self.frontErrors[key] = e.localizedDescription }
            if let w = self.frontWanted[key], w.0 != style { self.runFront(key) } } }
    }
    var fromWords: Words?
    // Export presets
    @Published var exporting = false
    @Published var onlyThis = false
    @Published var presetName = ""
    @Published var presets: [Preset] = (try? JSONDecoder().decode([Preset].self, from: Data(contentsOf: Store.presetFile))) ?? []
    static let presetFile = file.deletingLastPathComponent().appendingPathComponent("presets.json")
    var current: Preset? { (builtIn + presets).first { $0.ratioH == p.ratioH && $0.outW == p.outW && $0.png == p.png && (p.png || abs($0.quality - p.quality) < 0.001) } }
    func apply(_ q: Preset) { p.ratioH = q.ratioH; p.outW = q.outW; p.png = q.png; p.quality = q.quality }
    func savePresets() {
        guard snap == nil else { return }
        do { try FileManager.default.createDirectory(at: Self.presetFile.deletingLastPathComponent(), withIntermediateDirectories: true); try JSONEncoder().encode(presets).write(to: Self.presetFile, options: .atomic) }
        catch { message = "The preset could not be saved. \(error.localizedDescription)" }
    }
    func addPreset() {
        let n = presetName.trimmingCharacters(in: .whitespaces)
        if builtIn.contains(where: { $0.name == n }) { presetName = n + " (mine)"; return }
        if let c = current { presetName = ""; exporting = false; message = "These options are already saved as “\(c.name)”."; return }
        presets.removeAll { $0.name == n }; presets.append(Preset(name: n, ratioH: p.ratioH, outW: p.outW, png: p.png, quality: p.quality)); presetName = ""; savePresets()
    }
    func pickGrid() {
        guard let b = choose(many: true, "Pick the four background photos") else { return }
        let who = choose(many: false, "Now pick the photo with the person or subject to cut out")?.first
        let u = Array(Self.images(b).prefix(4)); if b.count > 4 { message = "The grid holds four backgrounds, so only the first four were used." }
        busy = "Opening photos…"
        queue.addOperation { var ph: [Photo?] = u.map(loadPhoto); while ph.count < 4 { ph.append(nil) }; ph.append(who.flatMap(loadPhoto)); DispatchQueue.main.async {
            self.busy = nil; let s = Slide(layout: .cutout, photos: ph); self.p.slides.append(s); self.sel = s.id } }
    }
    static func images(_ urls: [URL]) -> [URL] { urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true || $0.pathExtension.lowercased() == "hif" }
        .filter { $0.pathExtension.lowercased() != "raf" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }
    func add(_ urls: [URL], as l: Layout?) {
        let u = Self.images(urls); guard !u.isEmpty else { message = "Those files aren't photos I can use. Pick the HEIC exports, not the RAF files."; return }
        busy = "Opening photos…"
        queue.addOperation { let ph = u.compactMap(loadPhoto); DispatchQueue.main.async {
            self.busy = nil; let s = arrange(ph, as: l); ph.forEach { self.failed.remove($0.path) }; self.p.slides += s; ph.forEach { self.need($0.path) }; self.sel = s.first?.id ?? self.sel
            if ph.count < u.count { self.message = "\(u.count - ph.count) photo(s) could not be opened." } } }
    }
    func pick(_ l: Layout?) { if let u = choose(many: true) { add(u, as: l) } }
    func choose(many: Bool, _ note: String = "") -> [URL]? {
        let red = RedPhotos.refresh(), o = NSOpenPanel()
        o.message = [note, red > 0 ? "Showing your \(red) red-tagged \(red == 1 ? "photo" : "photos"). Use the sidebar to pick from anywhere else." : ""].filter { !$0.isEmpty }.joined(separator: ". ")
        o.allowsMultipleSelection = many; o.canChooseDirectories = false
        if red > 0 { o.directoryURL = RedPhotos.folder }
        o.delegate = photosOnly     // decides what can be picked, because a type filter may not see through the links
        return o.runModal() == .OK ? o.urls.map(RedPhotos.original) : nil
    }
    private let photosOnly = PhotosOnly()
    func replace(_ slide: UUID, _ cell: Int, _ url: URL) {
        guard Self.images([url]).count == 1 else { message = "Pick a HEIC, JPEG, PNG or TIFF, not a RAF file."; return }
        queue.addOperation { let ph = loadPhoto(url); DispatchQueue.main.async {
            guard let ph, let i = self.index(slide), self.p.slides[i].photos.indices.contains(cell) else { self.message = "That photo could not be opened."; return }
            self.failed.remove(ph.path); self.p.slides[i].photos[cell] = ph
            if self.p.slides[i].layout == .swap { self.p.slides[i].photos[partner[cell]] = Photo(path: ph.path, w: ph.w, h: ph.h) }
            self.need(ph.path); self.sel = slide } }
    }
    func setLayout(_ i: Int, _ l: Layout) {
        var s = p.slides[i]; guard s.layout != l else { return }
        // every photo stays in the post: what the new layout can't hold gets its own slides after this one
        if s.layout == .swap && l == .boxes { s.photos = [s.photos[0], nil, s.photos[2], nil]; s.layout = l; p.slides[i] = s; return }   // the top half stays as it is
        var pool = s.layout == .swap ? Array(s.photos.prefix(2)) : s.layout == .boxes ? boxCells(s.photos) : s.photos
        if s.layout == .cutout, let q = pool.last ?? nil { pool[4] = Photo(path: q.path, w: q.w, h: q.h) }
        let all = pool.compactMap { $0 }, had: [Photo?] = Array(all.prefix(l.holds))
        p.slides.insert(contentsOf: arrange(Array(all.dropFirst(l.holds)), as: nil), at: i + 1)
        s.layout = l
        if l == .swap { s.photos = swapCells(had.first ?? nil, had.count > 1 ? had[1] : nil); p.slides[i] = s; return }
        s.photos = l == .boxes ? boxCells(had) : had
        while s.photos.count < l.holds { s.photos.append(nil) }
        if l == .cutout { s.photos.append(nil) }
        p.slides[i] = s
    }
    private func ready(_ q: Project) -> Bool {
        if q.slides.contains(where: { $0.photos.contains { $0 == nil } }) { message = "One slide has an empty space. Drop a photo into it or change its layout first."; return false }
        return true
    }
    private func make(_ q: Project, in dir: URL, then done: @escaping ([URL]) -> Void) {
        busy = "Exporting…"
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { () throws -> [URL] in try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                return try exportAll(q, to: dir) { n in DispatchQueue.main.async { self.busy = "Exporting \(n + 1) of \(q.slides.count)…" } } }
            DispatchQueue.main.async { self.busy = nil
                switch r { case .success(let u): done(u); case .failure(let e): self.message = e.localizedDescription } }
        }
    }
    private func stamp() -> String { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"; return "Instagram " + f.string(from: Date()) }
    func export() {
        var q = p; if onlyThis, let i = index(sel) { q.slides = [p.slides[i]] }
        guard ready(q) else { return }
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true; o.prompt = "Export here"
        o.message = "A new folder of numbered slides will be made inside the folder you pick."
        o.directoryURL = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        guard o.runModal() == .OK, let root = o.url else { return }
        make(q, in: root.appendingPathComponent(stamp())) { NSWorkspace.shared.activateFileViewerSelecting($0) }
    }
    /// Exports every slide with the current export options to a temporary folder, then opens AirDrop with all of them.
    private let courier = Courier()
    static let outbox = FileManager.default.temporaryDirectory.appendingPathComponent("Photo Borders AirDrop")
    func airdrop() {
        guard ready(p) else { return }
        make(p, in: Self.outbox.appendingPathComponent(stamp())) { files in
            self.courier.failed = { self.message = $0 }
            self.courier.send(files)
        }
    }
}
final class PhotosOnly: NSObject, NSOpenSavePanelDelegate {
    func panel(_ s: Any, shouldEnable u: URL) -> Bool { u.hasDirectoryPath || (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true || Store.images([u]).count == 1 }
}
/// A folder of links to every photo with Finder's Red tag, because a file picker can't be opened at a tag.
/// It only ever holds links. The app is given the original photos, never the links.
enum RedPhotos {
    static let folder = Store.file.deletingLastPathComponent().appendingPathComponent("Red photos")
    static func tagged() -> [URL] {
        let p = Process(), out = Pipe(); p.executableURL = URL(fileURLWithPath: "/usr/bin/mdfind"); p.arguments = ["-0", "kMDItemUserTags == \"Red\""]; p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit()
        return Store.images(d.split(separator: 0).map { URL(fileURLWithPath: String(decoding: $0, as: UTF8.self)) })
    }
    static func refresh() -> Int { link(tagged(), in: folder) }
    static func link(_ photos: [URL], in dir: URL) -> Int {
        let fm = FileManager.default; try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        for u in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] where (try? fm.destinationOfSymbolicLink(atPath: u.path)) != nil { try? fm.removeItem(at: u) }
        var n = 0
        for u in photos { var to = dir.appendingPathComponent(u.lastPathComponent), k = 2     // the same name can be in two folders
            while (try? fm.destinationOfSymbolicLink(atPath: to.path)) != nil { to = dir.appendingPathComponent("\(u.deletingPathExtension().lastPathComponent) - \(k).\(u.pathExtension)"); k += 1 }
            if (try? fm.createSymbolicLink(at: to, withDestinationURL: u)) != nil { n += 1 } }
        return n
    }
    static func original(_ u: URL) -> URL { (try? FileManager.default.destinationOfSymbolicLink(atPath: u.path)).map { URL(fileURLWithPath: $0) } ?? u }
}
/// Holds on to the AirDrop window's service until it is finished, and reports problems.
final class Courier: NSObject, NSSharingServiceDelegate {
    private var service: NSSharingService?
    var failed: (String) -> Void = { _ in }
    func send(_ files: [URL]) {
        guard let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: files) else { failed("AirDrop isn't available. Turn on Wi-Fi and Bluetooth on this Mac, then try again."); return }
        s.delegate = self; service = s; s.perform(withItems: files)
    }
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { service = nil }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) {
        service = nil; let e = error as NSError
        if !(e.domain == NSCocoaErrorDomain && e.code == NSUserCancelledError) { failed("AirDrop didn't finish. \(error.localizedDescription)") }
    }
    func sharingService(_ s: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope scope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? { NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible } }
}

// One photo inside its frame. Panning and zooming never touch the frame, so the border stays put.
struct Cell: View {
    @EnvironmentObject var st: Store
    let slide: Slide, i: Int, f: CGRect, live: Bool
    var body: some View {
        ZStack {
            if let ph = slide.photos[i] {
                let r = placement(ph, f).rect
                Group {
                    if let n = st.previews[ph.path] { Image(nsImage: n).resizable().interpolation(.high) }
                    else { Rectangle().fill(.gray.opacity(0.3)).overlay { if live { if st.failed.contains(ph.path) { VStack(spacing: 8) { Text("Can't open \(ph.name)").bold(); Text("It may have moved, or macOS may need your permission for its folder. Allow access if asked, or drop the photo here again.").multilineTextAlignment(.center).frame(maxWidth: 300); Button("Try again") { st.retry() } }.foregroundStyle(.black) } else { ProgressView() } } } }
                }
                .frame(width: r.width, height: r.height).offset(x: r.midX - f.midX, y: r.midY - f.midY)
                .onAppear { st.need(ph.path) }.onChange(of: ph.path) { _, n in st.need(n) }
            } else { Rectangle().fill(slide.layout.boxed && i > 1 ? Color(white: 0.78) : Color(white: 0.88)).overlay(alignment: slide.layout.boxed && i < 2 ? .top : .center) { if live { Text("Drop a photo here, or click").foregroundStyle(Color(white: 0.35)).multilineTextAlignment(.center).padding(6) } } }
        }
        .frame(width: f.width, height: f.height).clipped().contentShape(Rectangle())
        .onHover { h in if live { if st.hover?.0 != slide.id { if h { st.hover = (slide.id, [i]) } } else if h { st.hover?.1.insert(i) } else { st.hover?.1.remove(i) } } }
        .onTapGesture(count: 2) { edit { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }
        .onTapGesture { if live, slide.photos[i] == nil, let u = st.choose(many: false)?.first { st.replace(slide.id, i, u) } }
        .gesture(DragGesture(minimumDistance: 2).onChanged { g in
            guard let a = st.from ?? slide.photos[i] else { return }; st.from = a
            let r = placement(a, f).rect, sx = (r.width - f.width) / 2, sy = (r.height - f.height) / 2
            edit { $0.cx = sx > 0.5 ? min(1, max(-1, a.cx - g.translation.width / sx)) : 0
                   $0.cy = sy > 0.5 ? min(1, max(-1, a.cy - g.translation.height / sy)) : 0 }
        }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
        .simultaneousGesture(MagnifyGesture().onChanged { g in
            guard let a = st.from ?? slide.photos[i] else { return }; st.from = a; edit { $0.zoom = min(6, max(1, a.zoom * g.magnification)) }
        }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
        .dropDestination(for: URL.self) { u, _ in guard live, let x = u.first else { return false }; st.replace(slide.id, i, x); return true }
        .position(x: f.midX, y: f.midY)
    }
    func edit(_ c: (inout Photo) -> Void) { guard live, let k = st.index(slide.id), var ph = st.p.slides[k].photos[i] else { return }; c(&ph); st.p.slides[k].photos[i] = ph }
}
/// The cut-out subject. It moves freely, and only the person themself takes clicks.
struct Outline: Shape { let rows: [CGRect]; func path(in r: CGRect) -> Path { var q = Path(); for a in rows { q.addRect(CGRect(x: r.minX + a.minX * r.width, y: r.minY + a.minY * r.height, width: a.width * r.width, height: a.height * r.height + 1)) }; return q } }
struct Cut: View {
    @EnvironmentObject var st: Store
    let slide: Slide, f: CGRect, u: Double, canvas: CGSize, live: Bool
    var body: some View {
        let clip = slide.overlap ? CGRect(origin: .zero, size: canvas) : CGRect(x: f.minX * u, y: f.minY * u, width: f.width * u, height: f.height * u)
        ZStack {
            if let ph = slide.photos[4] {
                let key = Store.cutKey(ph, slide)
                Group {
                    if let c = st.cuts[key] {
                        let a = subjectRect(ph, box: c.box, stands: c.stands, in: f).rect
                        let r = CGRect(x: a.minX * u - clip.minX, y: a.minY * u - clip.minY, width: a.width * u, height: a.height * u)
                        Image(nsImage: c.image).resizable().interpolation(.high).frame(width: r.width, height: r.height).contentShape(Outline(rows: c.rows))
                            .onHover { h in if live { if st.hover?.0 != slide.id { if h { st.hover = (slide.id, [4]) } } else if h { st.hover?.1.insert(4) } else { st.hover?.1.remove(4) } } }
                            .onTapGesture(count: 2) { edit { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }
                            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { g in
                                guard let b = st.from ?? slide.photos[4] else { return }; st.from = b
                                edit { $0.cx = min(1.5, max(-1.5, b.cx + g.translation.width / (f.width * u / 2))); $0.cy = min(2, max(-2, b.cy + g.translation.height / (f.height * u / 2))) }
                            }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
                            .simultaneousGesture(MagnifyGesture().onChanged { g in
                                guard let b = st.from ?? slide.photos[4] else { return }; st.from = b; edit { $0.zoom = min(4, max(0.2, b.zoom * g.magnification)) }
                            }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
                            .dropDestination(for: URL.self) { q, _ in guard live, let x = q.first else { return false }; st.replace(slide.id, 4, x); return true }
                            .position(x: r.midX, y: r.midY)
                    } else if live { note(st.cutErrors[key] ?? "Cutting out the subject…") }
                }
                .onAppear { st.needCut(ph, slide) }
                .onChange(of: key + Store.cutStyle(ph, slide)) { _, _ in if let i = st.index(slide.id), let q = st.p.slides[i].photos[4] { st.needCut(q, st.p.slides[i]) } }
            } else if live { note("Drop the photo with the person here, or click") }
        }
        .frame(width: clip.width, height: clip.height).clipped().position(x: clip.midX, y: clip.midY)
    }
    func note(_ t: String) -> some View {
        Text(t).multilineTextAlignment(.center).foregroundStyle(.white).padding(14).frame(width: 190, height: 110).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 10))
            .onTapGesture { if let q = st.choose(many: false, "Pick the photo with the person or subject to cut out")?.first { st.replace(slide.id, 4, q) } }
            .dropDestination(for: URL.self) { q, _ in guard let x = q.first else { return false }; st.replace(slide.id, 4, x); return true }
    }
    func edit(_ c: (inout Photo) -> Void) { guard live, let k = st.index(slide.id), var ph = st.p.slides[k].photos[4] else { return }; c(&ph); st.p.slides[k].photos[4] = ph }
}
struct SlideView: View {
    @EnvironmentObject var st: Store
    let slide: Slide, live: Bool
    var body: some View {
        GeometryReader { g in
            let one = canvasSize(slide, st.p, unit: 1), u = min(g.size.width / one.width, g.size.height / one.height)
            let c = CGSize(width: one.width * u, height: one.height * u), full = frames(slide, st.p, unit: 1)
            ZStack(alignment: .topLeading) {
                Color(.sRGB, red: st.p.color[0], green: st.p.color[1], blue: st.p.color[2])
                ForEach(full.indices, id: \.self) { i in
                    let r = full[i]
                    Cell(slide: slide, i: i, f: CGRect(x: r.minX * u, y: r.minY * u, width: r.width * u, height: r.height * u), live: live)
                }
                WordsLayer(slide: slide, behind: true, canvas: c, u: u)
                ForEach(cellsBehindWords(slide, st.p), id: \.self) { i in FrontLayer(slide: slide, i: i, u: u) }
                if slide.layout == .cutout { Cut(slide: slide, f: inner(slide, st.p, unit: 1), u: u, canvas: c, live: live) }
                WordsLayer(slide: slide, behind: false, canvas: c, u: u)
                if live && !slide.texts.isEmpty { WordsHandles(slide: slide, canvas: c, u: u) }
                if live && slide.layout == .swipe {
                    Path { q in q.move(to: .init(x: c.width / 2, y: 0)); q.addLine(to: .init(x: c.width / 2, y: c.height)) }
                        .stroke(.white, style: .init(lineWidth: 1, dash: [5, 5])).shadow(color: .black, radius: 1).allowsHitTesting(false)
                }
            }
            .frame(width: c.width, height: c.height).clipped().shadow(color: .black.opacity(live ? 0.35 : 0), radius: 10)
            .position(x: g.size.width / 2, y: g.size.height / 2)
        }
    }
}
struct Knob: View {
    let title: String; @Binding var v: Double; let range: ClosedRange<Double>; var unit = "px"; let normal: Double
    var body: some View { VStack(alignment: .leading, spacing: 3) {
        HStack { Text(title); Spacer(); Text("\(Int(v.rounded())) \(unit)").monospacedDigit().foregroundStyle(.secondary) }
        HStack(spacing: 6) { Slider(value: Binding(get: { v }, set: { v = $0.rounded() }), in: range).labelsHidden().frame(maxWidth: .infinity)
            Button { v = normal } label: { Image(systemName: "arrow.counterclockwise").imageScale(.small).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.borderless).disabled(abs(v - normal) < 0.01).help("Reset to \(Int(normal)) \(unit)").accessibilityLabel("Reset \(title)") } } }
}
struct CutPanel: View {
    @EnvironmentObject var st: Store
    @Binding var s: Slide
    var body: some View {
        Section("Subject") {
            if let ph = s.photos[4] {
                let c = st.cuts[Store.cutKey(ph, s)]
                Knob(title: "Size", v: Binding(get: { ph.zoom * 100 }, set: { s.photos[4]?.zoom = $0 / 100 }), range: 20...400, unit: "%", normal: 100)
                if let c, subjectRect(ph, box: c.box, stands: c.stands, in: inner(s, st.p, unit: Double(st.p.outW) / 1080)).scale > 1.0001 {
                    Label("Bigger than full resolution, so this will look soft", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if let n = c?.count, n > 1 || s.whom > 0 { Picker("Cut out", selection: $s.whom) { Text("Everything found").tag(0); ForEach(1...max(n, s.whom), id: \.self) { Text("Subject \($0) only").tag($0) } } }
                if c?.own != true { Knob(title: "Trim edge", v: $s.trimStep, range: 0...12, unit: "", normal: 2); Knob(title: "Soften edge", v: $s.softStep, range: 0...12, unit: "", normal: 0) }
                Toggle("Can overlap the border", isOn: $s.overlap)
                HStack { Button("Reset position") { s.photos[4]?.zoom = 1; s.photos[4]?.cx = 0; s.photos[4]?.cy = 0 }
                    Button("Replace…") { if let q = st.choose(many: false)?.first { st.replace(s.id, 4, q) } } }
            } else { Button("Choose photo…") { if let q = st.choose(many: false)?.first { st.replace(s.id, 4, q) } } }
            Knob(title: "Gap between backgrounds", v: $s.gap, range: 0...200, normal: 0)
        }
    }
}
struct Inspector: View {
    @EnvironmentObject var st: Store
    var body: some View {
        Form {
            Section("Border, all slides") {
                Knob(title: st.p.linked ? "Width" : "Left and right", v: $st.p.side, range: 0...200, normal: 24)
                if !st.p.linked { Knob(title: "Top and bottom", v: $st.p.top, range: 0...400, normal: 24); Knob(title: "Between stacked photos", v: $st.p.gap, range: 0...200, normal: 24) }
                Toggle("Same width everywhere", isOn: Binding(get: { st.p.linked }, set: { on in if !on { st.p.top = st.p.side; st.p.gap = st.p.side }; st.p.linked = on }))
                ColorPicker("Colour", selection: Binding(get: { Color(.sRGB, red: st.p.color[0], green: st.p.color[1], blue: st.p.color[2]) },
                    set: { if let c = NSColor($0).usingColorSpace(.sRGB) { st.p.color = [c.redComponent, c.greenComponent, c.blueComponent].map { min(1, max(0, $0)) } } }), supportsOpacity: false)
            }
            if let i = st.index(st.sel) {
                Section("This slide") {
                    Picker("Layout", selection: Binding(get: { st.p.slides[i].layout }, set: { st.setLayout(i, $0) })) { ForEach(Layout.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if ![.swap, .boxes, .cutout].contains(st.p.slides[i].layout) { Toggle("Show whole photo, no crop", isOn: $st.p.slides[i].whole) }
                    if st.p.slides[i].layout.boxed {
                        let r = frames(st.p.slides[i], st.p, unit: 1)[0]
                        Knob(title: "Box width", v: $st.p.slides[i].bw, range: 100...max(101, r.width), normal: 480)
                        Knob(title: "Box height", v: $st.p.slides[i].bh, range: 100...max(101, r.height), normal: 480)
                        Knob(title: "Gap between halves", v: $st.p.slides[i].gap, range: 0...200, normal: 0)
                        Button("Make box square") { st.p.slides[i].bh = min(st.p.slides[i].bw, r.height); st.p.slides[i].bw = st.p.slides[i].bh }
                    }
                    if [.stack, .swap, .boxes].contains(st.p.slides[i].layout) { Button("Swap top and bottom") { st.p.slides[i].photos.swapAt(0, 1); if st.p.slides[i].photos.count > 2 { st.p.slides[i].photos.swapAt(2, 3) } } }
                }
                WordsPanel(s: $st.p.slides[i])
                if st.p.slides[i].layout == .cutout { CutPanel(s: $st.p.slides[i]) }
                ForEach(0..<min(4, st.p.slides[i].photos.count), id: \.self) { c in
                    if let ph = st.p.slides[i].photos[c] {
                        Section((st.p.slides[i].layout.boxed ? ["Top: ", "Bottom: ", "Top box: ", "Bottom box: "][c] : st.p.slides[i].layout == .cutout ? ["Top left: ", "Top right: ", "Bottom left: ", "Bottom right: "][c] : "") + ph.name) {
                            Knob(title: "Zoom", v: Binding(get: { ph.zoom * 100 }, set: { st.p.slides[i].photos[c]?.zoom = max(1, $0 / 100) }), range: 100...600, unit: "%", normal: 100)
                            let k = placement(ph, frames(st.p.slides[i], st.p, unit: Double(st.p.outW) / 1080)[c]).scale
                            if k > 1.0001 { Label("Zoomed past full resolution, so this will look soft", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                            HStack { Button("Centre and reset") { st.p.slides[i].photos[c]?.zoom = 1; st.p.slides[i].photos[c]?.cx = 0; st.p.slides[i].photos[c]?.cy = 0 }
                                Button("Replace…") { if let u = st.choose(many: false)?.first { st.replace(st.p.slides[i].id, c, u) } } }
                        }
                    }
                }
            }
            Section("Slide shape") {
                Picker("Shape", selection: $st.p.ratioH) { ForEach(shapes, id: \.0) { Text($0.1).tag($0.0) } }
            }
        }.formStyle(.grouped)
    }
}
struct Main: View {
    @EnvironmentObject var st: Store
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $st.sel) {
                    ForEach(st.p.slides) { s in
                        SlideView(slide: s, live: false).allowsHitTesting(false).frame(height: 118).padding(.vertical, 4).tag(s.id)
                            .contextMenu { Button("Delete slide") { remove(s.id) } }
                    }.onMove { st.p.slides.move(fromOffsets: $0, toOffset: $1) }
                }.onDeleteCommand { if let s = st.sel { remove(s) } }
                Text(st.outputs > 20 ? "\(st.outputs) slides. Instagram allows 20." : "\(st.outputs) of 20 slides").font(.callout)
                    .foregroundStyle(st.outputs > 20 ? .red : .secondary).padding(8)
            }.frame(width: 200)
            Divider()
            Group {
                if let i = st.index(st.sel) {
                    VStack(spacing: 10) { SlideView(slide: st.p.slides[i], live: true).id(st.p.slides[i].id)
                        Text("Drag to move. Scroll or pinch to zoom. Double-click a photo to reset it.").font(.callout).foregroundStyle(.secondary) }.padding(20)
                } else {
                    VStack(spacing: 14) { Text("Drop your HEIC photos here").font(.title2)
                        Text("Portraits get a slide each. Landscapes are stacked in twos, and a leftover one goes across two slides. You can change any of them.").foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 380)
                        Button("Add photos…") { st.pick(nil) }.controlSize(.large) }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor))
            Divider()
            Inspector().frame(width: 300)
        }
        .dropDestination(for: URL.self) { u, _ in st.add(u, as: nil); return true }
        .toolbar {
            ToolbarItemGroup {
                if let b = st.busy { ProgressView().controlSize(.small); Text(b) }
                Menu("Add photos") { Button("Arrange automatically…") { st.pick(nil) }; Divider()
                    Button("One per slide…") { st.pick(.single) }; Button("Stacked in twos…") { st.pick(.stack) }; Button("Swapped centres, in twos…") { st.pick(.swap) }; Button("Boxes, in fours…") { st.pick(.boxes) }; Button("Cut-out on a grid…") { st.pickGrid() }; Button("Each across two slides…") { st.pick(.swipe) } }
                Button("New post") { st.asking = true }.disabled(st.p.slides.isEmpty)
                Button("AirDrop all") { st.airdrop() }.disabled(st.p.slides.isEmpty || st.busy != nil).help("Export every slide and send them all to your phone")
                Button("Export") { st.exporting = true }.disabled(st.p.slides.isEmpty || st.busy != nil).keyboardShortcut("e")
            }
        }
        .sheet(isPresented: $st.exporting) { ExportSheet() }
        .confirmationDialog("Clear all slides?", isPresented: $st.asking) { Button("Clear slides", role: .destructive) { st.p.slides = []; st.sel = nil; st.previews = [:]; st.failed = []; st.clearCuts() } } message: { Text("Your original photos and past exports aren't touched.") }
        .alert("Photo Borders", isPresented: Binding(get: { st.message != nil }, set: { if !$0 { st.message = nil } })) { Button("OK") {} } message: { Text(st.message ?? "") }
        .frame(minWidth: 980, minHeight: 640)
    }
    func remove(_ id: UUID) { guard let i = st.index(id) else { return }; st.p.slides.remove(at: i); st.sel = st.p.slides.isEmpty ? nil : st.p.slides[min(i, st.p.slides.count - 1)].id }
}
final class Delegate: NSObject, NSApplicationDelegate {
    var st: Store?
    func applicationWillFinishLaunching(_ n: Notification) { if snap == nil { try? FileManager.default.removeItem(at: Store.outbox) } }   // copies from earlier AirDrops
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { st?.save() }
    func applicationDidFinishLaunching(_ n: Notification) {
        guard let snap else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
            guard let v = NSApp.windows.first(where: { $0.contentView != nil && $0.frame.width > 600 })?.contentView?.superview, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { exit(2) }
            v.cacheDisplay(in: v.bounds, to: r); try? r.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: snap[1])); exit(0)
        }
    }
}
struct BordersApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) var d
    @StateObject var st: Store = Store(open: snap.map { URL(fileURLWithPath: $0[0]) })
    var body: some Scene { Window("Photo Borders", id: "main") { Main().environmentObject(st).onAppear { d.st = st } }.defaultSize(width: 1280, height: 820) }
}
@main enum Entry {
    static func main() throws {
        let a = CommandLine.arguments
        if let k = a.firstIndex(of: "--render") {   // --render project.json folder
            let p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: a[k + 1])))
            for u in try exportAll(p, to: URL(fileURLWithPath: a[k + 2])) { print(u.path) }
        } else if let k = a.firstIndex(of: "--arrange") {   // --arrange project.json photos...
            var p = Project(); p.slides = arrange(a[(k + 2)...].compactMap { loadPhoto(URL(fileURLWithPath: $0)) }, as: nil)
            try JSONEncoder().encode(p).write(to: URL(fileURLWithPath: a[k + 1]))
        } else { BordersApp.main() }
    }
}
