import SwiftUI
import AppKit
import CryptoKit

/// A made-up trackpad pinch over the middle of a window. macOS has no public way to make one, so it is filled in by field number.
func pinch(_ w: NSWindow, _ amount: Double) -> NSEvent? {
    guard let c = CGEvent(source: nil), let kind = CGEventType(rawValue: 29) else { return nil }
    c.type = kind; c.location = CGPoint(x: w.frame.midX, y: NSScreen.screens[0].frame.height - w.frame.midY)
    for (f, v) in [(110, 8), (132, 2), (51, w.windowNumber), (91, w.windowNumber), (92, w.windowNumber)] { c.setIntegerValueField(CGEventField(rawValue: UInt32(f))!, value: Int64(v)) }
    c.setDoubleValueField(CGEventField(rawValue: 113)!, value: amount); return NSEvent(cgEvent: c)
}

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    print(ok ? "ok    \(name)" : "FAIL  \(name)  \(detail())"); if !ok { failures += 1 }
}
func pixels(_ i: CGImage) -> [UInt8] {
    var b = [UInt8](repeating: 0, count: i.width * i.height * 4)
    CGContext(data: &b, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        .draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height)); return b
}
func furthest(_ a: [UInt8], _ b: [UInt8]) -> Int { a.count == b.count ? zip(a, b).reduce(0) { max($0, abs(Int($1.0) - Int($1.1))) } : 999 }

