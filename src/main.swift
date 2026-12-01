// main.swift: Dilat, a menu bar app that drives /usr/bin/caffeinate.
// Menu bar only (LSUIElement). Never installs itself and never turns on "Open at login" by itself.

import AppKit
import IOKit.ps
import ServiceManagement
import UserNotifications

// Headless entry points (no menu bar item, see SelfTest.swift and Icons.swift).
let cliArgs = CommandLine.arguments
if cliArgs.contains("--self-test") {
    let core = runCoreSelfTests()
    let icons = runIconSelfTests()
    // Inside the app bundle: the Info.plist must agree with the constants the code uses.
    let plistVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    let bundleOK = plistVersion == appVersion && Bundle.main.bundleIdentifier == appBundleID
    print("\(bundleOK ? "PASS" : "FAIL"): Info.plist is \(Bundle.main.bundleIdentifier ?? "?") \(plistVersion ?? "?"),"
          + " code expects \(appBundleID) \(appVersion)")
    exit(core == 0 && icons == 0 && bundleOK ? 0 : 1)
}
if cliArgs.contains("--self-test-run") { exit(runLiveSelfTest()) }
if let i = cliArgs.firstIndex(of: "--self-test-hold") {
    exit(runHold(seconds: i + 1 < cliArgs.count ? (Double(cliArgs[i + 1]) ?? 60) : 60))
}
if let i = cliArgs.firstIndex(of: "--render-icons") {
    // Writes PNGs of every menu bar icon (light and dark, @2x) and two contact sheets into <dir>.
    guard i + 1 < cliArgs.count else {
        print("usage: Dilat --render-icons <dir>")
        exit(2)
    }
    exit(renderIcons(to: cliArgs[i + 1]))
}

/// `--measure-idle <seconds> [on]`: run as the real menu bar app, measure this process's own CPU
/// time over <seconds>, print the percentage and quit. With "on", a "Keep screen on" session runs
/// during the measurement (and is stopped at the end).
let measureIdle: (seconds: Double, sessionOn: Bool)? = cliArgs.firstIndex(of: "--measure-idle").map { i in
    let seconds = i + 1 < cliArgs.count ? (Double(cliArgs[i + 1]) ?? 30) : 30
    return (max(1, seconds), i + 2 < cliArgs.count && cliArgs[i + 2] == "on")
}

if let m = measureIdle {
    // Never hang: if the app cannot finish launching (for example no access to the window server),
    // say so and exit instead of sitting in the menu bar for ever.
    setvbuf(stdout, nil, _IOLBF, 0)
    DispatchQueue.global().asyncAfter(deadline: .now() + m.seconds + 20) {
        print("measure-idle: gave up after \(Int(m.seconds + 20)) s, the measurement did not finish")
        exit(3)
    }
}

func processCPUSeconds() -> Double {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
        + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
}

