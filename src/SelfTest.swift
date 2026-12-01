// SelfTest.swift: headless tests. No AppKit.
//   runCoreSelfTests()  pure logic: option -> arguments, status text, title, parsing, power rule.
//   runLiveSelfTest()   starts real caffeinate processes, checks `pmset -g assertions`, stops them.
//   runHold(seconds:)   helper used by the live test to prove "kill -9 the app => no orphan caffeinate".

import Foundation
import Darwin

private var passes = 0
private var failures = 0

private func check(_ ok: Bool, _ name: String, _ detail: String = "") {
    if ok { passes += 1; print("PASS: \(name)") }
    else { failures += 1; print("FAIL: \(name) \(detail)") }
}

private func eq<T: Equatable>(_ got: T, _ want: T, _ name: String) {
    check(got == want, name, "got \(got), want \(want)")
}

private func resetCounters() { passes = 0; failures = 0 }

private func summary(_ label: String) -> Int32 {
    print("\(label): \(passes) passed, \(failures) failed")
    return failures == 0 ? 0 : 1
}

// MARK: - Pure tests

private let sampleAssertions: String = [
    "2026-11-10 18:58:38 +0000 ",
    "Assertion status system-wide:",
    "   PreventUserIdleDisplaySleep    1",
    "Listed by owning process:",
    "   pid 1421(caffeinate): [0x0000010400018316] 00:52:37 PreventUserIdleDisplaySleep named: \"caffeinate command-line tool\"  ",
    "\tDetails: caffeinate asserting on behalf of Process ID 1290",
    "\tCreated for PID: 1290. ",
    "\tLocalized=THE CAFFEINATE TOOL IS PREVENTING SLEEP.",
    "\tTimeout will fire in 224 secs Action=TimeoutActionRelease",
    "   pid 363(powerd): [0x000003980008859a] 20:41:37 ExternalMedia named: \"com.apple.powermanagement.externalmediamounted\"  ",
    "   pid 77(Some App (beta)): [0x0000000000000001] 00:00:05 PreventUserIdleSystemSleep named: \"Playing video\"",
    "Kernel Assertions: 0x104=USB,MAGICWAKE",
    "   id=590  level=255 0x100=MAGICWAKE creat= description=en0 owner=IOSkywalkNetworkBSDClient",
].joined(separator: "\n")

