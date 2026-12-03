# notchify-macos

<img src="boringNotch/Assets.xcassets/AppIcon.appiconset/notchify-macos-256@1x.png" width="96" alt="notchify-macos app icon">

**Music, focus, and a little face at the top of your Mac.**

Hover over the notch to open your dashboard. Collapse it to leave room for Buddy, now playing, or the running focus countdown.

[Download the latest DMG](https://github.com/daanishmittal24/notchify-macos/releases/latest) · [Build from source](#build-from-source)

## What you can do

| Feature | What it does |
| --- | --- |
| Music | Control playback and read synced lyrics in the open player. If only plain lyrics are available, you can open those too. |
| Focus | Start, pause, skip, and reset Pomodoro sessions from Home. A separate countdown can stay visible beside the collapsed notch. |
| Buddy | See the animated companion and opt into adjustable water, stretch, and eye-rest reminders. |
| Notes and reminders | Hold Fn or use the on-screen button to record a voice note. Copy captures to Apple Notes if you choose, or see unfinished tasks from Apple Reminders. |
| Quick actions | See your calendar, pin apps, and drop files into the Shelf to share them with AirDrop. |
| System HUD | Optionally use the notch for volume and brightness. macOS must grant the running app permission to handle media keys. |

## Install

1. Open the DMG and drag **notchify-macos** to **Applications**.
2. Launch the app and hover over the notch. Open **Settings → Features** to choose what appears.
3. Grant permissions for the features you use. This is an ad-hoc-signed development build. macOS may require permission again after an update.

## Build from source

Open [notchify-macos.xcodeproj](notchify-macos.xcodeproj) in Xcode, resolve the Swift packages, and run the **notchify-macos** scheme. The project targets macOS 14 and later. See the [setup and verification notes](NOTCHIFY.md).

## License and credits

Licensed under [GPL-3.0](LICENSE). This project is a modified fork of [boring.notch v2.7.3](https://github.com/TheBoredTeam/boring.notch/tree/v2.7.3). See the [upstream credits and modification notice](NOTICE.md) and [third-party licenses](THIRD_PARTY_LICENSES).
