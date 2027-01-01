# Releasing: two apps from one repository

One repository, one branch `main`, two apps (Thorsten, 2026-12-02). The code is the same; a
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
2. **Every merge to `main`** uploads the beta app to TestFlight (build.yml, "TestFlight (beta
   app)"). Testers get it automatically.
3. **A release is a tag.** When the beta app on TestFlight is good, tag that commit of `main`:

   ```bash
   git tag v1.0.0 <commit> && git push origin v1.0.0
   ```

   build.yml builds and tests the tag, and only when every test is green builds the **live** app
   and uploads it to its TestFlight ("TestFlight (live app, release v1.0.0)"). The tag must be
   `v` plus `APP_VERSION` from `brand.env`; `scripts/release-version.sh` stops the run otherwise.
   The live upload runs on GitHub's Mac image, whose capacity varies: if the job gets no runner
   within 15 minutes, GitHub cancels it ("not acquired"); nothing is broken, start the job again
   ("Re-run failed jobs").

   **A release candidate** is the same with `-rc<n>`: `v1.0.0-rc1`, `v1.0.0-rc2`, … Its live
   build carries the version it is a candidate for (1.0.0; Apple takes no "-rc"), so the
   candidate that passes the check is the build you submit, and a failed one costs only the next
   number. The tag `v1.0.0` is then optional: set it on the commit of the submitted candidate
   to mark the release, knowing that it uploads one more live build of that commit.
4. **Check the live build** in TestFlight on a phone, against live. Before that, run the update
   test from the store version on the candidate's commit (`scripts/update-test.sh`, ios#638): a
   member on the store version must stay signed in and keep their read state and drafts.
   Then sign in by hand once on the candidate, through the browser. `BrowserSignInUITests`
   covers the app's part of that way in, but against a stand-in for the account service
   (ui-tests.md, "The browser sign-in"); the real service and the blog's sign-in page are only
   checked by hand (ios#653).
5. **Submit that build** in App Store Connect: the version's build is the one from step 3, with
   "Manually release this version". The checklist for the first submission is
   [app-store.md](app-store.md).
6. **Right after the release, raise `APP_VERSION`** on `main` in a pull request (1.0.0 → 1.0.1 or
   1.1.0), so the beta app carries the next version.

**Version and build number.** `APP_VERSION` is what people see (`CFBundleShortVersionString`);
the tag sets it for the live app, `brand.env` for the beta app. The build number is build.yml's
run number, which `main` and tags share, so it only grows, as Apple requires.

## The core gate

**Built, and off** (ios#638, ios#643). A release run may upload the live app once a short gate is
green, while the full suite still runs. The repository variable `RELEASE_GATE` decides:

| `RELEASE_GATE` | The upload to TestFlight waits for | The full suite |
|---|---|---|
| not set, or anything but `core` (now) | the full suite, as in step 3 | before the upload; there is no gate |
| `core` | the core gate | starts when the gate has ended, green or not, and runs to its end |

The gate (`.github/workflows/core-gate.yml`) runs all unit tests, the sign-in itself and the 53 core
paths: 52 on an iPhone (`scripts/core-paths.txt`) and one on an iPad (`scripts/core-paths-ipad.txt`).
The same rules as in the full suite say when it is red. **It takes no test away**: the full suite
runs all of them again, and with them the sign-in cases with a slow or broken server.

- **Before the submission the full suite must have ended.** With `core`, the upload waits only for the
  core paths, and the full suite starts right after them, in the same run. Cancelled or unfinished does
  not count as ended. Look at every red test in it before you submit the build (step 5); it stops the
  submission only for a serious fault in the app (AGENTS.md, "Which UI tests can stop a release").
- One part on one Mac, or two parts while two Macs have their simulator slot free
  (`pick-runner.sh gate`). An idle helper Mac takes most unit tests. Only on our own Macs: with none
  online the full suite decides, whatever the variable says.
- Runs that come later wait as for every release run (mac-runner.md, "Who goes first"), through the
  gate too. What already runs on the Mac is not interrupted.
- The variable is read once, at the start of the run (`scripts/ci-core-gate.py`), so changing it never
  touches a run that has started.
- If the Mac Studio drops its part because somebody uses it, that part runs again only after the full
  suite; the upload then comes as late as it does without a gate.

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
