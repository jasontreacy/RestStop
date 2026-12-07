# RestStop

A free menu bar app for macOS that reminds you to rest your eyes and makes sure you don't miss meetings.
Written from scratch in Swift. No account, no subscription, nothing sent off your Mac.

![The RestStop characters](docs/characters.png)

## What it does

- **Screen breaks**: every 20 minutes (adjustable) the screen frosts over for a short break, with an
  optional longer break every few rounds. A small heads-up appears first with Start now / Snooze / Skip.
- **Smart pause**: breaks hold off while the camera is on, while a call app is using the microphone,
  during calendar events, while a chosen app is in front, or while a video keeps the screen awake.
  It waits for you to stop typing, and restarts the timer when you've been away.
- **Meeting alerts**: a full-screen alert shortly before a calendar event (and optionally when a
  reminder is due), with a Join button when the event has a Zoom, Meet, Teams or similar link.
- **Join rules**: you decide which app opens each meeting. Match by calendar or client (names,
  words or email domains), then by meeting service, then open in the default app, a specific app
  (Zoom, Teams…) or a browser and Chrome-style profile. The list of meeting services is editable too.
- **Blink and posture reminders**: small pop-ups that don't interrupt typing. Posture reminders
  rotate through a list of short tips you can edit.
- **Keyboard shortcuts**: break now, long break, pause/resume, skip, snooze, open Settings. All editable.
- **Pairing**: up to 3 other Macs on the same network share settings and take breaks together.
  Pair with a 6-digit code.
- **Look**: see-through glass or solid colour, five tints, hand-drawn characters.
- **A one-minute tour** the first time you open it, with the real switches on each page. Take it
  again any time from Settings › General.

## Install

RestStop needs macOS 14.2 (Sonoma) or newer. It runs on Apple silicon and Intel Macs. The glass look
needs macOS 26 or newer; older versions get a frosted look instead.

### Option 1: download the app

1. Download **[RestStop.zip](https://github.com/jasontreacy/RestStop/releases/latest/download/RestStop.zip)**.
2. Double-click the zip, then drag **RestStop** into your **Applications** folder.
3. Open RestStop. The first time, macOS will say it can't check the app for malicious software. That
   is expected: the app is free and isn't registered with Apple's paid developer programme.
   Click **Done**, open **System Settings › Privacy & Security**, scroll down to the message about
   RestStop and click **Open Anyway**.

If you're comfortable in Terminal, this one line does the same as step 3:

    xattr -dr com.apple.quarantine /Applications/RestStop.app

That link is the latest finished version. Test builds of the next one are on the
[Releases page](https://github.com/jasontreacy/RestStop/releases), marked "Pre-release", and
[CHANGELOG.md](CHANGELOG.md) says what is in each.

### Option 2: build it yourself

This skips the warning above, because your Mac trusts apps it built itself. It needs Xcode, or
Apple's command line tools (`xcode-select --install`). In Terminal:

    git clone https://github.com/jasontreacy/RestStop.git
    cd RestStop
    ./install.sh

That builds the app, puts it in Applications and opens it.

## Using it

- A pair of eyes appears in the menu bar. Click them for the menu and Settings. If your menu bar is
  full and you can't see them, open RestStop again from Applications: that always brings up Settings.
- The first time it opens, RestStop offers a short tour. Skip it if you like; nothing depends on it.
- Meeting alerts, calendar pausing, blink and posture reminders, pairing and opening at login are
  all off until you turn them on in Settings.
- macOS asks for **Calendar** (and **Reminders**) access when you turn on meeting alerts, and for
  **Local Network** access when you turn on pairing. RestStop asks for nothing else.
- To remove it, quit RestStop from its menu and drag it from Applications to the Bin.

## Good to know

- Pairing is meant for your own Macs on a network you trust, such as home. Messages between paired
  Macs are encrypted, but the code has not had an outside security review.
- Pairing is Mac to Mac only. There is no iPhone or iPad app.
- Every build you make yourself counts as a new app to macOS, so it asks again for Calendar and
  Local Network permission after each rebuild.

## Where things are

| File | What it holds |
| --- | --- |
| `Sources/Engine.swift` | The break timer and its rules |
| `Sources/Sensors.swift` | Camera, microphone, idle and calendar checks |
| `Sources/Alerts.swift` | Meeting and reminder alerts, and opening a meeting the way a Join rule says |
| `Sources/JoinRules.swift` | Join rules and meeting services: which link, which rule fits |
| `Sources/JoinRulesView.swift` | The Join tab in Settings |
| `Sources/Windows.swift` | Break screen, heads-up panel, reminder pop-ups, glass look |
| `Sources/Doodles.swift` | The cartoon characters, app icon and menu bar eyes |
| `Sources/Sync.swift` | Pairing and syncing between Macs |
| `Sources/Hotkeys.swift` | Global keyboard shortcuts |
| `Sources/SettingsView.swift` | The Settings window |
| `Sources/Tour.swift` | The first-launch tour |
| `Sources/Settings.swift` | Every setting and its default |
| `Sources/App.swift` | Menu bar item and start-up |
| `build.sh` | Builds `build/RestStop.app` |
| `install.sh` | Builds, then installs into Applications |
| `test.sh` | Runs the logic checks in `Tests/` (no windows needed) |
| `smoke.sh` | Starts every screen once and saves a picture of each (used by the build check on GitHub) |

## Developer checks

    ./test.sh                                                                       # Join rules, settings and working-hours checks
    ./build.sh
    build/RestStop.app/Contents/MacOS/RestStop --render-sheet docs/characters.png   # picture of every character
    open -n build/RestStop.app --args --demo-break                                  # show a break straight away
    open -n build/RestStop.app --args --demo-alert                                  # show a test meeting alert
    open -n build/RestStop.app --args --demo-settings join                          # open Settings on one tab
    open -n build/RestStop.app --args --demo-tour                                   # show the tour

Quit RestStop first: a second copy closes itself straight away. Other switches are `--demo-rule`, `--demo-join-alert`,
`--demo-warning`, `--demo-reminder` and `--demo-menu`.

Every push to a branch is also built on GitHub (`.github/workflows/build.yml`): it runs the logic
checks, builds the app, then starts every screen once with `smoke.sh`. The run's Artifacts hold the
built app and a picture of each screen.

To publish a build, push a tag: `git tag v1.1.0-alpha.1 && git push origin v1.1.0-alpha.1`. The same
checks run, then the app goes on the Releases page with that version's part of `CHANGELOG.md` as its
notes. A tag with a dash in it is marked as a pre-release.

## Licence

MIT. See [LICENSE](LICENSE). Use it, change it, share it.
