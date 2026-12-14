# iDream Duo 259 · Keyboard shortcuts

Test build from the preserved 254 source. Shut down the virtual Mac fully and back it up before installing. Use your existing signing method and retain the JIT extension. This branch uses Xcode 27 and contains none of the cellular JIT changes.

In iPhone Duo · Experimental choose one of two shortcuts, both off by default. Both pause in table mode. The toolbar starts hidden on phones unless you change the existing preference. Tap with four fingers to show it.

* Drag the translucent keyboard button to move it. Its position is saved relative to the safe area. Tap to open the existing keyboard. Dismiss it to bring the button back. This works at login without a guest helper. Each boot with this option starts in Direct Touch mode. Use the four-finger toolbar to switch to mouse mode for this session. The button still takes direct taps. Table mode retains your previous input preference.
* Automatic opening on text fields requires the optional DuoFocus menu bar app in each virtual Mac. After login, use four fingers, open Details → Teclado, copy the command and use the iDream paste control in Terminal. Check the command and press Return. It copies DuoFocus from the virtual Mac's own local share to ~/Applications. Approve Accessibility and local network access if requested. Select “Abrir ao iniciar sessão” in its keyboard menu to start at login. To remove it, turn off that login option, quit DuoFocus and remove the app and its Accessibility permission.

DuoFocus checks the focused control and the pointer hit after a primary tap. Only an opaque tap ID returns to iDream. It does not read field contents or keystrokes. Requires a signed-in session and a control exposed as editable by macOS, including supported secure inputs. Login, lock screens and custom controls without accessibility metadata require manual opening.

[Corresponding source for build 259](https://github.com/diegocbv11/iDreamtest/tree/0e987e5c0c00d66e50179905e53b45131a1faa3a)
