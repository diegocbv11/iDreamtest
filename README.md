# iDream v0.0.3 · Duo build 246

This integration uses the source revision embedded in Jacob Salih’s v0.0.3 IPA (`6c70d830263d`) and the Duo branch through build 226 (`56813038b186`).

- The official Display settings, resolution presets, custom sizes, Retina policy and camera quality choices are preserved. For the previous desktop size, use Custom Resolution and enter 1920 × 1320. Changes take effect at the next boot. Portable SSD auto-adapt follows the host.
- Duo keeps the tabletop frame and keyboard, independent lower trackpad, edge tracking, optional key previews, direct touch, open-screen fit and scrolling preferences.
- On compatible displays, **Travar em 120 Hz** requests 120 Hz for every guest on next boot. Critical thermal pressure limits presentation to 20 fps until recovery. The host can still reduce refresh and guest frame production varies.
- The upstream Metal readback path shares pending frame state across mappings of the same image. Camera snapshots discard process-local buffers and unfinished frames. Reopen the camera in the guest after restoring a saved session.
- The original UVC, audio, Bonjour, Terminal tools and recovery changes coexist with Duo network recovery, Sonoma diagnostics and CPU waiting policies. Terminal shortcuts copy commands for review. Only run a command after checking its effects and backing up the VM.
- This build retains the official guest boot policy, which can weaken code-signing checks inside the virtual Mac. Only use trusted software. This is a test build for sideloading with your own signing credentials.

Before upgrading, shut down the guest and back up the VM. Verify pointer and keyboard input, camera, audio, scrolling, display fit and sustained frame rate on the target device.

[Corresponding source for build 246](https://github.com/diegocbv11/iDreamtest/tree/d9f522a57bf9f54d8916ad73d7235aec1ad03ade)
