import Foundation
import CoreGraphics

enum TrackpadTouchMode: String, CaseIterable, Identifiable {
    case trackpad
    case directPointer

    static let storageKey = "henge.trackpad.sillTouchMode"
    var id: String { rawValue }

    static func read(from defaults: UserDefaults = .standard) -> TrackpadTouchMode {
        defaults.string(forKey: storageKey).flatMap(TrackpadTouchMode.init(rawValue:)) ?? .trackpad
    }

    func save(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.storageKey)
    }
}

enum SillTouchAction: Equatable {
    case hidTouch(id: Int32, phase: Int32, x: Int32, y: Int32, tsMs: UInt32)
    case hidTouchFrame(tsMs: UInt32)
    case mouseMove(dx: Int32, dy: Int32)
    case mouseButton(button: Int32, down: Bool)
    case mouseScroll(dx: Int32, dy: Int32)
    case absolutePointer(x: Int32, y: Int32, buttons: Int32)
    case absoluteCancel
    case hapticLight
    case hapticMedium
    case toggleHud
    case releaseStickyKeys

    // Look only at the completed gesture. An isolated button-up (drag),
    // secondary click, scroll, cancellation or HUD gesture cannot request focus.
    static func isPrimaryTap(_ actions: [Self]) -> Bool {
        zip(actions, actions.dropFirst()).contains { pair in
            switch pair {
            case (.mouseButton(0, true), .mouseButton(0, false)): return true
            case let (.absolutePointer(x, y, 1), .absolutePointer(u, v, 0)): return x == u && y == v
            default: return false
            }
        }
    }

    // Only batch complete samples. A single moving finger (e.g. a pinch)
    // still goes through the normal single-contact path and frame commit.
    static func matchedPair(in actions: [Self], at i: Int) ->
        (phase: Int32, a: Int32, ax: Int32, ay: Int32, b: Int32, bx: Int32, by: Int32, ms: UInt32, count: Int)? {
        guard i + 1 < actions.count,
              case let .hidTouch(a, phase, ax, ay, ms) = actions[i],
              case let .hidTouch(b, other, bx, by, time) = actions[i + 1],
              a != b, phase == other, ms == time else { return nil }
        if phase != 0 {
            guard i + 2 < actions.count, actions[i + 2] == .hidTouchFrame(tsMs: ms) else { return nil }
        }
        return (phase, a, ax, ay, b, bx, by, ms, phase == 0 ? 2 : 3)
    }
}

struct SillTouchSample {
    let token: Int
    let location: CGPoint
    let previousLocation: CGPoint
    let timestamp: TimeInterval
}

/// Platform-neutral state machine for:
/// - Trackpad mode: Magic Trackpad 2 HID multi-touch, tap/double-tap/right-tap/hold-drag, and 3-finger drag.
/// - Direct Touch Pointer mode: pixel-accurate Port 3 USB absolute pointer
///   (tap/double-tap left-click, long-press right-click, long-press + move 1:1 drag, swipe scroll, 2-finger tap right-click).
/// - Both modes: 4-finger quick tap OR 4-finger long press cleanly toggles the floating HUD capsule.
final class SillTouchEngine {
    static let sensorW: Int32 = 8134
    static let sensorH: Int32 = 5206
    static let holdDelay: TimeInterval = 0.42
    static let fourFingerHoldDelay: TimeInterval = 0.45
    // Avoid a dead interval between tap expiry and the hold recognizer.
    static let tapMaxDuration: TimeInterval = holdDelay
    static let doubleTapMaxInterval: TimeInterval = 0.40
    // Only stabilize small jitter. Nearby Mac controls are separate targets.
    static let doubleTapRadius: CGFloat = 4.0
    static let oneFingerTapTravel: CGFloat = 10.0
    static let twoFingerTapTravel: CGFloat = 20.0
    static let twoFingerHidEngageSlop: CGFloat = 10.0
    static let fourFingerMaxDuration: TimeInterval = 0.75
    static let fourFingerMaxTravel: CGFloat = 64.0
    static let threeFingerDragSlop: CGFloat = 5.0
    static let directScrollSlop: CGFloat = 16.0

    struct Finger {
        let token: Int
        let id: Int32
        let initialPoint: CGPoint
        let initialSensor: (x: Int32, y: Int32)
        let initialTimestamp: TimeInterval
        var lastPoint: CGPoint
        var lastSensor: (x: Int32, y: Int32)
        var hidDown: Bool
    }

    private(set) var mode: TrackpadTouchMode
    private var fingers: [Finger] = []
    private var freeIds = Set<Int32>(1...5)
    private var gestureStart: TimeInterval = 0
    private var startPoint: CGPoint = .zero
    private var travelled: CGFloat = 0
    private var mostFingers = 0
    private var trackpadHidEngaged = false
    private(set) var holdingDrag = false
    private(set) var threeFingerTracking = false
    private(set) var threeFingerDragActive = false
    private var threeFingerTravel: CGFloat = 0
    private var fourFingerSuppressed = false
    private(set) var fourFingerHoldFired = false

    private var directAnchorAbs: (x: Int32, y: Int32) = (0, 0)
    private var directLastAbs: (x: Int32, y: Int32) = (0, 0)
    private(set) var directHeld = false
    private(set) var directDragging = false
    private var directMovedPastSlop = false
    private(set) var directScrolling = false
    // The new scale has a faster upper half. Don't reinterpret an old
    // maximum setting as turbo speed when the app is upgraded.
    static let scrollFactorKey = "duo.touchScrollFactorV2"
    static let defaultScrollFactor = 0.50
    static func guestScroll(_ value: Double, osName: String?) -> Double {
        let slider = min(1, max(0.01, value))
        let gain = slider <= 0.5 ? 0.10 + slider : 0.60 + (slider - 0.5) * 2.1
        guard let name = osName, name == "macOS 27.2" || name.hasPrefix("macOS 27.2.") else { return gain }
        return 0.075 + gain * 0.625
    }
    static let glideKey = "duo.scrollGlideV2"
    static let defaultGlide = 0.50

    // Measure the movement the guest actually sees, in sensor units. Never
    // estimate release velocity from a finger's final, often noisy, lift.
    private struct VerticalRun {
        var time: TimeInterval?
        var speed: Double = 0
        var distance: Double = 0
        var count = 0

