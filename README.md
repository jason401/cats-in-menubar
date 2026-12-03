# Cats in Menubar

Tiny cats living in the empty space of your Mac's menu bar. They walk, nap, loaf, stretch, groom, chase each other, and play while you work.

Free and open source. Native Swift, AppKit and SwiftUI. macOS 14 or later.

![Cats walking, resting and playing in the macOS menu bar](docs/assets/menubar-demo.gif)

*Actual screen recording of Cats in Menubar.*

## Features

### The cats

![Eight coats and three sizes](docs/assets/coats.png)

- One to three cats, eight coats, and kitten / young / adult sizes. Save a favorite lineup, shuffle it, or let the cats take turns through the tower.
- Pick a cat up, bring out a ball, or press and hold on empty menu bar space for a laser pointer.
- Cats use the free menu bar space, go home to their tower, and can travel behind a MacBook notch. Choose their display, pause them, call them home, or set quiet hours.
- Give them a play area of their own: turn on **Show available space** (Settings → Cats → Troubleshooting), then drag the strip anywhere on screen or drag its ends to resize it. Drop it back onto the menu bar to use all free space there again.

### Dashboard

![Dashboard with the CPU details beside it (sample data)](docs/assets/dashboard.png)

*Rendered with sample data.*

- CPU, GPU, memory, storage, battery, power use (watts) and network in a compact panel. It opens when the pointer rests on the menu bar icon; rest on a row and its details open beside it.
- Top apps by CPU and memory, Wi-Fi details, and an on-demand speed test (**Test speed**) with grades and a history in Settings → Monitor.

### CPU wheel (optional)

![The CPU wheel next to the tower: nap, walk, run, and the battery ring](docs/assets/cpu-wheel.png)

- A cat runs in a wheel next to the tower: faster as the Mac gets busier, a nap when it is idle.
- The ring around the wheel shows the battery charge (green, red when low, or Mono).
- Cats take turns in the wheel after a random wait (2–6, 5–15 or 15–30 minutes, or Off). Carry a cat onto the wheel to hand it the turn, or onto the tower to swap it for a different cat.

### AI Face board (optional)

![The wheel as drawn for the AI Face round display](docs/assets/ai-face-wheel.png)

