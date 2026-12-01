import AppKit
import SwiftUI
import TokenBoardCore

enum TBColors {
    static func dynamic(light: UInt32, dark: UInt32, alpha: CGFloat = 1.0) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            let hex = isDark ? dark : light
            return NSColor(
                srgbRed: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }

    static let primary = dynamic(light: 0x181A21, dark: 0xF4F5F8)
    static let muted = dynamic(light: 0x656975, dark: 0xA4A8B4)
    static let boardMuted = dynamic(light: 0x343741, dark: 0xC2C6D0)
    static let accent = dynamic(light: 0x484ABC, dark: 0xA4A8FF)
    static let warning = dynamic(light: 0x945319, dark: 0xFFB978)
    static let destructive = dynamic(light: 0xA92F3C, dark: 0xFF9DA6)
    static let line = dynamic(light: 0xE9EAF0, dark: 0x31323A)
    static let boardRule = dynamic(light: 0x181A21, dark: 0xFFFFFF, alpha: 0.10)
    static let surface = dynamic(light: 0xFFFFFF, dark: 0x18191F)
    static let sidebar = dynamic(light: 0xF8F8FA, dark: 0x1F2027)
    static let selection = dynamic(light: 0xEFEDF9, dark: 0x2D2B45)
    static let meterTrack = dynamic(light: 0x181A21, dark: 0xFFFFFF, alpha: 0.14)
}

/// Global in-memory image cache so provider icons are never re-decoded from disk on UI refreshes.
final class ProviderIconCache: @unchecked Sendable {
    static let shared = ProviderIconCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(for provider: ProviderID) -> NSImage? {
        let key = provider.rawValue as NSString
        if let cached = cache.object(forKey: key) { return cached }
        guard let url = Bundle.main.url(forResource: provider.rawValue, withExtension: "png", subdirectory: "Provider Icons"),
              let loaded = NSImage(contentsOf: url) else {
            return nil
        }
        cache.setObject(loaded, forKey: key)
        return loaded
    }
}

struct ProviderBadgeView: View {
    let provider: ProviderID
    let size: CGFloat

    var body: some View {
        if let image = ProviderIconCache.shared.image(for: provider) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .accessibilityLabel(provider.displayName)
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(TBColors.dynamic(light: 0xF1F2F5, dark: 0x24252E))
                Image(systemName: provider.symbolName)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(TBColors.dynamic(light: provider.brandColorHex, dark: 0xE2E4EC))
            }
            .frame(width: size, height: size)
            .accessibilityLabel(provider.displayName)
        }
    }
}

struct QuotaMeterView: View {
    let remaining: Double
    let isLow: Bool
    var highlighted: Bool = false

    private var fraction: Double {
        min(1.0, max(0.0, remaining / 100.0))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(highlighted ? Color(nsColor: .alternateSelectedControlTextColor).opacity(0.30) : TBColors.meterTrack)
                if fraction > 0 {
                    Capsule()
                        .fill(highlighted ? Color(nsColor: .alternateSelectedControlTextColor) : (isLow ? TBColors.warning : TBColors.accent))
                        .frame(width: max(2, geo.size.width * fraction))
                }
            }
        }
        .frame(height: 3)
    }
}

