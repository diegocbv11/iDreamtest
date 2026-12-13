import Foundation
import CoreGraphics

@main
struct SillControlsTests {
    static func main() {
        var checks = 0
        var failed: [String] = []
        func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
            if !condition() { failed.append(message) }
            checks += 1
        }

        // 1. Sill keyboard layout completeness & Linux keycode bounds (xhci linux_to_hid size = 256).
        expect(SillKeyboardLayout.rows.count == 5, "Sill keyboard has 5 main rows")
        let digit = SillKeyboardLayout.rows[0][1]
        expect(digit.preview(uppercase: false, shifted: true) == "!", "Shift preview")
        expect(digit.preview(uppercase: true, shifted: false) == "1", "Caps leaves numbers unchanged")
        let letter = SillKeyboardLayout.rows[1][1]
        expect(letter.preview(uppercase: true, shifted: false) == "Q", "Letter preview")
        expect(SillKeyboardLayout.arrowLeft.preview(uppercase: false, shifted: false) == nil, "No navigation preview")
        for row in SillKeyboardLayout.rows {
            expect(!row.isEmpty, "Every keyboard row is non-empty")
            for key in row {
                expect(key.code > 0 && key.code < 256, "Keycode \(key.code) must map in xhci linux_to_hid")
                expect(key.weight > 0, "Key width weight must be positive")
            }
        }
        for arrow in [SillKeyboardLayout.arrowLeft, SillKeyboardLayout.arrowUp, SillKeyboardLayout.arrowDown, SillKeyboardLayout.arrowRight] {
            expect(arrow.code >= 103 && arrow.code <= 108, "Arrow keycode valid")
        }
        expect(SillKeyboardLayout.shortcuts.count == 10, "All 10 Sill shortcut pills exist")
        for sc in SillKeyboardLayout.shortcuts {
            expect(!sc.codes.isEmpty, "Shortcut \(sc.id) must emit at least one key")
            for code in sc.codes {
                expect(code > 0 && code < 256, "Shortcut code \(code) valid")
            }
        }
        #if LEGACY_ZHUYIN_KEYBOARD
        expect(SillKeyboardLayout.zhuyinMap.count == 41, "All 41 standard Taiwan Zhuyin keys mapped")
        expect(SillKeyboardLayout.zhuyinLegend(for: SillLinuxKey.q) == "ㄆ"
               && SillKeyboardLayout.zhuyinLegend(for: SillLinuxKey.one) == "ㄅ"
               && SillKeyboardLayout.zhuyinLegend(for: SillLinuxKey.slash) == "ㄥ",
               "Zhuyin legends match standard Apple Taiwan keyboard")
        expect(SillKeyboardInputMode.zhuyin != SillKeyboardInputMode.english, "Input modes distinguish Zhuyin and English")
        #endif

        // 2. Sticky modifiers, Caps Lock, hold-repeat, shortcut isolation, and releaseAll.
        var keyEvents: [(UInt16, Bool)] = []
        let kbd = SillKeyboardStateMachine { code, down in
            keyEvents.append((code, down))
        }
        expect(!kbd.displaysUppercaseLetters, "Lowercase by default")
        kbd.toggleModifier(SillLinuxKey.leftCmd)
        kbd.toggleModifier(SillLinuxKey.leftShift)
        expect(kbd.isShifted && kbd.displaysUppercaseLetters, "Shift shows uppercase letters")
        kbd.pressKey(SillLinuxKey.c)
        kbd.pressKey(SillLinuxKey.c) // duplicate press is ignored
        kbd.releaseKey(SillLinuxKey.c)
        expect(kbd.activeModifiers.isEmpty, "Sticky modifiers auto-release after standard key release")
        let expectedSeq: [(UInt16, Bool)] = [
            (SillLinuxKey.leftCmd, true),
            (SillLinuxKey.leftShift, true),
            (SillLinuxKey.c, true),
            (SillLinuxKey.c, false),
            (SillLinuxKey.leftShift, false),
            (SillLinuxKey.leftCmd, false),
        ]
        expect(keyEvents.count == expectedSeq.count, "Exact sticky chord event count")
        for (idx, pair) in expectedSeq.enumerated() {
            expect(keyEvents[idx].0 == pair.0 && keyEvents[idx].1 == pair.1, "Sequence step \(idx) matches")
        }

        // Caps Lock + Shift XOR capitalization.
        kbd.tapCapsLock()
        expect(kbd.capsLockOn && kbd.displaysUppercaseLetters, "Caps Lock enables uppercase display")
        kbd.toggleModifier(SillLinuxKey.leftShift)
        expect(!kbd.displaysUppercaseLetters, "Shift + Caps Lock shows lowercase")

        // Shortcut releases any sticky Shift/Cmd first and runs cleanly.
        keyEvents.removeAll()
        kbd.triggerShortcut([SillLinuxKey.leftCmd, SillLinuxKey.space])
        expect(kbd.activeModifiers.isEmpty, "Triggering shortcut clears stale sticky modifiers")
        expect(keyEvents.map(\.0) == [SillLinuxKey.leftShift, SillLinuxKey.leftCmd, SillLinuxKey.space, SillLinuxKey.space, SillLinuxKey.leftCmd],
               "Shortcut releases stale modifier before pressing Spotlight chord")
        expect(keyEvents.map(\.1) == [false, true, true, false, false], "Shortcut edges are properly paired")

        // releaseAll cleans up pressed keys and sticky modifiers.
        keyEvents.removeAll()
        kbd.toggleModifier(SillLinuxKey.leftCtrl)
        kbd.pressKey(SillLinuxKey.up)
        kbd.releaseAll()
        expect(kbd.pressedKeys.isEmpty && kbd.activeModifiers.isEmpty, "releaseAll clears held & sticky keys")
        expect(keyEvents.filter { !$0.1 }.count == 2, "releaseAll sends key-up for both Ctrl and Up")

        // 3. Touch mode persistence & SillTouchEngine in Trackpad mode.
        let suiteName = "com.henge.tests.sill.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        expect(TrackpadTouchMode.read(from: defaults) == .trackpad, "Default Sill touch mode is trackpad")
        TrackpadTouchMode.directPointer.save(to: defaults)
        expect(TrackpadTouchMode.read(from: defaults) == .directPointer, "Touch mode persists to UserDefaults")

