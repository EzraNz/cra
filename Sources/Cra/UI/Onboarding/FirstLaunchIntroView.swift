import AVFoundation
import AppKit
import Observation
import SwiftUI

// The first launch's intro before the onboarding cover (GitHub #1877): Arc's welcome screen opens on
// an intro animation with music, Dia's on its 17.5 s OnboardingIntro2. FirstLaunchIntro (CraCore)
// holds the timings, the strip's motion and the music's notes; this draws them and plays the sound.

/// One run of the intro: its clock, Skip and Mute, and the music.
@MainActor
@Observable
final class FirstLaunchIntroPlayer {
    private let started = Date()
    private(set) var skippedAt: Double?
    private(set) var muted: Bool
    @ObservationIgnored private var music: FirstLaunchIntroMusic?
    @ObservationIgnored private var ended = false
    @ObservationIgnored private let onEnd: (_ skipped: Bool) -> Void

    init(muted: Bool, onEnd: @escaping (_ skipped: Bool) -> Void) {
        self.muted = muted
        self.onEnd = onEnd
        music = FirstLaunchIntroMusic(muted: muted) { [weak self] in self?.elapsed(at: Date()) ?? 0 }
        // The frames come from TimelineView; the end is watched here so it comes even while the window is hidden.
        Task { @MainActor [weak self] in
            while let self, !self.ended {
                if self.frame(at: Date()).ended { self.end(); return }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    func elapsed(at date: Date) -> Double { date.timeIntervalSince(started) }

    func frame(at date: Date) -> FirstLaunchIntro.Frame {
        FirstLaunchIntro.frame(at: elapsed(at: date), skippedAt: skippedAt)
    }

    func skip() {
        guard skippedAt == nil else { return }
        let t = elapsed(at: Date())
        skippedAt = t
        CraLog.note("first launch intro: skipped at \(String(format: "%.1f", t)) s")
        music?.fadeOut(over: FirstLaunchIntro.skipFade)
    }

    func toggleMute() {
        muted.toggle()
        music?.setMuted(muted)
        CraLog.note("first launch intro: \(muted ? "muted" : "sound on")")
    }

    private func end() {
        guard !ended else { return }
        ended = true
        // The music's tail goes on under the cover; it stops itself.
        CraLog.note("first launch intro: ended\(skippedAt == nil ? "" : " (skipped)")")
        IntroStrip.release()
        onEnd(skippedAt != nil)
    }
}

/// The intro's music, rendered from FirstLaunchIntro.score into a buffer: soft sine bells with a second partial and
/// a pad of slightly detuned sines, so Cra ships no music file. The render takes a moment (over a second in a debug
/// build), so it runs off the main thread and the sound joins the show where the show has got to.
@MainActor
final class FirstLaunchIntroMusic {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let level: Float = 0.9
    private var muted: Bool
    private var stopped = false
    /// The music outlives the intro: its tail plays on under the cover, then it lets itself go.
    private static var playing: FirstLaunchIntroMusic?

    init(muted: Bool, elapsed: @escaping @MainActor () -> Double) {
        self.muted = muted
        Self.playing = self
        Task.detached(priority: .userInitiated) {
            let rendered = Self.render()
            await MainActor.run {
                guard let music = Self.playing, let rendered else { Self.playing = nil; return }
                music.start(rendered, from: elapsed())
            }
        }
    }

    private func finish() {
        engine.stop()
        if Self.playing === self { Self.playing = nil }
    }

    private func start(_ whole: AVAudioPCMBuffer, from seconds: Double) {
        guard !stopped, let buffer = Self.tail(of: whole, from: seconds) else { finish(); return }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
        do { try engine.start() } catch {
            CraLog.note("first launch intro: no sound (\(error.localizedDescription))")
            finish()
            return
        }
        player.scheduleBuffer(buffer) { [weak self] in
            DispatchQueue.main.async { self?.finish() }
        }
        player.volume = muted ? 0 : level
        player.play()
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        player.volume = muted ? 0 : level
    }

    func fadeOut(over seconds: Double) {
        stopped = true
        // Skipped before the render was done: nothing is playing yet, and start() won't begin.
        guard engine.isRunning else { return }
        let start = player.volume
        let steps = 20
        for i in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds * Double(i) / Double(steps)) { [self] in
                player.volume = start * Float(1 - Double(i) / Double(steps))
                if i == steps { player.stop(); finish() }
            }
        }
    }

    /// The music from `seconds` in to its end; nil once it is over.
    nonisolated static func tail(of whole: AVAudioPCMBuffer, from seconds: Double) -> AVAudioPCMBuffer? {
        let skip = AVAudioFrameCount(max(0, seconds) * whole.format.sampleRate)
        guard skip < whole.frameLength,
              let out = AVAudioPCMBuffer(pcmFormat: whole.format, frameCapacity: whole.frameLength - skip),
              let src = whole.floatChannelData, let dst = out.floatChannelData else { return nil }
        out.frameLength = whole.frameLength - skip
        for ch in 0..<Int(whole.format.channelCount) {
            dst[ch].update(from: src[ch] + Int(skip), count: Int(out.frameLength))
        }
        return out
    }

    nonisolated static func render(sampleRate: Double = 44_100) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(FirstLaunchIntro.musicLength * sampleRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let channels = buffer.floatChannelData else { return nil }
        buffer.frameLength = frames
        let left = channels[0], right = channels[1]
        for i in 0..<Int(frames) { left[i] = 0; right[i] = 0 }
        for (n, note) in FirstLaunchIntro.score.enumerated() {
            let first = Int(note.at * sampleRate)
            let count = min(Int(note.length * sampleRate), Int(frames) - first)
            guard count > 0 else { continue }
            let f = note.frequency
            // Bells sit a little left or right in turn; pads in the middle.
            let pan = note.voice == .bell ? (n % 2 == 0 ? 0.35 : -0.35) : 0
            let l = Float(note.gain * (1 - pan) ), r = Float(note.gain * (1 + pan))
            for k in 0..<count {
                let t = Double(k) / sampleRate
                let s: Double
                switch note.voice {
                case .bell:
                    // A short attack, then an exponential decay; the octave partial dies faster.
                    let env = min(t / 0.008, 1) * exp(-t * 2.2) * min((note.length - t) / 0.2, 1)
                    s = env * (sin(2 * .pi * f * t) + 0.35 * sin(2 * .pi * 2 * f * t) * exp(-t * 3))
                case .pad:
                    // Slow swell and release; two voices 0.15 % apart beat gently.
                    let env = min(t / 1.6, 1) * min((note.length - t) / 1.6, 1)
                    s = env * 0.5 * (sin(2 * .pi * f * t) + sin(2 * .pi * f * 1.0015 * t))
                }
                let level = FirstLaunchIntro.musicLevel(at: note.at + t)
                left[first + k] += Float(s * level) * l
                right[first + k] += Float(s * level) * r
            }
        }
        return buffer
    }
}

/// What the intro draws: Cra's colour strip behind, the two titles, Mute and Skip Intro.
struct FirstLaunchIntroView: View {
    let player: FirstLaunchIntroPlayer
    let frame: FirstLaunchIntro.Frame
    let t: Double
    let c: ImportColors

