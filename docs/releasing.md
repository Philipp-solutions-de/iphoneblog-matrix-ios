# Releasing: two apps from one repository

One repository, one branch `main`, two apps. The code is the same; a
profile picks what makes an app the beta or the live one.

| | Beta app | Live app |
|---|---|---|
| Profile | `brand/beta.env` | `brand/live.env` |
| Name under the icon | iPhoneBlog β | iPhoneBlog |
| Name in TestFlight and App Store Connect | iPhoneBlog Beta | iPhoneBlog |
| Icon | the logo over a coral **BETA** band (`AppIconBeta`) | the logo (`AppIcon`) |
| Bundle id | `de.iphoneblog.matrix.preview` | `de.iphoneblog.app` |
| Built by | every merge to `main`; local builds and pull requests | a tag `v<APP_VERSION>` only |
| Goes to | TestFlight, never the App Store | TestFlight, then the App Store |
| Blog tab | beta.iphoneblog.de | www.iphoneblog.de |
| Chat | the test chat, chat.beta.iphoneblog.de (see "Servers") | chat.iphoneblog.de |

Both can be installed side by side on one phone. The beta app keeps the TestFlight preview's
bundle id, because a bundle id cannot be renamed and the testers already have it.

## Choosing the app

`IPHONEBLOG_APP` names the profile, `beta` when unset:

```bash
scripts/configure.sh                      # the beta app
IPHONEBLOG_APP=live scripts/configure.sh  # the live app
```

`scripts/configure.sh` reads `brand.env` (what both share: `APP_VERSION`, the colours), then the
profile, and writes `App/Generated/Brand.swift`, `App/Generated/brand.env` (the merged values, which
`scripts/build.sh` and the other scripts read) and the Xcode project. Run it again after switching.
`Brand.app` tells the code which app it is in; code only one app may contain sits in `#if BETA_APP`
or `#if LIVE_APP` (a compile condition of the app and the share extension). fastlane reads the same
variable; the workflows run by hand (Apple setup, signing check, TestFlight status and testers) ask
which app, and the App Store listing is always the live app's.

## The flow

```
pull request ──▶ main ──●──────●──────●──────▶   every merge: beta app → TestFlight
                                       │
                                  tag v1.0.0     live app → TestFlight → check → submit
```

1. **Work happens in pull requests** against `main`; CI builds and tests each one. `main` stays
   releasable: a feature that is not ready stays off behind a switch, not on a branch.
2. **Every merge to `main`** uploads the beta app to TestFlight, where testers get it automatically
   (mac-runner.md, "TestFlight").
3. **The content is fixed,** then the release candidate is tagged ("The freeze", below). A candidate
   is a commit of `main` that is good as a beta:

   ```bash
   git tag v1.0.0-rc1 <commit> && git push origin v1.0.0-rc1
   ```

   The tag is `v` plus `APP_VERSION` from `brand.env`, with `-rc<n>` for a candidate;
   otherwise the upload stops, hours later. Check it before you push the tag:
   `scripts/release-version.sh v1.0.0-rc1`. build.yml builds the tag, runs the full suite
   and, **once the core gate is green** ("The core gate", below), uploads the **live** app to its TestFlight. The candidate's build
   carries the version it is a candidate for (1.0.0; Apple takes no "-rc"), so the one that passes
   the checks is the build you submit, and a failed one costs only the next number.

   The upload runs on GitHub's Mac. If it gets none within 15 minutes, GitHub cancels the job ("not
   acquired"); nothing is broken, and it runs again by itself (mac-runner.md, "Dropped jobs").
4. **Check the live build:**
   - on a phone, from TestFlight, against live,
   - the update from the store version, on the candidate's commit (`scripts/update-test.sh`): a member must
     stay signed in and keep their read state and drafts,
   - one sign-in by hand in the browser. `BrowserSignInUITests` covers only the app's part of it
     (ui-tests.md, "The browser sign-in").
5. **Submit that build** in App Store Connect, with "Manually release this version". **The full run of its
   tag must have ended**: every job "Tests (…)" in the tag's run. One that was cancelled or broke off has not
   ended. Every red test in it is looked at; it stops the submission only for a serious fault in the app
   ("A red test on a candidate", below). When only tests changed, an earlier run may stand for a part of it
   ("After a change to tests only", below). The checklist for the first submission
   is [app-store.md](app-store.md).
6. **Right after the release, raise `APP_VERSION`** on `main` in a pull request (1.0.0 → 1.0.1 or
   1.1.0), so the beta app carries the next version. The tag `v1.0.0` itself is optional: on the commit of the
   submitted candidate it marks the release, and uploads one more live build.

**Version and build number.** `APP_VERSION` is what people see (`CFBundleShortVersionString`);
the tag sets it for the live app, `brand.env` for the beta app. The build number is build.yml's
run number, which `main` and tags share, so it only grows, as Apple requires.

## The freeze

**From the first candidate on, a version's content is fixed.** Only a fix for a serious fault still goes in:
a lost message or draft, something shown as read that was not seen, someone signed out, a crash,
something shown to the wrong person (AGENTS.md, "Which findings become work", case 2).

- **Before the tag** everything meant for the version is merged. What is not waits for the next version;
  a candidate does not wait for it. The last nightly run shows whether the full suite was green on
  `main`: what is red there is best settled before the tag.
