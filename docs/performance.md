# Performance

The app must scroll smoothly at 60 Hz. Thorsten decided on 2026-11-18 that 60 Hz is enough:
there is no 120 Hz requirement, no 120 Hz gate and no device runner. CI runs a smoke test only
("The gate" below). MetricKit's numbers from testers are information, not a gate. The budget is
in the WordPress repository, `docs/chat.md`, "Performance"; this page says how the numbers are
measured, where they come from, and how to read them.

## 120 Hz is allowed, not required

**`CADisableMinimumFrameDurationOnPhone` in Info.plist** (`project.yml`). Without it iOS caps
every iPhone app at 60 Hz, whatever its views ask for; an iPad needs no key. UIKit's scroll
views and SwiftUI's animations then run at up to 120 Hz on their own; nothing depends on it. The app has no
`CADisplayLink` of its own apart from the readout below.

**The readout.** A three-finger double tap anywhere shows a small box at the top right:
`max 120 · 119 fps · 9.1 ms`, the screen's maximum frame rate, the frames drawn in the last
second and the longest frame of that second. It works in every build, TestFlight included, and
a second double tap hides it. `max 60` on a Pro iPhone means the key is missing.
`App/Sources/Perf/FrameRateOverlay.swift`.

## Three sources of numbers

| | what | where |
|---|---|---|
| The simulator, in CI | hitch ratio while scrolling, open and switch times, launch | `scripts/perf.sh`, `.github/workflows/perf.yml` |
| A device on the Mac | Apple's own hitch ratio and frame rate | `scripts/perf.sh device`, "On a device" below |
| Testers' iPhones | MetricKit: hitch ratio, launch, hangs, frame rate | the `/rum` log lines, "From testers" below |

The simulator draws at 60 Hz on the Mac's GPU, so its numbers are not a phone's: #one-Chat and
the thread sit near 37 ms/s there whether or not the images are decoded off the main thread,
while the iPad drops from about 60 to 0. The simulator catches a change that makes a screen
slower than it was, on every pull request; the budget is checked on a device.

## The tests

`Tests/PerfTests/PerformanceTests.swift`, nine tests, five measured iterations each after one
warm-up:

| test | what | metrics |
|---|---|---|
| `testLaunch` | cold launch to the first frame that answers a touch, signed out | launch duration |
| `testOneChatAfterLaunch` | a launch with a stored session to the first #one messages, through a phone's 100 ms round trip | first messages (the app's own time); shown, not judged: main thread held |
| `testScrollOneChat` | #one-Chat, 160 messages, 30 photos up to 4032x3024, flung up and down by coordinates | hitch ratio, late frames |
| `testOpenThread` | channel to the long thread and back | clock time |
| `testOpenThreadsList` | the #one page to "Threads" until the long thread's row shows, and back | clock time |
| `testScrollThread` | the long thread, 90 replies, 12 photos, flung up and down (measured flings by the app) | hitch ratio, late frames |
| `testSwitchTabs` | Blog, #one-Chat, Für dich, Ich, Blog | tab switch (the app's own time) |
| `testScrollBlog` | the Blog tab's web view on the blog fixture | hitch ratio, late frames |
| `testScrollSearch` | the search's list, 60 mixed hits with highlights from the fixture's search API | hitch ratio, late frames |

