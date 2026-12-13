# ebieb

A simple Mac app for managing downloaded ePubs and putting them on a Kobo. The interface is Dutch only.
See [brief.md](brief.md) for the idea, the decisions and what's next.

## What it does (v1)

- **Left: library.** New ePubs in Downloads are moved to `Documents/ebieb` and renamed `Auteur - Titel.epub`.
  This happens when the app opens and while it's running, also with its window closed. A large message shows what was
  found, with buttons to fix the title or put the book on the Kobo. If another app is in front, a macOS notification
  appears and the Dock icon bounces. Duplicates and unreadable files stay in Downloads and are mentioned once.
- **Right: Kobo.** Appears when a Kobo is plugged in. Each Kobo gets a name once, so two people can each have
  their own, with separate reading status. With two connected, buttons at
  the top choose which one to show; with one, those buttons stay hidden. Rename via Archief › Wijzig naam van Kobo….
- **Drag** books between the panels, or drop ePubs from Finder on the library. Dragging always copies.
  The arrow on a row and the right-click menu do the same.
- **Search and tags** in both panels: not on Kobo / not in library, unread, reading, finished.
- **Edit** title and author by right-clicking a book in the library.

- **In the background:** closing the window leaves only an icon in the menu bar, like the Windows tray. Once installed,
  ebieb starts that way when you log in. Turn that off in the menu under the icon.
- **Updates:** when a newer version is on GitHub, a blue button appears at the top right. One click installs it and
  reopens the app. It checks at start and every six hours.

- **Check books:** Help › Controleer boeken… (also under the menu bar icon) goes through Downloads, the library and the
  connected Kobo, says per file why it is or isn't picked up, and makes a report to copy or save. It changes nothing.
  Any other file can be checked too. Doubles can be moved to the trash in one go, always leaving one readable copy in
  the library; damaged files one by one.

## Install

1. Download `ebieb.zip` from the [latest release](https://github.com/soejrd/ebieb/releases/latest) and open it.
2. Drag `ebieb` to the Applications folder and open it there. Starting at login and updating only work from there.
3. macOS blocks the first launch, because the app isn't notarised (no paid developer account). Go to
   System Settings › Privacy & Security, scroll down and choose Open Anyway.
4. Allow notifications and access to the folders when macOS asks.

**The first start moves every ePub in Downloads to the library.**

## Build and run

Needs macOS 26 and Apple's Command Line Tools (Swift 6.2); Xcode isn't needed.

```bash
scripts/build.sh    # makes build/ebieb.app
scripts/demo.sh     # runs that app on sample books and two pretend Kobos; touches nothing real
scripts/test.sh     # runs the tests
```

`scripts/demo.sh` adds a **Test** menu to the menu bar that plays out situations: a new book with an unreadable file name,
three at once, a book without a proper title, a duplicate, a damaged file, a download that arrives while you're in
another app, the update button, and plugging in or unplugging either Kobo. The menu never appears in normal use. Run the script again to
start over.

Opening `build/ebieb.app` directly uses your real Downloads folder.

### Publish a new version

Commit and push to `main`, then:

```bash
scripts/release.sh 1.1.0 "What's new"
```

This tests, builds for Apple silicon and Intel, and puts the release on GitHub. Installed copies then show the button.

## How it's put together

| Where | What |
| --- | --- |
| `Sources/EbiebCore` | Files, ePub reading, library, Kobo, filters. No interface code; covered by tests. |
| `Sources/ebieb` | The SwiftUI app. `AppModel` holds state and actions, `BookPanel` is one half of the window, `Announcement` the message about new books, `TestScenarios` the Test menu, `AppDelegate` background behaviour and notifications, `Updater` updates, `DiagnosisSheet` the check tool. |

- The app icon is drawn by `scripts/icon.swift`. After changing it, run `scripts/icon.sh`.
- The library folder is the truth. `.ebieb.json` inside it stores edits, reader names and reading status. Without it,
  the app rebuilds the list from the files but loses those three.
- A book is recognised on both sides by the title and author inside the file, so edits in the app don't break the match.
- The Kobo's database is copied and read, never written. Books go in an `ebieb` folder on the Kobo.
- An update is checked against the SHA-256 that GitHub lists and must be ebieb itself, at the announced version.
  There's no separate signing key, so whoever controls the GitHub account controls the updates.
- A Kobo is identified by its serial number (`.kobo/version`).

- ePubs also arrive as a folder or as a zip. Folders are packed into a normal ePub on import, and the original goes to
  the trash if it was in Downloads.
- A file that failed is tried again once it changes, or after ebieb is updated.

## Known limits

- Only Downloads itself is watched, not the folders inside it.
- `.acsm` files aren't books but Adobe vouchers. ebieb can't open them; the check tool says so.

- Edited titles show in ebieb, not on the Kobo, which shows the title inside the file.
- Books bought from Kobo are listed but can't be copied. Adobe-protected ePubs are marked "Beveiligd (DRM)".
- Reading status updates when the Kobo is plugged in.