@main enum Tests {
    static let dir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PB_TESTS"]!)
    static func picture(_ name: String, _ w: Int, _ h: Int, _ colour: (Int, Int) -> (UInt8, UInt8, UInt8)) -> Photo {
        var b = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let c = colour(x, y), k = (y * w + x) * 4; b[k] = c.0; b[k + 1] = c.1; b[k + 2] = c.2 } }
        let c = CGContext(data: &b, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let u = dir.appendingPathComponent(name + ".png"); try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: u)
        return loadPhoto(u)!
    }
    static let flat: [[UInt8]] = [[255, 0, 0], [0, 0, 255], [0, 255, 0], [0, 0, 0]]
    static let solidPhotos = flat.enumerated().map { i, c in picture("solid\(i)", i % 2 == 0 ? 1500 : 1000, i % 2 == 0 ? 1000 : 1500) { _, _ in (c[0], c[1], c[2]) } }
    // dark, busy detail: this is where a trace of the border colour used to show
    static let busy = picture("busy", 3000, 2000) { x, y in let v = UInt8((x &* 7919 ^ y &* 104729) & 31); return (v, UInt8(x * 40 / 3000), UInt8(y * 40 / 2000)) }
    static func fresh(_ p: Photo) -> Photo { Photo(path: p.path, w: p.w, h: p.h) }
    static func slide(_ l: Layout) -> Slide {
        let a = solidPhotos.map(fresh)
        return Slide(layout: l, photos: l == .swap ? swapCells(a[0], a[1]) : l == .cutout ? a + [fresh(a[0])] : Array(a.prefix(l.holds)))
    }

    static func main() throws {
        if ProcessInfo.processInfo.environment["PB_ONLY"] != "window" { borders(); try ownBorder(); try rendering(); try turning(); try text(); saving(); try renaming(); posts(); undoing(); selecting(); airdropPlace(); try sizes(); try grid(); try brush(); try exporting(); try found() }
        WindowTest.main()       // ends by calling finish()
    }
    static func finish() -> Never { print(failures == 0 ? "All tests passed" : "\(failures) FAILED"); exit(failures == 0 ? 0 : 1) }

    static func borders() {
        var n = 0, uneven = 0, small = 0, boxes = 0
        for l in Layout.allCases { for h in shapes.map(\.0) { for linked in [true, false] { for side in stride(from: 0.0, through: 200, by: 25) { for gap in [0.0, 11, 70, 200] { for u in [1.0, 2, 3] {
            var p = Project(); p.ratioH = h; p.linked = linked; p.side = side; p.top = side * 2; p.gap = gap
            var s = slide(l); s.gap = gap
            let c = canvasSize(s, p, unit: u), f = frames(s, p, unit: u), all = f.reduce(CGRect.null) { $0.union($1) }; n += 1
            if all.minX != c.width - all.maxX || all.minY != c.height - all.maxY || (linked && all.minX != all.minY) { uneven += 1 }
            if f.prefix(l.boxed ? 2 : f.count).contains(where: { $0.size.height < 55 * u || $0.size.width < 55 * u }) { small += 1 }
            if l.over > 0 { let b = Array(f.dropFirst()), g = zip(b, b.dropFirst()).map { $1.minY - $0.maxY }
                if b.contains(where: { $0.size != b[0].size || !f[0].contains($0) }) || g.contains(where: { $0 != g[0] || $0 < 0 }) { boxes += 1 } }
        } } } } } }
        for l in Layout.allCases { for h in shapes.map(\.0) { for linked in [true, false] { for rim in [nil, 0, 7, 33, 200] as [Double?] { for seam in [nil, 0, 50, 200] as [Double?] { for u in [1.0, 2, 3] { for shared in [0.0, 24, 200] {
            var p = Project(); p.ratioH = h; p.linked = linked; p.side = shared; p.top = shared * 2; p.gap = shared
            var s = slide(l); s.gap = 40; s.rim = rim; s.seam = seam
            let c = canvasSize(s, p, unit: u), f = frames(s, p, unit: u), all = f.reduce(CGRect.null) { $0.union($1) }; n += 1
            if all.minX != c.width - all.maxX || all.minY != c.height - all.maxY || (linked || rim != nil) && all.minX != all.minY { uneven += 1 }
            if f.prefix(l.boxed ? 2 : f.count).contains(where: { $0.size.height < 55 * u || $0.size.width < 55 * u }) { small += 1 }
        } } } } } } }
        check("borders are even in \(n) combinations", uneven == 0, "\(uneven) uneven")
        check("photos never vanish behind thick borders", small == 0, "\(small) too small")
        check("boxes on a photo are equal and evenly spaced", boxes == 0, "\(boxes) wrong")
    }

    static func ownBorder() throws {
        for l in Layout.allCases {
            var a = Project(), b = Project(); a.side = 24; b.side = 90; b.linked = false; b.top = 10; b.gap = 24
            var s = slide(l); s.gap = 24; let plain = frames(s, a, unit: 1); s.rim = 24
            check("\(l): an own border is exact, and the shared one no longer changes it", frames(s, a, unit: 1) == plain && frames(s, b, unit: 1) == plain)
            s.rim = 0; let f = frames(s, a, unit: 1).reduce(CGRect.null) { $0.union($1) }
            check("\(l): an own border of 0 fills the slide", f == CGRect(origin: .zero, size: canvasSize(s, a, unit: 1)))
        }
        var s = slide(.stack), p = Project(); s.rim = 0; var f = frames(s, p, unit: 1)
        check("stacked photos keep their gap without a border", f[1].minY - f[0].maxY == 24)
        s.seam = 60; p.side = 5; f = frames(s, p, unit: 1); check("and can have their own gap", f[1].minY - f[0].maxY == 60 && f[0].minY == 0)
        p = Project(); p.color = [1, 0, 1]; var one = Slide(layout: .single, photos: [solidPhotos[0]]); one.rim = 0
        let q = pixels(try render(one, p)[0]); check("no border colour is left in an export without a border", !stride(from: 0, to: q.count, by: 4).contains { q[$0] != flat[0][0] || q[$0 + 1] != flat[0][1] || q[$0 + 2] != flat[0][2] })
        let old = String(decoding: try JSONEncoder().encode(Slide(layout: .stack, photos: [nil, nil])), as: UTF8.self)
        check("slides that follow the post save nothing extra", !old.contains("rim") && !old.contains("seam"))
        var post = Project(); post.slides = [s]; check("own borders are saved", try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(post)) == post)
    }

    static func rendering() throws {
        for l in Layout.allCases where l != .cutout {
            var wrong = 0, size = true
            for (w, h, b) in [(1080, 1440, 24.0), (1080, 1350, 37), (2160, 1440, 25), (1080, 1080, 0)] {
                var p = Project(); p.outW = w; p.ratioH = h; p.side = b; var s = slide(l); s.gap = 11
                for i in s.photos.indices { s.photos[i]!.zoom = 1 + Double(i) * 0.7; s.photos[i]!.cx = 0.6; s.photos[i]!.cy = -1 }
                let u = Double(w) / 1080, f = frames(s, p, unit: u), out = try render(s, p)
                let paint = s.photos.map { ph in flat[solidPhotos.firstIndex { $0.path == ph!.path }!] }
                if out.count != l.outputs { size = false }
                for (n, im) in out.enumerated() {
                    if im.width != w || im.height != h * w / 1080 { size = false; continue }
                    let q = pixels(im)
                    for y in 0..<im.height { for x in 0..<im.width {
                        let at = CGPoint(x: Double(x + n * w) + 0.5, y: Double(y) + 0.5), e = f.lastIndex { $0.contains(at) }.map { paint[$0] } ?? [255, 255, 255], k = (y * im.width + x) * 4
                        if q[k] != e[0] || q[k + 1] != e[1] || q[k + 2] != e[2] || q[k + 3] != 255 { wrong += 1 }
                    } }
                }
            }
            check("\(l): every pixel is right", wrong == 0 && size, "\(wrong) wrong pixels, sizes right: \(size)")
        }
        var p = Project(); p.side = 0
        let s = Slide(layout: .single, photos: [busy])
        p.color = [1, 0, 1]; let a = pixels(try render(s, p)[0]); p.color = [0, 1, 0]; let b = pixels(try render(s, p)[0])
        check("border colour never tints a photo", furthest(a, b) == 0, "off by \(furthest(a, b))")
        // a swipe pair is one picture cut in two: a smooth ramp must carry on across the join
        let ramp = picture("ramp", 3000, 2000) { x, _ in let v = UInt8(x * 255 / 3000); return (v, v, v) }, pair = try render(Slide(layout: .swipe, photos: [ramp]), p).map(pixels)
        let jump = abs(Int(pair[0][(700 * 1080 + 1079) * 4]) - Int(pair[1][700 * 1080 * 4]))
        check("swipe halves join without a step", jump <= 1, "step of \(jump)")
    }

    static func turning() throws {
        for l in Layout.allCases where l != .cutout {
            var wrong = 0
            for (t, z) in [(3.3, 1.0), (-15, 1), (7, 2.4)] { var p = Project(); p.side = 25; var s = slide(l); s.gap = 11
                for i in s.photos.indices { s.photos[i]!.turn = t; s.photos[i]!.zoom = z; s.photos[i]!.cx = 1; s.photos[i]!.cy = -1 }     // pushed right into a corner
                let f = frames(s, p, unit: 1), paint = s.photos.map { ph in flat[solidPhotos.firstIndex { $0.path == ph!.path }!] }
                for (n, im) in try render(s, p).enumerated() { let q = pixels(im)
                    for y in 0..<im.height { for x in 0..<im.width { let at = CGPoint(x: Double(x + n * 1080) + 0.5, y: Double(y) + 0.5), e = f.lastIndex { $0.contains(at) }.map { paint[$0] } ?? [255, 255, 255], k = (y * im.width + x) * 4
                        if q[k] != e[0] || q[k + 1] != e[1] || q[k + 2] != e[2] { wrong += 1 } } } } }
            check("\(l): rotated photos fill their space and leave the border alone", wrong == 0, "\(wrong) wrong pixels")
        }
        var p = Project(); p.side = 0; p.outW = 1080
        func shot(_ ph: Photo) throws -> [UInt8] { pixels(try render(Slide(layout: .single, photos: [ph]), p)[0]) }
        // one white dot must land where the window shows it
        let dot = picture("dot", 1080, 1440) { x, y in hypot(Double(x) - 799.5, Double(y) - 399.5) < 12 ? (255, 255, 255) : (0, 0, 0) }
        var off = 0.0
        for (t, z, cx, cy) in [(10.0, 1.0, 0.0, 0.0), (-6, 1.6, 0.5, -0.8), (15, 1.5, 0.6, -0.4)] { var ph = fresh(dot); ph.turn = t; ph.zoom = z; ph.cx = cx; ph.cy = cy
            let f = CGRect(x: 0, y: 0, width: 1080, height: 1440), (k, r) = placement(ph, f), a = t * .pi / 180, dx = r.minX + 800 * k - 540, dy = r.minY + 400 * k - 720
            let want = CGPoint(x: 540 + dx * cos(a) - dy * sin(a), y: 720 + dx * sin(a) + dy * cos(a)), q = try shot(ph); var m = 0.0, mx = 0.0, my = 0.0
            for y in 0..<1440 { for x in 0..<1080 { let v = Double(q[(y * 1080 + x) * 4]); if v > 40 { m += v; mx += v * (Double(x) + 0.5); my += v * (Double(y) + 0.5) } } }
            off = max(off, m == 0 ? 999 : hypot(mx / m - want.x, my / m - want.y)) }
        check("a rotated photo lands exactly where the window shows it", off < 0.3, "off by \(off) px")
        // the same resize as an unturned photo: an extremely small turn must look the same
        var tiny = fresh(busy); let plain = try shot(tiny); tiny.turn = 0.00001; let near = furthest(plain, try shot(tiny))
        check("rotating resizes as finely as not rotating", near <= 2, "off by \(near)")
        p.color = [1, 0, 1]; tiny.turn = 4; let a = try shot(tiny); p.color = [0, 1, 0]; check("border colour never tints a rotated photo", furthest(a, try shot(tiny)) == 0)
        // words behind a painted mask, on a turned photo
        var ph = fresh(solidPhotos[1]), w = Words(); w.text = "HHHH"; w.size = 300; w.y = 0; w.font = "Helvetica-Bold"; ph.turn = 8; ph.fixes = [Stroke(add: true, r: 0.6, pts: [0.5, 0.5])]
        check("a rotated mask covers the words behind it", furthest(pixels(try render(Slide(layout: .single, photos: [ph], words: [w]), Project())[0]), pixels(try render(Slide(layout: .single, photos: [ph]), Project())[0])) == 0)
        let s = Slide(layout: .single, photos: [ph]); check("the rotation is saved, and unrotated photos save nothing extra", try JSONDecoder().decode(Slide.self, from: JSONEncoder().encode(s)) == s && !String(decoding: JSONEncoder().encode(fresh(dot)), as: UTF8.self).contains("tilt"))
        // Auto level: walls and windows leaning by a known amount
        for t in [-5.0, 1.4, 6] { let a = t * .pi / 180
            let u = picture("lean\(t)", 1500, 1000) { x, y in var n = 0      // smooth edges, as in a photo
                for i in 0..<16 { let X = Double(x) - 750 + Double(i % 4) / 4, Y = Double(y) - 500 + Double(i / 4) / 4, u = X * cos(a) + Y * sin(a), v = Y * cos(a) - X * sin(a)
                    if abs(u) < 500 && abs(v) < 330 && (u + 500).truncatingRemainder(dividingBy: 125) > 50 && (v + 330).truncatingRemainder(dividingBy: 165) > 50 { n += 1 } }
                let g = UInt8(190 - n * 9); return (g, g, g) }
            let got = try levelAngle(u.url); check("Auto level straightens a building leaning \(t)°", got.map { abs($0 + t) <= 0.2 } ?? false, "\(String(describing: got))") }
        check("Auto level doesn't guess without straight lines", try levelAngle(picture("dots", 1200, 900) { x, y in let i = (x / 60 + y / 60 * 7) % 5; return hypot(Double(x % 60) - 30, Double(y % 60) - 30) < 12 + Double(i) ? (20, 20, 20) : (200, 200, 200) }.url) == nil)
    }

    static func text() throws {
        var bad = 0, off = 0.0, n = 0
        for font in ["Helvetica-Bold", "Georgia-Bold"] { for al in 0...2 { for (words, space) in [("HHH\nHHHHHH", 0.0), ("HHH\nHHHHHH", 20), ("HH\nHHHH\nH", 0)] {
            var w = Words(); w.text = words; w.font = font; w.size = 110; w.align = al; w.spacing = space; w.behind = false
            let i = wordsImage(w, unit: 1)!, o = inkOffset(i); w.x = -o.x / 540; w.y = -o.y / 720
            var p = Project(); p.side = 0; let im = try render(Slide(layout: .single, photos: [solidPhotos[3]], words: [w]), p)[0], q = pixels(im)
            var rows: [(Int, Int, Int, Int)] = [], open = false
            for y in 0..<im.height {
                let xs = (0..<im.width).filter { q[(y * im.width + $0) * 4] > 127 }
                guard let a = xs.first, let b = xs.last else { open = false; continue }
                if open { let r = rows.removeLast(); rows.append((min(r.0, a), max(r.1, b), r.2, y)) } else { rows.append((a, b, y, y)); open = true }
            }
            n += 1
            guard rows.count == words.components(separatedBy: "\n").count else { bad += 1; continue }
            let edge = rows.map { al == 0 ? Double($0.0) : al == 2 ? Double($0.1) : Double($0.0 + $0.1) / 2 }
            if edge.max()! - edge.min()! > 1.01 { bad += 1 }
            off = max(off, abs(Double(rows.map(\.0).min()! + rows.map(\.1).max()! + 1) / 2 - 540), abs(Double(rows[0].2 + rows.last!.3 + 1) / 2 - 720))
        } } }
        check("lines of text line up in \(n) combinations", bad == 0, "\(bad) wrong")
        check("centred text is centred", off <= 1, "off by \(off) px")
        var rowsAt: [Double: [Int]] = [:]
        for gap in [0.0, -30, 60] { var w = Words(); w.text = "HHH\nHHH\nHHH"; w.font = "Helvetica-Bold"; w.size = 100; w.lineGap = gap
            let i = wordsImage(w, unit: 1)!, q = pixels(i), on = (0..<i.height).map { y in (0..<i.width).contains { q[(y * i.width + $0) * 4 + 3] > 127 } }
            rowsAt[gap] = on.indices.filter { on[$0] && ($0 == 0 || !on[$0 - 1]) } }
        let a = rowsAt[0]!, b = rowsAt[-30]!, c = rowsAt[60]!
        check("line spacing moves lines evenly, and the first stays put", a.count == 3 && b.count == 3 && c.count == 3 && a[0] == b[0] && a[0] == c[0] && abs((c[2] - c[1]) - (c[1] - c[0])) <= 1 && b[1] < a[1] && a[1] < c[1], "\(a) \(b) \(c)")
        check("text snaps near the centre", snapped(0.01, to: [0], ink: 0.02, reach: 0.05) == (-0.02, 0) && snapped(0.3, to: [0], ink: 0, reach: 0.05).line == nil)
        check("swipe pairs also snap to each half", centreLines(slide(.swipe)) == [-0.5, 0, 0.5])
        check("typed numbers are understood", Typing.number("78 px") == 78 && Typing.number("43%") == 43 && Typing.number("12,5") == 12.5 && ["", "abc", "nan", "1 2"].allSatisfy { Typing.number($0) == nil })
        let st = Store(open: dir.appendingPathComponent("none")); var s = slide(.single); s.texts = [Words()]; st.p.slides = [s]; let before = st.p
        st.fontsFor = s.texts[0].id; st.point(at: "Georgia-Bold", s.texts[0].id, true)
        check("a font being pointed at shows but isn't saved", st.trying(st.p.slides[0]).texts[0].font == "Georgia-Bold" && st.p == before)
        st.closeFonts(); check("closing the font list brings the old font back", st.trying(st.p.slides[0]) == st.p.slides[0])
    }

    static func undoing() {
        let st = Store(open: dir.appendingPathComponent("none")), empty = st.p
        check("nothing to undo at the start", !st.canUndo && !st.canRedo)
        st.put(arrange(solidPhotos.map(fresh), as: nil)); let four = st.p
        st.step(); for i in 1...20 { st.p.side = Double(24 + i) }; let wider = st.p        // one drag
        st.setLayout(0, .boxes); let boxes = st.p
        st.remove(st.p.slides[1].id); let fewer = st.p
        st.newPost()
        // undo waits while the mouse button is down, and someone may be using the Mac during the tests
        func all(_ more: () -> Bool, _ f: () -> Void) -> [Project] { var a: [Project] = [], tries = 0
            while more() && tries < 3000 { let b = st.p; f(); if st.p != b { a.append(st.p) } else { tries += 1; usleep(10_000) } }; return a }
        let back = all({ st.canUndo }, st.undo)
        check("undo goes back one step at a time, and brings back a cleared post", back == [fewer, boxes, wider, four, empty], "\(back.count) steps")
        check("a real slide is always selected", st.index(st.sel) != nil)
        let on = all({ st.canRedo }, st.redo)
        check("redo goes forward again", on.count == 5 && Array(on.prefix(4)) == [four, wider, boxes, fewer] && st.isBlank)
        while NSEvent.pressedMouseButtons & 1 != 0 { usleep(10_000) }
        st.undo(); st.step(); st.p.side = 99; check("a new change ends redo", !st.canRedo && st.canUndo)
        st.from = st.p.slides[0].photo(0); st.p.slides[0].photos[0]!.cx = 0.3
        check("dragging a photo doesn't rebuild the controls", st.panel != st.p)
        st.p.color = [0, 0, 1]; check("but a change they show does", st.panel == st.p)
        st.p.slides[0].photos[0]!.cx = 0.4; st.from = nil; check("and they catch up when the drag ends", st.panel == st.p)
        func settle() { for _ in 0..<100 where st.panel != st.p { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) } }
        st.p.slides[0].photos[0]!.zoom = 2.5; let waited = st.panel != st.p; settle(); check("zooming waits too, then the controls catch up", waited && st.panel == st.p)
        st.sliding = true; st.p.slides[0].texts = [Words()]; check("dragging a text slider leaves the other controls alone", st.panel != st.p)
        st.p.side = 77; check("the slide list waits too, while the open slide follows", st.look.side == 77 && st.calm.side != 77)
        let t = st.p.slides[0].texts[0].id; st.scrolled(t); let light = st.sizing == t; for _ in 0..<100 where st.sizing != nil { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        check("text is drawn lightly while it is resized, then sharp again", light && st.sizing == nil)
        st.sliding = false; check("and they catch up when it is let go", st.panel == st.p && st.calm.side == 77)
        st.paint(st.p.slides[0].id, 0); check("while painting, only the painting can be undone", !st.canUndo)
        st.donePainting(); check("afterwards everything can be undone again", st.canUndo)
        for l in [Layout.boxes, .swap] {
            st.newPost(); st.p.side = 31; st.setLayout(0, l); let a = st.p.slides[0].gap; st.newPost(); st.put([slide(l)])
            check("\(l): the gap starts at the border width", a == 31 && st.p.slides[0].gap == 31, "\(a), \(st.p.slides[0].gap)")
        }
    }

    static func airdropPlace() {
        func window() -> NSWindow { let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: [.titled], backing: .buffered, defer: false); w.isReleasedWhenClosed = false; return w }
        let w = window(), page = window(); check("AirDrop opens on the window", Courier.front(w) === w)
        w.beginSheet(page); check("AirDrop opens in front of the export page", Courier.front(w) === page); w.endSheet(page); w.close()
    }

    static func selecting() {
        let st = Store(); st.newPost(); st.put(arrange((0..<8).map { fresh(solidPhotos[$0 % 4]) }, as: nil))
        let id = st.p.slides.map(\.id); func some(_ i: Int...) -> Set<UUID> { Set(i.map { id[$0] }) }
        check("a new post has its first slide open and selected", st.sel == id[0] && st.picked == some(0))
        st.select(some(2)); check("a click selects only that slide", st.sel == id[2] && st.picked == some(2))
        st.select(some(2, 3, 4, 5)); check("Shift-click selects a run and opens the one clicked", st.sel == id[5] && st.picked == some(2, 3, 4, 5))
        st.select(some(2, 3)); check("a shorter run opens its near end", st.sel == id[3] && st.picked == some(2, 3))
        st.select(some(2, 3, 7)); check("Command-click adds one", st.sel == id[7] && st.picked == some(2, 3, 7))
        st.select(some(2, 7)); check("and takes one away without changing the open slide", st.sel == id[7] && st.picked == some(2, 7))
        st.select([]); check("a click on the empty part keeps only the open slide", st.sel == id[7] && st.picked == some(7))
        st.select(Set(id), all: true); check("Select All leaves the open slide open", st.sel == id[7] && st.picked.count == 8)
        st.select(some(1)); st.select(some(1, 4, 6)); let before = st.p.slides
        check("the selected slides export in order", st.chosen.map(\.id) == [id[1], id[4], id[6]])
        st.remove(st.picked); check("deleting removes them all and opens the next one", st.p.slides.map(\.id) == [0, 2, 3, 5, 7].map { id[$0] } && st.sel == id[7] && st.picked == some(7))
        st.undo(); check("one undo brings them all back", st.p.slides == before && st.picked.count == 1 && st.index(st.sel) != nil)
        st.select(some(5)); st.select(some(5, 6)); st.remove(id[0]); check("deleting another slide keeps the selection", st.picked == some(5, 6) && st.sel == id[6])
        st.select(Set(st.p.slides.map(\.id)), all: true); st.remove(st.picked); check("deleting every slide leaves an empty one", st.isBlank && st.picked == [st.p.slides[0].id])
        st.undo(); check("which undo reverses too", st.p.slides.count == 7)
    }

    static func sizes() throws {
        var p = Project(); p.side = 24; let wide = fresh(solidPhotos[0]), tall = Photo(path: solidPhotos[1].path, w: 1000, h: 2000)
        func at(_ v: Double, _ ph: Photo, _ l: Layout = .single, _ u: Double = 1) -> CGRect { var s = Slide(layout: l, photos: [ph, ph]); s.photos = Array(s.photos.prefix(l.holds)); s.frameSize = v; return frames(s, p, unit: u)[0] }
        check("photo size runs from the whole photo to filling the slide", at(0, wide).size == CGSize(width: 1032, height: 688) && at(0.5, wide).size == CGSize(width: 1032, height: 1040) && at(1, wide).size == CGSize(width: 1032, height: 1392), "\(at(0.5, wide))")
        var uneven = 0, last = 0.0, back = 0
        for l in [Layout.single, .stack, .swipe] { for ph in [wide, tall] { for u in [1.0, 2, 3] { last = 0; for v in stride(from: 0.0, through: 1, by: 0.01) {
            var s = Slide(layout: l, photos: Array([ph, ph].prefix(l.holds))); let c = canvasSize(s, p, unit: u); s.frameSize = v; let f = frames(s, p, unit: u), all = f.reduce(CGRect.null) { $0.union($1) }
            if all.minX != c.width - all.maxX || all.minY != c.height - all.maxY || all.minX < 24 * u || f.contains(where: { $0 != $0.integral }) { uneven += 1 }
            if f[0].width * f[0].height < last { back += 1 }; last = f[0].width * f[0].height
        } } } }
        check("borders stay even at every photo size", uneven == 0, "\(uneven)"); check("and the photo only ever grows", back == 0, "\(back)")
        var s = Slide(layout: .single, photos: [wide]); s.photos[0]!.zoom = 2; s.photos[0]!.cx = 0.5; let before = s.photos; s.frameSize = 0.4
        check("changing the size leaves zoom and position alone", s.photos == before && !s.uncropped)
        check("the size is saved", try JSONDecoder().decode(Slide.self, from: JSONEncoder().encode(s)).frameSize == 0.4)
        s.uncropped = true; check("the switch goes to the whole photo", s.whole && s.grow == nil); s.uncropped = false; check("and to filling the slide", !s.whole && s.grow == nil && s.frameSize == 1)
        let plain = Slide(layout: .single, photos: [wide], whole: true); check("older slides look the same and save nothing extra", try plain.uncropped && !String(decoding: JSONEncoder().encode(plain), as: UTF8.self).contains("grow"))
        s.frameSize = 0.5; s.photos = [wide]; let q = pixels(try render(s, p)[0]), f = frames(s, p, unit: 1)[0]; var wrong = 0
        for y in 0..<1440 { for x in 0..<1080 { let e: [UInt8] = f.contains(CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5)) ? flat[0] : [255, 255, 255], k = (y * 1080 + x) * 4; if q[k] != e[0] || q[k + 1] != e[1] || q[k + 2] != e[2] { wrong += 1 } } }
        check("and exports exactly that frame", wrong == 0, "\(wrong)")
    }

    static func grid() throws {
        let four = solidPhotos.map(fresh), st = Store(); st.newPost(); st.p.side = 24
        st.put(arrange(four + [four[0]], as: .cutout)); let s = st.p.slides[0]
        check("a 2x2 grid starts plain, with no borders", st.p.slides.count == 2 && s.photos == four && !s.subject && s.gap == 0 && s.rim == 0 && s.photos.count == 4 && st.p.slides[1].photos.filter { $0 == nil }.count == 3)
        let q = pixels(try render(s, st.p)[0]); var wrong = 0
        for y in 0..<1440 { for x in 0..<1080 { let e = flat[(y < 720 ? 0 : 2) + (x < 540 ? 0 : 1)], k = (y * 1080 + x) * 4; if q[k] != e[0] || q[k + 1] != e[1] || q[k + 2] != e[2] { wrong += 1 } } }
        check("its photos fill the whole slide", wrong == 0, "\(wrong)")
        check("the other slides keep the post's border", frames(slide(.single), st.p, unit: 1)[0].minX == 24 && st.p.side == 24)
        st.p.slides[0].subject = true; check("switching the subject on adds its empty box and leaves the borders", st.p.slides[0].photos == four + [nil] && st.p.slides[0].rim == 0)
        var who = fresh(busy); who.cx = 0.4; who.zoom = 0.7; st.p.slides[0].photos[4] = who
        st.p.slides[0].subject = false; check("switching it off keeps the photo for later", st.p.slides[0].photos == four && st.p.slides[0].parked == who)
        let back = try JSONDecoder().decode(Project.self, from: JSONEncoder().encode(st.p)); check("which is saved too", back == st.p)
        var moved = st.p; moved.move(who.path, to: "/new.png"); check("and followed when it is renamed", moved.slides[0].parked?.path == "/new.png")
        st.p.slides[0].subject = true; check("switching it on again brings the photo back as it was", st.p.slides[0].photos == four + [who] && st.p.slides[0].parked == nil)
        let older = try JSONDecoder().decode(Slide.self, from: JSONEncoder().encode(Slide(layout: .cutout, photos: four + [who], split: 24)))
        check("grids from older posts keep their subject and borders", older.subject && older.gap == 24 && older.rim == nil)
        st.newPost(); st.p.side = 24; st.put([slide(.boxes)]); st.setLayout(0, .cutout); check("changing to a grid starts it plain", st.p.slides[0].rim == 0 && st.p.slides[0].gap == 0 && !st.p.slides[0].subject)
        st.setLayout(0, .stack); check("and changing back follows the post again", st.p.slides[0].rim == nil && st.p.slides[0].photos.count == 2)
        var w = Words(); w.text = "HHHH"; w.size = 300; w.y = 0; w.behind = true; var worded = s; worded.texts = [w]; check("text can go behind the grid's own subjects", !cellsBehindWords(worded, st.p).isEmpty); worded.subject = true; check("but not while there is one on top", cellsBehindWords(worded, st.p).isEmpty)
    }

    static func brush() throws {
        // nothing can be found in a plain colour, so this mask is made only by hand
        var ph = fresh(solidPhotos[1]), w = Words(); w.text = "HHHH"; w.size = 300; w.y = 0; w.font = "Helvetica-Bold"
        var p = Project(); p.side = 0
        let without = pixels(try render(Slide(layout: .single, photos: [ph], words: [w]), p)[0])
        ph.fixes = [Stroke(add: true, r: 0.2, pts: [0, 0.5, 0.5, 0.5])]
        let with = pixels(try render(Slide(layout: .single, photos: [ph], words: [w]), p)[0])
        func white(_ q: [UInt8], _ xs: Range<Int>) -> Int { (500..<940).reduce(0) { n, y in n + xs.filter { q[(y * 1080 + $0) * 4] > 200 }.count } }
        check("painting puts the photo back over the words", white(without, 0..<500) > 5000 && white(with, 0..<500) == 0, "\(white(without, 0..<500)), \(white(with, 0..<500))")
        check("and only where it was painted", white(with, 900..<1080) == white(without, 900..<1080) && white(with, 900..<1080) > 1000)
        ph.fixes!.append(Stroke(add: false, r: 0.3, pts: [0, 0.5, 0.5, 0.5]))
        check("removing takes it away again", furthest(pixels(try render(Slide(layout: .single, photos: [ph], words: [w]), p)[0]), without) == 0)
        let sub = Subject(mask: CIImage(color: .white).cropped(to: CGRect(x: 300, y: 300, width: 200, height: 200)), box: CGRect(x: 300, y: 300, width: 200, height: 200), size: CGSize(width: 1000, height: 1500), count: 1)
        check("a stroke outside the subject is kept", reach(sub, [Stroke(add: true, r: 0.02, pts: [0.8, 0.2])]).contains(CGRect(x: 775, y: 1175, width: 50, height: 50)) && reach(sub, nil) == sub.box)
        // half the subject was found and half painted: Trim and Soften must treat both edges the same
        func row(_ fixes: [Stroke]?, trim: Double, soft: Double) throws -> [Int] {
            let m = try edgeMask(ph.url, sub, trim: trim, soft: soft, fixes: fixes).composited(over: CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: 1000, height: 1500)))
            var b = [UInt8](repeating: 0, count: 4000); ci.render(m, toBitmap: &b, rowBytes: 4000, bounds: CGRect(x: 0, y: 400, width: 1000, height: 1), format: .RGBA8, colorSpace: nil)
            return (0..<1000).map { Int(b[$0 * 4]) }
        }
        func ends(_ v: [Int], _ over: Int) -> (Int, Int) { (v.firstIndex { $0 > over } ?? -1, v.lastIndex { $0 > over } ?? -1) }
        // the found square runs from 300 to 500, and a thick stroke carries it on to 700
        let join = [Stroke(add: true, r: 0.05, pts: [0.5, 1100 / 1500.0, 0.625, 1100 / 1500.0])]
        let plain = ends(try row(join, trim: 0, soft: 0), 127), cut = ends(try row(join, trim: 10, soft: 0), 127)
        check("Trim takes the same from found and painted edges", abs(plain.0 - 300) <= 1 && abs(plain.1 - 700) <= 1 && abs(cut.0 - plain.0 - 10) <= 1 && abs(plain.1 - cut.1 - 10) <= 1, "\(plain), \(cut)")
        let faded = try row(join, trim: 0, soft: 10), wide = ends(faded, 12), tight = ends(faded, 242)
        check("Soften fades found and painted edges alike", abs((tight.0 - wide.0) - (wide.1 - tight.1)) <= 4 && tight.0 - wide.0 > 20, "\(wide), \(tight)")
        check("and leaves no line where they join", faded[tight.0...tight.1].min()! > 242)
        let far = [Stroke(add: true, r: 0.05, pts: [0.8, 1100 / 1500.0])], lone = try row(far, trim: 0, soft: 10)
        check("a softened stroke has room to fade out", lone[800] > 240 && lone[720...730].contains { (1...120).contains($0) } && reach(sub, far, soft: 10).maxX >= 900)
        // the feathered brush
        func dab(_ f: Double?, add: Bool = true) throws -> [Int] { try row([Stroke(add: add, r: 0.05, pts: add ? [0.7, 1100 / 1500.0, 0.8, 1100 / 1500.0] : [0.4, 0.6, 0.4, 0.8], feather: f)], trim: 0, soft: 0) }
        let hard = try dab(nil), feathered = try dab(1), some = { (v: [Int]) in v[620..<760].filter { (6...249).contains($0) }.count }
        check("a feathered brush fades out, and a hard one doesn't", some(hard) < 12 && some(feathered) > 40, "\(some(hard)), \(some(feathered))")
        check("its middle is still full strength, and it fades out near the edge of the ring", feathered[720...780].min()! >= 253 && feathered[600] < 4 && abs(ends(feathered, 127).1 - 845) <= 5, "\(ends(feathered, 127))")
        let gone = try dab(1, add: false); check("removing with a feather fades too", gone[400] <= 2 && gone[340...360].contains { (40...215).contains($0) } && gone[305] > 235, "\(gone[400]), \(gone[350]), \(gone[305])")
        check("a stroke that crosses itself doesn't build up", try { let one = try dab(1), back = try row([Stroke(add: true, r: 0.05, pts: [0.7, 1100 / 1500.0, 0.8, 1100 / 1500.0, 0.7, 1100 / 1500.0], feather: 1)], trim: 0, soft: 0); return zip(one, back).allSatisfy { abs($0 - $1) <= 2 } }())
        check("older strokes open with the hard brush they had", try JSONDecoder().decode(Stroke.self, from: Data(#"{"add":true,"r":0.01,"pts":[0.5,0.5]}"#.utf8)).feather == nil)
        let s = Slide(layout: .single, photos: [ph]); check("strokes are saved with the post", (try? JSONDecoder().decode(Slide.self, from: JSONEncoder().encode(s))) == s)
    }

    /// Bugs found by the big check in December 2026.
    static func found() throws {
        func wait(_ t: Double) { RunLoop.main.run(until: Date().addingTimeInterval(t)) }
        var p = Project(); p.side = 0
        for a in [0.25, 0.5, 0.75] {
            var w = Words(); w.text = "████"; w.size = 400; w.y = 0; w.alpha = a; w.behind = false; w.font = "Helvetica-Bold"
            let v = Int(pixels(try render(Slide(layout: .single, photos: [solidPhotos[3]], words: [w]), p)[0])[(720 * 1080 + 540) * 4])
            check("\(Int(a * 100))% see-through text exports as strong as it looks", abs(v - Int(a * 255)) <= 2, "\(v)")
        }
        var faint = Words(); faint.text = "I"; faint.size = 900; faint.y = 0; faint.behind = false; faint.font = "Helvetica"
        let bare = pixels(try render(Slide(layout: .single, photos: [busy]), p)[0]), worded = pixels(try render(Slide(layout: .single, photos: [busy], words: [faint]), p)[0])
        let ink = pixels(try render(Slide(layout: .single, photos: [solidPhotos[3]], words: [faint]), p)[0])
        // the graphics chip may round a value that sits exactly between two levels either way, so a few may differ by one
        var touched = 0, most = 0
        for k in ink.indices where k % 4 < 3 && ink[k - k % 4] == 0 { let d = abs(Int(bare[k]) - Int(worded[k])); if d > 0 { touched += 1; most = max(most, d) } }
        check("text never changes the photo around it", most <= 1 && touched < 1500, "\(touched) values, by up to \(most)")
        for zoom in [1.0, 4] { for out in [1080, 3240] {
            var ph = fresh(solidPhotos[1]), w = Words(); ph.zoom = zoom; w.text = "HHHHHHHH"; w.size = 500; w.y = 0; w.font = "Helvetica-Bold"; p.outW = out
            ph.fixes = [Stroke(add: true, r: 1.2, pts: [0.5, 0.5])]
            let q = pixels(try render(Slide(layout: .single, photos: [ph], words: [w]), p)[0]), worst = stride(from: 0, to: q.count, by: 4).map { q[$0] }.max()!
            check("no words show along the edges of a painted photo, zoom \(zoom), \(out) px", worst <= 1, "\(worst)")
        } }
        p.outW = 1080
        for font in ["Zapfino", "SnellRoundhand-Bold", "Helvetica-Bold"] where NSFont(name: font, size: 10) != nil { for al in 0...2 {
            var w = Words(); w.text = "fjord\nQuay of"; w.font = font; w.align = al; w.size = 200
            guard let i = wordsImage(w, unit: 1) else { check("\(font) can be drawn", false); continue }
            let q = pixels(i); check("no letter is cut off at the sides, \(font), \(al)", (0..<i.height).allSatisfy { q[$0 * i.width * 4 + 3] == 0 && q[($0 * i.width + i.width - 1) * 4 + 3] == 0 })
        } }
        var big = Words(); big.text = String(repeating: "香港 Hong Kong ", count: 8); big.size = 900; p.outW = 3240
        check("text too big to export says so", (try? render(Slide(layout: .single, photos: [solidPhotos[1]], words: [big]), p)) == nil)
        p.outW = 1080
        let out = dir.appendingPathComponent("out2"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: out.appendingPathComponent("01.jpg"))
        check("an export never overwrites a file", (try? exportAll(Project(slides: [slide(.single)]), to: out)) == nil && (try? String(contentsOf: out.appendingPathComponent("01.jpg"), encoding: .utf8)) == "mine")
        let out3 = dir.appendingPathComponent("out3"); try FileManager.default.createDirectory(at: out3, withIntermediateDirectories: true)
        check("a missing photo stops the export before anything is written", (try? exportAll(Project(slides: [slide(.single), Slide(layout: .single, photos: [Photo(path: "/gone.heic", w: 10, h: 10)])]), to: out3)) == nil && (try? FileManager.default.contentsOfDirectory(atPath: out3.path))?.isEmpty == true)

        let st = Store(open: dir.appendingPathComponent("none"))
        var stale = fresh(solidPhotos[1]); stale.w = 1500; stale.h = 1000
        st.put([Slide(layout: .single, photos: [stale], whole: true)]); st.need(stale.path, large: true); wait(1.5)
        check("a photo cropped again elsewhere gets its real size", st.p.slides[0].photos[0]!.w == 1000 && st.p.slides[0].photos[0]!.h == 1500)
        st.put([slide(.single), slide(.stack)]); let last = st.p.slides[2].id; st.sel = last; st.remove(st.p.slides[0].id)
        check("deleting another slide keeps you on yours", st.sel == last)
        let n = st.p.slides.count; st.paint(last, 0); st.put([slide(.single)]); let during = st.p.slides.count; st.donePainting()
        check("photos that arrive while painting wait until it is done", during == n && st.p.slides.count == n + 1)
        var w = Words(); w.text = "H"; var s = Slide(layout: .single, photos: [solidPhotos[1]], words: [w]); s.front = "sky"; s.photos[0]!.fixes = [Stroke(pts: [0.5, 0.5])]
        st.p.slides = [s]; st.needFront(s.photos[0]!, s, 1); wait(1.5); let had = st.fronts.count
        s.photos[0]!.fixes = nil; st.p.slides = [s]; st.needFront(s.photos[0]!, s, 1); wait(1.5)
        check("clearing a hand-made mask clears it on screen too", had == 1 && st.fronts.isEmpty, "\(had), \(st.fronts.count)")
    }

    static func saving() {
        for l in Layout.allCases { var s = slide(l); s.texts = [Words()]; let p = Project(slides: [s])
            check("\(l): saves and reopens the same", (try? JSONDecoder().decode(Project.self, from: JSONEncoder().encode(p))) == p) }
        // written by the first version, before boxes, cut-outs and text existed. This must always open.
        let old = #"{"slides":[{"id":"00000000-0000-0000-0000-000000000001","layout":"single","whole":false,"photos":[{"id":"00000000-0000-0000-0000-000000000002","path":"/a.heic","w":100,"h":150,"zoom":1,"cx":0,"cy":0}]}],"linked":true,"side":24,"top":24,"gap":24,"color":[1,1,1],"ratioH":1440,"outW":1080,"quality":1,"png":false}"#
        check("a post from the first version still opens", (try? JSONDecoder().decode(Project.self, from: Data(old.utf8)))?.slides.count == 1)
    }

    static func renaming() throws {
        let f = dir.appendingPathComponent("renamed"), fm = FileManager.default; try fm.createDirectory(at: f, withIntermediateDirectories: true)
        func at(_ n: String) -> URL { f.appendingPathComponent(n) }
        // the ending doesn't have to match what is inside for this
        try fm.copyItem(at: solidPhotos[0].url, to: at("a.HIF")); try fm.copyItem(at: solidPhotos[1].url, to: at("b.HIF"))
        try fm.copyItem(at: solidPhotos[0].url, to: at("c.HIF")); try fm.copyItem(at: solidPhotos[0].url, to: at("c.heif")); try fm.copyItem(at: solidPhotos[0].url, to: at("d.jpg"))
        func was(_ n: String) -> Photo { Photo(path: at(n).path, w: solidPhotos[0].w, h: solidPhotos[0].h, zoom: 2, cx: 0.3) }
        check("a photo renamed from .heic to .HIF is found", renamed(was("a.heic")).map { URL(fileURLWithPath: $0).lastPathComponent } == "a.HIF")
        check("a photo that is still there is left alone", renamed(was("a.HIF")) == nil)
        check("a photo of another size is not used", solidPhotos[0].w != solidPhotos[1].w && renamed(was("b.heic")) == nil)
        check("nor is one of two possible photos, or another kind of file", renamed(was("c.heic")) == nil && renamed(was("d.heic")) == nil)
        var p = Project(); p.slides = [Slide(layout: .single, photos: [was("a.heic")])]; let file = at("post.json"); try JSONEncoder().encode(p).write(to: file)
        let st = Store(open: file); st.need(was("a.heic").path, large: true)
        for _ in 0..<200 where st.p.slides[0].photo(0)?.name != "a.HIF" { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        let now = st.p.slides[0].photo(0)
        check("a post finds its renamed photo and keeps the crop", now?.name == "a.HIF" && now?.zoom == 2 && now?.cx == 0.3 && now?.id == p.slides[0].photo(0)?.id && !st.canUndo && st.message != nil)
    }

    static func posts() {
        let st = Store(open: dir.appendingPathComponent("none"))
        check("the first start shows one empty slide", st.isBlank && st.sel == st.p.slides[0].id)
        let tall = fresh(solidPhotos[1]), wide = fresh(solidPhotos[0])
        st.put(arrange([tall, wide, tall], as: nil))
        check("each photo gets its own slide", st.p.slides.count == 3 && st.p.slides.allSatisfy { $0.layout == .single })
        check("wide photos are shown whole, tall ones fill", st.p.slides.map(\.whole) == [false, true, false])
        let f = frames(st.p.slides[1], st.p, unit: 1)[0]
        check("a wide photo keeps the same side borders", f.minX == 24 && 1080 - f.maxX == 24 && f.minY == 1440 - f.maxY && f.minY > 24, "\(f)")
        st.newPost(); check("New post leaves one empty slide", st.isBlank && st.sel == st.p.slides[0].id)
        st.remove(st.p.slides[0].id); check("deleting the last slide leaves an empty one", st.isBlank)
        var lost: [String] = []
        func names(_ s: [Slide]) -> Set<String> { Set(s.flatMap { $0.photos.compactMap { $0?.name } }) }
        for a in Layout.allCases { for b in Layout.allCases { st.p.slides = [slide(a)]; let was = names(st.p.slides); st.setLayout(0, b)
            if names(st.p.slides) != was || st.p.slides[0].photos.count != (b == .cutout && a != b ? 4 : slide(b).photos.count) { lost.append("\(a) to \(b)") } } }
        check("changing layout never loses a photo", lost.isEmpty, lost.joined(separator: ", "))
    }

    static func exporting() throws {
        func hash(_ p: Photo) -> String { SHA256.hash(data: try! Data(contentsOf: p.url)).description }
        let before = solidPhotos.map(hash), out = dir.appendingPathComponent("out"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let files = try exportAll(Project(slides: [slide(.single), slide(.swipe), slide(.over3)]), to: out)
        check("files are numbered in posting order", files.map(\.lastPathComponent) == ["01.jpg", "02.jpg", "03.jpg", "04.jpg"])
        let info = files.map { CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithURL($0 as CFURL, nil)!, 0, nil) as! [String: Any] }
        let days = info.map { ($0["{Exif}"] as? [String: Any])?["DateTimeOriginal"] as? String ?? "" }
        check("dates increase in posting order", zip(days, days.dropFirst()).allSatisfy { $0 < $1 } && days[0] != "", "\(days)")
        check("exports are sRGB, 1080 x 1440", info.allSatisfy { ($0["ProfileName"] as? String ?? "").contains("sRGB") && $0["PixelWidth"] as? Int == 1080 && $0["PixelHeight"] as? Int == 1440 })
        check("original photos are untouched", solidPhotos.map(hash) == before)
    }
}

/// The app's own screen in a real running app. A stand-in window did not show the crash that New post used to cause.
/// A crash here ends the program, which fails the tests.
final class Front: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ n: Notification) { NSApp.setActivationPolicy(.accessory) }     // a window, but nothing in the Dock
    func applicationDidFinishLaunching(_ n: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 240) { print("FAIL  the window test did not finish"); exit(1) }
    }
}
struct WindowTest: App {
    @NSApplicationDelegateAdaptor(Front.self) var front
    static let st = Store(open: Tests.dir.appendingPathComponent("none"))
    var st: Store { Self.st }
    var body: some Scene { Window("Photo Borders tests", id: "main") { Main().environment(st).onAppear { Self.drive(st) } }.defaultSize(width: 1280, height: 820) }

