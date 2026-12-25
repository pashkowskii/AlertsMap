# Contributing

Thank you for looking here. Reports, ideas, translations and code are all welcome.

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md). Vulnerabilities go through the [private form](SECURITY.md), not through issues.

**Never paste your token, and do not show where you are.** Choose another region before you take a screenshot, and replace real data with made-up data of the same shape. Do not publish details of a real attack.

## Before you write code

- A small fix can go straight to a pull request.
- For a new feature or a change of behavior open an issue first, so that your work is not lost.
- New dependencies need an agreement in an issue. The app has none now.

## Build

You need macOS 15.6 and Xcode 26.0, or newer. No certificate is needed to build and test:

```bash
./scripts/fetch-map.sh
swift test --package-path Packages/AlertsKit
xcodebuild -project AlertsMap.xcodeproj -scheme AlertsMap -destination 'platform=macOS' test
```

The first command downloads the large map, which is not in git. The app tests also draw every screen into `build/snapshots`. If the project lies in Documents, macOS asks whether the test app may read that folder: allow it, or keep the project somewhere else.

`./scripts/install.sh` installs the app. It signs with your "Apple Development" certificate and saves the team in `Config/Local.xcconfig`, which git ignores. Without such a certificate it makes its own in your login keychain.

A debug build has its own identifier, so it never touches the settings and the token of the installed app. If you give it a token, it talks to the real servers.

## Rules of the code

People may decide by this app whether to go to a shelter. [Architecture](docs/ARCHITECTURE.md) explains the parts and the reasons. The most important rules:

- “No alert” is shown only after a complete answer of alerts.in.ua that is not older than 45 seconds. Everything else is unknown.
- Targets never change the state of an alert. `AlertsCore` and `TargetsCore` do not import each other.
- The app says that an alert has ended. It never says that it is safe to go out.
- No arrival times and no distances to the user. A target is approximate and is shown with its possible error.
- The app never changes the volume of the Mac and never turns the sound on.
- The region changes only after a click.
- The limits of the requests are not raised.
- The token never gets into logs, error messages, tests or settings.
- Tests talk to no server and use made-up data and made-up tokens.
- Code, comments and documents are in English.

## Texts and translations

All texts of the interface live in the String Catalogs. English is the source. A new text needs a Ukrainian translation, with plural forms where there is a number; if you do not speak Ukrainian, say so in the pull request. To add another language, open an issue first.

## Map data

[Architecture](docs/ARCHITECTURE.md#map-files) describes how the two map files are built. A new `detail.bin` is never committed: it is published in a release of its own, and only its checksum changes in git.

## Commits and pull requests

- Commits follow [Conventional Commits](https://www.conventionalcommits.org/): `fix(alerts): keep the last state after a restart`. The subject is an imperative of at most 72 letters, the body says why.
- Branches use the same types: `feat/…`, `fix/…`, `docs/…`.
- One pull request does one thing. It has tests for a changed behavior, a line in `CHANGELOG.md` if users will notice it, and before and after pictures if it changes the interface.
- `main` stays linear, so pull requests are squashed or rebased.
