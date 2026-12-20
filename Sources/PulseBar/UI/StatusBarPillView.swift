import AppKit
import PulseBarCore
import SwiftUI

/// `NSHostingView` that handles status item clicks itself instead of letting the
/// `NSStatusBarButton` track them. The button never enters its pressed state, so macOS
/// doesn't draw its gray selection plate around the capsule.
final class StatusItemHostingView<Content: View>: NSHostingView<Content> {
    var onLeftClick: (() -> Void)?
    var onRightClick: (() -> Void)?

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Claim every hit inside our frame; SwiftUI content inside is purely decorative.
        frame.contains(point) ? self : nil
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command) {
            // ⌘-drag rearranges menu bar items: leave it to the system.
            super.mouseDown(with: event)
        } else if event.modifierFlags.contains(.control) {
            onRightClick?()
        } else {
            onLeftClick?()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        onRightClick?()
    }
}

/// Spectrum drawn in a single `Canvas` (one draw pass instead of a view per bar, which is far
/// cheaper to re-render ~30 times a second inside a status item).
struct SpectrumView: View {
    let levels: [Double]
    var peaks: [Double] = []
    let isPlaying: Bool
    var colors: [Color]
    var style: VisualStyle = .bars
    var shape: BarShape = .rounded
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2.4
    var minHeight: CGFloat = 3.5
    var maxHeight: CGFloat = 16
    var activeOpacity: Double = 0.92
    var idleOpacity: Double = 0.45
    var gradient = false
    var glow = false
    var showPeakCaps = false

    var body: some View {
        Canvas(rendersAsynchronously: false) { context, size in
            let n = levels.count
            guard n > 0 else { return }
            let opacity = isPlaying ? activeOpacity : idleOpacity
            let total = CGFloat(n) * barWidth + CGFloat(n - 1) * spacing
            let originX = (size.width - total) / 2
            let midY = size.height / 2
            let palette = colors.isEmpty ? [Color.white] : colors
            func color(_ i: Int) -> Color { palette[min(i, palette.count - 1)] }

            switch style {
            case .bars:
                drawBars(&context, n: n, originX: originX, midY: midY, opacity: opacity, color: color)
            case .wave:
                drawWave(&context, n: n, originX: originX, total: total, midY: midY, opacity: opacity, palette: palette)
            case .dots:
                drawDots(&context, n: n, originX: originX, midY: midY, opacity: opacity, color: color)
            }
        }
        .frame(height: maxHeight)
        .animation(nil, value: levels)
    }

    private func level(_ i: Int, of n: Int) -> Double {
        let raw = i < levels.count ? levels[i] : 0
        if isPlaying { return max(raw, 0.02) }
        // Gentle bell while paused so the capsule never looks empty.
        let t = n > 1 ? Double(i) / Double(n - 1) : 0
        return max(raw, 0.08 * pow(max(0, sin(Double.pi * t)), 1.5))
    }

    // MARK: Bars

    private func drawBars(
        _ ctx: inout GraphicsContext, n: Int, originX: CGFloat, midY: CGFloat, opacity: Double,
        color: (Int) -> Color
    ) {
        let capT = max(1.4, barWidth * 0.55)
        let capGap: CGFloat = 1.6
        let barMax = showPeakCaps ? maxHeight - 2 * (capT + capGap) : maxHeight
        let radius: CGFloat = {
            switch shape {
            case .rounded: return barWidth / 2
            case .square: return min(1, barWidth / 3)
            case .line: return 0
            }
        }()

        for i in 0..<n {
            let c = color(i)
            let h = minHeight + CGFloat(min(1, level(i, of: n))) * (barMax - minHeight)
            let x = originX + CGFloat(i) * (barWidth + spacing)
            let rect = CGRect(x: x, y: midY - h / 2, width: barWidth, height: h)

            if glow && isPlaying {
                // Cheap glow: two wider, fainter copies instead of a blur filter.
                for (grow, alpha) in [(CGFloat(3.2), 0.10), (CGFloat(1.6), 0.18)] {
                    let g = rect.insetBy(dx: -grow, dy: -grow * 0.6)
                    ctx.fill(Path(roundedRect: g, cornerRadius: radius + grow), with: .color(c.opacity(alpha)))
                }
            }
            ctx.fill(Path(roundedRect: rect, cornerRadius: radius), with: fill(c, rect: rect, opacity: opacity))

            if showPeakCaps && isPlaying {
                let peak = i < peaks.count ? peaks[i] : 0
                let peakH = minHeight + CGFloat(min(1, max(0, peak))) * (barMax - minHeight)
                let offset = min(peakH / 2 + capGap + capT / 2, (maxHeight - capT) / 2)
                for sign in [CGFloat(-1), 1] {
                    let capRect = CGRect(x: x, y: midY + sign * offset - capT / 2, width: barWidth, height: capT)
                    ctx.fill(Path(roundedRect: capRect, cornerRadius: min(radius, capT / 2)),
                             with: .color(c.opacity(min(1, opacity + 0.08))))
                }
            }
        }
    }

