// Core.swift: pure logic + the caffeinate runner for Dilat. Foundation only (no AppKit),
// so it is shared by the menu bar app (main.swift) and the headless tests (SelfTest.swift).
//
// Design note, verified on this Mac (2026-11-10): /usr/bin/caffeinate honours only ONE -w.
// With "-w A -w B" only the LAST pid is watched. So every caffeinate we start carries exactly one
// "-w <this app's pid>" (orphan safety: caffeinate dies with the app, even on a crash or kill -9).
// For "until an app finishes" the app watches the target pid itself and stops caffeinate when the
// target exits, instead of handing the target pid to caffeinate.

import Foundation
import Darwin

let caffeinatePath = "/usr/bin/caffeinate"
let pmsetPath = "/usr/bin/pmset"
let maxCustomMinutes = 10_080   // one week

// MARK: - Options

enum AwakeOption: Equatable {
    case screenOn                                   // caffeinate -d -i
    case macAwake                                   // caffeinate -i -s
    case screenOnFor(minutes: Int)                  // caffeinate -d -i -t <seconds>
    case kape                                       // "Kape mode": screen on for 30 minutes
    case untilAppFinishes(pid: Int32, name: String) // stay awake until that app exits

    /// The pid the APP must watch (not caffeinate), if any.
    var watchedPID: Int32? {
        if case let .untilAppFinishes(pid, _) = self { return pid }
        return nil
    }

    /// Length of the timer in minutes, for the options that end by themselves.
    var timerMinutes: Int? {
        switch self {
        case let .screenOnFor(minutes): return max(1, minutes)
        case .kape: return kapeMinutes
        case .screenOn, .macAwake, .untilAppFinishes: return nil
        }
    }
}

let kapeMinutes = 30

struct TimerPreset { let title: String; let minutes: Int }

let timerPresets: [TimerPreset] = [
    TimerPreset(title: "15 minutes", minutes: 15),
    TimerPreset(title: "30 minutes", minutes: 30),
    TimerPreset(title: "1 hour", minutes: 60),
    TimerPreset(title: "2 hours", minutes: 120),
    TimerPreset(title: "4 hours", minutes: 240),
    TimerPreset(title: "8 hours", minutes: 480),
]

/// Pure mapping: menu option -> caffeinate arguments. Always ends with "-w <ownPID>".
func caffeinateArguments(for option: AwakeOption, ownPID: Int32) -> [String] {
    let guardFlag = ["-w", String(ownPID)]
    switch option {
    case .screenOn:
        return ["-d", "-i"] + guardFlag
    case .macAwake:
        return ["-i", "-s"] + guardFlag
    case .screenOnFor, .kape:
        return ["-d", "-i", "-t", String((option.timerMinutes ?? 1) * 60)] + guardFlag
    case .untilAppFinishes:
        return ["-i"] + guardFlag
    }
}

/// "Custom..." dialog input: whole minutes, 1...maxCustomMinutes.
func parseCustomMinutes(_ text: String) -> Int? {
    let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !t.isEmpty, t.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(t) else { return nil }
    return (1...maxCustomMinutes).contains(n) ? n : nil
}

/// "Keep awake while on power only": stop when the charger is unplugged.
func shouldStopForPower(powerOnlyEnabled: Bool, onBattery: Bool) -> Bool {
    powerOnlyEnabled && onBattery
}

// MARK: - Session, status text, menu bar title

struct AwakeSession: Equatable {
    var option: AwakeOption
    var startedAt: Date
    var endsAt: Date?          // timers only
}

func shortTime(_ date: Date, now: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale.current
    if Calendar.current.isDate(date, inSameDayAs: now) {
        f.timeStyle = .short
        f.dateStyle = .none
    } else {
        f.setLocalizedDateFormatFromTemplate("EEE jmm")
    }
    return f.string(from: date)
}

func statusText(_ session: AwakeSession?, formatTime: (Date) -> String = { shortTime($0) }) -> String {
    // Taglish (Round 5b): "gising pa" = still awake, "tulog na" = asleep now.
    guard let s = session else { return "\(statusOffPrefix) · Mac sleeps normally" }
    let end = s.endsAt.map { "until \(formatTime($0))" } ?? "timed"
    switch s.option {
    case .screenOn:
        return "\(statusOnPrefix) · until you stop"
    case .macAwake:
        return "\(statusOnPrefix) · screen may sleep · until you stop"
    case .screenOnFor:
        return "\(statusOnPrefix) · \(end)"
    case .kape:
        return "\(statusOnPrefix) · kape mode · \(end)"
    case let .untilAppFinishes(_, name):
        return "\(statusOnPrefix) · until \(name) finishes"
    }
}

