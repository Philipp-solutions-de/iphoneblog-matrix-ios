# CI and the Mac runners

What CI runs and when, and the Macs it runs on. Two questions have their answer elsewhere:
**a test is red** ([ui-tests.md](ui-tests.md), "When a test is red") and **a release**
([releasing.md](releasing.md)).

CI runs on two Macs of our own while one is online, a MacBook Pro (label `mbp`) and a Mac Studio
(label `mac-studio`), and on GitHub's hosted image `xcode-27` otherwise. On our Macs it runs as a
user of its own that reaches nothing else there (Isolation, below).

## Smoke and full runs

| When | What runs | What it decides |
|---|---|---|
| a push to a pull request | the build and the **smoke tests**: unit tests, sign-in, about 20 UI tests (`scripts/smoke-tests.txt`); the performance tests | Build and Tests (1/4) to (4/4) must be green to merge. The performance run is not required |
| a push to `main` | the same | the beta goes to TestFlight right after the build (TestFlight, below) |
| a release tag `v…` | the **full suite**: unit tests, sign-in, every UI test, in four shards; a part of it after a change to tests only (releasing.md) | the live app is uploaded when all of it is green. With the switch `RELEASE_GATE=core` it waits for the core gate only, and the full suite follows (releasing.md, "The core gate") |
| every night | the full suite on `main`; the iPad tests (Nightly iPad run, below) | uploads nothing; each red test gets an issue |
| Mondays | the full suite on GitHub's image (GitHub's Mac, below); the newest Matrix SDK on a branch of its own | uploads nothing; red opens an issue |
| a push to a pull request labelled `full-tests` | the full suite instead of the smoke tests | as for every pull request. A re-run reads the labels the run started with |
| by hand | Actions → Build → Run workflow, `tests` = `full`, `smoke`, `only` or `core` | on a branch nothing is uploaded; on `main` `full` and `smoke` upload the beta too |

"Pick a runner" in `build.yml` decides this (step "Smoke or full"). On a smoke run the job
`tests-not-needed` reports shards 2 to 4 as not needed, because the ruleset asks for all four. What
only a test outside the smoke list finds reaches `main` and the beta; the nightly run finds it
within a day.

**The budget of a smoke run is 15 minutes** of Mac time, build and tests together, without the
waiting. The step "Within the 15-minute budget?" writes the time into the run's summary and warns
above it. Over budget, make the chain faster first; only then take tests out of the smoke list.

**A pull request may not add UI tests above the limit** of 250: the step "No more UI tests than
before" in "Build" (`scripts/ui-test-count.sh`, AGENTS.md).

### The nightly run

`nightly.yml` starts `build.yml` on `main`, so that it runs on our Macs. It has three slots, 19:17,
22:17 and 01:17 UTC, because GitHub delivers this repository's schedules hours late. A slot skips
when

- `main` already passed a full run,
- a full run on `main` started in the last 20 hours and still runs or reached its UI tests (one that
  broke off before them does not count),
- a release run waits or runs. The page then says that this night did not test.

A red or cancelled nightly or weekly run opens one issue labelled `build-failure`, or comments on
the open one; the next green one closes it. Each red test of the night gets an issue of its own as
well (ui-tests.md, "When a test is red").

### Nightly iPad run

`ipad-nightly.yml` runs the tests in `scripts/ipad-tests.txt` once a night on `main`, on one iPad
simulator, in one job that builds and tests. It runs on our own Macs only, never on GitHub's. Its
slots are 21:47, 00:47 and 03:47 UTC; `scripts/ci-ipad-due.py` skips a slot when these tests passed on
`main`'s commit or ran in the last 20 hours, and a release run goes first here too. A red scheduled
run opens or updates one issue labelled `ipad-failure`, which names the failed step or says that no
Mac took the job.

### Named UI tests

The smoke run does not hold a new test, and the full suite takes hours. `tests=only` runs the unit
tests, the sign-in test and exactly the UI tests in `names` (classes or `Class/test`, separated by
spaces or commas) on one iPhone simulator:

