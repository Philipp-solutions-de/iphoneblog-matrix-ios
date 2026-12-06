# #two: our own chat views, without Element X

**Status: paused** on 2026-12-06 by Thorsten, until further notice. All #two code sits behind the
compiler flag `TWO`. The flag is off in every build configuration, so neither CI, TestFlight nor
the App Store builds contain any #two code. Switch it on only locally (see "Working on #two").

## Goal

Replace the Element X views (`Vendor/ElementX`, built as `ChatKit`, plus Compound and the rich
text editor) with our own SwiftUI views on top of `matrix-rust-sdk` (`MatrixRustSDK`, Apache-2.0),
so the App Store app contains no AGPL code from Element.

Why: Element X is AGPL-3.0 or a paid commercial licence. AGPL code on the App Store is a known
conflict (the FSF view since the VLC case of 2011). Element never answered the licence mail of
2026-11-21 (to licensing@element.io). Removing Element's code removes the question.

How: build #two **side by side** with #one in the same app, compare them, then delete Element.

- #one is the current chat, built on the Element X views (`ElementXChatScreens`).
- #two is our own implementation of the same seam, `ChatScreenProviding`
  (`App/Sources/Bridge/ChatScreens.swift`), named `OwnChatScreens`.
- Thorsten's definition of done (2026-12-05): "Ich will identisches Verhalten, Features und
  Optik." #two is done when every parity test (see below) is green on #two. #two is developed
  test-first against those tests.
- After that: TestFlight comparison by Thorsten, then remove `Vendor/ElementX`, Compound and the
  rich text editor, and submit to the App Store.

## Architecture

| Layer | What | Licence |
|---|---|---|
| App | our code: tabs, Blog, Für dich, Ich, routing, push | ours |
| Seam | `ChatScreenProviding` + `ChatHost` (`App/Sources/Bridge`) | ours |
| #one | `ElementXChatScreens` → `ChatKit` (Element X views + our Shim/Adapter + 38 patches in `Vendor/ElementX/patches`) | AGPL |
| #two | `OwnChatScreens` → `App/Sources/OwnChat/**` | ours |
| SDK | `MatrixRustSDK` (`matrix-sdk-ui`: Timeline, RoomListService, ThreadListService, media) | Apache-2.0 |

`App/Sources/OwnChat/`:

- `OwnChatScreens.swift`: the provider. Rooms, threads, the threads list, `focus(...)`,
  `involvedThreads()`, `markThreadsSeen`, thread names, bots, and the hook
  `OwnChatScreens.openThread(roomID:rootEventID:host:)`.
- `Timeline/`: `OwnTimeline` (one per room or thread; SDK `Timeline` + diffs), `OwnTimelineDiff`,
  `OwnTimelineView` (collection view), `OwnRoomScreen`, rows in `Rows/`.
- `Composer/`: `OwnComposer`.
- `Media/`: `MediaLoader` (one per user: `OwnTimelineMedia.loader(for: host)`), `OwnMediaImage`,
  `MediaViewer`, `FilePreview`, `AttachmentPicker`, `UploadPreview`, `MediaPreparer` (thumbnail,
  blurhash), `MediaSender` (sends once; throws `.busy` while a send runs), `MediaPlayground` (DEBUG).
- `Threads/`: `OwnThreadsStore`, `OwnThreads`, `OwnThreadsList`, `OwnThreadPreview`, the thread
  screen.
- Also: `App/Sources/Screens/TwoChatTab.swift`, the "two" tab in `MainView`, the switch
  "Chat-Ansicht: Element / Eigen" in `MeView` (Für dich, push, links, blog discussions and search
  follow it), `scripts/check-ownchat-clean.sh` (OwnChat must not import ChatKit or Compound).

Agreed interfaces (wave 2):

- `OwnComposerIntent` (Timeline): `kind` .reply/.edit, `eventID`, `senderName`, `preview`, `text`,
  `id` (UUID). Set by the long-press menu; Bearbeiten only on sent own messages.
- `OwnTimeline`: `composerIntent`, `cancelComposerIntent()`, `submit(_ content:
  RoomMessageEventContentWithoutRelation)` (the one send path: plain, reply or edit; clears the
  intent; scrolls to the newest), `submit(text:)`, `sdkTimeline` (read-only, for `MediaSender`).

## Progress

Merged into `main` (now behind the flag):

| PR | What |
|---|---|
| #153 | Tab "two", the switch, own timeline and room screen (rows: text, image, state, reactions, deleted, date separator) |
| #154 | Own media (loader, viewer, picker, upload preview, sender) and the threads store, no ChatKit |
| #156 | Thread screen, Threads list, Für dich in tab two, `openThread` hook, thread names, bots |

Not merged, parked on branches with `[skip ci]` (pushed to origin so nothing is lost):