    /// Solid color, or edges-to-core gradient (lighter in the middle of the bar).
    private func fill(_ c: Color, rect: CGRect, opacity: Double) -> GraphicsContext.Shading {
        guard gradient else { return .color(c.opacity(opacity)) }
        let core = c.mix(with: .white, by: 0.55).opacity(min(1, opacity + 0.08))
        let edge = c.opacity(opacity * 0.85)
        return .linearGradient(
            Gradient(colors: [edge, core, edge]),
            startPoint: CGPoint(x: rect.midX, y: rect.minY),
            endPoint: CGPoint(x: rect.midX, y: rect.maxY)
        )
    }

    // MARK: Wave

    private func drawWave(
        _ ctx: inout GraphicsContext, n: Int, originX: CGFloat, total: CGFloat, midY: CGFloat,
        opacity: Double, palette: [Color]
    ) {
        guard n > 1 else { return }
        // Virtual end points at rest height make the wave taper into a lens shape.
        let rest = minHeight / 2
        let half = [rest]
            + (0..<n).map { (minHeight + CGFloat(min(1, level($0, of: n))) * (maxHeight - minHeight)) / 2 }
            + [rest]
        let count = half.count
        let step = total / CGFloat(count - 1)
        let samplesPerSegment = 6

        // Smooth (Catmull-Rom) interpolation of the half-heights across the points.
        func height(at segment: Int, t: CGFloat) -> CGFloat {
            let p0 = half[max(0, segment - 1)], p1 = half[segment]
            let p2 = half[segment + 1], p3 = half[min(count - 1, segment + 2)]
            let t2 = t * t, t3 = t2 * t
            let v = 0.5 * ((2 * p1) + (-p0 + p2) * t
                + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2
                + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
            return max(rest * 0.5, min(maxHeight / 2, v))
        }

        var top: [CGPoint] = []
        for seg in 0..<(count - 1) {
            for k in 0..<samplesPerSegment {
                let t = CGFloat(k) / CGFloat(samplesPerSegment)
                top.append(CGPoint(x: originX + (CGFloat(seg) + t) * step, y: midY - height(at: seg, t: t)))
            }
        }
        top.append(CGPoint(x: originX + total, y: midY - half[count - 1]))

        var path = Path()
        path.move(to: top[0])
        for p in top.dropFirst() { path.addLine(to: p) }
        for p in top.reversed() { path.addLine(to: CGPoint(x: p.x, y: 2 * midY - p.y)) }
        path.closeSubpath()

        func shading(_ alpha: Double) -> GraphicsContext.Shading {
            guard palette.count > 1 else { return .color(palette[0].opacity(alpha)) }
            let stops = palette.enumerated().map { i, c in
                Gradient.Stop(color: c.opacity(alpha), location: CGFloat(i) / CGFloat(palette.count - 1))
            }
            return .linearGradient(
                Gradient(stops: stops),
                startPoint: CGPoint(x: originX, y: midY), endPoint: CGPoint(x: originX + total, y: midY)
            )
        }
        if glow && isPlaying {
            ctx.stroke(path, with: shading(0.22), style: StrokeStyle(lineWidth: 3.4, lineJoin: .round))
        }
        ctx.fill(path, with: shading(opacity))
    }

    // MARK: Dots

    private func drawDots(
        _ ctx: inout GraphicsContext, n: Int, originX: CGFloat, midY: CGFloat, opacity: Double,
        color: (Int) -> Color
    ) {
        let d = max(1.5, barWidth * 0.72)
        let gapY = max(0.9, spacing * 0.5)
        var rows = max(3, Int((maxHeight + gapY) / (d + gapY)))
        if rows % 2 == 0 { rows -= 1 }
        let halfRows = (rows - 1) / 2

        for i in 0..<n {
            let c = color(i)
            let x = originX + CGFloat(i) * (barWidth + spacing) + (barWidth - d) / 2
            let lit = Int((level(i, of: n) * Double(halfRows + 1)).rounded(.up))
            let peak = showPeakCaps && isPlaying && i < peaks.count
                ? Int((min(1, peaks[i]) * Double(halfRows + 1)).rounded(.up)) : 0

            for step in -halfRows...halfRows {
                let rank = abs(step) + 1
                let isLit = rank <= lit
                let isPeak = peak > 0 && rank == peak && rank > lit
                let y = midY + CGFloat(step) * (d + gapY)
                let rect = CGRect(x: x, y: y - d / 2, width: d, height: d)
                if isLit && glow && isPlaying {
                    ctx.fill(Path(ellipseIn: rect.insetBy(dx: -1.5, dy: -1.5)), with: .color(c.opacity(0.18)))
                }
                let alpha = isLit ? opacity : (isPeak ? min(1, opacity + 0.08) : 0.14)
                ctx.fill(Path(ellipseIn: rect), with: .color(c.opacity(alpha)))
            }
        }
    }
}

/// Capsule background: Liquid Glass (regular / clear) on macOS 26+, or the classic dark fill.
/// Falls back to translucent materials on earlier systems.
struct CapsuleBackground: ViewModifier {
    var style: PillBackground = .glass
    var tint: Color?
    var highlighted: Bool = false

