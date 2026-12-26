import AppKit
import CoreImage

// ---------- Turning a photo ----------
/// Turns and resizes in one go, from the original pixels straight to the finished ones (Lanczos, 3 lobes). Doing it in two steps would soften the photo.
private let turner: CIKernel? = try? CIKernel.kernels(withMetalString: """
#include <CoreImage/CoreImage.h>
using namespace metal;
static float lobe(float x) { x = abs(x); if (x < 1e-4) return 1.0; if (x >= 3.0) return 0.0; float p = x * M_PI_F; return 3.0 * sin(p) * sin(p / 3.0) / (p * p); }
extern "C" { [[stitchable]] float4 turned(coreimage::sampler src, float2 mid, float2 start, float2 cs, float k, coreimage::destination dest) {
    float2 d = dest.coord() - mid, p = (mid - start + float2(d.x * cs.x - d.y * cs.y, d.x * cs.y + d.y * cs.x)) / k, b = floor(p - 0.5) + 0.5;
    float m = min(k, 1.0), wide[256], all = 0.0; int n = min(int(ceil(3.0 / m)), 127);
    for (int i = -n; i <= n; i++) wide[i + n] = lobe((b.x + float(i) - p.x) * m);
    float4 t = float4(0.0);
    for (int j = -n; j <= n; j++) { float h = lobe((b.y + float(j) - p.y) * m); if (h == 0.0) continue;
        for (int i = -n; i <= n; i++) { float w = h * wide[i + n]; if (w == 0.0) continue; all += w; t += w * src.sample(src.transform(b + float2(float(i), float(j)))); } }
    return t / all;
} }
""").first { $0.name == "turned" }

/// `img` starts at 0,0. `at` is where it would lie unturned, and it turns clockwise by `degrees` around `mid`. Core Image coordinates, origin bottom left.
func turned(_ img: CIImage, scale k: Double, at: CGPoint, degrees: Double, around mid: CGPoint, within area: CGRect) throws -> CIImage {
    let a = degrees * .pi / 180, c = cos(a), s = sin(a), far = ceil(3 / min(k, 1)) + 2
    // drawn a little beyond its space and then trimmed: Core Image skips a trim to exactly the size it was given, and the border would vanish
    let out = turner?.apply(extent: area.integral.insetBy(dx: -4, dy: -4), roiCallback: { _, r in
        let q = [CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.maxX, y: r.maxY)].map { p -> CGPoint in
            let x = p.x - mid.x, y = p.y - mid.y; return CGPoint(x: (mid.x - at.x + x * c - y * s) / k, y: (mid.y - at.y + x * s + y * c) / k) }
        let xs = q.map(\.x), ys = q.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -far, dy: -far).integral
    }, arguments: [img, CIVector(x: mid.x, y: mid.y), CIVector(x: at.x, y: at.y), CIVector(x: c, y: s), k])
    guard let out else { throw Oops("A photo couldn't be rotated") }
    return out.cropped(to: area)
}