func runCoreSelfTests() -> Int32 {
    resetCounters()
    let own: Int32 = 4242
    let w = ["-w", "4242"]

    // option -> arguments (every menu option, each with the own-pid safety flag)
    eq(caffeinateArguments(for: .screenOn, ownPID: own), ["-d", "-i"] + w, "screen on => -d -i -w own")
    eq(caffeinateArguments(for: .macAwake, ownPID: own), ["-i", "-s"] + w, "Mac awake => -i -s -w own")
    for p in timerPresets {
        eq(caffeinateArguments(for: .screenOnFor(minutes: p.minutes), ownPID: own),
           ["-d", "-i", "-t", String(p.minutes * 60)] + w, "timer \(p.title) => -d -i -t \(p.minutes * 60) -w own")
    }
    eq(caffeinateArguments(for: .screenOnFor(minutes: 90), ownPID: own),
       ["-d", "-i", "-t", "5400"] + w, "custom 90 min => -t 5400")
    eq(caffeinateArguments(for: .screenOnFor(minutes: 0), ownPID: own),
       ["-d", "-i", "-t", "60"] + w, "0 min clamps to 60 s")
    eq(caffeinateArguments(for: .untilAppFinishes(pid: 999, name: "Safari"), ownPID: own),
       ["-i"] + w, "until app finishes => -i -w own (app watches pid 999 itself)")
    eq(caffeinateArguments(for: .kape, ownPID: own), ["-d", "-i", "-t", "1800"] + w, "Kape mode => -d -i -t 1800 -w own")
    eq(AwakeOption.kape.timerMinutes, 30, "Kape mode is a 30 minute timer")
    eq(AwakeOption.screenOn.timerMinutes, nil, "screen on has no timer")
    let all: [AwakeOption] = [.screenOn, .macAwake, .screenOnFor(minutes: 15), .kape,
                              .untilAppFinishes(pid: 999, name: "X")]
    for o in all {
        let a = caffeinateArguments(for: o, ownPID: own)
        check(a.suffix(2) == ["-w", "4242"], "own-pid flag is last: \(o)")
        check(a.filter { $0 == "-w" }.count == 1, "exactly one -w (caffeinate honours only the last): \(o)")
        check(!a.contains("999"), "target pid never passed to caffeinate: \(o)")
    }
    eq(AwakeOption.untilAppFinishes(pid: 999, name: "X").watchedPID, 999, "watchedPID for app option")
    eq(AwakeOption.screenOn.watchedPID, nil, "no watchedPID for screen on")
    eq(caffeinatePath, "/usr/bin/caffeinate", "caffeinate path is the system one")

    // presets
    eq(timerPresets.map { $0.minutes }, [15, 30, 60, 120, 240, 480], "presets 15m,30m,1h,2h,4h,8h")

    // custom minutes input
    eq(parseCustomMinutes("45"), 45, "custom '45'")
    eq(parseCustomMinutes(" 90 \n"), 90, "custom ' 90 '")
    eq(parseCustomMinutes("10080"), 10080, "custom max")
    for bad in ["", "0", "-5", "abc", "1.5", "10081", "٣", "1e3", "5 min"] {
        eq(parseCustomMinutes(bad), nil, "custom rejects '\(bad)'")
    }

    // power rule
    eq(shouldStopForPower(powerOnlyEnabled: true, onBattery: true), true, "power-only + battery => stop")
    eq(shouldStopForPower(powerOnlyEnabled: true, onBattery: false), false, "power-only + AC => keep")
    eq(shouldStopForPower(powerOnlyEnabled: false, onBattery: true), false, "toggle off + battery => keep")
    eq(shouldStopForPower(powerOnlyEnabled: false, onBattery: false), false, "toggle off + AC => keep")

    // status line + bar title
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    let fmt: (Date) -> String = { _ in "3:45 PM" }
    eq(statusText(nil, formatTime: fmt), "Dilat: tulog na · Mac sleeps normally", "status off (Taglish)")
    eq(statusText(AwakeSession(option: .screenOn, startedAt: t0, endsAt: nil), formatTime: fmt),
       "Dilat: gising pa · until you stop", "status screen on (Taglish)")
    eq(statusText(AwakeSession(option: .macAwake, startedAt: t0, endsAt: nil), formatTime: fmt),
       "Dilat: gising pa · screen may sleep · until you stop", "status Mac awake")
    eq(statusText(AwakeSession(option: .screenOnFor(minutes: 30), startedAt: t0, endsAt: t0 + 1800), formatTime: fmt),
       "Dilat: gising pa · until 3:45 PM", "status timer (Taglish)")
    eq(statusText(AwakeSession(option: .kape, startedAt: t0, endsAt: t0 + 1800), formatTime: fmt),
       "Dilat: gising pa · kape mode · until 3:45 PM", "status Kape mode")
    eq(statusText(AwakeSession(option: .untilAppFinishes(pid: 1, name: "Safari"), startedAt: t0, endsAt: nil), formatTime: fmt),
       "Dilat: gising pa · until Safari finishes", "status app")

    func title(_ secs: Double) -> String {
        barTitle(AwakeSession(option: .screenOnFor(minutes: 600), startedAt: t0, endsAt: t0 + secs), now: t0)
    }
    eq(title(42 * 60), "42m", "bar title 42m")
    eq(title(41 * 60 + 30), "42m", "bar title rounds up")
    eq(title(59), "1m", "bar title never 0m while running")
    eq(title(60 * 60), "1h00m", "bar title 1h00m")
    eq(title(90 * 60), "1h30m", "bar title 1h30m")
    eq(title(0), "", "bar title empty when due")
    eq(barTitle(AwakeSession(option: .screenOn, startedAt: t0, endsAt: nil), now: t0), "", "no title for open-ended")
    eq(barTitle(nil, now: t0), "", "no title when off")

    // pmset assertion parsing + summary
    let parsed = parseAssertions(sampleAssertions)
    eq(parsed.count, 3, "parsed 3 assertions (kernel section ignored)")
    if parsed.count == 3 {
        eq(parsed[0].pid, 1421, "assertion 0 pid")
        eq(parsed[0].processName, "caffeinate", "assertion 0 process")
        eq(parsed[0].type, "PreventUserIdleDisplaySleep", "assertion 0 type")
        eq(parsed[0].createdForPID, 1290, "assertion 0 created-for pid")
        eq(parsed[0].timeoutSeconds, 224, "assertion 0 timeout")
        eq(parsed[0].duration, "00:52:37", "assertion 0 duration")
        eq(parsed[2].processName, "Some App (beta)", "process name with parentheses")
        eq(parsed[2].name, "Playing video", "assertion name")
    }
    let text = summarizeAssertions(parsed, nameForPID: { $0 == 1290 ? "Terminal" : nil })
    check(text.contains("caffeinate (pid 1421): keeps the screen on"), "summary names process + type")
    check(text.contains("on behalf of: Terminal (pid 1290)"), "summary resolves created-for name")
    check(text.contains("Some App (beta) (pid 77): keeps the Mac awake while idle"), "summary lists second blocker")
    check(text.contains("Other power assertions"), "summary has an 'other' section")
    let otherPart = text.components(separatedBy: "Other power assertions").last ?? ""
    check(otherPart.contains("powerd") && !otherPart.contains("caffeinate"), "ExternalMedia is not a sleep blocker")
    check(summarizeAssertions([]).contains("Nothing. The Mac can sleep normally."), "summary for empty list")

    // Round 2: quit cleanup + "stop all" (pure parts; no real signal is sent here)
    var argsBuf: [UInt8] = [3, 0, 0, 0]
    argsBuf += Array("/usr/bin/caffeinate".utf8) + [0, 0, 0]
    argsBuf += Array("caffeinate".utf8) + [0] + Array("-i".utf8) + [0] + Array("-s".utf8) + [0]
    argsBuf += Array("SHELL=/bin/zsh".utf8) + [0]
    eq(parseProcArgs(argsBuf) ?? [], ["caffeinate", "-i", "-s"], "KERN_PROCARGS2 parse: argc strings only, env ignored")
    eq(parseProcArgs([1, 0]), nil, "KERN_PROCARGS2 parse: short buffer rejected")
    eq(appName(fromPath: "/Applications/Orca.app/Contents/Frameworks/Orca Helper.app/Contents/MacOS/Orca Helper"),
       "Orca", "app name = outermost .app")
    eq(appName(fromPath: "/usr/bin/zsh"), nil, "no app name for a plain binary")
    let orcaCaff = OtherCaffeinate(pid: 1421, arguments: ["caffeinate", "-i", "-s", "-w", "1290"], parentApp: "Orca")
    eq(orcaCaff.commandLine, "caffeinate -i -s -w 1290", "listing shows the arguments")
    eq(orcaCaff.summary, "pid 1421 · caffeinate -i -s -w 1290 · started by Orca", "listing line: pid, arguments, parent app")
    eq(stopAllPrompt(count: 2), "Stop 2 other keep-awake processes? Apps that started them (e.g. Orca) may start them again.", "confirm text (many)")
    eq(stopAllPrompt(count: 1), "Stop 1 other keep-awake process? Apps that started them (e.g. Orca) may start them again.", "confirm text (one)")

    // stopProcesses only signals pids that pass isTarget; never pid <= 1 style pids, never this process
    var sent: [(Int32, Int32)] = []
    let fake: (Int32, Int32) -> Int32 = { sent.append(($0, $1)); return 0 }
    let refused = stopProcesses([555_555_551, 555_555_552], grace: 0.05, isTarget: { _ in false }, send: fake)
    eq(refused.skipped.count, 2, "non-caffeinate pids are skipped")
    check(sent.isEmpty, "non-caffeinate pids get no signal")
    check(!isThisUsersCaffeinate(1) && !isThisUsersCaffeinate(0) && !isThisUsersCaffeinate(getpid()),
          "launchd (1), 0 and this app are never targets")
    check(!isThisUsersCaffeinate(555_555_553), "a pid that does not exist is not a target")
    sent = []
    let only: Int32 = 555_555_554     // does not exist, so it "dies" immediately after SIGTERM
    let ok = stopProcesses([only, only], grace: 0.05, isTarget: { $0 == only }, send: fake)
    check(sent.count == 1 && sent[0].0 == only && sent[0].1 == SIGTERM, "target gets exactly one SIGTERM", "\(sent)")
    check(ok.forceKilled.isEmpty && ok.survivors.isEmpty, "no SIGKILL when the pid is already gone")

    runFunSelfTests()

    return summary("core self-test")
}

