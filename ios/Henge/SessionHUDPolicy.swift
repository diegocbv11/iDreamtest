import Foundation

/// Policy for floating capsule HUD visibility and 4-finger toggle gestures.
enum SessionHUDPolicy {
    static let openFitKey = "duo.openFullDesktop"

    // Largest centered desktop inside an estimated rounded phone outline.
    // Natural letterboxing already protects the corners on wider displays.
    static func openScreen(full: CGSize, aspect: CGFloat) -> CGRect {
        let radius = min(64, min(full.width, full.height) * 0.13)
        let limit = min(full.height, full.width / aspect)
        var low: CGFloat = 0
        var high = limit
        for _ in 0..<14 {
            let h = (low + high) / 2
            let dx = max(0, radius - (full.width - h * aspect) / 2)
            let dy = max(0, radius - (full.height - h) / 2)
            if dx * dx + dy * dy <= radius * radius { low = h } else { high = h }
        }
        let h = max(1, low - 2)
        return CGRect(x: (full.width - h * aspect) / 2, y: (full.height - h) / 2,
                      width: h * aspect, height: h)
    }

    static let tableRim: CGFloat = 3

    static func tableScreen(full: CGSize, aspect: CGFloat) -> CGRect {
        let half = CGSize(width: full.width, height: full.height / 2)
        let fit = openScreen(full: half, aspect: aspect)
        // Reclaim the former six-point black inset on each side. Fit the
        // entire desktop inside the silver rim without scaling either axis independently.
        let inset = 2 * (tableRim + 6 + 2)
        let original = min(fit.height, (half.width - inset) / aspect, half.height - inset)
        let h = max(1, original + min(12, 12 / aspect))
        return CGRect(x: (half.width - h * aspect) / 2, y: (half.height - h) / 2,
                      width: h * aspect, height: h)
    }

    // Keep the small pad's physical hit area independent of its HID scale.
    // Translate, never stretch: a point of travel equals one point on the
    // unfolded landscape screen, including tap slop and two-finger motion.
    struct NotebookInput {
        let size: CGSize
        let reference: CGSize

        func contains(_ point: CGPoint, starting: Bool) -> Bool {
            let inset: CGFloat = starting ? 3 : 0
            let radius = min(13, size.height * 0.1)
            let x = min(point.x, size.width - point.x)
            let y = min(point.y, size.height - point.y)
            guard x >= inset, y >= inset, !starting || point.y >= 6 else { return false }
            return hypot(max(0, radius - x), max(0, radius - y)) <= max(0, radius - inset)
        }

        // A touch must start inside the pad. UIKit keeps that touch on its
        // original view, so crossing a key during a drag cannot type it.
        // Leave equal headroom for vertical swipes, including at the bottom.
        func captured(_ point: CGPoint) -> CGPoint {
            let side = max(22, (reference.height - size.width) / 2)
            let reach = min(96, max(32, size.height * 0.45))
            return CGPoint(x: min(size.width + side, max(-side, point.x)),
                           y: min(size.height + reach, max(-reach, point.y)))
        }

        func mapped(_ point: CGPoint) -> CGPoint {
            let point = captured(point)
            return CGPoint(x: point.x + (reference.width - size.width) / 2,
                    y: point.y + (reference.height - size.height) / 2)
        }
    }

    struct NotebookDeck {
        let keyboard: CGRect
        let trackpad: CGRect

        init(size: CGSize, bottom: CGFloat) {
            let width = size.width
            let gap = max(6, min(12, width * 0.016))
            let separation = max(12, gap)
            let usable = max(1, size.height - max(bottom, gap) - gap - separation)
            let keys = min(usable * 0.61, width * 0.40)
            let side = max(8, width * 0.028)
            keyboard = CGRect(x: side, y: gap, width: width - 2 * side, height: keys)
            let height = min(usable - keys, width * 0.38)
            // Grow the pad into the spare palm rests, keeping the key bed and
            // home-indicator clearance unchanged. Starts still have a 6 pt guard.
            let w = min(width * 0.82, max(width * 0.72, height * 2.15))
            let extra = min(6, separation / 2)
            trackpad = CGRect(x: (width - w) / 2, y: keys + gap + separation + (usable - keys - height) / 2 - extra,
                              width: w, height: height + extra)
        }
    }

    enum KeyboardPresentation: Equatable {
        case none
        case sill
        case systemIME
    }

    /// Hides the HUD and dismisses any active virtual keyboard cleanly.
    static func hideControls(
        controlsHidden: inout Bool,
        keyboard: inout KeyboardPresentation
    ) {
        controlsHidden = true
        keyboard = .none
    }

    /// Reveals the HUD from a reveal gesture and clears the one-shot hint banner.
    static func revealControls(
        controlsHidden: inout Bool,
        showRevealHint: inout Bool
    ) {
        controlsHidden = false
        showRevealHint = false
    }