    private static let size = ImportWindowController.size

    var body: some View {
        ZStack {
            c.background
            IntroStrip(t: t, dark: c.dark)
                .scaleEffect(1 + 0.06 * frame.move)
            // A soft clearing in the middle, so the titles read over the colours.
            RadialGradient(colors: [c.background.opacity(0.85), c.background.opacity(0)], center: .center,
                           startRadius: 40, endRadius: 330)
                .opacity(max(frame.title, frame.subtitle))
            VStack(spacing: 14) {
                Text("Welcome to")
                    .font(.system(size: 22, weight: .regular, design: .serif))
                    .tracking(-0.3)
                    .foregroundStyle(c.body)
                    .opacity(frame.title)
                HStack(spacing: 16) {
                    BrandMark(size: 60)
                    Text("Cra")
                        .font(.system(size: 64, weight: .regular, design: .serif))
                        .tracking(-1.2)
                        .foregroundStyle(c.title)
                }
                .opacity(frame.subtitle)
                .scaleEffect(0.96 + 0.04 * frame.subtitle)
            }
            .blur(radius: frame.titleBlur)
            .offset(y: 20 - 40 * frame.move)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Welcome to Cra")
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 8) {
                IntroControl(c: c, label: player.muted ? "Unmute" : "Mute") { player.toggleMute() } content: {
                    Image(systemName: player.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 14)
                }
                IntroControl(c: c, label: "Skip Intro") { player.skip() } content: {
                    Text("Skip Intro").font(.system(size: 12, weight: .semibold))
                }
                .keyboardShortcut(.cancelAction)
            }
            .padding(.top, 16)
            .padding(.trailing, 16)
            .opacity(frame.controls)
            .allowsHitTesting(frame.controls > 0.05)
        }
        .opacity(frame.stage)
        .allowsHitTesting(frame.stage > 0.5)
    }
}