        mutating func record(dx: CGFloat, dy: CGFloat, at now: TimeInterval, since start: TimeInterval) {
            let dt = now - (time ?? start)
            guard dt > 0 else { return }
            if abs(dy) <= abs(dx) || dt > 0.08 || Double(dy) * speed < 0 {
                self = VerticalRun()
            }
            time = now
            guard abs(dy) > abs(dx) else { return }
            let v = Double(dy) / max(dt, 0.004)
            speed = count == 0 ? v : 0.55 * v + 0.45 * speed
            distance += Double(dy)
            count += 1
        }
    }

    private struct Contact {
        let id: Int32
        let x, y: Int32
    }

    private struct Glide {
        let contacts: [Contact]
        var start: TimeInterval
        let duration: TimeInterval
        let distance: Double
        var last: TimeInterval
        var offset: Int32 = 0

        func report(phase: Int32, tsMs: UInt32) -> [SillTouchAction] {
            var result: [SillTouchAction] = contacts.map {
                .hidTouch(id: $0.id, phase: phase, x: $0.x, y: $0.y + offset, tsMs: tsMs)
            }
            result.append(.hidTouchFrame(tsMs: tsMs))
            return result
        }
    }

    private var vertical = VerticalRun()
    private var glide: Glide?
    var isGliding: Bool { glide != nil }

    // Continue the existing HID pair, never add wheel events to a native
    // macOS fling. Only recent, sustained vertical travel earns extra motion.
    private func prepareGlide(at now: TimeInterval, amount: Double) {
        guard amount > 0, glide == nil, !holdingDrag, !threeFingerTracking,
              !fourFingerSuppressed, pair?.pinch != true,
              let last = vertical.time, now >= last, now - last < 0.055,
              abs(vertical.speed) >= 160 else { return }
        let contacts: [Contact]
        if directScrolling {
            contacts = syntheticContacts()
        } else {
            guard pairMoved, fingers.count == 2, fingers.allSatisfy({ $0.hidDown }) else { return }
            contacts = fingers.map { Contact(id: $0.id, x: $0.lastSensor.x, y: $0.lastSensor.y) }
        }
        let direction: Double = vertical.speed > 0 ? 1 : -1
        let room = contacts.map { direction > 0 ? Self.sensorH - $0.y : $0.y }.min() ?? 0
        let strength = min(1, amount)
        let duration = 0.075 + 0.42 * strength
        // Ease to rest before USB up. Keep short strokes short even when a
        // burst of samples arrives together. Never cross the sensor boundary.
        let travel = min(Double(room), 460 * strength + 360 * max(0, strength - 0.55),
                         abs(vertical.distance) * (0.25 + 1.55 * strength),
                         abs(vertical.speed) * duration / 3)
        let coast = vertical.count >= 2 && abs(vertical.distance) >= 35 && travel >= 4
        // A single fast packet only gets a brief stationary finish.
        guard coast || abs(vertical.speed) > 1600 else { return }
        glide = Glide(contacts: contacts, start: now, duration: coast ? duration : 0.032,
                      distance: coast ? direction * travel : 0, last: now)
        for i in fingers.indices { fingers[i].hidDown = false }
        directScrolling = false
    }

    func stopGlide(tsMs: UInt32) -> [SillTouchAction] {
        guard let current = glide else { return [] }
        glide = nil
        return current.report(phase: 2, tsMs: tsMs)
    }

    func advanceGlide(at now: TimeInterval) -> [SillTouchAction] {
        guard var current = glide, now > current.last else { return [] }
        let stamp = Self.ms(now)
        // Do not catch up with a large jump after a blocked frame. Give two
        // fingers lifted independently a short window to finish together.
        if now - current.last > 0.065 || (!fingers.isEmpty && now - current.start >= 0.035) {
            return stopGlide(tsMs: stamp)
        }
        guard fingers.isEmpty else { return [] }
        let t = min(1, (now - current.start) / current.duration)
        let remaining = 1 - t
        let offset = Int32((current.distance * (1 - remaining * remaining * remaining)).rounded())
        let changed = offset != current.offset
        current.offset = offset
        current.last = now
        glide = current
        if t >= 1 {
            // A stationary sample gives the guest a zero exit velocity.
            return current.report(phase: 1, tsMs: stamp) + stopGlide(tsMs: stamp)
        }
        return changed ? current.report(phase: 1, tsMs: stamp) : []
    }

    private var scrollRemainder = CGPoint.zero
    private var lastScrollTime: TimeInterval?

    // Single-finger direct scrolling. Keep fractional motion across samples,
    // with no timer, delayed events or residual motion after a direction change.
    private func scrollDelta(_ dx: CGFloat, _ dy: CGFloat, factor: Double, scale: CGFloat, time: TimeInterval) -> CGPoint {
        let elapsed = time - (lastScrollTime ?? gestureStart)
        let dt = min(0.05, max(0.004, elapsed))
        lastScrollTime = time
        let alpha = CGFloat(1 - exp(-dt / 0.007))
        let gain = Self.scrollGain(distance: hypot(dx, dy), scale: scale,
                                   dt: CGFloat(min(elapsed, 1.0 / 30)), factor: factor)
        func filtered(_ delta: CGFloat, _ prior: CGFloat) -> (CGFloat, CGFloat) {
            let input = delta * gain + (delta * prior < 0 ? 0 : prior)
            let output = input * alpha
            return (output, input - output)
        }
        let x = filtered(dx, scrollRemainder.x)
        let y = filtered(dy, scrollRemainder.y)
        scrollRemainder = CGPoint(x: x.1, y: y.1)
        return CGPoint(x: x.0, y: y.0)
    }

    // Keep fine motion proportional. Apply the boost before the soft cap
    // so increasing the slider never bypasses the guest velocity bound.
    private static func scrollGain(distance: CGFloat, scale: CGFloat, dt: CGFloat, factor: Double) -> CGFloat {
        guard distance > 0, dt > 0 else { return 0 }
        let gain = CGFloat(min(1.65, max(0.1, factor)))
        let speed = distance * scale * max(1, gain) / dt
        guard speed > 4200 else { return gain }
        let excess = speed - 4200
        return gain * (4200 + excess / (1 + excess / 5800)) / speed
    }

    // Use the last part of the virtual sensor progressively. In particular
    // a boosted swipe mustn't pin one contact to an edge and become a pinch.
    private static func verticalStep(_ step: CGFloat, room: CGFloat) -> CGFloat {
        let margin = CGFloat(sensorH) * 0.15
        let free = max(0, room - margin)
        let extra = abs(step) - free
        guard extra > 0 else { return step }
        let distance = free + extra * max(0, room - free) / (margin + extra)
        return step < 0 ? -distance : distance
    }

