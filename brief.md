# Brief
ebieb is an app for the latest macOS on which users can manage their downloaded ebooks. A user downloads an ebook (ePub) this lands in their download folder, when you open the app it scans the download folder for (new) ebooks, categories them nicely, renames them, tags them whatever. And the user can easily swap ebooks back and forth on their ereader (kobo). This is a personal app.

Autoupdate is preferred, since development of this app will happen on a different machine from the user using it. It will be a single user for now. 

Preference is a native app that's incredibly simple and easy to use. Perfect UX. 

## Who it's for

Two people who are new to the Mac, coming from Windows. They download ePubs from the web, often with a file name
that's one long string of numbers. They may or may not have the app open at that moment. So: say clearly what happened,
in large text and plain Dutch, and don't rely on them knowing where to click.

## Decisions (13 December 2026)

- Native Swift/SwiftUI, macOS 26. Interface in Dutch only.
- Two panels: library on the left, Kobo on the right. Search and filter tags at the top of both.
- New ePubs are moved out of Downloads into `Documents/ebieb` and renamed.
- Dragging always copies, in both directions. Removing from a Kobo is separate and asks first.
- There are two e-readers with different readers. Each Kobo has a name and its own reading status.
- Reading status comes from the Kobo. The app never writes to the Kobo's database.
- A new download gets a large message, not a line at the bottom. Duplicates and damaged files do too.
- The app starts at login without a window, as an icon in the menu bar, like the Windows tray. It has a Dock icon only
  while its window is open. Quitting it stops the watching; books are then found at the next start.
- Both panels have a picture, a bookshelf and an e-reader, so it's clear which is which. A book that's in both places
  says so in words ("Op Kobo", "In bibliotheek").
- Doubles go to the trash only when asked, and never the last readable copy.
- Nothing is skipped silently. Help › Controleer boeken… explains every file, in the released app too, so problems on
  another Mac can be solved from a report.
- Updates come from GitHub releases, with a button at the top right. Nothing installs without a click.
- Switching between Kobos is only visible when two are connected, which is rare.
- No genres: not shown, not searched, not stored.
- Test situations live in a Test menu that only exists in the demo.
- Title and author come from the ePub only, with manual editing. No online lookup in v1.
- No paid Apple Developer account, so the first launch on a Mac has to be allowed by hand.

## Status

Version 1 is on GitHub. It has been tested with sample books and pretend Kobos, not yet with a real one.

## Next

1. Try it with both real Kobos.
2. Install it on the Mac it's meant for.
