# iDream Duo · Experimental cellular JIT

Xcode 26 compatibility build. Use **Modo mesa manual** in **iPhone Duo · Experimental** before starting your Mac. Hinge detection requires the iOS 27.1 SDK. This build uses the older external display path and may mirror the phone instead of showing the Mac alone.

Based on stable build 254. This test targets the paired built-in helper on iPhone. The new **JIT com dados móveis** switch under **iPhone Duo · Experimental** is on by default. Wi-Fi and Ethernet use normal routing. With neither interface in use, the helper selects a matching LocalDevVPN interface and binds both local connections to it. Internet downloads stay on the normal iOS path. The app does not set up a VPN or change the device's routes.

Keep LocalDevVPN connected, allow Local Network access, and use your existing pairing. The phone must expose the pairing service over its local tunnel. If discovery fails after a reboot, run **Check Environment** on Wi-Fi to remember the current port. Device testing is required. The gray loading button tracks the actual request and disables duplicate taps.

Shut down and back up your Mac before changing builds. Saved sessions are build-specific. Sign the IPA and retain the helper extension. The original guest boot policy can weaken code signing checks in the virtual Mac. Use trusted software only.

This version builds [StikJIT 1.9.0](https://github.com/StikDebug/StikJIT/tree/32287268fa5824f9edce4cb359f5833ce0cf7b00) and [idevice](https://github.com/SideStore/idevice/tree/3e55c8486b2057e40c1f74aaaa1155c82341cf76) from pinned sources with local routing changes. The source patches, licenses and build script are in `ios/scripts/localdev` at the matching source commit.

[Corresponding source for build 256](https://github.com/diegocbv11/iDreamtest/tree/a9a07e669ff7be82620c3055b6365551e2340320)