// MARK: - Fun bundle tests (Rounds 5, 5b, 5c): all pure

/// Repeatable random numbers for the tests (SplitMix64).
private struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private func runFunSelfTests() {
    let app = AwakeOption.untilAppFinishes(pid: 999, name: "Safari")
    func icon(_ option: AwakeOption?, left: TimeInterval? = nil, power: Bool = false,
              today: TimeInterval = 0, stopped: Bool = false) -> EyeIcon {
        eyeIcon(for: IconContext(option: option, secondsLeft: left, powerOnly: power,
                                 awakeTodaySeconds: today, justStopped: stopped))
    }

    // state -> icon, for every menu option
    eq(icon(nil), .sleepy, "icon: off => sleepy (default)")
    eq(icon(nil, stopped: true), .closedZzz, "icon: just stopped => closed eye with Zzz")
    eq(icon(nil, power: true, today: 99_999), .sleepy, "icon: off stays sleepy whatever the toggles say")
    eq(icon(.macAwake), .crossEyed, "icon: Keep Mac awake => cross-eyed")
    eq(icon(.macAwake, power: true), .crossEyed, "icon: Keep Mac awake + power only => cross-eyed")
    eq(icon(.macAwake, today: 9 * 3600), .crossEyed, "icon: Keep Mac awake after 9 h => still cross-eyed")
    eq(icon(.screenOn), .wideOpen, "icon: Keep screen on => wide open")
    eq(icon(.screenOn, left: 30), .wideOpen, "icon: no timer, so no twitch or tear for Keep screen on")
    eq(icon(.screenOn, power: true), .lightning, "icon: screen on + power only => lightning")
    eq(icon(.screenOn, today: 8 * 3600 + 1), .bloodshot, "icon: screen on, over 8 h today => bloodshot")
    eq(icon(.screenOn, today: 8 * 3600), .wideOpen, "icon: exactly 8 h is not yet bloodshot")
    eq(icon(.screenOn, power: true, today: 9 * 3600), .bloodshot, "icon: bloodshot wins over lightning")
    for p in timerPresets {
        eq(icon(.screenOnFor(minutes: p.minutes), left: Double(p.minutes * 60)), .wideOpen, "icon: timer \(p.title), just started => wide open")
    }
    eq(icon(.screenOnFor(minutes: 90), left: 5400), .wideOpen, "icon: custom timer => wide open")
    eq(icon(.screenOnFor(minutes: 30), left: 301), .wideOpen, "icon: timer, 5 min 1 s left => wide open")
    eq(icon(.screenOnFor(minutes: 30), left: 300), .twitch, "icon: timer, 5 min left => twitch")
    eq(icon(.screenOnFor(minutes: 30), left: 61), .twitch, "icon: timer, 61 s left => twitch")
    eq(icon(.screenOnFor(minutes: 30), left: 60), .teardrop, "icon: timer, last minute => teardrop")
    eq(icon(.screenOnFor(minutes: 30), left: 1), .teardrop, "icon: timer, last second => teardrop")
    eq(icon(.screenOnFor(minutes: 3), left: 180), .twitch, "icon: a 3 minute timer twitches from the start")
    eq(icon(.screenOnFor(minutes: 30), left: 200, power: true, today: 9 * 3600), .twitch, "icon: the last minutes win over bloodshot and lightning")
    eq(icon(.screenOnFor(minutes: 30), left: 1800, power: true), .lightning, "icon: timer + power only => lightning")
    eq(icon(.kape, left: 1800), .kape, "icon: Kape mode => coffee cup in the eye")
    eq(icon(.kape, left: 1800, power: true, today: 9 * 3600), .kape, "icon: Kape mode keeps its cup")
    eq(icon(.kape, left: 240), .twitch, "icon: Kape mode, 4 min left => twitch")
    eq(icon(.kape, left: 30), .teardrop, "icon: Kape mode, last minute => teardrop")
    eq(icon(app), .sideGlance, "icon: waiting for an app => side glance")
    eq(icon(app, power: true, today: 9 * 3600), .sideGlance, "icon: waiting for an app keeps the side glance")
    eq(icon(.screenOn, stopped: true), .wideOpen, "icon: 'just stopped' is ignored while a session runs")
    let everyOption: [AwakeOption] = [.screenOn, .macAwake, .kape, app] + timerPresets.map { .screenOnFor(minutes: $0.minutes) }
    for o in everyOption {
        let i = icon(o, left: o.timerMinutes.map { Double($0 * 60) })
        let screenKeptOn = caffeinateArguments(for: o, ownPID: 1).contains("-d")
        check((i == .wideOpen || i == .kape) == screenKeptOn, "icon: single open eye exactly when the screen is kept on (-d): \(o)")
        check(i != .sleepy && i != .closedZzz, "icon: never a sleeping eye while running: \(o)")
    }
    var reachable = Set<EyeIcon>()
    for o in everyOption.map(Optional.some) + [nil] {
        for left in [nil, 30.0, 200.0, 4000.0] as [TimeInterval?] {
            for power in [false, true] {
                for today in [0.0, 9.0 * 3600] {
                    for stopped in [false, true] {
                        reachable.insert(icon(o, left: left, power: power, today: today, stopped: stopped))
                    }
                }
            }
        }
    }
    eq(reachable, Set(EyeIcon.allCases).subtracting([.yawn]), "icon: every state icon is reachable; yawn is animation only")
    eq(EyeIcon.allCases.count, 11, "11 icons: 3 from Round 5, 8 from Round 5b")
    eq(Set(EyeIcon.allCases.map { $0.rawValue }).count, EyeIcon.allCases.count, "icon file names are unique")
    check(EyeIcon.allCases.allSatisfy { $0.accessibilityLabel.hasPrefix("Dilat: ") }, "every icon has an accessibility label")

    // poses
    eq(EyePose(.sideGlance, gazeX: 2, gazeY: -2).normalized, EyePose(.sideGlance), "pose: side glance ignores the pointer")
    eq(EyePose(.sleepy, lid: 2, gazeX: 9, gazeY: 2).normalized, EyePose(.sleepy, gazeX: 2), "pose: sleepy follows left/right only, never blinks")
    eq(EyePose(.wideOpen, lid: 7, gazeX: -9, gazeY: 9, step: 5).normalized, EyePose(.wideOpen, lid: 2, gazeX: -2, gazeY: 2, step: 0), "pose: values are clamped")
    eq(EyePose(.closedZzz).step, 2, "pose: the resting Zzz eye shows all three z's")

    // animations, and Reduce Motion turning them off
    let blink = animationFrames(.blink(.wideOpen), reduceMotion: false)
    eq(blink.map { $0.pose.lid }, [1, 2, 1], "blink: half shut, shut, half shut")
    check(blink.allSatisfy { $0.pose.icon == .wideOpen } && totalSeconds(blink) < 0.5, "blink: same icon, under half a second")
    eq(animationFrames(.blink(.sleepy), reduceMotion: false), [], "blink: the sleepy eye does not blink")
    eq(animationFrames(.blink(.closedZzz), reduceMotion: false), [], "blink: the closed eye does not blink")
    for i in EyeIcon.allCases where i.blinks {
        eq(animationFrames(.blink(i), reduceMotion: false).count, 3, "blink: \(i.rawValue) blinks")
        eq(animationFrames(.blink(i), reduceMotion: true), [], "reduce motion: no blink for \(i.rawValue)")
    }
    let wobble = animationFrames(.dizzyWobble, reduceMotion: false)
    check(!wobble.isEmpty && wobble.allSatisfy { $0.pose.icon == .crossEyed }, "wobble: cross-eyed frames")
    eq(Set(wobble.map { $0.pose.step }), Set(0..<dizzySteps), "wobble: the pupils go all the way round")
    check(totalSeconds(wobble) < 1.5, "wobble: short (under 1.5 s)", "\(totalSeconds(wobble))")
    eq(animationFrames(.dizzyWobble, reduceMotion: true), [], "reduce motion: no dizzy wobble")
    let stop = animationFrames(.stop, reduceMotion: false)
    eq(stop.prefix(4).map { $0.pose }, (0..<4).map { EyePose(.yawn, step: $0) }, "stop: starts with the 4 yawn frames")
    eq(stop.dropFirst(4).map { $0.pose }, (0..<3).map { EyePose(.closedZzz, step: $0) }, "stop: then z, z z, z z z")
    eq(totalSeconds(Array(stop.dropFirst(4))), zzzSeconds, "stop: the Zzz eye stays about 4 s")
    let stillStop = animationFrames(.stop, reduceMotion: true)
    eq(stillStop, [AnimationFrame(pose: EyePose(.closedZzz), seconds: zzzSeconds)], "reduce motion: Stop shows one still Zzz eye for 4 s, no yawn")
    var rng = SeededRNG(state: 42)
    let delays = (0..<1000).map { _ in nextBlinkDelay(using: &rng) }
    check(delays.allSatisfy { $0 >= 30 && $0 <= 60 }, "blink: next blink is 30 to 60 s away")
    check((delays.max() ?? 0) - (delays.min() ?? 0) > 20, "blink: the interval is random")

    // pupil follows the pointer
    func gaze(_ dx: Double, _ dy: Double) -> [Int]? {
        gazeSteps(pointerX: 500 + dx, pointerY: 900 + dy, iconX: 500, iconY: 900).map { [$0.x, $0.y] }
    }
    eq(gaze(0, 0), [0, 0], "pointer on the icon => looks straight")
    eq(gaze(100, 0), [2, 0], "pointer to the right => pupil right")
    eq(gaze(-20, -100), [-1, -2], "pointer below left => pupil down left")
    eq(gaze(150, 0), [2, 0], "pointer 150 pt away => still followed")
    eq(gaze(151, 0), nil, "pointer 151 pt away => not followed")
    eq(gaze(-120, -120), nil, "pointer 170 pt away diagonally => not followed")
    check(pointerNearInterval == 0.1 && pointerIdleInterval >= 0.5, "pointer: about 10 Hz near, slow check when far")

    // random puyat line
    let allLines = puyatLinesAnytime + puyatLinesWhileAwake + puyatLinesWhileOff + puyatLinesAfterMidnight + puyatLinesMorning
    check(puyatLinesAnytime.count >= 25, "puyat: at least 25 anytime lines", "\(puyatLinesAnytime.count)")
    print("INFO: puyat lines: \(allLines.count) in total (\(puyatLinesAnytime.count) anytime, \(puyatLinesWhileAwake.count) awake, "
          + "\(puyatLinesWhileOff.count) off, \(puyatLinesAfterMidnight.count) after midnight, \(puyatLinesMorning.count) morning)")
    eq(Set(allLines).count, allLines.count, "puyat: no line appears twice")
    check(allLines.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty && $0.count <= 52 }, "puyat: no empty line, none over 52 characters",
          allLines.filter { $0.count > 52 }.joined(separator: " | "))
    for example in ["Isa pa, last na 'to.", "Mamaya na matulog.", "Kape muna.", "5 minutes pa, promise.", "Sino'ng puyat? Ako.",
                    "Tulog is for the weak… joke lang, matulog ka.", "Antok? Di ko kilala 'yan.", "Deadline muna bago kama.",
                    "Gising pa si Mac, gising pa rin ako.", "Barako mode: ON.", "Puyat ka na naman, 'no?"] {
        check(allLines.contains(example), "puyat: has \"\(example)\"")
    }
    check(puyatLinesAfterMidnight.filter { $0.contains("Hatinggabi na") }.count >= 3, "puyat: several 'hatinggabi na' lines")
    eq([0, 4, 5, 8, 9, 12, 23].map { puyatTime(hour: $0) },
       [.afterMidnight, .afterMidnight, .morning, .morning, .other, .other, .other], "puyat: time-of-day windows (12-5 AM, 5-9 AM)")
    for (hour, on) in [(1, true), (1, false), (7, true), (7, false), (14, true), (14, false)] {
        var rng = SeededRNG(state: UInt64(hour * 2 + (on ? 1 : 0)))
        var previous: String?
        var repeats = 0
        var seen = Set<String>()
        for _ in 0..<3000 {
            let line = pickPuyatLine(hour: hour, sessionOn: on, previous: previous, using: &rng)
            if line == previous { repeats += 1 }
            seen.insert(line)
            previous = line
        }
        let label = "hour \(hour), \(on ? "awake" : "off")"
        eq(repeats, 0, "puyat: never the same line twice in a row (\(label), 3000 picks)")
        let pools = puyatPools(hour: hour, sessionOn: on)
        eq(seen, Set(pools.general + pools.timed), "puyat: every fitting line turns up, and nothing else (\(label))")
        check(seen.isDisjoint(with: on ? puyatLinesWhileOff : puyatLinesWhileAwake), "puyat: no \(on ? "off" : "awake") lines (\(label))")
        check(seen.isDisjoint(with: puyatLinesAfterMidnight) == (hour != 1), "puyat: 'hatinggabi' lines only after midnight (\(label))")
        check(seen.isDisjoint(with: puyatLinesMorning) == (hour != 7), "puyat: morning lines only from 5 to 9 AM (\(label))")
    }
    var one = SeededRNG(state: 7)
    let first = pickPuyatLine(hour: 14, sessionOn: true, previous: nil, using: &one)
    check(!first.isEmpty, "puyat: the first pick (no previous line) works")

    // puyat streak: maths across midnight
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(identifier: "Asia/Manila") ?? .current
    func at(_ day: Int, _ h: Int, _ m: Int, _ s: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m, second: s)) ?? Date()
    }
    eq(dayKey(at(10, 23, 59, 59), calendar: cal), "2026-11-10", "streak: day key before midnight")
    eq(dayKey(at(11, 0, 0, 0), calendar: cal), "2026-11-11", "streak: day key at midnight")
    eq(addAwakeTime(nil, from: at(10, 22, 0, 0), to: at(10, 22, 0, 5), calendar: cal),
       PuyatTally(day: "2026-11-10", seconds: 5), "streak: first 5 s of the day")
    eq(addAwakeTime(PuyatTally(day: "2026-11-10", seconds: 7200), from: at(10, 22, 0, 0), to: at(10, 22, 0, 5), calendar: cal),
       PuyatTally(day: "2026-11-10", seconds: 7205), "streak: adds to today's total")
    eq(addAwakeTime(PuyatTally(day: "2026-11-10", seconds: 7200), from: at(10, 23, 59, 58), to: at(11, 0, 0, 3), calendar: cal),
       PuyatTally(day: "2026-11-11", seconds: 3), "streak: across midnight, only the part after 00:00 counts for the new day")
    eq(addAwakeTime(PuyatTally(day: "2026-11-10", seconds: 7200), from: at(11, 9, 0, 0), to: at(11, 9, 0, 5), calendar: cal),
       PuyatTally(day: "2026-11-11", seconds: 5), "streak: a new day starts from zero")
    eq(addAwakeTime(PuyatTally(day: "2026-11-11", seconds: 100), from: at(11, 1, 0, 0), to: at(11, 8, 0, 0), calendar: cal),
       PuyatTally(day: "2026-11-11", seconds: 100), "streak: a 7 h gap (the Mac slept) is not counted")
    eq(addAwakeTime(PuyatTally(day: "2026-11-11", seconds: 100), from: at(11, 8, 0, 5), to: at(11, 8, 0, 0), calendar: cal),
       PuyatTally(day: "2026-11-11", seconds: 100), "streak: time never runs backwards")
    eq(awakeToday(PuyatTally(day: "2026-11-10", seconds: 7200), now: at(10, 23, 0, 0), calendar: cal), 7200, "streak: today's total")
    eq(awakeToday(PuyatTally(day: "2026-11-10", seconds: 7200), now: at(11, 0, 0, 1), calendar: cal), 0, "streak: resets daily")
    eq(awakeToday(nil, now: at(11, 0, 0, 1), calendar: cal), 0, "streak: nothing stored yet")
    eq(puyatTodayText(6 * 3600 + 12 * 60 + 40), "Puyat today: 6h 12m", "streak: text 6h 12m")
    eq(formatPuyat(0), "0m", "streak: 0m")
    eq(formatPuyat(59), "0m", "streak: 59 s is 0m")
    eq(formatPuyat(12 * 60), "12m", "streak: 12m")
    eq(formatPuyat(3600), "1h 0m", "streak: 1h 0m")
    // A session from 11 PM to 1 AM, ticking every 5 s like the app does.
    var tally: PuyatTally? = PuyatTally(day: "2026-11-10", seconds: 3 * 3600)
    var reminders = 0
    var previousTick = at(10, 23, 0, 0)
    var now = previousTick
    while now < at(11, 1, 0, 0) {
        now = now.addingTimeInterval(5)
        tally = addAwakeTime(tally, from: previousTick, to: now, calendar: cal)
        if midnightReminderDue(enabled: true, sessionRunning: true, previous: previousTick, now: now, calendar: cal) { reminders += 1 }
        previousTick = now
    }
    eq(tally, PuyatTally(day: "2026-11-11", seconds: 3600), "streak: 11 PM to 1 AM leaves exactly 1 h on the new day")
    eq(reminders, 1, "midnight: exactly one reminder in a session that runs through midnight")

    // midnight reminder
    func due(_ enabled: Bool, _ running: Bool, _ previous: Date, _ now: Date) -> Bool {
        midnightReminderDue(enabled: enabled, sessionRunning: running, previous: previous, now: now, calendar: cal)
    }
    eq(due(true, true, at(10, 23, 59, 58), at(11, 0, 0, 3)), true, "midnight: due on the first tick after 00:00")
    eq(due(false, true, at(10, 23, 59, 58), at(11, 0, 0, 3)), false, "midnight: toggle off => no reminder")
    eq(due(true, false, at(10, 23, 59, 58), at(11, 0, 0, 3)), false, "midnight: nothing running => no reminder")
    eq(due(true, true, at(10, 23, 59, 50), at(10, 23, 59, 55)), false, "midnight: not before 00:00")
    eq(due(true, true, at(11, 0, 0, 3), at(11, 0, 0, 8)), false, "midnight: only once (the next tick is the same day)")
    eq(due(true, true, at(10, 23, 0, 0), at(11, 7, 0, 0)), false, "midnight: a Mac that slept until 7 AM stays quiet")
    eq(due(true, true, at(11, 0, 0, 3), at(10, 23, 59, 58)), false, "midnight: clock set backwards => no reminder")
    eq(midnightReminderText, "Hatinggabi na! Matulog ka na. 😴", "midnight: the notification text")

    // branding (Round 5c)
    eq(footerText(), "Dilat 1.3 · JZP Labs", "footer text")
    eq(appBundleID, "com.jzplabs.dilat", "bundle id")
    eq(midnightNotificationID, "com.jzplabs.dilat.midnight", "notification identifier follows the bundle id")
    eq(copyrightText, "© 2026 JZP Labs. MIT License.", "copyright line")
    eq(makerSite, "jzplabs.com", "site")
    check(makerURL.hasSuffix(makerSite), "the About link points at the site")
}

