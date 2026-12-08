# Notch

A macOS menu bar app that shows your notifications in the notch at the top of the screen.

When a notification arrives, a black panel grows out of the camera notch showing the app's icon, name, title and message. On Macs without a notch, Notch draws its own notch-shaped panel at the top of the screen, and shows nothing between notifications.

- **Hover** over the panel to keep it open
- **Click** it to open the app that sent the notification
- If several arrive together, they play one after another, with a **+N** badge showing how many are waiting
- The **bell icon** in the menu bar lists recent notifications; click one to show it again

Requires macOS 14 (Sonoma) or later. Runs on Apple Silicon and Intel Macs.

## Install

### From the disk image

1. Open `Notch-<version>.dmg` and drag **Notch** onto the **Applications** folder.
2. Open Notch from Applications. Because it isn't notarized by Apple, macOS blocks it the first time:
   - Click **Done** on the warning (not *Move to Trash*).
   - Open **System Settings → Privacy & Security**, scroll down, and click **Open Anyway** next to the Notch message. Confirm with your password or Touch ID.
3. Grant Full Disk Access (see below).

### From source

You need Xcode or the Xcode Command Line Tools.

```sh
git clone git@github.com:augustwenty/notch.git
cd notch
./build.sh install    # builds, copies to /Applications, and launches
```

Then grant Full Disk Access (see below).

### Grant Full Disk Access

Notch needs Full Disk Access to read the notifications macOS saves. Apps don't appear in the Full Disk Access list on their own, so you add Notch yourself:

1. Click the bell icon in the menu bar and choose **Grant Full Disk Access…**
   (or go to **System Settings → Privacy & Security → Full Disk Access**).
2. Click **+**, choose **Notch.app** in Applications, and turn on its switch.
   Instead of using **+**, you can also drag Notch.app from Finder into the list.
3. Quit Notch from its bell icon and open it again.

Click the bell icon to check. The top line should say **Capturing notifications**.

To test it, run this in Terminal:

```sh
osascript -e 'display notification "it works" with title "Test"'
```

**Show Test Notification** in the bell menu previews the panel without needing Full Disk Access.

## Usage tips

- **Hide the regular macOS banners.** Turn on **Do Not Disturb**. Notifications are still recorded, and Notch still shows them. To hide banners for just some apps, open **System Settings → Notifications**, choose the app, and set its alert style to **None**. Its notifications still appear in Notification Center, so Notch still shows them.
- **Start at login.** Turn on **Launch at Login** in the bell menu. This works best with Notch in `/Applications`.
- **Bell icon:** 🔔 with a badge means Notch is capturing. A crossed-out bell means something is wrong. Open the menu to see what.

## How it works

macOS has no public way for an app to read other apps' notifications. But Notification Center saves every notification it delivers in a local SQLite database:

```
~/Library/Group Containers/group.com.apple.usernoted/db2/db
```

Notch opens that database read-only and checks it for new rows about once a second. Each row's `data` column is a binary property list holding the app's bundle ID and the title, subtitle and body. macOS protects that folder, which is why Notch needs Full Disk Access.

Notch only reads the database. It never changes it, and it doesn't send anything off your Mac.

**Caveat:** Apple doesn't document this database, so a future macOS update could move it or change its layout. If that happens, the bell icon changes to a crossed-out bell and the menu says what went wrong.

## Development

```sh
./build.sh            # build build/Notch.app
./build.sh run        # build and relaunch from build/
./build.sh install    # build, copy to /Applications, and launch
./build.sh package    # build build/Notch-<version>.dmg for other Macs
```

Builds are universal (Apple Silicon and Intel).

**Signing:** the script signs with the first *Apple Development* or *Developer ID Application* certificate in your keychain. To use a specific one, set `NOTCH_SIGN_IDENTITY`. A stable signature matters because macOS ties the Full Disk Access grant to it. With ad-hoc signing (no certificate), you have to grant access again after every build.

**Releasing:** raise `CFBundleShortVersionString` in `Resources/Info.plist`, then run `./build.sh package`. To remove the "unverified developer" warning on other Macs, the app has to be signed with a Developer ID certificate (paid Apple Developer Program) and notarized with `xcrun notarytool`.

### Project layout

| File | What it does |
| --- | --- |
| `Sources/Notch/NotificationSource.swift` | Finds and reads the Notification Center database, and decodes each notification |
| `Sources/Notch/NotchWindow.swift` | Finds the notch and places the panel above the menu bar |
| `Sources/Notch/NotchView.swift` | The notch shape, animations, notification layout and display queue |
| `Sources/Notch/main.swift` | App startup and the menu bar menu |
| `Resources/Info.plist` | App info; `LSUIElement` keeps Notch out of the Dock |
| `Resources/INSTALL.txt` | The "Read Me First" file included in the disk image |
| `build.sh` | Build, sign, install and package |
