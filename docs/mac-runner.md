# The Mac runners

"Build and test" runs on Thorsten's two Macs when it can, and on GitHub's hosted `xcode-27`
image otherwise: his MacBook Pro (label `mbp`, M1 Pro, 16 GB) and his Mac Studio (label
`mac-studio`, M2 Max, 32 GB): two instances on the MacBook Pro, one on the Mac Studio, and one simulator at a time on each. The MacBook Pro comes first; the Mac Studio takes what it has no room for, day and night, except
while somebody uses that Mac (A Mac in use, below). On GitHub the job took 66 to over 127 minutes in November 2026 and twice hit the job
limit; on a Mac nothing queues. Thorsten decided the Mac Studio on 2026-11-20, the MacBook Pro
on 2026-11-25, and three instances in all on 2026-12-01, as named exceptions to the rule that
nothing runs on his Mac (infra repository, `docs/runners.md`, "The Mac runners").

Both Macs hold his keychain with the age key for the infra secrets, the ssh keys to `iron` and
his mail. A job must reach none of it, so isolation is the point of everything below.

## Which runner

The job "Pick a runner" in `.github/workflows/build.yml` runs `scripts/mac-runner/pick-runner.sh`
on `ubuntu-latest` (the repository is public: free minutes, and `iron` takes private repositories
only) and hands `runs-on` to "Build" and the four "Tests" shards. Its tests,
`scripts/mac-runner/test-pick-runner.sh`, run in the same job first.

**The MacBook Pro first, the Mac Studio for the rest** (Thorsten, 2026-12-01 and 2026-12-03:
"Studio helps when no Gaming Mode is active"). A job goes to the label `mbp` while the MacBook
Pro has a free instance for it, and otherwise to `[self-hosted, macOS]`, the runner's default
labels, which every instance on both Macs carries and no other runner of this repository does:
the first instance that is free takes it. "Pick a runner" decides for "Build"; after the build,
the job "Send the shards" (`pick-runner.sh shards`) asks again for the shards. **A shard
needs the Mac's one simulator slot, not only a free instance** (Simulator slots, below): the first
goes to the MacBook Pro while none of its instances is busy, the rest to `[self-hosted, macOS]`.
With both Macs idle two shards run at once, one on each Mac, and the other two follow. Before 2026-12-23 a shard also went
to the MacBook Pro's second instance and waited there for the first one's tests, up to 33 minutes,
with the Mac Studio idle. **No job names the Mac Studio any more** (2026-12-30; until then the second shard did): its runner
goes offline whenever somebody uses that Mac (A Mac in use, below), and a job that names it would
wait there for hours. The price: a single shard that finds the MacBook Pro's slot taken may land on
its second instance and wait there for one shard's tests, with the Studio free. While the Studio is
offline, a job for `[self-hosted, macOS]` waits for the MacBook Pro.

A run's "Build" and its shards may land on different Macs; the products then travel as the
artifact `products` (Test shards, below).

| Event | Runner |
|---|---|
| push to `main`, hand run, pull request from a branch of this repository | the Macs, while one is online, busy or not: a job waits there for a free instance |
| the same, no such Mac online | GitHub |
| pull request from a fork | GitHub, always |
| the weekly scheduled run | GitHub, always: it checks the hosted image the TestFlight job needs |
| repository variable `MAC_RUNNER` = `off` | GitHub, always |
| the status token missing or expired | GitHub |

Each Mac's priority is set by `setup.sh --priority` (Priority, below). `pick-runner.sh` knows the
Macs by `MACS` (default `mbp mac-studio`) and the first by `FIRST` (default `mbp`): runner labels
and name prefixes.

**The pick asks GitHub before it queues.** A job sent to a self-hosted label waits up to 24
hours for a runner and cannot be moved once queued, so the pick job reads the runners' state
(`online`, `busy`) from the API first. That API needs the repository's Administration
permission, which `GITHUB_TOKEN` never has; the secret `MAC_RUNNER_STATUS_TOKEN` holds a
fine-grained token with only "Administration: read" on this one repository. Without the secret,
everything runs on GitHub. The summary of every run names the runner and why.

The beta's TestFlight upload goes to the MacBook Pro too while `TESTFLIGHT_ON_MAC` is `on`; see "TestFlight".

## Smoke and full runs

Every pull request and every push to `main` runs the **smoke tests**: one job, "Tests (1/4)", on
one simulator, with the unit tests, the sign-in test and the UI tests `scripts/smoke-tests.txt`
lists (17 of 106, one quick test per core path, about 6 minutes). A run takes about 15 minutes of
Mac time instead of about 62 for all four shards, and the simulator, the expensive part, boots
once (Thorsten, 2026-12-03). The **full suite**, four shards, runs on:

| when | started by |
|---|---|
| a release tag `v*`, the release candidate | the push of the tag; the live app uploads only after every shard is green |
| every night on `main`, slots 19:17, 22:17 and 01:17 UTC | `nightly.yml` starts `build.yml` by hand, so it runs on the Mac; skipped when `main` already passed a full run, or a full run started in the last 20 hours that still runs or reached its UI tests (a run that broke off before them counts as none). Three slots because GitHub delivers this repository's schedules 7 to 12 hours late. No TestFlight upload; red opens an issue |
| Mondays, 04:17 UTC | the schedule, on GitHub's image (Which runner, above) |
| a pull request with the label `full-tests` | its next push (a re-run reads the labels the run started with) |
| by hand | Actions → Build → Run workflow, `tests` full or smoke |

**A red nightly or weekly run** opens one issue labelled `build-failure`, or comments on the open
one. A cancelled one counts too, unless a newer run on the same branch replaced it. Only the next
green nightly or weekly run closes the issue; one closed earlier, by hand, opens again at the next
red run. With the secret `PROJECTS_TOKEN` (a token that may write the iPhoneblog board) the issue
also goes on the board; without it that step skips.

