// Fun.swift: the pure logic behind Dilat's fun bundle (Rounds 5 and 5b). Foundation only, no AppKit,
// so every rule here is covered by the headless tests in SelfTest.swift.
//
//   state -> icon            eyeIcon(for:)
//   animation frames         animationFrames(_:reduceMotion:)
//   pupil follows pointer    gazeSteps(pointer:icon:)
//   random puyat line        pickPuyatLine(hour:sessionOn:previous:using:)   (lines: PuyatLines.swift)
//   puyat streak             addAwakeTime(_:from:to:calendar:), puyatTodayText(_:)
//   midnight reminder        midnightReminderDue(...)

import Foundation

// MARK: - Icons

/// Every eye the menu bar can show. Drawn in Icons.swift.
enum EyeIcon: String, CaseIterable {
    case sleepy = "sleepy"              // off (default): half-closed lid, "z z"
    case crossEyed = "cross-eyed"       // Keep Mac awake, screen may sleep
    case wideOpen = "wide-open"         // Keep screen on (and timers)
    case twitch = "twitch"              // timer with 5 minutes or less left
    case teardrop = "teardrop"          // timer in its last minute
    case sideGlance = "side-glance"     // waiting for an app or download to finish
    case lightning = "lightning"        // screen on while "on power only" is active
    case bloodshot = "bloodshot"        // screen on, and kept awake more than 8 h today
    case kape = "kape"                  // Kape mode: a coffee cup in the eye
    case closedZzz = "closed-zzz"       // just stopped: closed eye, Zzz (about 4 s)
    case yawn = "yawn"                  // animation only: the yawn played on Stop

    /// Open, awake eyes. Only these blink.
    var blinks: Bool {
        switch self {
        case .sleepy, .closedZzz, .yawn: return false
        default: return true
        }
    }

    /// Eyes whose pupil turns towards the mouse pointer.
    var followsPointer: Bool {
        switch self {
        case .sideGlance, .closedZzz, .yawn: return false
        default: return true
        }
    }

    /// How many frames `EyePose.step` can address (1 = the icon has no frames).
    var stepCount: Int {
        switch self {
        case .crossEyed: return dizzySteps      // 0 = at rest, 1... = pupils circling
        case .closedZzz: return 3               // z, z z, z z z
        case .yawn: return 4
        default: return 1
        }
    }

    /// The frame shown when nothing is animating.
    var restingStep: Int {
        switch self {
        case .closedZzz: return 2
        case .yawn: return 2
        default: return 0
        }
    }

    var accessibilityLabel: String {
        switch self {
        case .sleepy, .closedZzz, .yawn: return "Dilat: off"
        case .crossEyed: return "Dilat: on, Mac awake, screen may sleep"
        case .sideGlance: return "Dilat: on, waiting for an app to finish"
        case .twitch: return "Dilat: on, 5 minutes or less left"
        case .teardrop: return "Dilat: on, last minute"
        case .kape: return "Dilat: on, kape mode"
        case .lightning: return "Dilat: on, screen on, power only"
        case .bloodshot: return "Dilat: on, screen on, over 8 hours today"
        case .wideOpen: return "Dilat: on, screen on"
        }
    }
}

let twitchSeconds: TimeInterval = 5 * 60        // timer: twitching eye from here down
let teardropSeconds: TimeInterval = 60          // timer: teardrop in the last minute
let bloodshotSeconds: TimeInterval = 8 * 3600   // bloodshot once today's total passes 8 h
let zzzSeconds: TimeInterval = 4                // how long the closed "Zzz" eye stays after a stop
let dizzySteps = 8                              // frames in one turn of the dizzy wobble

/// Everything the icon depends on.
struct IconContext: Equatable {
    var option: AwakeOption?                    // nil = nothing running
    var secondsLeft: TimeInterval? = nil        // timers only (also Kape mode)
    var powerOnly: Bool = false                 // "Keep awake while on power only" is ticked
    var awakeTodaySeconds: TimeInterval = 0     // the puyat streak
    var justStopped: Bool = false               // a session ended less than about 4 s ago
}

/// Pure mapping: state -> icon. The first rule that matches wins:
///   1. off                                  closed "Zzz" eye just after a stop, else sleepy
///   2. a timer in its last minute           teardrop
///   3. a timer with 5 min or less left      twitch
///   4. waiting for an app                   side glance
///   5. Keep Mac awake, screen may sleep     cross-eyed (also with "on power only" ticked)
///   6. Kape mode                            kape
///   7. screen on, over 8 h awake today      bloodshot
///   8. screen on, "on power only" ticked    lightning
///   9. screen on                            wide open
func eyeIcon(for c: IconContext) -> EyeIcon {
    guard let option = c.option else { return c.justStopped ? .closedZzz : .sleepy }
    if option.timerMinutes != nil, let left = c.secondsLeft {
        if left <= teardropSeconds { return .teardrop }
        if left <= twitchSeconds { return .twitch }
    }
    switch option {
    case .untilAppFinishes: return .sideGlance
    case .macAwake: return .crossEyed
    case .kape: return .kape
    case .screenOn, .screenOnFor:
        if c.awakeTodaySeconds > bloodshotSeconds { return .bloodshot }
        if c.powerOnly { return .lightning }
        return .wideOpen
    }
}

