<div align="center">

<img src="AlertsMap/Assets.xcassets/AppIcon.appiconset/icon_128@2x.png" width="112" alt="Alerts Map icon">

# Alerts Map

**Air raid alerts in Ukraine, in the menu bar of your Mac**

[![CI](https://github.com/pashkowskii/AlertsMap/actions/workflows/ci.yml/badge.svg)](https://github.com/pashkowskii/AlertsMap/actions/workflows/ci.yml)
[![MIT license](https://img.shields.io/badge/license-MIT-blue)](LICENSE)
![macOS 15.6 or newer](https://img.shields.io/badge/macOS-15.6%2B-black?logo=apple)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)

[Install](#install-and-update) · [Permissions](#permissions) · [Questions](#questions) · [Privacy](#privacy-and-data) · [Sources](#sources) · [Contribute](CONTRIBUTING.md)

</div>

> [!WARNING]
> **Alerts Map does not replace the siren or the official warnings.** It needs the internet, a running Mac and two services that it does not control, so it can be late, wrong or silent. Never rely on it alone. When you hear the siren, go to a shelter.

![The large map with alerts, approximate targets and their list](docs/images/large-map.png)

Alerts Map shows at a glance whether there is an alert in your oblast, raion or hromada. It warns you with a sound, a notification and a banner, and shows the whole country on a map. It says “No alert” only when a complete answer of the server from the last 45 seconds confirms it. Everything else is shown as unknown.

| The panel | Search for a region | Settings |
|---|---|---|
| ![The state of the region, the map and the list of alerts](docs/images/map.png) | ![Regions found by a part of their name](docs/images/region.png) | ![Settings inside the panel](docs/images/settings.png) |

<sub>The alerts and the targets in the pictures are invented.</sub>

## Features

- **Menu bar.** A silhouette of Ukraine when it is calm, a yellow or red pill with the threat and its duration during an alert, a question mark when the state is not known.
- **Panel** with the state of your region, the map and the list of all alerts.
- **Large map** in a window or in full screen, down to villages, roads and rivers. It is a file inside the app, so nobody learns which place you look at.
- **Sounds and notifications** for a red alert, a yellow alert, an alert in a part of your region, and the end of an alert. Each sound can be turned off. The app never changes the volume of the Mac: if the sound is off, it stays silent.
- **A silent banner** for a red alert, above all windows and apps in full screen. It never says where you are.
- **Region by location**, if you ask for it. The region never changes without your click.
- **Approximate targets**, which can be turned off: drones, missiles and guided bombs reported by NEPTUN. They can be wrong, late or missing, and they never change the state of the alert.
- **Interface** in English and Ukrainian, light and dark, with VoiceOver labels.

## Install and update

There is no ready-made download yet: an app that Apple has not notarized is blocked on other computers, and notarization needs a paid account. So you build Alerts Map yourself, with one command.

**New to Terminal? Follow the [step by step guide](docs/INSTALL.md).** It explains every step, every window and what to do if something goes wrong.

In short:

1. Have macOS 15.6 and [Xcode](https://apps.apple.com/app/xcode/id497799835) 26.0, or newer. Open Xcode once after its installation. You do not need a developer account.
2. Ask for a free token on [alerts.in.ua](https://alerts.in.ua/api-request). It may take a while until it arrives.
3. Run in Terminal:

```bash
git clone https://github.com/pashkowskii/AlertsMap.git
cd AlertsMap
./scripts/install.sh
```

4. If macOS asks for the password of the keychain, enter the password of your Mac and choose **Always Allow**.
5. Click the icon in the menu bar, choose your region, paste the token and allow the notifications. **No alerts arrive before that.**

The script checks that everything needed is there, downloads the large map, builds and signs the app, and puts it into `/Applications/Alerts Map.app`. It uses your "Apple Development" certificate if you have one, otherwise it makes its own in your login keychain. [What is the difference](docs/INSTALL.md#why-macos-asks-for-the-password).

To update, run `git pull` and the script again. The token and the settings stay.

> [!IMPORTANT]
> Without an Apple certificate macOS asks after **every update** whether the app may read its token. Until you choose **Always Allow**, the app shows “Status unknown” and **does not warn you**. Update when it is calm, and check that the state is known again.

## Permissions

All of them can be changed in System Settings.

| Permission | What it is for | Without it |
|---|---|---|
| Access to the token in the keychain | Asking alerts.in.ua about alerts | The state is unknown and no alerts arrive |
| Notifications | Messages about alerts and their end | Only the sound and the banner for a red alert |
| Location | Suggesting your region, only after you press **Find** or turn on suggestions for trips | You choose the region by its name |
| Login items | Opening the app together with the Mac | You start the app yourself, and it does not warn you before that |

## Questions

**Can I rely on it?** Not on it alone. The app says when it does not know the state, but a sleeping or offline Mac cannot warn anybody. Keep the siren, the official app on your phone and other sources.

**It says “Status unknown”. What now?** Follow the sirens and the official warnings. The panel says what is wrong: no connection, a rejected token or no access to the token.

**Why do I need a token?** alerts.in.ua gives its data only to those who asked for a token. Everyone uses their own, it is free.

**Does it work while the Mac sleeps?** No. **Keep the Mac awake** in the settings prevents the sleep while the Mac is plugged in and its lid is open.

**Why is there no sound?** The app never touches the volume of your Mac. Press **Check** in **Settings → Warnings** to hear how loud it is now.

**Where do the targets come from?** NEPTUN collects them from public Telegram messages. They are approximate. The circle around a mark is its possible error. The app never says when a target arrives or how far it is from you.

**Can I trust it?** You build it from the sources you can read. [Security](SECURITY.md) says what is protected and what is not.

## Privacy and data

| What | Where |
|---|---|
| Token | Keychain Access → login → "Alerts Map: alerts.in.ua token" |
| Your region and other settings | `~/Library/Preferences/io.github.pashkowskii.AlertsMap.plist` |
| Certificate, if the script made one | Keychain Access → login → "Alerts Map local signing" |

- **The token** is only in the keychain of this Mac and is sent only to `api.alerts.in.ua`.
- **Your region is saved as plain text**, like the settings of most apps. Programs that run as you can read it, and so can a backup. Encrypting it would not help, because the key would have to lie next to it. FileVault protects it if the Mac is lost.
- **alerts.in.ua** sees the address of your network and your token, but not your region: the app always asks about the whole country.
- **NEPTUN** sees the address of your network and the name of the app. It gets neither the token nor the region. The app connects to it only while the panel or the large map is open and the targets are on, and disconnects a minute later. Before the first run is finished it does not connect at all.
- **The location** is found by macOS with the help of Apple, used once on this Mac, and neither kept nor sent anywhere by the app.
- There is no account, no analytics and no server of our own. The app does not write logs.

## Remove

1. Turn off **Open at login** in the settings, then quit the app with a right click on its icon.
2. Move `/Applications/Alerts Map.app` and the folder with the source code to the Trash. The files of the build are in `~/Library/Caches/io.github.pashkowskii.AlertsMap.build`, delete them too.
3. Remove the token, the settings and the permissions:

```bash
security delete-generic-password -s io.github.pashkowskii.AlertsMap
defaults delete io.github.pashkowskii.AlertsMap
tccutil reset All io.github.pashkowskii.AlertsMap
```

4. If the script made a certificate, delete it together with its private key:

```bash
security delete-identity -c "Alerts Map local signing"
```

## Development

```bash
# The large map, 17 MB, is not in git
./scripts/fetch-map.sh

# Logic: alerts, targets, regions, map files
swift test --package-path Packages/AlertsKit

# Interface
xcodebuild -project AlertsMap.xcodeproj -scheme AlertsMap -destination 'platform=macOS' test
```

No certificate is needed for this. Debug builds have their own identifier, so they never touch the settings and the token of the installed app. The tests talk to no server.

- [Installation](docs/INSTALL.md) – step by step, with the possible problems
- [Contributing](CONTRIBUTING.md) – how to report, build and send a change
- [Architecture](docs/ARCHITECTURE.md) – modules, data, the map files and the rules of the project
- [Changelog](CHANGELOG.md)

## Sources

- Alerts: [alerts.in.ua](https://alerts.in.ua/)
- Approximate targets: [NEPTUN](https://neptun.in.ua/)
- Borders of the regions: [ukrainian_geodata](https://github.com/slawomirmatuszak/ukrainian_geodata), CC BY 4.0, simplified and renamed
- Large map: © [OpenStreetMap](https://www.openstreetmap.org/copyright) contributors and [Overture Maps Foundation](https://overturemaps.org/), ODbL. © ESA WorldCover project, contains modified Copernicus Sentinel data, CC BY 4.0. Made with [Natural Earth](https://www.naturalearthdata.com/)

## License

The code is under the [MIT license](LICENSE). **The map files are not:** `detail.bin` is under the ODbL and `map.bin` under CC BY 4.0. If you share or change them, read the [third-party notices](THIRD_PARTY_NOTICES.md).
