# Security

People may decide by this app whether to go to a shelter, so reports about a false “No alert” come first, together with reports about the token.

## Report a vulnerability

Please do not open a public issue. Use [**Report a vulnerability**](https://github.com/pashkowskii/AlertsMap/security/advisories/new) in the Security tab: only the maintainer sees it.

Describe what an attacker can do, how to repeat it, and the versions of Alerts Map and macOS. Use made-up data and never attach your own token or region.

Alerts Map is maintained by one person in free time. The aim is to answer within a week. After a fix is released, the report is published with your name, if you want that.

## Supported versions

Only the latest release and `main` get fixes.

## What is protected

- The token is only in the login keychain and is not synchronized. It is sent only to `api.alerts.in.ua` over `https`. It is never written to settings, logs or error messages.
- “No alert” needs a complete answer of alerts.in.ua that is not older than 45 seconds. If the token cannot be read, the connection is lost or a part of the answer is damaged, the state is unknown.
- The data of NEPTUN cannot change the state of an alert. The two parts of the code do not know about each other, and a test checks it.
- NEPTUN gets neither the token nor the region, and no cookies are kept.
- There is no account, no server of our own, no analytics and no crash reporting.
- The large map is downloaded once by a script and is used only if its checksum is right.

## What is not protected

- **The region in the settings.** It is saved as plain text in `~/Library/Preferences/io.github.pashkowskii.AlertsMap.plist`. Encryption would not help, because the key would have to lie next to it.
- **An unlocked Mac.** Anyone who uses it can see your region in the panel.
- **Programs that run as you.** They can read the settings. macOS asks before another program reads the token.
- **Wrong data of the sources.** If alerts.in.ua or NEPTUN is wrong, the app is wrong too.
- **The address of your network.** Both services see it, like every website.

A way around the first list is a vulnerability. The second list is known, but ideas about it are welcome as issues.