        let viewSize = CGSize(width: 1000, height: 700)
        let clampedLow = SillTouchEngine.sensorPoint(location: CGPoint(x: -500, y: -500), in: viewSize)
        let clampedHigh = SillTouchEngine.sensorPoint(location: CGPoint(x: 5000, y: 5000), in: viewSize)
        expect(clampedLow.x == 0 && clampedLow.y == 0, "Sensor low bounds clamp to 0")
        expect(clampedHigh.x == SillTouchEngine.sensorW && clampedHigh.y == SillTouchEngine.sensorH, "Sensor high bounds clamp")

        func scrollTravel(_ mode: TrackpadTouchMode, _ count: Int, _ factor: Double, endY: CGFloat = 310) -> Int32 {
            let input = SillTouchEngine(mode: mode)
            func contacts(_ y: CGFloat) -> [SillTouchSample] {
                (0..<count).map { index in
                    let x = 440 + CGFloat(index) * 80
                    return SillTouchSample(token: index, location: CGPoint(x: x, y: y),
                                           previousLocation: CGPoint(x: x, y: 350), timestamp: 1.0)
                }
            }
            _ = input.touchesBegan(contacts(350), viewSize: viewSize, tapsClick: true, now: 1)
            let result = input.touchesMoved(contacts(endY), viewSize: viewSize, tapsClick: true,
                pointerSpeed: 1, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 1.02, scrollFactor: factor)
            for action in result.actions {
                if case let .hidTouch(_, 1, _, y, _) = action { return abs(y - Int32(SillTouchEngine.sensorH / 2)) }
            }
            return 0
        }
        for mode in [TrackpadTouchMode.directPointer, .trackpad] {
            let count = mode == .directPointer ? 1 : 2
            let tuned = SillTouchEngine.guestScroll(0.6, osName: "macOS 27.2")
            expect(scrollTravel(mode, count, tuned) < scrollTravel(mode, count, 0.6), "27.2 slows touch scrolling")
            expect(SillTouchEngine.guestScroll(0.6, osName: "macOS Sonoma 14.6.1") == 0.6, "Sonoma unchanged")
            let slow = scrollTravel(mode, count, 0.2)
            let normal = scrollTravel(mode, count, 0.6)
            let original = scrollTravel(mode, count, 1)
            expect(slow > 0 && slow < normal && normal < original, "Scroll speed increases with slider")
        }
        expect(scrollTravel(.trackpad, 1, 0.2) == scrollTravel(.trackpad, 1, 1), "Pointer speed stays independent")
        func sample(_ token: Int, _ y: CGFloat) -> SillTouchSample {
            let x = 440 + CGFloat(token) * 80
            return SillTouchSample(token: token, location: CGPoint(x: x, y: y),
                                   previousLocation: CGPoint(x: x, y: 350), timestamp: 1.0)
        }
        func hasClick(_ actions: [SillTouchAction]) -> Bool {
            actions.contains { action in
                switch action {
                case .mouseButton(_, true): return true
                case .absolutePointer(_, _, let buttons): return buttons != 0
                default: return false
                }
            }
        }
        for mode in [TrackpadTouchMode.trackpad, .directPointer] {
            for factor in [0.2, 0.6, 1.0] {
                let flick = scrollTravel(mode, 2, factor, endY: 10)
                let regular = scrollTravel(mode, 2, factor)
                expect(regular > 0 && flick > regular, "Longer swipes scroll further at every slider setting")
            }
            let input = SillTouchEngine(mode: mode)
            for _ in 0..<20 {
                _ = input.touchesBegan([sample(0, 350)], viewSize: viewSize, tapsClick: true, now: 1)
                let cancel = input.cancelAll(tsMs: 1020)
                expect(!hasClick(cancel.actions) && input.activeFingerCount == 0, "Cancel never clicks")
                expect(input.fireHoldTimer().isEmpty, "A stale hold timer never starts a drag")
            }
            _ = input.touchesBegan([sample(0, 350)], viewSize: viewSize, tapsClick: true, now: 1)
            let lift = input.touchesEnded([0], finalSamples: [sample(0, 280)], tapsClick: true, tsMs: 1050, now: 1.05)
            expect(!hasClick(lift.actions), "Motion reported only at lift is not a tap")
            _ = input.touchesBegan([sample(0, 350), sample(1, 350)], viewSize: viewSize, tapsClick: true, now: 2)
            _ = input.touchesMoved([sample(0, 344), sample(1, 344)], viewSize: viewSize, tapsClick: true,
                                   pointerSpeed: 1, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 2.02)
            let up = input.touchesEnded([0,1], tapsClick: true, tsMs: 2040, now: 2.04)
            expect(!hasClick(up.actions), "A short scroll must not produce a right click")
        }
        for mode in [TrackpadTouchMode.trackpad, .directPointer] {
            for y in [CGFloat(10), 350, 680] {
                let input = SillTouchEngine(mode: mode)
                let start = CGPoint(x: 440, y: y)
                let end = CGPoint(x: 440, y: y + 9)
                let down = SillTouchSample(token: 1, location: start, previousLocation: start, timestamp: 1)
                let move = SillTouchSample(token: 1, location: end, previousLocation: start, timestamp: 1.03)
                _ = input.touchesBegan([down], viewSize: viewSize, tapsClick: true, now: 1)
                _ = input.touchesMoved([move], viewSize: viewSize, tapsClick: true, pointerSpeed: 1,
                    scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 1.03)
                let release = input.touchesEnded([1], finalSamples: [move], tapsClick: true, tsMs: 1080, now: 1.08)
                expect(hasClick(release.actions), "A normal tap with 9pt drift still clicks")
                expect(input.activeFingerCount == 0, "No stuck contact")
            }
            let travel = scrollTravel(mode, 2, 1, endY: 10)
            expect(travel > 0 && travel <= 200, "Even a 340pt flick in 20ms stays within the sensor speed bound")
            let expected = SillTouchEngine.sensorPoint(location: CGPoint(x: 440, y: 342), in: viewSize)
            let gentle = scrollTravel(mode, 2, 1, endY: 342)
            expect(abs(gentle - (SillTouchEngine.sensorH / 2 - expected.y)) <= 1, "100% keeps normal travel 1:1")
        }

