import Foundation

/// The short show before the onboarding cover the first time Cra opens (GitHub #1877), as Arc's
/// welcome screen opens on its `introAnimation` step with `intro-music.mp3`. Its steps and
/// timings are Dia 1.61's `OnboardingIntro2` (17.5 s, every fade ease-in-ease-out), as read from
/// its binary in the issue; the pictures and the music are Cra's own. It plays once, with Skip and
/// Mute, and not at all with Reduce Motion on.
public enum FirstLaunchIntro {
    /// Dia's intro ends and its onboarding starts at 17.5 s.
    public static let length: Double = 17.5

    /// What decides whether the intro plays.
    public enum Start: Equatable, Sendable {
        /// The intro plays, with sound unless `muted`.
        case plays(muted: Bool)
        /// Not the first launch (onboarding from the menu, or onboarding already done).
        case notFirstLaunch
        /// It played on an earlier launch that quit before onboarding finished.
        case alreadyPlayed
        /// System Settings ▸ Accessibility ▸ Display ▸ Reduce motion is on.
        case reduceMotion

        public var plays: Bool { if case .plays = self { true } else { false } }
    }

    /// A scenario's test copy, running behind the user's windows, plays it muted, so it makes no sound on this Mac.
    public static func start(firstRun: Bool, played: Bool, reduceMotion: Bool, testCopy: Bool) -> Start {
        guard firstRun else { return .notFirstLaunch }
        guard !played else { return .alreadyPlayed }
        guard !reduceMotion else { return .reduceMotion }
        return .plays(muted: testCopy)
    }

    /// Skip ends the intro this fast, with the cover coming in as at the end of the show.
    public static let skipFade: Double = 0.6

    /// Everything the intro shows at one moment, from 0 (gone) to 1 (fully there).
    public struct Frame: Equatable, Sendable {
        /// Mute and Skip Intro.
        public var controls: Double
        /// The first title: Cra's mark and name.
        public var title: Double
        /// The second title, which comes in as both move.
        public var subtitle: Double
        /// How far the titles and the strip have moved, 0 to 1.
        public var move: Double
        /// The titles' gaussian blur radius in points, 0 to 16.
        public var titleBlur: Double
        /// The intro's own layer (backdrop and strip); the cover shows through as it goes.
        public var stage: Double
        /// The cover's blur radius in points, 16 while hidden, 0 once it is sharp.
        public var coverBlur: Double

        public var ended: Bool { stage == 0 && coverBlur == 0 }
    }

    /// Dia's seven steps, in seconds from the start.
    public enum Beat {
        public static let controlsIn = 0.0...4.0
        public static let titleIn = 4.0...7.0
        public static let move = 7.0...12.0
        public static let subtitleIn = 7.0...9.5
        public static let blur = 13.0...13.5
        public static let titlesOut = 13.5...15.25
        public static let controlsOut = 15.5...16.0
        public static let welcome = 15.75...17.5
    }

    public static let maxBlur: Double = 16

    public static func frame(at t: Double) -> Frame {
        let titlesOut = 1 - progress(t, Beat.titlesOut)
        let welcome = progress(t, Beat.welcome)
        return Frame(
            controls: progress(t, Beat.controlsIn) * (1 - progress(t, Beat.controlsOut)),
            title: progress(t, Beat.titleIn) * titlesOut,
            subtitle: progress(t, Beat.subtitleIn) * titlesOut,
            move: progress(t, Beat.move),
            titleBlur: maxBlur * progress(t, Beat.blur),
            stage: 1 - welcome,
            coverBlur: maxBlur * (1 - welcome))
    }

    /// After Skip Intro at `skippedAt`: everything the show had up then fades out over `skipFade` while the cover
    /// comes in and sharpens, as at the show's own end.
    public static func frame(at t: Double, skippedAt: Double?) -> Frame {
        guard let s = skippedAt, s < length else { return frame(at: t) }
        let k = 1 - progress(t, s...(s + skipFade))
        var f = frame(at: s)
        f.controls *= k
        f.title *= k
        f.subtitle *= k
        f.stage *= k
        f.coverBlur *= k
        f.move = frame(at: t).move
        return f
    }

