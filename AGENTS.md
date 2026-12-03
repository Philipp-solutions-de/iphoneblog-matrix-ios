# AGENTS.md — rules for agents working on iphoneblog-matrix-ios

## Worktrees and disk space

Every build writes `build/DerivedData` into the worktree: 1.5–2.5 GB each. The Mac Studio's disk ran full
with 16 of them (33 GB) left behind (2026-12-02). So:

1. **Clean up when the work is done.** As soon as your PR is merged or closed, or you stop the work:
   `git -C ~/localprojects/iphoneblog-matrix-ios worktree remove ~/worktrees/iphoneblog-matrix-ios-<topic>`
   After a merged or closed PR also delete the branch: `git -C ~/localprojects/iphoneblog-matrix-ios branch -D <topic>`.
   Without a PR keep the branch, so no work is lost. If the worktree must stay (open PR,
   waiting for review), delete at least its build folder: `rm -rf build/DerivedData`. The next
   `scripts/build.sh` rebuilds it.
2. **Clean up before you add one.** Before `git worktree add`, run `git worktree list` and remove the
   worktrees whose PR is merged and that have no uncommitted changes (rule 1). PRs are squash-merged, so
   check `gh pr list --state merged --head <branch>`, not `git branch --merged`.
   Never remove a worktree with uncommitted changes or an open PR: it belongs to another session.

Keep one `build/DerivedData` per worktree. Do not point several worktrees at one shared DerivedData folder:
Xcode locks its build database, so parallel builds would block or fail.
