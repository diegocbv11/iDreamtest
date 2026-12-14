<p align="center">
  <img src="docs/icon.png" width="100" height="100" alt="DuoDesk">
</p>

<h1 align="center">DuoDesk</h1>

<p align="center">Run a virtual Mac on iPhone or iPad. On iPhone Duo, fold the display to put macOS above a keyboard and multi-touch trackpad.</p>

<p align="center">
  <a href="https://github.com/diegocbv11/iDreamtest/releases/download/v0.0.3-build262/DuoDesk-v0.0.3-build262.ipa"><strong>Download the IPA · Build 262</strong></a>
  · <a href="https://github.com/diegocbv11/iDreamtest/releases/tag/v0.0.3-build262">Release notes and checksum</a>
  · <a href="https://github.com/diegocbv11/iDreamtest/tree/v0.0.3-build262">Source code</a>
</p>

**DuoDesk by [Dihtech](https://www.instagram.com/dih_tech/) · Based on [iDream by Jacob Salih](https://github.com/JacobSalih/iDream) · Powered by [Henge](https://github.com/Leviidev/Henge)**

## What's new in 262

Switch between English and Brazilian Portuguese while your Mac is running. Pick a keyboard layout independently of the app language. The floating keyboard button now stays within reach when the keyboard opens, and the closed display keeps the shortcut bar visible.

| To do this | Open |
| --- | --- |
| Change the app language | **Settings → Language and Keyboard → App language**. English is the default. In Portuguese, use **Ajustes → Idioma e teclado → Idioma do app**. |
| Change the virtual keyboard | **Keyboard layout**. Choose US, Brazilian ABNT2, Spanish ISO, German QWERTZ or French PC AZERTY. Match the input source in **System Settings → Keyboard** inside macOS. |
| Show the keyboard with a tap | **Settings → iPhone Duo · Experimental → Floating keyboard button**. Drag the button to move it. Tap the keyboard icon to open and the × to close. |
| Open the keyboard in text fields | Turn off the floating button, enable **Open keyboard when tapping text fields**, then follow **Details → Keyboard** to install DuoFocus inside the virtual Mac. |
| Bring back the toolbar | Tap with four fingers. In desk mode this switches between the keyboard and controls. |

### Installation and updates

1. **Back up your virtual Mac and shut down macOS completely** before upgrading. Saved sessions can be specific to the build. Keep the existing app installed to protect local data.
2. Download the **.ipa** from [Releases](https://github.com/diegocbv11/iDreamtest/releases). The ZIP and tar.gz archives contain source code. To verify the IPA on a Mac, download the matching SHA256SUMS.txt into the same folder and run `shasum -a 256 -c SHA256SUMS.txt` before signing.
3. Sign and sideload the IPA with your usual tool. Keep the same signing team and bundle identifier when updating, and retain the JIT helper extension. The source bundle identifier is `com.henge.app`.
4. Open DuoDesk, configure JIT and tap **Enable JIT**. The button turns gray and shows progress while activation is pending. Select an existing Mac or open Downloads to install macOS.

DuoDesk requires iOS or iPadOS 17 or later and an A14, M1 or newer chip. The integrated JIT helper requires version 26 or later. On-device pairing requires version 27 or later. Automatic desk mode requires a compatible hinge and iOS 27.1 or later. Display refresh rates depend on the hardware, iOS and the guest workload.

The optional DuoFocus helper runs after login. It needs Accessibility permission in the guest and an editable control that macOS exposes to accessibility tools. It checks focus without reading field contents. Use the manual keyboard at the login window or lock screen. You can turn off launch at login in the DuoFocus menu.

## Source and credits

- **[Dihtech · @dih_tech](https://www.instagram.com/dih_tech/)** maintains the DuoDesk edition, including the Duo layouts, keyboard and trackpad experience, localization and release integration.
- **[Jacob Salih](https://github.com/JacobSalih)** created [iDream](https://github.com/JacobSalih/iDream), the project this edition builds on. The [original iDream README](README-iDream.md) retains the upstream guides, screenshots, credits and legal notices.
- **[Henge](https://github.com/Leviidev/Henge)** provides the underlying emulation engine. See [licensing and dependencies](docs/licensing.md) for additional contributors and components.

For this release, use the [tagged source](https://github.com/diegocbv11/iDreamtest/tree/v0.0.3-build262), [build workflow](.github/workflows/build-henge.yml) and [upstream build instructions](README-iDream.md#building-from-source). The public IPA is the original Xcode 27.1 build from [aff467c](https://github.com/diegocbv11/iDreamtest/commit/aff467cfe76e48bb3306233a2863e89fb9195c12). The release tag points directly to that commit. The updated project description, release notes and credits are maintained here on GitHub.

DuoDesk is distributed under [GPL-3.0-or-later](LICENSE). The IPA and source archives do not include macOS or Apple boot firmware. The installer retrieves the required system files from Apple. No Apple account or iCloud service availability is guaranteed.

[Previous stable release · Build 254](https://github.com/diegocbv11/iDreamtest/releases/tag/v0.0.3-build254)