    // Anchor a pair when the second finger lands. UIKit can report just one
    // changed contact, so always use the two tracked positions for its center.
    private struct TwoFingerMotion {
        let first: CGPoint
        let second: CGPoint
        let origin: CGPoint
        let startTime: TimeInterval
        var center: CGPoint
        var time: TimeInterval
        var translation = CGPoint.zero
        var velocity = CGPoint.zero
        var engaged = false
        var pinch = false

        init(_ a: CGPoint, _ b: CGPoint, time: TimeInterval) {
            first = a
            second = b
            origin = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            center = origin
            startTime = time
            self.time = time
        }

        // Bound only fast motion in the guest sensor's units. A soft knee
        // preserves normal travel and still distinguishes faster flicks.
        // Never carry excess distance into the next sample or into a lift.
        mutating func move(_ a: CGPoint, _ b: CGPoint, at timestamp: TimeInterval,
                           scale: CGFloat, factor: Double, allowPinch: Bool, height: CGFloat) -> CGPoint? {
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let dx = mid.x - center.x, dy = mid.y - center.y
            let distance = hypot(dx, dy)
            if !engaged {
                let ax = a.x - first.x, ay = a.y - first.y
                let bx = b.x - second.x, by = b.y - second.y
                // A vertical stroke often starts with a little finger spread.
                // Look for shared progress first. A pinch needs two genuinely
                // opposing vectors, not just a change in separation.
                let parallel = ay * by > 0 && min(abs(ay), abs(by)) >= 2.5 && abs(dy) > abs(dx)
                let aLength = hypot(ax, ay), bLength = hypot(bx, by)
                let opposing = allowPinch && !parallel
                    && min(aLength, bLength) >= max(4, 0.4 * max(aLength, bLength))
                    && ax * bx + ay * by < -0.5 * aLength * bLength
                guard opposing || distance >= (parallel ? 3 : 4) else { return nil }
                pinch = opposing
                engaged = true
            }
            // Keep the last published center across split or duplicate samples.
            // The USB report clock has millisecond resolution.
            let elapsed = timestamp - time
            guard elapsed >= 0.003 else { return nil }
            center = mid
            time = timestamp
            if pinch { return .zero }
            guard distance > 0 else {
                velocity = .zero
                return nil
            }

            let dt = CGFloat(min(elapsed, 1.0 / 30))
            let gain = SillTouchEngine.scrollGain(distance: distance, scale: scale, dt: dt, factor: factor)
            let weight = CGFloat(exp(-elapsed / 0.007))
            func smooth(_ value: CGFloat, previous: CGFloat) -> CGFloat {
                // Start and reverse immediately. Don't let a fast sample drag
                // the following slow adjustment along with it.
                guard value * previous > 0 else { return value }
                let mixed = value + (previous - value) * weight
                return abs(mixed) > abs(value) * 1.5 ? value * 1.5 : mixed
            }
            velocity = CGPoint(x: smooth(dx * gain / dt, previous: velocity.x),
                               y: smooth(dy * gain / dt, previous: velocity.y))
            var delta = CGPoint(x: velocity.x * dt, y: velocity.y * dt)
            if allowPinch && delta.y != 0 {
                let edge = (delta.y > 0 ? max(first.y, second.y) : min(first.y, second.y)) + translation.y
                let offset = (edge - height / 2) * scale
                let room = CGFloat(SillTouchEngine.sensorH) / 2 - (delta.y > 0 ? offset : -offset)
                delta.y = SillTouchEngine.verticalStep(delta.y * scale, room: room) / scale
            }
            translation.x += delta.x
            translation.y += delta.y
            return delta
        }

        func position(_ index: Int) -> CGPoint {
            let start = index == 0 ? first : second
            return CGPoint(x: start.x + translation.x, y: start.y + translation.y)
        }
    }

    private var pair: TwoFingerMotion?
    private var pairMoved = false
    private var trailingPoint: CGPoint?
    private var trailingSince: TimeInterval = 0

    func hasMissingContact(in live: Set<Int>) -> Bool {
        fingers.contains { !live.contains($0.token) }
    }

    private static func sensorScale(_ size: CGSize) -> CGFloat {
        min(CGFloat(sensorW) / max(size.width, 1), CGFloat(sensorH) / max(size.height, 1))
    }

    private static func wheelSpeed(_ speed: Double) -> CGFloat {
        CGFloat(min(max(speed / 0.3, 0.5), 2.5))
    }

    private var wheelX: CGFloat = 0.5
    private var wheelY: CGFloat = 0.5

    private var lastTapTime: TimeInterval = 0
    private var lastTapRect = CGRect.zero
    private var lastTapLocation: CGPoint = .zero
    private var lastTapAbs: (x: Int32, y: Int32) = (0, 0)
    private var lastTapButton: Int32 = -1
    private var doubleTapArmed = false

    private var moveRemX: CGFloat = 0
    private var moveRemY: CGFloat = 0

    init(mode: TrackpadTouchMode = .trackpad) {
        self.mode = mode
    }

    var activeFingerCount: Int { fingers.count }

    // Fill an actual gap in UIKit delivery with at most one synchronized
    // intermediate sample. Never replay a queue after a main-thread stall.
    func intermediateTime(before timestamp: TimeInterval) -> TimeInterval? {
        guard let pair else { return nil }
        let gap = timestamp - pair.time
        guard gap >= 0.015, gap <= 0.040 else { return nil }
        return pair.time + gap / 2
    }

    /// Uniformly maps view points onto the Magic Trackpad 2 sensor centered in bounds.
    static func sensorPoint(location p: CGPoint, in size: CGSize) -> (x: Int32, y: Int32) {
        let w = max(Double(size.width), 1.0)
        let h = max(Double(size.height), 1.0)
        let scale = Double(sensorScale(size))
        let x = (Double(p.x) - w / 2.0) * scale + Double(sensorW) / 2.0
        let y = (Double(p.y) - h / 2.0) * scale + Double(sensorH) / 2.0
        return (
            Int32(min(max(x, 0.0), Double(sensorW)).rounded()),
            Int32(min(max(y, 0.0), Double(sensorH)).rounded())
        )
    }

