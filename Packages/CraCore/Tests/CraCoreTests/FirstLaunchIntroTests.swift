import CraCore
import Foundation
import Testing

/// The first launch's intro before the onboarding cover (GitHub #1877), on Dia 1.61's
/// OnboardingIntro2 timings.
struct FirstLaunchIntroTests {
    typealias Intro = FirstLaunchIntro

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func playsOnlyOnTheFirstLaunchOnceWithoutReduceMotion() {
        #expect(Intro.start(firstRun: true, played: false, reduceMotion: false, testCopy: false) == .plays(muted: false))
        // File ▸ Import… runs the same window from the import step: no show.
        #expect(Intro.start(firstRun: false, played: false, reduceMotion: false, testCopy: false) == .notFirstLaunch)
        // Quit during onboarding: the next launch goes straight to the cover.
        #expect(Intro.start(firstRun: true, played: true, reduceMotion: false, testCopy: false) == .alreadyPlayed)
        #expect(Intro.start(firstRun: true, played: false, reduceMotion: true, testCopy: false) == .reduceMotion)
        // A scenario's test copy makes no sound on Victor's Mac.
        #expect(Intro.start(firstRun: true, played: false, reduceMotion: false, testCopy: true) == .plays(muted: true))
        #expect(!Intro.Start.reduceMotion.plays && Intro.Start.plays(muted: true).plays)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func introPlayedIsSavedAndStaysOnThisMac() throws {
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(old.introPlayed == false, "a settings.json from before the intro still gets it on a first launch")
        var s = AppSettings()
        s.introPlayed = true
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s)).introPlayed)
        // Another Mac's settings never say the intro played here.
        #expect(s.forSync().introPlayed == false)
        #expect(AppSettings().applyingSynced(s).introPlayed == false)
        #expect(s.applyingSynced(AppSettings()).introPlayed)
        #expect(UsageStats.unreportedSettings.contains("introPlayed"))
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func followsDiasSevenSteps() {
        // 0: only the strip, Mute and Skip fading in over 4 s; the cover hidden and blurred.
        let start = Intro.frame(at: 0)
        #expect(start.controls == 0 && start.title == 0 && start.stage == 1 && start.coverBlur == 16)
        #expect(Intro.frame(at: 2).controls == 0.5)
        #expect(Intro.frame(at: 4).controls == 1 && Intro.frame(at: 4).title == 0)
        // 4.0: the first title comes in over 3 s.
        #expect(Intro.frame(at: 5.5).title == 0.5)
        #expect(Intro.frame(at: 7).title == 1 && Intro.frame(at: 7).move == 0 && Intro.frame(at: 7).subtitle == 0)
        // 7.0: both titles move for 5 s, the second coming in, then hold for 1 s.
        #expect(Intro.frame(at: 9.5).move == 0.5 && Intro.frame(at: 9.5).subtitle == 1)
        let hold = Intro.frame(at: 12.5)
        #expect(hold.move == 1 && hold.title == 1 && hold.subtitle == 1 && hold.titleBlur == 0)
        // 13.0: blur 0 → 16 in 0.5 s; 13.5: titles fade over 1.75 s.
        #expect(Intro.frame(at: 13.25).titleBlur == 8)
        #expect(Intro.frame(at: 13.5).titleBlur == 16 && Intro.frame(at: 13.5).title == 1)
        #expect(Intro.frame(at: 15.25).title == 0 && Intro.frame(at: 15.25).subtitle == 0)
        // 15.5: Mute and Skip go; 15.75: the cover comes in over 1.75 s and sharpens.
        #expect(Intro.frame(at: 15.5).controls == 1 && Intro.frame(at: 16).controls == 0)
        #expect(Intro.frame(at: 15.75).stage == 1 && Intro.frame(at: 15.75).coverBlur == 16)
        #expect(Intro.frame(at: 16.625).stage == 0.5 && Intro.frame(at: 16.625).coverBlur == 8)
        #expect(!Intro.frame(at: 17.4).ended)
        // 17.5: the intro ends and onboarding starts.
        #expect(Intro.frame(at: Intro.length).ended && Intro.frame(at: 30).ended)
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func skipFadesToTheCoverAtOnce() {
        // Skipped at 8 s: the titles and the strip go and the cover sharpens in 0.6 s, not at 17.5 s.
        let at = Intro.frame(at: 8, skippedAt: 8)
        #expect(at == Intro.frame(at: 8))
        let mid = Intro.frame(at: 8.3, skippedAt: 8)
        #expect(abs(mid.stage - 0.5) < 1e-9 && abs(mid.coverBlur - 8) < 1e-9 && abs(mid.title - 0.5) < 1e-9)
        #expect(Intro.frame(at: 8 + Intro.skipFade, skippedAt: 8).ended)
        // Not skipped, or skipped once it has ended: the show's own frames.
        #expect(Intro.frame(at: 5, skippedAt: nil) == Intro.frame(at: 5))
        #expect(Intro.frame(at: 18, skippedAt: 18) == Intro.frame(at: 18))
    }

    @Test func everyFadeIsEaseInEaseOut() {
        #expect(Intro.ease(0) == 0 && Intro.ease(1) == 1 && Intro.ease(0.5) == 0.5)
        // Slow at both ends.
        #expect(Intro.ease(0.1) < 0.1 && Intro.ease(0.9) > 0.9)
        var last = -1.0
        for t in stride(from: 0.0, through: Intro.length, by: 0.05) {
            let f = Intro.frame(at: t)
            for v in [f.controls, f.title, f.subtitle, f.move, f.stage] { #expect((0...1).contains(v)) }
            #expect(f.move >= last)
            last = f.move
        }
    }

    @Test func stripLoopsWithoutAGap() {
        let count = 5
        let pitch = Intro.panelWidth + Intro.panelGap
        for t in stride(from: 0.0, through: 120, by: 0.7) {
            let xs = (0..<count).map { Intro.panelX(index: $0, count: count, at: t) }.sorted()
            // Every panel is somewhere on the loop, one pitch apart: the window (928 pt) is always covered.
            #expect(xs.first! >= -pitch && xs.first! <= 0)
            for (a, b) in zip(xs, xs.dropFirst()) { #expect(abs(b - a - pitch) < 0.001) }
            #expect(xs.last! + Intro.panelWidth >= 928)
        }
        #expect(Intro.poleSpeed > Intro.stripSpeed, "the poles move faster than the paintings: parallax")
    }

    @Test(.bug("https://github.com/VictorKildahl/cra/issues/1877"))
    func musicFitsTheShowAndFadesUnderTheCover() {
        #expect(!Intro.score.isEmpty)
        for n in Intro.score {
            #expect(n.at >= 0 && n.at + n.length <= Intro.musicLength)
            #expect(n.gain > 0 && n.gain <= 0.15)
        }
        // A bell on each title and on the welcome.
        let bells = Set(Intro.score.filter { $0.voice == .bell }.map(\.at))
        #expect(bells.contains(4.0) && bells.contains(7.0) && bells.contains(15.75))
        #expect(Intro.musicLevel(at: 0) == 0 && Intro.musicLevel(at: 1) == 1 && Intro.musicLevel(at: Intro.length) == 1)
        #expect(Intro.musicLevel(at: Intro.musicLength) == 0)
        #expect(abs(Intro.Note(at: 0, midi: 69, length: 1, gain: 0.1, voice: .bell).frequency - 440) < 0.001)
    }
}