/// Vector renderer for the Token Board four-leaf clover emblem (shared by Wordmark and Menu Bar).
enum TokenBoardCloverRenderer {
    private struct Vec2 {
        var x: Double
        var y: Double
        static func + (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x + b.x, y: a.y + b.y) }
        static func - (a: Vec2, b: Vec2) -> Vec2 { Vec2(x: a.x - b.x, y: a.y - b.y) }
        static func * (a: Vec2, s: Double) -> Vec2 { Vec2(x: a.x * s, y: a.y * s) }
        var normalized: Vec2 {
            let l = max(hypot(x, y), 1e-9)
            return Vec2(x: x / l, y: y / l)
        }
        var perp: Vec2 { Vec2(x: -y, y: x) }
        func rotated(_ rad: Double) -> Vec2 {
            let c = cos(rad), s = sin(rad)
            return Vec2(x: x * c - y * s, y: x * s + y * c)
        }
        var cg: CGPoint { CGPoint(x: x, y: y) }
    }

    private struct Segment {
        var p0: Vec2
        var p1: Vec2
        var p2: Vec2
        var p3: Vec2
        var w0: Double
        var wMid: Double
        var w1: Double
    }

    private struct Geometry {
        let outerFirst: Segment
        let outerSecond: Segment
        let innerArc: Segment
        let maxExtent: Double

        init(wCross: Double, wTip: Double, wInnerMid: Double) {
            let d = 0.34
            let tipR = 0.98
            let bulge = 0.55
            let handleN = 0.43
            let innerPull = 0.21
            let ang = 68.0 * Double.pi / 180.0

            let pN = Vec2(x: 0, y: d)
            let pE = Vec2(x: d, y: 0)
            let pS = Vec2(x: 0, y: -d)
            let tanN = Vec2(x: cos(ang), y: sin(ang))
            let tanE = Vec2(x: -sin(ang), y: -cos(ang))
            let tanS = Vec2(x: -cos(ang), y: -sin(ang))

            let invS2 = 1.0 / sqrt(2.0)
            let tip = Vec2(x: tipR * invS2, y: tipR * invS2)
            let tanTip = Vec2(x: invS2, y: -invS2)

            self.outerFirst = Segment(
                p0: pN,
                p1: pN + tanN * handleN,
                p2: tip - tanTip * bulge,
                p3: tip,
                w0: wCross,
                wMid: (wCross + wTip) * 0.54,
                w1: wTip
            )
            self.outerSecond = Segment(
                p0: tip,
                p1: tip + tanTip * bulge,
                p2: pE - tanE * handleN,
                p3: pE,
                w0: wTip,
                wMid: (wCross + wTip) * 0.54,
                w1: wCross
            )
            self.innerArc = Segment(
                p0: pE,
                p1: pE + tanE * innerPull,
                p2: pS - tanS * innerPull,
                p3: pS,
                w0: wCross,
                wMid: wInnerMid,
                w1: wCross
            )

            var extent = 0.0
            for seg in [outerFirst, outerSecond] {
                for i in 0...64 {
                    let t = Double(i) / 64.0
                    let pt = Self.cubic(seg.p0, seg.p1, seg.p2, seg.p3, t)
                    let u = 1.0 - t
                    let w = u * u * seg.w0 + 2 * u * t * seg.wMid + t * t * seg.w1
                    extent = max(extent, abs(pt.x) + w, abs(pt.y) + w)
                }
            }
            self.maxExtent = extent
        }

        private static func cubic(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ t: Double) -> Vec2 {
            let u = 1.0 - t
            return p0 * (u * u * u) + p1 * (3 * u * u * t) + p2 * (3 * u * t * t) + p3 * (t * t * t)
        }

        private static func cubicDeriv(_ p0: Vec2, _ p1: Vec2, _ p2: Vec2, _ p3: Vec2, _ t: Double) -> Vec2 {
            let u = 1.0 - t
            return (p1 - p0) * (3 * u * u) + (p2 - p1) * (6 * u * t) + (p3 - p2) * (3 * t * t)
        }

        func makeLoopPath(center: Vec2, scale R: Double, baseRot: Double) -> CGPath {
            let segs: [(Segment, Double)] = [
                (outerFirst,  baseRot),
                (outerSecond, baseRot),
                (innerArc,    baseRot),
                (outerFirst,  baseRot - Double.pi),
                (outerSecond, baseRot - Double.pi),
                (innerArc,    baseRot - Double.pi),
            ]
            var leftAll: [Vec2] = []
            var rightAll: [Vec2] = []
            let steps = 48
            leftAll.reserveCapacity(segs.count * steps)
            rightAll.reserveCapacity(segs.count * steps)

            for (seg, rot) in segs {
                for i in 0..<steps {
                    let t = Double(i) / Double(steps)
                    let pt = Self.cubic(seg.p0, seg.p1, seg.p2, seg.p3, t).rotated(rot) * R + center
                    let tan = Self.cubicDeriv(seg.p0, seg.p1, seg.p2, seg.p3, t).rotated(rot).normalized
                    let norm = tan.perp
                    let u = 1.0 - t
                    let w = u * u * seg.w0 + 2 * u * t * seg.wMid + t * t * seg.w1
                    let hw = w * R
                    leftAll.append(pt + norm * hw)
                    rightAll.append(pt - norm * hw)
                }
            }

            let path = CGMutablePath()
            path.move(to: leftAll[0].cg)
            for i in 1..<leftAll.count { path.addLine(to: leftAll[i].cg) }
            path.closeSubpath()
            path.move(to: rightAll[rightAll.count - 1].cg)
            for i in stride(from: rightAll.count - 2, through: 0, by: -1) {
                path.addLine(to: rightAll[i].cg)
            }
            path.closeSubpath()
            return path
        }

        func makeCombinedArcPath(
            segments: [(Segment, Double, Double, Double)],
            center: Vec2,
            scale R: Double,
            extraHW: Double = 0.0
        ) -> CGPath {
            var leftPts: [Vec2] = []
            var rightPts: [Vec2] = []
            let stepsPerSeg = 40
            for (idx, item) in segments.enumerated() {
                let (seg, rot, t0, t1) = item
                let startI = idx == 0 ? 0 : 1
                for i in startI...stepsPerSeg {
                    let frac = Double(i) / Double(stepsPerSeg)
                    let t = t0 + (t1 - t0) * frac
                    let pt = Self.cubic(seg.p0, seg.p1, seg.p2, seg.p3, t).rotated(rot) * R + center
                    let tan = Self.cubicDeriv(seg.p0, seg.p1, seg.p2, seg.p3, t).rotated(rot).normalized
                    let norm = tan.perp
                    let u = 1.0 - t
                    let w = u * u * seg.w0 + 2 * u * t * seg.wMid + t * t * seg.w1
                    let hw = w * R + extraHW
                    leftPts.append(pt + norm * hw)
                    rightPts.append(pt - norm * hw)
                }
            }
            let path = CGMutablePath()
            guard leftPts.count >= 2 else { return path }
            path.move(to: leftPts[0].cg)
            for i in 1..<leftPts.count { path.addLine(to: leftPts[i].cg) }
            for i in stride(from: rightPts.count - 1, through: 0, by: -1) {
                path.addLine(to: rightPts[i].cg)
            }
            path.closeSubpath()
            return path
        }
    }

    private static let menuBarGeom = Geometry(wCross: 0.092, wTip: 0.124, wInnerMid: 0.086)

    private static func drawWeave(
        in ctx: CGContext,
        rect: CGRect,
        geom: Geometry,
        gapRatio: Double,
        fillLoop1: (CGContext, CGPath, Vec2, Double) -> Void,
        fillLoop2: (CGContext, CGPath, Vec2, Double) -> Void
    ) {
        let side = Double(min(rect.width, rect.height))
        let center = Vec2(x: Double(rect.midX), y: Double(rect.midY))
        let R = (side * 0.5) / geom.maxExtent
        let gapExtra = side * gapRatio

        let loop1 = geom.makeLoopPath(center: center, scale: R, baseRot: 0.0)
        let loop2 = geom.makeLoopPath(center: center, scale: R, baseRot: Double.pi / 2.0)

        ctx.saveGState()
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)

        // 1. Loop 1
        fillLoop1(ctx, loop1, center, R)

        // 2. Clean negative-space weave gaps at N & S for Loop 2 overpass
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        for rot in [Double.pi / 2.0, -Double.pi / 2.0] {
            let cut = geom.makeCombinedArcPath(
                segments: [
                    (geom.outerSecond, rot, 0.48, 1.0),
                    (geom.innerArc,    rot, 0.0,  0.52),
                ],
                center: center,
                scale: R,
                extraHW: gapExtra
            )
            ctx.addPath(cut)
            ctx.fillPath()
        }
        ctx.restoreGState()

        // 3. Loop 2
        fillLoop2(ctx, loop2, center, R)

        // 4. Clean weave gaps at E & W and restore Loop 1 overpass
        for rot in [0.0, Double.pi] {
            ctx.saveGState()
            ctx.setBlendMode(.clear)
            let cut = geom.makeCombinedArcPath(
                segments: [
                    (geom.outerSecond, rot, 0.48, 1.0),
                    (geom.innerArc,    rot, 0.0,  0.52),
                ],
                center: center,
                scale: R,
                extraHW: gapExtra
            )
            ctx.addPath(cut)
            ctx.fillPath()
            ctx.restoreGState()

            let bridge = geom.makeCombinedArcPath(
                segments: [
                    (geom.outerSecond, rot, 0.42, 1.0),
                    (geom.innerArc,    rot, 0.0,  0.58),
                ],
                center: center,
                scale: R
            )
            fillLoop1(ctx, bridge, center, R)
        }

        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    static func makeMenuBarTemplateImage() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            // 15.5pt emblem optically centered inside 18pt macOS menu bar slot
            let drawRect = bounds.insetBy(dx: 1.25, dy: 1.25)
            let black = CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1)
            drawWeave(
                in: ctx,
                rect: drawRect,
                geom: menuBarGeom,
                gapRatio: 0.044,
                fillLoop1: { ctx, path, _, _ in
                    ctx.setFillColor(black)
                    ctx.addPath(path)
                    ctx.fillPath(using: .evenOdd)
                },
                fillLoop2: { ctx, path, _, _ in
                    ctx.setFillColor(black)
                    ctx.addPath(path)
                    ctx.fillPath(using: .evenOdd)
                }
            )
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Token Board"
        return image
    }
}