**The data.** `scripts/perf.sh` starts its own Synapse (`scripts/homeserver.sh perf`: the test
server's seed on port 8048, `build/perf-synapse`), seeds it with `scripts/seed-perf-data.py`, and starts the
blog fixture on 8796, and `scripts/latency-proxy.py` on 8049 in front of the Synapse: 50 ms each
way, a phone on LTE. Against the local server every request answers at once, so start-up steps
that wait one after another show only through the proxy. Its own ports and its own simulator, always the same model (`PERF_MODEL`,
"iPhone 17 Pro", whose keychain it resets each run): locally the session slot's own, "iPhone 17
Pro (slot 2)" (docs/mac-runner.md, "Simulator slots"), in CI `perf-iphone-17-pro`. A missing
model fails the run rather than measure on another one. So it runs beside other test servers on a
shared Mac.

**The configuration.** `Perf`: Release's optimisation with the DEBUG condition on the app
target only, so the tests can point the app at the test server and sign in by themselves.
ChatKit and the packages build exactly as in Release.

**The hitch ratio in the simulator.** Xcode reports `XCTOSSignpostMetric`'s hitch numbers only
on a device. So the app, launched with `IPHONEBLOG_FPS=1`, counts its own frames: a frame is
late when it arrives more than half a frame after its slot, its hitch time is how late, and only
frames while a scroll view moves count, as in Apple's metric. It writes the totals to the file
`IPHONEBLOG_PERF_STATS` names, and `Tests/PerfTests/HitchMetric.swift` reads them before and
after each iteration. Through a file, not the accessibility tree: reading the tree makes XCUITest
snapshot the whole app on its main thread, the very thing being measured.

**What the tests measure is the app, not XCUITest** (#171). Every gesture on an element first
resolves it, and that accessibility snapshot makes UIKit build a cell for every row of a list
(160 in #one, ~90 in the thread): 100 to 400 ms on the app's main thread, often while the last
fling still coasts. So the chat scroll tests read the list's frame once and fling by screen
coordinates (`flings`). And a tap waits for the app to idle, ~1.7 s per tab while the system's
tab-bar animation settles, so `testSwitchTabs` no longer takes the clock around its taps: the
app times its own switch (`App/Sources/Perf/TabSwitchTrace.swift`, a signpost interval in the
category "tabs" as well) from the tab's change to the last frame its main thread held back, and
writes the totals to the file `IPHONEBLOG_PERF_TABS` names; `TabSwitchMetric` reports the mean
per switch in ms. Its baseline (300 ms) is a guess for CI's runner from the Mac Studio's
79 to 111 ms (2026-12-19), about four times slower there; write it from the first CI run.

**Self-scrolling: the chat's measured flings come from the app** (`testScrollOneChat`,
`testScrollThread`, `App/Sources/Perf/SelfScroll.swift`, Debug and Perf only). A fling by coordinates still snapshots
the app: XCUITest resolves the target application five times while it synthesizes the drag,
each on the app's main thread, while the list scrolls. How long that takes changes from one
simulator start to the next, so the hitch ratio came in two modes on the same build.

On the Mac Studio, 12 runs (2026-12-21) gave about 60 ms/s, with a snapshot taking 0.29 s, or
about 180 ms/s at 0.70 s. All five iterations in a run agreed. None of these explained the mode:
- the frame cap;
- other simulators;
- the display;
- Low Power Mode;
- load;
- nice values.

Now the test writes the directions into a trigger file next to the stats file and waits for the
app's done file. The app plays each fling on the scroll view that moved last: XCUITest's drag
speed over 60 % of the list, then UIKit's normal deceleration, set frame by frame through
`contentOffset`. No query reaches the app while it scrolls. The warm-up flings that load the
history stay XCUITest's. On a device, where the app can't see the Mac's files, the test still
flings through XCUITest. Numbers from before the change aren't comparable with those after it.

On the Mac Studio, six runs with self-scrolling (2026-12-21) gave 44.6, 48.2, 51.3, 51.5, 51.8 and
52.4 ms/s. One run's warm-up was in the fast mode (160 s per test), five in the slow mode (about
245 s), and the hitch ratio barely moved between them. The baseline in `perf-baseline.json` is
CI's (`xcode-27`), not the Mac Studio's. It stays at the old 180.04 until the first CI run with
self-scrolling; write the new one from that run.

`testScrollThread` self-scrolls the same way since #171's follow-up: six Mac Studio runs
(2026-12-21) gave 35.1 to 42.1 ms/s, against 222 to 291 with XCUITest's flings. Its baseline
stays CI's 217.03 until the first CI run with self-scrolling.

**The gate is a smoke test.** It catches a screen that got twice as slow, nothing finer.
`scripts/perf-gate.py` drops each metric's first iteration (the warm-up: caches, the first
layout) and takes the best of the other four, because a shared runner only ever adds time. It
fails when that best is more than twice its baseline in `scripts/perf-baseline.json`
(`tolerance.relative` 1.0) *and* over the absolute slack there. A test that gave no number, a
metric it did not report, a log without numbers and a file without baselines fail too, and so does
a gated metric that was measured and has no baseline: a new test needs one before it merges. The
list `no_baseline_yet` in the file, today `testOpenThreadsList`, names tests that still wait for theirs: the table
shows their numbers without judging them.
The file can hold hard budgets per test; it holds none, because the simulator's hitches are its own.

