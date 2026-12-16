# Changelog

No app ZIP has been published yet. This file starts with the changes since the source was made public on 2026-10-31.

## 0.2.0 (unreleased)

### Added

- **Play area**: with Show available space on, drag the cats' strip anywhere on screen or resize it; drop it back onto the menu bar to use all free space again.
- **Permissions** card in Settings → General: Accessibility, Finder control and Location, with their state, what each allows, which features use it, and a button to its System Settings page.
- **Finder shortcuts** (experimental, Settings → Accessibility): ⌘X / ⌘C collect files across folders, ⌘V moves or copies them, ⌃⌘V after copying something else; images copied in any app can join the list; the list pastes into other apps as files; drag items out of the floating panel; remove single items; save pasted images as PNG, JPEG or as copied.
- **Finder transfer progress**: a long move or copy first counts its files and size, then shows bytes copied, speed, time left and the file being written; the items can be listed with their state. Cancel removes what was partly written. A copy that won't fit on the destination disk stops before it starts. Failed items say why, with Retry and Show in Finder. Finder draws its own progress bar on the item being written.
- **Quit on close** (Settings → Accessibility): apps you pick quit when their last window closes.
- **Tidy menu bar** (macOS 27): picked apps move from the menu bar into the panel; the tower can stay leftmost.
- **CPU wheel** next to the tower, with a battery ring, cats taking turns after a random wait, and carrying a cat onto the wheel or the tower.
- **AI Face streaming**: the wheel cat on an AI Face round display at up to 24 fps.
- Dashboard: **GPU** load and **power use** in watts; opens on hover with each row's details beside it; top apps by CPU and memory.
- Dashboard rows carry a short gray note beside the name: memory and storage free of the total, the busiest app for CPU, GPU memory in use, and for the battery the watts going in while charging, the Mac's draw while the adapter holds the charge, or the time left on battery.
- **Speed test** in the network details, with grades and a history in Settings → Monitor.
- **Update channels**: Stable (default) and Beta, with live update progress.
- Cats take turns through the tower; Shuffle cats sends them all in for new ones.

### Changed

- Settings tabs are General, Cats, Monitor and Accessibility; explanations moved behind ⓘ badges.
- App lists (quit on close, tidy menu bar, scroll sources) open in their own window.

### Fixed

- The cats' overlay is put back on the menu bar when the window server moves it (cats walking mid-screen after a display wake).
- Stale update offers are discarded after switching builds.
- Accessibility timeouts are set on single elements only, never on the whole app.
