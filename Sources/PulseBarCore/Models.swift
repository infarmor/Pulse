import Foundation

/// Playback state of Apple Music.
public enum PlaybackState: String, Sendable, Equatable, Codable {
    case stopped
    case playing
    case paused
}

/// Snapshot of the active Apple Music track and playback status.
public struct TrackInfo: Sendable, Equatable {
    public var title: String
    public var artist: String
    public var album: String
    public var duration: TimeInterval
    public var position: TimeInterval
    public var soundVolume: Int
    public var state: PlaybackState
    public var isMusicRunning: Bool

    public init(
        title: String = "",
        artist: String = "",
        album: String = "",
        duration: TimeInterval = 0,
        position: TimeInterval = 0,
        soundVolume: Int = 100,
        state: PlaybackState = .stopped,
        isMusicRunning: Bool = false
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = max(0, duration)
        self.position = max(0, position)
        self.soundVolume = max(0, min(100, soundVolume))
        self.state = state
        self.isMusicRunning = isMusicRunning
    }

    public static let empty = TrackInfo()

    /// Stable identifier for caching artwork across play/pause updates of the same track.
    public var trackKey: String {
        guard !title.isEmpty || !artist.isEmpty || !album.isEmpty else {
            return ""
        }
        return "\(artist)\u{1F}\(album)\u{1F}\(title)"
    }

    public var hasTrackMetadata: Bool {
        !title.isEmpty && state != .stopped
    }
}

/// What (if anything) the menu bar capsule shows next to the artwork.
public enum TitleDisplay: String, CaseIterable, Codable, Sendable, Identifiable {
    case off
    case title
    case artistAndTitle

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .off: return "Выкл"
        case .title: return "Название"
        case .artistAndTitle: return "Исполнитель – Название"
        }
    }
}

extension TrackInfo {
    /// Text shown in the capsule for the given display mode; empty when nothing should be shown.
    public func capsuleText(for display: TitleDisplay) -> String {
        guard display != .off, hasTrackMetadata else { return "" }
        if display == .artistAndTitle, !artist.isEmpty {
            return "\(artist) – \(title)"
        }
        return title
    }
}

/// Visual arrangement of the 6 frequency bars inside the pill.
public enum EqualizerStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case island
    case classic

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .island:
            return "Остров"
        case .classic:
            return "Спектр"
        }
    }
}

/// Shape of the individual equalizer bars.
public enum BarShape: String, CaseIterable, Codable, Sendable, Identifiable {
    case rounded
    case square
    case line

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .rounded: return "Круглые"
        case .square: return "Квадратные"
        case .line: return "Линии"
        }
    }
}

/// How the spectrum is drawn.
public enum VisualStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case bars
    case wave
    case dots

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .bars: return "Полосы"
        case .wave: return "Волна"
        case .dots: return "Точки"
        }
    }
}

/// Shape of the cover thumbnail in the capsule.
public enum ArtworkShape: String, CaseIterable, Codable, Sendable, Identifiable {
    case circle
    case rounded

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .circle: return "Круг"
        case .rounded: return "Скруглённая"
        }
    }
}

/// Where the spectrum gets its color.
public enum BarColorMode: String, CaseIterable, Codable, Sendable, Identifiable {
    /// Cover color when "match cover" is on, otherwise the menu bar's own color.
    case auto
    case custom
    /// Smooth blend from the first to the second color, left to right.
    case duo
    /// A hue per bar, warm (bass) to cool (treble).
    case rainbow

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .auto: return "Авто"
        case .custom: return "Свой цвет"
        case .duo: return "Два цвета"
        case .rainbow: return "Радуга"
        }
    }
}

/// Preset swatches and hex helpers for custom colors.
public enum BarPalette {
    public static let swatches: [String] = [
        "#FF375F", "#FF9F0A", "#FFD60A", "#30D158", "#64D2FF", "#0A84FF", "#BF5AF2", "#FFFFFF"
    ]

    /// Parses `#RRGGBB` (the `#` is optional) into 0...1 components.
    public static func components(fromHex hex: String) -> (red: Double, green: Double, blue: Double)? {
        var text = hex.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }
}

