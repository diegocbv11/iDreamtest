# iDream v0.0.3 · Duo build 254

- A one-point black rim separates the upper tabletop display from the silver case. The desktop, keyboard and pointer mapping retain their dimensions.
- **Speed** and **inertia** start at 50% on this new scale, including after an upgrade. Each slider moves in one percentage point increments. Speed ranges from 1% to 100%, with faster movement above the midpoint. Set inertia to 0% for native macOS momentum alone. Reduce Motion turns off the additional glide.
- Open the slider button beside the tabletop pad where space permits, **Details → Rolagem por toque**, or **iPhone Duo · Experimental**. Scroll with one or two fingers in direct touch mode, or with two fingers on the trackpad. One finger on the trackpad still moves the pointer.
- Both fingers travel together through the emulated USB interface from contact to release. Short parallel strokes start earlier, slight differences in landing time are less likely to trigger zoom, and long vertical swipes ease into the edge of the sensor. A real intermediate sample can fill short gaps in touch delivery.
- Sonoma can retry a pending display surface without repeatedly allocating empty objects. Metal reuses shader data and avoids heap allocations for small descriptors. Display profiling is opt-in. The refresh rate policy is unchanged.
- Automated checks exercise gestures, input delivery and lifecycle transitions. Scrolling in individual apps, launch times, frame rates and temperature still need testing on a device.

Shut down the guest and back up your VM before upgrading. Saved sessions are build-specific. This test IPA requires signing. The inherited guest boot policy can weaken code signing checks in the virtual Mac. Use trusted software only.

[Corresponding source for build 254](https://github.com/diegocbv11/iDreamtest/tree/fff24cc57db254952c29fd045da55dd16e2f29cb)
