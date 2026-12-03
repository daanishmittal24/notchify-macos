# notchify-macos

<img src="Notchify/Assets.xcassets/AppIcon.appiconset/notchify-macos-256@1x.png" width="96" alt="notchify-macos app icon">

**Music, focus, and a little face at the top of your Mac.**

Hover over the notch to open your dashboard. Collapse it to leave room for Buddy, now playing, or the running focus countdown.

[Download the latest DMG](https://github.com/daanishmittal24/notchify-macos/releases/latest) · [Build from source](#build-from-source)

## Notchify on macOS

![Notchify’s expanded Shelf with the Home, Notes, Reminders, and Shelf tabs, Music Buddy, and AirDrop](docs/media/notchify-shelf.jpg)

The Shelf in the running macOS app.

## Launch video

[![Animated Notchify launch demo showing Buddy, the music player, Pomodoro, voice notes, and Reminders](docs/media/notchify-launch.gif)](https://github.com/daanishmittal24/notchify-macos/releases/download/v2.8.28/notchify-macos-launch.mp4)

[Watch the 25-second launch video with sound (MP4)](https://github.com/daanishmittal24/notchify-macos/releases/download/v2.8.28/notchify-macos-launch.mp4). Music by [Sascha Ende](https://ende.app/en), [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/).

## What you can do

| Feature | What it does |
| --- | --- |
| Music | Control playback and read synced lyrics in the open player. If only plain lyrics are available, you can open those too. |
| Focus | Start, pause, skip, and reset Pomodoro sessions from Home. A separate countdown can stay visible beside the collapsed notch. |
| Buddy | Keep Buddy beside the notch during playback, with animated headphones and floating music notes. Opt into adjustable wellness reminders. |
| Notes and reminders | Hold Fn or use the on-screen button to record a voice note. Copy captures to Apple Notes if you choose, or see up to three unfinished Apple Reminders on Home and the full list in the Reminders tab. |
| Quick actions | See your calendar, pin apps, and drop files into the Shelf to share them with AirDrop. |
| System HUD | Optionally use the notch for volume and brightness. macOS must grant the running app permission to handle media keys. |

## Install and open for the first time

1. Open the DMG from [GitHub Releases](https://github.com/daanishmittal24/notchify-macos/releases/latest) and drag **notchify-macos** to **Applications**.
2. Open **notchify-macos** from Applications. The GitHub build is ad hoc signed, and macOS may show “Apple could not verify” because Apple hasn’t notarized it.
3. If you trust the download and want to continue, click **Done**, then open **System Settings → Privacy & Security**. Scroll to **Security** and click **Open Anyway** next to the Notchify message.
4. Confirm the prompt and authenticate if asked. If **Open Anyway** is missing, try opening the app again and return to Privacy & Security. [Apple’s first-launch instructions](https://support.apple.com/en-us/102445)
5. Hover over the notch and open **Settings → Features** to choose what appears. Grant only the permissions for features you use. macOS may ask again after an update.

## Build from source

Open [notchify-macos.xcodeproj](notchify-macos.xcodeproj) in Xcode, resolve the Swift packages, and run the **notchify-macos** scheme. The project targets macOS 14 and later. See the [setup and verification notes](NOTCHIFY.md).

## License and credits

Licensed under [GPL-3.0](LICENSE). See the [upstream credits and modification notice](NOTICE.md) and [third-party licenses](THIRD_PARTY_LICENSES).
