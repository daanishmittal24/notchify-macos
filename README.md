# notchify-macos

<img src="boringNotch/Assets.xcassets/AppIcon.appiconset/notchify-macos-256@1x.png" width="96" alt="notchify-macos app icon">

A native macOS notch dashboard for playback, focus, and quick actions. Hover over the notch to open Home. The collapsed notch can show Buddy, playback activity, or a running focus countdown.

- Music controls and synchronized lyrics in the expanded player
- Pomodoro controls on Home and a separate countdown pill
- Buddy animations and optional wellness messages
- Calendar, Apple Reminders, pinned apps, and a file shelf with AirDrop
- Hold-to-record voice notes, with optional export to Apple Notes
- Volume and brightness HUDs

## Build from source

The project targets macOS 14 and later. Open [notchify-macos.xcodeproj](notchify-macos.xcodeproj) in Xcode, resolve the Swift packages, and run the **notchify-macos** scheme. The current build is for local development.

See [setup and verification notes](NOTCHIFY.md) for permissions and local checks.

## License and credits

Licensed under [GPL-3.0](LICENSE). This project is a modified fork of [boring.notch v2.7.3](https://github.com/TheBoredTeam/boring.notch/tree/v2.7.3). See the [upstream credits and modification notice](NOTICE.md) and [third-party licenses](THIRD_PARTY_LICENSES).