    /// Ease-in-ease-out progress through `span`: 0 before it, 1 after.
    public static func progress(_ t: Double, _ span: ClosedRange<Double>) -> Double {
        guard t > span.lowerBound else { return 0 }
        guard t < span.upperBound else { return 1 }
        return ease((t - span.lowerBound) / (span.upperBound - span.lowerBound))
    }

    /// Core Animation's easeInEaseOut, close enough for a fade: smoothstep.
    public static func ease(_ x: Double) -> Double {
        let x = min(max(x, 0), 1)
        return x * x * (3 - 2 * x)
    }

    // MARK: - The strip

    /// Behind the titles a strip of panels scrolls the whole time, as Dia's paintings do, with poles
    /// between them that move faster (parallax). Points per second.
    public static let stripSpeed: Double = 28
    public static let poleSpeed: Double = 46
    public static let panelWidth: Double = 300
    public static let panelGap: Double = 36

    /// Where the strip's panel `index` starts at `t`, for a strip that repeats every `count` panels. The poles
    /// use it at `poleSpeed`.
    public static func panelX(index: Int, count: Int, at t: Double, speed: Double = stripSpeed) -> Double {
        let pitch = panelWidth + panelGap
        let loop = pitch * Double(count)
        let x = Double(index) * pitch - (t * speed).truncatingRemainder(dividingBy: loop)
        return x < -pitch ? x + loop : x
    }

    // MARK: - The music

    /// One note of the intro's music: a soft bell or a held pad chord.
    public struct Note: Equatable, Sendable {
        public enum Voice: Sendable { case bell, pad }
        public let at: Double
        public let midi: Int
        public let length: Double
        public let gain: Double
        public let voice: Voice

        public init(at: Double, midi: Int, length: Double, gain: Double, voice: Voice) {
            self.at = at
            self.midi = midi
            self.length = length
            self.gain = gain
            self.voice = voice
        }

        public var frequency: Double { 440 * pow(2, Double(midi - 69) / 12) }
    }

    /// The music fades out over this long after the show, under the cover.
    public static let musicTail: Double = 2.5

    /// Cra's own music for the intro, written here so it needs no file: a pad that swells under the
    /// strip and a few bells on the beats where the titles come in (D major pentatonic).
    public static let score: [Note] = {
        var notes: [Note] = []
        // Pads: D, then G, then A, then back to D for the welcome.
        let pads: [(Double, Double, [Int])] = [
            (0.0, 7.5, [50, 57, 62, 66]),
            (7.0, 6.5, [55, 59, 62, 67]),
            (13.0, 3.5, [57, 61, 64, 69]),
            (15.75, 4.0, [50, 57, 62, 66]),
        ]
        for (at, length, chord) in pads {
            for m in chord { notes.append(Note(at: at, midi: m, length: length, gain: 0.05, voice: .pad)) }
        }
        // The title comes in: a rising figure.
        for (i, m) in [74, 76, 78, 81].enumerated() {
            notes.append(Note(at: 4.0 + Double(i) * 0.375, midi: m, length: 2.5, gain: 0.11, voice: .bell))
        }
        // Both titles move: a slower answer.
        for (i, m) in [83, 81, 78, 76, 74].enumerated() {
            notes.append(Note(at: 7.0 + Double(i) * 0.75, midi: m, length: 3.0, gain: 0.09, voice: .bell))
        }
        // The blur and the welcome.
        notes.append(Note(at: 13.0, midi: 81, length: 3.0, gain: 0.1, voice: .bell))
        notes.append(Note(at: 15.75, midi: 74, length: 3.5, gain: 0.12, voice: .bell))
        notes.append(Note(at: 15.75, midi: 86, length: 3.5, gain: 0.07, voice: .bell))
        return notes
    }()

    /// The music's length: the show and its tail.
    public static var musicLength: Double { length + musicTail }

    /// The whole music's volume at `t`: up over the first second, down over the tail.
    public static func musicLevel(at t: Double) -> Double {
        let fadeIn = min(max(t / 1.0, 0), 1)
        let fadeOut = 1 - min(max((t - length) / musicTail, 0), 1)
        return fadeIn * fadeOut
    }
}
