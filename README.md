**[Download iDreamtest for iOS · Build 254 (.ipa, 13.6 MB)](https://raw.githubusercontent.com/diegocbv11/iDreamtest/1284ae0094db55b7dbe9edc6271ff4521a55c211/iDream.ipa)** · [Source code](https://github.com/diegocbv11/iDreamtest/tree/v0.0.3-build254) · [Installation and JIT guide](https://github.com/diegocbv11/iDreamtest/blob/v0.0.3-build254/README.md#installation--download)

Build 254 is the stable reference for the Duo edition of [Jacob Salih’s iDream v0.0.3](https://github.com/JacobSalih/iDream/releases/tag/v0.0.3). This release preserves the original IPA tested with macOS Sonoma. These notes cover the changes since public build 218 and the keyboard, display and performance features carried forward into this release.

**Before updating**, shut down macOS completely and back up your virtual Mac. Saved sessions are build-specific. Keep your existing app installed and use the same signing team and bundle identifier (`com.henge.app`) when upgrading. Sign and sideload the IPA with your usual tool. The source archives are for developers.

### Table Mode and display

- On compatible foldable devices running iOS 27.1 or later, Table Mode places the desktop on the upper screen and a compact five-row keyboard above a separate trackpad on the lower screen. Unfolding restores the regular controls.
- The upper screen keeps its proportions when the keyboard opens or closes. Silver side panels fill the unused space. A one-point black rim separates the desktop from the silver frame without covering the menu bar or changing touch coordinates.
- The floating toolbar stays out of the way while the tabletop keyboard is visible. Tap with four fingers to switch between the keyboard and session controls.
- On the open screen, choose the original fit or keep all four desktop corners visible. A compact trackpad and a hidden toolbar at startup are also available.
- The upstream display presets, Retina scaling, custom sizes and external display support remain available. For the earlier Duo desktop size, select **Custom Resolution**, enter **1920 × 1320** and restart the virtual Mac.

### Scrolling and pointer control

- Two fingers now reach the virtual USB trackpad together from the first movement through release. Short parallel swipes register earlier. A slight difference in when the fingers land is less likely to trigger a pinch or interrupt a downward scroll.
- When iOS delivers touch events unevenly, iDream can use a real intermediate sample to fill a short gap. Long vertical swipes ease into the sensor boundary so the two contacts stay together and can reverse direction immediately.
- The tabletop trackpad has a wider active area. A drag that starts on the pad can continue beyond its edge toward the keyboard or sides. Lifting outside suppresses an accidental click. Replacing a finger can restart the gesture.
- **Speed and inertia both start at 50%**, including after an upgrade to the new scale. Adjust each in one-percentage-point steps. Speed runs from 1% to 100%. Inertia runs from 0% to 100%. A sustained swipe glides to a stop, and a new touch interrupts the glide. At 0% inertia, macOS handles momentum on its own.
- Adjust these settings live under **Details → Rolagem por toque**, from the slider button beside the tabletop pad where space permits, or under **iPhone Duo · Experimental**.
- Direct touch supports one- and two-finger scrolling and hides the pointer. On the trackpad, one finger moves the pointer and two fingers scroll. Scroll speed is independent of pointer speed.
- Quick taps on adjacent controls keep their individual targets. Taps remain valid until the hold threshold. Interrupted drags, cancelled touches and staggered finger lifts clear their state to prevent stray clicks.

### Keyboard and animations

- The tabletop keyboard slides and fades over 160 ms. **Reduce Motion** disables that transition and the extra scroll glide.
- The tabletop layout leaves the shortcut strip out to make room for the trackpad. The floating keyboard keeps a centered drag handle, Compose and size controls on the left, and keyboard and dismiss buttons on the right. Dragging follows screen coordinates. Double-tap the handle to reset position and size.
- Optional animated character previews reflect Shift and Caps Lock. **Prévia das teclas** is off by default. It can reveal characters typed into password fields.
- Interrupted key presses and modifier keys release cleanly. The trackpad and keyboard use separate touch areas.

### Startup, graphics and power

- Keyboard and pointer delivery take priority during startup as soon as the virtual machine is running. USB reconfiguration preserves active movement without replaying old clicks. macOS still controls when its login screen accepts input.
- Input queues spend less time waiting on guest memory transfers. Paired gestures require fewer USB reports and wakeups. The engine also reduces repeated boot scans, idle CPU work and unnecessary Metal presentation.
- Sonoma can retry unfinished display surfaces without repeatedly allocating empty objects. Metal reuses shader data across app launches, skips temporary allocations for small graphics descriptors and checks descriptor sizes before use.
- Shared graphics surfaces retain pending image data across mappings. Updated handling of multi-plane images and incomplete uploads helps prevent missing Safari tiles and incorrect video colors.
- The display supports 30, 60 and 120 Hz options on compatible hardware. Refresh timing is restored after resume, and late callbacks no longer accumulate into a progressively slower cadence.
- **Travar em 120 Hz** requests 120 Hz continuously from the next boot, including under thermal pressure. This can increase heat and battery use. With the lock off, adaptive pacing reduces the target gradually, with optional earlier cooling and a 20 fps emergency target. iOS determines actual refresh, and guest frame rates depend on workload.

### Connectivity, media and recovery

- Networking recovers from temporary DNS failures and saved-session restores. Network forwarding follows the active session, and polling limits the work performed in each cycle. Bonjour discovery remains available on the local network.
- **Conta Apple e iCloud** offers network renewal, clock and HTTPS checks, filtered error codes and a reversible user-cache tool for Sonoma and macOS 27.2. Use cache recovery only while signed out and after backing up the VM. Apple determines sign-in and sync eligibility.
- Front camera passthrough supports 480p, 720p and 1080p. USB camera transfers follow the negotiated resolution, and camera graphics resources initialize on demand. Reopen the camera after restoring a saved session. Microphone capture now handles session teardown more safely.
- The v0.0.3 maintenance tools include disk expansion with GPT repair before APFS resizing, recovery restart fixes and commands you can review before running in Terminal. The inherited guest boot policy can weaken code-signing checks inside the virtual Mac. Use trusted software only.

### Verification

The [Xcode build and automated checks](https://github.com/diegocbv11/iDreamtest/actions/runs/49158655452) passed, including 1,496 control checks and 1,000 USB scroll reversals. Separate local checks covered 94 Python tests, 500 simulated USB resets and 60,000 delayed movement samples. These tests do not measure app launch times, battery life or sustained frame rates on every device.

[Source commit `fff24cc57db2`](https://github.com/diegocbv11/iDreamtest/commit/fff24cc57db254952c29fd045da55dd16e2f29cb) · [Changes since build 218](https://github.com/diegocbv11/iDreamtest/compare/v0.0.1-build218...v0.0.3-build254)

**IPA SHA-256**
`626ee83c0a06ba3df91b7705115e80e54718b03a4207fb92eebe86c5de7e43fd`
