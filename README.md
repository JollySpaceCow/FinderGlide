# Finder Glider

Every new Finder window glides to the size and spot you choose, and you can keep several named layouts, such as **Front and centre** and **Tall on the right**, and switch between them from the menu bar. It's a small background app with a menu bar icon. It works however the window was opened (Cmd+N, the Dock's right-click menu, double-clicking a folder or disk on the Desktop).

## Install (once per Mac)

### Option A: Download a prebuilt release (no Xcode tools needed)

Each [GitHub Release](https://github.com/JollySpaceCow/FinderGlide/releases) includes Universal macOS builds (Apple Silicon & Intel):

- **`FinderGlider-vX.Y.Z-macOS-Universal.dmg`** — Drag `Finder Glider.app` into Applications, open it, and grant Accessibility permission.
- **`FinderGlider-vX.Y.Z-macOS-Universal.zip`** — Unzip and run `bash install-prebuilt.sh` to install into `~/Applications/Finder Glider.app` and start automatically at login.
- **`FinderGlider-Core-vX.Y.Z-macOS-Universal.zip`** — Headless **Core-only** special build (no menu bar icon or settings window; configured purely via `config.json`).

### Option B: Build from source

1. Open Terminal and go into this folder, for example `cd ~/Downloads/FinderGlider`
2. Run `bash install.sh` (needs Apple's command line tools; if they're missing the script says so, and `xcode-select --install` gets them)
3. When macOS asks, allow Accessibility: **System Settings > Privacy & Security > Accessibility > Finder Glider on**. Nothing moves until you do. **You need to do this again after every reinstall**, because a rebuilt app counts as a new app to macOS.
4. Press Cmd+N in Finder.

If macOS shows a "Background Items Added" notice, leave it allowed (System Settings > General > Login Items & Extensions).

**Upgrading from FinderGlide (the old name)?** Just run `bash install.sh` (or `bash install-prebuilt.sh` from a release `.zip`). It removes the old app and login item and brings your settings across.

## Layouts

A layout is a named size and position. There are three to start with, and you can add your own:

- **Front and centre**: 72% x 78% of the usable screen, centred a touch above the middle.
- **Tall on the right**: a third of the screen wide, full height, against the right edge.
- **Tall on the left**: the same against the left edge.

Click the menu bar icon:

- **New windows open as** picks the layout every new Finder window uses (the current one has a tick).
- **Move front window to** glides the Finder window you're looking at into any layout right now, without changing which one new windows use.

## The settings window

Menu bar icon > **Settings...**

- **Layout** picks which layout you're editing (it's also the one new windows use). **New** adds a copy of it, **Delete** removes it, and **Name** renames it.
- A picture of your screen shows where the window lands. Your other layouts show as faint outlines.
- **Width, Height, Left to right, Top to bottom** sliders. Sizes also show in points.
- **Use front Finder window**: set up a real Finder window how you like it (drag it, resize it), press this, and the current layout copies its size and position.
- **Try it on front window** glides your front Finder window to the current layout.
- **Glide time** and **Style** control the motion. They apply to every layout.
- **Only resize small windows** (on by default): a new window that's already big enough is left exactly as Finder made it, and only small ones get moved and resized. **Small below** sets how big "big enough" is, as a percentage of the layout's size in both width and height (80% by default), and shows what that means in points on your screen. If your Finder's small default window is being left alone, raise it; if windows you'd call big are still being resized, lower it.
- Tick boxes to pause, to stagger stacked windows, to hide the menu bar icon, and for **Solitaire mode** (bounces your Finder windows around the screen like winning Solitaire; click a bouncing window or untick it to stop).
- **Hover over any setting and press Delete (backspace) to reset it.** For a size or position, that means the built-in value for that layout (Tall on the right goes back to 34% wide, and so on; your own layouts go back to Front and centre's values). Delete still deletes text normally while you're typing in the Name box.

Everything saves as you go and applies to the next window you open. If you hide the icon, open Finder Glider again from the Applications folder inside your home folder to get this window back (or run `"$HOME/Applications/Finder Glider.app/Contents/MacOS/FinderGlider" --settings`).

## Windows it leaves alone

Finder makes plenty of windows that aren't folder windows, and Finder Glider tries to recognise and skip them:

- **Get Info windows**: the title ends in " Info" and there's no toolbar.
- **Copy, move and delete progress windows**: they contain a progress bar and, unlike a folder window, have no sidebar.
- **Disk image (DMG) windows**: Finder windows whose folder lives on a mounted disk image.
- **Connect to Server (`Cmd+K`) and utility windows**: windows that have no toolbar or sidebar and no non-DMG folder URL.
- **New tabs**: inside Finder every tab is really its own window, tucked into the tab bar. A tab is skipped if its window has a tab bar, or sits exactly on top of another Finder window.
- Full-screen and minimised windows, and dialogs and panels (`standardWindowsOnly`).
- Windows that are already big enough, when **Only resize small windows** is on.

The menu bar's **Move front window to** and the **Try it** button always move the window, whatever those rules say, because you asked for it directly.

## Settings file (optional)

`~/Library/Application Support/FinderGlider/config.json` holds the same settings. An older single-placement file is read automatically: your old size and position become the **Front and centre** layout and the two tall ones are added next to it.

Each entry in `layouts` has:

| Key | What it does |
| --- | --- |
| `name` | What the layout is called |
| `widthPercent`, `heightPercent` | Window size as a % of the usable screen (menu bar and Dock excluded) |
| `widthPoints`, `heightPoints` | Fixed size instead (a number, or `null` to use the percentages) |
| `horizontalBias`, `verticalBias` | 0 hugs the left/top, 0.5 centres, 1 hugs the right/bottom |

`activeLayout` names the layout new windows use. The rest are shared by every layout:

| Key | What it does | Default |
| --- | --- | --- |
| `cascadeStepPoints` | Offset between stacked windows (0 = off). They step away from the edge the window is hugging, so tall side windows fan out sideways | 26 |
| `animationSeconds` | Length of the glide (0 = jump straight there) | 0.32 |
| `easing` | `easeOut`, `easeInOut` or `linear` | `easeOut` |
| `startDelaySeconds` | Pause before Finder Glider starts looking at a new window | 0.08 |
| `standardWindowsOnly` | Leave dialogs and panels alone | `true` |
| `onlySmallWindows` | Only resize windows that are smaller than `smallWindowPercent` of the layout in width or height | `true` |
| `smallWindowPercent` | How much of the layout's size counts as big enough (30 to 100) | 80 |
| `skipTitlesEndingWith` | Windows whose title ends this way are left alone. Get Info windows end in " Info" | `[" Info"]` |
| `showMenuBarIcon` | Show the menu bar icon | `true` |
| `solitaireMode` | Bounce Finder windows around the screen like winning Solitaire | `false` |
| `enabled` | `false` pauses everything | `true` |
| `verbose` | `true` logs every decision, for troubleshooting | `false` |

A folder that really is called something ending in " Info" still gets moved, as long as its window has a toolbar (normal Finder windows do). For other languages, add the local word for Info to `skipTitlesEndingWith`.

It respects Reduce motion (it jumps instead of gliding), and if you grab a window while it's gliding it lets go straight away.

## How it handles Finder's own tricks

Finder animates some windows open (the zoom out of a Desktop icon) and can apply a window's remembered size a moment late. So Finder Glider waits until the window has stopped moving before it glides it, then watches it for just over a second and puts it back if Finder moves it again. The moment the mouse is pressed it stops watching, so it never fights you.

## If it doesn't glide, or moves something it shouldn't

- Watch the log: `tail -f ~/Library/Logs/FinderGlider.log`
- "Needs Accessibility permission": switch Finder Glider on in the list above.
- Ticked, but it still says it needs permission: run `tccutil reset Accessibility local.finderglider`, then `launchctl kickstart -k gui/$(id -u)/local.finderglider`, and allow it again.
- A window it shouldn't touch, or one it missed: set `"verbose": true`, open the window again, and read the log. Each new window is logged as `New window: "title", subrole ..., contains [...]`, followed by either `Left a window alone: <reason>` or what it did. Paste those lines to Claude and the rules can be tightened.
- Delete doesn't reset a setting: make sure the settings window is the front window and the mouse is over the setting (a tooltip appears if you pause there).
- Choppy in a huge folder: lower the glide time, or set it to Off.

## Pause or remove

- Pause: **Pause gliding** in the menu bar menu, or `"enabled": false`.
- Remove: `bash uninstall.sh` (add `--purge` to delete your settings and log too).

## What has and hasn't been tested

Tested (off-Mac): the placement, layout and settings logic, 129 checks, passing under Swift 5 and Swift 6 language modes (`bash run-tests.sh` runs them on your Mac). That includes layout add, delete and rename, reading older config files, cascading next to a screen edge, and the big-enough rule. The app code, including the settings window, type-checks against stand-ins for Apple's API. The installer and uninstaller were dry-run with fake macOS commands: a fresh install, an upgrade from the old FinderGlide (settings carried across, old files removed), an automatic fall-back to the core glider if the settings window fails to build, a total build failure that leaves your existing install untouched, and a home folder with spaces and an ampersand.

Not tested: anything that needs a real Mac screen. That means the live Accessibility calls, how the settings window actually looks and lays out, the hover-and-Delete reset, the menu bar lists, and the rules that recognise tabs, progress windows and Get Info windows, which are based on how those windows are normally built rather than on Finder itself. If a control looks off or something misbehaves, say what you see.

## Automated releases

GitHub Actions automatically runs the unit tests (`bash run-tests.sh` in Swift 5 and Swift 6 modes) and builds Universal macOS release artefacts (`.dmg`, `.zip`, Core-only `.zip`, and `SHA256SUMS.txt`) whenever a version tag matching `v*` is pushed or when the **Release** workflow is triggered manually. You can also build the same release artefacts locally with `bash scripts/build-release.sh --version v1.0.0`.