- The wheel cat can also run on an [AI Face](https://github.com/jason401/ai-face) round LCD board, at up to 24 fps. While it streams there, the menu bar shows the tower only. Needs the AI Face app with streaming and its board firmware.

### Mac helpers (optional, off by default)

Settings → Accessibility collects extras that are useful on their own. Each is explained in the [User guide](docs/USER_GUIDE.md).

| Feature | What it does |
| --- | --- |
| Finder shortcuts *(experimental)* | ⌘X / ⌘C collect files from several folders into one list; ⌘V moves or copies them. Images copied in any app can join the list, and the list pastes into other apps as files. |
| Quit on close | Apps you pick quit when their last window closes. |
| Scroll direction | Natural or reversed scrolling per trackpad and mouse. |
| Tidy menu bar (macOS 27) | Picked apps leave the menu bar and open from the panel, giving the cats more room. |

## Download and install

Open **[GitHub Releases](https://github.com/jason401/cats-in-menubar/releases)** and download the app ZIP. **The ZIP is all you need to install the app.**

| Download | Use |
| --- | --- |
| `Cats-in-Menubar-<version>-macOS-arm64.zip` | Prebuilt app for Apple silicon (M-series Macs), with installation instructions and license notices. |
| `SHA256SUMS.txt` | Optional download integrity check; not needed to install or run the app. |
| Source code | Inspect the source. To build, use the Git clone instructions below; GitHub's automatic source archives do not include the Git metadata required by the build. |

**The first release is being prepared; until an app ZIP is published, use [Build from source](#build-from-source).** No Intel or universal prebuilt download is currently provided. Building on an Intel Mac requires separate verification.

1. Download `Cats-in-Menubar-<version>-macOS-arm64.zip` for your Apple silicon Mac.
2. Unzip it. Quit any existing copy, then drag **Cats in Menubar.app** to **Applications**. Keep the included license and notice files when redistributing it.
3. Open the app. It runs in the menu bar, rather than opening a regular document window.
4. Grant **Accessibility** when asked. **Settings → General → Permissions** shows each permission the app uses and opens its page in System Settings.

<details>
<summary>Optional: verify the ZIP download</summary>

`SHA256SUMS.txt` contains the expected SHA-256 checksum of the ZIP. You can skip this file for normal installation. To check that the download is intact, download it from the same release, place it beside the ZIP, and run `shasum -a 256 -c SHA256SUMS.txt` in that folder. A matching checksum does not by itself authenticate the publisher.

</details>

### macOS security warnings

This project is distributed without an Apple Developer Program account. Prebuilt apps are **locally signed, not Developer ID signed or notarized by Apple**. Local signing does not make the developer verified by Apple or prove that the app is safe.

macOS may say that it cannot verify the developer or check the app for malicious software. If you have reviewed the source/release and trust this exact download:

1. Try opening the app once in Finder.
2. Go to **System Settings → Privacy & Security**, find the message about **Cats in Menubar**, and choose **Open Anyway**.
3. Confirm the app name and choose **Open** if you want to proceed.

See [Apple's instructions for opening apps safely](https://support.apple.com/en-us/102445). If macOS reports that the app **will damage your computer**, contains malware, or has been modified/damaged, stop and investigate or download a fresh copy. Do not treat every security alert as the normal unidentified-developer warning. Do not disable Gatekeeper globally or run blanket quarantine-removal commands.

### Updates: prebuilt app versus source build

**Prebuilt ZIP:** use manual updates from Releases. Turn off automatic update checks in Settings → General → Updates. Quit the app and replace it with the next downloaded app. macOS may ask you to grant Accessibility again.

**Source build:** the installed app can check this repository's `stable` branch (or `main`, with **Settings → General → Updates → Channel → Beta**) and build updates locally after you click **Update Now**. Beta gets new changes first and may be broken; going back to Stable updates once `stable` catches up with the version you run. Apple's Command Line Tools and the same persistent local signing identity must remain available. Checks are enabled by default and can be disabled in Settings. Downloading, building and testing proceed while you use the cats; only the final replacement waits until you stop dragging a cat or using the laser.

These are different paths: the updater pins the running app's signing identity. A prebuilt app signed on the publisher's Mac cannot be replaced through that updater by a build signed with a different key on your Mac. A GitHub Release does not automatically change `stable`.

## Build from source

Requires macOS 14+, Apple's Command Line Tools (including Git, Swift and the system developer Python), and an internet connection for the clone/update checks. Full Xcode, API keys and third-party runtime packages are not required.

Install the Command Line Tools if needed, then wait for Apple's installer to finish:

```sh
xcode-select --install
```

Clone the stable channel, create this app's local signing identity, and test/build it:

```sh
git clone --filter=blob:none --branch stable https://github.com/jason401/cats-in-menubar.git
cd cats-in-menubar
zsh tools/setup_signing.sh
zsh tools/test.sh
```

`tools/test.sh` builds the app and checks that it runs without errors (logic self-test, nothing opens on screen); updates run the same check. Add `--previews` to also render preview pictures into `build/previews` and drive the real panels on screen. Previews show this Mac's own readings; do not publish them as they are.

The signing setup creates a dedicated key and certificate in your login keychain and adds user-level trust limited to code signing. It may prompt for keychain access. It does not use an Apple Developer account or change TLS trust. Read `tools/setup_signing.sh` before running it. Do not share your signing private key or export it into the repository.

For a development preview:

```sh
open "build/Cats in Menubar.app"
```

To install your locally built copy (quit any running copy first):

```sh
open "build/Cats in Menubar.app" --args --install-self
```

The installer targets `/Applications/Cats in Menubar.app`. If a prebuilt app with a different signing identity is already installed, the installer intentionally refuses to replace it. Quit and remove that copy before installing your own build, then re-grant Accessibility if prompted. Keep your local signing identity for future builds.

For development work, check out `main`. Build outputs and previews stay in ignored `build/`. To package an existing verified build without publishing it, run `python3 tools/package_release.py --version v0.2.0 --app "build/Cats in Menubar.app" --output build/releases/v0.2.0`. The output includes installation instructions, license notices and SHA-256 checksums.

## Privacy and permissions

![Settings → General → Permissions](docs/assets/settings-permissions.png)

**Settings → General → Permissions** lists the three permissions the app can use, whether each is allowed, and which features use it. The app never turns a permission off by itself; **Settings…** opens the matching page in System Settings.

| Permission | Used for | Needed? |
| --- | --- | --- |
| Accessibility | Finding free menu bar space; Finder shortcuts, quit on close, scroll direction and tidy menu bar | Yes, for the cats |
| Finder control (Automation) | Finder shortcuts: the selected items and the folder to paste into | Only for Finder shortcuts |
| Location | Showing the Wi-Fi name (a macOS rule); your location is never read | Optional |

- No AI service, API key, advertising or analytics is used by the running app.
- Menu layout detection reads Accessibility roles, positions, sizes, visibility and structure, not menu text. The app does not request Screen Recording or capture your screen.
- The dashboard reads local system, process and network statistics. GPU load and power use are read-only IOKit lookups; nothing is written to the hardware.
- Network use: update checks contact GitHub (and **Update Now** builds and tests the downloaded source locally); **Test speed** runs macOS's `networkQuality`, which contacts Apple's test servers for about 20 seconds and only when clicked; AI Face streaming talks only to the AI Face app on this Mac (`127.0.0.1`). Nothing else leaves the Mac.
- The optional features observe only what they need: shortcuts and scrolling events, window open/close events of the apps you picked, and the clipboard while a Finder list or **Add images** is in use. Details are in the [User guide](docs/USER_GUIDE.md#privacy-details).
- Preferences, diagnostics and update files remain on your Mac. Avoid posting raw dashboard screenshots, previews or logs that contain network names, local IPs, app names or local paths.

## Current limitations

This is an experimental personal project. Menu layout detection is sampled, so zero transient overlap cannot be guaranteed. Menu bar managers, automatically hidden bars, multiple displays and future macOS versions can expose compatibility issues. Some system integration uses private macOS APIs. Finder shortcuts pass automated tests but are still being checked across apps; which items a paste accepts is up to the receiving app. GPU and power readings depend on what the Mac's sensors report. Reduce Motion is not yet implemented. The MIT license provides no warranty.

## AI-assisted development

This project was developed with assistance from AI coding tools, including ChatGPT/Codex and Claude. The cat artwork was also created and edited with AI assistance. Product decisions, integration and review are directed by the maintainer; AI assistance is not an Apple endorsement or a guarantee that the code or art is error-free.

## License and acknowledgements

Original project contributions are available under the **[MIT License](LICENSE)**, copyright © 2026 **jason401**.

The scroll direction feature is derived from **Scroll Reverser** by Nicholas Moore and retains the **Apache License 2.0** conditions and attribution. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [LICENSES/Apache-2.0.txt](LICENSES/Apache-2.0.txt).

The menu bar tidy feature includes code from **Hidden Bar** (copyright © 2019 Dwarves Foundation, © 2026 Console Labs) under the **MIT License**. See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) and [LICENSES/MIT-HiddenBar.txt](LICENSES/MIT-HiddenBar.txt). The MIT license does not replace third-party licenses or grant rights to third-party trademarks, Apple frameworks, system fonts or system symbols.
