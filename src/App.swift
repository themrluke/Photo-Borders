import SwiftUI
import AppKit
import UniformTypeIdentifiers

// Testing only: PB_SNAP="project.json|picture.png" saves a picture of the window, then quits.
let snap = ProcessInfo.processInfo.environment["PB_SNAP"].map { $0.components(separatedBy: "|") }

@Observable final class Store {
    var p: Project {
        get { access(keyPath: \.p); return now }
        set { let old = now; guard newValue != old else { return }
            withMutation(keyPath: \.p) { now = newValue }
            var a = newValue; a.slides = []; if a != look { look = a; if !sliding { calm = a } }
            if !sliding { if newValue.still != panel.still { panel = newValue } else if from == nil && fromWords == nil { catchUp() } }
            if !quiet { remember(old) }; scheduleSave() }
    }
    @ObservationIgnored private(set) var now = Project()     // the same post, for reading without being redrawn when it changes
    private(set) var look = Project()       // border, colour and shape, without the slides
    private(set) var calm = Project()       // the same for the slide list, which waits until a slider is let go
    private(set) var panel = Project()      // the post as the controls show it. Laying them out again is slow, so moves and zooms alone don't do it until you stop
    @ObservationIgnored private var catching: DispatchWorkItem?
    private func catchUp() {
        catching?.cancel(); let w = DispatchWorkItem { [weak self] in guard let self, !self.sliding, self.from == nil, self.fromWords == nil else { return }; if self.panel != self.now { self.panel = self.now } }
        catching = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w)
    }
    /// A slider is being dragged. It shows its own value, so the other controls wait until it is let go.
    @ObservationIgnored var sliding = false { didSet { if !sliding { if calm != look { calm = look }; if panel != now { panel = now } } } }
    /// Text being resized or respaced. It is redrawn at every step, so it is drawn with fewer pixels until you stop. Never saved or exported.
    var sizing: UUID?
    @ObservationIgnored private var sharpen: DispatchWorkItem?
    func resizing(_ id: UUID, _ on: Bool) { sharpen?.cancel(); let new = on ? id : nil; if sizing != new { sizing = new } }
    /// Scrolling has no clear end, so the text turns sharp again shortly after the last step.
    func scrolled(_ id: UUID) { resizing(id, true); let w = DispatchWorkItem { [weak self] in self?.resizing(id, false) }; sharpen = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: w) }
    var turning: Spot?       // the photo being rotated, which shows level lines meanwhile
    // Auto level
    var levelling: UUID?
    var levelNote: (id: UUID, text: String)?
    func level(_ slide: UUID, _ cell: Int) {
        guard levelling == nil, let ph = index(slide).flatMap({ now.slides[$0].photo(cell) }) else { return }
        levelling = ph.id; levelNote = nil
        DispatchQueue.global(qos: .userInitiated).async { let r = Result { try levelAngle(ph.url) }; DispatchQueue.main.async {
            self.levelling = nil
            switch r { case .failure(let e): self.levelNote = (ph.id, e.localizedDescription)
            case .success(nil): self.levelNote = (ph.id, "There are no clear straight lines to go by. Use the slider instead.")
            case .success(let a?):
                guard let i = self.index(slide), let was = self.now.slides[i].photo(cell), was.id == ph.id, was.path == ph.path else { return }
                if abs(was.turn - a) < 0.05 { self.levelNote = (ph.id, "This photo is already level.") }
                else { self.step(); self.p.slides[i].edit(cell) { $0.turn = a }; self.step(); self.panel = self.now } } } }
    }
    /// The open slide. Opening another one selects only that one.
    var sel: UUID? { didSet { if sel != oldValue || !picked.contains(where: { $0 == sel }) { picked = Set([sel].compactMap { $0 }) } } }
    /// Every slide selected in the list. The open one is always among them.
    private(set) var picked: Set<UUID> = []
    var chosen: [Slide] { p.slides.filter { picked.contains($0.id) } }
    /// A new selection from the list. The slide just clicked opens; `all` is Select All, which leaves the open one as it is.
    func select(_ new: Set<UUID>, all: Bool = false) {
        let ids = p.slides.map(\.id), new = new.intersection(ids), at = index(sel) ?? 0
        guard !new.isEmpty else { if let sel { picked = [sel] }; return }      // a click on the empty part keeps the open slide
        func away(_ id: UUID) -> Int { abs((ids.firstIndex(of: id) ?? 0) - at) }
        let added = ids.filter { new.contains($0) && !picked.contains($0) }, keep = sel.map(new.contains) ?? false
        if new.count == 1 { sel = new.first }
        else if !added.isEmpty, !(all && keep) { sel = added.max { away($0) < away($1) } }
        else if !keep { sel = ids.filter(new.contains).min { away($0) < away($1) } }
        if picked != new { picked = new }
    }
    var previews: [String: NSImage] = [:]
    var thumbs: [String: NSImage] = [:]
    @ObservationIgnored private var recent: [String] = []
    var failed: Set<String> = []
    var busy: String?
    var message: String?
    /// Everything under the pointer. Boxes sit above halves, so the highest cell wins. 10 and up are words.
    @ObservationIgnored var hover: (UUID, Set<Int>)? { didSet { let n = hover.flatMap { h in h.1.filter { $0 < 10 }.max().map { Spot(slide: h.0, cell: $0) } }; if n != over { over = n } } }
    struct Spot: Equatable { let slide: UUID, cell: Int }
    var over: Spot?          // the photo or empty space being pointed at
    var dropping: Spot?      // where a dragged photo would land
    var aiming: Spot?        // the photo whose Replace button is being pointed at
    func aim(_ slide: UUID, _ n: Int, _ on: Bool) { let x = Spot(slide: slide, cell: n); if on { if aiming != x { aiming = x } } else if aiming == x { aiming = nil } }
    func hover(_ slide: UUID, _ n: Int, _ on: Bool) { if hover?.0 != slide { if on { hover = (slide, [n]) } } else if on { hover?.1.insert(n) } else { hover?.1.remove(n) } }
    func drop(_ slide: UUID, _ n: Int, _ on: Bool) { let x = Spot(slide: slide, cell: n); if on { if dropping != x { dropping = x } } else if dropping == x { dropping = nil } }
    /// Asks for a photo for one space. The short wait lets the button spring back before the window opens.
    func ask(_ slide: UUID, _ cell: Int, _ note: String = "") {
        aiming = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { if let u = self.choose(many: false, note)?.first { self.replace(slide, cell, u) } }
    }
    @ObservationIgnored var from: Photo? { didSet { if from == nil, panel != now { panel = now } } }                 // photo as it was when a drag or pinch began
    var asking = false
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 2; q.qualityOfService = .userInitiated; return q }()
    static let file = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Photo Borders/last.json")

    // Undo and redo. One drag, or one burst of typing or scrolling, is one step.
    @ObservationIgnored private var undos: [Project] = [] { didSet { can() } }
    @ObservationIgnored private var redos: [Project] = [] { didSet { can() } }
    @ObservationIgnored private var lastChange = Date.distantPast
    @ObservationIgnored private var newStep = true
    @ObservationIgnored private var quiet = false
    @ObservationIgnored private var clicks: Any?
    @ObservationIgnored private var floor = (undo: 0, redo: 0) { didSet { can() } }       // while a mask is being painted, only the painting is undone
    private(set) var canUndo = false
    private(set) var canRedo = false
    private func can() { let u = undos.count > floor.undo, r = redos.count > floor.redo; if u != canUndo { canUndo = u }; if r != canRedo { canRedo = r } }
    func step() { newStep = true }
    private func remember(_ old: Project) {
        if newStep || NSEvent.pressedMouseButtons & 1 == 0 && Date().timeIntervalSince(lastChange) > 0.6 {
            undos.append(old); if undos.count > 200 { undos.removeFirst(); floor.undo = max(0, floor.undo - 1) } }
        newStep = false; lastChange = Date(); redos = []; floor.redo = 0
    }
    /// The field a number or a name is being typed in, which has its own undo.
    private var typed: NSTextView? { (NSApp?.keyWindow?.firstResponder as? NSTextView).flatMap { $0.isFieldEditor ? $0 : nil } }
    /// Whether Undo, or Redo, has anything to do right now.
    func can(back: Bool) -> Bool {
        if let t = typed { return (back ? t.undoManager?.canUndo : t.undoManager?.canRedo) ?? false }
        return (back ? canUndo : canRedo) && !exporting && !asking
    }
    func undo() { go(back: true) }
    func redo() { go(back: false) }
    private func go(back: Bool) {
        if let t = typed { if let m = t.undoManager, can(back: back) { if back { m.undo() } else { m.redo() } }; return }
        guard can(back: back), NSEvent.pressedMouseButtons & 1 == 0 else { return }
        let old = p, new = back ? undos.removeLast() : redos.removeLast()
        if back { redos.append(old) } else { undos.append(old) }
        closeFonts(); from = nil; fromWords = nil
        quiet = true; p = new; quiet = false; newStep = true
        if let s = new.slides.first(where: { !old.slides.contains($0) }) { sel = s.id } else if index(sel) == nil { sel = new.slides.last?.id }   // show what changed
    }
    var painting: Painting?
    @ObservationIgnored private var late: [[Slide]] = []
    func donePainting() { painting = nil; floor = (0, 0); let l = late; late = []; l.forEach(put) }
    func paint(_ slide: UUID, _ cell: Int) { step(); floor = (undos.count, redos.count); painting = Painting(slide: slide, cell: cell) }

    init(open: URL? = nil) {
        if let d = try? Data(contentsOf: open ?? Self.file) {
            if let q = try? JSONDecoder().decode(Project.self, from: d) { p = q; sel = q.slides.first?.id }
            else if open == nil {    // never write over a post that couldn't be read
                try? d.write(to: Self.file.deletingLastPathComponent().appendingPathComponent("unreadable post \(Int(Date().timeIntervalSince1970)).json"))
                message = "Your last post could not be read, so this one starts empty. A copy was kept next to the app's saved data." }
        } else if open == nil, FileManager.default.fileExists(atPath: Self.file.path) {      // there, but macOS won't let it be read
            try? FileManager.default.moveItem(at: Self.file, to: Self.file.deletingLastPathComponent().appendingPathComponent("unreadable post \(Int(Date().timeIntervalSince1970)).json"))
            message = "Your last post could not be read, so this one starts empty. The old file was kept next to the app's saved data."
        }
        if p.slides.isEmpty { p.slides = [Self.blank()]; sel = p.slides[0].id }
        picked = Set([sel].compactMap { $0 })
        undos = []; newStep = true; can(); timer?.invalidate(); timer = nil     // opening a post is not a change
        clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in self?.newStep = true; if self?.sliding == true { self?.sliding = false }; return e }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, !self.exporting, !self.asking, self.painting == nil, let (s, cells) = self.hover, let c = cells.max(), let i = self.index(s) else { return e }
            if c >= 10 { guard self.p.slides[i].texts.indices.contains(c - 10) else { return e }
                let z = self.p.slides[i].texts[c - 10].size * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.05)); self.scrolled(self.p.slides[i].texts[c - 10].id); self.p.slides[i].texts[c - 10].size = min(900, max(20, z)); return nil }
            guard self.p.slides[i].photos.indices.contains(c), self.p.slides[i].photos[c] != nil else { return e }
            let z = self.p.slides[i].photos[c]!.zoom * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.004 : 0.05))
            self.p.slides[i].photos[c]!.zoom = self.p.slides[i].layout == .cutout && c == 4 ? min(4, max(0.2, z)) : min(6, max(1, z)); return nil
        }
    }
    /// The photo as it was when this drag began. A drag that was cut short must not affect the next photo.
    func start(_ now: Photo?) -> Photo? { from?.id == now?.id ? from ?? now : now }
    /// A slide by identity. Controls can be asked for their value once more after their slide is gone, so this then gives the last one known.
    func slide(_ s: Slide) -> Binding<Slide> {
        Binding(get: { self.now.slides.first { $0.id == s.id } ?? s }, set: { v in if let i = self.index(s.id) { self.p.slides[i] = v } })
    }
    /// A post with nothing in it yet: one empty slide, waiting for photos.
    static func blank() -> Slide { Slide(layout: .single, photos: [nil]) }
    var isBlank: Bool { p.slides.count == 1 && p.slides[0].layout == .single && p.slides[0].photos == [nil] }
    func newPost() {
        step(); let s = Self.blank(); closeFonts(); p.slides = [s]; sel = s.id
        previews = [:]; thumbs = [:]; failed = []; recent = []; clearCuts(); cutQueue.addOperation { Masks.clear(); ci.clearCaches() }; save()
    }
    func remove(_ id: UUID) { remove([id]) }
    /// Deletes slides together, as one step to undo.
    func remove(_ ids: Set<UUID>) {
        let old = p.slides; var q = old.filter { !ids.contains($0.id) }; guard q.count < old.count else { return }
        step(); if q.isEmpty { q = [Self.blank()] }
        if !q.contains(where: { $0.id == sel }) {       // the next slide along opens, or the last one
            let i = index(sel) ?? 0; sel = (old[i...].first { !ids.contains($0.id) } ?? q[q.count - 1]).id
        } else { picked.subtract(ids) }
        p.slides = q
    }
    /// Adds slides at the end, or in place of the empty first slide. Words already typed there move to the first new slide.
    func put(_ new: [Slide]) {
        guard !new.isEmpty else { return }
        if painting != nil { late.append(new); return }      // photos that finish loading while a mask is painted wait until it is done
        step(); var n = new.map(fresh); if isBlank { if !p.slides[0].texts.isEmpty { n[0].texts = p.slides[0].texts }; p.slides = n } else { p.slides += n }
        sel = n[0].id
    }
    /// Gaps in the middle of a slide start at the border width.
    private func fresh(_ s: Slide) -> Slide { var s = s; if s.split == nil, s.layout.boxed { s.split = p.bg }; return s }
    /// A setting of the whole post. Reading it doesn't tie the control to every change in the post.
    func of<T>(_ k: WritableKeyPath<Project, T>) -> Binding<T> { Binding(get: { self.now[keyPath: k] }, set: { self.p[keyPath: k] = $0 }) }
    func index(_ id: UUID?) -> Int? { p.slides.firstIndex { $0.id == id } }
    var outputs: Int { p.slides.reduce(0) { $0 + $1.layout.outputs } }
    func scheduleSave() { timer?.invalidate(); timer = .scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in self?.tidy(); self?.save() } }
    func save() {
        guard snap == nil else { return }
        try? FileManager.default.createDirectory(at: Self.file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(p).write(to: Self.file, options: .atomic)
    }
    /// Every photo has a small picture for the slide list. Large ones are kept only for the photos used most recently.
    func need(_ path: String, large: Bool) {
        if large { recent.removeAll { $0 == path }; recent.append(path) }
        guard previews[path] == nil, large || thumbs[path] == nil, !failed.contains(path), loading.insert(path).inserted else { return }
        let ph = now.slides.lazy.flatMap(\.photos).first { $0?.path == path } ?? nil
        queue.addOperation { if let ph, let new = renamed(ph) { DispatchQueue.main.async { self.loading.remove(path); self.moved(path, new, ph.name) }; return }
            let u = URL(fileURLWithPath: path), g = previewImage(u), t = g.flatMap { shrink($0, to: 640) }, d = saved(u), real = loadPhoto(u); DispatchQueue.main.async {
            self.loading.remove(path); self.dates[path] = d; if let real { self.resize(path, real) }     // it may have been cropped again while the app was closed
            guard let g, let t else { self.failed.insert(path); return }
            self.thumbs[path] = NSImage(cgImage: t, size: .init(width: t.width, height: t.height))
            if self.recent.contains(path) { self.previews[path] = NSImage(cgImage: g, size: .init(width: g.width, height: g.height)); self.trim() } } }
    }
    /// A photo whose file was renamed keeps its crop and everything else. Nothing you did, so it isn't a step to undo.
    private func moved(_ path: String, _ new: String, _ name: String) {
        var q = p; q.move(path, to: new); guard q != p else { return }
        quiet = true; p = q; quiet = false; for i in undos.indices { undos[i].move(path, to: new) }; for i in redos.indices { redos[i].move(path, to: new) }
        let large = recent.contains(path); recent.removeAll { $0 == path }; previews[path] = nil; thumbs[path] = nil; failed.remove(path); found.append(name)
        message = "Found again under a new name: \(found.joined(separator: ", ")). Your crops and text are unchanged."
        need(new, large: large)
    }
    @ObservationIgnored private var found: [String] = []
    @ObservationIgnored private var dates: [String: Date] = [:]
    /// Run when you come back to the app: photos that were saved again elsewhere are loaded again.
    func checkFiles() {
        let used = Set(p.slides.flatMap { $0.photos.compactMap { $0?.path } })
        let all = Dictionary(p.slides.flatMap { $0.photos.compactMap { $0 } }.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        queue.addOperation { let gone = all.values.compactMap { ph in renamed(ph).map { (ph, $0) } }
            if !gone.isEmpty { DispatchQueue.main.async { for (ph, new) in gone { self.moved(ph.path, new, ph.name) } } }
            let now = used.reduce(into: [String: Date]()) { $0[$1] = saved(URL(fileURLWithPath: $1)) }; DispatchQueue.main.async {
            for (path, d) in now { if let old = self.dates[path], old != d { self.dates[path] = d; self.reload(path) } } } }
    }
    /// Gives a photo its real size everywhere. Nothing you did, so it isn't a step to undo.
    private func resize(_ path: String, _ new: Photo) {
        func fix(_ q: Project) -> Project { var q = q; for i in q.slides.indices { for c in q.slides[i].photos.indices { if let ph = q.slides[i].photos[c], ph.path == path, ph.w != new.w || ph.h != new.h { q.slides[i].photos[c]!.w = new.w; q.slides[i].photos[c]!.h = new.h } } }; return q }
        let q = fix(p); if q != p { quiet = true; p = q; quiet = false }
        undos = undos.map(fix); redos = redos.map(fix)
    }
    private func reload(_ path: String) {
        queue.addOperation { guard let new = loadPhoto(URL(fileURLWithPath: path)) else { return }; DispatchQueue.main.async {
            self.resize(path, new)
            self.thumbs[path] = nil; self.previews[path] = nil; self.need(path, large: self.recent.contains(path))
            for (k, w) in self.frontWanted where w.1.path == path { self.settle(k, now: false) { self.runFront(k) } }
            for s in self.p.slides where s.photos.count > 4 { if let ph = s.photos[4], ph.path == path { self.cutWanted[Self.cutKey(ph, s)] = nil; self.needCut(ph, s) } } } }
    }
    func seen() { found = [] }
    private func trim() {
        let now = Set(index(sel).map { p.slides[$0].photos.compactMap { $0?.path } } ?? [])
        while recent.count > max(8, now.count), let k = recent.firstIndex(where: { !now.contains($0) }) { previews[recent.remove(at: k)] = nil }
    }
    /// Lets go of pictures for photos that are no longer in the post.
    private func tidy() {
        let used = Set(p.slides.flatMap { $0.photos.compactMap { $0?.path } }), ids = Set(p.slides.map { $0.id.uuidString })
        func gone(_ key: String) -> Bool { !ids.contains(String(key.prefix(36))) }
        recent.removeAll { !used.contains($0) }
        if thumbs.keys.contains(where: { !used.contains($0) }) { thumbs = thumbs.filter { used.contains($0.key) }; previews = previews.filter { used.contains($0.key) } }
        if cuts.keys.contains(where: gone) { cuts = cuts.filter { !gone($0.key) }; cutWanted = cutWanted.filter { !gone($0.key) } }
        if fronts.keys.contains(where: gone) { fronts = fronts.filter { !gone($0.key) }; frontWanted = frontWanted.filter { !gone($0.key) } }
    }
    func retry() { let f = failed; failed = []; f.forEach { need($0, large: true) } }
    // Cut-outs, worked out in the background one at a time
    var cuts: [String: CutPreview] = [:]
    var cutErrors: [String: String] = [:]
    @ObservationIgnored private var cutWanted: [String: String] = [:]
    @ObservationIgnored private var cutFor: [String: Slide] = [:]
    @ObservationIgnored private var cutBusy: Set<String> = []
    @ObservationIgnored private let cutQueue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 1; q.qualityOfService = .userInitiated; return q }()
    static func cutKey(_ ph: Photo, _ s: Slide) -> String { "\(s.id)|\(ph.path)|\(s.whom)" }
    static func strokes(_ ph: Photo) -> String { ph.fixes.map { "|\($0.hashValue)" } ?? "" }
    static func cutStyle(_ ph: Photo, _ s: Slide) -> String { strokes(ph) + (s.trimStep == 0 && s.softStep == 0 ? "plain" : "\(s.trimStep)|\(s.softStep)|\((log2(ph.zoom) * 2).rounded())") }
    func needCut(_ ph: Photo, _ s: Slide) {
        let key = Self.cutKey(ph, s), style = Self.cutStyle(ph, s)
        guard cutWanted[key] != style else { return }
        let eager = cutFor[key].map { Self.tuned($0, s) } ?? true
        cutWanted[key] = style; cutFor[key] = s; settle(key, now: eager || cuts[key] == nil) { self.runCut(ph, s, key, style) }
    }
    private func runCut(_ ph: Photo, _ s: Slide, _ key: String, _ style: String) {
        guard cutBusy.insert(key).inserted else { return }
        let q = p
        cutQueue.addOperation { let r = Result { try cutPreview(ph, s, q) }; DispatchQueue.main.async {
            self.cutBusy.remove(key)
            switch r { case .success(let c): self.cuts[key] = c; self.cutErrors[key] = nil
            case .failure(let e): self.cuts[key] = nil; self.cutErrors[key] = e.localizedDescription }
            // settings moved on while this was running
            if self.cutWanted[key] != style, let i = self.index(s.id), self.p.slides[i].photos.count > 4, let now = self.p.slides[i].photos[4], Self.cutKey(now, self.p.slides[i]) == key {
                let t = Self.cutStyle(now, self.p.slides[i]); self.cutWanted[key] = t; let new = self.p.slides[i]; self.cutFor[key] = new; self.settle(key, now: Self.tuned(new, s)) { self.runCut(now, new, key, t) } } } }
    }
    /// The mask sliders have few steps, so their masks start at once. Only the newest setting is worked out while one is busy.
    private static func tuned(_ a: Slide, _ b: Slide) -> Bool { a.trimStep != b.trimStep || a.softStep != b.softStep || a.skyReach != b.skyReach }
    /// Masks are heavy work. Once there is one to show, a new one waits until you stop moving.
    @ObservationIgnored private var waiting: [String: DispatchWorkItem] = [:]
    private func settle(_ key: String, now: Bool, _ f: @escaping () -> Void) {
        waiting.removeValue(forKey: key)?.cancel()
        if now { f(); return }
        let w = DispatchWorkItem { [weak self] in self?.waiting[key] = nil; f() }
        waiting[key] = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
    }
    func clearCuts() { cuts = [:]; cutErrors = [:]; cutWanted = [:]; cutFor = [:]; fronts = [:]; frontErrors = [:]; frontWanted = [:] }
    // What stands in front of text, per photo. The newest settings win.
    var fronts: [String: FrontPreview] = [:]
    var frontErrors: [String: String] = [:]
    @ObservationIgnored private var frontWanted: [String: (String, Photo, Slide, Double)] = [:]
    @ObservationIgnored private var frontBusy: Set<String> = []
    static func frontKey(_ ph: Photo, _ s: Slide) -> String { "\(s.id)|\(ph.id)|\(ph.path)|\(s.frontMode)" }
    static func frontStyle(_ ph: Photo, _ s: Slide) -> String { strokes(ph) + "\(s.skyReach)|" + (s.trimStep == 0 && s.softStep == 0 ? "plain" : "\(s.trimStep)|\(s.softStep)|\((log2(ph.zoom) * 2).rounded())|\((s.frameSize * 4).rounded())") }
    func needFront(_ ph: Photo, _ s: Slide, _ k: Double) {
        let key = Self.frontKey(ph, s), style = Self.frontStyle(ph, s)
        guard frontWanted[key]?.0 != style else { return }
        let eager = frontWanted[key].map { Self.tuned($0.2, s) } ?? true
        frontWanted[key] = (style, ph, s, k); settle(key, now: eager || fronts[key] == nil) { self.runFront(key) }
    }
    private func runFront(_ key: String) {
        guard let (style, ph, s, k) = frontWanted[key], frontBusy.insert(key).inserted else { return }
        cutQueue.addOperation { let r = Result { try frontPreview(ph, s, scale: k) }; DispatchQueue.main.async {
            self.frontBusy.remove(key)
            switch r { case .success(let c): self.fronts[key] = c; self.frontErrors[key] = nil
                let old = self.fronts.keys.filter { $0 != key && $0.hasPrefix("\(s.id)|\(ph.id)|") }      // only the newest settings are kept
                if self.frontWanted[key] != nil { old.forEach { self.fronts[$0] = nil; self.frontErrors[$0] = nil; self.frontWanted[$0] = nil } }
            case .failure(let e): self.fronts[key] = nil; self.frontErrors[key] = e.localizedDescription }
            if let w = self.frontWanted[key], w.0 != style { self.settle(key, now: Self.tuned(w.2, s)) { self.runFront(key) } } } }
    }
    @ObservationIgnored var fromWords: Words? { didSet { if fromWords == nil, panel != now { panel = now } } }
    struct Lines: Equatable { var x: Double?, y: Double? }
    var guides = Lines()
    /// Shows a line for each centre the dragged words have caught, with a tap on trackpads that support it.
    func guide(_ x: Double?, _ y: Double?) {
        let g = Lines(x: x, y: y); guard g != guides else { return }
        if x != nil && x != guides.x || y != nil && y != guides.y { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .default) }
        guides = g
    }
    // The font being pointed at in the list. It is only drawn, never put in the post, so it can't be saved or exported.
    var fontsFor: UUID?
    var fontSearch = ""
    var tryFont: (id: UUID, font: String)?
    func point(at font: String, _ id: UUID, _ over: Bool) {
        if over { if fontsFor == id { tryFont = (id, font) } } else if tryFont?.font == font { tryFont = nil }
    }
    func closeFonts() { if fontsFor != nil { fontsFor = nil }; if tryFont != nil { tryFont = nil } }
    func trying(_ s: Slide) -> Slide {
        guard let t = tryFont, let i = s.texts.firstIndex(where: { $0.id == t.id }) else { return s }
        var c = s; c.texts[i].font = t.font; return c
    }
    // Export presets
    var exporting = false
    var onlyThis = false
    var presetName = ""
    var presets: [Preset] = (try? JSONDecoder().decode([Preset].self, from: Data(contentsOf: Store.presetFile))) ?? []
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
    func pickOver(_ l: Layout) {
        guard let back = choose(many: false, "Pick the background photo")?.first, let b = choose(many: true, "Now pick the \(l.over) photos for the boxes. They go in from top to bottom in filename order.") else { return }
        let u = [back] + Self.images(b).prefix(l.over); if b.count > l.over { message = "This layout holds \(l.over) boxes, so only the first \(l.over) photos were used." }
        busy = "Opening photos…"
        queue.addOperation { let ph = u.map(loadPhoto); DispatchQueue.main.async {
            self.busy = nil; self.put([Slide(layout: l, photos: (0..<l.holds).map { $0 < ph.count ? ph[$0] : nil })]) } }
    }
    static func images(_ urls: [URL]) -> [URL] { urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true || $0.pathExtension.lowercased() == "hif" }
        .filter { $0.pathExtension.lowercased() != "raf" }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending } }
    func add(_ urls: [URL], as l: Layout?) {
        let u = Self.images(urls); guard !u.isEmpty else { message = "Those files aren't photos I can use. Pick the HEIC exports, not the RAF files."; return }
        busy = "Opening photos…"
        queue.addOperation { let ph = u.compactMap(loadPhoto); DispatchQueue.main.async {
            self.busy = nil; ph.forEach { self.failed.remove($0.path) }; self.put(arrange(ph, as: l))
            if ph.count < u.count { self.message = "\(u.count - ph.count) photo(s) could not be opened." } } }
    }
    func pick(_ l: Layout?) { if let u = choose(many: true) { add(u, as: l) } }
    func choose(many: Bool, _ note: String = "") -> [URL]? {
        let o = NSOpenPanel(); o.message = note; o.allowsMultipleSelection = many; o.canChooseDirectories = false
        o.allowedContentTypes = [.heic, .heif, .jpeg, .png, .tiff] + [UTType(filenameExtension: "hif")].compactMap { $0 }
        return o.runModal() == .OK ? o.urls : nil
    }
    func replace(_ slide: UUID, _ cell: Int, _ url: URL) {
        guard Self.images([url]).count == 1 else { message = "Pick a HEIC, JPEG, PNG or TIFF, not a RAF file."; return }
        queue.addOperation { let ph = loadPhoto(url); DispatchQueue.main.async {
            guard let ph else { self.message = "That photo could not be opened."; return }
            guard let i = self.index(slide), self.p.slides[i].photos.indices.contains(cell) else { return }      // the slide has gone since
            self.step()
            self.failed.remove(ph.path)
            if self.p.slides[i].layout == .single, self.p.slides[i].photos[cell] == nil { self.p.slides[i].uncropped = ph.fits }
            self.p.slides[i].photos[cell] = ph
            if self.p.slides[i].layout == .swap { self.p.slides[i].photos[partner[cell]] = Photo(path: ph.path, w: ph.w, h: ph.h) }
            self.sel = slide; self.need(ph.path, large: true) } }
    }
    func clear(_ slide: UUID, _ cell: Int) {
        guard let i = index(slide), p.slides[i].photo(cell) != nil else { return }
        step(); p.slides[i].photos[cell] = nil
        if p.slides[i].layout == .swap { p.slides[i].photos[partner[cell]] = nil }
    }
    func setLayout(_ i: Int, _ l: Layout) {
        var s = p.slides[i]; guard s.layout != l else { return }
        step(); defer { p.slides[i] = fresh(p.slides[i]) }
        if s.layout.over > 0 && l.over > 0 {    // the background and the boxes keep their places
            let extra = s.photos.dropFirst(l.holds).compactMap { $0 }
            s.photos = (0..<l.holds).map { $0 < s.photos.count ? s.photos[$0] : nil }; s.layout = l; s.boxH = nil
            p.slides[i] = s; p.slides.insert(contentsOf: arrange(extra, as: nil), at: i + 1); return
        }
        if s.layout.over > 0 || l.over > 0 { s.boxW = nil; s.boxH = nil; s.split = nil }      // their boxes are a different shape
        // every photo stays in the post: what the new layout can't hold gets its own slides after this one
        if s.layout == .swap && l == .boxes { s.photos = [s.photos[0], nil, s.photos[2], nil]; s.layout = l; p.slides[i] = s; return }   // the top half stays as it is
        var pool = s.layout == .swap ? Array(s.photos.prefix(2)) : s.layout == .boxes ? boxCells(s.photos) : s.photos
        if s.subject, let q = pool[4] { pool[4] = Photo(path: q.path, w: q.w, h: q.h, fixes: q.fixes) }
        let all = pool.compactMap { $0 }, had: [Photo?] = Array(all.prefix(l.holds))
        p.slides.insert(contentsOf: arrange(Array(all.dropFirst(l.holds)), as: nil), at: i + 1)
        if s.layout == .cutout { if s.rim == 0 { s.rim = nil }; if s.split == 0 { s.split = nil } }      // the grid's own start of no borders doesn't carry over
        s.layout = l
        if l == .cutout { s.rim = 0; s.split = 0 }
        if l == .swap { s.photos = swapCells(had.first ?? nil, had.count > 1 ? had[1] : nil); p.slides[i] = s; return }
        s.photos = l == .boxes ? boxCells(had) : had
        while s.photos.count < l.holds { s.photos.append(nil) }
        p.slides[i] = s
    }
    // The export page: options, then progress, then the finished pictures
    var made: [URL] = []
    var problem: String?
    @ObservationIgnored private let courier = Courier()
    func openExport() { made = []; problem = nil; onlyThis = false; exporting = true }
    @ObservationIgnored private(set) var working = false
    @ObservationIgnored private(set) var whenDone: (() -> Void)?
    func quitWhenDone(_ f: @escaping () -> Void) { whenDone = f }
    func export() {
        problem = nil
        var q = p; if onlyThis { q.slides = chosen; if q.slides.isEmpty { problem = "Pick a slide first."; return } }
        if q.slides.contains(where: { $0.photos.contains { $0 == nil } }) { problem = "One slide has an empty space. Drop a photo into it or change its layout first."; return }
        let o = NSOpenPanel(); o.canChooseDirectories = true; o.canChooseFiles = false; o.canCreateDirectories = true; o.prompt = "Export here"
        o.message = "A new folder of numbered slides will be made inside the folder you pick."
        let last = UserDefaults.standard.string(forKey: "exportFolder").map { URL(fileURLWithPath: $0) }
        o.directoryURL = last.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
        guard o.runModal() == .OK, let root = o.url else { return }
        UserDefaults.standard.set(root.path, forKey: "exportFolder")
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        export(q, to: root.appendingPathComponent("Instagram " + f.string(from: Date())))
    }
    func export(_ q: Project, to dir: URL) {
        busy = "Exporting…"; working = true
        let awake = ProcessInfo.processInfo.beginActivity(options: .userInitiated, reason: "Exporting slides")
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Result { () throws -> [URL] in try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
                return try exportAll(q, to: dir) { n in DispatchQueue.main.async { self.busy = "Exporting \(n + 1) of \(q.slides.count)…" } } }
            DispatchQueue.main.async { self.busy = nil; self.working = false; ProcessInfo.processInfo.endActivity(awake); defer { self.whenDone?() }
                switch r { case .success(let u): self.made = u; case .failure(let e): self.problem = e.localizedDescription } }
        }
    }
    func airdrop() { problem = nil; courier.failed = { [weak self] in self?.problem = $0 }; courier.send(made) }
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
    func sharingService(_ s: NSSharingService, sourceWindowForShareItems items: [Any], sharingContentScope scope: UnsafeMutablePointer<NSSharingService.SharingContentScope>) -> NSWindow? { Self.front(NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible }) }
    /// The page on top of a window. Attached to the window itself, AirDrop opened behind the export page, out of sight.
    static func front(_ w: NSWindow?) -> NSWindow? { var w = w; while let s = w?.attachedSheet { w = s }; return w }
}