    /// Toggles HUD visibility (4-finger tap or 4-finger long press), dismissing any active virtual keyboard when hiding.
    /// Returns the updated `controlsHidden` flag.
    @discardableResult
    static func toggleControls(
        controlsHidden: inout Bool,
        keyboard: inout KeyboardPresentation,
        showRevealHint: inout Bool
    ) -> Bool {
        controlsHidden.toggle()
        showRevealHint = false
        if controlsHidden {
            keyboard = .none
        }
        return controlsHidden
    }
}

/// Persist one selection so two launchers can never compete for the same tap.
enum DuoKeyboardMode: String, CaseIterable {
    static let key = "duo.keyboardMode"
    case off, fields, floating

    // A boot-scoped preference, independent of keyboard visibility and the
    // app's stored input mode. Hiding the button must not change the pointer.
    func usesSessionTouch(phone: Bool, docked: Bool) -> Bool {
        self == .floating && phone && !docked
    }

    func input(phone: Bool, docked: Bool, saved: TrackpadTouchMode,
               choice: TrackpadTouchMode?) -> TrackpadTouchMode {
        usesSessionTouch(phone: phone, docked: docked) ? (choice ?? .directPointer) : saved
    }

    func available(phone: Bool, docked: Bool, running: Bool, availableForInput: Bool,
                   keyboard: SessionHUDPolicy.KeyboardPresentation) -> DuoKeyboardMode {
        guard phone && !docked && running && availableForInput else { return .off }
        return keyboard == .none || self == .floating ? self : .off
    }
}

/// Save relative coordinates only on drop, so folding, rotating and zooming
/// cannot leave the launcher out of reach. The default follows the visible Dock.
struct DuoButtonBounds {
    let limits: CGRect
    let home: CGPoint

    init(area: CGRect, screen: CGRect) {
        let dx = min(area.width / 2, 31)
        let dy = min(area.height / 2, 26)
        let box = CGRect(x: area.minX + dx, y: area.minY + dy, width: max(0, area.width - 2*dx),
                         height: max(0, area.height - 2*dy))
        limits = box
        let visible = screen.intersection(area)
        let frame = visible.isEmpty ? area : visible
        home = CGPoint(x: max(box.minX, min(box.maxX, frame.maxX - max(30, frame.width * 0.053))),
                       y: max(box.minY, min(box.maxY, frame.maxY - max(26, frame.height * 0.04))))
    }

    func point(x: Double, y: Double) -> CGPoint {
        guard (0...1).contains(x), (0...1).contains(y) else { return home }
        return CGPoint(x: limits.minX + limits.width * x, y: limits.minY + limits.height * y)
    }

    func moved(_ origin: CGPoint, by delta: CGSize) -> CGPoint {
        CGPoint(x: max(limits.minX, min(limits.maxX, origin.x + delta.width)),
                y: max(limits.minY, min(limits.maxY, origin.y + delta.height)))
    }

    func unit(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - limits.minX) / max(1, limits.width),
                y: (point.y - limits.minY) / max(1, limits.height))
    }
}

/// Only the Duo's cover forces the floating control off. Portrait uses the
/// whole space below the shortcuts, regardless of the compact trackpad option.
struct DuoLayout {
    let cover: Bool
    let portrait: Bool

    init(size: CGSize, duo: Bool, closed: Bool, table: Bool, zoom: Bool) {
        cover = !table && (closed || (duo && min(size.width, size.height) < 500))
        portrait = (duo || closed) && !table && !zoom && size.height >= size.width
    }

    var pinBar: Bool { portrait || cover }

    static func keyboardRect(size: CGSize, toolbarY: CGFloat) -> CGRect {
        let start = toolbarY + 54 + 6
        return CGRect(x: 0, y: start, width: size.width, height: max(1, size.height - start))
    }

    // Only the two top corners change. Leave the guest's aspect, touch
    // transform, lower corners and single-point keyline unchanged.
    static func topRadius(width: CGFloat) -> CGFloat {
        min(12, max(9, width * 0.018))
    }

    static func shellRadius(screen: CGRect) -> CGFloat {
        min(52, topRadius(width: screen.width) + 3 * min(screen.minX, screen.minY))
    }
}

/// Exact space taken up by the two rows of shortcuts, Compose and five key rows.
struct DuoKeyRows {
    let scale: CGFloat
    let gap: CGFloat
    let bottom: CGFloat
    let spacing: CGFloat
    let height: CGFloat

    init(size: CGSize, safeBottom: CGFloat, composing: Bool, labelScale: Double) {
        scale = max(0.78, min(1.18, min(1.1, size.width / 420) * CGFloat(labelScale)))
        gap = max(4, 6 * scale)
        spacing = max(3.5, 4 * scale)
        bottom = max(8, safeBottom)
        let toolbar = 26 + 4 + max(24 * scale, 22) + 2
        let reserved = 7 + bottom + toolbar + gap + (composing ? 30 + gap : 0)
        height = max(1, (size.height - reserved - 4 * spacing) / 5)
    }
}