```bash
gh workflow run build.yml --ref <branch> -f tests=only -f names="SwipeUITests OneHubUITests/testRoomsAndThreadsRows"
```

- On a branch only, never on `main` or a tag. A name that does not exist stops the run before the
  build.
- A second named run on the same branch cancels the first: name all tests in one run.
- Its job is called "Named UI tests", so it does not count for the ruleset: the pull request's own run
  is still needed.
- The unit tests and the sign-in test are left out when a green run of exactly this commit already ran
  both (`scripts/ci-units-green.py`).
- `-f where=hosted` runs them on GitHub's Mac, at most two such runs at once, without the unit tests and
  the sign-in test. A UI test takes about six times as long there: name 40 at most, and none that
  measures time.
- Tests for the iPad skip themselves there and prove nothing.

`tests=core` runs the release's core gate alone (releasing.md, "The core gate").

## Which runner

"Pick a runner" runs `scripts/mac-runner/pick-runner.sh` on GitHub's Ubuntu runner and says in the run's
summary what it chose and why.

| Event | Runner |
|---|---|
| a push, a hand run, a pull request from a branch of this repository | our Macs while one is online, busy or not: a job waits there for a free instance |
| the same, no Mac of ours online | GitHub |
| a pull request from a fork | GitHub, always |
| the weekly run | GitHub, always: it checks the image the live upload needs |
| repository variable `MAC_RUNNER` = `off`, or no answer about the runners' state | GitHub |

**The MacBook Pro comes first.** A build goes there while it has a free instance, otherwise to
`[self-hosted, macOS]`, the labels every instance of both Macs carries: the first free one takes it. After
the build "Send the shards" asks again. A shard needs the Mac's one simulator slot (Simulator slots, below),
so one goes to the MacBook Pro while none of its instances is busy, and the rest to
`[self-hosted, macOS]`. Only the core gate names the Mac Studio, and only while its slot is free at that
moment.

The runners' state comes from GitHub's API, which needs the secret `MAC_RUNNER_STATUS_TOKEN`: a
fine-grained token with "Administration: read" on this one repository. Without it everything runs on
GitHub.

**A Mac on pause: `MACS_PAUSED`.** This repository variable takes a Mac out for longer, by label
(`mac-studio`, or `mbp,mac-studio`). Only the owner sets and clears it:

```bash
gh variable set MACS_PAUSED --body mac-studio -R Philipp-solutions-de/iphoneblog-matrix-ios
```

```bash
gh variable delete MACS_PAUSED -R Philipp-solutions-de/iphoneblog-matrix-ios
```

While it is set, no job goes to that Mac or to the shared labels, which reach it too: everything goes to
the other Mac by its own label; with both paused, to GitHub. It counts from the next run; a job already
queued stays where it is.

## Who goes first

GitHub gives a free Mac to whichever job waits, without a rank. So runs hold back before they queue
(`scripts/ci-release-first.py`), in this order:

1. a release run (a tag `v…`)
2. `main`
3. pull requests and hand runs on a branch
4. the nightly run, hand runs on `main` and the SDK update

- A run waits while one that ranks before it waits or runs and its test shards are not all on a Mac yet:
  in "Pick a runner" and again after its build, **60 minutes at most in all**. Then it queues anyway.
- Nothing is cancelled or moved: a job already on a Mac, or queued for one, keeps its place.
- The weekly run, forks and named tests on GitHub's Mac never wait and hold no one.
- If GitHub's API does not answer, the run goes on.

## Runs that merge

A run gives way to a later one that holds the same commits and more (`scripts/ci-superseded.py`):

- **A push to a branch** cancels the branch's older run.
- **A push to `main`** keeps a run in progress; GitHub keeps only the newest waiting one. "Pick a runner"
  also waits until the run is a minute old and cancels it if a later push came. "Build" looks once more
  when it gets its Mac. A run whose build is done is kept.
