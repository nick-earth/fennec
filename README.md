<p align="center"><img src="docs/icon.png" width="128" alt="Fennec icon"></p>

<h1 align="center">Fennec</h1>

<p align="center">Every app at its own volume, on its own speakers.</p>

<p align="center">
  <a href="https://github.com/nick-earth/fennec/releases/latest"><img src="https://img.shields.io/github/v/release/nick-earth/fennec?label=download&color=965288" alt="Latest release"></a>
  <a href="https://github.com/nick-earth/fennec/actions/workflows/check.yml"><img src="https://github.com/nick-earth/fennec/actions/workflows/check.yml/badge.svg" alt="Check"></a>
  <a href="https://github.com/nick-earth/fennec/attestations"><img src="https://img.shields.io/badge/build-attested-2ea44f" alt="Build attested"></a>
  <img src="https://img.shields.io/badge/macOS-15%2B-555" alt="macOS 15 or later">
  <a href="LICENSE"><img src="https://img.shields.io/badge/licence-MIT-555" alt="MIT licence"></a>
  <a href="https://github.com/sponsors/nick-earth"><img src="https://img.shields.io/badge/sponsor-GitHub-db61a2?logo=githubsponsors&logoColor=white" alt="Sponsor on GitHub"></a>
  <a href="https://ko-fi.com/nickearth"><img src="https://img.shields.io/badge/Ko--fi-support-FF5E5B?logo=ko-fi&logoColor=white" alt="Support on Ko-fi"></a>
</p>

Fennec sits in your menu bar with its ears up while something is playing. Click it to see every app that makes sound, each with its own volume, a mute button and a choice of output: music on the speakers, a call in your headphones, one noisy game turned down. Clicking an app's icon mutes it too. It remembers what you chose for the next time each app plays.

The Mac's alert sounds have the top row. They can follow your sound output, so they stop coming out of the laptop when your headphones are in.

It lives only in the menu bar, with no window or Dock icon, and opening the panel never takes focus from the app you're in.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/panel-dark.png">
    <img src="docs/panel-light.png" width="368" alt="Fennec's panel with a volume slider and an output for alert sounds, Music, Safari, Podcasts, Messages and FaceTime calls">
  </picture>
</p>

## Install

Download `Fennec.dmg` from the [latest release](https://github.com/nick-earth/fennec/releases/latest), open it and drag Fennec to Applications. Needs macOS 15 or later.

Fennec is signed with a Developer ID and notarized by Apple, so it opens without a security warning. The first time, it asks for **System Audio Recording**: to turn one app down, Fennec takes its sound and plays it again quieter, and that's macOS's name for it. Alert sounds work without it.

To keep it running, right-click its menu bar icon and turn on **Open at Login**.

## How it works

Fennec uses Core Audio's process taps, which are part of macOS, so there's no driver or system extension to install. An app at full volume on its usual output is never touched. When you change one, macOS hands Fennec that app's sound and Fennec plays it at the volume and on the output you picked. If Fennec quits, every app goes back to playing by itself.

Using another per-app mixer on the same app at the same time can play it twice, so change each app in only one of them.

## Updates

On its second launch Fennec asks once whether to check for updates. If you say yes, it looks once a day; you can change that, or check now, from the menu you get by right-clicking the menu bar icon. When there's a new version, a small window opens to show what's new, and you can install it, leave it for later or skip that version. It installs with one click, but only if the download is signed with Fennec's Developer ID, notarized by Apple and newer than the copy you have.

## Privacy

Fennec collects nothing: no accounts, analytics or tracking. Sound passes through it on its way to your speakers and is never saved or sent anywhere. It only goes online to check for updates, if you allow it.

## Check a download

Every release is built from its tag by GitHub Actions, never on a personal Mac, and GitHub records which commit and workflow made each file. To check that a download came from this repository's code:

```bash
gh attestation verify Fennec.dmg --repo nick-earth/fennec
```

Each release's notes also list the files' SHA-256 checksums.

## Build

```bash
./build.sh           # build/Fennec.app
./build.sh install   # build and copy to /Applications
```

Needs the Command Line Tools (`xcode-select --install`). With Xcode 26 or later installed too, the icon also gets its dark and tinted versions for macOS 26. To see the outputs and apps Fennec can see without opening it:

```bash
build/Fennec.app/Contents/MacOS/Fennec --list
```

To run the checks (updates can't be faked, sound comes out right on every kind of output, settings survive), and to redraw the README pictures:

```bash
./test.sh
Tools/snapshot/snapshot.sh
```

## Release

```bash
./release.sh 1.0.1
```

This tags `main` and pushes the tag. GitHub Actions then asks for the release to be approved, builds, signs and notarizes Fennec, records where the files came from and makes a draft release with `Fennec.dmg` (for people) and `Fennec.zip` (for the updater). Read the draft and publish it.

GitHub runs the checks on every pull request and every push to `main`, and scans the code with CodeQL.