**On a pull request it warns, on `main` it is red** (2027-01-02). The warning stands on the run's page
and at the top of its summary, and the check stays green. Of the 20 full runs up to 2027-01-01 four
were red: three on pull requests without a cause in their change, one for a fault of the test. GitHub
gives us Macs that differ by up to twice in speed, so a single run cannot tell a slow app from a slow
Mac; `main`'s next run is the second look. A crash while a test gave no number, an xcodebuild that did
not end, a log without numbers and a metric without a baseline are red on both, at once.

**A regression is measured three times, and so is a test without a number.** A test the gate finds
regressed, over budget or silent is not failed yet: `scripts/perf.sh` runs it twice more, with the
servers still up, and the gate judges each of its metrics by the median of the per-run bests
(`perf-gate.py --median`). A test that stays without a number in all three fails.
One noisy run no longer fails the gate; a real regression, which shows in every run, still does.
The reason: on 2026-12-01 main failed twice on the Blog's hitch ratio (39.6 and 59.5 ms/s,
baseline 18.7) after changes that never touch the Blog, while branches with the same code
measured 0 to 25; over 30 runs the same test spread from 0.9 to 70.4. The report shows the bests
next to the verdict, and the re-runs' logs are in the `perf` artifact (`perf-rerun-*.log`).

**Why no finer gate on CI.** The `xcode-27` runner is about four times slower than a Mac Studio
and far noisier. Measured on 2026-11-17 over ten runs of the same app, best after the warm-up:
the Blog's hitch ratio 4 to 34 ms/s from run to run (plain medians 15 to 90), the chat 137 to
289, the thread 116 to 268. The Mac Studio's simulator gives Blog 0 to 4.7, chat 40 to 49 and a
launch of 3.25 to 3.37 s. No threshold near a good run's number holds on that runner, and the
simulator draws at 60 Hz anyway.