/// How quickly the bars react and fall back.
public enum MotionStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case smooth
    case balanced
    case snappy

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .smooth: return "Плавное"
        case .balanced: return "Баланс"
        case .snappy: return "Резкое"
        }
    }

    /// Time constant (seconds) for bars rising.
    public var attackTime: Double {
        switch self {
        case .smooth: return 0.050
        case .balanced: return 0.030
        case .snappy: return 0.016
        }
    }

    /// Time constant (seconds) for bars falling.
    public var decayTime: Double {
        switch self {
        case .smooth: return 0.240
        case .balanced: return 0.145
        case .snappy: return 0.085
        }
    }
}

/// Size preset of the menu bar capsule.
public enum PillSize: String, CaseIterable, Codable, Sendable, Identifiable {
    case compact
    case regular
    case large

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .compact: return "S"
        case .regular: return "M"
        case .large: return "L"
        }
    }

    public var metrics: PillMetrics {
        switch self {
        case .compact:
            return PillMetrics(
                statusItemWidth: 66, width: 64, height: 24, artwork: 18,
                contentSpacing: 7, trailingPadding: 9,
                barWidth: 2.6, barSpacing: 2.0, barMinHeight: 3, barMaxHeight: 13,
                titleFontSize: 10
            )
        case .regular:
            return PillMetrics(
                statusItemWidth: 78, width: 76, height: 28, artwork: 22,
                contentSpacing: 8, trailingPadding: 11,
                barWidth: 3.0, barSpacing: 2.4, barMinHeight: 3.5, barMaxHeight: 16,
                titleFontSize: 11
            )
        case .large:
            return PillMetrics(
                statusItemWidth: 92, width: 90, height: 32, artwork: 26,
                contentSpacing: 9, trailingPadding: 13,
                barWidth: 3.6, barSpacing: 2.8, barMinHeight: 4, barMaxHeight: 19,
                titleFontSize: 12
            )
        }
    }
}

/// Background material of the menu bar capsule.
public enum PillBackground: String, CaseIterable, Codable, Sendable, Identifiable {
    case glass
    case clearGlass
    case solid
    /// No capsule at all: just the artwork, title and bars on the bare menu bar.
    case transparent

    public var id: String { rawValue }

    public var localizedName: String {
        switch self {
        case .glass: return "Стекло"
        case .clearGlass: return "Прозрачное"
        case .solid: return "Тёмное"
        case .transparent: return "Без фона"
        }
    }
}

/// Layout numbers (in points) for one `PillSize`.
public struct PillMetrics: Sendable, Equatable {
    public let statusItemWidth: Double
    public let width: Double
    public let height: Double
    /// Circular artwork diameter; inset so it sits concentric with the capsule's end.
    public let artwork: Double
    public let contentSpacing: Double
    public let trailingPadding: Double
    public let barWidth: Double
    public let barSpacing: Double
    public let barMinHeight: Double
    public let barMaxHeight: Double
    /// Font size of the track title shown beside the artwork.
    public let titleFontSize: Double

    /// Equal inset on top, bottom, and leading edge so the round artwork is concentric with the capsule.
    public var artworkInset: Double { (height - artwork) / 2 }
}

extension PillMetrics {
    /// Drawn width of one bar for the given settings (thickness and shape applied).
    public func effectiveBarWidth(for settings: VisualizerSettings) -> Double {
        let shapeFactor = settings.barShape == .line ? 0.5 : 1.0
        return max(1.2, barWidth * settings.barThickness * shapeFactor)
    }

    /// Total width of all bars including gaps.
    public func barsWidth(for settings: VisualizerSettings) -> Double {
        let n = Double(settings.barCount)
        return n * effectiveBarWidth(for: settings) + (n - 1) * barSpacing
    }

    /// How much wider (or narrower) the bars are than the 6 default bars the layout was tuned for.
    public func barsExtraWidth(for settings: VisualizerSettings) -> Double {
        barsWidth(for: settings) - (6 * barWidth + 5 * barSpacing)
    }
}