- **A closed or merged pull request** ends its run at the next job.

## Test shards

"Build" runs `scripts/build.sh build-for-testing` once: the app and every test bundle. The jobs
"Tests (n/4)" test those products without building, each against its own test homeserver. Shard 1 also
runs the unit tests and the sign-in test.

`scripts/ui-shards.py` takes every UI test the products hold, gives each its time from
`scripts/ui-test-times.json` (a new test counts as the median) and deals them out, longest first, to the shard
with the least time. It fails unless the shards together hold every test exactly once. When the split
drifts, refresh the times from the `ui.log` of a few green runs: `scripts/ui-shards.py --refresh <ui.log> …`.

- **The products travel two ways:** over the disk to a shard on the same Mac, as the one-day artifact
  `products` to any other.
- **Every test has a time limit,** 8 minutes, 15 on GitHub's Mac. A test that hangs is red with its name
  and the others run on. A shard stopped at its own limit names the tests it never ran
  (`scripts/tests-not-run.py`).
- **A test run that ran no test is red** (`scripts/tests-ran.py`), and so is one where a named test
  matched nothing. `ALLOW_NO_TESTS=1` says that a run is empty on purpose.
- **Products of a failed build are never tested:** a failed `build-for-testing` leaves
  `build/products-incomplete`, and testing without building then refuses to run.
- **A golden simulator.** Each test step starts on a clone of "<DEVICE_NAME> (golden)": erased, booted once,
  the test photos in its library, shut down. `build.sh` builds it the first time and again on a new
  runtime, recipe or test photo.
- **One build at a time on a Mac** (`scripts/mac-runner/one-build.sh`): two share Xcode's build service, and
  one hangs. Shards do not build. The TestFlight job holds the lock while it archives and signs, not
  while it uploads.

**Crash reports.** `scripts/crash-reports.sh` keeps every crash report written since the job started in the
logs artifact (`crashes`), red or green, and a crash of the app is a warning on the run's page.

### How many jobs at once

Two instances on the MacBook Pro and one on the Mac Studio, each Mac with one simulator for CI. So two shards
run side by side, and the MacBook Pro's free instance builds the next run meanwhile. Each
instance has its own ports and its own simulator, `iPhone 17 Pro (CI n)`. `setup.sh` knows each Mac's numbers
as its defaults.

### Simulator slots

A booted simulator takes up to 10 GB of memory, so each Mac has a fixed number of **simulator slots**, and
nobody boots a simulator without one: whoever finds none free waits
(`scripts/mac-runner/simulator-slot.sh`).

- **The MacBook Pro:** 1 slot, for CI. Local runs there take none.
- **The Mac Studio:** 3 slots in `/Users/Shared/ios-simulator-slots`. Slot 1 is CI's, 2 and 3 are the
  local sessions'; neither takes the other's. `simulator-slot.sh status` shows who holds which.

**CI** takes its slot in the runner's hooks, which `setup.sh` installs on the Mac: before a job whose id is in
`SLOT_JOBS` (`test`, `perf`, `test-helper`) the hook waits for a slot; after it, it shuts the simulator down
and gives the slot back. Every other job runs beside it. A change to the hooks or to `SLOT_JOBS` reaches a Mac
only when `setup.sh` runs there again. The wait shows under "Set up runner" and counts against the job's
`timeout-minutes`, so the test jobs have room for it and their steps carry limits of their own.

**Local sessions** take theirs in `scripts/build.sh` (`test`, `ui`, `integration`), `scripts/perf.sh` and
`scripts/store-screenshots.sh`, and give it back when the script ends, also after Ctrl-C. Never boot one with
`xcrun simctl boot` by hand. Builds take no slot.