let statusOnPrefix = "Dilat: gising pa"
let statusOffPrefix = "Dilat: tulog na"

/// Text shown next to the eye icon: remaining time for timers ("42m", "1h05m"), else empty.
func barTitle(_ session: AwakeSession?, now: Date) -> String {
    guard let end = session?.endsAt else { return "" }
    let secs = end.timeIntervalSince(now)
    guard secs > 0 else { return "" }
    let mins = Int((secs / 60).rounded(.up))   // round up so it never shows 0m while running
    if mins < 60 { return "\(mins)m" }
    return "\(mins / 60)h" + String(format: "%02d", mins % 60) + "m"
}

// MARK: - pmset -g assertions (read only)

struct PowerAssertion: Equatable {
    var pid: Int
    var processName: String
    var duration: String
    var type: String
    var name: String
    var createdForPID: Int?
    var timeoutSeconds: Int?
}

private let assertionLineRegex = try! NSRegularExpression(
    pattern: #"^\s*pid (\d+)\((.*)\): \[(0x[0-9a-fA-F]+)\] (\d+:\d+:\d+) (\S+) named: "(.*)"\s*$"#)

private func captures(_ re: NSRegularExpression, in s: String) -> [String]? {
    let ns = s as NSString
    guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
    return (1..<m.numberOfRanges).map { ns.substring(with: m.range(at: $0)) }
}

func parseAssertions(_ text: String) -> [PowerAssertion] {
    var result: [PowerAssertion] = []
    for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
        let line = String(rawLine)
        if line.hasPrefix("Kernel Assertions") { break }
        if let c = captures(assertionLineRegex, in: line), c.count == 6, let pid = Int(c[0]) {
            result.append(PowerAssertion(pid: pid, processName: c[1], duration: c[3], type: c[4], name: c[5],
                                         createdForPID: nil, timeoutSeconds: nil))
            continue
        }
        guard !result.isEmpty else { continue }
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("Created for PID:") {
            let digits = t.dropFirst("Created for PID:".count).filter { $0.isNumber }
            result[result.count - 1].createdForPID = Int(digits)
        } else if t.hasPrefix("Timeout will fire in ") {
            let digits = t.dropFirst("Timeout will fire in ".count).prefix { $0.isNumber }
            result[result.count - 1].timeoutSeconds = Int(digits)
        }
    }
    return result
}

func isSleepBlocking(_ type: String) -> Bool {
    switch type {
    case "PreventUserIdleDisplaySleep", "PreventUserIdleSystemSleep", "PreventSystemSleep",
         "InternalPreventDisplaySleep", "InternalPreventSleep", "NoIdleSleepAssertion",
         "NoDisplaySleepAssertion", "PreventDiskIdle":
        return true
    default:
        return false
    }
}

func assertionTypeDescription(_ type: String) -> String {
    switch type {
    case "PreventUserIdleDisplaySleep": return "keeps the screen on"
    case "InternalPreventDisplaySleep": return "keeps the screen on (system-managed)"
    case "NoDisplaySleepAssertion": return "keeps the screen on (legacy)"
    case "PreventUserIdleSystemSleep": return "keeps the Mac awake while idle"
    case "NoIdleSleepAssertion": return "keeps the Mac awake while idle (legacy)"
    case "PreventSystemSleep": return "keeps the Mac awake (AC power only)"
    case "InternalPreventSleep": return "keeps the Mac awake (system-managed)"
    case "PreventDiskIdle": return "keeps the disk spinning"
    case "UserIsActive": return "counts you as active"
    case "ExternalMedia": return "external drive attached"
    case "BackgroundTask": return "background task"
    case "ApplePushServiceTask": return "Apple push service task"
    case "SoftwareUpdateTask": return "software update task"
    case "NetworkClientActive": return "network client active"
    default: return type
    }
}

func processNameForPID(_ pid: Int) -> String? {
    var buf = [CChar](repeating: 0, count: 256)
    let n = proc_name(Int32(pid), &buf, UInt32(buf.count))
    return n > 0 ? String(cString: buf) : nil
}