    /// Maps a point in view coordinates into 0...32767 absolute pointer coordinates within `screenRect`.
    static func absolutePoint(location p: CGPoint, in screenRect: CGRect, fallbackSize: CGSize) -> (x: Int32, y: Int32) {
        let rect: CGRect
        if screenRect.width > 1.0 && screenRect.height > 1.0 {
            rect = screenRect
        } else {
            rect = CGRect(
                origin: .zero,
                size: CGSize(width: max(fallbackSize.width, 1.0), height: max(fallbackSize.height, 1.0))
            )
        }
        let nx = min(max((p.x - rect.minX) / rect.width, 0.0), 1.0)
        let ny = min(max((p.y - rect.minY) / rect.height, 0.0), 1.0)
        return (
            Int32((nx * 32767.0).rounded()),
            Int32((ny * 32767.0).rounded())
        )
    }

    static func ms(_ timestamp: TimeInterval) -> UInt32 {
        UInt32(truncatingIfNeeded: Int64((timestamp * 1000.0).rounded(.towardZero)))
    }

    func touchesBegan(
        _ samples: [SillTouchSample],
        viewSize: CGSize,
        screenRect: CGRect = .zero,
        tapsClick: Bool,
        now: TimeInterval
    ) -> (
        actions: [SillTouchAction],
        armHoldTimer: Bool,
        cancelHoldTimer: Bool,
        armFourFingerHoldTimer: Bool,
        cancelFourFingerHoldTimer: Bool
    ) {
        guard !samples.isEmpty else { return ([], false, false, false, false) }
        var actions = stopGlide(tsMs: Self.ms(now))
        vertical = VerticalRun()
        if fingers.isEmpty {
            resetGestureState(now: now)
            startPoint = samples[0].location
            let distToLastTap = hypot(startPoint.x - lastTapLocation.x, startPoint.y - lastTapLocation.y)
            doubleTapArmed = (mode == .directPointer)
                && (lastTapButton == 0)
                && screenRect == lastTapRect && now >= lastTapTime
                && (now - lastTapTime <= Self.doubleTapMaxInterval)
                && (distToLastTap <= Self.doubleTapRadius)
            lastTapRect = screenRect
        }

        let uniqueNew = samples.filter { s in !fingers.contains(where: { $0.token == s.token }) }
        let projectedCount = min(fingers.count + uniqueNew.count, 5)
        let enteringFour = projectedCount >= 4
        let enteringThreeTrackpad = (mode == .trackpad && projectedCount == 3 && !fourFingerSuppressed)

        if mode == .trackpad && !enteringFour && !enteringThreeTrackpad && !fourFingerSuppressed && !threeFingerTracking && !tapsClick {
            trackpadHidEngaged = true
        }
        // A pointer stroke followed by a second contact becomes a fresh
        // two-finger gesture. Don't carry the single-contact velocity into it.
        if projectedCount == 2 && fingers.count == 1 && !uniqueNew.isEmpty && trackpadHidEngaged {
            liftActiveHidContacts(tsMs: Self.ms(now), actions: &actions)
            trackpadHidEngaged = !tapsClick
        }
        let emitHidDown = (mode == .trackpad && projectedCount == 1 && trackpadHidEngaged && !fourFingerSuppressed && !threeFingerTracking)

        for sample in uniqueNew {
            guard let id = freeIds.min() else { break }
            freeIds.remove(id)
            let pt = Self.sensorPoint(location: sample.location, in: viewSize)
            fingers.append(
                Finger(
                    token: sample.token,
                    id: id,
                    initialPoint: sample.location,
                    initialSensor: pt,
                    initialTimestamp: sample.timestamp,
                    lastPoint: sample.location,
                    lastSensor: pt,
                    hidDown: emitHidDown
                )
            )
            if emitHidDown {
                actions.append(.hidTouch(id: id, phase: 0, x: pt.x, y: pt.y, tsMs: Self.ms(sample.timestamp)))
            }
        }
        if fingers.count == 2 && !uniqueNew.isEmpty && !threeFingerTracking && !fourFingerSuppressed {
            let start = uniqueNew.map(\.timestamp).max() ?? now
            trailingPoint = nil
            pair = TwoFingerMotion(fingers[0].lastPoint, fingers[1].lastPoint, time: start)
            if mode == .trackpad && trackpadHidEngaged {
                // A new contact can replace one that lifted during a scroll.
                beginPairContacts(in: viewSize, tsMs: Self.ms(start), actions: &actions)
            }
        } else if fingers.count > 2 {
            pair = nil
        }
        mostFingers = max(mostFingers, fingers.count)

        let ts = Self.ms(samples[0].timestamp)
        var armHold = false
        var cancelHold = false
        var armFourHold = false
        let cancelFourHold = false

        if fingers.count >= 4 {
            doubleTapArmed = false
            fourFingerSuppressed = true
            cancelHold = true
            liftActiveHidContacts(tsMs: ts, actions: &actions)
            finishSyntheticScroll(tsMs: ts, actions: &actions)
            releaseActiveDrags(at: directLastAbs, actions: &actions)
            if !fourFingerHoldFired {
                armFourHold = true
            }
            return (actions, false, cancelHold, armFourHold, cancelFourHold)
        }

        if mode == .trackpad {
            if fingers.count == 3 && !fourFingerSuppressed {
                doubleTapArmed = false
                cancelHold = true
                if holdingDrag {
                    holdingDrag = false
                    actions.append(.mouseButton(button: 0, down: false))
                }
                if !threeFingerTracking {
                    threeFingerTracking = true
                    threeFingerDragActive = false
                    threeFingerTravel = 0
                }
                liftActiveHidContacts(tsMs: ts, actions: &actions)
            } else if tapsClick && !threeFingerTracking && !fourFingerSuppressed {
                if fingers.count >= 2 {
                    doubleTapArmed = false
                    cancelHold = true
                    if holdingDrag {
                        holdingDrag = false
                        actions.append(.mouseButton(button: 0, down: false))
                    }
                } else if fingers.count == 1 {
                    armHold = true
                }
            }
        } else if !fourFingerSuppressed {
            if fingers.count == 1 {
                let rawAbs = Self.absolutePoint(location: fingers[0].lastPoint, in: screenRect, fallbackSize: viewSize)
                let absPt = doubleTapArmed ? lastTapAbs : rawAbs
                directAnchorAbs = absPt
                directLastAbs = absPt
                actions.append(.absolutePointer(x: absPt.x, y: absPt.y, buttons: 0))
                armHold = true
            } else if fingers.count >= 2 {
                doubleTapArmed = false
                cancelHold = true
                finishSyntheticScroll(tsMs: ts, actions: &actions)
                if directDragging {
                    directDragging = false
                    actions.append(.absolutePointer(x: directLastAbs.x, y: directLastAbs.y, buttons: 0))
                }
                directHeld = false
                if fingers.count == 2 {
                    let mid = CGPoint(
                        x: (fingers[0].lastPoint.x + fingers[1].lastPoint.x) * 0.5,
                        y: (fingers[0].lastPoint.y + fingers[1].lastPoint.y) * 0.5
                    )
                    directLastAbs = Self.absolutePoint(location: mid, in: screenRect, fallbackSize: viewSize)
                }
            }
        }

        return (actions, armHold, cancelHold, armFourHold, cancelFourHold)
    }

