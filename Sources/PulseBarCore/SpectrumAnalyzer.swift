import Accelerate
import Foundation

/// Real-time FFT spectrum analyzer optimized for compact menu bar equalizers.
/// Splits 45 Hz...11.5 kHz into 6 (default) to 16 log-spaced bands.
public final class SpectrumAnalyzer {
    /// Default number of bars.
    public static let barCount = 6
    public static let barCountRange: ClosedRange<Int> = 4...16

    public let fftSize: Int
    private let halfSize: Int
    private let log2n: vDSP_Length
    private let fftSetup: FFTSetup

    private var window: [Float]
    private var windowed: [Float]
    private var realBuffer: [Float]
    private var imagBuffer: [Float]
    private var squaredMagnitudes: [Float]

    private var agcPeakDB: Float = SpectrumAnalyzer.initialAGCPeakDB
    /// Snap the AGC to the first real frame after launch / reset instead of crawling to it.
    private var agcNeedsSeed = true
    private static let initialAGCPeakDB: Float = -30.0
    private var smoothedBars: [Double] = [Double](repeating: 0, count: barCount)
    private var peakBars: [Double] = [Double](repeating: 0, count: barCount)
    private var peakHold: [Double] = [Double](repeating: 0, count: barCount)
    private var peakVelocity: [Double] = [Double](repeating: 0, count: barCount)

    /// Number of bars (frequency bands) currently produced.
    public private(set) var bandCount = SpectrumAnalyzer.barCount
    private var ranges: [(low: Double, high: Double)] = SpectrumAnalyzer.bandRanges(count: SpectrumAnalyzer.barCount)
    private var tiltGains: [Float] = SpectrumAnalyzer.tiltGains(count: SpectrumAnalyzer.barCount)
    private var islandSlots: [Int] = SpectrumAnalyzer.islandSlots(count: SpectrumAnalyzer.barCount)
    private var islandScales: [Double] = SpectrumAnalyzer.islandScales(count: SpectrumAnalyzer.barCount)

    /// Smoothing time constants (seconds): how fast bars rise and fall.
    public var attackTime: Double = 0.030
    public var decayTime: Double = 0.145
    /// Track falling peak markers (the little caps above the bars).
    public var tracksPeaks = false

    private static let defaultBandRanges: [(low: Double, high: Double)] = [
        (45, 110),     // 0: Sub-bass
        (110, 260),    // 1: Bass / kick punch
        (260, 650),    // 2: Low-mids / warmth
        (650, 1600),   // 3: Mids / vocals
        (1600, 4200),  // 4: Upper-mids / presence
        (4200, 11500)  // 5: Brilliance / hi-hats
    ]

    private static let defaultTiltGains: [Float] = [
        0.82, 0.92, 1.05, 1.28, 1.60, 2.15
    ]

    /// Band edges for `count` bars. 6 keeps the hand-tuned table; others are log-spaced.
    static func bandRanges(count: Int) -> [(low: Double, high: Double)] {
        if count == defaultBandRanges.count { return defaultBandRanges }
        let low = 45.0, high = 11_500.0
        let ratio = pow(high / low, 1.0 / Double(count))
        return (0..<count).map { (low * pow(ratio, Double($0)), low * pow(ratio, Double($0 + 1))) }
    }

    /// Per-band gain that compensates for the natural spectral tilt of music.
    static func tiltGains(count: Int) -> [Float] {
        if count == defaultTiltGains.count { return defaultTiltGains }
        return (0..<count).map { i in
            let t = Double(i) / Double(count - 1) * Double(defaultTiltGains.count - 1)
            let lower = Int(t.rounded(.down))
            let upper = min(defaultTiltGains.count - 1, lower + 1)
            let f = Float(t - Double(lower))
            return defaultTiltGains[lower] * (1 - f) + defaultTiltGains[upper] * f
        }
    }

    /// "Island" layout: which band sits in each slot (punchy low-mids in the middle, air and
    /// sub-bass on the outside).
    static func islandSlots(count: Int) -> [Int] {
        if count == 6 { return [4, 2, 1, 3, 0, 5] }
        let center = Double(count - 1) / 2
        // Slots from the middle outwards, left slot first on ties.
        let slotOrder = (0..<count).sorted {
            let a = abs(Double($0) - center), b = abs(Double($1) - center)
            return a == b ? $0 < $1 : a < b
        }
        // Bands by importance: closest to the kick/vocal region first.
        let bandOrder = (0..<count).sorted {
            abs(Double($0) / Double(count - 1) - 0.45) < abs(Double($1) / Double(count - 1) - 0.45)
        }
        var slots = [Int](repeating: 0, count: count)
        for (rank, slot) in slotOrder.enumerated() {
            slots[slot] = bandOrder[rank]
        }
        return slots
    }