// One photo inside its frame. Panning and zooming never touch the frame, so the border stays put.
struct Cell: View {
    @Environment(Store.self) var st
    let slide: Slide, i: Int, f: CGRect, live: Bool
    var room: Double?       // height left above a box lying on top
    var me: Store.Spot { Store.Spot(slide: slide.id, cell: i) }
    var full: Bool { live && slide.photos[i] != nil }
    var body: some View {
        ZStack {
            if let ph = slide.photos[i] {
                let r = placement(ph, f).rect
                Group {
                    if let n = (live ? st.previews[ph.path] : nil) ?? st.thumbs[ph.path] { Image(nsImage: n).resizable().interpolation(.high) }
                    else { Rectangle().fill(.gray.opacity(0.3)).overlay { if live { if st.failed.contains(ph.path) { VStack(spacing: 8) { Text("Can't open \(ph.name)").bold(); Text("It may have moved, or macOS may need your permission for its folder. Allow access if asked, or drop the photo here again.").multilineTextAlignment(.center).frame(maxWidth: 300); Button("Try again") { st.retry() } }.foregroundStyle(.black) } else { ProgressView() } } } }
                }
                .frame(width: r.width, height: r.height).offset(x: r.midX - f.midX, y: r.midY - f.midY).rotationEffect(.degrees(ph.turn))
                .onAppear { st.need(ph.path, large: live) }.onChange(of: ph.path) { _, n in st.need(n, large: live) }
            } else if live {
                let first = st.isBlank, boxed = slide.layout.boxed && i > 1 || slide.layout.over > 0 && i > 0
                Placeholder(title: first ? "Add your photos" : "Add a photo", note: first ? "Drop them here or click to choose. Each photo gets its own slide." : "Drop or click",
                            shade: boxed ? 0.8 : 0.9, room: room, hot: st.over == me, landing: st.dropping == me) { if first { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { st.pick(nil) } } else { st.ask(slide.id, i) } }
            } else { Rectangle().fill(Color(white: slide.layout.boxed && i > 1 || slide.layout.over > 0 && i > 0 ? 0.78 : 0.88)) }
            if live, slide.photos[i] != nil, st.dropping == me { Landing() }
            if live, st.turning == me { LevelLines() }
        }
        .frame(width: f.width, height: f.height).clipped().contentShape(Rectangle())
        .onHover { h in if live { st.hover(slide.id, i, h) } }
        .gesture(TapGesture(count: 2).onEnded { edit { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }, including: full ? .all : .subviews)
        .contextMenu { if live, slide.photos[i] != nil { Button("Replace photo…") { st.ask(slide.id, i) }; Button("Remove photo") { st.clear(slide.id, i) } } }
        .gesture(DragGesture(minimumDistance: 2).onChanged { g in
            guard let a = st.start(slide.photos[i]) else { return }; st.from = a
            let r = placement(a, f).rect, n = spread(a, f), sx = (r.width - n.width) / 2, sy = (r.height - n.height) / 2
            // a turned photo still follows the pointer
            let t = a.turn * .pi / 180, d = g.translation, go = t == 0 ? d : CGSize(width: d.width * cos(t) + d.height * sin(t), height: d.height * cos(t) - d.width * sin(t))
            edit { $0.cx = sx > 0.5 ? min(1, max(-1, a.cx - go.width / sx)) : 0
                   $0.cy = sy > 0.5 ? min(1, max(-1, a.cy - go.height / sy)) : 0 }
        }.onEnded { _ in st.from = nil }, including: full ? .all : .subviews)
        .simultaneousGesture(MagnifyGesture().onChanged { g in
            guard let a = st.start(slide.photos[i]) else { return }; st.from = a; edit { $0.zoom = min(6, max(1, a.zoom * g.magnification)) }
        }.onEnded { _ in st.from = nil }, including: full ? .all : .subviews)
        .dropDestination(for: URL.self) { u, _ in guard live, let x = u.first else { return false }; if u.count > 1 || st.isBlank { st.add(u, as: nil) } else { st.replace(slide.id, i, x) }; return true } isTargeted: { on in if live { st.drop(slide.id, i, on) } }
        .position(x: f.midX, y: f.midY)
    }
    func edit(_ c: (inout Photo) -> Void) { guard live, let k = st.index(slide.id), var ph = st.p.slides[k].photo(i) else { return }; c(&ph); st.p.slides[k].photos[i] = ph }
}
/// An empty space for a photo. It lights up when pointed at, dips when clicked, and shows where a dragged photo will land.
struct Placeholder: View {
    let title: String, note: String, shade: Double, room: Double?, hot: Bool, landing: Bool, go: () -> Void
    var body: some View { Button(action: go) { Color.clear }.buttonStyle(Look(p: self)).accessibilityLabel(title) }
    struct Look: ButtonStyle {
        let p: Placeholder
        func makeBody(configuration c: Configuration) -> some View {
            let on = p.hot || p.landing, ink = on ? Color.accentColor : Color(white: 0.42)
            GeometryReader { g in
                let short = min(g.size.width, g.size.height), high = min(g.size.height, p.room ?? g.size.height), inset = min(10, short * 0.06)
                ZStack(alignment: .top) {
                    Color(white: p.shade)
                    Color.accentColor.opacity(p.landing ? 0.28 : c.isPressed ? 0.2 : p.hot ? 0.1 : 0)
                    RoundedRectangle(cornerRadius: min(10, short * 0.08)).strokeBorder(ink.opacity(on ? 1 : 0.55), style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: p.landing ? [] : [7, 5])).padding(inset)
                    ViewThatFits {
                        label(big: true, ink, lift: on); label(big: false, ink, lift: on); icon(18, ink, lift: on); Color.clear.frame(width: 1, height: 1)
                    }.frame(width: max(1, g.size.width - inset * 2 - 8), height: max(1, high - inset * 2 - 4)).padding(.top, inset + 2)
                }
                .frame(width: g.size.width, height: g.size.height).scaleEffect(c.isPressed ? 0.975 : 1)
            }
            .contentShape(Rectangle())
            .animation(.spring(duration: 0.25), value: p.hot).animation(.spring(duration: 0.25), value: p.landing).animation(.easeOut(duration: 0.1), value: c.isPressed)
        }
        func icon(_ size: Double, _ ink: Color, lift: Bool) -> some View {
            Image(systemName: p.landing ? "arrow.down.circle.fill" : "plus.circle.fill").font(.system(size: size)).foregroundStyle(ink).scaleEffect(lift ? 1.12 : 1).offset(y: lift ? -2 : 0)
        }
        func label(big: Bool, _ ink: Color, lift: Bool) -> some View {
            VStack(spacing: big ? 8 : 3) {
                icon(big ? 34 : 20, ink, lift: lift)
                Text(p.landing ? "Drop to add" : p.title).font(big ? .title3 : .callout).bold().foregroundStyle(Color(white: 0.2))
                if big { Text(p.note).font(.callout).foregroundStyle(Color(white: 0.38)).multilineTextAlignment(.center).frame(maxWidth: 230) }
            }.fixedSize(horizontal: false, vertical: true)
        }
    }
}
/// Level and upright lines, shown over a photo while it is being rotated.
struct LevelLines: View {
    var body: some View {
        Canvas { c, s in
            var q = Path(); for n in 1..<6 { let x = s.width * Double(n) / 6, y = s.height * Double(n) / 6
                q.move(to: CGPoint(x: x, y: 0)); q.addLine(to: CGPoint(x: x, y: s.height)); q.move(to: CGPoint(x: 0, y: y)); q.addLine(to: CGPoint(x: s.width, y: y)) }
            c.stroke(q, with: .color(.black.opacity(0.35)), lineWidth: 2); c.stroke(q, with: .color(.white.opacity(0.8)), lineWidth: 0.75)
        }.allowsHitTesting(false)
    }
}
/// Shown over a photo that a dragged one is about to replace.
struct Landing: View {
    var body: some View {
        ZStack { Color.accentColor.opacity(0.35); Rectangle().strokeBorder(Color.accentColor, lineWidth: 3)
            Label("Drop to replace", systemImage: "arrow.triangle.2.circlepath").font(.callout).bold().foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 6).background(.black.opacity(0.65), in: Capsule()) }.allowsHitTesting(false)
    }
}
/// A small button in the corner of the photo being pointed at. On the button itself it turns blue and lifts, and the photo it would replace is outlined. It lies above everything else, so no subject or box can hide it.
struct Replace: View {
    @Environment(Store.self) var st
    let slide: Slide, i: Int, f: CGRect
    var body: some View {
        let on = st.over == Store.Spot(slide: slide.id, cell: i) && st.dropping == nil && slide.photo(i) != nil, wide = f.width > 130, aim = on && st.aiming == st.over
        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2.5).opacity(aim ? 1 : 0).animation(.easeOut(duration: 0.15), value: aim).allowsHitTesting(false)
            .frame(width: f.width, height: f.height).position(x: f.midX, y: f.midY)
        Button { st.ask(slide.id, i) } label: {
            HStack(spacing: 5) { Image(systemName: "arrow.triangle.2.circlepath").rotationEffect(.degrees(aim ? 180 : 0)); if wide { Text("Replace") } }.font(.callout.weight(.medium)).foregroundStyle(.white)
                .padding(.horizontal, wide ? 10 : 7).frame(height: 26).background { ZStack { Capsule().fill(.black.opacity(0.62)); Capsule().fill(Color.accentColor).opacity(aim ? 1 : 0) } }.contentShape(Capsule())
                .scaleEffect(aim ? 1.08 : 1, anchor: .topTrailing).shadow(color: .black.opacity(aim ? 0.35 : 0), radius: 5, y: 2).animation(.spring(duration: 0.25), value: aim)
        }
        .buttonStyle(Dip()).help("Choose a different photo for this space").accessibilityLabel("Replace photo")
        .onHover { st.hover(slide.id, i, $0); st.aim(slide.id, i, $0) }
        .opacity(on ? 1 : 0).allowsHitTesting(on).animation(.easeOut(duration: 0.12), value: on)
        .frame(width: max(1, f.width - 12), height: max(1, f.height - 12), alignment: .topTrailing).position(x: f.midX, y: f.midY)
    }
}
struct Dip: ButtonStyle { func makeBody(configuration c: Configuration) -> some View { c.label.scaleEffect(c.isPressed ? 0.93 : 1).brightness(c.isPressed ? 0.15 : 0).animation(.easeOut(duration: 0.1), value: c.isPressed) } }
/// The cut-out subject. It moves freely, and only the person themself takes clicks.
struct Outline: Shape { let rows: [CGRect]; func path(in r: CGRect) -> Path { var q = Path(); for a in rows { q.addRect(CGRect(x: r.minX + a.minX * r.width, y: r.minY + a.minY * r.height, width: a.width * r.width, height: a.height * r.height + 1)) }; return q } }
struct Cut: View {
    @Environment(Store.self) var st
    let slide: Slide, f: CGRect, u: Double, canvas: CGSize, live: Bool
    var body: some View {
        let clip = slide.overlap ? CGRect(origin: .zero, size: canvas) : CGRect(x: f.minX * u, y: f.minY * u, width: f.width * u, height: f.height * u)
        ZStack {
            if let ph = slide.photos[4] {
                let key = Store.cutKey(ph, slide)
                Group {
                    if let c = st.cuts[key] {
                        let a = subjectRect(ph, box: c.box, stands: c.stands, in: f).rect
                        let k = a.width / c.box.width * u, r = CGRect(x: a.minX * u + c.area.minX * k - clip.minX, y: a.minY * u + c.area.minY * k - clip.minY, width: c.area.width * k, height: c.area.height * k)
                        Image(nsImage: c.image).resizable().interpolation(.high).frame(width: r.width, height: r.height).contentShape(Outline(rows: c.rows))
                            .onHover { h in if live { st.hover(slide.id, 4, h) } }
                            .contextMenu { if live { Button("Replace photo…") { st.ask(slide.id, 4) }; Button("Fix mask by hand…") { st.paint(slide.id, 4) }; Button("Remove photo") { st.clear(slide.id, 4) } } }
                            .onTapGesture(count: 2) { edit { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }
                            .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .global).onChanged { g in
                                guard let b = st.start(slide.photos[4]) else { return }; st.from = b
                                edit { $0.cx = min(1.5, max(-1.5, b.cx + g.translation.width / (f.width * u / 2))); $0.cy = min(2, max(-2, b.cy + g.translation.height / (f.height * u / 2))) }
                            }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
                            .simultaneousGesture(MagnifyGesture().onChanged { g in
                                guard let b = st.start(slide.photos[4]) else { return }; st.from = b; edit { $0.zoom = min(4, max(0.2, b.zoom * g.magnification)) }
                            }.onEnded { _ in st.from = nil }, including: live ? .all : .none)
                            .dropDestination(for: URL.self) { q, _ in guard live, let x = q.first else { return false }; st.replace(slide.id, 4, x); return true }
                            .rotationEffect(.degrees(ph.turn), anchor: UnitPoint(x: (c.box.width / 2 - c.area.minX) / c.area.width, y: (c.box.height / 2 - c.area.minY) / c.area.height))
                            .position(x: r.midX, y: r.midY)
                    } else if live { note(st.cutErrors[key] ?? "Cutting out the subject…") }
                }
                .onAppear { st.needCut(ph, slide) }
                .onChange(of: key + Store.cutStyle(ph, slide)) { _, _ in if let i = st.index(slide.id), let q = st.p.slides[i].photo(4) { st.needCut(q, st.p.slides[i]) } }
            } else if live { note("", empty: true) }
        }
        .frame(width: clip.width, height: clip.height).clipped().position(x: clip.midX, y: clip.midY)
    }
    func note(_ t: String, empty: Bool = false) -> some View {
        let me = Store.Spot(slide: slide.id, cell: 4)
        return Group {
            if empty { Placeholder(title: "Add the person or subject", note: "Drop or click. They are cut out for you.", shade: 0.97, room: nil, hot: st.over == me, landing: st.dropping == me) { st.ask(slide.id, 4, "Pick the photo with the person or subject to cut out") }
                .clipShape(RoundedRectangle(cornerRadius: 12)).shadow(color: .black.opacity(0.25), radius: 8) }
            else { Text(t).multilineTextAlignment(.center).foregroundStyle(.white).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 12)) }
        }
        .frame(width: 210, height: 140).onHover { st.hover(slide.id, 4, $0) }
        .dropDestination(for: URL.self) { q, _ in guard let x = q.first else { return false }; st.replace(slide.id, 4, x); return true } isTargeted: { st.drop(slide.id, 4, $0) }
    }
    func edit(_ c: (inout Photo) -> Void) { guard live, let k = st.index(slide.id), var ph = st.p.slides[k].photo(4) else { return }; c(&ph); st.p.slides[k].photos[4] = ph }
}
struct SlideView: View {
    @Environment(Store.self) var st
    let slide: Slide, live: Bool
    var body: some View {
        GeometryReader { g in
            let look = live ? st.look : st.calm
            let one = canvasSize(slide, look, unit: 1), u = min(g.size.width / one.width, g.size.height / one.height)
            let c = CGSize(width: one.width * u, height: one.height * u), full = frames(slide, look, unit: 1)
            ZStack(alignment: .topLeading) {
                Color(.sRGB, red: look.color[0], green: look.color[1], blue: look.color[2])
                ForEach(full.indices, id: \.self) { i in
                    let r = full[i]
                    let box = live ? full.dropFirst(i + 1).filter { $0.intersects(r) }.map(\.minY).min() : nil
                    Cell(slide: slide, i: i, f: CGRect(x: r.minX * u, y: r.minY * u, width: r.width * u, height: r.height * u), live: live, room: box.map { ($0 - r.minY) * u })
                }
                if slide.subjectOver { FrontLayer(slide: slide, i: 0, u: u, look: look) }
                WordsLayer(slide: slide, behind: true, live: live, canvas: c, u: u)
                ForEach(cellsBehindWords(slide, look), id: \.self) { i in FrontLayer(slide: slide, i: i, u: u, look: look) }
                if slide.subject { Cut(slide: slide, f: inner(slide, look, unit: 1), u: u, canvas: c, live: live) }
                WordsLayer(slide: slide, behind: false, live: live, canvas: c, u: u)
                if live && !slide.texts.isEmpty { WordsHandles(slide: slide, canvas: c, u: u); Guides(canvas: c) }
                if live { ForEach(full.indices, id: \.self) { i in let r = full[i]; Replace(slide: slide, i: i, f: CGRect(x: r.minX * u, y: r.minY * u, width: r.width * u, height: r.height * u)) } }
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
/// Typing a number in place of a slider's value. Return, Tab or a click elsewhere applies it; Escape leaves it as it was.
final class Typing: ObservableObject {
    @Published var on = false
    @Published var hover = false
    @Published var text = ""
    @Published var live: Double?        // the value while the slider is dragged
    private var first = "", monitor: Any?, apply: (Double) -> Void = { _ in }
    func begin(_ v: Double, fine: Bool = false, _ f: @escaping (Double) -> Void) {
        guard !on else { return }
        text = Self.show(v, fine); first = text; apply = f; on = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] e in
            guard let self, self.on else { return e }
            if e.type == .keyDown {
                if e.keyCode == 53 { self.end(keep: false); return nil }                        // Escape
                if [36, 76, 48].contains(e.keyCode) { self.end(keep: true); return nil }        // Return, Enter, Tab
                // shortcuts such as Export and Quit must see the new value; copy, paste and undo stay in the box
                if e.modifierFlags.contains(.command), !["a", "c", "v", "x", "z"].contains(e.charactersIgnoringModifiers?.lowercased() ?? "") { self.end(keep: true) }
                return e
            }
            if let box = e.window?.firstResponder as? NSView, box is NSTextView, box.bounds.insetBy(dx: -4, dy: -4).contains(box.convert(e.locationInWindow, from: nil)) { return e }
            self.end(keep: true); return e
        }
    }
    func end(keep: Bool) {
        guard on else { return }
        if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil; on = false
        if keep, text != first, let v = Self.number(text) { apply(v) }
        apply = { _ in }
    }
    static func show(_ v: Double, _ fine: Bool) -> String { fine ? String(format: "%.1f", abs(v) < 0.05 ? 0 : v) : "\(Int(v.rounded()))" }
    /// Accepts "78", "78 px", "78%" and "78,5".
    static func number(_ t: String) -> Double? {
        let c = t.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "px", with: "", options: .caseInsensitive).replacingOccurrences(of: "%", with: "").replacingOccurrences(of: "°", with: "").replacingOccurrences(of: "−", with: "-").trimmingCharacters(in: .whitespaces)
        guard let v = Double(c), v.isFinite else { return nil }; return v
    }
    deinit { if let m = monitor { NSEvent.removeMonitor(m) } }
}
struct Knob: View {
    @Environment(Store.self) var st
    let title: String; @Binding var v: Double; let range: ClosedRange<Double>; var unit = "px"; var step = 1.0; let normal: Double
    var watch: ((Store) -> Void)?       // reads what else can change the value, so the number stays right while the other controls wait
    var own: Bool?, follow: () -> Void = {}      // for a slide's own version of a setting: whether it has one, and how to go back to the shared one
    var during: (Bool) -> Void = { _ in }       // told when a drag of the slider starts and ends
    var body: some View { let _ = watch?(st); Dial(k: self, value: v, slide: st.sel).equatable() }
}
/// The slider itself. Laying one out is slow, so it is only rebuilt when something it shows is different, or when it belongs to another slide.
struct Dial: View, Equatable {
    static func == (a: Self, b: Self) -> Bool { a.value == b.value && a.slide == b.slide && a.title == b.title && a.range == b.range && a.unit == b.unit && a.normal == b.normal && a.own == b.own }
    @Environment(Store.self) var st
    let k: Knob, value: Double, slide: UUID?
    var title: String { k.title }; var range: ClosedRange<Double> { k.range }; var unit: String { k.unit }; var step: Double { k.step }; var normal: Double { k.normal }; var own: Bool? { k.own }
    var v: Double { get { value } nonmutating set { k.v = newValue } }
    @StateObject var typing = Typing()
    var fine: Bool { step < 1 }
    func tidy(_ x: Double) -> Double { let n = min(range.upperBound, max(range.lowerBound, x)); return fine ? (n * 10).rounded() / 10 : n.rounded() }
    @FocusState var focused: Bool
    var body: some View { VStack(alignment: .leading, spacing: 3) {
        HStack(spacing: 4) { Text(title); Spacer()
            if typing.on {
                TextField(title, text: $typing.text).labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit().focused($focused)
                    .frame(width: 48).padding(.horizontal, 4).background(.quaternary, in: RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor))
                    .onAppear { focused = true; DispatchQueue.main.async { NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil) } }
                if !unit.isEmpty { Text(unit).foregroundStyle(.secondary) }
            } else {
                Button { typing.begin(v, fine: fine) { st.step(); v = tidy($0); st.step() } } label: {
                    Text(Typing.show(typing.live ?? v, fine) + (fine ? "" : " ") + unit).monospacedDigit().foregroundStyle(.secondary).padding(.horizontal, 4)
                        .background(typing.hover ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 4)).contentShape(Rectangle())
                }.buttonStyle(.plain).onHover { typing.hover = $0 }.help("Click to type a value").accessibilityLabel("Type a value for \(title)")
            }
        }
        HStack(spacing: 6) { Slider(value: Binding(get: { typing.live ?? v }, set: { let n = fine ? tidy($0) : min(range.upperBound, max(range.lowerBound, ($0 / step).rounded() * step)); if typing.live != nil { typing.live = n }; v = n }), in: range,
                onEditingChanged: { on in typing.live = on ? v : nil; st.sliding = on; k.during(on) }).labelsHidden().frame(maxWidth: .infinity)
            Button { if own != nil { st.step(); k.follow(); st.step() } else { v = normal } } label: { Image(systemName: "arrow.counterclockwise").imageScale(.small).frame(width: 18, height: 18).contentShape(Rectangle()) }
                .buttonStyle(.borderless).disabled(own.map { !$0 } ?? (abs(v - normal) < 0.01)).help(own != nil ? "Use the same as all slides" : "Reset to \(Int(normal)) \(unit)").accessibilityLabel(own != nil ? "Use the same \(title) as all slides" : "Reset \(title)") }
        if let own = own.map({ $0 || typing.live.map { abs($0 - normal) > 0.01 } ?? false }) { Text(own ? "Only this slide" : "Same as all slides").font(.caption).foregroundStyle(own ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)) } }
        .onDisappear { typing.end(keep: false); if typing.live != nil { typing.live = nil; st.sliding = false; k.during(false) } } }
}
/// Warns when a photo is shown bigger than it is. It follows the zoom by itself, without the other controls.
struct SoftNote: View {
    @Environment(Store.self) var st
    let id: UUID, i: Int
    var soft: Bool {
        guard let s = st.p.slides.first(where: { $0.id == id }), let ph = s.photo(i) else { return false }
        let u = Double(st.p.outW) / 1080
        if s.layout == .cutout && i == 4 { return st.cuts[Store.cutKey(ph, s)].map { subjectRect(ph, box: $0.box, stands: $0.stands, in: inner(s, st.p, unit: u)).scale > 1.0001 } ?? false }
        let f = frames(s, st.p, unit: u); return f.indices.contains(i) && placement(ph, f[i]).scale > 1.0001
    }
    var body: some View { if soft { Label("\(i == 4 ? "Bigger than" : "Zoomed past") full resolution, so this will look soft", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
}
/// Finds the lean from straight lines in the photo, and turns it level.
struct LevelRow: View {
    @Environment(Store.self) var st
    let slide: UUID, cell: Int, photo: UUID
    var body: some View {
        HStack(spacing: 8) { Button("Auto level") { st.level(slide, cell) }.disabled(st.levelling != nil).help("Turns the photo so that its upright and level lines are straight")
            if st.levelling == photo { ProgressView().controlSize(.small) } }
        if let n = st.levelNote, n.id == photo { Text(n.text).font(.callout).foregroundStyle(.secondary) }
    }
}
struct CutPanel: View {
    @Environment(Store.self) var st
    @Binding var s: Slide
    var body: some View {
        Section("Subject") {
            if let ph = s.photo(4) {
                let c = st.cuts[Store.cutKey(ph, s)]
                Knob(title: "Size", v: Binding(get: { (s.photo(4) ?? ph).zoom * 100 }, set: { let z = $0 / 100; s.edit(4) { $0.zoom = z } }), range: 20...400, unit: "%", normal: 100, watch: { _ = $0.p })
                SoftNote(id: s.id, i: 4)
                Knob(title: "Rotate", v: Binding(get: { (s.photo(4) ?? ph).turn }, set: { let z = $0; s.edit(4) { $0.turn = z } }), range: -15...15, unit: "°", step: 0.1, normal: 0, watch: { _ = $0.p })
                if let n = c?.count, n > 1 || s.whom > 0 { Picker("Cut out", selection: $s.whom) { Text("Everything found").tag(0); ForEach(1...max(n, s.whom), id: \.self) { Text("Subject \($0) only").tag($0) } } }
                if c?.own != true { Knob(title: "Trim edge", v: $s.trimStep, range: 0...12, unit: "", normal: 2); Knob(title: "Soften edge", v: $s.softStep, range: 0...12, unit: "", normal: 0) }
                Button("Fix mask by hand…") { st.paint(s.id, 4) }
                Toggle("Can overlap the border", isOn: $s.overlap)
                HStack { Button("Reset position") { s.edit(4) { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }
                    Button("Replace…") { if let q = st.choose(many: false)?.first { st.replace(s.id, 4, q) } } }
            } else { Button("Choose photo…") { if let q = st.choose(many: false)?.first { st.replace(s.id, 4, q) } } }
        }
    }
}
struct Inspector: View {
    @Environment(Store.self) var st
    var body: some View {
        Form {
            Section("Border, all slides") {
                Knob(title: st.panel.linked ? "Width" : "Left and right", v: st.of(\.side), range: 0...200, normal: 24)
                if !st.panel.linked { Knob(title: "Top and bottom", v: st.of(\.top), range: 0...400, normal: 24); Knob(title: "Between stacked photos", v: st.of(\.gap), range: 0...200, normal: 24) }
                if let i = st.panel.slides.firstIndex(where: { $0.id == st.sel }), let r = st.panel.slides[i].rim {
                    Label("This slide uses its own border: \(Int(r.rounded())) px", systemImage: "square.dashed").font(.callout).foregroundStyle(.tint) }
                Toggle("Same width everywhere", isOn: Binding(get: { st.panel.linked }, set: { on in if !on { st.p.top = st.p.side; st.p.gap = st.p.side }; st.p.linked = on }))
                ColorPicker("Colour", selection: Binding(get: { Color(.sRGB, red: st.panel.color[0], green: st.panel.color[1], blue: st.panel.color[2]) },
                    set: { if let c = NSColor($0).usingColorSpace(.sRGB) { st.p.color = [c.redComponent, c.greenComponent, c.blueComponent].map { min(1, max(0, $0)) } } }), supportsOpacity: false)
            }
            if let i = st.panel.slides.firstIndex(where: { $0.id == st.sel }) {
                let one = st.slide(st.panel.slides[i])
                Section("This slide") {
                    Picker("Layout", selection: Binding(get: { one.wrappedValue.layout }, set: { if let k = st.index(one.wrappedValue.id) { st.setLayout(k, $0) } })) { ForEach(Layout.allCases, id: \.self) { Text($0.title).tag($0) } }
                    if one.wrappedValue.layout == .cutout { Toggle("Subject on top", isOn: Binding(get: { one.wrappedValue.subject }, set: { st.step(); one.wrappedValue.subject = $0 })).help("Cuts a person or subject out of another photo and lays them over the grid") }
                    if one.wrappedValue.canResize {
                        Toggle("Show whole photo, no crop", isOn: Binding(get: { one.wrappedValue.uncropped }, set: { st.step(); one.wrappedValue.uncropped = $0 }))
                        Knob(title: "Photo size", v: Binding(get: { one.wrappedValue.frameSize * 100 }, set: { one.wrappedValue.frameSize = $0 / 100 }), range: 0...100, unit: "%", normal: one.wrappedValue.layout == .single && one.wrappedValue.photo(0)?.fits == true ? 0 : 100)
                            .help("0% shows the whole photo and 100% fills the slide. In between, the frame grows and the photo's sides are cropped. Zoom changes what is inside the frame.")
                    }
                    Knob(title: "Border width", v: Binding(get: { one.wrappedValue.rim ?? st.now.side }, set: { if one.wrappedValue.rim != nil || $0 != st.now.side || !st.now.linked { one.wrappedValue.rim = $0 } }), range: 0...200, normal: st.panel.side,
                         own: one.wrappedValue.rim != nil, follow: { one.wrappedValue.rim = nil })
                    if one.wrappedValue.layout == .stack {
                        Knob(title: "Gap between photos", v: Binding(get: { one.wrappedValue.seam ?? st.now.bg }, set: { if one.wrappedValue.seam != nil || $0 != st.now.bg { one.wrappedValue.seam = $0 } }), range: 0...200, normal: st.panel.bg,
                             own: one.wrappedValue.seam != nil, follow: { one.wrappedValue.seam = nil }) }
                    if one.wrappedValue.layout == .cutout { Knob(title: "Gap between photos", v: one.gap, range: 0...200, normal: 0) }
                    if one.wrappedValue.layout.boxed {
                        let r = frames(one.wrappedValue, st.panel, unit: 1)[0]
                        Knob(title: "Box width", v: one.bw, range: 100...max(101, r.width), normal: 480)
                        Knob(title: "Box height", v: one.bh, range: 100...max(101, r.height), normal: 480)
                        Knob(title: "Gap between halves", v: one.gap, range: 0...200, normal: st.panel.bg)
                        Button("Make box square") { one.wrappedValue.bh = min(one.wrappedValue.bw, r.height); one.wrappedValue.bw = one.wrappedValue.bh }
                    }
                    if one.wrappedValue.layout.over > 0 {
                        let s = one.wrappedValue, n = Double(s.layout.over), r = frames(s, st.panel, unit: 1)[0], b = overBox(s, r, unit: 1), d = s.layout.box
                        let tall = max(101, ((r.height - (n - 1) * b.gap) / n).rounded(.down)), wide = max(101, r.width), apart = max(1, min(200, ((r.height - n * 60) / (n - 1)).rounded(.down)))
                        Knob(title: "Box width", v: Binding(get: { min(s.bw, wide) }, set: { one.wrappedValue.bw = $0 }), range: 100...wide, normal: min(d.w, wide))
                        Knob(title: "Box height", v: Binding(get: { min(s.bh, tall) }, set: { one.wrappedValue.bh = $0 }), range: 60...tall, normal: min(d.h, tall))
                        Knob(title: "Gap between boxes", v: Binding(get: { min(s.gap, apart) }, set: { one.wrappedValue.gap = $0 }), range: 0...apart, normal: min(d.gap, apart))
                        Toggle("Background subject in front of boxes", isOn: one.subjectOver)
                        Button(n == 2 ? "Swap the boxes" : "Swap top and middle boxes") { one.wrappedValue.photos.swapAt(1, 2) }
                        if n == 3 { Button("Swap middle and bottom boxes") { one.wrappedValue.photos.swapAt(2, 3) } }
                    }
                    if [.stack, .swap, .boxes].contains(one.wrappedValue.layout) { Button("Swap top and bottom") { one.wrappedValue.photos.swapAt(0, 1); if one.wrappedValue.photos.count > 2 { one.wrappedValue.photos.swapAt(2, 3) } } }
                }
                WordsPanel(s: one)
                if one.wrappedValue.subject { CutPanel(s: one) }
                ForEach(0..<min(4, one.wrappedValue.photos.count), id: \.self) { c in
                    if let ph = one.wrappedValue.photo(c) {
                        Section((one.wrappedValue.layout.over > 0 ? ["Background: ", "Top box: ", one.wrappedValue.layout == .over2 ? "Bottom box: " : "Middle box: ", "Bottom box: "][c] : one.wrappedValue.layout.boxed ? ["Top: ", "Bottom: ", "Top box: ", "Bottom box: "][c] : one.wrappedValue.layout == .cutout ? ["Top left: ", "Top right: ", "Bottom left: ", "Bottom right: "][c] : "") + ph.name) {
                            Knob(title: "Zoom", v: Binding(get: { (one.wrappedValue.photo(c) ?? ph).zoom * 100 }, set: { let z = $0 / 100; one.wrappedValue.edit(c) { $0.zoom = max(1, z) } }), range: 100...600, unit: "%", normal: 100, watch: { _ = $0.p })
                            SoftNote(id: one.wrappedValue.id, i: c)
                            Knob(title: "Rotate", v: Binding(get: { (one.wrappedValue.photo(c) ?? ph).turn }, set: { let z = $0; one.wrappedValue.edit(c) { $0.turn = z } }), range: -15...15, unit: "°", step: 0.1, normal: 0, watch: { _ = $0.p },
                                 during: { st.turning = $0 ? .init(slide: one.wrappedValue.id, cell: c) : nil })
                            LevelRow(slide: one.wrappedValue.id, cell: c, photo: ph.id)
                            HStack { Button("Centre and reset") { one.wrappedValue.edit(c) { $0.zoom = 1; $0.cx = 0; $0.cy = 0 } }
                                Button("Replace…") { if let u = st.choose(many: false)?.first { st.replace(one.wrappedValue.id, c, u) } } }
                        }
                    }
                }
            }
            Section("Slide shape") {
                Picker("Shape", selection: st.of(\.ratioH)) { ForEach(shapes, id: \.0) { Text($0.1).tag($0.0) } }
            }
        }.formStyle(.grouped)
    }
}
struct Main: View {
    @Environment(Store.self) var st
    var body: some View {
        @Bindable var st = st
        HStack(spacing: 0) {
            SlideList().frame(width: 200)
            Divider()
            Stage()
            Divider()
            Inspector().frame(width: 300)
        }
        .dropDestination(for: URL.self) { u, _ in st.add(u, as: nil); return true }
        .toolbar {
            ToolbarItemGroup {
                Busy(); AddMenu(); UndoButton(); RedoButton(); NewButton(); WideButton(); ExportButton()
            }
        }
        .sheet(isPresented: $st.exporting) { ExportSheet() }
        .sheet(item: $st.painting, onDismiss: { st.donePainting() }) { MaskEditor(t: $0).environment(st) }
        .confirmationDialog("Clear all slides?", isPresented: $st.asking) { Button("Clear slides", role: .destructive) { st.newPost() } } message: { Text("Your original photos and past exports aren't touched. You can undo this until you quit.") }
        .alert("Photo Borders", isPresented: Binding(get: { st.message != nil }, set: { if !$0 { st.message = nil; st.seen() } })) { Button("OK") {} } message: { Text(st.message ?? "") }
        .frame(minWidth: 980, minHeight: 640)
    }
}
struct SlideList: View {
    @Environment(Store.self) var st
    var body: some View {
        @Bindable var st = st
            VStack(spacing: 0) {
                List(selection: Binding(get: { st.picked }, set: { st.select($0, all: NSApp.currentEvent.map { $0.type == .keyDown && $0.modifierFlags.contains(.command) } ?? false) })) {
                    ForEach(st.p.slides) { s in
                        SlideView(slide: s, live: false).allowsHitTesting(false).frame(height: 118).padding(.vertical, 4)
                            .overlay(alignment: .topTrailing) { if s.rim != nil { Image(systemName: "square.dashed").imageScale(.small).fontWeight(.semibold).foregroundStyle(.tint).padding(3).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4)).padding(.top, 4).help("Has its own border").accessibilityLabel("Has its own border") } }
                            .tag(s.id)
                    }.onMove { st.p.slides.move(fromOffsets: $0, toOffset: $1) }
                }.onDeleteCommand { st.remove(st.picked) }
                .contextMenu(forSelectionType: UUID.self) { ids in if !ids.isEmpty { Button(ids.count > 1 ? "Delete \(ids.count) slides" : "Delete slide") { st.remove(ids) } } }
                if st.picked.count > 1 {
                    HStack { Text("\(st.picked.count) selected"); Spacer(); Button("Delete") { st.remove(st.picked) }.help("Delete the selected slides. Undo brings them back.") }.font(.callout).padding(.horizontal, 12).padding(.top, 8)
                }
                Text(st.outputs > 20 ? "\(st.outputs) slides. Instagram allows 20." : "\(st.outputs) of 20 slides").font(.callout)
                    .foregroundStyle(st.outputs > 20 ? .red : .secondary).padding(8)
            }
    }
}
struct Stage: View {
    @Environment(Store.self) var st
    var body: some View {
            Group {
                if let i = st.index(st.sel) {
                    VStack(spacing: 10) { SlideView(slide: st.trying(st.p.slides[i]), live: true).id(st.p.slides[i].id)
                        Text("Drag to move. Scroll or pinch to zoom. Double-click a photo to reset it.").font(.callout).foregroundStyle(.secondary) }.padding(20)
                } else {
                    Text("Pick a slide on the left").font(.title3).foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color(nsColor: .underPageBackgroundColor))
    }
}
// Small parts of the toolbar, so that a change redraws only what shows it
struct Busy: View {
    @Environment(Store.self) var st
    var body: some View {
        if let b = st.busy { ProgressView().controlSize(.small); Text(b) }
    }
}
struct AddMenu: View {
    @Environment(Store.self) var st
    var body: some View {
        Menu("Add photos") { Button("One per slide…") { st.pick(nil) }; Divider()
            Button("Stacked in twos…") { st.pick(.stack) }; Button("Swapped centres, in twos…") { st.pick(.swap) }; Button("Boxes, in fours…") { st.pick(.boxes) }; Button("Two boxes on a photo…") { st.pickOver(.over2) }; Button("Three boxes on a photo…") { st.pickOver(.over3) }; Button("2x2 grid, in fours…") { st.pick(.cutout) }; Button("Each across two slides…") { st.pick(.swipe) } }
    }
}
struct UndoButton: View {
    @Environment(Store.self) var st
    var body: some View {
        Button { st.undo() } label: { Label("Undo", systemImage: "arrow.uturn.backward") }.disabled(!st.canUndo).help("Undo (Command-Z)")
    }
}
struct RedoButton: View {
    @Environment(Store.self) var st
    var body: some View {
        Button { st.redo() } label: { Label("Redo", systemImage: "arrow.uturn.forward") }.disabled(!st.canRedo).help("Redo (Shift-Command-Z)")
    }
}
struct NewButton: View {
    @Environment(Store.self) var st
    var body: some View {
        Button("New post") { st.asking = true }.disabled(st.isBlank && st.p.slides[0].texts.isEmpty)
    }
}
struct ExportButton: View {
    @Environment(Store.self) var st
    var body: some View {
        Button("Export") { st.openExport() }.disabled(st.isBlank || st.busy != nil || st.painting != nil).keyboardShortcut("e")
    }
}
/// Connects macOS's own Undo and Redo menu items to the post. They ask the window what is possible when the menu opens or a shortcut is pressed, and grey themselves to match.
/// SwiftUI creates the window, so these three methods are replaced here rather than in a window class of our own. While something is typed in a field, the field's own undo is used.
enum UndoItems {
    private static var store: Store?
    private static func post(_ w: NSWindow) -> Store? {
        guard !(w is NSPanel), (w.sheetParent ?? w).identifier?.rawValue.hasPrefix("main") ?? false, !((w.firstResponder as? NSTextView)?.isFieldEditor ?? false) else { return nil }
        return store
    }
    static func connect(_ st: Store) {
        let first = store == nil; store = st; guard first else { return }
        let undo = Selector(("undo:")), redo = Selector(("redo:"))
        for (sel, back) in [(undo, true), (redo, false)] {
            guard let m = class_getInstanceMethod(NSWindow.self, sel) else { continue }
            typealias F = @convention(c) (NSWindow, Selector, Any?) -> Void
            let old = unsafeBitCast(method_getImplementation(m), to: F.self)
            let new: @convention(block) (NSWindow, Any?) -> Void = { w, s in
                guard let st = post(w) else { old(w, sel, s); return }
                if back { st.undo() } else { st.redo() }
            }
            method_setImplementation(m, imp_implementationWithBlock(new))
        }
        let sel = #selector(NSMenuItemValidation.validateMenuItem(_:)); guard let m = class_getInstanceMethod(NSWindow.self, sel) else { return }
        typealias V = @convention(c) (NSWindow, Selector, NSMenuItem) -> Bool
        let old = unsafeBitCast(method_getImplementation(m), to: V.self)
        let new: @convention(block) (NSWindow, NSMenuItem) -> Bool = { w, i in
            guard i.action == undo || i.action == redo, let st = post(w) else { return old(w, sel, i) }
            i.title = i.action == undo ? "Undo" : "Redo"; return st.can(back: i.action == undo)      // a field may have left "Undo Typing"
        }
        method_setImplementation(m, imp_implementationWithBlock(new))
    }
}
final class Delegate: NSObject, NSApplicationDelegate {
    var st: Store? { didSet { if let st { UndoItems.connect(st) } } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply {
        guard let st, st.working else { return .terminateNow }      // finish writing the pictures first
        st.quitWhenDone { s.reply(toApplicationShouldTerminate: true) }; return .terminateLater
    }
    func applicationDidBecomeActive(_ n: Notification) { st?.checkFiles() }
    func applicationWillTerminate(_ n: Notification) { Wide.one.leave(); st?.save() }        // so the window opens at its own size next time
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
    static let store = Store(open: snap.map { URL(fileURLWithPath: $0[0]) })      // not watched here: every change would rebuild the window and the menus
    var st: Store { Self.store }
    var body: some Scene { Window("Photo Borders", id: "main") { Main().environment(st).onAppear { d.st = st } }.defaultSize(width: 1280, height: 820) }
}
@main enum Entry {
    static func main() throws {
        let a = CommandLine.arguments
        if let k = a.firstIndex(of: "--render") {   // --render project.json folder
            var p = try JSONDecoder().decode(Project.self, from: Data(contentsOf: URL(fileURLWithPath: a[k + 1])))
            for ph in p.slides.flatMap({ $0.photos.compactMap { $0 } }) { if let new = renamed(ph) { p.move(ph.path, to: new) } }
            for u in try exportAll(p, to: URL(fileURLWithPath: a[k + 2])) { print(u.path) }
        } else if let k = a.firstIndex(of: "--arrange") {   // --arrange project.json photos...
            var p = Project(); p.slides = arrange(a[(k + 2)...].compactMap { loadPhoto(URL(fileURLWithPath: $0)) }, as: nil)
            try JSONEncoder().encode(p).write(to: URL(fileURLWithPath: a[k + 1]))
        } else { BordersApp.main() }
    }
}
