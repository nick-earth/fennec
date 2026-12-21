# Security

Fennec handles the sound of your other apps, so it keeps to a few firm rules.

## What Fennec promises

- **Sound is never saved or sent.** It goes from the app to your speakers through memory, a few milliseconds at a time. Nothing is written to disk and no part of Fennec that handles sound uses the network.
- **It only touches apps you've changed.** An app at full volume on its usual output plays by itself, with no tap on it. Put it back to normal and its tap is removed.
- **It never listens to a microphone.** Where an output device has a microphone of its own, Fennec turns that part off for itself.
- **It installs nothing.** No driver, helper, system extension or administrator rights. If it quits or crashes, macOS removes its taps and every app plays as normal.
- **The panel never takes focus.** It opens without making Fennec the active app. Fennec comes to the front only for About and updates: the one question about automatic checks, a check you started, and, if you've turned automatic checks on, the window offering a new version.
- **Updates can't be faked.** An update replaces Fennec only if it's signed with Fennec's Developer ID (team SWL693359D), notarized by Apple, and newer than the copy you have. The zip is checked for links and unsafe paths before it's unpacked.

Two things have no public macOS interface, so Fennec uses the system's own: asking whether it has the sound permission (the TCC framework), and finding which app a helper process belongs to. Both only read.

## Reporting a problem

Please report security problems privately through GitHub's **Report a vulnerability** button on this repository's Security tab rather than in a public issue. Include your macOS version and a way to make the problem happen.