/// A small capsule in the onboarding's secondary fill.
private struct IntroControl<Content: View>: View {
    let c: ImportColors
    let label: String
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            content()
                .foregroundStyle(hover ? c.title : c.body)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Capsule().fill(hover ? c.secondaryFillHover : c.secondaryFill))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel(label)
    }
}

/// Dia scrolls a strip of landscape paintings with poles between them; Cra's panels are painted from its
/// own space themes, drawn once and slid on the display link.
struct IntroStrip: View {
    let t: Double
    let dark: Bool

    private static let height: CGFloat = 380
    private static let themes: [SpaceTheme] = [3, 4, 6, 7, 5, 8, 0].map { SpaceTheme.presets[$0] }

    @MainActor private static var panels: [Bool: [NSImage]] = [:]

    /// The intro plays once: its pictures go when it ends.
    @MainActor static func release() { panels = [:] }

    var body: some View {
        let images = Self.images(dark: dark)
        let w = FirstLaunchIntro.panelWidth
        let h = ImportWindowController.size.height
        ZStack(alignment: .topLeading) {
            ForEach(images.indices, id: \.self) { i in
                Image(nsImage: images[i])
                    .resizable()
                    .frame(width: w, height: Self.height)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .offset(x: FirstLaunchIntro.panelX(index: i, count: images.count, at: t),
                            y: (h - Self.height) / 2)
            }
            // The poles stand in front, faster: parallax.
            ForEach(images.indices, id: \.self) { i in
                RoundedRectangle(cornerRadius: 3)
                    .fill((dark ? Color.white : Color.black).opacity(dark ? 0.16 : 0.12))
                    .frame(width: 6, height: h + 40)
                    .blur(radius: 2.5)
                    .offset(x: FirstLaunchIntro.panelX(index: i, count: images.count, at: t, speed: FirstLaunchIntro.poleSpeed)
                                - FirstLaunchIntro.panelGap / 2 - 3,
                            y: -20)
            }
        }
        .frame(width: ImportWindowController.size.width, height: h, alignment: .topLeading)
        .clipped()
    }

    @MainActor private static func images(dark: Bool) -> [NSImage] {
        if let done = panels[dark] { return done }
        let made = themes.compactMap { theme -> NSImage? in
            let r = ImageRenderer(content: IntroPanel(theme: theme, dark: dark))
            r.scale = 2
            return r.nsImage
        }
        panels[dark] = made
        return made
    }
}

/// One painted panel: a sky in the theme's second colour over ground in its first, with soft hills.
private struct IntroPanel: View {
    let theme: SpaceTheme
    let dark: Bool
    var body: some View {
        let ground = Color(hex: theme.colors.first ?? "#2F6F5E")
        let sky = Color(hex: theme.colors.count > 1 ? theme.colors[1] : "#C4D3E2")
        ZStack {
            LinearGradient(colors: [sky.blendedToward(.white, dark ? 0.15 : 0.45), sky, ground],
                           startPoint: .top, endPoint: .bottom)
            Ellipse().fill(ground.blendedToward(.black, 0.15)).frame(width: 520, height: 220).blur(radius: 18).offset(x: -90, y: 150)
            Ellipse().fill(sky.blendedToward(.black, 0.25)).frame(width: 420, height: 180).blur(radius: 22).offset(x: 140, y: 120)
            Circle().fill(Color.white.opacity(dark ? 0.35 : 0.6)).frame(width: 56).blur(radius: 6).offset(x: 70, y: -100)
            Image(nsImage: NoiseTexture.image).resizable(resizingMode: .tile)
                .opacity(0.12).blendMode(dark ? .screen : .multiply)
        }
        .frame(width: FirstLaunchIntro.panelWidth, height: 380)
        .clipped()
    }
}
