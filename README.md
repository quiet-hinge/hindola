# Hindola

A free, MIT-licensed scrolling window manager for macOS 13 Ventura or later
(Intel and Apple silicon). Windows sit side by side in columns on one strip that
runs past the edges of the screen. Opening a window never shrinks the others;
you scroll to it instead. The strip loops: past the last window comes the first
again (Settings > General to turn off).

Install with Homebrew:

    brew install --cask quiet-hinge/tap/hindola

Source code is licensed under MIT (`LICENSE`). The Hindola name and app icon
remain reserved by AR Das (Quiet Hinge).

Positioning and competition notes: `docs/positioning.md`.

## Build and test

Needs Xcode 16+ and XcodeGen (`brew install xcodegen`).

    swift test --package-path Packages/HindolaCore      # model, engine and simulation tests
    swift run --package-path Packages/HindolaCore -c release hindola-sim --runs 1000   # simulated Mac
    xcodegen generate                                    # Hindola.xcodeproj from project.yml
    xcodebuild -project Hindola.xcodeproj -scheme Hindola -configuration Release \
      -derivedDataPath build/dd build                    # universal app in build/dd/Build/Products/Release

First launch shows the welcome window. Hindola starts arranging windows as soon
as it gets Accessibility access (System Settings > Privacy & Security >
Accessibility). Quit from the menu bar icon, or pause with ⌃⌥⇧P.

Release build: `scripts/release.sh` (archive, Developer ID export, notarise,
staple, DMG). It refuses to run without a Developer ID Application certificate.
Each release: user notes in `docs/release-notes-<version>.html` (Sparkle shows
them) and a short entry in `site/changelog.html`; publish by deploying `site/`
with `download/` and `updates/`.

## Layout

- `Packages/HindolaCore`: pure Swift with no AppKit. `Strip` (columns, focus,
  scroll), `Layout` (frames, scrolling, parking), `Preferences`, `Action` and
  default shortcuts, `Project` matching, `License` (Ed25519 offline keys, trial).
  All the logic that can be tested without a screen lives here.
- `Packages/HindolaCore/Sources/HindolaEngine/Engine.swift`: tracks windows through Accessibility notifications, keeps
  one strip per display, and turns actions into window moves.
- `App/AX.swift`, `AppObserver.swift`, `Displays.swift`: Accessibility wrappers,
  per-app observers, display geometry (AppKit to Accessibility coordinates).
- `App/Input.swift`: Carbon hot keys, the modifier + scroll event tap, and key
  names for the current keyboard layout.
- `App/Panels.swift`: overview, shortcut sheet, focus border.
- `App/SettingsView.swift`, `Welcome.swift`, `AppDelegate.swift`, `Store.swift`:
  settings window, setup check, menu bar, and JSON persistence. (Version 1.1.0+
  is free with no trial or licence check.)
- `scripts/`: `release.sh`, `license.swift` (keygen and signing), `hindola`
  (CLI wrapper over the URL scheme), `make-icon.swift`.

Settings, projects and the last session are JSON in
`~/Library/Application Support/Hindola/`.

## Automation

Off by default (a web page the browser always allows could otherwise move
focus): turn on Settings > General > "Let other apps and the hindola command
control Hindola".

    open hindola://action/focusRight        # any action id from Action.swift
    open hindola://project/Morning%20desk
    scripts/hindola cycleWidth
    scripts/hindola project "Morning desk"

## Default shortcuts (⌃⌥ = Control-Option)

⌃⌥ is the **Hindola key**. Settings > Shortcuts changes it (Control-Option,
Option-Command, Control-Command, Control-Option-Command, or your own with at
least two modifiers including Control or Command): every shortcut you haven't
set yourself moves with it, ⇧ still means "move", and projects use the key plus
Command (Control if the key already has Command, Option after that; Shift for
Control-Option-Command). Hindola lists any well-known shortcut the new key
would shadow and lets you keep or undo the change.

Every option in Settings can also have a shortcut (Shortcuts > Settings,
unbound by default): toggles flip, choices cycle, sliders step bigger or
smaller, and a short note shows what changed. Action ids are `setting.loop`,
`setting.gapBigger` and so on (see `SettingAction` in the core package).

| Keys | Action |
|---|---|
| ⌃⌥ H/L or ←/→ | Focus left / right |
| ⌃⌥ K/J or ↑/↓ | Focus up / down inside a stack |
| ⌃⌥⇧ + the same | Move the column or window |
| ⌃⌥ 1-9, ⌃⌥ , and . | Jump to column N, first, last |
| ⌃⌥ R / ⌃⌥⇧ R | Next / previous width |
| ⌃⌥ S | Side by side: this window and the next at half width each, both in view |
| ⌃⌥ F, ⌃⌥ C | Full width (toggle), centre |
| ⌃⌥ Z | Zoom: the window fills the screen; focus moves keep it, ⌃⌥ Z again or any other layout change ends it |
| ⌃⌥ [ / ] , ⌃⌥⇧ ] | Stack into left / right column, pop out |
| ⌃⌥ T, ⌃⌥⇧ T | Tabbed column, float window |
| ⌃⌥ N | Send to next display |
| ⌃⌥ O, ⌃⌥ / | Overview, shortcut sheet |
| ⌃⌥⌘ 1-9 | Open project N |
| Two fingers sideways on a title bar | Scroll the strip; flick to coast |
| Drag a window by its title bar | A line shows where it will land; let go to drop it there, Esc to put it back |
| ⌃⌥ + scroll | Scroll the strip (mouse wheel or two fingers, anywhere) |
| ⌃⌥ = | Tidy: every column to the default width |
| ⌃⌥ U | Undo the last layout change (up to 10 per display) |
| ⌃⌥ G | Link the column to its right-hand neighbour (they move together) |
| ⌃⌥⇧ P | Pause / resume |

## Testing and release

See `RELEASE.md`: the simulated Mac (`hindola-sim`), the VM suite
(`scripts/vm-setup.sh`, `scripts/vm-test.py`) and the release pipeline.

## Stage Manager and floating apps

Hindola pauses itself while Stage Manager is on and resumes when it goes off.
The menu bar has "Float <front app>": that app's windows go back where they
were and Hindola leaves them alone (same as the Float switch in Settings > Apps).

## Crash safety

A guard process (the same executable with `--guard`) waits for Hindola to exit.
If it didn't quit cleanly (crash, Force Quit, kill -9), the guard relaunches
Hindola with `--restore`, which puts windows back from `originals.json` and
quits. VM check: `crash (kill -9) restores`.

## Known limits

- Windows on other Spaces leave the strip and return to their place; Hindola
  learns Spaces from public window lists, which lag a switch by a moment.
- Apps that size in steps (terminals) are given a slot up to about 24 pt
  larger than they use; apps with minimum sizes widen their column.
- After a crash, windows of one app with the same title that were parked in
  the same place (several Finder "Recents" past the screen edge) can come
  back in each other's spots: public APIs give no window identity.
- Real-trackpad gestures are posted synthetically in the VM tests; the feel of
  coasting is tuned by hand.