// MARK: - Poses and animation frames

/// One drawing of an icon: the icon plus the small things animation changes.
struct EyePose: Hashable {
    var icon: EyeIcon
    var lid: Int = 0        // 0 open, 1 half shut, 2 shut (blink frames)
    var gazeX: Int = 0      // -2...2: pupil turned towards the pointer (right is positive)
    var gazeY: Int = 0      // -2...2 (up is positive)
    var step: Int = 0       // frame inside the dizzy wobble / yawn / Zzz

    init(_ icon: EyeIcon, lid: Int = 0, gazeX: Int = 0, gazeY: Int = 0, step: Int? = nil) {
        self.icon = icon
        self.lid = lid
        self.gazeX = gazeX
        self.gazeY = gazeY
        self.step = step ?? icon.restingStep
    }

    /// The same pose with out-of-range values clamped and the fields this icon ignores cleared,
    /// so equal-looking poses compare equal (used as the image cache key).
    var normalized: EyePose {
        var p = self
        p.lid = icon.blinks ? max(0, min(2, lid)) : 0
        p.gazeX = icon.followsPointer ? max(-2, min(2, gazeX)) : 0
        p.gazeY = icon.followsPointer && icon != .sleepy ? max(-2, min(2, gazeY)) : 0
        p.step = max(0, min(icon.stepCount - 1, step))
        return p
    }
}

struct AnimationFrame: Equatable {
    var pose: EyePose
    var seconds: TimeInterval
}

enum EyeAnimation: Equatable {
    case blink(EyeIcon)     // one blink of an open eye
    case dizzyWobble        // once, when Keep Mac awake turns on
    case stop               // on Stop: a yawn, then the closed "Zzz" eye for about 4 s
}

/// The frames of an animation. With Reduce Motion on, nothing moves: blink and wobble are empty,
/// and Stop is only the still "Zzz" eye (it is a state, shown for about 4 s, not motion).
func animationFrames(_ animation: EyeAnimation, reduceMotion: Bool) -> [AnimationFrame] {
    switch animation {
    case let .blink(icon):
        guard !reduceMotion, icon.blinks else { return [] }
        return [AnimationFrame(pose: EyePose(icon, lid: 1), seconds: 0.07),
                AnimationFrame(pose: EyePose(icon, lid: 2), seconds: 0.10),
                AnimationFrame(pose: EyePose(icon, lid: 1), seconds: 0.07)]
    case .dizzyWobble:
        guard !reduceMotion else { return [] }
        // Two quick turns of the pupils, ending back at rest.
        let turn = (1..<dizzySteps).map { AnimationFrame(pose: EyePose(.crossEyed, step: $0), seconds: 0.07) }
        return turn + [AnimationFrame(pose: EyePose(.crossEyed, step: 0), seconds: 0.07)] + turn
    case .stop:
        if reduceMotion {
            return [AnimationFrame(pose: EyePose(.closedZzz), seconds: zzzSeconds)]
        }
        let yawn = [0.18, 0.22, 0.42, 0.22].enumerated().map {
            AnimationFrame(pose: EyePose(.yawn, step: $0.offset), seconds: $0.element)
        }
        // "Zzz" floating up: z, then z z, then z z z. Four seconds in total.
        let zzz = [AnimationFrame(pose: EyePose(.closedZzz, step: 0), seconds: 1.0),
                   AnimationFrame(pose: EyePose(.closedZzz, step: 1), seconds: 1.0),
                   AnimationFrame(pose: EyePose(.closedZzz, step: 2), seconds: zzzSeconds - 2.0)]
        return yawn + zzz
    }
}

func totalSeconds(_ frames: [AnimationFrame]) -> TimeInterval {
    frames.reduce(0) { $0 + $1.seconds }
}

/// Seconds until the next blink: random, 30 to 60.
func nextBlinkDelay<G: RandomNumberGenerator>(using rng: inout G) -> TimeInterval {
    TimeInterval.random(in: 30...60, using: &rng)
}

// MARK: - Pupil follows the pointer

let pointerFollowRadius: Double = 150       // points around the icon
let pointerIdleInterval: TimeInterval = 0.5 // how often the app looks for the pointer while it is far
let pointerNearInterval: TimeInterval = 0.1 // about 10 Hz while it is near

/// Pupil offset in steps of -2...2 for a pointer near the icon, nil when it is farther than `radius`.
/// Both points are in the same screen coordinates (y grows upwards).
func gazeSteps(pointerX: Double, pointerY: Double, iconX: Double, iconY: Double,
               radius: Double = pointerFollowRadius) -> (x: Int, y: Int)? {
    let dx = pointerX - iconX, dy = pointerY - iconY
    guard (dx * dx + dy * dy).squareRoot() <= radius else { return nil }
    func step(_ d: Double) -> Int { max(-2, min(2, Int((d / 30).rounded()))) }
    return (step(dx), step(dy))
}

