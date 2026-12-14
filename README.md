# iDream Duo 260 · Keyboard and display polish

Based on build 259, retaining the Xcode 27 hinge and external screen support. Shut the virtual Mac down completely and back it up before switching builds. Retain the JIT extension when signing.

* The cover screen keeps the toolbar visible and hides the floating button. In portrait, both screens use a full-width virtual keyboard under the shortcuts. The trackpad returns when the keyboard closes.
* On the open screen, tap the translucent keyboard button to open the keyboard and the same button to close it. Drag to reposition. Its default position now sits to the right of the Dock. This version resets the previous button position once.
* Table mode has a softer curve at the top corners, retaining the display resolution, black keyline width, lower corners and keyboard/trackpad layout.
* In automatic field mode, choose Details → Teclado. If upgrading, quit DuoFocus from the Mac menu bar first. Run the new command in the virtual Mac's Terminal to install DuoFocus 1.1 and request startup at user login. Approve Accessibility and Login Items if macOS asks. You can turn startup off in the DuoFocus menu. No auto-open before login or in inaccessible fields.

[Corresponding source for build 260](https://github.com/diegocbv11/iDreamtest/tree/4ce5d3fe9b37b6f5da5aea0b1a0377cbd84489e3)