/// Plain-language summary of `pmset -g assertions`.
func summarizeAssertions(_ list: [PowerAssertion], nameForPID: (Int) -> String? = processNameForPID) -> String {
    func line(_ a: PowerAssertion) -> String {
        var s = "  • \(a.processName) (pid \(a.pid)): \(assertionTypeDescription(a.type))"
        s += "\n      held for \(a.duration)"
        if let t = a.timeoutSeconds { s += ", releases in \(t / 60) min \(t % 60) s" }
        if a.name != a.processName { s += "\n      reason: \"\(a.name)\"" }
        if let f = a.createdForPID {
            s += "\n      on behalf of: \(nameForPID(f) ?? "pid \(f)") (pid \(f))"
        }
        return s
    }
    let blockers = list.filter { isSleepBlocking($0.type) }
    let others = list.filter { !isSleepBlocking($0.type) }
    var out = "What is keeping this Mac awake right now\n\n"
    if blockers.isEmpty {
        out += "  Nothing. The Mac can sleep normally.\n"
    } else {
        out += blockers.map(line).joined(separator: "\n") + "\n"
    }
    if !others.isEmpty {
        out += "\nOther power assertions (these do not stop sleep)\n\n"
        out += others.map(line).joined(separator: "\n") + "\n"
    }
    return out
}

/// Runs `pmset -g assertions`. Read only; the arguments are fixed.
func runPmsetAssertions() -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: pmsetPath)
    p.arguments = ["-g", "assertions"]
    let pipe = Pipe()
    p.standardOutput = pipe
    p.standardError = FileHandle.nullDevice
    do { try p.run() } catch { return nil }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return String(data: data, encoding: .utf8)
}

// MARK: - Process helpers (libproc, read only) and safe stopping (Round 2)

func bsdInfo(_ pid: Int32) -> proc_bsdinfo? {
    var info = proc_bsdinfo()
    let size = Int32(MemoryLayout<proc_bsdinfo>.size)
    let n = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size)
    return n == size ? info : nil
}

func executablePath(_ pid: Int32) -> String? {
    var buf = [CChar](repeating: 0, count: 4096)
    let n = proc_pidpath(pid, &buf, UInt32(buf.count))
    return n > 0 ? String(cString: buf) : nil
}

/// The ONLY test used before any signal is sent: the process runs /usr/bin/caffeinate and
/// belongs to this user. Anything else (other names, other users, a recycled pid) is never touched.
func isThisUsersCaffeinate(_ pid: Int32) -> Bool {
    guard pid > 1, pid != getpid(), executablePath(pid) == caffeinatePath, let info = bsdInfo(pid) else { return false }
    return info.pbi_uid == getuid()
}

/// kill(pid, 0) fails with ESRCH only when the pid no longer exists.
func pidIsGone(_ pid: Int32) -> Bool {
    kill(pid, 0) == -1 && errno == ESRCH
}

func allPIDs() -> [Int32] {
    let bytes = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
    guard bytes > 0 else { return [] }
    var pids = [Int32](repeating: 0, count: Int(bytes) / MemoryLayout<Int32>.size + 64)
    let got = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<Int32>.size))
    guard got > 0 else { return [] }
    return Array(pids.prefix(Int(got) / MemoryLayout<Int32>.size)).filter { $0 > 0 }
}

/// Parses the KERN_PROCARGS2 buffer: int32 argc, exec path, NUL padding, then argc strings.
func parseProcArgs(_ data: [UInt8]) -> [String]? {
    guard data.count > 4 else { return nil }
    let argc = Int(data[0]) | Int(data[1]) << 8 | Int(data[2]) << 16 | Int(data[3]) << 24
    var i = 4
    while i < data.count && data[i] != 0 { i += 1 }   // exec path
    while i < data.count && data[i] == 0 { i += 1 }   // padding
    var args: [String] = []
    while args.count < argc && i < data.count {
        var j = i
        while j < data.count && data[j] != 0 { j += 1 }
        args.append(String(decoding: data[i..<j], as: UTF8.self))
        i = j + 1
    }
    return args
}

func processArguments(_ pid: Int32) -> [String]? {
    var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
    var size = 0
    guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > 0 else { return nil }
    var buf = [UInt8](repeating: 0, count: size)
    guard sysctl(&mib, 3, &buf, &size, nil, 0) == 0 else { return nil }
    return parseProcArgs(Array(buf.prefix(size)))
}