// ---------- Auto level ----------
private struct Edge { var x, y, angle, length: Double; var upright: Bool }     // places run from the middle, in shares of the longer side
/// Straight edges that are nearly upright or nearly flat.
private func straightEdges(_ g: [Float], _ w: Int, _ h: Int) -> [Edge] {
    var mag = [Float](repeating: 0, count: w * h), dir = [Float](repeating: 0, count: w * h)
    guard w > 20, h > 20 else { return [] }
    for y in 4..<h - 4 { for x in 4..<w - 4 { let i = y * w + x      // the outermost pixels would look like a level line
        let gx = (g[i - w + 1] + 2 * g[i + 1] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - 1] + g[i + w - 1])
        let gy = (g[i + w - 1] + 2 * g[i + w] + g[i + w + 1]) - (g[i - w - 1] + 2 * g[i - w] + g[i - w + 1])
        mag[i] = (gx * gx + gy * gy).squareRoot(); dir[i] = atan2(gy, gx) } }
    let least: Float = 24, long = Double(max(w, h)); var used = [Bool](repeating: false, count: w * h), out: [Edge] = []
    for s in (0..<w * h).filter({ mag[$0] > least }).sorted(by: { (mag[$0], $1) > (mag[$1], $0) }) where !used[s] {
        var list = [s], q = 0, sx = cos(dir[s]), sy = sin(dir[s]); used[s] = true      // neighbours that point the same way
        while q < list.count { let i = list[q]; q += 1; let x = i % w, y = i / w, a = atan2(sy, sx)
            for dy in -1...1 { for dx in -1...1 { let j = (y + dy) * w + x + dx; if used[j] || mag[j] <= least { continue }
                var d = abs(dir[j] - a); if d > .pi { d = 2 * .pi - d }
                if d < 0.3 { used[j] = true; list.append(j); sx += cos(dir[j]); sy += sin(dir[j]) } } } }
        guard list.count > 25 else { continue }
        var m = 0.0, mx = 0.0, my = 0.0; for i in list { let k = Double(mag[i]); m += k; mx += k * Double(i % w); my += k * Double(i / w) }; mx /= m; my /= m
        var xx = 0.0, yy = 0.0, xy = 0.0; for i in list { let k = Double(mag[i]) / m, a = Double(i % w) - mx, b = Double(i / w) - my; xx += k * a * a; yy += k * b * b; xy += k * a * b }
        let mid = (xx + yy) / 2, off = ((xx - yy) * (xx - yy) / 4 + xy * xy).squareRoot(), len = (12 * (mid + off)).squareRoot(), wide = (12 * max(0, mid - off)).squareRoot()
        guard len > long * 0.035, len > wide * 9 else { continue }
        let t = atan2(2 * xy, xx - yy) / 2 * 180 / .pi, up = abs(t) > 70       // -90...90, 0 is flat
        if up || abs(t) < 20 { out.append(Edge(x: (mx - Double(w) / 2) / long, y: (my - Double(h) / 2) / long, angle: up ? (t > 0 ? t - 90 : t + 90) : t, length: len / long, upright: up)) }
    }
    return out
}
/// The lean that explains the most edges, or nil without enough to go by. Edges may fan out steadily across the photo, as they do when looking up.
private func lean(_ e: [Edge]) -> Double? {
    let up = e.filter(\.upright), flat = e.filter { !$0.upright }
    func length(_ a: [Edge]) -> Double { a.reduce(0) { $0 + $1.length } }
    func best(_ a: Double, _ s: [Edge]) -> Double { var top = 0.0
        for b in stride(from: -40.0, through: 40, by: 2) { var t = 0.0
            for q in s { let d = (q.angle - a - b * (q.upright ? q.x : q.y)) / 0.5; if abs(d) < 3 { t += q.length * exp(-d * d / 2) } }
            top = max(top, t * (1 - abs(b) / 200)) }
        return top }
    // Upright lines are the better guide: a wall seen at an angle has slanting flat lines, but its corners still stand upright.
    let side = 0.6 / (1 + 3 * length(up)); var win = (a: 0.0, s: -1.0, u: 0.0, f: 0.0)
    for n in -120...120 { let a = Double(n) / 10, u = best(a, up), f = best(a, flat), s = (u + side * f) * (1 - abs(a) / 60); if s > win.s { win = (a, s, u, f) } }
    // flat lines alone are only trusted when nearly all agree, as along the sea. Hillsides and terraces don't
    return win.u >= 0.25 || win.f >= 0.5 && win.f / length(flat) >= 0.6 ? win.a : nil
}
/// How far to turn a photo, in degrees clockwise, to make it level. Nil when it has no clear lines to go by.
/// The photo is measured at five known tilts, and the answers must agree.
func levelAngle(_ url: URL) throws -> Double? {
    let img = try openImage(url), e = img.extent, k = min(1, 1500 / max(e.width, e.height))
    guard let small = ci.createCGImage(img.transformed(by: .init(scaleX: k, y: k), highQualityDownsample: true), from: CGRect(x: 0, y: 0, width: (e.width * k).rounded(.down), height: (e.height * k).rounded(.down)), format: .RGBA8, colorSpace: sRGB) else { return nil }
    let w = Double(small.width), h = Double(small.height); var found = [Double?](repeating: nil, count: 5)
    let lock = NSLock()
    DispatchQueue.concurrentPerform(iterations: 5) { n in
        let t = [0.0, 2, -2, 4, -4][n], a = abs(t) * .pi / 180, z = 1 / (cos(a) + sin(a) * max(w / h, h / w)), q = 1200 / max(w, h)
        let cw = Int(w * z * q), ch = Int(h * z * q); guard cw > 20, ch > 20 else { return }
        var b = [UInt8](repeating: 0, count: cw * ch * 4)
        guard let c = CGContext(data: &b, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: sRGB, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
        c.interpolationQuality = .high; c.translateBy(x: Double(cw) / 2, y: Double(ch) / 2); c.rotate(by: -t * .pi / 180); c.scaleBy(x: q, y: q); c.draw(small, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        var g = [Float](repeating: 0, count: cw * ch)
        for i in 0..<cw * ch { let red = Float(b[i * 4]), green = Float(b[i * 4 + 1]), blue = Float(b[i * 4 + 2]); g[i] = 0.3 * red + 0.59 * green + 0.11 * blue }
        if let l = lean(straightEdges(g, cw, ch)) { lock.lock(); found[n] = l - t; lock.unlock() }
    }
    let all = found.compactMap { $0 }.sorted(); guard all.count >= 4 else { return nil }
    let mid = all[all.count / 2], near = all.filter { abs($0 - mid) <= 0.6 }; guard near.count >= 4 else { return nil }
    return -(near.reduce(0, +) / Double(near.count) * 10).rounded() / 10
}