// MARK: - Live test (starts real caffeinate; only ever stops processes it started itself)

private func spin(_ seconds: Double, until cond: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if cond() { return true }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
    }
    return cond()
}

private func assertions(ownedBy pid: Int32) -> [PowerAssertion] {
    guard let out = runPmsetAssertions() else { return [] }
    return parseAssertions(out).filter { $0.pid == Int(pid) }
}

private func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 }

func runLiveSelfTest() -> Int32 {
    resetCounters()
    let me = getpid()
    let runner = CaffeinateRunner()
    var changes = 0
    runner.onChange = { changes += 1 }

    // 1. "screen on for 1 minute"
    do { try runner.start(.screenOnFor(minutes: 1)) } catch { check(false, "start screen on 1 min", "\(error)") }
    check(spin(3) { runner.childPID != nil && alive(runner.childPID!) }, "caffeinate child is running")
    guard let child1 = runner.childPID else { return summary("live self-test (aborted)") }
    print("INFO: caffeinate pid \(child1), app pid \(me)")
    check(spin(3) { !assertions(ownedBy: child1).isEmpty }, "pmset -g assertions lists the caffeinate child")
    let types = Set(assertions(ownedBy: child1).map { $0.type })
    check(types.contains("PreventUserIdleDisplaySleep"), "display-sleep assertion present (-d)", "\(types)")
    check(types.contains("PreventUserIdleSystemSleep"), "idle-sleep assertion present (-i)", "\(types)")
    if let a = assertions(ownedBy: child1).first {
        print("INFO: assertion created for PID \(a.createdForPID.map(String.init) ?? "?"), timeout \(a.timeoutSeconds.map(String.init) ?? "?") s")
    }
    check(runner.session?.endsAt != nil, "session has an end time")
    check(barTitle(runner.session, now: Date()) == "1m", "bar title shows 1m")

    // 2. replacing: only one child at a time
    do { try runner.start(.macAwake) } catch { check(false, "start Mac awake", "\(error)") }
    check(spin(3) { !alive(child1) }, "old child is gone after replacing")
    let child2 = runner.childPID
    check(child2 != nil && child2 != child1 && alive(child2!), "new child is running")
    check(spin(3) { child2 != nil && !assertions(ownedBy: child2!).isEmpty }, "new child holds assertions")

    // 3. stop
    runner.stop()
    check(runner.session == nil, "session cleared after stop")
    check(spin(3) { child2 != nil && !alive(child2!) }, "child process exited after stop")
    check(spin(3) { child2 != nil && assertions(ownedBy: child2!).isEmpty }, "assertions gone from pmset after stop")

    // 4. "until an app finishes": the target is a throwaway /bin/sleep we start ourselves
    let target = Process()
    target.executableURL = URL(fileURLWithPath: "/bin/sleep")
    target.arguments = ["3"]
    do { try target.run() } catch { check(false, "spawn stand-in target", "\(error)") }
    let targetPID = target.processIdentifier
    do { try runner.start(.untilAppFinishes(pid: targetPID, name: "sleep")) } catch { check(false, "start watch", "\(error)") }
    let child3 = runner.childPID
    check(child3 != nil && alive(child3!), "watch session: caffeinate running while target runs")
    check(runner.session != nil, "watch session is active")
    check(spin(10) { runner.session == nil }, "session ends by itself when the watched app exits")
    check(spin(3) { child3 != nil && !alive(child3!) }, "caffeinate exited after watched app exited")

    // watching something that is not running must fail cleanly
    do { try runner.start(.untilAppFinishes(pid: targetPID, name: "sleep")); check(false, "dead target rejected") }
    catch { check(runner.session == nil, "dead target rejected, nothing started", "\(error)") }

    // 5. the runner reported every start / replace / stop / natural end
    check(changes >= 5, "onChange fired for start/replace/stop/end", "changes=\(changes)")

    // 6. orphan safety: kill -9 a process that owns a caffeinate; caffeinate must exit on its own
    let holder = Process()
    holder.executableURL = Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])
    holder.arguments = ["--self-test-hold", "60"]
    holder.standardOutput = FileHandle.nullDevice
    do { try holder.run() } catch { check(false, "spawn holder", "\(error)") }
    let holderPID = holder.processIdentifier
    func holderCaffeinate() -> Int32? {
        // libproc instead of pgrep (pgrep needs sysmond, which a sandbox may block)
        allPIDs().first { isThisUsersCaffeinate($0) && bsdInfo($0).map { Int32($0.pbi_ppid) } == holderPID }
    }
    var orphanCandidate: Int32?
    check(spin(5) { orphanCandidate = holderCaffeinate(); return orphanCandidate != nil }, "holder app started a caffeinate child")
    if let c = orphanCandidate {
        kill(holderPID, SIGKILL)          // simulate a crash: no cleanup code runs
        holder.waitUntilExit()
        check(spin(5) { !alive(c) }, "caffeinate exited by itself after the app was killed (-w own pid)")
        if alive(c) { kill(c, SIGTERM) }  // tidy up our own test child if the check failed
    }

    // 7. Round 2: quit cleanup. Remember caffeinate processes that exist already (e.g. Orca's): never touched.
    let preexisting = Set(listCaffeinateProcesses().map { $0.pid })
    print("INFO: pre-existing caffeinate pids (must survive the test): \(preexisting.sorted())")
    var spawnedTargets: [Process] = []
    func spawnCaffeinate(_ args: [String]) -> Int32? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: caffeinatePath)
        p.arguments = args
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return nil }
        spawnedTargets.append(p)
        return p.processIdentifier
    }
    let qr = CaffeinateRunner()
    do { try qr.start(.screenOn) } catch { check(false, "quit test: start screen on", "\(error)") }
    let qa = qr.childPID
    do { try qr.start(.macAwake) } catch { check(false, "quit test: start Mac awake", "\(error)") }
    let qb = qr.childPID
    // A "slipped" pid: started by us earlier, no longer the runner's current child.
    let slipped = spawnCaffeinate(["-t", "120", "-w", String(me)])
    if let s = slipped { qr.adoptForCleanup(s) }
    check(qa != nil && qb != nil && slipped != nil, "quit test: three caffeinate pids started")
    check(qr.startedPIDs.count == 3, "runner tracks every pid it started, not only the current child", "\(qr.startedPIDs)")
    check(qb != nil && alive(qb!) && slipped.map { alive($0) } == true, "quit test: current child and slipped pid are running")
    let ownList = listCaffeinateProcesses()
    check(qb != nil && ownList.contains { $0.pid == qb! }, "listing (no exclusion) sees our own child")
    check(!listCaffeinateProcesses(excluding: qr.startedPIDs).contains { qr.startedPIDs.contains($0.pid) },
          "'stop all' listing excludes our own tracked pids")
    var quitSent: [(Int32, Int32)] = []
    let quitResult = qr.quitCleanup(send: { quitSent.append(($0, $1)); return kill($0, $1) })
    for pid in qr.startedPIDs { check(pidIsGone(pid), "quit cleanup: pid \(pid) is gone (kill 0 = ESRCH)") }
    check(quitResult.survivors.isEmpty, "quit cleanup: no survivors", "\(quitResult)")
    check(Set(quitSent.map { $0.0 }).isSubset(of: qr.startedPIDs), "quit cleanup signalled only pids this runner started", "\(quitSent)")
    check(quitSent.allSatisfy { $0.1 == SIGTERM || $0.1 == SIGKILL }, "quit cleanup used only SIGTERM/SIGKILL")
    check(qr.session == nil, "quit cleanup cleared the session")
    let again = qr.quitCleanup()
    check(again.signalled.isEmpty && again.survivors.isEmpty, "quit cleanup is idempotent (second call signals nothing)")

    // 8. Round 2: "Quit and stop all". The stand-in "other" process is one we spawn ourselves.
    let otherPID = spawnCaffeinate(["-t", "120"])
    check(otherPID != nil, "spawned stand-in 'other' caffeinate -t 120")
    if let other = otherPID {
        print("INFO: stand-in other caffeinate pid \(other)")
        check(spin(3) { listCaffeinateProcesses(excluding: qr.startedPIDs).contains { $0.pid == other } },
              "stop-all listing finds the stand-in")
        let entry = listCaffeinateProcesses(excluding: qr.startedPIDs).first { $0.pid == other }
        check(entry?.arguments.suffix(2) == ["-t", "120"], "listing shows its arguments", "\(entry?.arguments ?? [])")
        check(!(entry?.parentApp.isEmpty ?? true), "listing shows a parent name", entry?.parentApp ?? "nil")
        print("INFO: listing line: \(entry?.summary ?? "nil")")
        // Test only against the pid we spawned; Orca's (or anyone's) real caffeinate is filtered out.
        let onlyMine = listCaffeinateProcesses(excluding: qr.startedPIDs).filter { $0.pid == other }
        var stopSent: [(Int32, Int32)] = []
        let r = stopAllOthers(onlyMine, send: { stopSent.append(($0, $1)); return kill($0, $1) })
        check(spin(3) { pidIsGone(other) }, "stop all killed the stand-in (kill 0 = ESRCH)")
        check(r.survivors.isEmpty, "stop all: no survivors", "\(r)")
        check(Set(stopSent.map { $0.0 }) == [other], "nothing but the stand-in was signalled", "\(stopSent)")
        check(stopSent.first?.1 == SIGTERM, "stop all sent SIGTERM first")
        let stillThere = preexisting.filter { !pidIsGone($0) }
        print("INFO: pre-existing caffeinate pids still running: \(stillThere.sorted()) of \(preexisting.sorted())")
        check(Set(stopSent.map { $0.0 }).isDisjoint(with: preexisting), "no pre-existing caffeinate pid was signalled")
    }
    for p in spawnedTargets where p.isRunning { kill(p.processIdentifier, SIGTERM) }   // tidy: only our own spawns

    return summary("live self-test")
}

/// Used only by the live test: act like the app (own runner, screen on) and wait.
func runHold(seconds: Double) -> Int32 {
    let runner = CaffeinateRunner()
    do { try runner.start(.screenOn) } catch { return 1 }
    _ = spin(seconds) { false }
    runner.stop()
    return 0
}