// MARK: - Random puyat line

enum PuyatTime: Equatable {
    case afterMidnight      // 12:00 AM - 4:59 AM
    case morning            // 5:00 AM - 8:59 AM
    case other
}

func puyatTime(hour: Int) -> PuyatTime {
    switch hour {
    case 0..<5: return .afterMidnight
    case 5..<9: return .morning
    default: return .other
    }
}

/// The lines that fit the moment: `timed` are the time-of-day ones (may be empty).
func puyatPools(hour: Int, sessionOn: Bool) -> (general: [String], timed: [String]) {
    let general = puyatLinesAnytime + (sessionOn ? puyatLinesWhileAwake : puyatLinesWhileOff)
    switch puyatTime(hour: hour) {
    case .afterMidnight: return (general, puyatLinesAfterMidnight)
    case .morning: return (general, puyatLinesMorning)
    case .other: return (general, [])
    }
}

/// Share of picks that come from the time-of-day lines while their window is open.
let puyatTimedPercent = 40

/// Picks the grey line for one opening of the menu. Never returns `previous`.
func pickPuyatLine<G: RandomNumberGenerator>(hour: Int, sessionOn: Bool, previous: String?,
                                             using rng: inout G) -> String {
    let pools = puyatPools(hour: hour, sessionOn: sessionOn)
    let general = pools.general.filter { $0 != previous }
    let timed = pools.timed.filter { $0 != previous }
    let useTimed = !timed.isEmpty && (general.isEmpty || Int.random(in: 0..<100, using: &rng) < puyatTimedPercent)
    let pool = useTimed ? timed : general
    return pool.randomElement(using: &rng) ?? "Kape muna."
}

// MARK: - Puyat streak ("Puyat today: 6h 12m")

/// Time kept awake by Dilat on one local day.
struct PuyatTally: Equatable {
    var day: String         // local date, "2026-11-10"
    var seconds: Double
}

func dayKey(_ date: Date, calendar: Calendar) -> String {
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
}

/// A gap this long between two ticks (they come every 5 s) means the Mac slept or the app stalled.
let maxAwakeGap: TimeInterval = 120

/// Adds the awake time between `from` and `to` to the tally of `to`'s local day.
/// - A new day starts from zero: only the part after local midnight counts for today.
/// - A gap longer than `maxGap` is not counted (the Mac was asleep, so nobody was puyat).
func addAwakeTime(_ tally: PuyatTally?, from: Date, to: Date, calendar: Calendar,
                  maxGap: TimeInterval = maxAwakeGap) -> PuyatTally {
    let today = dayKey(to, calendar: calendar)
    var result = PuyatTally(day: today, seconds: tally?.day == today ? (tally?.seconds ?? 0) : 0)
    guard to > from, to.timeIntervalSince(from) <= maxGap else { return result }
    let start = max(from, calendar.startOfDay(for: to))
    result.seconds += to.timeIntervalSince(start)
    return result
}

/// Today's total: zero when the stored tally is from another day (the daily reset).
func awakeToday(_ tally: PuyatTally?, now: Date, calendar: Calendar) -> Double {
    guard let tally, tally.day == dayKey(now, calendar: calendar) else { return 0 }
    return max(0, tally.seconds)
}

/// "6h 12m", "12m", "0m".
func formatPuyat(_ seconds: Double) -> String {
    let minutes = Int(max(0, seconds) / 60)
    return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
}

func puyatTodayText(_ seconds: Double) -> String {
    "Puyat today: \(formatPuyat(seconds))"
}

// MARK: - Branding (Round 5c)

let appName = "Dilat"
let appVersion = "1.3"                          // must match CFBundleShortVersionString (checked by --self-test)
let appBundleID = "com.jzplabs.dilat"           // must match CFBundleIdentifier (checked by --self-test)
let makerName = "JZP Labs"
let makerSite = "jzplabs.com"
let makerURL = "https://jzplabs.com"
let copyrightText = "© 2026 JZP Labs. MIT License."
let midnightNotificationID = appBundleID + ".midnight"

/// The small grey line at the bottom of the menu: "Dilat 1.3 · JZP Labs".
func footerText(version: String = appVersion) -> String {
    "\(appName) \(version) · \(makerName)"
}

// MARK: - Midnight reminder

let midnightReminderText = "Hatinggabi na! Matulog ka na. 😴"

/// True on the first check after local midnight while a session is running.
/// `previous` is the time of the check before this one. `window`: how late after 00:00 the reminder
/// still makes sense (a Mac that slept through midnight and woke at 7 AM stays quiet).
func midnightReminderDue(enabled: Bool, sessionRunning: Bool, previous: Date, now: Date,
                         calendar: Calendar, window: TimeInterval = 300) -> Bool {
    guard enabled, sessionRunning, now > previous, !calendar.isDate(previous, inSameDayAs: now) else { return false }
    return now.timeIntervalSince(calendar.startOfDay(for: now)) <= window
}
