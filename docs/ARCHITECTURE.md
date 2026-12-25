# Architecture

Alerts Map is a native menu bar app: SwiftUI for the interface, AppKit for the menu bar, the panel, the windows and the drawing of the maps. It has no Dock icon, no server of its own and no third-party code.

- [Modules](#modules)
- [The path of an alert](#the-path-of-an-alert)
- [When the state is unknown](#when-the-state-is-unknown)
- [Requests](#requests)
- [Targets](#targets)
- [Token](#token)
- [Map files](#map-files)
- [Tests](#tests)
- [Rules that must not be broken](#rules-that-must-not-be-broken)
- [Reasons for the main decisions](#reasons-for-the-main-decisions)

## Modules

| Folder | What it does |
|---|---|
| `Packages/AlertsKit/Sources/BaseCore` | Regions and their names, search, location of a point, the two map files, network and time |
| `Packages/AlertsKit/Sources/AlertsCore` | Alerts: requests, decoding, the state of a region, events, the banner |
| `Packages/AlertsKit/Sources/TargetsCore` | Targets: the stream of NEPTUN, decoding, movement, grouping of the marks |
| `AlertsMap` | `AppController` puts the parts together, the models hold what the interface shows |
| `AlertsMap/Panel`, `AlertsMap/Setup` | The panel and its pages: the map, the settings, the first run |
| `AlertsMap/Map` | The small map of the panel and the marks |
| `AlertsMap/BigMap` | The large map: window, drawing, list of targets |
| `AlertsMap/Banner` | The banner above all windows |
| `AlertsMap/Services` | Settings, Keychain, notifications and sounds, location, power |
| `AlertsMapTests` | Tests of the app and pictures of every screen |
| `scripts` | Installation, the map files, the app icon |
| `Config` | Signing. `Local.xcconfig` with your own team is not in git |

`AlertsCore` and `TargetsCore` both use `BaseCore` and do not know about each other. `AlertsMap/` and `AlertsMapTests/` are synchronized with the Xcode project, so a new file in them needs no change of `project.pbxproj`.

## The path of an alert

```text
AlertsPoller → AlertsClient → AlertsPayload → AlertsSnapshot → AlertsReport
                                                                    ↓
     menu bar, panel, maps ← HomeStatus.evaluate ← AlertsModel (region, clock)
     sound, notification, banner ← HomeEventDetector ← the change of the state
```

- `AlertsPayload` counts the records it cannot read. With one of them the snapshot is not complete and cannot confirm “No alert”.
- `AlertsSnapshot` finds the regions of every record. A hromada that is not on the map becomes its whole raion: a warning too many is better than one too few.
- `HomeStatus.evaluate` is a pure function of the report, the region and the clock. `AlertsModel` calls it after every answer and at the moment when an answer gets old, so a hanging request cannot keep an old state alive.
- `ClearConfirmation`, the proof of “No alert”, can be created only inside `AlertsCore`. The interface cannot claim it by mistake.
- `HomeEventDetector` compares confirmed states only. “Red, unknown, calm” still reports the end, and nothing is reported as ended while the state is unknown.
- Alerts that have lasted for weeks count as calm for the sounds, so that a new threat on top of them is news.

## When the state is unknown

| Reason | Cause |
|---|---|
| `loading` | No answer yet |
| `noConnection` | No answer, an error of the server, or the last one is older than 45 seconds |
| `incomplete` | A part of the answer could not be read and nothing was found for the region |
| `tokenMissing`, `tokenRejected`, `tokenLocked` | There is no token, the server refused it, or macOS does not let the app read it |
| `homeNotSet` | No region is chosen |

The last known state is still shown, marked as old. A lost connection is reported once after 5 minutes, but not while the Mac sleeps and not in the first minute after it wakes up.

## Requests

| | alerts.in.ua | NEPTUN |
|---|---|---|
| How | One request every 15 seconds, at most 8 in a minute | One WebSocket. While it does not work, one request every 15 seconds |
| When | Always, after a token is saved | Only while the panel or the large map is open, and a minute after that. Never before the first run is finished |
| Sent | The token | The name and the version of the app |
| After an error | Longer pauses, `Retry-After` is respected | Pauses from 1 to 60 seconds, `Retry-After` is respected |

Most requests to alerts.in.ua only ask whether something has changed since the last answer. Every fourth one asks for the whole list. An empty list is asked for twice, because two regions have been under an alert for years. Neither connection keeps cookies or a cache.

## Targets

NEPTUN collects reports from public Telegram messages. `Target.reckoned` moves a mark along its last known course for a limited time, and its circle grows with the possible error. After that the mark stops, fades and leaves the map. A course that is not known is not invented. A circle larger than 100 km is not drawn, the report stays only in the list.

`IsolationTests` runs the alerts with and without a noisy stream of targets and compares every state and event.

## Token

The token is a generic password in the login keychain. `APIToken` never prints its value.

macOS ties the item to the signature of the app. With an Apple certificate that is the team, so an update can read it. Without a team it is one exact build, so macOS asks after every update. Therefore:

- The token is read away from the main thread, and the icon is there at once.
- If macOS has not answered after 3 seconds, or the answer is no, the state is `tokenLocked`: unknown, with one notification without a sound.
- Every error except “there is no such item” is `tokenLocked`. It never looks like a missing token.
- **Try again** reads it once more, and entering the token again gives the access to the new build.

## Map files

| | `map.bin` | `detail.bin` |
|---|---|---|
| Contents | Borders and names of 27 oblasts, 136 raions and 1,469 hromadas | Roads, railways, water, forests, built-up areas, settlements |
| Used by | The panel, the search, the location, the large map | The large map |
| Size | 0.4 MB | 17 MB |
| Where | In git | A file of the release `map-…`, its checksum is in `scripts/map/detail.sha256` |
| Format | Described in `MapFile.swift` | Described in `DetailFile.swift` |

To build them again:

```bash
cd scripts/map && npm ci && npm run build
```

The commands for `detail.bin` are at the top of `scripts/map/build-detail.py`. It needs Python and downloads the sources. To publish a new one:

1. Put its checksum into `scripts/map/detail.sha256` and the name of the new release into `scripts/fetch-map.sh`.
2. Publish `detail.bin` in a release with that name. Mark it as not the latest, so that it does not hide the release of the app, and add the notices of [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md).
3. Never change or delete the file of an old release: older versions of the app need it to be built.

The Xcode project checks the checksum before every build that needs it, and says what to do if the file is missing.

## Tests

- The package has tests with a made-up server and a clock that moves only when the test says so.
- The app tests check the texts in both languages and draw every screen into `build/snapshots`, to be looked at by a person.
- A test fails if a text has no translation, if there is Ukrainian in the code of the app, or if something in it could change the volume.
- `LIVE=1 swift test --filter LiveTests` talks to the real NEPTUN, and `LIVE_WINDOW` opens the real window to measure it. Both run only by hand, never in CI.

## Rules that must not be broken

- “No alert” is shown only after a complete answer of alerts.in.ua that is not older than 45 seconds.
- Targets never change the state of an alert.
- The app says that an alert has ended, never that it is safe to go out.
- No arrival times and no distances to the user.
- The app never changes the volume of the Mac.
- The region changes only after a click.
- The token never gets into logs, error messages, tests or settings.
- The bundle identifier `io.github.pashkowskii.AlertsMap` is final: the token and the permissions are tied to it.

## Reasons for the main decisions

- **Unknown instead of a guess.** A wrong “No alert” is the worst mistake this app can make, so every doubt becomes a question mark.
- **The whole country in every request.** The answer is small, the list and the map need it, and the service does not learn the region of the user.
- **A map inside the app.** A map service would see which place the user looks at, and it would fail together with the network.
- **`detail.bin` outside of git.** Every new version would add 17 MB to the history for ever. This also keeps the ODbL data apart from the MIT code.
- **The app plays the sounds itself.** A notification is silent in a Focus mode, but a warning should still be heard.
- **No App Sandbox.** The app is not made for the App Store.