**One simulator per session slot** (`scripts/simulator.sh`): a run in slot 2 uses "iPhone 17 Pro (slot 2)",
one in slot 3 "iPhone 17 Pro (slot 3)", so no run resets or shuts down another's. `DEVICE=<udid>` or
`DEVICE_NAME` still win. `build.sh test` and `ui` reset the keychain and the app's settings, and only on a
slot's simulator; on a Mac without slots name one: `DEVICE_NAME="iPhone 17 Pro (slot 1)"`.
`UNIT_ONLY=Class[/test]` runs a part of the unit tests, `UI_ONLY` a part of the UI tests.

A slot whose holder is gone is free again: the next taker shuts down the simulator it left.

**One memory block for the simulators of two users.** All simulators on a Mac keep their settings' counters in
one shared memory block, which belongs to the user who boots the first one after a restart; the other
user's simulators then run slowly or not at all. Where CI and local sessions share a Mac, the
LaunchDaemon `de.iphoneblog.sim-prefs-shmem` creates the block for both at every start. Install it by hand with
`sudo scripts/mac-runner/sim-prefs-shmem.sh` (`remove` undoes it); `setup.sh` does not. If one user's UI tests
are slow after a restart and the other's are not, look at
`/var/log/de.iphoneblog.sim-prefs-shmem.log` first: each line must say "created" or "already right".

**A quiet Mac.** Before its simulator boots, a test shard waits while the Mac's load is 300 or more, for
15 minutes at most, and then starts with a warning on the run (`scripts/mac-runner/wait-for-quiet.sh`).

### A helper Mac's unit tests

With the repository variable `HELPER_SHARDS` set to `on`, an idle helper Mac (a runner with only the label
`helper`) takes unit tests off shard 1: on every full run on our Macs, on runs of named tests and for the core
gate. Never a build, an upload, a UI test, a smoke run, the weekly run or a fork's pull request.

- **Nobody waits for it.** "Send the shards" starts `helper.yml`, a run of its own. Shard 1 runs the unit tests
  of `scripts/unit-not-on-helper.txt`, then its UI tests, then looks once whether the helper Mac had the
  others green (`scripts/mac-runner/helper-run.py`). If not, it runs them itself, and its own result counts. A red
  helper run turns nothing red.
- **The list** holds the classes whose checks are too closely timed for a slower Mac. A class that is red
  there and green on our Macs belongs in it.
- **Read rights only,** no secrets, no environment; `scripts/mac-runner/test-helper-jobs.py` checks that in every
  run. The log tells chip, memory, load and swap, never the Mac or its owner.

## TestFlight

On `main` the beta's upload starts as soon as "Build" is green and does not wait for the tests. A red test
shows on that run and **holds back the next upload**: when the last finished `main` build was red
(`scripts/ci-last-main-tests.sh`), this run's upload waits for its own tests. So a fix still reaches
TestFlight once its tests pass. The nightly run uploads nothing and holds nothing back.

**Where it runs.** With the repository variable `TESTFLIGHT_ON_MAC` = `on`, on the MacBook Pro while one of its
instances is free at that moment, else on GitHub's Mac; any other value: always GitHub's Mac. "Where the
upload goes" decides right before it. The Mac Studio never uploads. The live app's upload always runs on
GitHub's Mac.

The Apple key and certificate are in the environment `apple`, which only `main` and tags `v*` may use. On our Mac
fastlane needs Homebrew's Ruby, which `setup.sh` installs, and gets 30 seconds instead of 3 for its first read
of the Xcode settings (`.github/actions/testflight`).

### Signing

codesign needs the whole chain of the Apple Distribution certificate. macOS ships no Apple intermediates, so
`setup.sh` installs WWDR G3 to G6, pinned by SHA-256. Without them codesign stops with
`errSecInternalComponent`. To prove signing on a Mac without an upload:

```bash
gh workflow run signing-check.yml -R Philipp-solutions-de/iphoneblog-matrix-ios -f runner=mbp
```

## GitHub's Mac

