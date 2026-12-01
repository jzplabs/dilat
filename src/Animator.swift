// Animator.swift: moves Dilat's eye in the menu bar (Round 5b). Cheap on purpose:
//   - a frame sequence is a handful of one-shot timers, then nothing;
//   - the blink is one one-shot timer every 30-60 s, and only while an awake eye is showing;
//   - the pointer is looked up twice a second, and about 10 times a second only while it is
//     within 150 pt of the icon (NSEvent.mouseLocation needs no accessibility permission);
//   - everything stops while the menu is open, and nothing moves while Reduce Motion is on.
// The frames and all the rules are pure functions in Fun.swift; this file only runs the timers.

import AppKit

final class EyeAnimator {
    /// Shows a pose in the menu bar.
    var show: ((EyePose) -> Void)?
    /// Centre of the menu bar icon in screen coordinates, nil when unknown.
    var iconCenter: (() -> NSPoint?)?
    /// System Settings > Accessibility > Display > Reduce motion.
    var reduceMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private(set) var resting: EyeIcon = .sleepy
    private(set) var isPlaying = false
    private(set) var menuOpen = false

    private var frames: [AnimationFrame] = []
    private var pending: (frames: [AnimationFrame], asked: Date)?
    private var frameTimer: Timer?
    private var blinkTimer: Timer?
    private var pointerTimer: Timer?
    private var pointerNear = false
    private var gaze: (x: Int, y: Int) = (0, 0)
    private var shown: EyePose?
    private var rng = SystemRandomNumberGenerator()

    func start() {
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(displayOptionsChanged),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        restartTimers()
        display()
    }

    /// The icon for the current state. A running sequence made for another icon is dropped.
    func setResting(_ icon: EyeIcon) {
        guard icon != resting else { display(); return }
        resting = icon
        pending = nil
        cancelSequence()
        scheduleBlink()
        display()
    }

    /// Plays a frame sequence, then goes back to the resting icon. Nothing moves while the menu is
    /// open: a sequence asked for then (a click on Stop, say) starts when the menu closes, if that
    /// happens within a second.
    func play(_ sequence: [AnimationFrame]) {
        guard !sequence.isEmpty else { return }
        if menuOpen {
            pending = (sequence, Date())
            return
        }
        cancelSequence()
        frames = sequence
        isPlaying = true
        advance()
    }

    func menuDidOpen() {
        menuOpen = true
        cancelSequence()
        stopTimers()
        display()
    }

    func menuDidClose() {
        menuOpen = false
        restartTimers()
        if let waiting = pending, Date().timeIntervalSince(waiting.asked) <= 1 {
            pending = nil
            play(waiting.frames)
        } else {
            pending = nil
            display()
        }
    }

    func stop() {
        cancelSequence()
        stopTimers()
    }

    // MARK: frames

    private func advance() {
        guard let frame = frames.first else {
            isPlaying = false
            display()
            return
        }
        present(frame.pose)
        let t = Timer(timeInterval: frame.seconds, repeats: false) { [weak self] _ in
            guard let self, self.isPlaying else { return }
            self.frames.removeFirst()
            self.advance()
        }
        t.tolerance = min(0.02, frame.seconds / 5)
        RunLoop.main.add(t, forMode: .common)
        frameTimer = t
    }

    private func cancelSequence() {
        frameTimer?.invalidate()
        frameTimer = nil
        frames = []
        isPlaying = false
    }

    private func display() {
        if isPlaying, let frame = frames.first {
            present(frame.pose)
        } else {
            present(EyePose(resting))
        }
    }

    private func present(_ base: EyePose) {
        var pose = base
        pose.gazeX = gaze.x
        pose.gazeY = gaze.y
        pose = pose.normalized
        guard pose != shown else { return }
        shown = pose
        show?(pose)
    }

    // MARK: timers

    private func stopTimers() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        pointerTimer?.invalidate()
        pointerTimer = nil
    }

    private func restartTimers() {
        stopTimers()
        guard !menuOpen else { return }
        scheduleBlink()
        if reduceMotion() {
            gaze = (0, 0)
        } else {
            schedulePointerCheck(near: false)
        }
    }

    private func scheduleBlink() {
        blinkTimer?.invalidate()
        blinkTimer = nil
        guard resting.blinks, !menuOpen else { return }     // no timer at all while off
        let t = Timer(timeInterval: nextBlinkDelay(using: &rng), repeats: false) { [weak self] _ in
            guard let self else { return }
            if !self.isPlaying {
                self.play(animationFrames(.blink(self.resting), reduceMotion: self.reduceMotion()))
            }
            self.scheduleBlink()
        }
        t.tolerance = 2
        RunLoop.main.add(t, forMode: .common)
        blinkTimer = t
    }

    private func schedulePointerCheck(near: Bool) {
        pointerTimer?.invalidate()
        pointerNear = near
        let t = Timer(timeInterval: near ? pointerNearInterval : pointerIdleInterval, repeats: true) { [weak self] _ in
            self?.checkPointer()
        }
        t.tolerance = near ? 0.02 : 0.2
        RunLoop.main.add(t, forMode: .common)
        pointerTimer = t
    }

    private func checkPointer() {
        guard !menuOpen, let center = iconCenter?() else { return }
        let mouse = NSEvent.mouseLocation
        let steps = gazeSteps(pointerX: Double(mouse.x), pointerY: Double(mouse.y),
                              iconX: Double(center.x), iconY: Double(center.y))
        let near = steps != nil
        if near != pointerNear { schedulePointerCheck(near: near) }
        let next = steps ?? (0, 0)
        guard next != gaze else { return }
        gaze = next
        display()
    }

    @objc private func displayOptionsChanged() {
        if reduceMotion() { cancelSequence() }
        restartTimers()
        display()
    }
}
