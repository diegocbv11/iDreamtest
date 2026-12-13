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

    static func tableScreen(full: CGSize, aspect: CGFloat) -> CGRect {
        let half = CGSize(width: full.width, height: full.height / 2)
        let fit = openScreen(full: half, aspect: aspect)
        // Keep the square guest image inside the curved metal rim.
        let h = min(fit.height, (half.width - 22) / aspect, half.height - 22)
        return CGRect(x: (half.width - h * aspect) / 2, y: (half.height - h) / 2,
                      width: h * aspect, height: h)
    }

    struct NotebookDeck {
        let keyboard: CGRect
        let trackpad: CGRect

        init(size: CGSize, bottom: CGFloat) {
            let width = size.width
            let gap = max(6, min(12, width * 0.016))
            let usable = max(1, size.height - max(bottom, gap) - gap * 2)
            let keys = min(usable * 0.63, width * 0.40)
            let side = max(8, width * 0.028)
            keyboard = CGRect(x: side, y: gap, width: width - 2 * side, height: keys)
            let height = min(usable - keys, width * 0.36)
            let w = min(width * 0.68, max(width * 0.48, height * 1.86))
            trackpad = CGRect(x: (width - w) / 2, y: keys + 2 * gap + (usable - keys - height) / 2,
                              width: w, height: height)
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