The hosted image `xcode-27` runs the weekly full run, forks, every fallback, the performance run, named tests
with `where=hosted` and the live upload. Its capacity for this repository varies and is not published. **A job
that gets no Mac within about 15 minutes is cancelled** ("The job was not acquired by Runner of type
hosted"): nothing was tested, nothing is broken, and it runs again (Dropped jobs, below).

- **At most two of our jobs there at once:** a full run sends two shards at a time; the performance run and
  named tests wait for room, and for a release run (`scripts/ci-hosted-mac.py`). A measurement without room in
  90 minutes is skipped, named tests without room in an hour are red with nothing tested.
- **The weekly run has ten shards,** because a UI test takes about six times as long there. Its
  issue tells "not tested" (no Mac, or a simulator that never launched the app) from a red test, and it opens
  no issue per test: closely timed ones turn red there for its speed alone.

## Dropped jobs

A Mac that goes away in the middle of a job leaves a red run without a red test. `requeue.yml` looks at every
red run of "Build", "Performance" and "Nightly iPad tests" once it has ended (`scripts/ci-requeue.py`). If each
failed job says "received a shutdown signal", "lost communication with the server" or "was not acquired by
Runner", it runs those jobs again from the beginning.

- Dropped by the Mac Studio: as often as it takes, from the fourth attempt on at the MacBook Pro. Dropped by
  any other: twice at most.
- Never a run that also failed on its own, one a later run has overtaken, or a job cancelled by hand.
- A helper Mac's run is not repeated: shard 1 runs those tests itself.

## Priority

`setup.sh --priority` sets it per Mac. The default, `normal` on both, lowers nothing: lowered, UI tests ran into
their timeouts.

| `--priority` | What |
|---|---|
| `normal` | the priority of any program |
| `nice` | nice 20 and low-priority I/O: everything else on the Mac goes first |
| `background` | also the background QoS class, efficiency cores only: too slow for a test shard |

Every process the runner service starts inherits it. With `nice` or `background`
`scripts/mac-runner/lower-priority.sh` also lowers, every 5 seconds, what launchd and XPC start for the user
`ci` outside the job's process tree (simulators, build services). Each job ends with a list of its
processes and their priority, and each test shard shuts down its own simulator
(`scripts/mac-runner/shutdown-simulator.sh`). To change a Mac's priority, run `setup.sh` there with the
other value.

## Isolation

`scripts/mac-runner/setup.sh` builds all of this; each part closes one way in.

| Part | What it does |
|---|---|
| the user `ci`: standard, hidden, own group, no password, no login, no keychain secrets | the runner never runs as a person |
| every other home folder `chmod 700` | a job reads nobody's files |
| the pf anchor `com.apple/ci-runner`, reloaded every five minutes | `ci` reaches loopback and the internet, no private network |
| forks are never sent to a Mac (Which runner, above) | no strangers' code |
| repository setting: approval required for **all** outside contributors | no fork can name the Mac in a workflow of its own |

**The routing alone does not stop a hostile fork.** A pull request runs the workflow file of its own merge
commit, so a fork can rewrite `runs-on`. What stops it is the approval. **Read the diff of `.github/` before
you press "Approve and run".** Check the setting (Settings → Actions → General):

```bash
gh api repos/Philipp-solutions-de/iphoneblog-matrix-ios/actions/permissions/fork-pr-contributor-approval
```

`mac-runner-check.yml` proves the wall from inside a job on each Mac that is online, weekly and on every pull
request that changes `scripts/mac-runner/`. By hand: `sudo -u ci -H scripts/mac-runner/check-isolation.sh`.
Branches of this repository are trusted: whoever can push here can already change the app.

An external disk mounted with "Ignore ownership on this volume" is open to every user; `setup.sh` names each
and the command that closes it.

## Setup

Once per Mac, as its admin user, in a checkout of this repository:

```bash
scripts/mac-runner/setup.sh                    # the Mac Studio
scripts/mac-runner/setup.sh --machine mbp      # the MacBook Pro
```

`--machine` is the runner label and the instances' names, `--count` the number of instances, `--slots` how
many of them may boot a simulator at once, `--priority` as above. Each Mac's decided values are the
defaults. It takes a registration token with your `gh` login, asks for the Mac's password once and creates
the user, the wall and the LaunchDaemons. Run it while no job runs. A second run changes nothing, so it is
also the repair.

| LaunchDaemon | Runs | What |
|---|---|---|
| `de.iphoneblog.ci-runner` (and `-2` on the MacBook Pro) | as `ci` | the runner instances, in `/Users/ci/actions-runner` (and `-2`); logs in `/Users/ci/Library/Logs/` |
| `de.iphoneblog.ci-runner.pf` | at boot, every 5 minutes | loads the network wall if it is missing |
| `de.iphoneblog.ci-runner.xcode` | at boot, daily, after an Xcode update | makes Xcode ready and holds the runners back until it is (Xcode, below) |
| `de.iphoneblog.ci-runner.power` and `.awake` | a Mac with a battery only | start and stop the runners (On a laptop, below); no system sleep on power |
| `de.iphoneblog.ci-runner.studio` | the Mac Studio only | lets the runners work only while nobody uses the Mac (below) |

Then the status token for "Pick a runner" (Which runner, above): a fine-grained token, only this repository,
Administration: Read-only, one year. Store it without printing it:

```bash
gh secret set MAC_RUNNER_STATUS_TOKEN -R Philipp-solutions-de/iphoneblog-matrix-ios
```

A Mac without a `gh` login is registered from another one: a registration token
(`gh api -X POST repos/…/actions/runners/registration-token`) in a file copied there, then
`sudo scripts/mac-runner/setup.sh --as-root <file> --machine <label>`, and the file deleted. When instances
go, a removal token belongs in `<file>.remove`.

## On a laptop

A Mac with a battery takes jobs only on power (`scripts/mac-runner/power-switch.sh`, every 30 seconds).

- **On power,** with Xcode ready, every runner starts and the Mac stays awake.
- **On battery** an instance without a job stops at once. One with a job finishes it, and the jobs already
  queued for this Mac, and stops then.
- **A CPU gate** on the Mac (`/Users/Shared/cpu-gate/state`) can close it for other reasons. It then stops every
  runner at once, in the middle of a job too; jobs queued for the Mac wait until it opens.
- **Hold:** while `/Users/Shared/ci-runner-hold` exists, it acts as on battery. Any user may create and delete
  that file. `pgrep -f Runner.Worker` printing nothing means that no job runs.

Log: `/var/log/ci-runner-power.log`.

## A Mac in use

The Mac Studio works for CI only while nobody uses it (`scripts/mac-runner/studio-switch.sh`, which looks
every second). In use means: input at keyboard or mouse in the last 10 minutes, a game open now or in the
last 10 minutes, or no clear answer to either.

- **Somebody comes:** every instance stops at once, and its job fails with "The runner has received a shutdown
  signal". Ten seconds later what is left of `ci` is killed. GitHub sees the runner offline, new work goes to
  the MacBook Pro, and the job runs again (Dropped jobs, above).
- **Nobody there for 10 minutes:** every instance runs again, once Xcode is ready.

**What it reads about the person:** the seconds since the last input and which kinds of app run. Neither is
logged, kept or sent; its log `/var/log/ci-runner-studio.log` says "busy" and "free".

`studio-switch.sh check` prints "busy" or "free" and changes nothing. To install it on a Mac that already has
a runner, from a reviewed commit on `main`:

```bash
f=$(mktemp) && curl -fsSL https://raw.githubusercontent.com/Philipp-solutions-de/iphoneblog-matrix-ios/<commit>/scripts/mac-runner/studio-switch.sh -o "$f" && sudo sh "$f" install
```

Back to how it was before:

```bash
sudo sh "/Library/Application Support/ci-runner/studio-switch.sh" undo
```

macOS Game Mode is only read, never switched, and must be on its automatic policy: forced on, the Mac never
runs CI. The fix is
`/Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl game-mode set auto`.

## Xcode

The workflow wants the major version `XCODE_MAJOR`. GitHub's image takes its newest one, betas included, our
Macs `/Applications/Xcode.app`. A job on a Mac with another major version, or without the simulator runtime for
its SDK, is red at "Xcode". A new major version means changing `XCODE_MAJOR` in the same pull request.

**A test shard needs exactly the build's Xcode,** because it may run another Mac's products: one that differs
ends the shard before any test ("Another Xcode than the build", `scripts/ci-xcode.sh`). That can happen in the
hours after an update; rerun the failed jobs then.

- **The Mac Studio** updates Xcode through the App Store.
- **The MacBook Pro gets a copy** of its Xcode and iOS runtime, every hour, from the LaunchAgent
  `de.iphoneblog.xcode-sync` on the Mac Studio (`scripts/mac-runner/copy-xcode.sh mbp`, log
  `~/Library/Logs/xcode-sync.log`). It copies only between jobs. Install or update it with
  `scripts/mac-runner/xcode-sync.sh mbp`, remove it with `--remove`.
- **After an update** `de.iphoneblog.ci-runner.xcode` accepts the licence, runs the first launch and downloads
  the iOS runtime for the new SDK, about an hour. Until then it keeps the runners stopped, so the Mac shows
  offline and no job fails there. Log: `/var/log/ci-runner-xcode.log`. To run it now:
  `sudo launchctl kickstart -k system/de.iphoneblog.ci-runner.xcode`.
- **The runner** updates itself.

## Running it

- **State:** `gh api repos/Philipp-solutions-de/iphoneblog-matrix-ios/actions/runners --jq '.runners[] | {name,status,busy}'`
- **Everything to GitHub for a while:** `gh variable set MAC_RUNNER -b off -R Philipp-solutions-de/iphoneblog-matrix-ios`;
  `gh variable delete MAC_RUNNER …` brings the Macs back.
- **One Mac out for longer:** `MACS_PAUSED` (Which runner, above). **The MacBook Pro for a moment:** the hold file
  (On a laptop, above).
- **Restart a runner:** `sudo launchctl kickstart -k system/de.iphoneblog.ci-runner` (`-2` for the second)
- **Ports:** each instance's `.env` has its own; `TEST_HOMESERVER_PORT` and `FIXTURE_PORT` default to 8008 and
  8793 everywhere else.
- **Swift packages:** a folder per instance on our Macs (`SPM_DIR`), a cache per workspace folder on GitHub,
  because the packages record absolute paths.
- **Disk:** a job needs about 40 GB free.

## Simulators

**The simulator is an iPhone 17 Pro, chosen by name,** because a runtime's default devices need not hold one.
`scripts/build.sh` creates it when the Mac has none (`DEVICE_TYPE` picks another).

**When photo or web view tests fail on one Mac only,** give its instances new simulators
(`scripts/mac-runner/reset-simulators.sh <instances>`; `setup.sh` does it after every change to them). It also
deletes the golden ones, which the next test step builds again. It refuses while a job runs:

```bash
touch /Users/Shared/ci-runner-hold        # a laptop: no new job; wait for the running one
sudo scripts/mac-runner/reset-simulators.sh 2
rm /Users/Shared/ci-runner-hold
```

A fault in the golden simulator itself comes back with every clone. Raise the recipe number in
`scripts/build.sh` then, and every Mac builds a new one. `photo_library_settled` there makes sure that its
photo library is at rest before it is used.

## Removal

```bash
scripts/mac-runner/remove.sh                    # the Mac Studio
scripts/mac-runner/remove.sh --machine mbp      # the MacBook Pro
```

unregisters that Mac's runners, stops and deletes the LaunchDaemons and the network wall, and ends whatever
still runs as `ci`. CI carries on at once on GitHub's runner. `--delete-user` also deletes the user `ci` and
its home. The home folders stay closed; the script prints the modes they had. The Xcode sync is separate:
`scripts/mac-runner/xcode-sync.sh --remove` on the Mac Studio.