**Each red test of the nightly run** also gets an issue of its own, labelled `red-test`, or a line in
the one it has; a closed one opens again (`scripts/ci-red-tests.py`, #638). It holds the test's name,
the run's link and the first failed line without addresses and IDs. It names nobody: our agents look
at it first. A test that is green on a later try only adds a line to an
open issue. More than ten red tests in one night share one issue. The night never closes them: whoever
repairs or deletes the test does.

**Named UI tests, by hand on a branch.** The smoke run does not hold a new test, and the full suite
costs an hour. The choice `only` runs the unit tests, the sign-in test and exactly the UI tests in
`names`, classes or `Class/test`, separated by spaces or commas, on one simulator:

```bash
gh workflow run build.yml --ref <branch> -f tests=only -f names="SwipeUITests OneHubUITests/testRoomsAndThreadsRows"
```

- "Pick a runner" checks the names against the Swift files in `Tests/UITests` before anything is
  built: a name that does not exist, no name at all, or any character but letters, digits, `_`, `/`,
  comma and space stops the run there (`scripts/ui-shards.py --check-names`, tests in
  `scripts/test-ui-shards.sh`). So do names given with `full` or `smoke`.
- The job is called "Named UI tests", not "Tests (1/4)". A hand run reports on the branch's commit,
  and under the ruleset's name it would let a pull request merge on two chosen tests. The pull
  request's own smoke run is still needed.
- It runs on a branch only, never on `main` or a tag, so it uploads nothing to TestFlight.
- A second named run on the same branch cancels the first; name all tests in one run.
- **The unit tests and the sign-in test are left out when they are green for exactly this commit
  already**: in a green run that ran both, a hand run (`tests=smoke` or named tests) or the pull
  request's own run. The latter tests the branch merged into `main`, so it counts only while the
  commit contains all of `main`. "Send the shards" looks and names the run it relies on
  (`scripts/ci-units-green.py`); in doubt they run. No other kind of run leaves them out.
- **On GitHub's Mac with `-f where=hosted`**, build included, when ours are busy: at most two such
  runs at once, and only while fewer than two of our jobs are on that image and no release run
  waits or runs (`scripts/ci-hosted-mac.py named`; after an hour without room the run is red with
  nothing tested). The unit tests and the sign-in test stay out: closely timed ones turn red there
  for its speed alone, and the test proxy may not start in time (2026-12-30).
  For the same reason name no UI test that measures time. A UI test takes about 1.25 minutes there
  against 0.2 on ours, so name 40 at most.
- The simulator is an iPhone: tests for the iPad (`MediathekUITests`) skip themselves there and prove
  nothing.

**The core gate by hand** (`tests=core`, on a branch) runs what a release may one day wait for before
its upload: the unit tests, the sign-in and the 53 core paths, and nothing else
(releasing.md, "The core gate"). Its job is called "Core paths / Part 1 of 1", so it does not count for
the ruleset either.

**The budget is 15 minutes** of Mac time for a smoke run, build and tests together, waiting for a
runner or the simulator slot not counted (Thorsten, 2026-12-03). The test job's step "Within the
15-minute budget?" writes the time into the run's summary and warns when it is over. Over
budget, make the chain faster first; only then take tests out of the smoke list. The test job
prepares one simulator and its three steps share it (`build.sh`, `fresh_simulator`).

The first smoke run on the MacBook Pro (run 47189840977, 2026-12-03) took 7 min to build and 18
to test. Three things cost the most, and each is fixed: the Swift package cache moved 550 MB down
and up again (3.5 min; a self-hosted Mac now keeps its packages in `SPM_DIR`), sign-out waited
144 s for the badge reset on a fresh simulator (`PushCenter.detach` no longer waits), and the
golden simulator was built for the first time (6.6 min, once per runner and runtime).

"Pick a runner" decides (step "Smoke or full") and hands the shard list to "Tests". The ruleset
"main: green CI before auto-merge" requires Tests (1/4) to (4/4); on a smoke run the job
`tests-not-needed` reports shards 2 to 4 from Ubuntu as not needed. A bug only a non-smoke test
finds reaches `main` and the beta TestFlight; the nightly run finds it within a day, and a
release cannot upload until the full suite is green. `scripts/ui-shards.py --smoke` fails when
the list names a test that no longer exists.

### Nightly iPad run

Every other UI test runs on an iPhone, so the iPad layout had no test (ios#393). `ipad-nightly.yml`
runs the tests `scripts/ipad-tests.txt` lists (the Mediathek and the Blog page's bars) once a
night on `main`, on one iPad simulator, one shard, on our own Macs only: `[self-hosted, macOS]`,
never GitHub's hosted runners (Thorsten, 2026-12-15). One job builds and tests; its id is `test`
so the runner hook takes a simulator slot for it. The simulator is "iPad (<DEVICE_NAME>)", with its
own golden simulator beside the instance's iPhone. Slots 21:47, 00:47 and 03:47 UTC, 2.5 hours
after nightly.yml's. `scripts/ci-ipad-due.py` skips a slot when the iPad tests passed on `main`'s
commit or ran in the last 20 hours; the run is green then, and a notice on its page names the
reason. It asks for the job "iPad tests" and not for the run's result, because a slot that skips
is a green run too, and the job counts only once its step "UI tests on the iPad" ended (passed or
failed) or while it still runs: a job that broke off before, in the build or with a Mac that lost
GitHub, tested nothing, and the next slot runs. Its tests: `scripts/test-ci-ipad-due.sh`. A red scheduled run opens or updates
one issue labelled `ipad-failure`, which names the failed step or says that no Mac took the job.
The job's summary gives its Mac time.

## Test shards

"Build" runs `scripts/build.sh build-for-testing` once: the app and the unit, sign-in and UI test
bundles. On a full run four jobs "Tests (n/4)" then test those products without building
(`TEST_WITHOUT_BUILDING=1`), each against its own test homeserver. Shard 1 also runs the unit and
sign-in tests.

`scripts/ui-shards.py` splits the UI tests: it takes every test the built products hold
(`build.sh enumerate-ui`, which reads the test bundle's `@objc test…()` methods with `nm` in a
fraction of a second; `xcodebuild -enumerate-tests` booted the simulator for 1 to 2 minutes a
shard), gives each its time from `scripts/ui-test-times.json` (mean seconds per test on the CI
Macs; a new test counts as the median), and deals them out longest first to the shard with the
least time. Every shard computes the same split, and the script fails unless the four together
hold every test exactly once. When the split drifts, download the `logs-n` artifacts of a few
green runs and run `scripts/ui-shards.py --refresh <dir>/*/logs-*/ui.log`. The UI step stamps
each phase of its setup (`build.sh: HH:MM:SS cloned`, `booted`, `photos imported`, `xcodebuild
starts`, and `golden simulator built` when it had to) into the job log.

**A red test shows at once and hides nothing** (#638). `build.sh` passes xcodebuild's result
lines on with `grep --line-buffered`: macOS's grep otherwise holds back what it writes into a
pipe, and a UI shard's results reached the log only at its end, up to 70 minutes late. Each red
test also becomes an annotation ("Red test") on the run's page as it fails. In shard 1 the
sign-in and UI tests run after a red unit test as well, as long as the app launched.

**A red test runs once more, alone**, at the end of its own job ("Red tests, once more alone",
`scripts/red-alone.sh`): a rerun of the job could start only once the whole run had ended. A test
that went green in xcodebuild's own retry counts as unsteady and is not run again; one that stayed
red runs alone (`UNIT_ONLY` or `UI_ONLY`, without a retry, into `build/alone-<n>.log`, the first logs and
`ui.xcresult` stay) and is then "red alone" or "unsteady (green alone)". At most five a job. The
verdicts go into the job summary, an annotation each, and `build/red-alone.txt` in the logs
artifact.

**Green alone blocks nothing** (#638). When every red test of a job was green alone, the job ends
green, with the warning "Green with unsteady tests" that names them; each goes on the list in #638,
and one that is there twice within 7 days is repaired or deleted. The job stays red with more than
three such tests, a red sign-in test, a crash, a test over its time limit, a step stopped at its
limit, a test that never ran, or a repeat that gave no result. A run of named tests forgives none.

**Crash reports.** `scripts/crash-reports.sh` keeps every crash report written since the job started
in the logs artifact (`crashes`), whether the job is red or green, and a crash of the app is a
warning on the run's page. Until 2026-12-31 only a red job kept them, and only the last hour's: a
crash 80 minutes before its shard ended was lost.

**Green only on the second try** (#638): xcodebuild tries a red test once more, and a pass leaves the
job green. Such a test is named in the job summary and in an annotation all the same ("Tests that
were green only on their second try"), and "Failure screenshots" keeps the pictures of its failed
try. It is not run again and blocks nothing; it belongs on the list in #638.

**A golden simulator per runner.** Each test step starts on a clone of "<DEVICE_NAME>
(golden)": erased, booted once, the keyboard tip off, the test photos in its library, shut down.
`build.sh` builds it the first time, on a new runtime, and when the recipe or a fixture photo
changes, then deletes the step's simulator and clones the golden one under the same name. An
erase, a first boot and the photo import cost 1 to 5 minutes per step before (CI 2026-12-02).

**How many jobs at once** (Thorsten, 2026-12-01 to 2026-12-05): two instances on the MacBook
Pro (`mbp`, `mbp-2`, LaunchDaemons `de.iphoneblog.ci-runner` and `-2`) and one on the Mac Studio
(`mac-studio`, `de.iphoneblog.ci-runner`). With two on the Studio its load sat at 500 to 820 all
afternoon with 21 GB of swap, and Thorsten's own builds were killed (2026-12-04); he chose "1
runner only". One instance on each Mac boots a simulator at a time (Simulator slots, below; on the Studio the
Claude sessions have two more), so
two shards run side by side, and the MacBook Pro's free instance builds the next run meanwhile. The Mac Studio
works only while nobody uses it (A Mac in use, below). `setup.sh` knows each Mac's numbers as its defaults.

### Simulator slots

A booted simulator starts most of iOS, about 240 processes and up to 10 GB. Two at once filled
the MacBook Pro's 16 GB (5.5 of 6 GB swap, load 335, 2026-12-02), four put the Studio's load at
430 to 880 (2026-11-25), and two session simulators beside CI's put its swap at 15.8 of 17.4 GB
with a load up to 949 (2026-12-06). So each Mac has a fixed number of **simulator slots**, and
nobody boots a simulator without one: whoever finds none free waits.
`scripts/mac-runner/simulator-slot.sh` keeps them, for CI and for local sessions alike.

**The Mac Studio: 3 slots, shared by CI and the Claude sessions** (the owner, 2026-12-07). They
live in `/Users/Shared/ios-simulator-slots`, sticky and writable by everyone, so `ci` and
the owner's user both take slots there and only the taker gives one back. Its file `slots` gives
each class its numbers:

```
ci 1
session 2 3
```

Slot 1 is CI's alone, 2 and 3 are the local sessions'; a class never takes another's, so a
session never stands in CI's way and CI never in a session's. `setup.sh` writes the directory
on the Mac Studio (`simulator-slot.sh init "ci 1" "session 2 3"`); `simulator-slot.sh status`
shows who holds which.

**The MacBook Pro: 1 slot, CI only.** It has no shared directory; its runner `.env`'s
`SIMULATOR_SLOTS` (`setup.sh --slots`, 1) counts slots under `~ci/.ci-simulator-slot` (slot n:
`…-n`). Local runs there take no slot.

**One memory block for the simulators of both users.** Every iOS 27 simulator on a Mac keeps its
settings' counters in one shared memory block, `apple.sim.cfprefs.user.daemonv`. After a restart it
belongs to the user who starts the first simulator, and nobody else can write to it: the other
user's simulators then ran UI tests at about half speed or did not start (December 2026). On the
Mac Studio, where CI and the local sessions are two users, the LaunchDaemon
`de.iphoneblog.sim-prefs-shmem` creates the block at every start, for root and the group
`_developer`, which both users are in. `sudo scripts/mac-runner/sim-prefs-shmem.sh` installs it
(`remove` undoes it) and changes nothing while a simulator runs; `setup.sh` does not call it, so a
Mac that is set up again needs it by hand. `/var/log/de.iphoneblog.sim-prefs-shmem.log` has one line per start,
which must say "created" or "already right" with "gid 204 mode 660". If one user's UI tests are slow
after a restart and the other's are not, look there first.

**A quiet Mac.** The slots limit the simulators, not the load. Before its simulator boots, a test
shard waits while the Mac's 1-minute load is 300 or more, for 15 minutes at most, and then starts
with a warning on the run (`scripts/mac-runner/wait-for-quiet.sh`). The picker cannot do this:
GitHub's API tells a runner's state, not its load. The wait holds the CI slot and does not stop
local sessions, which have their own limits.

**CI** takes its slot in the runner's hooks: `setup.sh` installs `simulator-slot.sh` as every
instance's `/usr/local/libexec/ci-runner/job-started.sh` and `job-completed.sh` (named in each
instance's `.env`). Before a job with the id `test` (build.yml's shards), `test-helper`,
`test-helper-again` (helper Macs', the second no longer in use) or `perf` the hook waits
for a free slot and takes it; after the job it shuts the simulator down (with one slot every
simulator of `ci`, with more only the instance's own) and gives the slot back. "Build" and
every other job run beside it. The hooks live on the Mac, not in the checkout, so runs started
from older branches wait too. A change to `SLOT_JOBS` reaches a Mac only when `setup.sh` installs
the hooks again; `test-simulator-slot.sh` checks that every job that boots a simulator is in it. The job log shows the wait under "Set up runner" ("simulator
slot: all 1 held (mbp run … job test); waiting"). The wait counts against the job's
`timeout-minutes`, so the `test` job's limit (240) only leaves room for it, and the steps that
can hang carry their own limits (UI tests 90 minutes): v1.0.0-rc2's shard 4 waited 53 minutes on
`mac-studio-2`, had 33 of its 90 left and was cancelled (2026-12-04).

**Local sessions** take theirs in `scripts/build.sh` (`scripts/session-slot.sh`): `test`, `ui`
and `integration` take a session slot before the simulator boots, and when the script ends,
also on a failure or Ctrl-C, shut that simulator down and give the slot back. A run that finds
both session slots held prints one line ("simulator slot: all 2 session slots held (…); waiting
for one") and waits. `build`, `build-for-testing` and device builds boot nothing and take no
slot, so a build for the owner's iPhone never waits for one. `perf.sh` and `store-screenshots.sh`
take a session slot the same way. A session boots a simulator only through these scripts, never
with `xcrun simctl boot` by hand.

**One simulator per session slot** (#431). Both session slots once used the same "iPhone 17 Pro":
a run in the other slot reset its keychain, booted it again and shut it down when it ended, and a
UI run on it died one second after another session's `build.sh test` took the second slot
(2026-12-15). So `build.sh` takes the slot first and then names its simulator after it: a run in
slot 2 uses "iPhone 17 Pro (slot 2)", one in slot 3 "iPhone 17 Pro (slot 3)", created on the
newest runtime the first time (`simulator-slot.sh held` gives the number, `simulator-slot.sh
device <udid>` records the simulator in the slot, so giving the slot back shuts down only that
one). `DEVICE=<udid>` or `DEVICE_NAME` still win, and without a slot (CI, a Mac without the
shared directory) the name stays the device type. `build.sh test` resets the keychain and the
app's settings first, as `ui` does, because the UI tests leave the app signed in; it does so only on
a slot's simulator and stops with a message on any other (`simulator_is_own`). A Mac without slots
names one: `DEVICE_NAME="iPhone 17 Pro (slot 1)"`. Every action that boots a
simulator refuses the owner's own two, by udid or name (`simulator_not_private`). `UNIT_ONLY=Class[/test]` runs a part of the
unit tests, as `UI_ONLY` does for the UI tests. `perf.sh` and `store-screenshots.sh` take their
simulator the same way (#406): perf "iPhone 17 Pro (slot 2)", the store shots "iPhone 17 Pro Max
(slot 2)" or "iPad Pro 13-inch (M5) (slot 2)". One block does it for all three,
`scripts/simulator.sh` (`simulator_take`), tested in `scripts/mac-runner/test-simulator-slot.sh`.

Each slot is a directory (`mkdir` is atomic) holding the holder's pid and its start time: the
job's `Runner.Worker`, or the `build.sh` that took it. A holder that is gone (a crashed runner, a
killed job, a session's `kill -9`) counts as gone: the next taker shuts down the simulator it
left booted and takes the slot over.
Tests: `scripts/mac-runner/test-simulator-slot.sh`, in the workflow "Mac runner check".

**One build at a time on a Mac.** Two runs on one Mac share the user `ci` and with it one Xcode
build service; when two `build-for-testing` ran at once on the MacBook Pro on 2026-11-25, one
waited 42 minutes for a service that no longer answered it. `scripts/mac-runner/one-build.sh`
makes the second wait for the first. Shards do not build and need no lock. The TestFlight job
holds it only while fastlane archives and signs (`signed_build`); its upload (`upload_build`)
is a step of its own after the log line "build lock released", because altool needs no build
service and holding the lock through it kept a second Build job on the same Mac waiting while
the Mac sat idle.

Each instance's `.env` gives it its own ports (`180n8` for the homeserver, `180n9` for the blog
fixture, `190n8` and `190n9` for the browser sign-in's server) and its own simulator (`iPhone 17 Pro (CI n)`), so shards never meet each other or
Thorsten's own test runs on 8008 and 8793.

**The products travel two ways.** "Build" copies them to its Mac's disk
(`~ci/ci-products/<run>`, cleared after a day) and uploads them as a one-day artifact
`products`, in a tar because an artifact drops the executable bits. A shard on the same Mac
copies them from the disk; a shard on the other Mac, or on GitHub, downloads the artifact. The
Macs cannot hand them to each other directly: the network wall keeps `ci` off the LAN
(Isolation, below).

### A test run that ran no test is red

Every `scripts/build.sh test`, `integration` and `ui` ends with `scripts/tests-ran.py`, which reads
the xcodebuild log. It writes "Tests run (ui): 212 tests, 211 passed, 0 failed, 1 skipped" into the
log and the job summary, and turns the step red when no test ran or when one of the
`-only-testing:` filters (`UI_ONLY`, `UNIT_ONLY`, every line of `UI_TESTS_FILE`) matched no test,
naming each such filter. xcodebuild itself stays green in both cases: on 2026-12-28 four runs
tested nothing that way (a list without the `UITests/` prefix, a test file missing from the
project, two runs ending "passed 0 failed 0"; #638). A run that is empty on purpose says so with
`ALLOW_NO_TESTS=1`; the smoke run's shards 2 to 4 need none, as they never call build.sh.
A `build-for-testing` that fails leaves `build/products-incomplete`, and `TEST_WITHOUT_BUILDING=1`
then refuses to run: the products of an older build would be tested instead, without the tests
added since. The checks: `scripts/test-tests-ran.sh`.

### A helper Mac's unit tests

With the repository variable `HELPER_SHARDS` set to `on` (Thorsten's switch; off otherwise), an
idle helper Mac (a runner named `helper-<6 hex digits>` with only the label `helper`) takes unit
tests off shard 1: on every full run on our Macs (a pull request's, the nightly run, hand runs,
release tags, `main` included; decided 2026-12-31) and on runs of named tests. Never the build, a
TestFlight upload, a smoke run (over before a helper Mac is; a push to `main` is one), a fork's
pull request or the weekly run, which are on GitHub's Mac. No whole shard either: on the second
trial one ran a shard's tests at 3.3 times the MacBook Pro's time, slower as it went, and was past
its 60 minutes after 28 of 122 tests (2026-12-29).
Nor single UI tests: of 20 short ones on a helper Mac nobody was using, 19 were green at 3.3 times
the MacBook Pro's time, and one hung until its limit that was green in all 17 recent runs there
(2026-12-31).

- **Nobody waits for it.** "Send the shards" starts `helper.yml`, a run of its own, so a helper Mac
  that is slow, asleep or gone holds no run open. Shard 1 runs the unit tests of
  `scripts/unit-not-on-helper.txt` first, then its UI tests, then looks once whether the helper Mac
  had the others green (`helper-run.py`). Green: it leaves them out. Anything else, red included:
  it runs them itself, and its own result counts. A red helper run turns nothing red.
- **Which tests:** every unit test but the classes in that list, whose checks are too closely timed
  for a slower Mac: about 4 of the 9 minutes on the MacBook Pro (2026-12-30). `build.sh test` splits
  them (`UNIT_PART=ours` and `helper`), and the two parts are always all of them. A class that is
  red there and green on our Macs belongs in the list. The step stops after 20 minutes, about when a
  helper Mac became much slower on the trial.
- **Read rights only.** `permissions: contents: read, actions: read` (the other run's products), no
  secrets, no environment, checkout without credentials; `scripts/mac-runner/test-helper-jobs.py`
  fails the build's own check when a job that can reach the label `helper` has more. The workflow
  comes from `main`, the tests and scripts from the commit under test.
- **Its log** names the chip, cores and memory, and load and swap at the start and the end, to tell
  a slow run from a busy Mac; never the Mac or its owner.

## TestFlight

On `main` the upload starts as soon as "Build" is green and does not wait for the tests. A red
test then shows on that run and holds back the next upload: "Pick a runner" asks
`scripts/ci-last-main-tests.sh` whether the last finished `main` build had red tests, and if so
this run's upload is the job "TestFlight (after the tests …)", which waits for its own tests. A
fix therefore still reaches TestFlight once its tests pass. Pull requests need Build and Tests
(1/4) to (4/4) green to merge: on a smoke run that is the smoke job and three "not needed".

**The switch.** The repository variable `TESTFLIGHT_ON_MAC` decides: `on` sends the upload to
the MacBook Pro as below, anything else to GitHub's Mac. On 2026-12-04 builds 510 and 521 failed
on the MacBook Pro: codesign answered `errSecInternalComponent` on the first resource bundle,
because the System keychain held only the Apple WWDR certificate that expired in 2023 and no G3
intermediate (`setup.sh` installs G3 to G6 now, #142). Build 521 then uploaded from there.

**Where the upload runs (with `TESTFLIGHT_ON_MAC=on`).** On the MacBook Pro first; GitHub's Mac
when no instance of the MacBook Pro is free at the moment the upload is due, when it is offline,
or when the runner API does not answer. The job "Where the upload goes" decides right before the
upload (`pick-runner.sh upload`) and says in the run's summary where it went and why. Until
2026-12-28 the pick decided at the start, "online, busy or not", and the beta waited up to 90
minutes behind a test shard that held the MacBook Pro's second instance only to wait for the
Mac's simulator slot. Thorsten decided on 2026-12-04 that the upload runs there: it is his Mac,
and the Apple key may live there; the Mac Studio never uploads. GitHub's Mac took 13 to 15 minutes for the upload, building the
app from scratch. The key and certificate stay in the environment `apple`, which only `main`
may use; fastlane writes the key to the temp folder of the user `ci` and imports the
certificate into a keychain there, which the next upload replaces. fastlane needs Homebrew's
Ruby (`setup.sh` installs it; macOS's 2.6 is too old for the locked Bundler), and its gems stay
in `~ci/.bundle-ci`. The live app's release upload on a tag stays on GitHub's Mac.
fastlane gives the first read of the Xcode settings 30 seconds (`FASTLANE_XCODEBUILD_SETTINGS_TIMEOUT`
in the action `testflight`): its own 3 seconds ran out on 2026-12-23.

### Signing

codesign needs the whole chain of the Apple Distribution certificate: the certificate and key in
the job's keychain, Apple Root CA in macOS, and Apple's WWDR intermediate between them in the
System keychain. macOS ships no intermediates, and nobody signs in as `ci` for Xcode to add them,
so `setup.sh` installs WWDR G3 to G6, pinned by SHA-256 (step "Apple signing intermediates").
Without them codesign stops on the first bundle with `errSecInternalComponent` (builds 510 and
521, 2026-12-04, when both Macs held only the WWDR certificate that expired in 2023). The runner's
launchd plist already gives each instance its own security session (`SessionCreate`).

To prove signing on a Mac without an upload, run "Signing check" on `main` with `runner` set to
`mbp` or `mac-studio`: it runs the TestFlight steps with the lane `signed_build`.

```bash
gh workflow run signing-check.yml -R Philipp-solutions-de/iphoneblog-matrix-ios -f runner=mbp
```

## GitHub's Mac

GitHub's hosted Mac image `xcode-27` runs the weekly full run, forks, every fallback, the
performance run and the live upload. Its capacity for this repository varies and is not
published: on 2026-12-28 two and four jobs ran there at once, and a third was refused beside two.
A job that gets no runner within about 15 minutes is cancelled ("The job was not acquired by
Runner of type hosted even after multiple attempts"). So a full run there sends at most two
shards at once (`max-parallel`), and the weekly run has a `concurrency` group of its own, so it
never holds a push to main, and with it the beta. There a fresh simulator takes 4 to 5 minutes to
boot, so the step "The simulator launches the app" has 12 minutes on GitHub's Mac (6 on ours) and,
there only, one more try after the simulator service restarts; the job summary says so. A weekly
run that only lacked a runner, or whose simulator never launched the app, says so in its issue
("Not tested: …"), not as a red test.

**Ten shards on the weekly run** (#666): a UI test takes about 1.25 minutes there against 0.2 on
our Macs, so a quarter of the suite ran into the 90-minute limit of "UI tests" with a third still
to go (2026-12-28). The weekly run splits it in ten ("Tests (1/10)" …), about 46 tests and 57
minutes each, five rounds of two, about six hours. Every other full run keeps four shards: the
ruleset requires Tests (1/4) to (4/4).
A shard stopped at a step's limit names the tests it never ran (`scripts/tests-not-run.py`):
in its summary, first the one that was running, and as the annotation "Not run", which the
weekly report puts into its issue next to "red". The launch check's first failed try stays
visible as its own step, marked failed, beside the second.

**The performance run waits for room** there (`scripts/ci-hosted-mac.py perf`, in its job "Wait
a minute for later pushes", on the free Ubuntu runner): while two of our jobs wait for or run on
`xcode-27`, a release run waits or runs, or an older measurement still waits. A release never
waits. After 90 minutes the measurement is skipped, and the job summary says why; it is not red.
Nothing is cancelled. Two is our own limit, not GitHub's: its capacity varies and the real limit
is unknown; a live upload that gets no Mac in 15 minutes is started again (docs/releasing.md).
The checks: `scripts/test-ci-hosted-mac.sh`.

## Priority

Set per Mac by `setup.sh --priority` (Thorsten, 2026-12-01 and 2026-12-04); the decided value,
`normal` on both Macs, is `setup.sh`'s default, because a run without `--priority` on 2026-12-03 put the MacBook Pro back at
nice 20, where Thorsten's own background work starved the simulator's web content and UI tests
timed out (`kAXErrorServerNotFound`, 2026-12-04):

| Mac | `--priority` | What |
|---|---|---|
| MacBook Pro | `normal` | no lowering: CI runs at the priority of any program, while he works too |
| Mac Studio | `normal` | the same. CI runs there only while nobody uses it (A Mac in use, below); at nice 20 with two simulators, UI tests starved there (2026-12-04) |

`--priority nice` (`ProcessType` Standard, `Nice` 20, low-priority I/O) is still available for a
Mac where anything of Thorsten's must come first.

The third setting, `--priority background`, adds the background QoS class (`taskpolicy -b`):
efficiency cores only. It is too slow for CI: the MacBook Pro's M1 Pro has two efficiency cores,
too few for a build (Thorsten, 2026-11-25), and on the Mac Studio a test shard ran past its 90
minutes (Thorsten, 2026-11-28).

Every process the runner service starts inherits the LaunchDaemon's setting. Besides, the job's
first step starts `scripts/mac-runner/lower-priority.sh`, which every 5 seconds gives each process
of the user `ci` nice 20 and, only on `background`, the background QoS class (`MAC_PRIORITY` in the
runner's `.env` says which); on `normal` it ends at once. A loop over the user rather than a
wrapper around the job, because the simulators, `XCBBuildService`, `SWBBuildService` and the
compilers they start come from launchd and XPC, outside the job's process tree. The runner ends
the loop with the job, and each test shard shuts down its own simulator at the end
(`scripts/mac-runner/shutdown-simulator.sh`), so none idles between jobs. The step "The job's
processes and their priority" lists them with nice and priority at the end of each job. Changing
a Mac's priority means `setup.sh` with the other `--priority`.

## Isolation

`scripts/mac-runner/setup.sh` builds all of this; each part answers one way in.

| Part | What it keeps out |
|---|---|
| user `ci`: standard, hidden, own group, no password, no login, no keychain secrets | the runner never runs as Thorsten |
| every other home folder `chmod 700` | macOS makes homes 755, so any user could read `~/localprojects`, `~/worktrees`, `SynologyDrive` |
| pf anchor `com.apple/ci-runner`, reloaded every five minutes by `de.iphoneblog.ci-runner.pf` | `ci` reaches loopback and the internet only: not `iron` over WireGuard, not the LAN, NAS or Home Assistant |
| forks never routed to the Mac (above) | strangers' code |
| repository setting: approval required for **all** outside contributors | a fork that edits `build.yml` to name the Mac anyway |

**The routing alone does not stop a hostile fork.** A pull request runs the workflow file of its
own merge commit, so a fork can rewrite `runs-on`. What stops it is the approval: no workflow of
an outside contributor runs until someone with write access presses "Approve and run". **Read the
diff of `.github/` before you approve.** The setting is under Settings → Actions → General →
"Approval for running fork pull request workflows from contributors", set to "Require approval
for all external contributors" on 2026-11-20. Check it:

```bash
gh api repos/Philipp-solutions-de/iphoneblog-matrix-ios/actions/permissions/fork-pr-contributor-approval
```

`.github/workflows/mac-runner-check.yml` proves the wall from inside a job on each Mac that is
online, weekly and on every pull request that changes `scripts/mac-runner/`: it runs as `ci`, has no admin, sudo or keychain,
cannot list another home, cannot reach `iron`, the router or the NAS (all open to Thorsten's
user), and does reach the internet and loopback. By hand: `sudo -u ci -H scripts/mac-runner/check-isolation.sh`.

Branches of this repository are trusted: whoever can push here can already change the app.

External disks mounted with "Ignore ownership on this volume" are open to every user; `setup.sh`
names each and the command that closes it (`sudo diskutil enableOwnership <volume>`).

## Setup

Once per Mac, as Thorsten, in a checkout of this repository:

```bash
scripts/mac-runner/setup.sh                    # the Mac Studio
scripts/mac-runner/setup.sh --machine mbp      # the MacBook Pro
```

`--machine` is the runner label and the instances' names, `--count` the number of instances
(more are stopped and unregistered), `--slots` how many of them may boot a simulator at once
(Simulator slots, above), `--priority` as in Priority, above. Each Mac's decided values are the
defaults: 2 instances on the MacBook Pro and 1 on the Mac Studio, 1 slot (on the Studio the
shared directory's slot 1), `normal` on every Mac. It fetches a registration token with his `gh` login, asks for the Mac password once, and then
creates the user, the wall and the LaunchDaemons. While it replaces the runners' LaunchDaemons, it stops the power switch and the Studio's switch, which would otherwise restart the old ones, and starts them again on exit, a failed run included. Run it while no job runs: a changed service
definition restarts its runner.

| LaunchDaemon | Runs | What |
|---|---|---|
| `de.iphoneblog.ci-runner` (and `-2` on the MacBook Pro) | always (a laptop: on power), as `ci` | the runner instances, `/Users/ci/actions-runner` (and `-2`), label `mac-studio` or `mbp`, logs `/Users/ci/Library/Logs/<label>.log` |
| `de.iphoneblog.ci-runner.pf` | at boot, every 5 minutes, as root | loads the network wall if it is missing |
| `de.iphoneblog.ci-runner.xcode` | at boot, daily 05:10, after an Xcode update, as root | Xcode licence, first launch, iOS runtime; holds the runner back until they are ready (below) |
| `de.iphoneblog.ci-runner.power` | a Mac with a battery only: at boot, every 30 seconds, as root | starts the runners on power, stops them on battery or hold (On a laptop, below) |
| `de.iphoneblog.ci-runner.awake` | a Mac with a battery only: always, as root | `caffeinate -s`: no system sleep while on power |
| `de.iphoneblog.ci-runner.studio` | the Mac Studio: always, as root | lets the runners work only while nobody uses the Mac (A Mac in use, below) |

Then the status token, in the browser: GitHub → Settings → Developer settings → Fine-grained
tokens → Generate new token. Resource owner `Philipp-solutions-de`, only the repository
`iphoneblog-matrix-ios`, permission Administration: Read-only, expiry one year. Store it without
printing it:

```bash
gh secret set MAC_RUNNER_STATUS_TOKEN -R Philipp-solutions-de/iphoneblog-matrix-ios
```

`setup.sh` changes nothing on a second run, so it is also the repair: run it again.

The MacBook Pro has no `gh` login. Its runners were registered from the Mac Studio: a
registration token from `gh api -X POST repos/…/actions/runners/registration-token` in a file
copied to the MacBook Pro, then `sudo scripts/mac-runner/setup.sh --as-root <file> --machine mbp`
there (a removal token, when instances go, in `<file>.remove`), and the file deleted.

## On a laptop

The MacBook Pro takes jobs only at home and on power (Thorsten, 2026-12-01). Its **CPU gate**
(infra repository, `mac/cpu-gate/`, `docs/runners.md` "The CPU gate") closes when the Mac is away
from home, on battery, or Thorsten is using it, and writes the reasons to
`/Users/Shared/cpu-gate/state`. The runners ignore the reason `active`: CI runs while he works
(Slipstream still pauses for it). The gate calls `power-switch.sh` within about 2 seconds of a
change; `power-switch.sh` also checks every 30 seconds by itself:

- **Gate closed for `away`, `on-battery` or `forced`**: it stops every runner at once, a job in the middle included, then ends every
  process of `ci` (the job, its simulators, its build service). The run fails or is cancelled;
  Thorsten accepts that. Jobs queued on the Mac's label wait until the gate opens again, or until
  GitHub drops them after a day.
- **On power**, gate open (or no gate, as on the Mac Studio), and Xcode ready: it starts every
  runner. `caffeinate -s` keeps the Mac awake
  while it is plugged in; the display may sleep. A closed lid without an external display still
  sleeps, and the runners then show offline.
- **On battery** without a gate: it stops each instance without a job at once, so none takes a new one, and
  lets the instances with a job finish it. Jobs already queued on the Mac's label (a run's test
  shards after its build) go to those, one after the other, instead of waiting there for a day.
  Once no job has run for two checks in a row, the last instances stop too.
- **Hold**: while `/Users/Shared/ci-runner-hold` exists, it acts as on battery. Any user may
  create the file, for example before a game test on the same Mac (trebuchet-testlab), and
  delete it afterwards. `pgrep -f Runner.Worker` printing nothing means no job runs.

The Mac Studio's instances then take every job sent to `[self-hosted, macOS]`; a job already
sent to `mbp` waits for the MacBook Pro. The
power switch also stops and starts a runner a user installed with the runner's own `svc.sh`
(LaunchAgents `actions.runner.*`). Log: `/var/log/ci-runner-power.log`.

## A Mac in use

The Mac Studio works for CI only while nobody uses it (decided 2026-12-30:
"we need it to be a low prio and only when they are not at use"). The MacBook Pro is not part of
this: CI runs there beside its owner's work, as before (On a laptop, above). Nor are the helper Macs
for now: the switch can run there too, but is installed on none.
`scripts/mac-runner/studio-switch.sh`, the root LaunchDaemon `de.iphoneblog.ci-runner.studio`, looks
every second. **In use** is a Mac

- whose last input at keyboard or mouse is less than 10 minutes ago,
- or on which a game is open, also without input, and for 10 minutes after it closed: macOS Game
  Mode is on, or an app runs that calls itself a game (`LSApplicationCategoryType`), lies in
  Steam's folder of games, or is a Windows program other than Windows' and Steam's own (CrossOver),
- or that gives no answer to one of these questions,
- or, on a helper Mac, that its owner paused (`ci-helfer pause`).

What happens then:

- **Somebody comes**: every instance stops at once. launchd sends each runner `SIGTERM`; the runner
  cancels its job, which fails at once with "The runner has received a shutdown signal", and
  GitHub sees the runner offline, so new work goes to the MacBook Pro. What is left of `ci`
  after 10 seconds (the build, the simulators, CoreSimulator) gets `SIGKILL`. The job is stopped,
  not frozen: frozen, it would keep its memory.
- **Meanwhile** nothing can start a runner, not even for a second (`launchctl disable`; on a laptop
  the CPU gate's file, which the power switch obeys). When the switch itself ends, it lifts that.
- **Nobody there for 10 minutes**: every instance runs again, once Xcode is ready.

**What it reads about the person:** the number of seconds since the last input (`ioreg`,
`HIDIdleTime`) and which kinds of app run. Neither is logged, kept or sent. Its log,
`/var/log/ci-runner-studio.log`, says "busy" and "free"; GitHub sees a runner online or offline.

**Dropped jobs run again.** `.github/workflows/requeue.yml` runs when a run of "Build",
"Performance" or "Nightly iPad tests" ends red. `scripts/ci-requeue.py` looks at the annotations of
its failed jobs: if each says "received a shutdown signal" or "lost communication with the server",
it reruns the failed jobs and those after them, from the beginning.

- **Dropped by the Mac Studio only:** as often as it takes (up to 20 attempts, a guard against a
  loop), so somebody at the Mac never leaves a run red. From the fourth attempt on these jobs go to
  the MacBook Pro (`github.run_attempt` in the workflows' `runs-on`), and wait for it if it is away.
- **Dropped by another Mac:** at most twice per run (three attempts in all). A job that
  never got a Mac counts as well: GitHub cancels one that its hosted image did not take within about
  15 minutes ("The job was not acquired by Runner of type hosted"), so it ends as cancelled, not as
  failed (#591).
- **Never:** a run that also failed on its own merits stays red. A job cancelled by hand or by a
  newer push does not run again, nor does a run a later one on the same branch has overtaken.
- **A helper Mac's run** (`helper.yml`) is not started again: shard 1 then runs those tests itself.

GitHub reruns a job only after the whole run has ended, so the rest of the run finishes first.
Tests: `scripts/test-ci-requeue.sh`.

**Installing it on a Mac that already has a runner**, without `setup.sh`, from a reviewed commit on
`main`. It asks for the Mac's password, changes no registration and no label, and keeps the
version it replaces:

```bash
f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/Philipp-solutions-de/iphoneblog-matrix-ios/<commit>/scripts/mac-runner/studio-switch.sh -o "$f" && sudo sh "$f" install
```

Back to how it was before:

```bash
sudo sh "/Library/Application Support/ci-runner/studio-switch.sh" undo
```

`scripts/mac-runner/studio-switch.sh check` prints "busy" or "free" and changes nothing. Tests with
fake system tools: `scripts/mac-runner/test-studio-switch.sh` ("Mac runner check").

Game Mode is only read, never switched, and must follow its automatic policy. Forced on
(`gamepolicyctl game-mode set on`), it reads "on" all the time and the Studio never runs CI; it was
forced on until 2026-12-01. `setup.sh` warns about it. Fix, as the Mac's owner:
`/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl game-mode set auto`.

**A Mac on pause: `MACS_PAUSED`.** A Mac in use needs no switch any more; this one takes a Mac out
for longer, for another reason. Thorsten sets the repository variable `MACS_PAUSED` to the Macs
that take no job, by label (`mac-studio`, or `mbp,mac-studio`); only he sets and clears it:

```bash
gh variable set MACS_PAUSED --body mac-studio -R Philipp-solutions-de/iphoneblog-matrix-ios
gh variable delete MACS_PAUSED -R Philipp-solutions-de/iphoneblog-matrix-ios
```

While it is set, `pick-runner.sh` sends no job to a paused Mac and none to the shared
`[self-hosted, macOS]`, which reaches it too: the build and every shard go to the other Mac by
its own label and wait there; a helper Mac still takes its unit tests. With both Macs paused, the run goes to GitHub. The
beta never leaves the MacBook Pro for the Mac Studio: with the MacBook Pro paused it goes to
GitHub's Mac. The iPad nightly run and the isolation check leave a paused Mac out as well.
Empty or unset: as before. A job already queued for a Mac stays there; the switch counts from the
next run. Tests: `test-pick-runner.sh`.

## Runs that merge

A run gives way to a later one (Thorsten, 2026-12-03: abort a run a minute old or younger in
favour of a later one, and merge later runs into one while they have not started).
`scripts/ci-superseded.py` decides; its tests, `scripts/test-ci-superseded.sh`, run in "Pick a
runner".

- **A push to a branch** cancels the branch's older run already (concurrency group,
  `cancel-in-progress`).
- **A push to `main`** keeps a run in progress, and GitHub keeps only the newest pending one.
  So "Pick a runner" (and perf.yml's first job) waits until the run is a minute old; a later
  push to `main` by then cancels this run and the later one starts.
- **"Build" on the Mac**, after waiting for a free instance, cancels its run if a later run of
  the same branch exists: the later one holds the same commits and more, and TestFlight wants
  the newest build. A run whose build is done is kept, so finished work is not thrown away.
- **A closed or merged pull request**: "Build" and each test shard cancel the run when they
  start.

A cancelled or skipped later run does not count. An API error counts as "go on".

## Who goes first

GitHub gives a free Mac instance to whichever job is waiting, with no rank, so a release run
(a tag `v…`, a release candidate) stood behind every run queued before it: in rc6 its first
shard waited 65 minutes for a simulator; on 2026-12-28 the beta of main waited behind the SDK
update's last shard (#666). The runners and labels stay as they are. Instead, runs hold back
before they queue for a Mac, in this order (decided 2026-12-28). **Changed that day:** `main`
used to never wait; it now waits for a release run, like every run for those before it, and like
all of them **at most 60 minutes**:

1. a release run (a tag `v…`)
2. `main` (its beta upload)
3. pull requests, pushes to other branches and hand runs on a branch
4. the nightly run, hand runs on `main` and the SDK update (`sdk-bump`)

`scripts/ci-release-first.py` decides; its tests, `scripts/test-ci-release-first.sh`, run in
"Pick a runner".

- **A run waits only for runs that rank before it**, while one of them waits or runs and its
  test shards are not all on a Mac yet: the first never waits, two of a rank go as GitHub
  sends them. It waits in "Pick a runner" and again in "Send the shards", after its build, on
  GitHub's free Ubuntu runner, **60 minutes at most in all**; then it queues as before, so no
  pull request stands still.
- **Never held back, and holding no one:** the weekly run and a pull request from a fork (both
  run on GitHub's Macs) and any other event.
- **The nightly runs** (`nightly.yml`, `ipad-nightly.yml`) still skip while a release run waits
  or runs, and their page says so. A night that did not test is not green.
- **Nothing is cancelled or moved.** A run that goes first still waits for the jobs already on
  the Macs, and a shard already queued keeps its place.
- **In doubt it goes on:** if GitHub's API does not answer, or answers with something the script
  does not read, the run goes on at once. The API does not show a hand run's inputs, so another
  hand run on `main` counts as the nightly run.

## Xcode

The workflow wants Xcode `XCODE_MAJOR` (27). GitHub's image picks its newest 27.x, betas
included; the Mac uses `/Applications/Xcode.app`. "Check Xcode and the iOS runtime" fails the
job when the Mac has another major version, or no simulator runtime for its SDK.

**A test shard needs exactly the build's Xcode** (#635). It runs products another Mac may have built,
so "Build" hands on its version with the build number, and `scripts/ci-xcode.sh` ends a shard whose
own differs, before any test: "Another Xcode than the build", with both versions. That can happen in
the hours after an Xcode update, until the MacBook Pro has its copy (below); rerun the failed jobs
then. Tests: `scripts/test-ci-xcode.sh`.

- **Xcode itself**, on the Mac Studio, updates through the App Store with automatic updates on,
  signed in with Thorsten's Apple ID. That sign-in is the one thing only he can do. A new major
  Xcode (28) means changing `XCODE_MAJOR` in the same pull request that moves the hosted image.
- **The MacBook Pro gets a copy** of the Mac Studio's Xcode and iOS runtime, every hour, from
  the Mac Studio's LaunchAgent `de.iphoneblog.xcode-sync` (Thorsten's user, log
  `~/Library/Logs/xcode-sync.log`). Its App Store updates Xcode by itself, but
  `xcodebuild -downloadPlatform iOS` fails there as root, so without the copy its runners stay
  offline after every update (a day and a half from 2026-12-18). The agent runs
  `scripts/mac-runner/copy-xcode.sh mbp`, which only reads while both Macs are in step. It
  copies Xcode when the Studio's is newer and no job runs there (meanwhile an older 27.x builds and
  tests its own products; a shard of the other Mac's build fails there at "Xcode", and so does
  every job on another major), and the runtime when the MacBook Pro
  lacks the one for the SDK. It waits while the MacBook Pro is away, while somebody uses this Mac,
  and while the MacBook Pro's Xcode is newer than the Studio's, until the Studio's App Store
  catches up. It needs passwordless sudo on the MacBook Pro. Install or update it with
  `scripts/mac-runner/xcode-sync.sh mbp`, remove it with `--remove`, both on the Mac Studio
  without sudo; run `copy-xcode.sh mbp` by hand to do it now.
- **Everything after an update** is `de.iphoneblog.ci-runner.xcode`. It starts when Xcode's
  `version.plist` changes, at boot and daily at 05:10. It accepts the licence, runs the
  first-launch install, and downloads the iOS simulator runtime that matches the new SDK
  (`xcodebuild -downloadPlatform iOS`, 8.3 GB, no Apple ID needed, about an hour). **While
  Xcode is not ready it stops the runner**, so GitHub sees the Mac offline and every job goes
  to GitHub's runner instead of failing; it starts the runner again when the runtime is in.
  Log: `/var/log/ci-runner-xcode.log`. To run it now:
  `sudo launchctl kickstart -k system/de.iphoneblog.ci-runner.xcode`.
- **The runner** updates itself to each new release.

## Running it

- **State:** `gh api repos/Philipp-solutions-de/iphoneblog-matrix-ios/actions/runners --jq '.runners[] | {name,status,busy}'`
- **Send everything to GitHub for a while:** `gh variable set MAC_RUNNER -b off -R Philipp-solutions-de/iphoneblog-matrix-ios`;
  `gh variable delete MAC_RUNNER …` brings the Mac back.
- **Restart a runner:** `sudo launchctl kickstart -k system/de.iphoneblog.ci-runner` (`-2` for the
  second instance on the MacBook Pro)
- **Keep jobs off the MacBook Pro for a while:** `touch /Users/Shared/ci-runner-hold` there,
  `rm` it to take jobs again (On a laptop, above).
- **Ports:** each instance's own (Test shards, above); `TEST_HOMESERVER_PORT` and
  `FIXTURE_PORT` default to 8008 and 8793 everywhere else.
- **Swift package cache:** one per workspace folder (`spm-github-hosted-github-…` on GitHub,
  `spm-self-hosted-<runner name>-…` on the Macs), because the packages record absolute paths
  and every runner instance has its own folder.
- **Disk:** a job needs about 40 GB free (iOS runtime, derived data, Swift packages,
  simulators). The checkout wipes `build/` at the start of every job.

## Measured

PR #53, 2026-11-20, the same code on both runners:

| Step | GitHub `xcode-27` | Mac Studio |
|---|---:|---:|
| waiting for a runner | 60 min (53 on a second run) | 0 |
| build | 5.3 | 1.1 |
| unit tests | 9.2 | 2.5 |
| sign-in test | 5.7 | 2.5 |
| UI tests | 84.2 | 80.2 |
| the job | 108 | 88 |
| push to result | 168 | 89 |

Building and unit testing are four times as fast; the UI tests are not, so the gain is the
queue and the first 20 minutes. RichMessagesUITests alone takes 22.5 minutes on the Mac. The
runner has no window session (a LaunchDaemon), so the simulator may render without the GPU;
the UI tests are split into four shards on parallel simulators (see "Test shards", above).

**The simulator is an iPhone 17 Pro, chosen by name.** The iOS 27.2 runtime's default devices
hold only the iPhone Duo, a foldable whose inner screen gets the iPad layout without a tab bar;
53 UI test runs failed on it before `scripts/build.sh` stopped taking the first iPhone listed.
It creates the iPhone 17 Pro when the machine has none (`DEVICE_TYPE` picks another).

## Simulators

Each instance has its own simulator, `iPhone 17 Pro (CI n)`, and every test job erases it
first (`scripts/build.sh`, `fresh_simulator`). An erase resets the device's data, not every
state the device keeps outside it. After the MacBook Pro went from two instances to one
(2026-12-02), `CI 1` showed "Unable to Load Photos" in the photo picker and hid the links in
the blog web view from XCUITest, on all four shards of main, although each job had erased it.
A deleted and newly created device had neither fault.

So `setup.sh` renews the simulators after every change to the instances:
`scripts/mac-runner/reset-simulators.sh <count>` stops `ci`'s simulators and its
CoreSimulatorService, deletes every `(CI n)` device, and creates one per instance on the newest
iOS runtime, booted once so no job pays the first boot. It refuses while a job runs. By hand,
when photo or web view tests fail on one Mac only:

```bash
touch /Users/Shared/ci-runner-hold        # a laptop: no new job; wait for the running one
sudo scripts/mac-runner/reset-simulators.sh 1
rm /Users/Shared/ci-runner-hold
```

**Since 2026-12-03 a job no longer erases its simulator: it clones a golden one**
(`scripts/build.sh`, `clone_golden`), built once per Mac, instance and runtime. Each clone is a
new device, so a reset does not help against a fault that comes with the clone. One did: the
photo import can leave the golden simulator's photo library with an open transaction, and every
clone then finds it on its boot and runs the library's crash recovery (recounts, a cloud feed
rebuild, a second import of every file). A photo picker opened during that work most likely shows
"Unable to Load Photos" (seen in the logs, not with the picker itself): `AvatarUITests` and `RichMessagesUITests` on the MacBook Pro, on some shards and not
others, clones of one golden simulator passing at 13:04 and failing at 14:23 (v1.0.0-rc2,
2026-12-04), and again after a reset. On the MacBook Pro 2 of 3 golden simulators built the
old way had the open transaction, and one clone's recovery had not ended after 5 minutes; on the
Mac Studio 0 of 3. Since recipe 2, `photo_library_settled` boots the golden simulator again until
a boot finds no open transaction, by the photo daemon's log ("handling 1 outstanding
transactions..."), and only then marks it built: on the MacBook Pro 3 of 4 needed a second boot,
7 to 10 minutes in all, and all 4 clones started clean. A new recipe number builds every golden
simulator again on its next test step; no reset is needed for that.

## Removal

```bash
scripts/mac-runner/remove.sh                    # the Mac Studio
scripts/mac-runner/remove.sh --machine mbp      # the MacBook Pro
```

unregisters that Mac's runners, stops and deletes the LaunchDaemons and the network wall, and ends
whatever still runs as `ci`. CI carries on at once on GitHub's runner. `--delete-user` deletes
the user `ci` and its home as well. The home folders stay closed; the script prints the modes
they had. Developer mode (`DevToolsSecurity`) stays on. The Mac Studio's Xcode sync is separate:
`scripts/mac-runner/xcode-sync.sh --remove` there; left in place, it finds no runner on a
MacBook Pro without one and does nothing.