/// Resolved layout of the capsule contents for one set of settings.
public struct PillLayout: Sendable, Equatable {
    public let showArtwork: Bool
    public let showTitle: Bool
    public let showBars: Bool
    public let leadingPadding: Double
    public let trailingPadding: Double
    /// Width of the spectrum area (fixed, centered content).
    public let barsAreaWidth: Double
    /// Total capsule width.
    public let width: Double
}

extension PillMetrics {
    /// Width of the spectrum area in the default layout (6 default bars).
    public var baseBarsArea: Double {
        width - artworkInset - artwork - contentSpacing - trailingPadding
    }

    /// Lays out artwork, title and spectrum. Never returns an empty capsule: if everything
    /// else is hidden, the spectrum stays visible.
    public func layout(settings: VisualizerSettings, titleWidth: Double) -> PillLayout {
        let showTitle = titleWidth > 0
        let showArtwork = settings.showArtwork
        let showBars = settings.showBars || (!showArtwork && !showTitle)
        let barsArea = baseBarsArea + barsExtraWidth(for: settings)

        var content = 0.0
        var count = 0
        if showArtwork { content += artwork; count += 1 }
        if showTitle { content += titleWidth; count += 1 }
        if showBars { content += barsArea; count += 1 }

        let lead = (showArtwork && !settings.artworkOnRight) ? artworkInset : trailingPadding
        let trail = (showArtwork && settings.artworkOnRight) ? artworkInset : trailingPadding
        let total = lead + content + contentSpacing * Double(max(0, count - 1)) + trail
        return PillLayout(
            showArtwork: showArtwork, showTitle: showTitle, showBars: showBars,
            leadingPadding: lead, trailingPadding: trail, barsAreaWidth: barsArea, width: total
        )
    }
}

/// Health state of the CoreAudio process tap stream.
public enum AudioTapStatus: Equatable, Sendable {
    case idle
    case starting
    case running
    case silentSuspectedPermission
    case failed(String)

    public var needsAttention: Bool {
        switch self {
        case .silentSuspectedPermission, .failed:
            return true
        case .idle, .starting, .running:
            return false
        }
    }
}

/// Persisted user preferences for PulseBar.
public struct VisualizerSettings: Codable, Equatable, Sendable {
    public var equalizerStyle: EqualizerStyle
    public var onlyWhenMusicPlaying: Bool
    public var hidePillWhenStopped: Bool
    public var sensitivity: Double
    public var pillSize: PillSize
    /// Tint equalizer bars with the dominant color of the album artwork.
    public var tintBarsWithArtwork: Bool
    public var pillBackground: PillBackground
    /// Tint the capsule background with the artwork color.
    public var tintGlassWithArtwork: Bool
    /// Show the track name (optionally with the artist) between the artwork and the bars.
    public var titleDisplay: TitleDisplay
    /// Maximum width (pt) of the title; longer text scrolls or is truncated.
    public var titleMaxWidth: Double
    /// Scroll titles that don't fit instead of truncating them.
    public var titleScrolls: Bool
    /// Color the title with the artwork's dominant color.
    public var tintTitleWithArtwork: Bool

    public static let titleWidthRange: ClosedRange<Double> = 60...240
    public static let barThicknessRange: ClosedRange<Double> = 0.6...1.6
    public static let barCountOptions = [6, 8, 10, 12]
    /// Spectrum refresh rates (frames per second). Lower = less CPU.
    public static let frameRateOptions = [20, 30, 50]

    public var visualStyle: VisualStyle
    public var showArtwork: Bool
    public var artworkShape: ArtworkShape
    /// Put the cover at the right end of the capsule instead of the left.
    public var artworkOnRight: Bool
    public var showBars: Bool
    public var barColorMode: BarColorMode
    public var barColorHex: String
    public var barColor2Hex: String
    public var frameRate: Int

    /// Number of equalizer bars.
    public var barCount: Int
    public var barShape: BarShape
    /// Multiplier for the bar width (1 = the size preset's default).
    public var barThickness: Double
    /// Fade bars from the edges to a lighter core.
    public var gradientBars: Bool
    /// Soft glow behind the bars while playing.
    public var glowBars: Bool
    /// Little falling markers above the bars, like a hardware spectrum analyzer.
    public var showPeakCaps: Bool
    public var motion: MotionStyle

