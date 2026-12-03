# notchify-macos

Notchify is licensed under GPL-3.0. See [upstream attribution and modification notices](NOTICE.md).

## Build locally

Open `notchify-macos.xcodeproj` in full Xcode, let it resolve the pinned packages, and run the `notchify-macos` scheme on My Mac. The app appears in the menu bar as notchify-macos. This development fork uses its own bundle identity and has upstream software updates disabled.

Expand the notch to see the full panel. Home summarizes enabled features. Return within five seconds to resume your last tab, or after five seconds to open Home. The timer and its settings are on **Home** and the **Notes** section offers the microphone button, capture shortcut, Notes window, and Apple Notes export. For global capture, grant the requested input permission in System Settings. For Apple Notes copies, grant Notchify Automation access to Notes.

Use **Reminders** to connect to Apple Reminders. Use the plus button on Home to pin more apps and right-click a shortcut to remove it. Under **Settings → Features**, you can also control Buddy’s occasional wellness messages and the countdown beside the notch.

This build pauses the Codex and Claude integrations. The existing Claude hook skips Notchify when the bridge is offline.

## Live lyrics

Open **Settings → Features** to choose which sections appear in the notch and manage voice capture and alerts independently. Hiding a section keeps its saved data.

Enable **Live lyrics** in **Settings → Features**. Notchify looks up the current song and shows the current line beneath the playback controls on Home. Word highlighting follows exact word timestamps when available. Long lines advance through chunks sized to the player. Tracks with line timestamps advance line by line. Apple Music and the Pear Desktop controller can supply playback data. A browser or TV source needs to expose usable song metadata and position through a supported controller.

## Install a local update

Quit the existing app and replace it with the new notchify-macos build. The bundle ID stays `local.notchify.mac` so macOS can retain the same preferences and locally saved notes and timer history. Local ad-hoc builds may prompt again for a macOS privacy permission.

## Run local checks

```sh
swiftc -parse-as-library Tests/FocusChecks.swift boringNotch/FocusCycle.swift -o /tmp/notchify-focus
/tmp/notchify-focus
python3 Tests/ClaudeHookChecks.py
swiftc -D NOTCHIFY_PROTOCOL_TESTS -parse-as-library Tests/CodexProtocolChecks.swift \
  boringNotch/NotchifyAgents.swift -o /tmp/notchify-codex
/tmp/notchify-codex
```
