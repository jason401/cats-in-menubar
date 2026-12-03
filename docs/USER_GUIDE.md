# User guide

Everything here is optional except the cats themselves. Settings has four tabs: **General**, **Cats**, **Monitor** and **Accessibility**. Every setting has an ⓘ badge; rest the pointer on it for a short explanation.

- [Cats](#cats)
- [Play area](#play-area)
- [Dashboard](#dashboard)
- [CPU wheel](#cpu-wheel)
- [AI Face board](#ai-face-board)
- [Finder shortcuts](#finder-shortcuts)
- [Quit on close](#quit-on-close)
- [Scroll direction](#scroll-direction)
- [Tidy menu bar](#tidy-menu-bar)
- [Permissions](#permissions)
- [Privacy details](#privacy-details)

## Cats

![Eight coats and three sizes](assets/coats.png)

- **Your cats** (Settings → Cats): one to three cats, each with a coat and a size. Picking a coat another cat wears swaps the two. With the CPU wheel on, the wheel cat appears as a fourth row.
- **Keep my cats** keeps this lineup at launch (off: new coats and sizes each launch). **Shuffle cats** sends every cat into the tower; new cats come back out.
- **Taking turns**: now and then one cat goes into the tower and a different cat comes out. Carry a cat onto the tower icon to swap it right away.
- **Play**: pick a cat up and drop it, bring out a ball from the panel, or turn on **Laser pointer** and press and hold on empty menu bar space.
- **Display**: choose the screen the cats live on; they walk home to change screens. While the menu bar is hidden, they wait inside the tower.
- **Quiet time**: **Sleep now**, or set a **From** / **Until** time for the cats to sleep.

## Play area

By default the cats use all free menu bar space. To give them a strip of their own:

1. Settings → Cats → Troubleshooting → turn on **Show available space**. The strip is tinted, with a grip at each end.
2. Drag the middle to move it anywhere on screen, or drag an end to resize it (120 pt at least). On the menu bar, menu icons still open as usual.
3. Turn the switch off to lock the strip in place.

Drop the strip back onto the menu bar, or click **Back to menu bar**, to use all free space there again. If the tower or the wheel is outside the strip, the cats run off its nearer end to reach them.

## Dashboard

![Dashboard with the Wi-Fi details beside it (sample data)](assets/dashboard-network.png)

*Rendered with sample data.*

- Rest the pointer on the menu bar icon to open the panel; move away to close it (Settings → General → **Open on hover**). With hover off, a click opens it until you click elsewhere.
- Rest on a row to see its details beside the panel: CPU (system/user, history, top apps over one minute), GPU, memory (pressure, top apps), storage, battery and power use in watts, and network.
- Click a row's icon to open the matching place: Activity Monitor, or the Storage, Battery or Network page of System Settings.
- **Test speed** (in the Wi-Fi or network details) measures download, upload and responsiveness with macOS's own `networkQuality`. Results get a grade, and the last results are kept in Settings → Monitor → Speed tests.
- Settings → Monitor → **Show in the panel** picks which rows appear. GPU shows only where the GPU driver reports its load; power use only where a sensor reports it.

## CPU wheel

![The CPU wheel: nap, walk, run, and the battery ring](assets/cpu-wheel.png)

Settings → Monitor → Menu bar → **CPU wheel** (off by default).

- A cat runs in a wheel left of the tower: it naps when the Mac is idle, walks under some load and runs when it is busy.
- **Battery ring**: the band shows the charge, green and turning red when low. **Mono** draws it in the menu bar's color. A Mac without a battery shows a plain wheel.
- **Turns**: after a random wait (2–6, 5–15 or 15–30 minutes; 5–15 by default) the wheel cat trades places with a cat from outside. **Off** keeps the same cat in the wheel.
- Carry a cat onto the wheel icon to hand it the turn.

## AI Face board

![The wheel as drawn for the AI Face round display](assets/ai-face-wheel.png)

Settings → Monitor → AI Face → **Stream wheel** (off by default; needs the CPU wheel).

- The wheel cat runs on an [AI Face](https://github.com/jason401/ai-face) round LCD board, drawn in the cats' style at up to 24 fps (12 fps in Low Power Mode).
- Needs the AI Face app with streaming on the same Mac and the board's streaming firmware. If the board is unplugged or busy, the app tries again every few seconds.
- While it streams, the menu bar shows the tower only; the wheel comes back when streaming ends.
- A swipe on the board hands the screen back to AI Face until you switch streaming off and on.

## Finder shortcuts

![Settings → Accessibility](assets/settings-accessibility.png)

Settings → Accessibility → Finder → **File shortcuts** (off by default). *Experimental: automated tests pass, and behavior in other apps is still being checked.*

**Collect and paste**

- In Finder, **⌘X** collects selected files or folders to move; **⌘C** collects them to copy. Repeat in other folders to add more (**Add to cut** / **Add to copy**).
- Open the destination and press **⌘V**. Names already taken get a number, like “name 2”.
- After copying something else, use **⌃⌘V** (or **Move Here / Copy Here / Paste Here** in the floating panel) to paste the collected list.
- A pasted copy list goes out of sight but stays for more pastes until the next copy. Switching between ⌘C and ⌘X starts a new list.
- Turn off **Add to copy** to use standard Finder copying.

**Other apps**

- From the second item on, the clipboard holds the whole list as files, so ⌘V pastes all of it into another app as well, for example several screenshots into a chat at once. Which items are accepted is up to that app.
- **In every app** keeps the floating panel visible over any app, not only Finder.
- **Add images**: an image copied in any app (a browser picture, a screenshot copied to the clipboard) joins the copy list. Copies marked private and copies that carry text or an app's own data (a Keynote shape, Excel cells) are skipped.
- **Image format**: PNG, JPEG or as copied, for images saved from the list.

**Floating panel**

- Drag the title to drop every item into Finder or another app. Click rows to pick several (⇧-click for a range) and drag them together. A copy list always copies; a cut list moves the way a Finder drag does.
- Use × beside an item to remove it, or the top × to clear the list.

**Paste images**: with Finder in front, ⌘V saves a copied image as a file in the current folder.

Text fields (renaming, search) keep the usual ⌘X, ⌘C and ⌘V. The first time, macOS asks to let the app control Finder.

## Quit on close

Settings → Accessibility → **Quit on close** (off by default). Click **Choose…** to pick the apps it covers; none are picked at first.

- A picked app quits about a second after its last window closes (the red button or ⌘W). Unsaved documents still ask first.
- Minimized windows and windows on other desktops keep the app open. A hidden app (⌘H) quits only right after you click a close button. An app that never showed a window is left alone.
- Do not pick apps that keep working without a window, such as a screen recorder.

## Scroll direction

Settings → Accessibility → Scroll direction (off by default). Turn on **Reverse**, then **Edit…** to choose natural or reversed scrolling for each trackpad and mouse the app has seen. Derived from Scroll Reverser; see [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

## Tidy menu bar

Settings → Accessibility → Tidy menu bar (macOS 27, off by default; the app must be in /Applications).

- **Move to panel**: the apps picked under **Apps** leave the menu bar and show as icons at the top right of the panel. Click one to open its own menu.
- **Tower leftmost** keeps the tower left of other icons, so new icons appear away from the cats.
- Everything shows again when the app quits. Based on Hidden Bar; see [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).

## Permissions

![Settings → General → Permissions](assets/settings-permissions.png)

Settings → General → **Permissions** shows Accessibility, Finder control and Location with their state. **Allow…** asks macOS for a permission not yet requested; **Settings…** opens its page in System Settings. Each row's ⓘ lists what the permission allows and which features use it. Turned off, those features stop; turned back on, they return without a restart.

## Privacy details

- **Menu layout**: Accessibility roles, positions, sizes, visibility and structure, not menu text. No Screen Recording.
- **Dashboard**: local system, process and network statistics. GPU load and power use come from read-only IOKit lookups (the GPU driver's statistics and the SMC power sensor). Location permission only reveals the Wi-Fi name; coordinates are never requested.
- **Open on hover** reads the pointer position only while it is on the menu bar icon or the panel is open. A click elsewhere only closes the panel; where you clicked is not kept.
- **Tidy menu bar** asks macOS 27 to hide the picked apps through a private interface (the menu bar restriction used by assessment mode, as Hidden Bar does). It watches for clicks on the clock so Notification Center still opens, and reads whether a microphone or camera is in use (not what it records) so the recording indicator is never hidden. With **Tower leftmost** on it ⌘-drags its own icon, which moves the pointer for a moment.
- **Scroll direction** observes scrolling events to identify their source and change their direction. It is not a keystroke logger.
- **Finder shortcuts** watch ⌘X, ⌘C, ⌘V and ⌃⌘V while Finder is in front, and ⌘V and ⌃⌘V in other apps while the list holds items; ⌘V in other apps is passed through untouched. ⌃⌘V puts the list on the clipboard for a moment, marked as transient so clipboard histories skip it, then restores the earlier clipboard. Finder Automation reads the selection and destination folder. With **Add images** on, the app checks twice a second whether the clipboard changed and reads it only when it holds an image that is not marked private and carries no text or other app data; that image is kept in the app's cache folder until ten minutes after the list is cleared or replaced.
- **Quit on close** follows window open, close and minimize events of the picked apps through Accessibility, and a listen-only event tap notices clicks on a close button and ⌘W as a hint to check sooner; which key or where you clicked is not kept. Before quitting, it confirms with the window server's window list (positions, sizes, layers; never contents or titles) and asks which desktop a window is on through a private macOS call. When a check cannot tell, the app stays open.
- **Network**: update checks (GitHub), **Test speed** (Apple's `networkQuality` servers, only when clicked) and AI Face streaming (`127.0.0.1` only). No analytics.
