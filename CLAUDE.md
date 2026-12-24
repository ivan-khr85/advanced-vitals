# Advanced Vitals: instructions for AI agents

A macOS menu bar app in Swift 6, built with Swift Package Manager, without dependencies. Everything it shows is in the menu bar: no windows, no Dock icon. The menu is made with AppKit, because SwiftUI alone takes more memory than the rest of the app.

## Code

- `Vitals.swift` is the answer of the API. Its field names are a promise to everybody who reads `/v1/vitals`: add fields, never rename or remove them. A test keeps the list.
- `Counters.swift` has everything that only grows. Averages are the difference of two readings, and `Meter` keeps the last one of every reader. While the Mac is busy it gives out the last answer again (`Vitals.Processor.pause`). Nothing runs between the requests, so don't add timers.
- `Drives.swift` finds the disks and asks the SSDs. An SSD is asked every 12 hours at most, for the menu and the API together.
- `Sources/Hardware/Hardware.h` holds the interfaces of macOS that Swift can't call by itself. The SMC, which knows the power, is undocumented: when it doesn't answer, the number is left out.
- `Server.swift` answers over HTTP. Every answer with numbers needs the token, and requests from outside the local network are dropped before they are read. New paths follow the same rules and get tests in `ServerTests.swift`.
- The app keeps only a fingerprint of the token. Never store, log or print the token itself, except once when it is made.
- No serial numbers, no names of people, computers or networks in the answers, logs, screenshots or release notes.
- The Command Line Tools must be enough to build it: no macros that only Xcode has.

## Checks

- `make test`
- Changes in `HomeAssistant.swift`: put the output of `--home-assistant` into a real Home Assistant. It refuses the whole configuration for one unknown option.
- Changes in `Metrics.swift`: `AdvancedVitals --metrics | promtool check metrics`
- Changes in `VitalsMenu.swift`: open the menu, wait two seconds for the numbers to change, open the submenu of an SSD, switch between the three kinds of sharing and look at the address.
- With an external SSD: plug it in and out and open the menu again.

## Every new version gets a GitHub release

Publish only when the owner asks for it.

1. Raise `CFBundleShortVersionString` (semantic versioning) and `CFBundleVersion` in `Info.plist`.
2. Run all the checks above.
3. Replace the picture in `docs/` if the menu changed, and update the README.
4. `make dist` builds the app for Apple silicon, signs it with Developer ID, has Apple notarize it and leaves the dmg, the zip and `SHA256SUMS` in `build/`. It needs Xcode, signed in to the owner's Apple Account.
5. Commit, tag the commit `vX.Y.Z` and push both.
6. Create the release with `gh release create vX.Y.Z`, the dmg, the zip, `SHA256SUMS` and the release notes.
7. In the repository `ivan-khr85/homebrew-tap`, set `version` and `sha256` (the dmg's line in `SHA256SUMS`) in
   `Casks/advanced-vitals.rb`, check it with `brew style`, commit and push. Without this `brew upgrade` stays on the old version.

`icon/AppIcon.icns` is drawn from `AppIcon.svg`, and from `AppIcon-small.svg` for 16 and 32 pixels.

`dmg/` holds the window people see when they open the dmg. `background.svg` is the source of `background.tiff`, which has it at 1x and 2x (`tiffutil -cathidpicheck`); `DS_Store` keeps the window size and the places of the icons.

Release notes are for people who use the app. Every version says:

- what is new, changed or fixed since the last version, in plain words, with the menu item or setting named;
- what to do when updating, if anything;
- which versions of macOS it was tested on, and what was not tested;
- known problems.