- **After the tag** all other work goes to `main` as usual and into the next version.
- **The next candidate** holds the last one plus the fix, nothing else. Once `main` has moved on, it comes from a
  release branch ("A fix for the live app", below).

### A red test on a candidate

Every red test is looked at (ui-tests.md, "When a test is red"): was it the Mac, the test or the app?

| | The submission to Apple | Next |
|---|---|---|
| **The app, a serious fault** (the list above) | stopped | fix it, next candidate |
| **The app, anything else** | goes on | the fix goes to `main` and into the next version |
| **The test** | goes on | repair or delete it on `main` |

**The upload is stricter, because a machine decides it:** a red core path stops it whatever the cause, and while
the core gate is off so does every other red test. Then repair the test or the app and tag the next
candidate.

### After a change to tests only

When a tag differs from an earlier full run **only in Swift files under `Tests/`**, a part of the UI tests runs
again and the earlier run stands for the rest (`scripts/ci-tests-only.py`, in "Send the shards"). This happens by
itself.

- **What runs:** every class in a changed file, the classes that use something from it, the core paths, the tests
  the earlier run skipped, and all unit tests and the sign-in test.
- **Which earlier run counts:** a full run of a release tag or of `main`, at most 7 days old, built with exactly
  the same Xcode. Every UI test that does not run again was green there at the first or second try;
  the run itself may be red because of a test that changed since.
- **In doubt everything runs:** any other changed file, more than 5 further classes that use what changed, or no
  clear answer. So it does on GitHub's Mac.

With `RELEASE_GATE=core` (below) the gate still runs whole and first; this part then takes the place of the full
suite behind it, core paths included.

The run's summary names the earlier run and the reason, or why everything runs.

## The core gate

**On since 2 January 2027** (#638, #643). With it the live app is uploaded once a short gate is green, and the full suite
runs behind the upload instead of before it. The repository variable `RELEASE_GATE` decides:

| `RELEASE_GATE` | The upload to TestFlight waits for | The full suite |
|---|---|---|
| not set, or anything but `core` | the full suite | before the upload; there is no gate |
| `core` (now) | the core gate | starts when the gate has ended, green or not, and runs to its end |

**With `core` the upload waits only for the gate with its 53 core tests. The full run starts right after the gate and must have
ended before the submission to Apple.** Every red test in it is looked at; it stops the submission only for a
serious fault in the app (step 5). Nothing enforces that: look at the tag's run before you submit.

The gate (`.github/workflows/core-gate.yml`) runs the unit tests, the sign-in and the core paths: 52 on an
iPhone (`scripts/core-paths.txt`), one on an iPad (`scripts/core-paths-ipad.txt`). It is red by the same rules as
the full suite, and takes no test away from it: the full suite runs all of them again, and the sign-in cases
with a slow or broken server only there.

- It runs in one part, or in two while two Macs have their simulator slot free, and only on our own Macs. With none
  online the full suite decides, whatever the variable says.
- The variable is read once, at the start of the run (`scripts/ci-core-gate.py`): a change never touches a run
  that has started.
- **The way back:** delete the variable (`gh variable delete RELEASE_GATE`). From the next tag on, the upload
  waits for the full suite again.
- If a Mac drops its part, that part runs again only after the full suite. The upload then comes as late
  as without a gate.

The gate alone, by hand on a branch, without an upload:

```bash
gh workflow run build.yml --ref <branch> -f tests=core
```

## A fix for the live app

Usually on `main`: fix, merge, raise `APP_VERSION` to the next patch, tag. When `main` already holds
work that must not ship yet, branch from the release tag instead:

```bash
git switch -c release/1.0 v1.0.0
# fix, commit, set APP_VERSION="1.0.1", push the branch, tag v1.0.1 on it
```

The tag builds the live app as usual. Then bring the fix to `main` in a pull request. The beta app
is built from `main` only.

## Servers

The live app talks to the live chat (chat.iphoneblog.de, auth.iphoneblog.de, server name
`iphoneblog.de`). The beta app talks to the **test chat** (infra docs/matrix.md, "The test chat"):
its own Synapse, MAS, Sygnal and bot on chat.beta.iphoneblog.de and auth.chat.beta.iphoneblog.de,
server name `chat.beta.iphoneblog.de`, signing in against beta.iphoneblog.de. `brand/beta.env`
names it.

- Sygnal: the test chat's Sygnal carries the beta app's app id
  `de.iphoneblog.matrix.preview.ios.prod`.
- `applinks`: chat.beta.iphoneblog.de names the beta app; chat.iphoneblog.de and the link domain
  ipho.fi the live app. Both apps claim ipho.fi, but only the live app reads its links
  (`CHAT_LINK_URL` in `brand/live.env`); ipho.fi leads to the live chat.
- MAS: the test chat's MAS knows the app under the same static client id as the live one
  (`OAUTH_CLIENT_ID`), with the redirect `de.iphoneblog.beta.chat:/oauth/callback`.
- The test chat has no search and no play progress; those calls answer 404 there.

**The live app talks to the live backend for good, so the backend stays compatible with the app
versions people still have.** An app version stays installed for months; an API change on the
server must not break the version before it.

## Setup this needs once

- **App Store Connect:** rename the preview's app record (App Information → Name) to
  "iPhoneBlog Beta". The bundle id and SKU stay.
- **GitHub:** the environment `apple` admits tags `v*` as well as `main` (Settings →
  Environments → apple → Deployment branches and tags → add a tag rule `v*`). Without it the
  release job cannot read the key.