    func touchesMoved(
        _ samples: [SillTouchSample],
        viewSize: CGSize,
        screenRect: CGRect = .zero,
        tapsClick: Bool,
        pointerSpeed: Double,
        scrollSpeed: Double,
        reverseScrolling: Bool,
        frameTimestamp: TimeInterval,
        scrollFactor: Double = 1
    ) -> (
        actions: [SillTouchAction],
        cancelHoldTimer: Bool,
        cancelFourFingerHoldTimer: Bool
    ) {
        guard !samples.isEmpty else { return ([], false, false) }
        var actions: [SillTouchAction] = []
        let tsMs = Self.ms(frameTimestamp)
        if let pair, frameTimestamp < pair.time { return ([], true, false) }
        var hidMoved = false
        var moveDxSum: CGFloat = 0
        var moveDySum: CGFloat = 0
        var matchedCount = 0

        for sample in samples {
            guard let idx = fingers.firstIndex(where: { $0.token == sample.token }) else { continue }
            let previous = pair == nil && mode == .trackpad ? sample.previousLocation : fingers[idx].lastPoint
            let dx = sample.location.x - previous.x
            let dy = sample.location.y - previous.y
            fingers[idx].lastPoint = sample.location
            if mostFingers == 1 {
                // Stationary finger jitter must not accumulate into a drag.
                let origin = fingers[idx].initialPoint
                travelled = max(travelled, hypot(sample.location.x - origin.x, sample.location.y - origin.y))
            } else {
                travelled += hypot(dx, dy)
            }
            moveDxSum += dx
            moveDySum += dy
            matchedCount += 1
        }

        let cancelFourHold = fourFingerSuppressed && !fourFingerHoldFired && travelled >= Self.fourFingerMaxTravel

        if fourFingerSuppressed {
            return (actions, true, cancelFourHold)
        }

        if mostFingers == 2 {
            // Ignore the lift packet, then allow deliberate single-finger
            // motion again without replaying the scroll or generating a tap.
            if mode == .trackpad, fingers.count == 1, matchedCount > 0, let anchor = trailingPoint {
                let current = fingers[0].lastPoint
                if !fingers[0].hidDown {
                    if frameTimestamp - trailingSince < 0.035 {
                        trailingPoint = current
                        return ([], true, false)
                    }
                    guard hypot(current.x - anchor.x, current.y - anchor.y) >= Self.oneFingerTapTravel else {
                        return ([], true, false)
                    }
                    pairMoved = true
                    trackpadHidEngaged = true
                    let pt = Self.sensorPoint(location: current, in: viewSize)
                    fingers[0].hidDown = true
                    fingers[0].lastSensor = pt
                    actions += stopGlide(tsMs: tsMs)
                    actions.append(.hidTouch(id: fingers[0].id, phase: 0, x: pt.x, y: pt.y, tsMs: tsMs))
                } else {
                    let pt = Self.sensorPoint(location: current, in: viewSize)
                    fingers[0].lastSensor = pt
                    actions.append(.hidTouch(id: fingers[0].id, phase: 1, x: pt.x, y: pt.y, tsMs: tsMs))
                    actions.append(.hidTouchFrame(tsMs: tsMs))
                }
                return (actions, true, false)
            }
            guard fingers.count == 2, matchedCount > 0, pair != nil else { return ([], true, false) }
            let speed = mode == .directPointer ? Self.wheelSpeed(scrollSpeed) : 1
            let delta = pair?.move(fingers[0].lastPoint, fingers[1].lastPoint, at: frameTimestamp,
                                   scale: Self.sensorScale(viewSize) * speed,
                                   factor: scrollFactor, allowPinch: mode == .trackpad, height: viewSize.height)
            if pair?.engaged == true { pairMoved = true }
            guard let delta, let pair else { return ([], true, false) }
            if mode == .trackpad {
                if !trackpadHidEngaged {
                    trackpadHidEngaged = true
                    beginPairContacts(in: viewSize, tsMs: Self.ms(pair.startTime), actions: &actions)
                }
                for idx in fingers.indices {
                    let location = pair.pinch ? fingers[idx].lastPoint : pair.position(idx)
                    let pt = Self.sensorPoint(location: location, in: viewSize)
                    if pt == fingers[idx].lastSensor { continue }
                    fingers[idx].lastSensor = pt
                    actions.append(.hidTouch(id: fingers[idx].id, phase: 1, x: pt.x, y: pt.y, tsMs: tsMs))
                    hidMoved = true
                }
                if hidMoved {
                    if !pair.pinch {
                        let scale = Self.sensorScale(viewSize)
                        vertical.record(dx: delta.x * scale, dy: delta.y * scale,
                                        at: frameTimestamp, since: pair.startTime)
                    }
                    actions.append(.hidTouchFrame(tsMs: tsMs))
                }
            } else {
                if !directScrolling {
                    directLastAbs = Self.absolutePoint(location: pair.origin, in: screenRect, fallbackSize: viewSize)
                    actions.append(.absolutePointer(x: directLastAbs.x, y: directLastAbs.y, buttons: 0))
                }
                appendSyntheticScrollMove(dx: delta.x, dy: delta.y, scrollSpeed: scrollSpeed,
                                          reverseScrolling: reverseScrolling, tsMs: tsMs,
                                          frameTimestamp: frameTimestamp, viewSize: viewSize, actions: &actions)
            }
            return (actions, true, false)
        }

        if mode == .trackpad {
            if !trackpadHidEngaged && !threeFingerTracking && !holdingDrag && travelled >= Self.oneFingerTapTravel {
                trackpadHidEngaged = true
                for idx in fingers.indices where !fingers[idx].hidDown {
                    fingers[idx].hidDown = true
                    let initPt = fingers[idx].initialSensor
                    actions.append(.hidTouch(id: fingers[idx].id, phase: 0, x: initPt.x, y: initPt.y, tsMs: Self.ms(fingers[idx].initialTimestamp)))
                }
            }

            if trackpadHidEngaged && !threeFingerTracking {
                for idx in fingers.indices where fingers[idx].hidDown {
                    if !samples.contains(where: { $0.token == fingers[idx].token }) { continue }
                    let pt = Self.sensorPoint(location: fingers[idx].lastPoint, in: viewSize)
                    fingers[idx].lastSensor = pt
                    actions.append(.hidTouch(id: fingers[idx].id, phase: 1, x: pt.x, y: pt.y, tsMs: tsMs))
                    hidMoved = true
                }
            }

            if hidMoved {
                actions.append(.hidTouchFrame(tsMs: tsMs))
            }
            let cancelHold = tapsClick && travelled >= Self.oneFingerTapTravel && !holdingDrag
            if threeFingerTracking && matchedCount > 0 {
                let avgDx = moveDxSum / CGFloat(matchedCount)
                let avgDy = moveDySum / CGFloat(matchedCount)
                threeFingerTravel += hypot(avgDx, avgDy)
                if !threeFingerDragActive && threeFingerTravel >= Self.threeFingerDragSlop {
                    threeFingerDragActive = true
                    actions.append(.mouseButton(button: 0, down: true))
                    actions.append(.hapticLight)
                }
                if threeFingerDragActive {
                    let scale = CGFloat(max(0.25, pointerSpeed) * 1.35)
                    moveRemX += avgDx * scale
                    moveRemY += avgDy * scale
                    let ix = moveRemX.rounded()
                    let iy = moveRemY.rounded()
                    if ix != 0 || iy != 0 {
                        moveRemX -= ix
                        moveRemY -= iy
                        actions.append(.mouseMove(dx: Int32(ix), dy: Int32(iy)))
                    }
                }
            }
            return (actions, cancelHold, false)
        }

        // Direct Touch Pointer mode.
        if !directMovedPastSlop && travelled >= Self.directScrollSlop {
            directMovedPastSlop = true
            if doubleTapArmed && !directHeld && fingers.count == 1 && mostFingers == 1 {
                directHeld = true
                doubleTapArmed = false
                actions.append(.hapticLight)
            }
        }
        let cancelHold = !directHeld && travelled >= Self.directScrollSlop

        if fingers.count == 1 && mostFingers == 1 {
            let pt = fingers[0].lastPoint
            let absPt = Self.absolutePoint(location: pt, in: screenRect, fallbackSize: viewSize)
            directLastAbs = absPt
            if directHeld {
                if !directDragging {
                    directDragging = true
                    actions.append(.absolutePointer(x: directAnchorAbs.x, y: directAnchorAbs.y, buttons: 1))
                }
                actions.append(.absolutePointer(x: absPt.x, y: absPt.y, buttons: 1))
            } else if directMovedPastSlop, matchedCount > 0 {
                let elapsed = frameTimestamp - (lastScrollTime ?? gestureStart)
                guard elapsed > 0 else { return (actions, cancelHold, false) }
                let scale = Self.sensorScale(viewSize) * Self.wheelSpeed(scrollSpeed)
                let delta = scrollDelta(moveDxSum, moveDySum, factor: scrollFactor, scale: scale, time: frameTimestamp)
                appendSyntheticScrollMove(
                    dx: delta.x,
                    dy: delta.y,
                    scrollSpeed: scrollSpeed,
                    reverseScrolling: reverseScrolling,
                    tsMs: tsMs,
                    frameTimestamp: frameTimestamp,
                    viewSize: viewSize,
                    actions: &actions
                )
            }
        }

        return (actions, cancelHold, false)
    }