    private static let solidFill = Color(red: 0.14, green: 0.132, blue: 0.125, opacity: 0.90)

    func body(content: Content) -> some View {
        switch style {
        case .transparent:
            // Only a faint plate while the menu is open, so the item still reads as "pressed".
            content.background(
                Capsule(style: .continuous).fill(Color.white.opacity(highlighted ? 0.10 : 0))
            )
        case .solid:
            solidBody(content)
        case .glass, .clearGlass:
            if #available(macOS 26.0, *) {
                // Glass.tint isn't rendered for status items, so lay the artwork tint over the
                // glass as a translucent fill under the content.
                content
                    .background {
                        if let tint {
                            Capsule(style: .continuous).fill(tint.opacity(highlighted ? 0.42 : 0.30))
                        }
                    }
                    .glassEffect(glass, in: Capsule(style: .continuous))
            } else {
                content
                    .background(
                        Capsule(style: .continuous)
                            .fill(style == .clearGlass ? .ultraThinMaterial : .thinMaterial)
                    )
                    .background(Capsule(style: .continuous).fill((tint ?? .clear).opacity(0.30)))
                    .overlay(border)
            }
        }
    }

    @available(macOS 26.0, *)
    private var glass: Glass {
        let base: Glass = style == .clearGlass ? .clear : .regular
        return highlighted && tint == nil ? base.tint(.white.opacity(0.12)) : base
    }

    private func solidBody(_ content: Content) -> some View {
        content
            .background(
                ZStack {
                    Capsule(style: .continuous).fill(Self.solidFill)
                    if let tint {
                        Capsule(style: .continuous).fill(tint.opacity(0.40))
                    }
                }
            )
            .overlay(border)
    }

    private var border: some View {
        Capsule(style: .continuous)
            .strokeBorder(Color.white.opacity(highlighted ? 0.24 : 0.10), lineWidth: 0.5)
    }
}