**The baselines are CI's**: the median of the per-run bests of those ten runs, on the pinned
model. Two came later, from the CI runs of 2026-12-21 to 31 (#591): `testOneChatAfterLaunch`
15.2 s (76 runs, 7.3 to 26.5 s; measured while the test still asked the screen; on the
Mac Studio that made no difference to the number, 2027-01-02) and `testScrollSearch` 34.3 ms/s (77 runs, 9.9 to 49.8). Both
spread widely, but none of those runs reached twice the baseline. A failed test runs once more
(`-retry-tests-on-failure`), because the loaded runner's XCUITest now and then times out reading
the screen. The simulator also hides WebKit's content from XCUITest there, so the Blog test
waits for the web view's scroll bar, not a word on the page. Xcode's own baselines are tied to
one machine's id and cannot follow GitHub's runners.
After a change that makes the app faster, write new baselines from that change's CI run, and
commit the file:

```bash
gh run download <run id> -n perf -D build/ci && cp build/ci/perf.log build/perf.log
python3 scripts/perf-gate.py build/perf.xcresult --write-baseline
```

On the Mac, the same tests, gated against CI's baselines (so they pass with room):

```bash
scripts/perf.sh               # build, run, gate
PERF_ONLY=testScrollOneChat scripts/perf.sh run
```

**With a large room.** The seed can put a made-up history under its 160 messages. It takes longer
than a test run, so seed a server once and keep it with `PERF_SEEDED=1`:

| variable | what | default |
|---|---|---|
| `PERF_HISTORY` | older messages in the room | 0 |
| `PERF_HISTORY_THREADS` | how many of them start a thread | 0 |
| `PERF_THREAD_REPLIES` | replies in the long thread, the test user's own included; `testOpenThread` and `testScrollThread` need the 90 | 90 |
| `PERF_SENDERS` | writers at the same time | 8 |
| `PERF_USER_PREFIX` | other names for the writers, for a second seed on the same server | `perf` |
| `PERF_SEEDED=1` | `perf.sh` uses the running, seeded server and does not seed again | off |

These numbers are not comparable with the baselines, which belong to the small room.

## On a device

```bash
APPLE_TEAM_ID=W9N692KH39 PERF_DEVICE_UDID=<udid> scripts/perf.sh device
```

The same tests, signed with the team (a device not yet in the team is registered on the first
build, which is the team holder's decision). The device reaches the test server and the fixture
over the Mac's LAN address: `scripts/lan-forward.py` listens there and forwards to the loopback,
under `/usr/bin/python3`, the Python the macOS firewall lets accept connections. The test taps
"Erlauben" on the local network prompt itself. Xcode reports Apple's hitch time ratio and frame
rate per test, for dragging and for the coast after a fling; the gate is not run, because a
device's numbers are not CI's. Read them against the budget in the WordPress `docs/chat.md`,
"Performance": a median under 5 ms/s per screen.

`xcrun devicectl list devices` finds the UDID. The device must be unlocked, with developer mode
on. The iPad Pro (12.9-inch, 5th generation) is registered; the app is universal, so it runs
there natively, not in iPhone compatibility mode.

## From testers

`App/Sources/Perf/MetricsReporter.swift`. iOS hands MetricKit's numbers to the app about once a
day, hangs as they happen. The app keeps a handful and sends them as the query string of one
POST to `https://<the Blog tab's host>/rum`, which `edge` answers with 204 itself; the log line
is the report (infra, `docs/monitoring.md`, the speed reports). Once per build it also sends the
screen's frame rate. These numbers are information for reading, not a gate.

**TestFlight only.** An App Store copy reports nothing (GDPR, Thorsten 2026-11-17). The same
binary moves from TestFlight to the App Store unchanged, so the app asks StoreKit's
AppTransaction where it came from: `.sandbox` (TestFlight) and `.xcode` report, `.production`
and anything unknown stay silent. `scripts/check-release-clean.sh`, run by the TestFlight lane,
fails a build whose binary lacks the gate's marker (`rum-gate-v1`); `MetricsGateTests` pins the
rule.

**What it sends, and nothing else:** `src=ios`, `kind` (`install`, `metrics`, `hang`), app version
and build, device model, iOS version, `hz` (the screen's maximum), `hitch` (ms/s), `launch_ms` and
`launch_opt_ms` (medians), `hang_n` and `hang_ms`. No message, room, user ID or call stack; the
request carries no cookie and no token. Never from a simulator or a test run. Like every request,
`edge` logs the address it came from.

**Reading it** in Grafana's Explore, Loki, tenant `alex`:

```logql
{host="edge"} | json | http_path="/rum" | http_query=~".*src=ios.*"
```

(infra `docs/monitoring/logs.md`, the speed reports.) `hz=120` on an iPhone model ending in
Pro proves the key; `hitch` under 5 is Apple's "good".

## What made it fast

**From launch to the first #one messages** (`testOneChatAfterLaunch`, the simulator through the
100 ms proxy, 2026-11-20, five launches each). The app times itself: from the moment the kernel
started the process to the first timeline with five items (`StartTrace`, `ChatOpenTrace`,
`FirstMessagesMetric`), and since 2027-01-02 the test asks only that file, never the screen; a clock around `app.launch()` read 3.4 s on both sides, XCTest's own
launch and polling hiding the difference. Synapse was not the cause: its `/messages` p95 was
93 ms over the same day.

| | first messages |
|---|---|
| main (b3bcd84) | 3.08 s (2.91–3.52) |
| start-up waits in parallel | 2.68 s (2.59–2.94) |
| and 50 events per back-pagination | 2.57 s (2.44–2.70) |
| and a warm launch from the last run's rooms (first fresh: 1.96 s) | 2.00 s (1.96–2.07) |
| measured to the first message, not five items; tabs built on first use (fresh: 2.01 s) | 1.96 s (1.90–2.13) |

| change | where |
|---|---|
| Bots, display name and picture load beside the screens; the app showed a spinner until all three round trips were done | `ChatSession.start()` |
| The three room aliases resolve at once, not one after another | `ChatSession.resolveRooms()` |
| The #one room list loads during start-up, once, not when the tab first appears | `ChatSession.loadOneRooms()` |
| A warm launch shows the last run's rooms, #one membership and list at once (`WarmStart`, per account, room IDs and names only), the timelines from the SDK's event cache; the server's answers replace them in the background ("First fresh"). A first launch waits as before | `ChatSession.start()` |
| 50 events per back-pagination, not 20: reactions, edits and state filled a page, and a room needed four round trips for its first screen | `TimelineViewModel` (patch) |
| The Blog's web view is made after the first messages, or 5 s into a start without any, not with the tab bar: it took the main thread before the room could open. The Blog tab itself makes it at once | `BlogPreload`, `AppModel.tabsAppeared()` |

What is left on a warm launch is local: about 1 s from the process to the app's model, about
0.4 s of building the tab bar and screens before the room opens, and about 0.25 s between the
room's screen and Element X's first page from the store, which then takes milliseconds.

**Ich shows the last launch's time** ("Ladezeit beim letzten Start: 1,9 s, aktuell nach
2,0 s"); a tap copies build, device and every start-up step, for testers to send. The next
measurement is a real phone with a TestFlight build, not the simulator (the master, 2026-11-21).
A prefetch of the room's first page as soon as start-up knew the room was tried and dropped: it
raced the screen's own first page and could leave the timeline empty, for no measurable gain.

The log keeps every step with its time (subsystem `de.iphoneblog.chat`, categories `start` and
`open`), so a slow phone can be read with Console.


Measured on the iPad Pro on 2026-11-16, medians of five passes, hitch ratio while dragging /
while coasting:

| screen | before | after |
|---|---|---|
| #one-Chat | 57 / 0 ms/s, 90 / 108 fps | 0 / 3.5 ms/s, 97 / 115 fps |
| The long thread | 63 / 10.4 ms/s, 85 / 107 fps | 0 / 3.5 ms/s, 98 / 108 fps |
| Opening the thread, in and back | 5.4 s | 6.3 s |
| Blog tab | 0 / 0 ms/s | 0 / 0 ms/s |
| Launch | 0.35 s | 0.35 s |

| change | where |
|---|---|
| Timeline images decoded and scaled off the main thread, capped at 1024 px | `Vendor/ElementX/Shim/PreparedMediaProvider.swift` |

Single passes still spike to 190 to 210 ms/s while dragging, and the thread opens slower since a
photo row first shows its placeholder and lays out again when the decoded image arrives. Both
are open in [#171](https://github.com/Philipp-solutions-de/iphoneblog-matrix-ios/issues/171).

**Building a message row** (#171, 2026-12-18). A profile of the app (`sample` attached during
the perf tests) shows where the scrolling time goes: building the cells of rows that come into
view. The timeline gives every row its own identity, so a reused cell builds its content anew,
and the largest single piece of that was the message's `UITextView` with its text interactions
(a fifth of building a cell), then measuring its text again (7 %). Now a row's text view goes
back to a pool when the row leaves and the next row takes it, and text sizes are shared between
rows. Building a cell costs 17 to 19 % less; the thread's hitch ratio in the simulator fell
from medians of 235 to 247 ms/s to 197 to 209 over three runs each.

| change | where |
|---|---|
| A row's text view is reused by the next row; only its text, delegate and context are set again | `Vendor/ElementX/Shim/MessageTextViewPool.swift`, `MessageText` (patch) |
| The size of a measured text is kept for every row (text, width, Dynamic Type size, bold text) | `MessageText.sizeThatFits` (patch) |

**What the simulator's numbers also measure.** Every `swipe`, `tap` and `exists` of XCUITest
takes an accessibility snapshot of the app, and UIKit builds a cell for every row of the table
for it (160 in #one, about 90 in the thread): 100 to 400 ms on the main thread, often while the
last fling still coasts, so part of the hitch ratio is the test's own. `testSwitchTabs` is
almost all XCUITest: after each tap it waits about 1.7 s for the app to be idle while the
system's tab bar animation settles; the app's own work per switch is a few milliseconds. The
redraws through the observed `Router` and the thread's reply walk in the row do not show in the
profile.

Hitches in the timeline, threads, @Mentions and the session code are the chat views' owners' to
fix; the list with causes went to them with these numbers.