    func fireHoldTimer() -> [SillTouchAction] {
        guard !fourFingerSuppressed, !threeFingerTracking, fingers.count == 1, mostFingers == 1 else {
            return []
        }
        if mode == .directPointer {
            guard !directHeld, !directMovedPastSlop, travelled < Self.directScrollSlop else {
                return []
            }
            directHeld = true
            doubleTapArmed = false
            return [.hapticMedium]
        }
        guard !holdingDrag, travelled < Self.oneFingerTapTravel else {
            return []
        }
        holdingDrag = true
        doubleTapArmed = false
        var actions: [SillTouchAction] = []
        if !trackpadHidEngaged {
            trackpadHidEngaged = true
            let nowMs = Self.ms(ProcessInfo.processInfo.systemUptime)
            for idx in fingers.indices where !fingers[idx].hidDown {
                fingers[idx].hidDown = true
                let curPt = fingers[idx].lastSensor
                actions.append(.hidTouch(id: fingers[idx].id, phase: 0, x: curPt.x, y: curPt.y, tsMs: nowMs))
            }
        }
        actions.append(.mouseButton(button: 0, down: true))
        actions.append(.hapticMedium)
        return actions
    }

    func fireFourFingerHoldTimer() -> [SillTouchAction] {
        guard fourFingerSuppressed, !fourFingerHoldFired, fingers.count >= 4, travelled < Self.fourFingerMaxTravel else {
            return []
        }
        fourFingerHoldFired = true
        return [.hapticMedium, .toggleHud]
    }

