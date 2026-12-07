# What's new in RestStop

## 1.1.0-alpha.1

The first alpha of 1.1. It is a test build: expect rough edges, and please say what you find.

**New**
- **Join rules.** The meeting alert has a Join button, and you decide what it opens: by calendar,
  by client (a name, word or email domain) and by meeting service, into an app (Zoom, Teams) or a
  browser, including a chosen Chrome profile. Set them up in Settings › Join.
- **Posture tips** that change each time, from a list you can edit.
- **A cleaner menu**, in three sections: Breaks, Meetings and Reminders.
- **A one-minute tour** on first launch, and again from Settings › General.

**Fixed**
- A late timer no longer restarts the countdown to your next break.
- Snooze never brings the next break closer, and Pause can't get round a break you've set as
  unskippable.
- A break no longer lands the moment you answer a meeting alert.
- The menu shows your real next meeting, not an all-day block.
- Working hours that run past midnight use the right day.

**Known limits**
- macOS asks for calendar access again after each new build, because the app isn't signed with an
  Apple developer identity.
- Pairing shares every setting between Macs, including Join rules, which name calendars and Chrome
  profiles that may differ on each Mac. Pairing has had no security review.
- The test alert in Settings has no Join button. A real event with a meeting link does.

**Install.** Download `RestStop.zip` from this release, unzip it, drag RestStop into Applications,
then follow step 3 of the [install notes](https://github.com/jasontreacy/RestStop#install) the first
time you open it.

## 1.0

The first release: screen breaks, smart pause, full-screen meeting alerts, blink and posture
reminders, keyboard shortcuts and pairing.