    static func drive(_ st: Store) {
        var steps: [() -> Void] = []
        func next() { guard !steps.isEmpty else { return }; let f = steps.removeFirst(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { f(); next() } }
        func show(_ l: Layout) {     // the last of three slides, because its position is gone afterwards
            steps.append { var s = Tests.slide(l); s.texts = [Words(), Words()]; st.p.slides = [Tests.slide(.single), Tests.slide(.stack), s]; st.sel = s.id }
        }
        for l in Layout.allCases {
            steps.append { print("      window: \(l)"); fflush(stdout) }
            show(l); steps.append { st.newPost() }
            show(l); steps.append { st.remove(st.sel!) }; steps.append { st.remove(st.sel!) }; steps.append { st.remove(st.sel!) }
            show(l); steps.append { st.p.slides[2].texts.removeAll() }
            steps.append { st.p.slides[2].rim = 0; st.p.slides[2].seam = 40 }; steps.append { st.p.side = 60 }; steps.append { st.p.slides[2].rim = nil; st.p.slides[2].seam = nil; st.p.side = 24 }
            show(l); steps.append { st.newPost() }; steps.append { st.undo() }; steps.append { st.undo() }; steps.append { st.redo() }
            show(l); steps.append { let s = st.p.slides[2]; st.clear(s.id, 0); st.over = .init(slide: s.id, cell: 0); st.dropping = st.over }; steps.append { st.dropping = nil }
            show(l); steps.append { let s = st.p.slides[2]; st.over = .init(slide: s.id, cell: 0); st.aim(s.id, 0, true) }; steps.append { st.aim(st.p.slides[2].id, 0, false); st.over = nil }
            for v in [0, 0.3, 0.7, 1, 0.5] { steps.append { st.p.slides[2].frameSize = v } }; steps.append { st.p.slides[2].uncropped = true }
            show(l); steps.append { st.select(Set(st.p.slides.map(\.id)), all: true) }; steps.append { st.remove(Set(st.p.slides.prefix(2).map(\.id))) }
            if l == .single { steps.append {
                let w = NSWindow(), z = Selector(("undo:")), y = Selector(("redo:")); w.identifier = NSUserInterfaceItemIdentifier("main"); UndoItems.connect(st)
                func on() -> [Bool] { [z, y].map { (w as NSMenuItemValidation).validateMenuItem(NSMenuItem(title: "", action: $0, keyEquivalent: "")) } }
                let n = st.p.slides.count, first = on(); w.perform(z, with: nil); let then = on(), back = st.p.slides.count; w.perform(y, with: nil)
                check("the menu's Undo and Redo follow what can be undone", first == [true, false] && then[1] && back > n && st.p.slides.count == n, "\(first), \(then), \(n), \(back)")
            } }
            steps.append { st.undo() }
            for m in Layout.allCases { show(l); steps.append { st.setLayout(2, m) } }
            if l == .cutout { for on in [false, true, false, true] { show(l); steps.append { st.p.slides[2].subject = on } } }
        }
        steps.append { print("      window: mask brush"); fflush(stdout) }; show(.single)
        steps.append { st.paint(st.sel!, 0) }; for _ in 0..<8 { steps.append {} }
        steps.append { if let w = NSApp.windows.first(where: { $0.sheetParent != nil }) { for _ in 0..<5 { if let e = pinch(w, 0.1) { NSApp.postEvent(e, atStart: false) } } } }; for _ in 0..<3 { steps.append {} }
        steps.append { let z = Brush.shown?.zoom ?? 0; check("pinching zooms in the mask window", abs(z - pow(1.1, 5)) < 0.01, "\(z)") }
        steps.append { st.step(); st.p.slides[2].edit(0) { $0.fixes = [Stroke(pts: [0.2, 0.2, 0.6, 0.6])] } }; steps.append { st.undo() }; steps.append { st.donePainting() }; for _ in 0..<5 { steps.append {} }
        steps.append { print("      window: rotating and full screen"); fflush(stdout) }; show(.stack)
        steps.append { let s = st.p.slides[2]; st.turning = .init(slide: s.id, cell: 1); st.p.slides[2].edit(1) { $0.turn = -7.5 }; st.level(s.id, 0) }
        for _ in 0..<12 { steps.append {} }; steps.append { st.turning = nil; check("Auto level says so when a photo has no lines", st.levelling == nil && st.levelNote?.id == st.p.slides[2].photo(0)?.id && st.p.slides[2].photo(0)?.turn == 0) }
        var was = NSRect.zero; func window() -> NSWindow? { NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") ?? false } }
        steps.append { was = window()?.frame ?? .zero; Wide.one.enter() }; for _ in 0..<4 { steps.append {} }
        steps.append { check("full screen covers the whole display", window() != nil && window()?.frame == window()?.screen?.frame, "\(window()?.frame ?? .zero)"); Wide.one.leave() }; for _ in 0..<4 { steps.append {} }
        steps.append { check("and the window goes back to its own size", window()?.frame == was && NSApp.presentationOptions == [] && !Wide.one.on, "\(window()?.frame ?? .zero), was \(was)") }
        steps.append {
            check("the window survives New post, deleting, undo, painting and changing every layout", st.p.slides.count >= 3 && st.painting == nil)
            Tests.finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { next() }
    }
}
