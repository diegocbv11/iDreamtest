# iDream v0.0.3 · Duo build 249

- The tabletop desktop now meets the silver rim. Its aspect ratio, keyboard and pointer speed are preserved.
- Two-finger scrolling on the tabletop trackpad keeps the fingers paired when one moves first. A finger leaving the pad no longer cancels the other one. Short swipes respect scroll sensitivity, and outside lifts suppress accidental clicks.
- On compatible phones, enable **Travar em 120 Hz** and restart the virtual Mac. The active device display requests a fixed 120 Hz range from iOS. The virtual display delivers refresh events when requested by the guest and updates stale refresh settings after restoring a saved machine.
- The lock keeps the app target at 120 Hz through all thermal levels. This can increase heat and battery use. iOS controls actual refresh, and how often the guest draws depends on workload. The adaptive modes still reduce their target under thermal pressure when the lock is off.
- The DNS proxy retries temporary resolver transport failures through the existing network fallback. Explicit DNS refusals remain refusals.
- **Conta Apple e iCloud** now supports macOS 27.2 alongside Sonoma. Renew the network and retry in System Settings. For persistent failures, use the time and HTTPS check or the filtered error codes. The cache shortcut now backs up ordinary user caches for these systems. It does not erase system provisioning data. Use it only when signed out and after backing up the VM. Sign-in and sync require Apple's acceptance of the guest.
- The guest boot policy is unchanged from build 246. This is a test IPA for sideloading with your own signing credentials.

Shut down the virtual Mac and back up your VM before upgrading. The inherited guest boot policy can weaken code signing checks in the virtual Mac. Use trusted software only.

[Corresponding source for build 249](https://github.com/diegocbv11/iDreamtest/tree/8480e6634b844609b790db112ce76edefb6e43b4)
