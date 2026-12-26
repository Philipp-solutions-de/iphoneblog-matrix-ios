# AGENTS.md

Rules for agents changing this repository. [README.md](README.md) explains the app; this file
says how to work on it.

## This repository is public

Everything here, issues and pull requests included, is visible to anyone. An issue or a pull
request carries no names of members or testers, no Matrix user or room IDs, no mail addresses,
no internal hostnames, no screenshots of real chats and no secrets. Describe the behaviour, not
the person who reported it. The report itself stays in the private hub repository.

## The app's concept

**What the app and the web chat are and should be is one page in the private hub repository**,
`docs/chat-konzept.md`, checked out at `~/localprojects/iphoneblog/docs/chat-konzept.md`. Read it
before you change how the app behaves or looks. If your change alters what it says, a pull request
for that page is part of the task, merged only after Thorsten's explicit yes. The rule in full is
in the hub's `AGENTS.md`.

## Simulators

A session boots an iOS simulator only through `scripts/build.sh` (`test`, `ui`, `integration`),
`scripts/perf.sh` or `scripts/store-screenshots.sh`, never with `xcrun simctl boot` by hand.
They take a simulator slot first and give it back, with the simulator shut down, when they end:
on the Mac Studio two slots for all local sessions together, one for CI, and a run that finds
none free waits ([docs/mac-runner.md](docs/mac-runner.md), "Simulator slots"). Device builds
take no slot.

## Issues and Beads

Open work is GitHub issues. The rules for all five iPhoneblog repositories are one page in the
private hub repository `Philipp-solutions-de/iphoneblog`, `docs/issues.md`, checked out at
`~/localprojects/iphoneblog/docs/issues.md`. Read it before you open, take or close an issue. The
loop in short:

1. **Find:** `~/localprojects/iphoneblog/tools/issues ready ios` (the app's issues) or without
   `ios` (all repositories); `bd ready --json` for steps left by earlier sessions.
2. **Take:** `~/localprojects/iphoneblog/tools/issues start ios#<n>`, then
   `GITHUB_TOKEN=$(gh auth token) bd github pull <n>` and `bd update <bead> --claim`.
3. **Work** in beads under it (`bd create "<step>" --parent <bead> -t task`). Something a person
   should know, or that belongs to another repository, is a new GitHub issue instead.
4. **Finish:** the pull request says `Fixes #<n>` when the merge is the proof, `Refs #<n>`
   when the change must still reach the user; once the issue is closed,
   `GITHUB_TOKEN=$(gh auth token) bd github pull <n>` closes the bead. Stopping early:
   `tools/issues stop ios#<n>` and one comment with what is left.

**Keep the issue and the boards true** (boards
[iPhoneblog](https://github.com/orgs/Philipp-solutions-de/projects/1) and
[Chat](https://github.com/orgs/Philipp-solutions-de/projects/2)): Thorsten reads them, not the
sessions. Comment when something lands, move the Status, and close only with proof that the
change works where the user sees it.

**No feature freeze.** Thorsten lifted it on 2026-12-15 and decides when one starts again; until he
says so, features and bugs go in as usual.

This repository's beads: prefix `ios`. They are kept in `refs/dolt/data` on the private hub
repository, not here, so agents' notes stay private (`.beads/config.yaml`, `sync.remote`). The
database lives in the main checkout (`~/localprojects/iphoneblog-matrix-ios/.beads/`) and every
worktree uses it. If `bd` finds no database there, run `bd bootstrap` in the main checkout. Never
`bd github sync` or `bd github push` without `--issues` (they publish every local step), and
never `bd hooks install`.