    /// Height envelope for the island layout: full in the middle, 62 % at the edges.
    static func islandScales(count: Int) -> [Double] {
        if count == 6 { return [0.62, 0.86, 1.00, 1.00, 0.86, 0.62] }
        let center = Double(count - 1) / 2
        return (0..<count).map { slot in
            let d = abs(Double(slot) - center)
            let t = center > 0.5 ? max(0, (d - 0.5) / (center - 0.5)) : 0
            return 1.0 - 0.38 * pow(t, 1.4)
        }
    }

    public init(fftSize: Int = 2048, barCount: Int = SpectrumAnalyzer.barCount) {
        precondition(fftSize > 0 && (fftSize & (fftSize - 1)) == 0, "fftSize must be a power of 2")
        self.fftSize = fftSize
        self.halfSize = fftSize / 2
        self.log2n = vDSP_Length(log2(Double(fftSize)))
        guard let setup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2)) else {
            fatalError("Failed to create vDSP FFTSetup for size \(fftSize)")
        }
        self.fftSetup = setup

        self.window = [Float](repeating: 0, count: fftSize)
        vDSP_hann_window(&self.window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

        self.windowed = [Float](repeating: 0, count: fftSize)
        self.realBuffer = [Float](repeating: 0, count: halfSize)
        self.imagBuffer = [Float](repeating: 0, count: halfSize)
        self.squaredMagnitudes = [Float](repeating: 0, count: halfSize)
        setBarCount(barCount)
    }

    /// Changes the number of bars (clamped to `barCountRange`) and clears the smoothing state.
    public func setBarCount(_ count: Int) {
        let n = min(Self.barCountRange.upperBound, max(Self.barCountRange.lowerBound, count))
        guard n != bandCount || smoothedBars.count != n else { return }
        bandCount = n
        ranges = Self.bandRanges(count: n)
        tiltGains = Self.tiltGains(count: n)
        islandSlots = Self.islandSlots(count: n)
        islandScales = Self.islandScales(count: n)
        smoothedBars = [Double](repeating: 0, count: n)
        peakBars = [Double](repeating: 0, count: n)
        peakHold = [Double](repeating: 0, count: n)
        peakVelocity = [Double](repeating: 0, count: n)
    }

    deinit {
        vDSP_destroy_fftsetup(fftSetup)
    }

    /// True once all smoothed bar values have decayed to rest (`< 0.004`).
    public var isSettledAtRest: Bool {
        smoothedBars.allSatisfy { $0 < 0.004 } && (!tracksPeaks || peakBars.allSatisfy { $0 < 0.004 })
    }

    /// Falling peak markers in `0...1` (all zero unless `tracksPeaks` is on).
    public var currentPeaks: [Double] {
        peakBars
    }

    /// Current smoothed normalized bar heights in `0...1`.
    public var currentBars: [Double] {
        smoothedBars
    }

    /// Computes updated normalized `[0...1]` heights for the visualizer bars.
    /// When `isActive` is `false`, bars smoothly decay toward `0`.
    public func process(
        samples: [Float],
        sampleRate: Double,
        isActive: Bool,
        style: EqualizerStyle,
        sensitivity: Double,
        deltaTime: TimeInterval
    ) -> [Double] {
        let dt = min(0.1, max(1.0 / 120.0, deltaTime))

        let targets: [Double]
        if isActive && samples.count == fftSize && sampleRate > 8_000 {
            let rawBands = computeBandLevels(
                samples: samples,
                sampleRate: sampleRate,
                sensitivity: sensitivity,
                deltaTime: dt
            )
            targets = mapBandsToStyle(rawBands, style: style)
        } else {
            // Keep the last calibration while idle: resuming at the same volume is instant.
            targets = [Double](repeating: 0, count: bandCount)
        }

        let attackAlpha = 1.0 - exp(-dt / max(0.005, attackTime))
        let decayAlpha = 1.0 - exp(-dt / max(0.02, decayTime))

        for i in 0..<bandCount {
            let target = targets[i]
            let current = smoothedBars[i]
            let alpha = target > current ? attackAlpha : decayAlpha
            let next = current + (target - current) * alpha
            smoothedBars[i] = next < 0.001 ? 0.0 : min(1.0, next)
        }
        updatePeaks(deltaTime: dt)

        return smoothedBars
    }

    /// Resets internal smoothing and AGC history immediately.
    public func reset() {
        agcPeakDB = Self.initialAGCPeakDB
        agcNeedsSeed = true
        for i in 0..<bandCount {
            smoothedBars[i] = 0
            peakBars[i] = 0
            peakHold[i] = 0
            peakVelocity[i] = 0
        }
    }

    /// Peak caps: jump up with the bar, hold briefly, then fall with gravity.
    private func updatePeaks(deltaTime dt: Double) {
        guard tracksPeaks else {
            if peakBars.contains(where: { $0 != 0 }) {
                for i in 0..<bandCount { peakBars[i] = 0; peakHold[i] = 0; peakVelocity[i] = 0 }
            }
            return
        }
        for i in 0..<bandCount {
            let level = smoothedBars[i]
            if level >= peakBars[i] {
                peakBars[i] = level
                peakHold[i] = 0.30
                peakVelocity[i] = 0
            } else if peakHold[i] > 0 {
                peakHold[i] -= dt
            } else {
                peakVelocity[i] += 4.0 * dt
                let next = peakBars[i] - peakVelocity[i] * dt
                if next <= level {
                    peakBars[i] = level
                    peakVelocity[i] = 0
                } else {
                    peakBars[i] = next < 0.001 ? 0 : next
                }
            }
        }
    }

    private func computeBandLevels(
        samples: [Float],
        sampleRate: Double,
        sensitivity: Double,
        deltaTime: Double
    ) -> [Double] {
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(fftSize))

        realBuffer.withUnsafeMutableBufferPointer { realPtr in
            imagBuffer.withUnsafeMutableBufferPointer { imagPtr in
                var splitComplex = DSPSplitComplex(
                    realp: realPtr.baseAddress!,
                    imagp: imagPtr.baseAddress!
                )

                windowed.withUnsafeBufferPointer { winPtr in
                    winPtr.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: halfSize) { complexPtr in
                        vDSP_ctoz(complexPtr, 2, &splitComplex, 1, vDSP_Length(halfSize))
                    }
                }

                vDSP_fft_zrip(fftSetup, &splitComplex, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvmags(&splitComplex, 1, &squaredMagnitudes, 1, vDSP_Length(halfSize))
            }
        }

        let binHz = sampleRate / Double(fftSize)
        let normScale = 1.0 / Float(fftSize)
        var bandDBs = [Float](repeating: -80.0, count: bandCount)
        var frameMaxDB: Float = -120.0

        for (index, range) in ranges.enumerated() {
            let startBin = max(1, Int(floor(range.low / binHz)))
            let endBin = min(halfSize - 1, max(startBin, Int(ceil(range.high / binHz))))
            let count = endBin - startBin + 1

            var sumSq: Float = 0
            var peakSq: Float = 0
            for bin in startBin...endBin {
                let sq = squaredMagnitudes[bin]
                sumSq += sq
                if sq > peakSq {
                    peakSq = sq
                }
            }

            let rmsMag = sqrtf(sumSq / Float(max(1, count))) * normScale
            let peakMag = sqrtf(peakSq) * normScale
            let weightedMag = (0.60 * peakMag + 0.40 * rmsMag) * tiltGains[index]

            let db = 20.0 * log10f(max(weightedMag, 1e-6))
            bandDBs[index] = db
            if db > frameMaxDB {
                frameMaxDB = db
            }
        }

        // Effectively digital silence: don't let AGC chase the noise floor.
        if frameMaxDB < -96.0 {
            return [Double](repeating: 0, count: bandCount)
        }

        // Rolling automatic gain control. The process tap delivers audio *after* the system
        // volume, so the level can sit anywhere from ~0 dBFS down to -70 dBFS depending on
        // the volume slider. Track the recent peak over that whole range: seed on the first
        // frame, fast attack, and a release that speeds up with the gap (big drops in level
        // re-calibrate within ~1 s, small dips between beats barely move it).
        if agcNeedsSeed {
            agcPeakDB = frameMaxDB
            agcNeedsSeed = false
        }
        if frameMaxDB > agcPeakDB {
            agcPeakDB += (frameMaxDB - agcPeakDB) * 0.35
        } else {
            let gap = agcPeakDB - frameMaxDB
            agcPeakDB = max(-90.0, agcPeakDB - Float(deltaTime) * max(5.0, gap * 1.5))
        }
        let ceilingDB = min(0.0, agcPeakDB + 1.5)
        // Higher sensitivity = wider window below the peak = taller bars for quieter detail.
        let dynamicRangeDB: Float = 30.0 * Float(max(0.5, min(1.8, sensitivity)))
        let floorDB = ceilingDB - dynamicRangeDB

        return bandDBs.map { db in
            let normalized = (db - floorDB) / (ceilingDB - floorDB)
            let clamped = max(0.0, min(1.0, Double(normalized)))
            // Mild perceptual curve so mid-level beats remain expressive.
            return pow(clamped, 1.15)
        }
    }

    private func mapBandsToStyle(_ bands: [Double], style: EqualizerStyle) -> [Double] {
        guard bands.count == bandCount else { return bands }
        switch style {
        case .classic:
            return bands
        case .island:
            // Arrange the real frequency bands in a balanced Dynamic-Island envelope:
            // outer sparkle/air, inner warmth/sub-bass, center punch/vocals.
            return (0..<bandCount).map { slot in
                bands[islandSlots[slot]] * islandScales[slot]
            }
        }
    }
}