    func touchesEnded(
        _ tokens: [Int],
        finalSamples: [SillTouchSample] = [],
        tapsClick: Bool,
        tsMs: UInt32,
        now: TimeInterval,
        suppressTap: Bool = false,
        glideAmount: Double = 0
    ) -> (
        actions: [SillTouchAction],
        cancelHoldTimer: Bool,
        cancelFourFingerHoldTimer: Bool
    ) {
        let tokenSet = Set(tokens)
        for sample in finalSamples where tokenSet.contains(sample.token) {
            guard let finger = fingers.first(where: { $0.token == sample.token }) else { continue }
            // Count only a genuine missed swipe, not normal finger lift jitter.
            let distance = hypot(sample.location.x - finger.lastPoint.x, sample.location.y - finger.lastPoint.y)
            if mostFingers == 1 {
                let dx = sample.location.x - finger.initialPoint.x
                let dy = sample.location.y - finger.initialPoint.y
                travelled = max(travelled, hypot(dx, dy))
            } else if distance >= 24 || (mostFingers == 2 && distance >= Self.twoFingerHidEngageSlop / 2) {
                travelled += distance
            }
        }
        guard fingers.contains(where: { tokenSet.contains($0.token) }) else { return ([], false, false) }
        var actions: [SillTouchAction] = []
        if suppressTap {
            pairMoved = true
            travelled = max(travelled, Self.oneFingerTapTravel)
        }
        if glide != nil && fingers.count == 1 {
            if now - trailingSince >= 0.035 { actions += stopGlide(tsMs: tsMs) }
            else { glide?.start = now; glide?.last = now }
        } else {
            prepareGlide(at: now, amount: glideAmount)
        }
        vertical = VerticalRun()
        if pair != nil {
            // Release any contacts not transferred to the bounded glide.
            // Never replay a raw lift sample as a fast final move.
            liftActiveHidContacts(tsMs: tsMs, actions: &actions)
            finishSyntheticScroll(tsMs: tsMs, actions: &actions)
            trackpadHidEngaged = false
            trailingSince = now
            trailingPoint = fingers.first(where: { !tokenSet.contains($0.token) })?.lastPoint
            pair = nil
        }
        var lifted = false
        fingers.removeAll { finger in
            guard tokenSet.contains(finger.token) else { return false }
            freeIds.insert(finger.id)
            if finger.hidDown {
                let pt = finger.lastSensor
                actions.append(.hidTouch(id: finger.id, phase: 2, x: pt.x, y: pt.y, tsMs: tsMs))
                lifted = true
            }
            return true
        }
        if lifted { actions.append(.hidTouchFrame(tsMs: tsMs)) }

        guard fingers.isEmpty else {
            let cancelFourHold = fourFingerSuppressed && fingers.count < 4
            return (actions, false, cancelFourHold)
        }

        let duration = now - gestureStart
        finishSyntheticScroll(tsMs: tsMs, actions: &actions)

        if fourFingerSuppressed {
            releaseActiveDrags(at: directLastAbs, actions: &actions)
            clearTapHistory()
            if !fourFingerHoldFired && travelled < Self.fourFingerMaxTravel && duration < Self.fourFingerMaxDuration {
                actions.append(.hapticLight)
                actions.append(.toggleHud)
            }
        } else if mode == .trackpad {
            if threeFingerTracking {
                clearTapHistory()
                if threeFingerDragActive {
                    threeFingerDragActive = false
                    actions.append(.mouseButton(button: 0, down: false))
                }
            } else if holdingDrag {
                holdingDrag = false
                clearTapHistory()
                actions.append(.mouseButton(button: 0, down: false))
            } else if tapsClick && duration < Self.tapMaxDuration {
                if mostFingers == 1 && travelled < Self.oneFingerTapTravel {
                    actions.append(.mouseButton(button: 0, down: true))
                    actions.append(.mouseButton(button: 0, down: false))
                    actions.append(.hapticLight)
                    recordTap(at: startPoint, absPt: directAnchorAbs, button: 0, now: now)
                } else if mostFingers == 2 && !pairMoved && travelled < Self.twoFingerHidEngageSlop {
                    actions.append(.mouseButton(button: 1, down: true))
                    actions.append(.mouseButton(button: 1, down: false))
                    actions.append(.hapticLight)
                    clearTapHistory()
                } else {
                    clearTapHistory()
                }
            } else {
                clearTapHistory()
            }
        } else {
            // Direct Touch Pointer completion.
            if directHeld {
                clearTapHistory()
                if directDragging {
                    directDragging = false
                    actions.append(.absolutePointer(x: directLastAbs.x, y: directLastAbs.y, buttons: 0))
                } else {
                    actions.append(.absolutePointer(x: directAnchorAbs.x, y: directAnchorAbs.y, buttons: 2))
                    actions.append(.absolutePointer(x: directAnchorAbs.x, y: directAnchorAbs.y, buttons: 0))
                }
            } else if !directMovedPastSlop && travelled < Self.directScrollSlop && duration < Self.tapMaxDuration {
                if mostFingers == 1 {
                    let clickPt = doubleTapArmed ? lastTapAbs : directAnchorAbs
                    actions.append(.absolutePointer(x: clickPt.x, y: clickPt.y, buttons: 1))
                    actions.append(.absolutePointer(x: clickPt.x, y: clickPt.y, buttons: 0))
                    actions.append(.hapticLight)
                    recordTap(at: startPoint, absPt: clickPt, button: 0, now: now)
                } else if mostFingers == 2 && !pairMoved && travelled < Self.twoFingerHidEngageSlop {
                    actions.append(.absolutePointer(x: directLastAbs.x, y: directLastAbs.y, buttons: 2))
                    actions.append(.absolutePointer(x: directLastAbs.x, y: directLastAbs.y, buttons: 0))
                    actions.append(.hapticLight)
                    clearTapHistory()
                } else {
                    clearTapHistory()
                }
            } else {
                clearTapHistory()
            }
        }

        actions.append(.releaseStickyKeys)
        resetGestureState(now: now)
        return (actions, true, true)
    }

    func switchMode(to newMode: TrackpadTouchMode, tsMs: UInt32) -> (
        actions: [SillTouchAction],
        cancelHoldTimer: Bool,
        cancelFourFingerHoldTimer: Bool
    ) {
        guard mode != newMode else { return ([], false, false) }
        let cleanup = cancelAll(tsMs: tsMs)
        mode = newMode
        return cleanup
    }

    func cancelAll(tsMs: UInt32) -> (
        actions: [SillTouchAction],
        cancelHoldTimer: Bool,
        cancelFourFingerHoldTimer: Bool
    ) {
        var actions = stopGlide(tsMs: tsMs)
        var anyHidLifted = false
        for finger in fingers {
            if finger.hidDown {
                actions.append(.hidTouch(id: finger.id, phase: 2, x: finger.lastSensor.x, y: finger.lastSensor.y, tsMs: tsMs))
                anyHidLifted = true
            }
            freeIds.insert(finger.id)
        }
        if anyHidLifted {
            actions.append(.hidTouchFrame(tsMs: tsMs))
        }
        fingers.removeAll()
        finishSyntheticScroll(tsMs: tsMs, actions: &actions)
        if directDragging {
            directDragging = false
            actions.append(.absoluteCancel)
        }
        releaseActiveDrags(at: directLastAbs, actions: &actions)
        if !actions.isEmpty {
            actions.append(.releaseStickyKeys)
        }
        clearTapHistory()
        resetGestureState(now: 0)
        return (actions, true, true)
    }

    private func recordTap(at point: CGPoint, absPt: (x: Int32, y: Int32), button: Int32, now: TimeInterval) {
        if doubleTapArmed {
            clearTapHistory()
        } else {
            lastTapTime = now
            lastTapLocation = point
            lastTapAbs = absPt
            lastTapButton = button
        }
    }

