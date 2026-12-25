# How to install Alerts Map

You do not have to know how to program. You install one free app from Apple, ask for a free token, copy a few lines into Terminal, and the script does the rest.

Most of the time goes to the download of Xcode, and you do not have to sit next to it.

> [!WARNING]
> Alerts Map does not replace the siren or the official warnings. Until you finish step 4, it does not warn you at all. Keep your other sources of alerts, also after it.

## What you need

- A Mac with macOS 15.6 or newer. To check it, open the Apple menu in the top left corner of the screen and choose **About This Mac**.
- The password of your Mac, and a user who is an administrator. If the Mac is only yours, you are one.
- The internet and about 20 GB of free space. Almost all of it is for Xcode.
- A token of alerts.in.ua. Step 2 explains how to get it.

It costs nothing. You do not need a developer account.

## Step 1. Install Xcode

Xcode is the free app of Apple that turns the source code into an app. You need version 26.0 or newer.

1. Open [Xcode in the App Store](https://apps.apple.com/app/xcode/id497799835) and press **Get**, then **Install**. The App Store may ask you to sign in with your usual Apple Account.
2. Wait until the download ends. It is several gigabytes.
3. Open Xcode. Agree to the license and enter the password of your Mac if it asks.
4. If Xcode offers to download additional platforms, such as iOS, you do not need them.
5. When you see the welcome window, quit Xcode. You will not need to open it again.

If the App Store says that Xcode needs a newer macOS, update the Mac first in **System Settings → General → Software Update**.

## Step 2. Ask for a token

alerts.in.ua gives its data only to those who have a token, a long line of letters and digits. Everyone uses their own.

1. Open [the form of alerts.in.ua](https://alerts.in.ua/api-request) and fill it in. Say that you want to use the token in a personal app on your Mac.
2. Wait for the answer. It may take a while, and you can do step 3 meanwhile.
3. Keep the token like a password: do not send it to anybody and do not put it into screenshots.

## Step 3. Install Alerts Map

1. Open Terminal: press ⌘Space, type `Terminal` and press Enter. A window for text commands opens.
2. Copy these four lines together, paste them into the window with ⌘V and press Enter:

```bash
cd ~
git clone https://github.com/pashkowskii/AlertsMap.git
cd AlertsMap
./scripts/install.sh
```

3. Wait. The first time takes several minutes, and for a while nothing new appears. This is normal.
4. macOS may show a window that says that `codesign` wants to use a key in your keychain. Enter the password of your Mac and press **Always Allow**. [Why it asks](#why-macos-asks-for-the-password).
5. At the end you see **Done. Alerts Map … is installed and running.** You can close Terminal.

If you see a line that starts with **Error**, it says what to do. More help is in [If something went wrong](#if-something-went-wrong).

## Step 4. Set it up

The panel opens by itself under the icon in the menu bar, at the top right of the screen. If you closed it, click the icon with the question mark.

1. **Your region.** Type the name of your town, hromada, raion or oblast and choose it. Or press **Find**: macOS then asks whether Alerts Map may use your location. The location is used once and is not sent anywhere by the app. If you choose a whole oblast, the app marks an alert in a part of it separately.
2. **The token.** Paste it and press **Check**. The app asks alerts.in.ua and says whether the token works.
3. **Notifications.** Press **Allow**, then allow them in the window of macOS in the top right corner.
4. **The sound.** Press **Listen** and check that you can hear it well. The app never changes the volume of your Mac: if the sound is off, it stays silent.
5. Turn on **Open at login**, so that the app starts together with the Mac.
6. Press **Start**.

Now the panel shows the state of your region and the time when it was confirmed. To see the whole warning, open **Settings → Warnings** and press **Check**: the banner, the notification and the sound appear, and the text says that it is only a check.

### The windows of macOS

| What macOS asks | What to answer |
|---|---|
| `codesign` wants to use or sign with a key in your keychain | The password of your Mac, then **Always Allow**. The script signs the app with it |
| `AlertsMap` wants to use "Alerts Map: alerts.in.ua token" | The password of your Mac, then **Always Allow**. Without it the app cannot ask about alerts |
| “Alerts Map” would like to send you notifications | **Allow** |
| “Alerts Map” would like to use your current location | **Allow** if you want the app to suggest your region. Otherwise choose the region by its name |
| Terminal would like to manage or change apps | **Allow**, so that the script can replace the old version |

Only macOS asks for the password, in its own window. The script never asks for it in Terminal, and neither the script nor the app sees it.

## Update

Update when it is calm: while the script works, the app does not run and does not warn you. Open Terminal, paste these two lines and press Enter:

```bash
cd ~/AlertsMap
git pull && ./scripts/install.sh
```

Your token and settings stay.

**Check the icon after every update.** If macOS asks to let `AlertsMap` use "Alerts Map: alerts.in.ua token", enter the password of your Mac and press **Always Allow**. Until then the icon has a question mark, the panel says **Status unknown** and **No access to the token**, and no alerts arrive.

Alerts Map does not check for new versions itself. To get a message about them, sign in to GitHub, open [the page of Alerts Map](https://github.com/pashkowskii/AlertsMap) and choose **Watch → Custom → Releases → Apply**. What is new in each version is in the [changelog](../CHANGELOG.md).

## Why macOS asks for the password

Every app on a Mac is signed with a certificate, so that macOS knows it is the same app after an update. Without it you would have to give Alerts Map its permissions again each time. The script chooses the certificate:

| | You have an "Apple Development" certificate | You have none, like most people |
|---|---|---|
| The script | Uses it | Makes its own, "Alerts Map local signing", once, in the keychain of your Mac |
| First installation | macOS may ask to let `codesign` use the certificate | The same |
| Every update | Nothing more to do | macOS asks to let Alerts Map read its token. **Until you allow it, no alerts arrive** |

- If you press **Deny**, nothing is lost. Press **Try again** in the panel and allow it, or enter the token again under **Change the token**.
- The certificate of the script works only for this Mac and is not added to the trusted ones.

If you do not want to enter the password at every update, make an "Apple Development" certificate before the first installation. It is free: in Xcode open **Settings → Accounts**, add your Apple Account, then choose **Manage Certificates → + → Apple Development**. If you do it later, macOS asks for the permissions of Alerts Map and the access to the token once more.

## If something went wrong

You can always run the script again. If something fails, the version that you had stays, and the script never touches the token and the settings.

| What you see | What to do |
|---|---|
| `Xcode is not found` or `Xcode is not ready` | Finish step 1: Xcode must be installed and opened once |
| `Alerts Map needs Xcode 26.0 or newer` | Update Xcode in the App Store |
| `The installation needs macOS 15.6 or newer` | Update the Mac in **System Settings → General → Software Update** |
| `The build needs 3 GB of free space` | Free some space on the disk and run the script again |
| `The large map was not downloaded` | Check the internet and run the script again |
| `destination path 'AlertsMap' already exists` | You have downloaded it before. Use the two lines from [Update](#update) |
| `No such file or directory` after an update | The folder was moved or deleted. Do step 3 again, the token and the settings stay |
| `… is a different app. Nothing was changed` | Another app has the name `Alerts Map.app`. Move it out of the Applications folder and run the script again |
| `The build did not work` | Check the internet, open Xcode once and run the script again |
| `Signing did not work` | The window with the password was closed or denied. Run the script again and press **Always Allow** |
| `Your user cannot add apps to /Applications` | Sign in to the Mac as an administrator |
| `macOS did not let Terminal replace the app` | Turn on Terminal in **System Settings → Privacy & Security → App Management** and run the script again |
| `Your Apple certificate is missing or has expired` | Make a new one in Xcode, or delete the file `Config/Local.xcconfig` in the folder of the project |
| No icon in the menu bar | The menu bar may be full: quit another app that has an icon there |
| `No access to the token` in the panel | Press **Try again** and choose **Always Allow** in the window of macOS |
| `alerts.in.ua rejected the token` in the panel | Press **Change the token** and paste the whole token again, or ask for a new one |
| `No connection to alerts.in.ua` in the panel | Check the internet. If you use a VPN, try without it |
| `May not warn you: …` in the panel | Press the button next to it. It opens the setting that is missing |
| Notifications do not appear | **System Settings → Notifications → Alerts Map**. A Focus mode can hide them too, the sound of the app still plays |

Still does not work? [Open an issue](https://github.com/pashkowskii/AlertsMap/issues/new/choose) and copy the last lines from Terminal. Look through them first: they may contain the name of your user. Never paste your token.

## Remove

[Remove](../README.md#remove) in the README describes how to delete the app, the token and everything else.
