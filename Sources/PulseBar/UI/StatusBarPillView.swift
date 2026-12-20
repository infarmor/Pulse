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

/// Reusable equalizer view shared by the menu bar pill: bars with an optional gradient, glow and
/// falling peak caps.
struct EqualizerBarsView: View {
    let levels: [Double]
    var peaks: [Double] = []
    let isPlaying: Bool
    var barWidth: CGFloat = 1.8
    var spacing: CGFloat = 1.4
    var minHeight: CGFloat = 2.4
    var maxHeight: CGFloat = 12.6
    var activeOpacity: Double = 0.78
    var idleOpacity: Double = 0.40
    var color: Color = .white
    var shape: BarShape = .rounded
    var gradient = false
    var glow = false
    var showPeakCaps = false

    /// Gentle bell shape shown while paused so the pill never looks empty.
    private func restingLevel(_ index: Int, of count: Int) -> Double {
        guard count > 1 else { return 0 }
        let t = Double(index) / Double(count - 1)
        return 0.08 * pow(max(0, sin(Double.pi * t)), 1.5)
    }

    private var capThickness: CGFloat { max(1.4, barWidth * 0.55) }
    private let capGap: CGFloat = 1.6

    var body: some View {
        let count = levels.count
        // Leave room above/below the bars for the caps so they never clip.
        let barMax = showPeakCaps ? maxHeight - 2 * (capThickness + capGap) : maxHeight
        let opacity = isPlaying ? activeOpacity : idleOpacity

        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<count, id: \.self) { index in
                let level = levels[index]
                let effective = max(level, isPlaying ? 0.02 : restingLevel(index, of: count))
                let height = minHeight + CGFloat(min(1.0, max(0.0, effective))) * (barMax - minHeight)

                ZStack {
                    barShape(height: height, opacity: opacity)
                    if showPeakCaps && isPlaying {
                        let peak = index < peaks.count ? peaks[index] : 0
                        let peakHeight = minHeight + CGFloat(min(1.0, max(0.0, peak))) * (barMax - minHeight)
                        let offset = min(peakHeight / 2 + capGap + capThickness / 2, (maxHeight - capThickness) / 2)
                        cap(opacity: opacity).offset(y: -offset)
                        cap(opacity: opacity).offset(y: offset)
                    }
                }
                .frame(width: barWidth, height: maxHeight)
            }
        }
        .frame(height: maxHeight, alignment: .center)
        .shadow(color: color.opacity(glow && isPlaying ? 0.6 : 0), radius: 3.5)
        .animation(.easeInOut(duration: 0.4), value: color)
        .animation(.easeInOut(duration: 0.3), value: isPlaying)
    }

    private func barShape(height: CGFloat, opacity: Double) -> some View {
        fillShape
            .fill(fill(opacity: opacity))
            .frame(width: barWidth, height: height)
    }

    private func cap(opacity: Double) -> some View {
        fillShape
            .fill(color.opacity(min(1, opacity + 0.08)))
            .frame(width: barWidth, height: capThickness)
    }

    private var fillShape: AnyShape {
        switch shape {
        case .rounded: return AnyShape(Capsule(style: .continuous))
        case .square: return AnyShape(RoundedRectangle(cornerRadius: min(1, barWidth / 3), style: .continuous))
        case .line: return AnyShape(Rectangle())
        }
    }

    /// Solid color, or edges-to-core gradient (lighter in the middle of each bar).
    private func fill(opacity: Double) -> AnyShapeStyle {
        guard gradient else { return AnyShapeStyle(color.opacity(opacity)) }
        let core = color.mix(with: .white, by: 0.55).opacity(min(1, opacity + 0.08))
        let edge = color.opacity(opacity * 0.85)
        return AnyShapeStyle(LinearGradient(colors: [edge, core, edge], startPoint: .top, endPoint: .bottom))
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
        HStack(spacing: m.contentSpacing) {
            artworkThumbnail(m)
            if controller.titleWidth > 0 {
                MarqueeText(
                    text: controller.titleText,
                    fontSize: m.titleFontSize,
                    width: controller.titleWidth,
                    textWidth: controller.titleNaturalWidth,
                    scrolls: controller.settings.titleScrolls,
                    isAnimating: controller.track.state == .playing,
                    color: controller.titleColor
                )
                .transition(.opacity)
            }
            EqualizerBarsView(
                levels: controller.bars,
                peaks: controller.peaks,
                isPlaying: controller.isActivelyVisualizing && controller.bars.contains(where: { $0 > 0.004 })
                    || controller.track.state == .playing,
                barWidth: m.effectiveBarWidth(for: controller.settings),
                spacing: m.barSpacing,
                minHeight: m.barMinHeight,
                maxHeight: m.barMaxHeight,
                activeOpacity: 0.92,
                idleOpacity: 0.45,
                color: controller.barColor,
                shape: controller.settings.barShape,
                gradient: controller.settings.gradientBars,
                glow: controller.settings.glowBars,
                showPeakCaps: controller.settings.showPeakCaps
            )
            .frame(maxWidth: .infinity)
        }
        .padding(.leading, m.artworkInset)
        .padding(.trailing, m.trailingPadding)
        .frame(width: m.width + controller.pillExtraWidth, height: m.height)
        .capsuleBackground(
            controller.settings.pillBackground,
            tint: controller.capsuleTint,
            highlighted: controller.isPopoverOpen
        )
        .animation(.easeInOut(duration: 0.4), value: controller.capsuleTint)
        .animation(.easeInOut(duration: 0.25), value: controller.titleText)
    }

    @ViewBuilder
    private func artworkThumbnail(_ m: PillMetrics) -> some View {
        Group {
            if let artwork = controller.artwork {
                Image(nsImage: artwork)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .transition(.opacity)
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
        .clipShape(Circle())
        .animation(.easeInOut(duration: 0.2), value: controller.track.trackKey)
    }
}


/// One-line track title for the capsule. Text that doesn't fit scrolls (or is truncated), with a
/// short pause at the start of every pass.
struct MarqueeText: View {
    let text: String
    let fontSize: Double
    /// Visible width of the title area.
    let width: Double
    /// Natural width of `text`; when larger than `width` the text overflows.
    let textWidth: Double
    let scrolls: Bool
    let isAnimating: Bool
    var color: Color = .primary

    @State private var offset: CGFloat = 0

    private static let gap: CGFloat = 28
    private static let pointsPerSecond: Double = 28
    private static let startPause: Double = 1.6

    private var overflows: Bool { textWidth > width + 0.5 }
    private var font: Font { .system(size: fontSize, weight: .medium) }

    private struct ScrollKey: Equatable {
        var text: String
        var width: Double
        var active: Bool
    }

    var body: some View {
        Group {
            if overflows && scrolls {
                HStack(spacing: Self.gap) {
                    label
                    label
                }
                .fixedSize()
                .offset(x: offset)
                .frame(width: width, alignment: .leading)
                .clipped()
                .mask(edgeFade)
                .task(id: ScrollKey(text: text, width: width, active: isAnimating)) {
                    await scroll()
                }
            } else {
                label
                    .truncationMode(.tail)
                    .frame(width: width, alignment: .leading)
            }
        }
        .foregroundStyle(color.opacity(0.92))
        .animation(.easeInOut(duration: 0.4), value: color)
        .accessibilityLabel(text)
    }

    private var label: some View {
        Text(text)
            .font(font)
            .lineLimit(1)
    }

    /// Soft fade on both ends so scrolling text doesn't get cut off hard.
    private var edgeFade: some View {
        let fade = min(0.2, 10 / max(width, 1))
        return LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: fade),
                .init(color: .black, location: 1 - fade),
                .init(color: .clear, location: 1)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    @MainActor
    private func scroll() async {
        withTransaction(Transaction(animation: nil)) { offset = 0 }
        guard isAnimating else { return }
        let distance = textWidth + Self.gap
        let duration = distance / Self.pointsPerSecond
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(Self.startPause))
            if Task.isCancelled { break }
            withAnimation(.linear(duration: duration)) { offset = -distance }
            try? await Task.sleep(for: .seconds(duration))
            if Task.isCancelled { break }
            withTransaction(Transaction(animation: nil)) { offset = 0 }
        }
        withTransaction(Transaction(animation: nil)) { offset = 0 }
    }
}
