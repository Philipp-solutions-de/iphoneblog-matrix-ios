# UI tests

`Tests/UITests/` drive the app in the simulator against a throwaway Synapse and the blog
fixture (README, "Build it").

- **Which of them run when,** and how to run only the ones you name:
  [mac-runner.md](mac-runner.md), "Smoke and full runs".
- **May I add one?** There is a limit, and a new one replaces an old one: AGENTS.md, "UI tests: at most 250".
- **What stops a release:** [releasing.md](releasing.md).

## When a test is red

**A red test shows at once and hides nothing.** It becomes an annotation on the run's page while the job still
runs, and the other tests run on. At the end of its job it runs once more, alone (`scripts/red-alone.sh`,
at most five a job). The job's summary then gives each one a verdict:

| Verdict | What happened | The job |
|---|---|---|
| unsteady (green in the retry) | red, then green when xcodebuild tried it again at once | stays green |
| unsteady (green alone) | red in the run, green alone | green with a warning, while there are at most three |
| red alone | red alone too | red |
| aborted, no result | the app or its runner was killed, a crash for example | red, even if it is green alone |
| not run again | more than five red tests, or the repeat gave no result | red: look for one cause |

The job also stays red after a red sign-in test, a crash, a test over its time limit, a step stopped at its
limit or a test that never ran. A run of named tests forgives nothing.