/// "/Applications/Orca.app/Contents/Frameworks/Orca Helper.app/..." -> "Orca" (outermost .app).
func appName(fromPath path: String) -> String? {
    for c in path.split(separator: "/") where c.hasSuffix(".app") && c.count > 4 { return String(c.dropLast(4)) }
    return nil
}

/// Name of the app that started `pid`: walks up the parent chain to the first process inside a .app bundle.
func parentAppName(of pid: Int32) -> String {
    guard var cur = bsdInfo(pid).map({ Int32($0.pbi_ppid) }) else { return "unknown" }
    if cur <= 1 { return "none (started by launchd)" }
    var firstName: String?
    var hops = 0
    while cur > 1 && hops < 12 {
        if firstName == nil { firstName = processNameForPID(Int(cur)) }
        if let p = executablePath(cur), let a = appName(fromPath: p) { return a }
        guard let info = bsdInfo(cur) else { break }
        cur = Int32(info.pbi_ppid)
        hops += 1
    }
    return firstName ?? "unknown"
}

struct OtherCaffeinate: Equatable {
    var pid: Int32
    var arguments: [String]     // as run, argv[0] first
    var parentApp: String
    /// e.g. "caffeinate -i -s -w 1290"
    var commandLine: String { (["caffeinate"] + arguments.dropFirst()).joined(separator: " ") }
    var summary: String { "pid \(pid) · \(commandLine) · started by \(parentApp)" }
}

/// This user's /usr/bin/caffeinate processes, minus `excluding` and this app itself.
func listCaffeinateProcesses(excluding: Set<Int32> = []) -> [OtherCaffeinate] {
    allPIDs().filter { !excluding.contains($0) && isThisUsersCaffeinate($0) }.sorted().map {
        OtherCaffeinate(pid: $0, arguments: processArguments($0) ?? ["caffeinate", "(arguments unavailable)"],
                        parentApp: parentAppName(of: $0))
    }
}

func stopAllPrompt(count: Int) -> String {
    let noun = count == 1 ? "1 other keep-awake process" : "\(count) other keep-awake processes"
    return "Stop \(noun)? Apps that started them (e.g. Orca) may start them again."
}

struct StopResult: Equatable {
    var signalled: [Int32] = []     // got SIGTERM
    var skipped: [Int32] = []       // not a live caffeinate of this user: never signalled
    var forceKilled: [Int32] = []   // still there after the grace period, got SIGKILL
    var survivors: [Int32] = []     // signalled but still present at the end (should be empty)
}

/// SIGTERM, wait up to `grace`, SIGKILL whatever is left, recheck with kill(pid, 0) == ESRCH.
/// Before EVERY signal `isTarget` must say the pid is still this user's caffeinate, so a pid that
/// was recycled by another program is never signalled. `send` is injectable for tests.
func stopProcesses(_ pids: [Int32], grace: TimeInterval = 2.0,
                   isTarget: (Int32) -> Bool = isThisUsersCaffeinate,
                   send: (Int32, Int32) -> Int32 = { kill($0, $1) }) -> StopResult {
    var result = StopResult()
    var pending: [Int32] = []
    for pid in Set(pids).sorted() {
        guard isTarget(pid) else { result.skipped.append(pid); continue }
        _ = send(pid, SIGTERM)
        result.signalled.append(pid)
        pending.append(pid)
    }
    func waitGone(_ seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            pending = pending.filter { !pidIsGone($0) }
            if pending.isEmpty { return }
            usleep(20_000)
        }
        pending = pending.filter { !pidIsGone($0) }
    }
    waitGone(grace)
    for pid in pending where isTarget(pid) {
        _ = send(pid, SIGKILL)
        result.forceKilled.append(pid)
    }
    if !pending.isEmpty { waitGone(1.0) }
    result.survivors = result.signalled.filter { !pidIsGone($0) }
    return result
}

/// "Quit and stop all keep-awake": stops exactly the listed processes (the caller confirmed them).
func stopAllOthers(_ list: [OtherCaffeinate], grace: TimeInterval = 2.0,
                   send: (Int32, Int32) -> Int32 = { kill($0, $1) }) -> StopResult {
    stopProcesses(list.map { $0.pid }, grace: grace, send: send)
}

// MARK: - Runner

enum RunnerError: LocalizedError {
    case cannotLaunch(String)
    case targetNotRunning(String)
    var errorDescription: String? {
        switch self {
        case let .cannotLaunch(why): return "Could not start caffeinate: \(why)"
        case let .targetNotRunning(name): return "\(name) is not running any more."
        }
    }
}

