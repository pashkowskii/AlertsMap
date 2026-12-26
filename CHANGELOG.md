# Changelog

All notable changes of this project are written here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the versions follow [Semantic Versioning](https://semver.org/).

## [1.0.2] – 2026-12-26

### Alerts

- An alert in a part of your region says its level in words: in the notification, in the panel and in the menu bar. Before, a yellow and a red one had the same text.
- VoiceOver says the level of every alert in the list and on the large map.

### Maps

- The list of targets and the marks on the large map say “3 min ago” instead of “3 min”, which could be read as the time until the target arrives.
- The time next to a mark on the large map no longer covers other marks, and covers the names of towns only when there is no free side.
- Long names of regions are no longer cut off on the large map and in the list of alerts.

## [1.0.1] – 2026-12-26

### Interface

- In English, targets show their accuracy as “±40 km” instead of “error 40 km”, which looked like a failure of the app.

## [1.0.0] – 2026-12-25

The first public version.

### Alerts

- The state of your oblast, raion or hromada in the menu bar, with the threat and the duration of an alert.
- “No alert” only after a complete answer of alerts.in.ua from the last 45 seconds. Otherwise the state is unknown, with the reason.
- Sounds and notifications for a red alert, a yellow alert, an alert in a part of the region, and the end of an alert.
- A silent banner for a red alert above all windows, and waking the display. Both can be turned off.
- If macOS does not let the app read its token, the panel says so and offers to try again.

### Maps

- The map and the list of all alerts in the panel.
- A large map in a window or in full screen, down to villages, roads and rivers. It works without a map service.
- Approximate targets of NEPTUN with their possible error. They never change the state of an alert and can be turned off.

### Setup

- The first run in three steps: the region, the token and the notifications.
- Search for a region by a part of its name, in Ukrainian and in English, or by location after a click.
- Suggestions to change the region on a trip, off by default.
- Opening at login, and keeping a plugged-in Mac awake.

### Interface

- English and Ukrainian, light and dark, VoiceOver labels.

### Installation

- `install.sh` builds, signs and installs the app, with an "Apple Development" certificate or with its own one. It checks macOS, Xcode, the free space and the rights before it changes anything. If an update fails, the old version stays.
- A step by step guide for people who have never used Terminal.

[1.0.2]: https://github.com/pashkowskii/AlertsMap/releases/tag/v1.0.2
[1.0.1]: https://github.com/pashkowskii/AlertsMap/releases/tag/v1.0.1
[1.0.0]: https://github.com/pashkowskii/AlertsMap/releases/tag/v1.0.0