| Branch | What | State |
|---|---|---|
| `ai/two-rows` (268ff89, parked as 1454040) | Rows parity: markdown, links, mention pills, "(bearbeitet)", reply quotes, reaction picker, thread card, long-press menu, bot rows | builds; unit tests pass; UI tests not run (Mac out of memory) |
| `ai/two-composer` (a7cdb0f on 268ff89, parked as 67d37d4) | Composer: text, mentions, reply and edit, attachments, GIFs, drafts; `OwnComposerUITests` | builds; 276 unit tests pass; UI test not run |
| `ai/two-send-test` (5a58ad3 on 14a2d27, parked as a0dfbcc) | Fix for the flaky `TwoTabUITests.testSendInTwoShowsAtTheEnd`: the app times send → echo itself (DEBUG, `IPHONEBLOG_EXPOSE_ECHO=1`), test asserts < 2000 ms | cause found (XCUITest snapshots of 4–6 s on the loaded CI Mac, not the send path); compiles, UI test not run locally (Mac out of memory). The flag PR takes the test out of the smoke set, so CI no longer runs it |

Parity suite: the inventory of every #one feature with its planned test (8 groups, about 70
features, plus blog discussions, the Threads list, pinned threads, the thread name menu and the
share sheet) is in `docs/two-parity-inventory.md`. The `ParityUITests` target is not written yet.

## Next steps when #two resumes

1. Rebase `ai/two-rows`, then `ai/two-composer`, on main (drop the `[skip ci]` park commits). Wrap
   their new files in `#if TWO`, and their new #two hooks in shared files too.
   Switch `actions.openThread` to `OwnChatScreens.openThread` and the names to
   `OwnThreads.loadName`. Switch the thread screen's marked `send(text:)` line to `submit(_:)`.
2. Land the send-test fix, or retire that test in favour of the parity suite.
3. Write `ParityUITests` from the inventory: each test once, run against tab one (green first,
   the reference), then against tab two. Outside CI; run locally with
   `scripts/parity-tests.sh one|two [Group]`, one group at a time.
4. Fix #two group by group until every parity test is green. Rebase before each run and pick up
   new #one tests (#one keeps changing).
5. Turn the flag on for TestFlight only (never for the App Store build), let Thorsten compare.
6. Remove Element: switch the provider to `OwnChatScreens`, delete `Vendor/ElementX`, Compound, the
   rich text editor and their entries in `project.yml`, `LICENSE`/`NOTICE`; then submit.

## Working on #two

- Build with the flag: `IPHONEBLOG_TWO=1 scripts/build.sh build|test|ui` (sets
  `SWIFT_ACTIVE_COMPILATION_CONDITIONS` to include `TWO`). Without it, the app is exactly #one.
- Release check: `scripts/check-no-two.sh <ipa|app>` fails when the binary holds a #two type name
  (`OwnChatScreens`, `OwnTimeline`, `OwnComposer`, `MediaSender`, `OwnThreadsStore`, `TwoChatTab`,
  `ChatViewChoice` …; Swift keeps type names even in a stripped Release build). fastlane's
  `testflight` lane runs it after `check-release-clean.sh`, so no TestFlight or App Store build
  ships #two; no extra CI job.
- Debug-only markers: the media playground's `IPHONEBLOG_MEDIA_PLAYGROUND` and
  `IPHONEBLOG_MEDIA_AUTOSEND` left `scripts/debug-only-markers.txt` with the flag (a build without
  #two has no playground). Put them back if the flag is ever on for a TestFlight build.
- Tests: every #two test file (`OwnTimelineDiffTests`, `OwnMediaTests`, `OwnThreadsStoreTests`,
  `OwnChatScreensThreadsTests`, `TwoTabUITests`, `TwoThreadsUITests`, the #two part of
  `RouterTests`) is inside `#if TWO`; `RouterTests.testWithoutTheFlagEverythingOpensInOne` checks
  the build without it. The smoke set no longer names a #two test.
- On this Mac, run builds through the shared lock: `lockf /private/tmp/two-build.lock scripts/build.sh <cmd>`,
  at the default low priority. One simulator of your own, booted only while you hold the lock, shut
  down (not deleted) afterwards; never shut down the shared default "iPhone 17 Pro". Fresh
  simulators stall XCTest on their first run; keep one warm.
- Memory: the Mac Studio (32 GB) ran out of memory with several sessions building at once (swap
  full, load up to 960). Local UI tests failed before their first step in that state.

## Lessons

- Sub-sessions with narrow briefs and their own files worked; interfaces between them went through
  the master (intent shape, the single send path, `openThread`).
- Check every "the test assumption was wrong" claim (the blurhash test change was sound).
- A flaky UI test of ours cost other sessions reruns: time the app, not the test runner.