func processExists(_ pid: Int32) -> Bool {
    kill(pid, 0) == 0 || errno == EPERM
}

/// Owns at most one caffeinate child. Use from the main thread (it needs the main run loop).
final class CaffeinateRunner {
    let ownPID: Int32
    let executablePath: String
    private(set) var session: AwakeSession?
    var onChange: (() -> Void)?     // session started/ended
    var onTick: (() -> Void)?       // every 5 s while a session runs

    /// Every caffeinate pid this runner has started this session (not only the current child).
    private(set) var startedPIDs: Set<Int32> = []

    private var process: Process?
    private var generation = 0
    private var targetMonitor: DispatchSourceProcess?
    private var tickTimer: Timer?

    init(ownPID: Int32 = getpid(), executablePath: String = caffeinatePath) {
        self.ownPID = ownPID
        self.executablePath = executablePath
    }

    var childPID: Int32? { process?.processIdentifier }

    /// Starts `option`, replacing any running one.
    func start(_ option: AwakeOption, now: Date = Date()) throws {
        teardown()
        if let target = option.watchedPID, !processExists(target) {
            onChange?()
            throw RunnerError.targetNotRunning(option.watchedName)
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: executablePath)
        p.arguments = caffeinateArguments(for: option, ownPID: ownPID)
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        let gen = generation
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async { self?.ended(gen) }
        }
        do { try p.run() } catch {
            onChange?()
            throw RunnerError.cannotLaunch(error.localizedDescription)
        }
        process = p
        startedPIDs.insert(p.processIdentifier)
        var end: Date?
        if let minutes = option.timerMinutes { end = now.addingTimeInterval(Double(minutes * 60)) }
        session = AwakeSession(option: option, startedAt: now, endsAt: end)

        if let target = option.watchedPID {
            let src = DispatchSource.makeProcessSource(identifier: target, eventMask: .exit, queue: .main)
            src.setEventHandler { [weak self] in self?.ended(gen) }
            src.resume()
            targetMonitor = src
        }
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in self?.tick(gen) }
        RunLoop.main.add(t, forMode: .common)
        tickTimer = t
        onChange?()
    }

    /// Stops only the caffeinate this runner started.
    func stop() {
        teardown()
        onChange?()
    }

    /// Test hook: also clean up this pid on quit, as if the runner had started it.
    func adoptForCleanup(_ pid: Int32) { startedPIDs.insert(pid) }

    /// Quit cleanup (Quit button, Cmd-Q, applicationWillTerminate). Signals every caffeinate this
    /// app ever started, by pid: SIGTERM, up to 2 s, SIGKILL, then verifies each pid is gone.
    /// Safe to call twice. Does not call NSApp.terminate.
    @discardableResult
    func quitCleanup(grace: TimeInterval = 2.0,
                     send: (Int32, Int32) -> Int32 = { kill($0, $1) }) -> StopResult {
        generation += 1                       // late termination events from our children are ignored
        targetMonitor?.cancel()
        targetMonitor = nil
        tickTimer?.invalidate()
        tickTimer = nil
        process = nil
        session = nil
        let result = stopProcesses(Array(startedPIDs), grace: grace, send: send)
        onChange?()
        return result
    }

    private func tick(_ gen: Int) {
        guard gen == generation else { return }
        if let target = session?.option.watchedPID, !processExists(target) { ended(gen); return }
        if let p = process, !p.isRunning { ended(gen); return }
        onTick?()
    }

    private func ended(_ gen: Int) {
        guard gen == generation else { return }   // stale event from a replaced child
        teardown()
        onChange?()
    }

    private func teardown() {
        generation += 1
        targetMonitor?.cancel()
        targetMonitor = nil
        tickTimer?.invalidate()
        tickTimer = nil
        if let p = process { CaffeinateRunner.reap(p) }
        process = nil
        session = nil
    }

    private static func reap(_ p: Process) {
        if p.isRunning { p.terminate() }
        let deadline = Date().addingTimeInterval(1.0)
        while p.isRunning && Date() < deadline { usleep(10_000) }
        if p.isRunning { kill(p.processIdentifier, SIGKILL) }
    }
}

private extension AwakeOption {
    var watchedName: String {
        if case let .untilAppFinishes(_, name) = self { return name }
        return "The app"
    }
}
