# iDream v0.0.3 · Duo build 253

- The tabletop trackpad is wider and reaches closer to the keyboard. Gestures that start on the pad can continue beyond its sides. Lifting a finger outside suppresses a click while retaining the other contact. The silver top fills the side margins without stretching the guest or changing the keyboard layout.
- Open the slider button beside the pad where space permits, **Details → Rolagem por toque**, or **iPhone Duo · Experimental**. The existing speed setting is preserved. The new vertical glide defaults to 55%. Set it to 0% for native macOS momentum alone. Reduce Motion also disables the extra glide.
- Sustained vertical swipes ease to rest using the same two virtual contacts. A new touch interrupts the glide. The one-finger direct touch path bounds extreme input bursts. Single-finger trackpad motion still controls the pointer.
- USB reconfiguration preserves fingers still moving without replaying old clicks. Keyboard and trackpad input queues no longer wait on guest memory transfers under the same queue lock. The camera creates its graphics context on first use. Interrupted virtual key presses release cleanly.
- Device testing is still needed for login responsiveness and actual scrolling in macOS apps. Shut down the guest and back up your VM before upgrading. Saved sessions are build-specific. This test IPA requires signing. The inherited guest boot policy can weaken code signing checks in the virtual Mac. Use trusted software only.

Apple references include [iPadOS pointer gestures](https://developer.apple.com/videos/play/wwdc2020/10093/), [scroll deceleration](https://developer.apple.com/documentation/uikit/uiscrollview/decelerationrate-swift.property) and [macOS momentum](https://developer.apple.com/documentation/appkit/nsevent/momentumphase).

[Corresponding source for build 253](https://github.com/diegocbv11/iDreamtest/tree/a9d9747889431032f049d73c15bd91b7e171b962)