Tried on purpose on 2 January 2027 (#638): a test that fails only after another one was red twice in the run and
green alone. The repeat took 11 seconds, the job stayed green with the test's name in its warning, and a job that
waits for the same two jobs as a release's upload started.

**What it stops, and what you do:**

| Red in | Stops | Next |
|---|---|---|
| a pull request | the merge | repair it in the same pull request |
| `main` | the next beta upload, which then waits for its own tests | the next pull request |
| a release tag | the upload of the live app; with `RELEASE_GATE=core` only a red core path does. The submission to Apple only for a serious fault in the app | releasing.md, "A red test on a candidate" |
| the nightly run | nothing | its issue, below |
| the nightly iPad run, the weekly run | nothing | the run's own issue (mac-runner.md) |
| the performance run | nothing | look at the numbers: [performance.md](performance.md), "The gate" |

1. **Is it a test at all?** "Received a shutdown signal", "lost communication with the server" or "not
   acquired by Runner" means that the Mac went away. The job runs again by itself (mac-runner.md, "Dropped
   jobs").
2. **Is the test wrong, or the app?** The log has the failed line; the pictures of the failed try, the
   crash reports and the whole test logs are in the run's artifact `logs-<shard>`.
3. **The test is wrong:** repair it within 7 days or delete it. Only the nightly run opens an issue for it.
4. **The app is wrong:** it gets an issue if it passes the three questions in AGENTS.md, "Which findings
   become work".
5. **It was unsteady:** it blocks nothing. Put it on the list of unsteady tests in #638. One that is there
   twice within 7 days is repaired or deleted.

**Only tests changed since the red run?** On a release tag a part of the UI tests is then enough
(releasing.md, "After a change to tests only"). Everywhere else the whole run starts again.

**Each red test of the nightly run has an issue,** labelled `red-test` (`scripts/ci-red-tests.py`): the test's
name, the run's link and the first failed line.

- A test that is red again adds a line to its issue, and opens it again if it was closed.
- One that was green on a later try only adds a line to an issue that is open.
- More than ten red tests in one night share one issue: look for one cause first.
- It names nobody. Our agents look at it first: the next free one takes it, and whoever repairs or
  deletes the test closes it. The night never closes one.

## One running app, not a launch per test

A launch costs about 10 s: terminate, launch, the automation session, the session restore and
the first sync. In December 2026 a run launched the app 129 times for 108 tests, about 20 of its
54 test minutes. Most tests launch only to reach a start place (the launch environment's
`IPHONEBLOG_START_TAB`, `_ROOM`, `_THREAD`, `_DISCUSSION`, `_PROFILE`, `_HUB`).

A test launches with `TestApp.launch([...])` (`Tests/UITests/TestApp.swift`, ios#404) and names
only its own switches: `TestApp` adds the test member's homeserver, account and room aliases, no
push prompt (`TestApp.member`, `member: false` for a signed-out start), the fixture server's blog and
blog API in place of the real test site (ios#643), and German
(`arguments:`, `TestApp.english` for an English phone). `TestApp.app(...)` builds the same app
without launching it, for a test that changes it first. Every `XCTestCase` has `env` (the run's
`TEST_RUNNER_IPHONEBLOG_*`) and `attach(app, name)` for a screenshot; a class declares neither
itself (the compiler refuses a second `env` or `attach`).

A test starts on its `IPHONEBLOG_START_TAB`, without one on the Blog (the iPad's wide layout
on the Mediathek), never on the tab a signed-in reader chose last: a debug run with any
`IPHONEBLOG_` switch neither keeps nor reopens a tab (`Router.remembersTabByDefault`, ios#541).
Only `StartTabUITests` turns it on, with `IPHONEBLOG_REMEMBER_TAB=fresh` (forget the kept tab
first) and `=1`.

So every test launches through `SharedApp.launch(app)`. When the app already runs with the
same launch environment and arguments, apart from the start place, the test does not launch it
again: `SharedApp` opens a start link, `de.iphoneblog.chat://iphoneblog-ui-test-start?tab=chat&room=…`, and
the app moves there (`TestStart`, `Router.applyStart`, debug builds only). The link first closes
every screen and sheet the last test left open, so the test starts where a launch would have
put it. Each test stays its own test method: a failure names it, the retry reruns only it, and
the shards still split test by test.

`SharedApp` launches afresh when:

| Case | Why |
|---|---|
| A test's second launch | It checks what survives a launch (a read state, a read position, a thread's start as in #99) |
| Another launch environment or arguments | Another user, signed out, a fixture or failure switch, an appearance |
| `IPHONEBLOG_PLAYBACK_RESET`, `_SEED`, `IPHONEBLOG_EPISODES_CACHE_RESET`, `IPHONEBLOG_OPEN_URL` or `IPHONEBLOG_OPEN_PUSH` | The app acts on them only while it starts |
| The app is not in front | Terminated, sent home (SyncResumeUITests), crashed |
| The last test failed | Its state may be anything |
| `fresh: true` | The posting notice and the push primer belong to the first moments after a launch |
| `SharedApp.drop()` | SessionUITests leaves the account signed out |

A new test that changes something the app keeps only in memory and that a later test with the
same environment would see, calls `SharedApp.drop()` at its end. State on the server or on disk
(drafts, read markers, push rules) was shared between launches before and still is.

Each launch logs its reason (`SharedApp: launch, another environment: …`, key names only, never values). At the end of the run the log says how many launches there were and how many tests reused the
running app (`SharedApp: … launches, … tests reused`).

## How steady is a test?

```bash
scripts/first-try.py
```

lists every test that was green at its **first try** in less than 95 % of its runs on `main` and release tags
in the last 16 days, with the number of runs behind it and whether they are enough to say so. A test
below 95 % is repaired within 7 days or deleted (AGENTS.md, "Which UI tests stay"). Green in the retry or green
alone is not green at the first try. The first time takes some minutes; after that it reads only new runs.

**Read one state of the screen.** Two elements asked one after the other can come from two states of a
list that still moves. Take both from one `app.snapshot()`, wait until two looks agree, then
tap (`ThreadReplyButtonUITests`, #638). A failure that could mean two things says which, with
`ScreenReport`: the log is all that a CI run keeps without a download.

## An endpoint the test server does not have

`CuttableProxy.answer(prefix) { request in … }` answers requests below a path in the test's own
process; everything else still goes to the test homeserver. `DirectMessagesStub` plays the server's
part in direct messages that way (hub#234): it answers `createRoom` and `join`, and makes the real rooms
and invitations on the test homeserver. A build with
`DIRECT_MESSAGES="off"` in `brand/` skips these tests.

`ActivePeopleUITests` plays the server's part in the green dot (hub#237) the same way.

## Direct messages on a real server

`DirectMessagesServerUITests` run without a stub, against the chat server's own module on a local
Synapse that loads it. Without `IPHONEBLOG_TEST_DM_PASSWORD` they skip, so no run of `build.yml` has them.
`direct-messages.yml` runs them every night on GitHub's Mac, started by `nightly.yml`.

**The module is private, and this repository is public.** It is packed into one secret, `DM_SERVER`, with its
settings and the test accounts and without any credential. The secret lies in the environment
`direct-messages`, which only `main` may use: GitHub refuses the job on any other branch and in a pull
request. So a change to that workflow can be tried for real only after its merge.
`scripts/dm-homeserver.sh` unpacks it, starts the server, deletes it, and shows nothing the private part printed.
The workflow uploads no artifact and saves no cache. **Keep it so**, and use this environment nowhere else.

**When the module changes, somebody has to store it again**; GitHub cannot see that here. The run says which
day's module it used, and a red run says first to check that. How: the private server repository,
`docs/direct-messages.md`, "The app's nightly tests". Without the secret the run only warns that
nothing was tested.

## The browser sign-in

Members sign in in the browser, on the account service's page. The test homeserver takes passwords
only, so `BrowserSignInUITests` (#653) has a server of its own: `scripts/homeserver.sh oauth`, a
Synapse that takes no passwords and leaves the sign-in to `scripts/test-account-service.py`, a
stand-in for the account service (MAS) in Python's standard library. `scripts/build.sh ui` starts
both, in about 8 seconds, when the run has one of these tests, and stops them at its end. The ports are the
test homeserver's + 1000 and the one after it; `OAUTH_HOMESERVER_PORT` sets another. If it does not
start, only this test is red, and the last lines of its logs stand in the job's log.

The test uses the system's own sign-in sheet, as the App Store app does. On a Mac with beta's gate
token the debug build opens a web view of its own instead (`TestGate`), but not for a server on
127.0.0.1. It covers the app's part: the way
to the page, a wrong password there, and the answer back into the app. The stand-in checks
what the app sends as strictly as the real service (redirect address, PKCE, one use per code), but it is
not the real service: MAS itself, its version beside Synapse's and the blog's sign-in page
need the check by hand before a submission (releasing.md).

## Quiet

A UI test that plays a video or an episode would play it through the speakers of the Mac it
runs on. `SharedApp` launches the app with `IPHONEBLOG_MUTED=1`, and in the simulator
`EpisodePlayer` then mutes its player (`AVPlayer.isMuted`). The player still plays, so a test
still sees the time move and the play button change. To hear it, run the tests with
`TEST_RUNNER_IPHONEBLOG_SOUND=1`. The cover flow's click is silent in the simulator anyway unless
`IPHONEBLOG_CLICK_SOUND=1` (`PickerClick.soundOn`). A device always plays with sound.

## Debug-only code

The start link and the simulator's test gate (`TestGate.swift`, its use in `BlogTab.swift`) are
compiled only into debug builds. `scripts/debug-only-markers.txt` names one string from each.
fastlane's beta lane runs `scripts/check-release-clean.sh` on the .ipa and stops the upload when
one of them is in it. `scripts/build.sh build-for-testing` checks that every marker is in the
Debug simulator build, so a marker that stopped matching fails there and not silently.

A marker is 16 bytes or more, and both scripts refuse a shorter one: Swift keeps a literal of
15 bytes or less inside the machine code, where grep can't find it. `test_gate` and
`test-gate-beta` were such markers, so the Release check could not see them (December 2026).
New debug-only code gets a marker line in the same commit.

The app reads every launch environment switch and launch argument through `TestSwitches`
(`App/Sources/TestSwitches.swift`, ios#408); `TestSwitchesTests` fails when another file in
`App/Sources` reads `ProcessInfo` itself. The switch's name and its `#if DEBUG` stay where the
switch is used, so the type carries no names into a Release build. `MatrixClientFactory` keeps
its own read of `IPHONEBLOG_HOMESERVER`: the extensions compile it without `TestSwitches`.

`IPHONEBLOG_ROW_TRACE=<file>` makes every chat list write where its rows are drawn, one line for each
frame in which something moved (`ChatRowTrace`). `RowTrace` in the UI tests reads it. Use it when a
test must know what stood on screen between two looks: a look through XCUITest takes up to seconds.
`<file>.list` gets the list itself: its content height, offset, insets and frame (`RowTrace.lists`), so
a test whose rows are not in view says where the list stood. The files are shared by their path, so
this works in the simulator only.