    public init(
        equalizerStyle: EqualizerStyle = .island,
        onlyWhenMusicPlaying: Bool = true,
        hidePillWhenStopped: Bool = false,
        sensitivity: Double = 1.0,
        pillSize: PillSize = .regular,
        tintBarsWithArtwork: Bool = true,
        pillBackground: PillBackground = .glass,
        tintGlassWithArtwork: Bool = false,
        titleDisplay: TitleDisplay = .off,
        titleMaxWidth: Double = 100,
        titleScrolls: Bool = true,
        tintTitleWithArtwork: Bool = false,
        barCount: Int = 6,
        barShape: BarShape = .rounded,
        barThickness: Double = 1.0,
        gradientBars: Bool = false,
        glowBars: Bool = false,
        showPeakCaps: Bool = false,
        motion: MotionStyle = .balanced,
        visualStyle: VisualStyle = .bars,
        showArtwork: Bool = true,
        artworkShape: ArtworkShape = .circle,
        artworkOnRight: Bool = false,
        showBars: Bool = true,
        barColorMode: BarColorMode = .auto,
        barColorHex: String = "#0A84FF",
        barColor2Hex: String = "#BF5AF2",
        frameRate: Int = 30
    ) {
        self.equalizerStyle = equalizerStyle
        self.onlyWhenMusicPlaying = onlyWhenMusicPlaying
        self.hidePillWhenStopped = hidePillWhenStopped
        self.sensitivity = min(1.8, max(0.5, sensitivity))
        self.pillSize = pillSize
        self.tintBarsWithArtwork = tintBarsWithArtwork
        self.pillBackground = pillBackground
        self.tintGlassWithArtwork = tintGlassWithArtwork
        self.titleDisplay = titleDisplay
        self.titleMaxWidth = min(Self.titleWidthRange.upperBound, max(Self.titleWidthRange.lowerBound, titleMaxWidth))
        self.titleScrolls = titleScrolls
        self.tintTitleWithArtwork = tintTitleWithArtwork
        self.barCount = min(16, max(4, barCount))
        self.barShape = barShape
        self.barThickness = min(Self.barThicknessRange.upperBound, max(Self.barThicknessRange.lowerBound, barThickness))
        self.gradientBars = gradientBars
        self.glowBars = glowBars
        self.showPeakCaps = showPeakCaps
        self.motion = motion
        self.visualStyle = visualStyle
        self.showArtwork = showArtwork
        self.artworkShape = artworkShape
        self.artworkOnRight = artworkOnRight
        self.showBars = showBars
        self.barColorMode = barColorMode
        self.barColorHex = BarPalette.components(fromHex: barColorHex) == nil ? "#0A84FF" : barColorHex
        self.barColor2Hex = BarPalette.components(fromHex: barColor2Hex) == nil ? "#BF5AF2" : barColor2Hex
        self.frameRate = Self.frameRateOptions.contains(frameRate) ? frameRate : 30
    }

    private enum CodingKeys: String, CodingKey {
        case equalizerStyle, onlyWhenMusicPlaying, hidePillWhenStopped, sensitivity, pillSize
        case tintBarsWithArtwork, pillBackground, tintGlassWithArtwork
        case titleDisplay, titleMaxWidth, titleScrolls, tintTitleWithArtwork
        case barCount, barShape, barThickness, gradientBars, glowBars, showPeakCaps, motion
        case visualStyle, showArtwork, artworkShape, artworkOnRight, showBars
        case barColorMode, barColorHex, barColor2Hex, frameRate
    }

