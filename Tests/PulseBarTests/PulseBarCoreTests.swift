import Foundation
@testable import PulseBarCore
import Testing

@Suite("PulseBarCore Tests")
struct PulseBarCoreTests {
    @Test("AudioRingBuffer handles wrap-around and preserves latest samples")
    func ringBufferWrapAround() {
        let ring = AudioRingBuffer(capacity: 2_048)
        let chunkA = (0..<1_500).map { Float($0) * 0.001 }
        let chunkB = (1_500..<2_600).map { Float($0) * 0.001 }

        chunkA.withUnsafeBufferPointer { ring.write($0) }
        chunkB.withUnsafeBufferPointer { ring.write($0) }

        var out: [Float] = []
        let stats = ring.copyLatest(1_024, into: &out)
        #expect(out.count == 1_024)
        #expect(stats.totalCallbacks == 2)
        #expect(stats.nonZeroCallbacks == 2)
        #expect(abs(out.last! - Float(2_599) * 0.001) < 1e-5)
        #expect(abs(out.first! - Float(2_600 - 1_024) * 0.001) < 1e-5)
    }

    @Test("AudioRingBuffer detects zero-only callbacks cleanly")
    func ringBufferZeroTelemetry() {
        let ring = AudioRingBuffer(capacity: 2_048)
        let zeros = [Float](repeating: 0, count: 512)
        zeros.withUnsafeBufferPointer { ring.write($0) }
        zeros.withUnsafeBufferPointer { ring.write($0) }

        var out: [Float] = []
        let stats = ring.copyLatest(512, into: &out)
        #expect(stats.totalCallbacks == 2)
        #expect(stats.nonZeroCallbacks == 0)
        #expect(stats.rms == 0)
    }

    @Test("SpectrumAnalyzer responds to bass vs treble sine waves and decays when inactive")
    func spectrumAnalyzerFrequencyResponseAndDecay() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        let sampleRate = 48_000.0

        func sineSamples(frequency: Double) -> [Float] {
            (0..<2_048).map { i in
                0.5 * sinf(Float(2.0 * Double.pi * frequency * Double(i) / sampleRate))
            }
        }

        let bassSamples = sineSamples(frequency: 170.0)
        var bassBars: [Double] = []
        for _ in 0..<15 {
            bassBars = analyzer.process(
                samples: bassSamples,
                sampleRate: sampleRate,
                isActive: true,
                style: .classic,
                sensitivity: 1.0,
                deltaTime: 0.02
            )
        }
        #expect(bassBars.count == 6)
        #expect(bassBars[1] > bassBars[5])
        #expect(bassBars[1] > 0.3)

        analyzer.reset()
        let trebleSamples = sineSamples(frequency: 2_600.0)
        var trebleBars: [Double] = []
        for _ in 0..<15 {
            trebleBars = analyzer.process(
                samples: trebleSamples,
                sampleRate: sampleRate,
                isActive: true,
                style: .classic,
                sensitivity: 1.0,
                deltaTime: 0.02
            )
        }
        #expect(trebleBars[4] > trebleBars[0])
        #expect(trebleBars[4] > 0.3)