extension View {
    func capsuleBackground(_ style: PillBackground = .glass, tint: Color? = nil, highlighted: Bool = false) -> some View {
        modifier(CapsuleBackground(style: style, tint: tint, highlighted: highlighted))
    }
}

/// Compact capsule widget rendered directly inside the macOS menu bar `NSStatusItem`.
struct StatusBarPillView: View {
    let controller: VisualizerController
    /// Used to resolve semantic colors (`.primary`) the same way SwiftUI does inside the menu bar.
    @Environment(\.self) private var environment

    var body: some View {
        let m = controller.settings.pillSize.metrics
        GeometryReader { geo in
            // The pill may extend past the 22 pt button into the taller menu bar window
            // (notch displays), but must shrink on shorter menu bars instead of clipping.
            let fit = min(1.0, max(0.5, (controller.menuBarHeight - 2) / m.height))
            pill(m)
                .scaleEffect(fit)
                .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(width: controller.statusItemWidth)
        .contentShape(Rectangle())
    }

    private func pill(_ m: PillMetrics) -> some View {
        let layout = controller.pillLayout
        return HStack(spacing: m.contentSpacing) {
            if controller.settings.artworkOnRight {
                spectrumAndTitle(m, layout)
                if layout.showArtwork { artworkThumbnail(m) }
            } else {
                if layout.showArtwork { artworkThumbnail(m) }
                spectrumAndTitle(m, layout)
            }
        }
        .padding(.leading, layout.leadingPadding)
        .padding(.trailing, layout.trailingPadding)
        .frame(width: layout.width, height: m.height)
        .capsuleBackground(
            controller.settings.pillBackground,
            tint: controller.capsuleTint,
            highlighted: controller.isPopoverOpen
        )
        .animation(.easeInOut(duration: 0.4), value: controller.capsuleTint)
    }

    /// Title and spectrum, ordered to sit between the cover and the capsule's other end.
    @ViewBuilder
    private func spectrumAndTitle(_ m: PillMetrics, _ layout: PillLayout) -> some View {
        if controller.settings.artworkOnRight {
            if layout.showBars { SpectrumHost(controller: controller, width: layout.barsAreaWidth) }
            if layout.showTitle { titleView(m) }
        } else {
            if layout.showTitle { titleView(m) }
            if layout.showBars { SpectrumHost(controller: controller, width: layout.barsAreaWidth) }
        }
    }

    private func titleView(_ m: PillMetrics) -> some View {
        MarqueeLabel(
            text: controller.titleText,
            fontSize: m.titleFontSize,
            width: controller.titleWidth,
            height: m.height,
            textWidth: controller.titleNaturalWidth,
            scrolls: controller.settings.titleScrolls,
            isAnimating: controller.track.state == .playing,
            color: NSColor(cgColor: controller.titleColor.opacity(0.92).resolve(in: environment).cgColor) ?? .white
        )
        .frame(width: controller.titleWidth, height: m.height)
    }

    @ViewBuilder
    private func artworkThumbnail(_ m: PillMetrics) -> some View {
        let shape = controller.settings.artworkShape == .circle
            ? AnyShape(Circle())
            : AnyShape(RoundedRectangle(cornerRadius: m.artwork * 0.3, style: .continuous))
        Group {
            if let artwork = controller.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                ZStack {
                    Color.primary.opacity(0.10)
                    Image(systemName: "music.note")
                        .font(.system(size: m.artwork * 0.48, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: m.artwork, height: m.artwork)
        .clipShape(shape)
    }
}

/// Reads the fast-changing bar levels in its own view so only the spectrum is re-evaluated each
/// frame, not the whole capsule (glass background, cover, title).
struct SpectrumHost: View {
    let controller: VisualizerController
    let width: Double

    var body: some View {
        let m = controller.settings.pillSize.metrics
        let s = controller.settings
        SpectrumView(
            levels: controller.bars,
            peaks: controller.peaks,
            isPlaying: controller.isActivelyVisualizing && controller.bars.contains(where: { $0 > 0.004 })
                || controller.track.state == .playing,
            colors: controller.barColors(count: controller.bars.count),
            style: s.visualStyle,
            shape: s.barShape,
            barWidth: m.effectiveBarWidth(for: s),
            spacing: m.barSpacing,
            minHeight: m.barMinHeight,
            maxHeight: m.barMaxHeight,
            gradient: s.gradientBars,
            glow: s.glowBars,
            showPeakCaps: s.showPeakCaps
        )
        .frame(width: width)
    }
}

/// One-line track title for the capsule, drawn with Core Animation so scrolling runs on the
/// render server instead of re-rendering SwiftUI every frame. Text that doesn't fit scrolls
/// (with a pause at the start of every pass) or is truncated.
struct MarqueeLabel: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let width: Double
    let height: Double
    let textWidth: Double
    let scrolls: Bool
    let isAnimating: Bool
    let color: NSColor

    func makeNSView(context: Context) -> MarqueeLabelView { MarqueeLabelView() }

    func updateNSView(_ view: MarqueeLabelView, context: Context) {
        view.configure(
            text: text, fontSize: fontSize, width: width, height: height, textWidth: textWidth,
            scrolls: scrolls, isAnimating: isAnimating, color: color
        )
    }
}

final class MarqueeLabelView: NSView {
    private let content = CALayer()
    private let first = CATextLayer()
    private let second = CATextLayer()
    private let fade = CAGradientLayer()
    private var applied = ""

    private static let gap: CGFloat = 28
    private static let pointsPerSecond: Double = 28
    private static let startPause: Double = 1.6

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        content.anchorPoint = .zero
        content.addSublayer(first)
        content.addSublayer(second)
        layer?.addSublayer(content)
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func configure(
        text: String, fontSize: Double, width: Double, height: Double, textWidth: Double,
        scrolls: Bool, isAnimating: Bool, color: NSColor
    ) {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        var resolved = color.cgColor
        effectiveAppearance.performAsCurrentDrawingAppearance { resolved = color.cgColor }
        let overflows = textWidth > width + 0.5
        let scrolling = overflows && scrolls
        let key = "\(text)|\(fontSize)|\(width)|\(textWidth)|\(scrolls)|\(isAnimating)|\(resolved.components ?? [])|\(scale)|\(height)"
        guard key != applied else { return }
        applied = key

        let font = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        let y = max(0, (CGFloat(height) - lineHeight) / 2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in [first, second] {
            layer.string = text
            layer.font = font
            layer.fontSize = fontSize
            layer.foregroundColor = resolved
            layer.contentsScale = scale
            layer.alignmentMode = .left
            layer.truncationMode = scrolling ? .none : .end
            layer.isWrapped = false
        }
        let w = max(textWidth, width)
        first.frame = CGRect(x: 0, y: y, width: scrolling ? w : width, height: lineHeight)
        second.frame = CGRect(x: w + Self.gap, y: y, width: w, height: lineHeight)
        second.isHidden = !scrolling
        content.frame = CGRect(x: 0, y: 0, width: 2 * w + Self.gap, height: CGFloat(height))

        // Soft fade on both ends only while scrolling.
        if scrolling {
            let edge = NSNumber(value: min(0.2, 10 / max(width, 1)))
            fade.locations = [0, edge, NSNumber(value: 1 - edge.doubleValue), 1]
            fade.frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
            layer?.mask = fade
        } else {
            layer?.mask = nil
        }

        content.removeAnimation(forKey: "scroll")
        content.position = .zero
        if scrolling && isAnimating {
            let distance = Double(w + Self.gap)
            let travel = distance / Self.pointsPerSecond
            let total = Self.startPause + travel
            let anim = CAKeyframeAnimation(keyPath: "position.x")
            anim.values = [0, 0, -distance]
            anim.keyTimes = [0, NSNumber(value: Self.startPause / total), 1]
            anim.duration = total
            anim.repeatCount = .infinity
            anim.calculationMode = .linear
            anim.isRemovedOnCompletion = false
            content.add(anim, forKey: "scroll")
        }
        CATransaction.commit()
    }
}