    /// Tolerates settings saved by older versions (missing keys fall back to defaults).
    public init(from decoder: Decoder) throws {
        let defaults = VisualizerSettings()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            equalizerStyle: (try? c.decodeIfPresent(EqualizerStyle.self, forKey: .equalizerStyle)) ?? defaults.equalizerStyle,
            onlyWhenMusicPlaying: (try? c.decodeIfPresent(Bool.self, forKey: .onlyWhenMusicPlaying)) ?? defaults.onlyWhenMusicPlaying,
            hidePillWhenStopped: (try? c.decodeIfPresent(Bool.self, forKey: .hidePillWhenStopped)) ?? defaults.hidePillWhenStopped,
            sensitivity: (try? c.decodeIfPresent(Double.self, forKey: .sensitivity)) ?? defaults.sensitivity,
            pillSize: (try? c.decodeIfPresent(PillSize.self, forKey: .pillSize)) ?? defaults.pillSize,
            tintBarsWithArtwork: (try? c.decodeIfPresent(Bool.self, forKey: .tintBarsWithArtwork))
                ?? defaults.tintBarsWithArtwork,
            pillBackground: (try? c.decodeIfPresent(PillBackground.self, forKey: .pillBackground))
                ?? defaults.pillBackground,
            tintGlassWithArtwork: (try? c.decodeIfPresent(Bool.self, forKey: .tintGlassWithArtwork))
                ?? defaults.tintGlassWithArtwork,
            titleDisplay: (try? c.decodeIfPresent(TitleDisplay.self, forKey: .titleDisplay)) ?? defaults.titleDisplay,
            titleMaxWidth: (try? c.decodeIfPresent(Double.self, forKey: .titleMaxWidth)) ?? defaults.titleMaxWidth,
            titleScrolls: (try? c.decodeIfPresent(Bool.self, forKey: .titleScrolls)) ?? defaults.titleScrolls,
            tintTitleWithArtwork: (try? c.decodeIfPresent(Bool.self, forKey: .tintTitleWithArtwork))
                ?? defaults.tintTitleWithArtwork,
            barCount: (try? c.decodeIfPresent(Int.self, forKey: .barCount)) ?? defaults.barCount,
            barShape: (try? c.decodeIfPresent(BarShape.self, forKey: .barShape)) ?? defaults.barShape,
            barThickness: (try? c.decodeIfPresent(Double.self, forKey: .barThickness)) ?? defaults.barThickness,
            gradientBars: (try? c.decodeIfPresent(Bool.self, forKey: .gradientBars)) ?? defaults.gradientBars,
            glowBars: (try? c.decodeIfPresent(Bool.self, forKey: .glowBars)) ?? defaults.glowBars,
            showPeakCaps: (try? c.decodeIfPresent(Bool.self, forKey: .showPeakCaps)) ?? defaults.showPeakCaps,
            motion: (try? c.decodeIfPresent(MotionStyle.self, forKey: .motion)) ?? defaults.motion,
            visualStyle: (try? c.decodeIfPresent(VisualStyle.self, forKey: .visualStyle)) ?? defaults.visualStyle,
            showArtwork: (try? c.decodeIfPresent(Bool.self, forKey: .showArtwork)) ?? defaults.showArtwork,
            artworkShape: (try? c.decodeIfPresent(ArtworkShape.self, forKey: .artworkShape)) ?? defaults.artworkShape,
            artworkOnRight: (try? c.decodeIfPresent(Bool.self, forKey: .artworkOnRight)) ?? defaults.artworkOnRight,
            showBars: (try? c.decodeIfPresent(Bool.self, forKey: .showBars)) ?? defaults.showBars,
            barColorMode: (try? c.decodeIfPresent(BarColorMode.self, forKey: .barColorMode)) ?? defaults.barColorMode,
            barColorHex: (try? c.decodeIfPresent(String.self, forKey: .barColorHex)) ?? defaults.barColorHex,
            barColor2Hex: (try? c.decodeIfPresent(String.self, forKey: .barColor2Hex)) ?? defaults.barColor2Hex,
            frameRate: (try? c.decodeIfPresent(Int.self, forKey: .frameRate)) ?? defaults.frameRate
        )
    }
}

/// Formats seconds into `m:ss` or `h:mm:ss` for player scrubbers.
public func formatPlaybackTime(_ seconds: TimeInterval) -> String {
    guard seconds.isFinite, seconds > 0 else {
        return "0:00"
    }
    let totalSeconds = Int(seconds.rounded(.down))
    let hours = totalSeconds / 3600
    let minutes = (totalSeconds % 3600) / 60
    let secs = totalSeconds % 60
    if hours > 0 {
        return String(format: "%d:%02d:%02d", hours, minutes, secs)
    }
    return String(format: "%d:%02d", minutes, secs)
}