func currentlyOnBattery() -> Bool {
    guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
          let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
    return type == "Battery Power"
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, UNUserNotificationCenterDelegate {
    let runner = CaffeinateRunner()
    let animator = EyeAnimator()
    let defaults = UserDefaults.standard
    let powerOnlyKey = "keepAwakeWhileOnPowerOnly"
    let midnightKey = "midnightReminder"
    let puyatDayKey = "puyatDay"
    let puyatSecondsKey = "puyatSeconds"

    var statusItem: NSStatusItem!
    let menu = NSMenu()
    let appsMenu = NSMenu()

    let statusLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let puyatLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let puyatToday = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let screenOnItem = NSMenuItem(title: "Keep screen on (until I stop)", action: #selector(pickScreenOn), keyEquivalent: "")
    let macAwakeItem = NSMenuItem(title: "Keep Mac awake, screen may sleep (until I stop)", action: #selector(pickMacAwake), keyEquivalent: "")
    let timerItem = NSMenuItem(title: "Keep screen on for…", action: nil, keyEquivalent: "")
    let kapeItem = NSMenuItem(title: "Kape mode (30 min)", action: #selector(pickKape), keyEquivalent: "")
    let appItem = NSMenuItem(title: "Keep awake until a download or app finishes…", action: nil, keyEquivalent: "")
    let powerOnlyItem = NSMenuItem(title: "Keep awake while on power only", action: #selector(togglePowerOnly), keyEquivalent: "")
    let stopItem = NSMenuItem(title: "Stop (let Mac sleep)", action: #selector(stopAwake), keyEquivalent: "")
    let midnightItem = NSMenuItem(title: "Midnight reminder", action: #selector(toggleMidnight), keyEquivalent: "")
    let loginItem = NSMenuItem(title: "Open at login", action: #selector(toggleLogin), keyEquivalent: "")

    var notice: String?
    var assertionsWindow: NSWindow?
    var assertionsText: NSTextView?

    // Fun bundle state (Round 5b).
    var lastPuyatLine: String?
    var puyatRNG = SystemRandomNumberGenerator()
    var tally: PuyatTally?              // today's awake time
    var lastAccrual: Date?              // up to when the running session has been counted
    var lastSave = Date.distantPast
    var lastTick: Date?
    var wasOn = false
    var lastSessionStart: Date?
    var zzzUntil: Date?                 // the closed "Zzz" eye is shown until then
    var zzzTimer: Timer?

    // MARK: launch

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        buildMenu()
        statusItem.menu = menu
        loadTally()
        animator.show = { [weak self] pose in self?.statusItem.button?.image = eyeImage(pose) }
        animator.iconCenter = { [weak self] in
            guard let frame = self?.statusItem.button?.window?.frame else { return nil }
            return NSPoint(x: frame.midX, y: frame.midY)
        }
        runner.onChange = { [weak self] in self?.sessionChanged() }
        runner.onTick = { [weak self] in self?.tick() }
        startPowerWatch()
        refresh()
        animator.start()
        if let m = measureIdle { startIdleMeasurement(seconds: m.seconds, sessionOn: m.sessionOn) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Backstop: Cmd-Q, system logout, anything that ends the app. Idempotent after quitApp().
        cleanupOwnProcesses()
    }

    /// SIGTERM -> 2 s -> SIGKILL every caffeinate this app started, then verify each pid is gone.
    @discardableResult
    func cleanupOwnProcesses() -> StopResult {
        accrue(until: Date())
        saveTally()
        animator.stop()
        runner.onChange = nil       // quitting: no yawn, no further UI updates
        let r = runner.quitCleanup()
        if !r.survivors.isEmpty {
            FileHandle.standardError.write(Data("Dilat: caffeinate still present after cleanup:\(r.survivors)\n".utf8))
        }
        return r
    }

    func buildMenu() {
        menu.delegate = self
        appsMenu.delegate = self
        menu.autoenablesItems = false   // we set isEnabled ourselves (Stop is greyed when nothing runs)
        appsMenu.autoenablesItems = false

        for item in [statusLine, puyatLine, puyatToday] {
            item.isEnabled = false
            menu.addItem(item)
        }
        menu.addItem(.separator())

        for item in [screenOnItem, macAwakeItem, kapeItem, powerOnlyItem, stopItem, midnightItem, loginItem] { item.target = self }

        menu.addItem(screenOnItem)
        menu.addItem(macAwakeItem)

        let hint = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        hint.attributedTitle = NSAttributedString(
            string: "The -s part works on AC power only; on battery it only blocks idle sleep.",
            attributes: [.font: NSFont.menuFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
        hint.indentationLevel = 1
        hint.isEnabled = false
        menu.addItem(hint)

        let timerMenu = NSMenu()
        for p in timerPresets {
            let it = NSMenuItem(title: p.title, action: #selector(pickPreset(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = p.minutes
            timerMenu.addItem(it)
        }
        timerMenu.addItem(.separator())
        let custom = NSMenuItem(title: "Custom…", action: #selector(pickCustom), keyEquivalent: "")
        custom.target = self
        timerMenu.addItem(custom)
        timerItem.submenu = timerMenu
        menu.addItem(timerItem)
        menu.addItem(kapeItem)

        appItem.submenu = appsMenu
        menu.addItem(appItem)

        menu.addItem(.separator())
        menu.addItem(powerOnlyItem)
        menu.addItem(.separator())
        menu.addItem(stopItem)
        menu.addItem(.separator())
        let show = NSMenuItem(title: "Show what's keeping the Mac awake…", action: #selector(showAssertions), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        menu.addItem(.separator())
        menu.addItem(midnightItem)
        menu.addItem(loginItem)
        menu.addItem(.separator())
        let about = NSMenuItem(title: "About Dilat", action: #selector(showAbout), keyEquivalent: "")
        about.target = self
        menu.addItem(about)
        // Small grey footer above Quit: "Dilat 1.3 · JZP Labs".
        let footer = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        footer.attributedTitle = NSAttributedString(
            string: footerText(version: bundleVersion),
            attributes: [.font: NSFont.menuFont(ofSize: 10), .foregroundColor: NSColor.secondaryLabelColor])
        footer.isEnabled = false
        menu.addItem(footer)
        let quit = NSMenuItem(title: "Quit Dilat", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        let quitAll = NSMenuItem(title: "Quit and stop all keep-awake", action: #selector(quitAndStopAll), keyEquivalent: "")
        quitAll.target = self
        menu.addItem(quitAll)
    }

    // MARK: state -> UI

    var powerOnly: Bool { defaults.bool(forKey: powerOnlyKey) }

    /// On unless the user has turned it off.
    var midnightReminder: Bool { defaults.object(forKey: midnightKey) == nil ? true : defaults.bool(forKey: midnightKey) }

    func currentStatusText() -> String {
        if runner.session == nil, let n = notice { return "\(statusOffPrefix) · \(n)" }
        return statusText(runner.session)
    }

    func iconContext(now: Date = Date()) -> IconContext {
        let session = runner.session
        return IconContext(option: session?.option,
                           secondsLeft: session?.endsAt.map { $0.timeIntervalSince(now) },
                           powerOnly: powerOnly,
                           awakeTodaySeconds: awakeToday(tally, now: now, calendar: .current),
                           justStopped: zzzUntil.map { now < $0 } ?? false)
    }

    func refresh() {
        guard let button = statusItem?.button else { return }
        // Which eye: a pure rule in Fun.swift. The animator draws it (and blinks, follows the pointer...).
        animator.setResting(eyeIcon(for: iconContext()))
        let t = barTitle(runner.session, now: Date())
        button.title = t.isEmpty ? "" : " " + t
        button.font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        button.imagePosition = t.isEmpty ? .imageOnly : .imageLeft
        button.toolTip = "Dilat"
    }

    /// Every 5 s while a session runs.
    func tick() {
        let now = Date()
        accrue(until: now)
        if midnightReminderDue(enabled: midnightReminder, sessionRunning: runner.session != nil,
                               previous: lastTick ?? now, now: now, calendar: .current) {
            sendMidnightReminder()
        }
        lastTick = now
        enforcePowerRule()
        refresh()
    }

    /// A session started, was replaced, was stopped or ended by itself.
    func sessionChanged() {
        let now = Date()
        let session = runner.session
        accrue(until: now)              // the time of the session that just ended or was replaced
        let started = session != nil && session?.startedAt != lastSessionStart
        lastSessionStart = session?.startedAt
        if session != nil {
            lastAccrual = now
            lastTick = now
            if started {
                zzzTimer?.invalidate()
                zzzUntil = nil
            }
        } else {
            lastAccrual = nil
            if wasOn {
                // Just stopped: a yawn (unless Reduce Motion), then the closed "Zzz" eye, then sleepy.
                saveTally()
                let frames = animationFrames(.stop, reduceMotion: animator.reduceMotion())
                let total = totalSeconds(frames)
                zzzUntil = now.addingTimeInterval(total)
                refresh()
                animator.play(frames)
                zzzTimer?.invalidate()
                let t = Timer(timeInterval: total + 0.05, repeats: false) { [weak self] _ in
                    self?.zzzUntil = nil
                    self?.refresh()
                }
                RunLoop.main.add(t, forMode: .common)
                zzzTimer = t
            }
        }
        wasOn = session != nil
        refresh()
        if started, session?.option == .macAwake {
            animator.play(animationFrames(.dizzyWobble, reduceMotion: animator.reduceMotion()))
        }
    }

    func menuWillOpen(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        animator.menuDidOpen()
        // A new puyat line every time the menu opens, never the same one twice in a row.
        let hour = Calendar.current.component(.hour, from: Date())
        let line = pickPuyatLine(hour: hour, sessionOn: runner.session != nil, previous: lastPuyatLine, using: &puyatRNG)
        lastPuyatLine = line
        puyatLine.attributedTitle = NSAttributedString(
            string: line, attributes: [.font: NSFont.menuFont(ofSize: 12), .foregroundColor: NSColor.secondaryLabelColor])
    }

    func menuDidClose(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        animator.menuDidClose()
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === appsMenu { populateApps(); return }
        guard menu === self.menu else { return }
        let now = Date()
        accrue(until: now)
        let option = runner.session?.option
        statusLine.title = currentStatusText()
        puyatToday.title = puyatTodayText(awakeToday(tally, now: now, calendar: .current))
        screenOnItem.state = option == .screenOn ? .on : .off
        macAwakeItem.state = option == .macAwake ? .on : .off
        kapeItem.state = option == .kape ? .on : .off
        if case .screenOnFor? = option { timerItem.state = .on } else { timerItem.state = .off }
        if case .untilAppFinishes? = option { appItem.state = .on } else { appItem.state = .off }
        powerOnlyItem.state = powerOnly ? .on : .off
        midnightItem.state = midnightReminder ? .on : .off
        stopItem.isEnabled = runner.session != nil
        switch SMAppService.mainApp.status {
        case .enabled: loginItem.state = .on
        case .requiresApproval: loginItem.state = .mixed
        default: loginItem.state = .off
        }
    }

    func populateApps() {
        appsMenu.removeAllItems()
        let header = NSMenuItem(title: "Wait for this app (or browser) to quit:", action: nil, keyEquivalent: "")
        header.isEnabled = false
        appsMenu.addItem(header)
        appsMenu.addItem(.separator())
        let me = getpid()
        let apps = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != me && !$0.isTerminated }
            .sorted { ($0.localizedName ?? "").localizedCaseInsensitiveCompare($1.localizedName ?? "") == .orderedAscending }
        if apps.isEmpty {
            let none = NSMenuItem(title: "No apps running", action: nil, keyEquivalent: "")
            none.isEnabled = false
            appsMenu.addItem(none)
            return
        }
        for app in apps {
            let name = app.localizedName ?? "pid \(app.processIdentifier)"
            let it = NSMenuItem(title: name, action: #selector(pickApp(_:)), keyEquivalent: "")
            it.target = self
            it.tag = Int(app.processIdentifier)
            it.representedObject = name
            if let icon = app.icon?.copy() as? NSImage {
                icon.size = NSSize(width: 16, height: 16)
                it.image = icon
            }
            appsMenu.addItem(it)
        }
    }

    // MARK: starting / stopping

    func begin(_ option: AwakeOption) {
        notice = nil
        if shouldStopForPower(powerOnlyEnabled: powerOnly, onBattery: currentlyOnBattery()) {
            notice = "not started, on battery (power-only is on)"
            refresh()
            return
        }
        do { try runner.start(option) } catch {
            notice = error.localizedDescription
        }
        refresh()
    }

    @objc func pickScreenOn() { begin(.screenOn) }
    @objc func pickMacAwake() { begin(.macAwake) }
    @objc func pickKape() { begin(.kape) }

    @objc func pickPreset(_ sender: NSMenuItem) {
        if let minutes = sender.representedObject as? Int { begin(.screenOnFor(minutes: minutes)) }
    }

    @objc func pickApp(_ sender: NSMenuItem) {
        let name = (sender.representedObject as? String) ?? sender.title
        begin(.untilAppFinishes(pid: Int32(sender.tag), name: name))
    }

    @objc func pickCustom() {
        DispatchQueue.main.async { [self] in
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Keep screen on for how long?"
            alert.informativeText = "Enter a whole number of minutes, 1 to \(maxCustomMinutes)."
            let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 220, height: 24))
            field.placeholderString = "e.g. 90"
            alert.accessoryView = field
            alert.addButton(withTitle: "Start")
            alert.addButton(withTitle: "Cancel")
            alert.window.initialFirstResponder = field
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            if let minutes = parseCustomMinutes(field.stringValue) {
                begin(.screenOnFor(minutes: minutes))
            } else {
                showError("That is not a valid number of minutes.", "Enter a whole number from 1 to \(maxCustomMinutes).")
            }
        }
    }

    @objc func stopAwake() {
        notice = nil
        runner.stop()
    }

    @objc func quitApp() {
        cleanupOwnProcesses()
        NSApp.terminate(nil)
    }

    /// Lists this user's OTHER caffeinate processes, asks once, stops them, then quits.
    @objc func quitAndStopAll() {
        DispatchQueue.main.async { [self] in
            let others = listCaffeinateProcesses(excluding: runner.startedPIDs)
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.alertStyle = .warning
            if others.isEmpty {
                alert.messageText = "No other keep-awake processes found."
                alert.informativeText = "Only this app's own caffeinate (if any) will be stopped."
                alert.addButton(withTitle: "Quit")
                alert.addButton(withTitle: "Cancel")
            } else {
                alert.messageText = stopAllPrompt(count: others.count)
                alert.informativeText = others.map { $0.summary }.joined(separator: "\n")
                alert.addButton(withTitle: "Stop all")
                alert.addButton(withTitle: "Cancel")
            }
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            cleanupOwnProcesses()
            // stopProcesses re-checks every pid (this user's /usr/bin/caffeinate) right before signalling.
            let r = stopAllOthers(others)
            if !r.survivors.isEmpty {
                FileHandle.standardError.write(Data("Dilat: still running after stop all:\(r.survivors)\n".utf8))
            }
            NSApp.terminate(nil)
        }
    }

    // MARK: power-only rule

    @objc func togglePowerOnly() {
        defaults.set(!powerOnly, forKey: powerOnlyKey)
        enforcePowerRule()
        refresh()
    }

    func enforcePowerRule() {
        guard runner.session != nil,
              shouldStopForPower(powerOnlyEnabled: powerOnly, onBattery: currentlyOnBattery()) else { return }
        notice = "stopped, charger unplugged"
        runner.stop()
    }

    func startPowerWatch() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ ctx in
            guard let ctx else { return }
            let me = Unmanaged<AppDelegate>.fromOpaque(ctx).takeUnretainedValue()
            me.enforcePowerRule()
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    // MARK: puyat streak ("Puyat today: 6h 12m")

    func loadTally() {
        guard let day = defaults.string(forKey: puyatDayKey) else { return }
        tally = PuyatTally(day: day, seconds: defaults.double(forKey: puyatSecondsKey))
    }

    func saveTally() {
        guard let tally else { return }
        defaults.set(tally.day, forKey: puyatDayKey)
        defaults.set(tally.seconds, forKey: puyatSecondsKey)
        lastSave = Date()
    }

    /// Counts the running session's time up to `now`. Saved once a minute and whenever a session ends.
    func accrue(until now: Date) {
        guard let from = lastAccrual else { return }
        tally = addAwakeTime(tally, from: from, to: now, calendar: .current)
        lastAccrual = now
        if now.timeIntervalSince(lastSave) >= 60 { saveTally() }
    }

    // MARK: midnight reminder

    @objc func toggleMidnight() {
        defaults.set(!midnightReminder, forKey: midnightKey)
    }

    /// One notification at 00:00 while a session runs. Permission is asked here, the first time it is
    /// needed, never at launch.
    func sendMidnightReminder() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let post = {
            let content = UNMutableNotificationContent()
            content.title = appName
            content.body = midnightReminderText
            content.sound = .default
            center.add(UNNotificationRequest(identifier: midnightNotificationID, content: content, trigger: nil)) { error in
                if let error {
                    FileHandle.standardError.write(Data("Dilat: midnight reminder not sent: \(error.localizedDescription)\n".utf8))
                }
            }
        }
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted { post() }
                }
            case .denied:
                break       // notifications are turned off for Dilat in System Settings: stay quiet
            default:
                post()
            }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])    // show it even if Dilat happens to be the active app
    }

    // MARK: what's keeping the Mac awake (read only)

    @objc func showAssertions() {
        let text: String
        if let out = runPmsetAssertions() {
            text = summarizeAssertions(parseAssertions(out)) + "\n─────────────────────────\nRaw output of: pmset -g assertions\n\n" + out
        } else {
            text = "Could not run pmset -g assertions."
        }
        if assertionsWindow == nil {
            let scroll = NSTextView.scrollableTextView()
            let tv = scroll.documentView as! NSTextView
            tv.isEditable = false
            tv.isSelectable = true
            tv.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
            tv.textContainerInset = NSSize(width: 10, height: 10)
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 700, height: 520),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            w.title = "What's keeping the Mac awake"
            w.isReleasedWhenClosed = false
            w.contentView = scroll
            w.center()
            assertionsWindow = w
            assertionsText = tv
        }
        assertionsText?.string = text
        assertionsText?.scrollToBeginningOfDocument(nil)
        NSApp.activate(ignoringOtherApps: true)
        assertionsWindow?.makeKeyAndOrderFront(nil)
    }

    // MARK: about

    /// Version shown in the footer and the About panel: the bundle's, or the built-in one outside a bundle.
    var bundleVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? appVersion
    }

    /// The standard About panel: "Dilat 1.3", "by JZP Labs", jzplabs.com, the copyright line.
    @objc func showAbout() {
        let centered = NSMutableParagraphStyle()
        centered.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.labelColor, .paragraphStyle: centered]
        let credits = NSMutableAttributedString(string: "by \(makerName)\n", attributes: base)
        var link = base
        if let url = URL(string: makerURL) { link[.link] = url }
        credits.append(NSAttributedString(string: makerSite, attributes: link))
        let icon = Bundle.main.image(forResource: "AppIcon") ?? NSImage(size: NSSize(width: 128, height: 128), flipped: false) { rect in
            // The wide-open eye, in the text colour so it shows on light and dark panels.
            let h = rect.width * eyeIconPointSize.height / eyeIconPointSize.width
            drawEyePose(EyePose(.wideOpen), in: NSRect(x: rect.minX, y: rect.midY - h / 2, width: rect.width, height: h),
                        color: .labelColor)
            return true
        }
        NSApp.activate(ignoringOtherApps: true)
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: appName,
            .applicationVersion: bundleVersion,
            .version: "",                       // no build number in brackets: just "Version 1.3"
            .applicationIcon: icon,
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): copyrightText,
        ])
    }

    // MARK: open at login (only changes when the user clicks it)

    @objc func toggleLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            showError("Could not change Open at login.", error.localizedDescription)
        }
    }

    func showError(_ title: String, _ detail: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.alertStyle = .warning
        a.messageText = title
        a.informativeText = detail
        a.runModal()
    }

    // MARK: --measure-idle

    func startIdleMeasurement(seconds: Double, sessionOn: Bool) {
        print("measure-idle: launched, measuring for \(Int(seconds)) s after a 3 s settle")
        if sessionOn { begin(.screenOn) }
        let settle = 3.0    // let launch work finish first
        DispatchQueue.main.asyncAfter(deadline: .now() + settle) { [self] in
            let cpu0 = processCPUSeconds()
            let t0 = Date()
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [self] in
                let used = processCPUSeconds() - cpu0
                let wall = Date().timeIntervalSince(t0)
                let state = runner.session == nil ? "off" : "session on"
                print(String(format: "measure-idle: %.3f%% CPU (%.1f ms of CPU in %.1f s), state: %@, icon: %@, reduce motion: %@",
                             used / wall * 100, used * 1000, wall, state, animator.resting.rawValue,
                             animator.reduceMotion() ? "on" : "off"))
                quitApp()
            }
        }
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