        // Two-finger swipes use the trackpad's sample clock in both modes.
        func movePair(_ engine: SillTouchEngine, _ contacts: [SillTouchSample], at t: Double,
                      factor: Double = 1, speed: Double = 0.3, reverse: Bool = false,
                      clicks: Bool = true, size: CGSize = CGSize(width: 1000, height: 700)) -> [SillTouchAction] {
            engine.touchesMoved(contacts, viewSize: size, tapsClick: clicks, pointerSpeed: 1,
                                scrollSpeed: speed, reverseScrolling: reverse,
                                frameTimestamp: t, scrollFactor: factor).actions
        }
        func ys(_ actions: [SillTouchAction], phase: Int32 = 1) -> [Int32] {
            actions.compactMap {
                if case let .hidTouch(_, p, _, y, _) = $0, p == phase { return y }
                return nil
            }
        }
        func two(_ y: CGFloat) -> [SillTouchSample] { [sample(0, y), sample(1, y)] }
        let middle = SillTouchEngine.sensorH / 2
        for mode in [TrackpadTouchMode.trackpad, .directPointer] {
            let input = SillTouchEngine(mode: mode)
            _ = input.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 1)
            expect(movePair(input, two(348), at: 1.01).isEmpty, "Tap jitter stays below the scroll threshold")
            let first = movePair(input, two(346), at: 1.02)
            let small = ys(first)
            expect(small.count == 2 && small[0] == small[1] && abs(middle - small[0] - 30) <= 1,
                   "A short swipe includes its initial travel and moves both contacts together")
            if mode == .directPointer {
                let target = SillTouchEngine.absolutePoint(location: CGPoint(x: 480, y: 350),
                                                          in: .zero, fallbackSize: viewSize)
                expect(first.first == .absolutePointer(x: target.x, y: target.y, buttons: 0),
                       "Target the app beneath the two fingers before the first scroll")
            }
            let partial = movePair(input, [sample(1, 338)], at: 1.04)
            let half = ys(partial)
            expect(half.count == 2 && half[0] == half[1] && abs(middle - half[0] - 59) <= 1,
                   "A lone update moves the pair by half the distance without a false pinch")
            expect(movePair(input, [sample(0, 338)], at: 1.04).isEmpty, "No second report with the same timestamp")
            expect(movePair(input, two(600), at: 1.03).isEmpty, "Stale samples cannot fling the page")
            let joined = ys(movePair(input, two(336), at: 1.06))
            expect(joined.count == 2 && abs(middle - joined[0] - 104) <= 2,
                   "Split samples and stale previousLocation do not lose or double-count travel")
            let reverse = ys(movePair(input, two(339), at: 1.07))
            expect(reverse.count == 2 && joined.count == 2 && reverse[0] > joined[0],
                   "A direction change takes effect in the very next frame")
            let end = input.touchesEnded([1], finalSamples: [sample(1, 50)], tapsClick: true, tsMs: 1080, now: 1.08)
            expect(ys(end.actions, phase: 2) == reverse && ys(end.actions).isEmpty,
                   "First lift releases both contacts at their last reported position")
            expect(input.fireHoldTimer().isEmpty && !input.directScrolling, "No stale hold or synthetic contact after lift")
            expect(movePair(input, [sample(0, 300)], at: 1.09).isEmpty, "Trailing finger cannot drag the pointer")
            _ = input.touchesBegan([sample(2, 300)], viewSize: viewSize, tapsClick: true, now: 1.10)
            let resumed = movePair(input, [sample(2, 306), sample(0, 306)], at: 1.12)
            expect(ys(resumed, phase: 0).count == 2 && ys(resumed).count == 2, "Replacing a finger starts a fresh pair")
            let cancel = input.cancelAll(tsMs: 1140)
            expect(ys(cancel.actions, phase: 2).count == 2 && !hasClick(cancel.actions), "Cancel releases the pair without clicking")
            _ = input.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 1)
            let missed = input.touchesEnded([0, 1], finalSamples: two(338), tapsClick: true, tsMs: 1020, now: 1.02)
            expect(!hasClick(missed.actions), "A quick swipe reported only on lift is not a right click")

            for hz in [30, 60, 120] {
                let slow = SillTouchEngine(mode: mode)
                _ = slow.touchesBegan(two(350), viewSize: viewSize, tapsClick: false, now: 1)
                var lastY = middle
                var continuous = true
                for frame in 1...hz {
                    let t = Double(frame) / Double(hz)
                    let positions = ys(movePair(slow, two(350 - 240 * CGFloat(t)), at: 1 + t, factor: 0.6, clicks: false))
                    if let y = positions.first {
                        continuous = continuous && positions.count == 2 && y < lastY
                        lastY = y
                    } else if frame > 2 { continuous = false }
                }
                expect(continuous && abs(middle - lastY - 1071) <= 2, "Slow travel is continuous and independent of sample rate")
                let compact = CGSize(width: 560, height: 240)
                let flick = SillTouchEngine(mode: mode)
                _ = flick.touchesBegan(two(220), viewSize: compact, tapsClick: true, now: 1)
                let jump = movePair(flick, two(5), at: 1 + 1 / Double(hz), speed: 1.5, reverse: true, size: compact)
                let downs = ys(jump, phase: 0), moves = ys(jump)
                expect(downs.count == 2 && moves.count == 2 && abs(downs[0] - moves[0]) <= 10000 / Int32(hz) + 1,
                       "Fast movement on a compact surface is bounded in guest coordinates")
                expect(downs.count == 2 && moves.count == 2 && (moves[0] > downs[0]) == (mode == .directPointer),
                       "Natural scrolling retains its direction")
            }
            let long = SillTouchEngine(mode: mode)
            _ = long.touchesBegan(two(665), viewSize: viewSize, tapsClick: true, now: 1)
            var moving = true
            var previousY = SillTouchEngine.sensorH
            for i in 1...60 {
                let points = ys(movePair(long, two(665 - CGFloat(i * 10)), at: 1 + Double(i) / 30))
                moving = moving && points.count == 2 && points[0] < previousY
                if let y = points.first { previousY = y }
            }
            expect(moving, "A long, slow drag still moves past the middle of the screen")
        }

        for mode in [TrackpadTouchMode.trackpad, .directPointer] {
            let login = SillTouchEngine(mode: mode)
            _ = login.touchesBegan([sample(0, 350)], viewSize: viewSize, tapsClick: true, now: 1)
            _ = login.fireHoldTimer()
            _ = movePair(login, [sample(0, 310)], at: 1.5)
            expect(login.hasMissingContact(in: [1]), "A lost contact is detected before a new tap")
            let reset = login.cancelAll(tsMs: 1550)
            expect(!hasClick(reset.actions) && login.activeFingerCount == 0, "Interrupting a drag only releases")
            expect(!login.directDragging && !login.holdingDrag, "Resume begins without a held button")
            _ = login.touchesBegan([sample(1, 350)], viewSize: viewSize, tapsClick: true, now: 2)
            expect(!login.hasMissingContact(in: [1]), "Fresh touch belongs to this session")
            for i in 1...12 {
                let jitter = movePair(login, [sample(1, i % 2 == 0 ? 352 : 348)], at: 2 + Double(i) / 100)
                expect(jitter.isEmpty, "Small stationary jitter produces no cursor motion or scrolling")
            }
            let tap = login.touchesEnded([1], tapsClick: true, tsMs: 2150, now: 2.15)
            expect(hasClick(tap.actions), "First tap after interrupted drag reaches the guest")
            let late = login.touchesEnded([0], tapsClick: true, tsMs: 2160, now: 2.16)
            expect(late.actions.isEmpty, "A late lift cannot click again")
        }
        let cursor = SillTouchEngine(mode: .trackpad)
        _ = cursor.touchesBegan([sample(0, 350)], viewSize: viewSize, tapsClick: true, now: 1)
        let motion = movePair(cursor, [sample(0, 339)], at: 1.03)
        let motionEnd = cursor.touchesEnded([0], tapsClick: true, tsMs: 1090, now: 1.09)
        expect(!ys(motion).isEmpty && !hasClick(motionEnd.actions), "Cursor motion cannot also click")
        _ = cursor.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 2)
        _ = movePair(cursor, two(320), at: 2.05)
        _ = cursor.touchesEnded([1], tapsClick: true, tsMs: 2080, now: 2.08)
        let fresh = movePair(cursor, [sample(0, 300)], at: 2.14)
        let tracking = movePair(cursor, [sample(0, 290)], at: 2.15)
        expect(ys(fresh, phase: 0).count == 1 && ys(tracking).count == 1, "Cursor can resume with one finger still down")
        let done = cursor.touchesEnded([0], tapsClick: true, tsMs: 2170, now: 2.17)
        expect(!hasClick(done.actions) && ys(done.actions, phase: 2).count == 1, "Resumed motion ends without clicking")

        // Tabletop trackpad. Keep two stable sensor contacts even when the
        // physical fingers are nearly aligned, one moves first or one exits.
        func deskPoint(_ id: Int, _ x: CGFloat, _ y: CGFloat, _ t: Double) -> SillTouchSample {
            let pt = CGPoint(x: x, y: y)
            return SillTouchSample(token: id, location: pt, previousLocation: pt, timestamp: t)
        }
        for hz in [30, 60, 120] {
            let pad = SillTouchEngine(mode: .trackpad)
            _ = pad.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 1, tabletop: true)
            let first = ys(movePair(pad, two(340), at: 1 + 1 / Double(hz), factor: 0.6))
            expect(first.count == 2 && first[0] == first[1] && first[0] < middle,
                   "Two coherent scroll contacts at \(hz) Hz")
            let edge = pad.touchesEnded([0], tapsClick: true, tsMs: 1050, now: 1.05, suppressTap: true)
            expect(ys(edge.actions, phase: 2).count == 2 && pad.activeFingerCount == 1 && !hasClick(edge.actions),
                   "Edge lift releases both guest contacts and keeps the remaining physical finger")
            _ = pad.touchesBegan([deskPoint(2, 521, 366, 1.07)], viewSize: viewSize,
                                 tapsClick: true, now: 1.07, tabletop: true)
            let again = movePair(pad, [deskPoint(1, 520, 328, 1.10), deskPoint(2, 521, 354, 1.10)], at: 1.10)
            let xs = again.compactMap { action -> Int32? in
                if case let .hidTouch(_, 1, x, _, _) = action { return x }
                return nil
            }
            let rejoined = ys(again)
            expect(xs.count == 2 && abs(xs[1] - xs[0]) >= 700 && rejoined[0] == rejoined[1],
                   "Staggered replacement fingers keep a stable span and immediately scroll")
            let back = ys(movePair(pad, [deskPoint(1, 520, 338, 1.12), deskPoint(2, 521, 364, 1.12)], at: 1.12))
            expect(back.count == 2 && rejoined.count == 2 && back[0] > rejoined[0],
                   "Direction reverses without momentum from the old pair")
            let stop = pad.touchesEnded([1, 2], tapsClick: true, tsMs: 1150, now: 1.15)
            expect(!hasClick(stop.actions) && pad.activeFingerCount == 0, "No click at the end of a rejoined scroll")
        }
        do {
            let pad = SillTouchEngine(mode: .trackpad)
            _ = pad.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 1, tabletop: true)
            let short = pad.touchesEnded([0, 1], finalSamples: two(320), tapsClick: true, tsMs: 1040,
                                         now: 1.04, scrollFactor: 0.4)
            let travel = ys(short.actions)
            expect(travel.count == 2 && middle - travel[0] > 0 && middle - travel[0] <= 100 &&
                   ys(short.actions, phase: 2).count == 2 && !hasClick(short.actions),
                   "Short parallel swipe with only a lift packet is bounded by the user's speed")
            _ = pad.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 2, tabletop: true)
            _ = pad.touchesEnded([1], tapsClick: true, tsMs: 2020, now: 2.02, suppressTap: true)
            let last = pad.touchesEnded([0], tapsClick: true, tsMs: 2040, now: 2.04)
            expect(!hasClick(last.actions), "Outside lift cannot produce a secondary click")
            _ = pad.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 3, tabletop: true)
            let tap = pad.touchesEnded([0, 1], finalSamples: two(349), tapsClick: true, tsMs: 3050, now: 3.05)
            expect(tap.actions.contains(.mouseButton(button: 1, down: true)) && ys(tap.actions).isEmpty,
                   "A normal tabletop two-finger tap still right-clicks")
            _ = pad.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 4, tabletop: true)
            let pinch = ys(movePair(pad, [sample(0, 330), sample(1, 370)], at: 4.02))
            expect(pinch.count == 2 && pinch[0] < middle && pinch[1] > middle, "A genuine pinch is preserved on the pad")
        }

        let zoom = SillTouchEngine(mode: .trackpad)
        _ = zoom.touchesBegan(two(350), viewSize: viewSize, tapsClick: true, now: 1)
        let spread = ys(movePair(zoom, [sample(0, 330), sample(1, 370)], at: 1.02))
        expect(spread.count == 2 && spread[0] < middle && spread[1] > middle, "Opposing fingers still pinch")
        let engine = SillTouchEngine(mode: .trackpad)
        // 1-finger quick tap -> left click.
        let b1 = engine.touchesBegan(
            [SillTouchSample(token: 1, location: CGPoint(x: 300, y: 300), previousLocation: CGPoint(x: 300, y: 300), timestamp: 1.0)],
            viewSize: viewSize, tapsClick: true, now: 1.0
        )
        expect(b1.armHoldTimer && !b1.cancelHoldTimer, "1-finger down arms hold drag timer")
        let e1 = engine.touchesEnded([1], tapsClick: true, tsMs: 1120, now: 1.12)
        expect(e1.cancelHoldTimer && e1.actions.contains(.mouseButton(button: 0, down: true)) && e1.actions.contains(.mouseButton(button: 0, down: false)),
               "Quick 1-finger tap clicks left button")

        // 2-finger quick tap -> right click.
        _ = engine.touchesBegan(
            [
                SillTouchSample(token: 1, location: CGPoint(x: 200, y: 200), previousLocation: CGPoint(x: 200, y: 200), timestamp: 2.0),
                SillTouchSample(token: 2, location: CGPoint(x: 240, y: 200), previousLocation: CGPoint(x: 240, y: 200), timestamp: 2.0),
            ],
            viewSize: viewSize, tapsClick: true, now: 2.0
        )
        let e2 = engine.touchesEnded([1, 2], tapsClick: true, tsMs: 2150, now: 2.15)
        expect(e2.actions.contains(.mouseButton(button: 1, down: true)) && e2.actions.contains(.mouseButton(button: 1, down: false)),
               "Quick 2-finger tap clicks right button")

        // 1-finger hold-drag + 2nd finger multi-touch handoff cancels drag safely.
        _ = engine.touchesBegan(
            [SillTouchSample(token: 10, location: CGPoint(x: 400, y: 300), previousLocation: CGPoint(x: 400, y: 300), timestamp: 3.0)],
            viewSize: viewSize, tapsClick: true, now: 3.0
        )
        let holdActs = engine.fireHoldTimer()
        expect(engine.holdingDrag && holdActs.count == 3 && holdActs.prefix(1).contains(where: {
            if case .hidTouch(_, 0, _, _, _) = $0 { return true }
            return false
        }) && Array(holdActs.suffix(2)) == [.mouseButton(button: 0, down: true), .hapticMedium], "Hold timer starts drag with haptic")
        let addSecond = engine.touchesBegan(
            [SillTouchSample(token: 11, location: CGPoint(x: 430, y: 300), previousLocation: CGPoint(x: 430, y: 300), timestamp: 3.5)],
            viewSize: viewSize, tapsClick: true, now: 3.5
        )
        expect(!engine.holdingDrag && addSecond.actions.contains(.mouseButton(button: 0, down: false)), "Second finger cancels hold drag cleanly")
        _ = engine.touchesEnded([10, 11], tapsClick: true, tsMs: 3600, now: 3.6)

        // 4-finger quick tap -> toggles HUD cleanly with ZERO stray mouse clicks (even if tapsClick is false).
        let fourDown = engine.touchesBegan(
            [
                SillTouchSample(token: 21, location: CGPoint(x: 100, y: 200), previousLocation: CGPoint(x: 100, y: 200), timestamp: 4.0),
                SillTouchSample(token: 22, location: CGPoint(x: 160, y: 200), previousLocation: CGPoint(x: 160, y: 200), timestamp: 4.0),
                SillTouchSample(token: 23, location: CGPoint(x: 220, y: 200), previousLocation: CGPoint(x: 220, y: 200), timestamp: 4.0),
                SillTouchSample(token: 24, location: CGPoint(x: 280, y: 200), previousLocation: CGPoint(x: 280, y: 200), timestamp: 4.0),
            ],
            viewSize: viewSize, tapsClick: false, now: 4.0
        )
        expect(fourDown.cancelHoldTimer && fourDown.armFourFingerHoldTimer, "4-finger tap cancels 1-finger hold and arms 4-finger hold")
        let fourUp = engine.touchesEnded([21, 22, 23, 24], tapsClick: false, tsMs: 4200, now: 4.2)
        expect(fourUp.actions.contains(.toggleHud), "4-finger quick tap emits toggleHud")
        expect(!fourUp.actions.contains(where: { if case .mouseButton = $0 { return true }; return false }),
               "4-finger tap never emits stray mouse button events")

        // 4-finger long press -> toggles HUD immediately when hold timer fires, and lift does NOT double-toggle.
        let fourHoldDown = engine.touchesBegan(
            [
                SillTouchSample(token: 25, location: CGPoint(x: 100, y: 200), previousLocation: CGPoint(x: 100, y: 200), timestamp: 4.4),
                SillTouchSample(token: 26, location: CGPoint(x: 160, y: 200), previousLocation: CGPoint(x: 160, y: 200), timestamp: 4.4),
                SillTouchSample(token: 27, location: CGPoint(x: 220, y: 200), previousLocation: CGPoint(x: 220, y: 200), timestamp: 4.4),
                SillTouchSample(token: 28, location: CGPoint(x: 280, y: 200), previousLocation: CGPoint(x: 280, y: 200), timestamp: 4.4),
            ],
            viewSize: viewSize, tapsClick: true, now: 4.4
        )
        expect(fourHoldDown.armFourFingerHoldTimer, "4-finger hold arms long-press HUD toggle")
        let fourHoldActs = engine.fireFourFingerHoldTimer()
        expect(fourHoldActs == [.hapticMedium, .toggleHud], "4-finger long press toggles HUD immediately with medium haptic")
        let fourHoldUp = engine.touchesEnded([25, 26, 27, 28], tapsClick: true, tsMs: 5100, now: 5.1)
        expect(!fourHoldUp.actions.contains(.toggleHud), "Lifting after 4-finger long press never double-toggles HUD")

        // 3-finger Mac-native drag in Trackpad mode: lifts HID touches, starts left drag after 5pt slop, survives early single-finger lift, releases on all up.
        let threeDown = engine.touchesBegan(
            [
                SillTouchSample(token: 61, location: CGPoint(x: 300, y: 300), previousLocation: CGPoint(x: 300, y: 300), timestamp: 6.0),
                SillTouchSample(token: 62, location: CGPoint(x: 340, y: 300), previousLocation: CGPoint(x: 340, y: 300), timestamp: 6.0),
                SillTouchSample(token: 63, location: CGPoint(x: 380, y: 300), previousLocation: CGPoint(x: 380, y: 300), timestamp: 6.0),
            ],
            viewSize: viewSize, tapsClick: false, now: 6.0
        )
        expect(engine.threeFingerTracking && !engine.threeFingerDragActive && !threeDown.actions.contains(where: { if case .hidTouch = $0 { return true }; return false }),
               "3 fingers enter tracking without emitting HID Mission Control contacts")
        let threeSmallMove = engine.touchesMoved(
            [
                SillTouchSample(token: 61, location: CGPoint(x: 302, y: 300), previousLocation: CGPoint(x: 300, y: 300), timestamp: 6.02),
                SillTouchSample(token: 62, location: CGPoint(x: 342, y: 300), previousLocation: CGPoint(x: 340, y: 300), timestamp: 6.02),
                SillTouchSample(token: 63, location: CGPoint(x: 382, y: 300), previousLocation: CGPoint(x: 380, y: 300), timestamp: 6.02),
            ],
            viewSize: viewSize, tapsClick: false, pointerSpeed: 1.0, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 6.02
        )
        expect(!engine.threeFingerDragActive && threeSmallMove.actions.isEmpty, "Micro jitter below 5pt slop does not grab yet")
        let threeDragMove = engine.touchesMoved(
            [
                SillTouchSample(token: 61, location: CGPoint(x: 312, y: 306), previousLocation: CGPoint(x: 302, y: 300), timestamp: 6.04),
                SillTouchSample(token: 62, location: CGPoint(x: 352, y: 306), previousLocation: CGPoint(x: 342, y: 300), timestamp: 6.04),
                SillTouchSample(token: 63, location: CGPoint(x: 392, y: 306), previousLocation: CGPoint(x: 382, y: 300), timestamp: 6.04),
            ],
            viewSize: viewSize, tapsClick: false, pointerSpeed: 1.0, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 6.04
        )
        expect(engine.threeFingerDragActive && threeDragMove.actions.contains(.mouseButton(button: 0, down: true)) && threeDragMove.actions.contains(.mouseMove(dx: 14, dy: 8)),
               "3-finger move past slop starts left drag and moves cursor smoothly")
        let partialLift = engine.touchesEnded([63], tapsClick: false, tsMs: 6080, now: 6.08)
        expect(!partialLift.actions.contains(.mouseButton(button: 0, down: false)) && engine.threeFingerDragActive,
               "Lifting 1 of 3 fingers keeps drag alive until gesture finishes")
        let threeEnd = engine.touchesEnded([61, 62], tapsClick: false, tsMs: 6120, now: 6.12)
        expect(!engine.threeFingerDragActive && threeEnd.actions.contains(.mouseButton(button: 0, down: false)),
               "3-finger drag releases left button cleanly when all fingers lift")

        // 4. Direct Touch Pointer mode (Sill full-screen style): Port 3 USB absolute pointer + synthetic MT2 scroll.
        let screenRect = CGRect(x: 100, y: 50, width: 800, height: 600)
        for size in [CGSize(width: 960, height: 1320), CGSize(width: 800, height: 1300), CGSize(width: 1000, height: 1200)] {
            let frame = SessionHUDPolicy.tableScreen(full: size, aspect: 1920.0 / 1320.0)
            expect(frame.minY >= 5 && frame.minX >= 5, "Desk display leaves space for its outside rim")
            expect(frame.maxY <= size.height / 2, "Display stays above keyboard and trackpad")
            expect(abs(frame.midX - size.width / 2) < 0.01, "Centered horizontally")
            expect(abs(frame.width / frame.height - 1920.0 / 1320.0) < 0.001, "No distortion")
        }
        // The deck and touch region must follow the guest's selected aspect.
        let duoOpen = CGSize(width: 890, height: 626)
        let duoFolded = CGSize(width: 626, height: 890)
        for (w, h) in [(2670, 1878), (1602, 1128), (1336, 940), (1920, 1320), (2752, 2064), (2622, 1206), (900, 1200)] {
            let aspect = CGFloat(w) / CGFloat(h)
            let open = SessionHUDPolicy.openScreen(full: duoOpen, aspect: aspect)
            let desk = SessionHUDPolicy.tableScreen(full: duoFolded, aspect: aspect)
            expect(desk.minY >= 5 && desk.maxY <= duoFolded.height / 2 - 5, "Display above hinge")
            expect(desk.minX >= 5 && desk.maxX <= duoFolded.width - 5, "Display inside metal rim")
            let top = CGSize(width: duoFolded.width, height: duoFolded.height / 2)
            let fit = SessionHUDPolicy.openScreen(full: top, aspect: aspect)
            let old = min(fit.height, (top.width - 22) / aspect, top.height - 22)
            expect(desk.height > old && desk.width > old * aspect, "Desk uses the former black inset")
            expect(desk.width <= old * aspect + 12.001 && desk.height <= old + 12.001, "Keep silver frame within original bounds")
            for viewport in [open, desk] {
                expect(abs(viewport.width / viewport.height - aspect) < 0.001, "Preset preserves guest aspect")
                let center = SillTouchEngine.absolutePoint(location: CGPoint(x: viewport.midX, y: viewport.midY),
                                                           in: viewport, fallbackSize: duoOpen)
                expect(abs(Int(center.x) - 16384) <= 1 && abs(Int(center.y) - 16384) <= 1, "Preset touch center")
            }
        }
        let ratio: CGFloat = 1920.0 / 1320.0
        for width in [CGFloat(420), 480, 560, 660, 760, 960] {
            for shape in [CGFloat(1.38), ratio, 1.53] {
                let open = CGSize(width: width * shape, height: width)
                let fit = SessionHUDPolicy.openScreen(full: open, aspect: ratio)
                let radius = min(CGFloat(64), width * 0.13)
                let cornerDistance = hypot(max(0, radius - fit.minX), max(0, radius - fit.minY))
                expect(cornerDistance <= radius, "All four centered corners clear the estimated curve")
                expect(abs(fit.midX - open.width / 2) < 0.001 && abs(fit.midY - open.height / 2) < 0.001, "Centered open desktop")
                expect(abs(fit.width / fit.height - ratio) < 0.001, "No stretching in open fit")
                expect(fit.width >= min(open.width, open.height * ratio) * 0.91, "Keep narrow margins")
                let folded = CGSize(width: width, height: width * shape)
                let screen = SessionHUDPolicy.tableScreen(full: folded, aspect: ratio)
                let lower = CGSize(width: width, height: folded.height / 2)
                expect(screen.maxY + 5 <= lower.height && screen.minY >= 5, "Rim clears the hinge")
                for viewport in [fit, screen] {
                    let end = SillTouchEngine.absolutePoint(location: CGPoint(x: viewport.maxX, y: viewport.maxY),
                                                           in: viewport, fallbackSize: open)
                    let start = SillTouchEngine.absolutePoint(location: viewport.origin, in: viewport, fallbackSize: open)
                    expect(start.x == 0 && start.y == 0 && end.x == 32767 && end.y == 32767, "Touch spans the visible image")
                }
                for bottom in [CGFloat(0), 21, 34] {
                    let deck = SessionHUDPolicy.NotebookDeck(size: lower, bottom: bottom)
                    expect(deck.keyboard.maxY < deck.trackpad.minY, "No keyboard and trackpad overlap")
                    expect(deck.trackpad.maxY <= lower.height - bottom + 0.01, "Trackpad clears the home indicator")
                    expect(abs(deck.trackpad.midX - width / 2) < 0.01, "Trackpad centered")
                    expect(deck.keyboard.width > width * 0.9 && deck.trackpad.height > 82, "Usable keyboard and trackpad")
                }
            }
        }
        for width in [CGFloat(420), 660, 960] {
            let reference = CGSize(width: width * ratio, height: width)
            let deck = SessionHUDPolicy.NotebookDeck(size: CGSize(width: width, height: reference.width / 2), bottom: 21)
            let pad = SessionHUDPolicy.NotebookInput(size: deck.trackpad.size, reference: reference)
            let center = CGPoint(x: pad.size.width / 2, y: pad.size.height / 2)
            expect(deck.trackpad.minY - deck.keyboard.maxY >= 11.99, "Neutral gap below keyboard")
            expect(!pad.contains(CGPoint(x: center.x, y: -1), starting: false), "Top rejects outside lifts")
            expect(!pad.contains(CGPoint(x: center.x, y: 4), starting: true), "Top guard rejects accidental touches")
            expect(pad.contains(CGPoint(x: center.x, y: 4), starting: false), "An existing drag may reach the border")
            expect(!pad.contains(.zero, starting: false), "Rounded corner is inactive")
            expect(!pad.contains(CGPoint(x: pad.size.width + 1, y: center.y), starting: false), "Side rejects outside lifts")
            let edge = CGPoint(x: pad.size.width + 12, y: -8)
            expect(!pad.contains(edge, starting: true), "Cannot start in extension")
            expect(pad.captured(edge) == edge, "Continue upward and sideways past corner")
            let limit = pad.captured(CGPoint(x: pad.size.width + 50, y: -40))
            expect(deck.trackpad.minY + limit.y > deck.keyboard.maxY, "Never extend into keys")
            expect(limit.x == pad.size.width + 22, "Bound lateral travel")
            expect(pad.captured(CGPoint(x: center.x, y: -30)).x == center.x, "Slide along upper limit")
            expect(pad.captured(center) == center, "Return from edge without a new contact")
            expect(pad.contains(center, starting: true), "Guard leaves the pad usable")
            for delta in [CGPoint(x: 30, y: 0), CGPoint(x: -20, y: 15), CGPoint(x: 0, y: -24)] {
                let p = CGPoint(x: center.x + delta.x, y: center.y + delta.y)
                let expected = CGPoint(x: reference.width / 2 + delta.x, y: reference.height / 2 + delta.y)
                let desk = SillTouchEngine.sensorPoint(location: pad.mapped(p), in: reference)
                let open = SillTouchEngine.sensorPoint(location: expected, in: reference)
                expect(desk == open, "Same physical motion on small and full trackpads")
            }
        }
        let panel = CGRect(x: 40, y: 12, width: 960, height: 660)
        for (x, y) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
            let pt = CGPoint(x: panel.minX + CGFloat(x) * panel.width, y: panel.minY + CGFloat(y) * panel.height)
            let mapped = SillTouchEngine.absolutePoint(location: pt, in: panel, fallbackSize: viewSize)
            expect(mapped.x == Int32(x * 32767) && mapped.y == Int32(y * 32767), "Duo screen corner")
        }
        let mappedMid = SillTouchEngine.absolutePoint(location: CGPoint(x: 500, y: 350), in: screenRect, fallbackSize: viewSize)
        expect(mappedMid.x == 16384 && mappedMid.y == 16384, "screenRect center maps accurately to 0...32767 midpoint")

        let direct = SillTouchEngine(mode: .directPointer)
        // 1-finger tap -> left click at touched absolute position.
        let db = direct.touchesBegan(
            [SillTouchSample(token: 31, location: CGPoint(x: 500, y: 350), previousLocation: CGPoint(x: 500, y: 350), timestamp: 7.0)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, now: 7.0
        )
        expect(db.armHoldTimer && db.actions == [.absolutePointer(x: 16384, y: 16384, buttons: 0)],
               "Direct touch moves Port 3 absolute pointer on finger down")
        let de = direct.touchesEnded([31], tapsClick: true, tsMs: 7120, now: 7.12)
        expect(de.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 1)) && de.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 0)),
               "Direct touch quick tap left-clicks at touched macOS pixel")

        // 1-finger long-press without move -> right-click upon release.
        _ = direct.touchesBegan(
            [SillTouchSample(token: 32, location: CGPoint(x: 500, y: 350), previousLocation: CGPoint(x: 500, y: 350), timestamp: 8.0)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, now: 8.0
        )
        let holdDirect = direct.fireHoldTimer()
        expect(direct.directHeld && holdDirect == [.hapticMedium], "Direct long press arms right-click / drag with medium haptic")
        let rightClickEnd = direct.touchesEnded([32], tapsClick: true, tsMs: 8500, now: 8.5)
        expect(rightClickEnd.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 2)) && rightClickEnd.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 0)),
               "Lifting stationary long press sends right-click at anchor point")

        // 1-finger long-press + move -> 1:1 absolute drag.
        _ = direct.touchesBegan(
            [SillTouchSample(token: 33, location: CGPoint(x: 500, y: 350), previousLocation: CGPoint(x: 500, y: 350), timestamp: 9.0)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, now: 9.0
        )
        _ = direct.fireHoldTimer()
        let dragMove = direct.touchesMoved(
            [SillTouchSample(token: 33, location: CGPoint(x: 900, y: 350), previousLocation: CGPoint(x: 500, y: 350), timestamp: 9.45)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, pointerSpeed: 1.0, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 9.45
        )
        expect(direct.directDragging && dragMove.actions == [.absolutePointer(x: 16384, y: 16384, buttons: 1), .absolutePointer(x: 32767, y: 16384, buttons: 1)],
               "Moving after long press presses left button at anchor and drags 1:1 to destination")
        let dragEnd = direct.touchesEnded([33], tapsClick: true, tsMs: 9600, now: 9.6)
        expect(!direct.directDragging && dragEnd.actions.contains(.absolutePointer(x: 32767, y: 16384, buttons: 0)),
               "Lifting direct drag releases left button at final position")

        // 1-finger swipe past slop without long press -> synthetic 2-finger Magic Trackpad 2 scroll + lift (never clicks).
        _ = direct.touchesBegan(
            [SillTouchSample(token: 34, location: CGPoint(x: 500, y: 350), previousLocation: CGPoint(x: 500, y: 350), timestamp: 10.0)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, now: 10.0
        )
        let scrollSwipe = direct.touchesMoved(
            [SillTouchSample(token: 34, location: CGPoint(x: 500, y: 320), previousLocation: CGPoint(x: 500, y: 350), timestamp: 10.04)],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, pointerSpeed: 1.0, scrollSpeed: 0.3, reverseScrolling: false, frameTimestamp: 10.04
        )
        expect(direct.directScrolling
               && scrollSwipe.actions.contains(where: { if case .hidTouch(id: 9, phase: 0, x: _, y: _, tsMs: _) = $0 { return true }; return false })
               && scrollSwipe.actions.contains(where: { if case .hidTouch(id: 10, phase: 1, x: _, y: _, tsMs: _) = $0 { return true }; return false }),
               "1-finger swipe in direct mode drives smooth synthetic 2-finger Magic Trackpad 2 scrolling")
        let swipeUp = direct.touchesEnded([34], tapsClick: true, tsMs: 10200, now: 10.2)
        let lifts = scrollSwipe.actions.compactMap { action -> SillTouchAction? in
            guard case let .hidTouch(id, 1, x, y, _) = action else { return nil }
            return .hidTouch(id: id, phase: 2, x: x, y: y, tsMs: 10200)
        }
        expect(!direct.directScrolling && lifts.count == 2
               && lifts.allSatisfy { swipeUp.actions.contains($0) }
               && swipeUp.actions.contains(.hidTouchFrame(tsMs: 10200))
               && !swipeUp.actions.contains(where: { if case .absolutePointer(_, _, buttons: 1) = $0 { return true }; return false }),
               "Ending swipe lifts synthetic scroll contacts cleanly without stray click")

        // 2-finger quick tap -> right-click at midpoint.
        _ = direct.touchesBegan(
            [
                SillTouchSample(token: 41, location: CGPoint(x: 100, y: 50), previousLocation: CGPoint(x: 100, y: 50), timestamp: 11.0),
                SillTouchSample(token: 42, location: CGPoint(x: 900, y: 650), previousLocation: CGPoint(x: 900, y: 650), timestamp: 11.0),
            ],
            viewSize: viewSize, screenRect: screenRect, tapsClick: true, now: 11.0
        )
        let twoTapDirect = direct.touchesEnded([41, 42], tapsClick: true, tsMs: 11120, now: 11.12)
        expect(twoTapDirect.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 2)) && twoTapDirect.actions.contains(.absolutePointer(x: 16384, y: 16384, buttons: 0)),
               "2-finger tap in direct mode right-clicks at midpoint")

        // 5. SessionHUDPolicy hide, reveal, and 4-finger toggle rules.
        var hidden = false
        var kb: SessionHUDPolicy.KeyboardPresentation = .sill
        SessionHUDPolicy.hideControls(controlsHidden: &hidden, keyboard: &kb)
        expect(hidden && kb == .none, "Hiding controls dismisses active Sill keyboard")

        var revealHint = true
        SessionHUDPolicy.revealControls(controlsHidden: &hidden, showRevealHint: &revealHint)
        expect(!hidden && !revealHint, "Reveal shows HUD and clears the reveal hint banner")

        kb = .sill
        revealHint = true
        let hidByToggle = SessionHUDPolicy.toggleControls(controlsHidden: &hidden, keyboard: &kb, showRevealHint: &revealHint)
        expect(hidByToggle && kb == .none && !revealHint, "4-finger toggle hides visible HUD and dismisses keyboard")
        let shownByToggle = SessionHUDPolicy.toggleControls(controlsHidden: &hidden, keyboard: &kb, showRevealHint: &revealHint)
        expect(!shownByToggle && !hidden, "Second 4-finger toggle reveals hidden HUD")

        precondition(failed.isEmpty, failed.joined(separator: " | "))
        print("Sill controls: \(checks) checks passed")
    }
}
