# iDream v0.0.3 · Duo build 252

- Restores the tabletop touch and scroll behavior of build 246. Your sensitivity setting, keyboard layout, silver frame and refresh settings stay in place.
- Single taps remain valid until the hold threshold. Quick direct taps on adjacent buttons now target each button individually.
- Enables touch input as soon as the virtual machine reports it is running and prioritizes keyboard and pointer delivery before network, graphics and disk polling. macOS still needs to finish initializing the login screen.
- The optional 120 Hz target can increase power consumption and heat. iOS determines actual refresh.

Shut down the guest and back up your VM before upgrading. This test IPA requires signing. The inherited guest boot policy can weaken code signing checks in the virtual Mac. Use trusted software only.

[Corresponding source for build 252](https://github.com/diegocbv11/iDreamtest/tree/82d858dcf289bc7e52baeac62019001c68863f91)