        // Inactive frames should smoothly settle back to rest.
        for _ in 0..<80 {
            _ = analyzer.process(
                samples: trebleSamples,
                sampleRate: sampleRate,
                isActive: false,
                style: .island,
                sensitivity: 1.0,
                deltaTime: 0.02
            )
        }
        #expect(analyzer.isSettledAtRest)
    }

    @Test("SpectrumAnalyzer island style keeps balanced envelope for bass-heavy input")
    func spectrumAnalyzerIslandEnvelope() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        let sampleRate = 48_000.0
        let mixSamples = (0..<2_048).map { i -> Float in
            let t = Double(i) / sampleRate
            return 0.4 * sinf(Float(2.0 * .pi * 160.0 * t))
                + 0.35 * sinf(Float(2.0 * .pi * 950.0 * t))
                + 0.15 * sinf(Float(2.0 * .pi * 6_000.0 * t))
        }

        var bars: [Double] = []
        for _ in 0..<20 {
            bars = analyzer.process(
                samples: mixSamples,
                sampleRate: sampleRate,
                isActive: true,
                style: .island,
                sensitivity: 1.0,
                deltaTime: 0.02
            )
        }
        #expect(bars[2] > bars[0])
        #expect(bars[3] > bars[5])
    }

    @Test("SettingsStore round-trips preferences")
    func settingsRoundTrip() {
        let suiteName = "dev.pulsebar.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = SettingsStore(defaults: defaults)
        let expected = VisualizerSettings(
            equalizerStyle: .classic,
            onlyWhenMusicPlaying: false,
            hidePillWhenStopped: true,
            sensitivity: 1.35
        )
        store.save(expected)
        let loaded = store.load()
        #expect(loaded == expected)
    }

    @Test("formatPlaybackTime formats minutes and hours")
    func timeFormatting() {
        #expect(formatPlaybackTime(0) == "0:00")
        #expect(formatPlaybackTime(65) == "1:05")
        #expect(formatPlaybackTime(3661) == "1:01:01")
    }

    @Test("SpectrumAnalyzer stays lively for quiet post-volume input (-45 dBFS)")
    func spectrumAnalyzerQuietInput() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        let sampleRate = 48_000.0
        let quiet = (0..<2_048).map { i -> Float in
            0.005 * sinf(Float(2.0 * .pi * 170.0 * Double(i) / sampleRate))
        }
        var bars: [Double] = []
        // ~5 s of audio: AGC releases from its start level down to the quiet signal.
        for _ in 0..<250 {
            bars = analyzer.process(
                samples: quiet,
                sampleRate: sampleRate,
                isActive: true,
                style: .classic,
                sensitivity: 1.0,
                deltaTime: 0.02
            )
        }
        #expect(bars[1] > 0.6, "bars: \(bars)")
        #expect(bars[1] > bars[5])
    }

    @Test("Settings saved by older versions still decode")
    func legacySettingsDecode() throws {
        let json = #"{"equalizerStyle":"classic","onlyWhenMusicPlaying":false,"hidePillWhenStopped":true,"sensitivity":1.2}"#
        let decoded = try JSONDecoder().decode(VisualizerSettings.self, from: Data(json.utf8))
        #expect(decoded.equalizerStyle == .classic)
        #expect(decoded.onlyWhenMusicPlaying == false)
        #expect(decoded.pillSize == .regular)
        #expect(decoded.tintBarsWithArtwork == true)
        #expect(decoded.titleDisplay == .off)
        #expect(decoded.titleMaxWidth == 100)
    }

    @Test("Title settings round-trip and clamp the width")
    func titleSettings() {
        let settings = VisualizerSettings(
            titleDisplay: .artistAndTitle, titleMaxWidth: 999, titleScrolls: false, tintTitleWithArtwork: true
        )
        #expect(settings.titleMaxWidth == VisualizerSettings.titleWidthRange.upperBound)
        let data = try! JSONEncoder().encode(settings)
        #expect(try! JSONDecoder().decode(VisualizerSettings.self, from: data) == settings)
    }

    @Test("Analyzer supports 4-16 bars with ordered, non-overlapping log bands")
    func variableBarCount() {
        for count in [4, 6, 8, 10, 12, 16] {
            let ranges = SpectrumAnalyzer.bandRanges(count: count)
            #expect(ranges.count == count)
            #expect(zip(ranges, ranges.dropFirst()).allSatisfy { $0.high <= $1.low + 0.001 || count == 6 })
            #expect(SpectrumAnalyzer.tiltGains(count: count).count == count)
            let slots = SpectrumAnalyzer.islandSlots(count: count)
            #expect(Set(slots) == Set(0..<count), "slots: \(slots)")
            #expect(SpectrumAnalyzer.islandScales(count: count).allSatisfy { $0 >= 0.6 && $0 <= 1.0 })
        }
        let analyzer = SpectrumAnalyzer(fftSize: 2_048, barCount: 10)
        #expect(analyzer.bandCount == 10)
        let tone = (0..<2_048).map { i -> Float in 0.3 * sinf(Float(2.0 * .pi * 300.0 * Double(i) / 48_000)) }
        var bars: [Double] = []
        for _ in 0..<60 {
            bars = analyzer.process(
                samples: tone, sampleRate: 48_000, isActive: true,
                style: .classic, sensitivity: 1.0, deltaTime: 0.02
            )
        }
        #expect(bars.count == 10)
        #expect(bars.max()! > 0.6)
        analyzer.setBarCount(6)
        #expect(analyzer.currentBars.count == 6)
    }

    @Test("Peak caps hold above the bars, then fall back")
    func peakCaps() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        analyzer.tracksPeaks = true
        let tone = (0..<2_048).map { i -> Float in 0.3 * sinf(Float(2.0 * .pi * 300.0 * Double(i) / 48_000)) }
        for _ in 0..<40 {
            _ = analyzer.process(samples: tone, sampleRate: 48_000, isActive: true,
                                 style: .classic, sensitivity: 1.0, deltaTime: 0.02)
        }
        let top = analyzer.currentPeaks.max()!
        #expect(top > 0.6)
        // Silence: bars drop fast, peaks linger a moment...
        for _ in 0..<15 {
            _ = analyzer.process(samples: tone, sampleRate: 48_000, isActive: false,
                                 style: .classic, sensitivity: 1.0, deltaTime: 0.02)
        }
        #expect(analyzer.currentBars.max()! < top)
        #expect(analyzer.currentPeaks.max()! >= analyzer.currentBars.max()!)
        #expect(!analyzer.isSettledAtRest)
        // ...then come to rest.
        for _ in 0..<100 {
            _ = analyzer.process(samples: tone, sampleRate: 48_000, isActive: false,
                                 style: .classic, sensitivity: 1.0, deltaTime: 0.02)
        }
        #expect(analyzer.isSettledAtRest)
        #expect(analyzer.currentPeaks.allSatisfy { $0 == 0 })
    }

    @Test("Motion presets order attack and decay; bar layout math follows settings")
    func motionAndLayout() {
        #expect(MotionStyle.snappy.attackTime < MotionStyle.balanced.attackTime)
        #expect(MotionStyle.balanced.attackTime < MotionStyle.smooth.attackTime)
        #expect(MotionStyle.snappy.decayTime < MotionStyle.smooth.decayTime)

        let m = PillSize.regular.metrics
        #expect(abs(m.barsExtraWidth(for: VisualizerSettings())) < 0.0001)
        #expect(m.barsExtraWidth(for: VisualizerSettings(barCount: 12)) > 10)
        #expect(m.barsExtraWidth(for: VisualizerSettings(barShape: .line)) < 0)
        #expect(m.effectiveBarWidth(for: VisualizerSettings(barThickness: 1.6)) > m.barWidth)

        let s = VisualizerSettings(
            barCount: 99, barShape: .square, barThickness: 0.1,
            gradientBars: true, glowBars: true, showPeakCaps: true, motion: .snappy
        )
        #expect(s.barCount == 16)
        #expect(s.barThickness == VisualizerSettings.barThicknessRange.lowerBound)
        let data = try! JSONEncoder().encode(s)
        #expect(try! JSONDecoder().decode(VisualizerSettings.self, from: data) == s)
        #expect(VisualizerSettings().barCount == 6)
    }

    @Test("Capsule layout: defaults match the size preset, hiding parts shrinks it")
    func pillLayout() {
        for size in PillSize.allCases {
            let m = size.metrics
            let base = m.layout(settings: VisualizerSettings(), titleWidth: 0)
            #expect(abs(base.width - m.width) < 0.0001, "default width must equal the preset for \(size)")
            #expect(base.showArtwork && base.showBars && !base.showTitle)
        }
        let m = PillSize.regular.metrics
        let noArt = m.layout(settings: VisualizerSettings(showArtwork: false), titleWidth: 0)
        #expect(noArt.width < m.width && abs(noArt.width - (m.width - m.artwork)) < 0.0001)
        #expect(noArt.leadingPadding == m.trailingPadding)
        let right = m.layout(settings: VisualizerSettings(artworkOnRight: true), titleWidth: 0)
        #expect(right.leadingPadding == m.trailingPadding && right.trailingPadding == m.artworkInset)
        #expect(abs(right.width - m.width) < 0.0001)
        let titleOnly = m.layout(settings: VisualizerSettings(showArtwork: false, showBars: false), titleWidth: 90)
        #expect(titleOnly.showTitle && !titleOnly.showBars && !titleOnly.showArtwork)
        #expect(abs(titleOnly.width - (90 + 2 * m.trailingPadding)) < 0.0001)
        // Never an empty capsule.
        let empty = m.layout(settings: VisualizerSettings(showArtwork: false, showBars: false), titleWidth: 0)
        #expect(empty.showBars)
    }

    @Test("Color settings: hex parsing, validation and defaults")
    func colorSettings() throws {
        let c = try #require(BarPalette.components(fromHex: "#FF8000"))
        #expect(abs(c.red - 1) < 0.001 && abs(c.green - 128.0 / 255) < 0.001 && c.blue == 0)
        #expect(BarPalette.components(fromHex: "0A84FF") != nil)
        #expect(BarPalette.components(fromHex: "nope") == nil)
        #expect(BarPalette.swatches.allSatisfy { BarPalette.components(fromHex: $0) != nil })
        let bad = VisualizerSettings(barColorMode: .duo, barColorHex: "zzz", frameRate: 7)
        #expect(bad.barColorHex == "#0A84FF" && bad.frameRate == 30)
        let defaults = VisualizerSettings()
        #expect(defaults.visualStyle == .bars && defaults.showArtwork && defaults.showBars)
        #expect(defaults.barColorMode == .auto && defaults.frameRate == 30)
        let custom = VisualizerSettings(
            visualStyle: .dots, showArtwork: false, artworkShape: .rounded, artworkOnRight: true,
            showBars: false, barColorMode: .rainbow, barColorHex: "#30D158", barColor2Hex: "#FF375F", frameRate: 20
        )
        let data = try JSONEncoder().encode(custom)
        #expect(try JSONDecoder().decode(VisualizerSettings.self, from: data) == custom)
    }

    @Test("Capsule text follows the display mode")
    func capsuleText() {
        let playing = TrackInfo(title: "Song", artist: "Band", state: .playing)
        #expect(playing.capsuleText(for: .off) == "")
        #expect(playing.capsuleText(for: .title) == "Song")
        #expect(playing.capsuleText(for: .artistAndTitle) == "Band – Song")
        #expect(TrackInfo(title: "Song", state: .playing).capsuleText(for: .artistAndTitle) == "Song")
        #expect(TrackInfo(title: "Song", state: .stopped).capsuleText(for: .title) == "")
    }

    @Test("ArtworkPalette picks the dominant vivid hue and ignores grayscale covers")
    func artworkAccent() {
        func bitmap(_ pixel: (Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
            (0..<(24 * 24)).flatMap { i -> [UInt8] in
                let (r, g, b) = pixel(i)
                return [r, g, b, 255]
            }
        }

        // Mostly dark-gray cover with a red area (40%) and a small blue patch (10%).
        let mixed = bitmap { i in
            if i < 230 { return (220, 30, 40) }
            if i < 288 { return (30, 60, 220) }
            return (40, 40, 40)
        }
        let accent = ArtworkPalette.accentColor(rgba: mixed, width: 24, height: 24)
        #expect(accent != nil)
        if let accent {
            #expect(accent.red > 0.7 && accent.green < 0.3 && accent.blue < 0.3)
            let tint = ArtworkPalette.legibleBarTint(accent)
            #expect(max(tint.red, tint.green, tint.blue) >= 0.87)
        }

        let gray = bitmap { i in i % 2 == 0 ? (30, 30, 30) : (200, 200, 200) }
        #expect(ArtworkPalette.accentColor(rgba: gray, width: 24, height: 24) == nil)
    }

    @Test("Higher sensitivity makes bars taller, not shorter")
    func sensitivityDirection() {
        let sampleRate = 48_000.0
        // Loud bass plus a much quieter treble detail.
        let mix = (0..<2_048).map { i -> Float in
            let t = Double(i) / sampleRate
            return 0.5 * sinf(Float(2.0 * .pi * 170.0 * t)) + 0.01 * sinf(Float(2.0 * .pi * 6_000.0 * t))
        }
        func bars(sensitivity: Double) -> [Double] {
            let analyzer = SpectrumAnalyzer(fftSize: 2_048)
            var out: [Double] = []
            for _ in 0..<60 {
                out = analyzer.process(
                    samples: mix,
                    sampleRate: sampleRate,
                    isActive: true,
                    style: .classic,
                    sensitivity: sensitivity,
                    deltaTime: 0.02
                )
            }
            return out
        }
        let low = bars(sensitivity: 0.6)
        let high = bars(sensitivity: 1.6)
        #expect(high[5] > low[5], "low: \(low) high: \(high)")
    }

    @Test("Digital silence never draws bars, even at max sensitivity")
    func silenceStaysFlat() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        let zeros = [Float](repeating: 0, count: 2_048)
        var bars: [Double] = []
        for _ in 0..<600 {
            bars = analyzer.process(
                samples: zeros, sampleRate: 48_000, isActive: true,
                style: .island, sensitivity: 1.8, deltaTime: 0.02
            )
        }
        #expect(bars.allSatisfy { $0 == 0 }, "bars: \(bars)")
    }

    @Test("Very quiet audio (-60 dBFS) animates within a second of starting")
    func quietStartIsFast() {
        let analyzer = SpectrumAnalyzer(fftSize: 2_048)
        let sampleRate = 48_000.0
        let quiet = (0..<2_048).map { i -> Float in
            0.001 * sinf(Float(2.0 * .pi * 170.0 * Double(i) / sampleRate))
        }
        var bars: [Double] = []
        for _ in 0..<50 {   // 1 s at 50 fps
            bars = analyzer.process(
                samples: quiet, sampleRate: sampleRate, isActive: true,
                style: .classic, sensitivity: 1.0, deltaTime: 0.02
            )
        }
        #expect(bars[1] > 0.6, "bars: \(bars)")
    }
}