/// Minimalist typographic wordmark (W4B): aurora-gradient "Token" + crisp primary "Board".
struct TokenBoardWordmark: View {
    var fontSize: CGFloat = 24
    var showDemoBadge: Bool = false
    var onExitDemo: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    private var tokenAuroraGradient: LinearGradient {
        if colorScheme == .dark {
            LinearGradient(
                colors: [
                    Color(red: 0x38 / 255.0, green: 0xBD / 255.0, blue: 0xF8 / 255.0),
                    Color(red: 0x60 / 255.0, green: 0xA5 / 255.0, blue: 0xFA / 255.0),
                    Color(red: 0xA7 / 255.0, green: 0x8B / 255.0, blue: 0xFA / 255.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            LinearGradient(
                colors: [
                    Color(red: 0x02 / 255.0, green: 0x84 / 255.0, blue: 0xC7 / 255.0),
                    Color(red: 0x25 / 255.0, green: 0x63 / 255.0, blue: 0xEB / 255.0),
                    Color(red: 0x6D / 255.0, green: 0x28 / 255.0, blue: 0xD9 / 255.0),
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            Text("Token")
                .font(.custom("AvenirNext-DemiBold", size: fontSize))
                .tracking(-fontSize * 0.02)
                .foregroundStyle(tokenAuroraGradient)
            Text(" Board")
                .font(.custom("AvenirNext-Medium", size: fontSize))
                .tracking(-fontSize * 0.015)
                .foregroundStyle(TBColors.primary)

            if showDemoBadge {
                Button {
                    onExitDemo?()
                } label: {
                    Text("演示 · 退出")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(TBColors.accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule()
                                .fill(TBColors.selection)
                        )
                }
                .buttonStyle(.plain)
                .padding(.leading, 10)
                .help("退出演示模式，返回真实账号")
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(showDemoBadge ? "Token Board 演示模式" : "Token Board")
    }
}

struct BoardIconButton: View {
    let systemName: String
    let helpText: String
    var disabled: Bool = false
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(
                    disabled ? Color(nsColor: .disabledControlTextColor)
                    : (hovered ? Color(nsColor: .alternateSelectedControlTextColor) : TBColors.muted)
                )
                .frame(width: 30, height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovered && !disabled ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .help(helpText)
        .accessibilityLabel(helpText)
        .onHover { hovered = $0 }
    }
}