    private func clearTapHistory() {
        lastTapTime = 0
        lastTapButton = -1
        doubleTapArmed = false
    }

    private func resetGestureState(now: TimeInterval) {
        scrollRemainder = .zero
        vertical = VerticalRun()
        pair = nil
        pairMoved = false
        trailingPoint = nil
        lastScrollTime = nil
        gestureStart = now
        travelled = 0
        mostFingers = 0
        trackpadHidEngaged = false
        holdingDrag = false
        threeFingerTracking = false
        threeFingerDragActive = false
        threeFingerTravel = 0
        fourFingerSuppressed = false
        fourFingerHoldFired = false
        directHeld = false
        directDragging = false
        directMovedPastSlop = false
        directScrolling = false
        doubleTapArmed = false
        wheelX = 0.5
        wheelY = 0.5
        moveRemX = 0
        moveRemY = 0
    }

    private func beginPairContacts(in size: CGSize, tsMs: UInt32, actions: inout [SillTouchAction]) {
        guard let pair else { return }
        for idx in fingers.indices where !fingers[idx].hidDown {
            let pt = Self.sensorPoint(location: idx == 0 ? pair.first : pair.second, in: size)
            fingers[idx].lastSensor = pt
            fingers[idx].hidDown = true
            actions.append(.hidTouch(id: fingers[idx].id, phase: 0, x: pt.x, y: pt.y, tsMs: tsMs))
        }
    }

    private func liftActiveHidContacts(tsMs: UInt32, actions: inout [SillTouchAction]) {
        var liftedAny = false
        for idx in fingers.indices where fingers[idx].hidDown {
            fingers[idx].hidDown = false
            actions.append(.hidTouch(id: fingers[idx].id, phase: 2, x: fingers[idx].lastSensor.x, y: fingers[idx].lastSensor.y, tsMs: tsMs))
            liftedAny = true
        }
        if liftedAny {
            actions.append(.hidTouchFrame(tsMs: tsMs))
        }
    }

    private func syntheticContacts() -> [Contact] {
        let y = Int32((wheelY * CGFloat(Self.sensorH)).rounded())
        let lx = Int32(((wheelX - 0.045) * CGFloat(Self.sensorW)).rounded())
        let rx = Int32(((wheelX + 0.045) * CGFloat(Self.sensorW)).rounded())
        return [Contact(id: 9, x: lx, y: y), Contact(id: 10, x: rx, y: y)]
    }

    private func finishSyntheticScroll(tsMs: UInt32, actions: inout [SillTouchAction]) {
        guard directScrolling else { return }
        directScrolling = false
        for c in syntheticContacts() {
            actions.append(.hidTouch(id: c.id, phase: 2, x: c.x, y: c.y, tsMs: tsMs))
        }
        actions.append(.hidTouchFrame(tsMs: tsMs))
    }

    private func releaseActiveDrags(at pt: (x: Int32, y: Int32), actions: inout [SillTouchAction]) {
        if holdingDrag {
            holdingDrag = false
            actions.append(.mouseButton(button: 0, down: false))
        }
        if threeFingerDragActive {
            threeFingerDragActive = false
            actions.append(.mouseButton(button: 0, down: false))
        }
        threeFingerTracking = false
        if directDragging {
            directDragging = false
            actions.append(.absolutePointer(x: pt.x, y: pt.y, buttons: 0))
        }
        directHeld = false
    }

    private func appendSyntheticScrollMove(
        dx: CGFloat,
        dy: CGFloat,
        scrollSpeed: Double,
        reverseScrolling: Bool,
        tsMs: UInt32,
        frameTimestamp: TimeInterval,
        viewSize: CGSize,
        actions: inout [SillTouchAction]
    ) {
        guard dx != 0 || dy != 0 else { return }
        let scale = Self.sensorScale(viewSize)
        let speed = Self.wheelSpeed(scrollSpeed)
        let way: CGFloat = reverseScrolling ? -1.0 : 1.0
        let sdx = dx * speed * way
        let sdy = dy * speed * way
        if !directScrolling {
            directScrolling = true
            // Start the pair near the physical contact so a long slow swipe
            // still has room beyond the middle of the virtual sensor.
            let point = Self.sensorPoint(location: pair?.origin ?? startPoint, in: viewSize)
            wheelX = 0.5 + way * (CGFloat(point.x) / CGFloat(Self.sensorW) - 0.5) * 0.89
            wheelY = 0.5 + way * (CGFloat(point.y) / CGFloat(Self.sensorH) - 0.5) * 0.98
            let lx = Int32(((wheelX - 0.045) * CGFloat(Self.sensorW)).rounded())
            let rx = Int32(((wheelX + 0.045) * CGFloat(Self.sensorW)).rounded())
            let cy = Int32((wheelY * CGFloat(Self.sensorH)).rounded())
            let startTs = Self.ms(pair?.startTime ?? gestureStart)
            actions.append(.hidTouch(id: 9, phase: 0, x: lx, y: cy, tsMs: startTs))
            actions.append(.hidTouch(id: 10, phase: 0, x: rx, y: cy, tsMs: startTs))
        }
        let oldX = wheelX, oldY = wheelY
        wheelX = min(max(wheelX + (sdx * scale) / CGFloat(Self.sensorW), 0.055), 0.945)
        let height = CGFloat(Self.sensorH)
        let room = (sdy > 0 ? 0.99 - wheelY : wheelY - 0.01) * height
        wheelY += Self.verticalStep(sdy * scale, room: room) / height
        vertical.record(dx: (wheelX - oldX) * CGFloat(Self.sensorW), dy: (wheelY - oldY) * CGFloat(Self.sensorH),
                        at: frameTimestamp, since: pair?.startTime ?? gestureStart)
        let lx = Int32(((wheelX - 0.045) * CGFloat(Self.sensorW)).rounded())
        let rx = Int32(((wheelX + 0.045) * CGFloat(Self.sensorW)).rounded())
        let cy = Int32((wheelY * CGFloat(Self.sensorH)).rounded())
        actions.append(.hidTouch(id: 9, phase: 1, x: lx, y: cy, tsMs: tsMs))
        actions.append(.hidTouch(id: 10, phase: 1, x: rx, y: cy, tsMs: tsMs))
        actions.append(.hidTouchFrame(tsMs: tsMs))
    }
}
