#!/usr/bin/env bash
# Tests for helper.sh, with every fact about the Mac given in the environment, so they run on
# Linux and change nothing: only --dry-run and status. Runs in the job "Pick a runner" beside
# test-pick-runner.sh, and by hand: scripts/mac-runner/test-helper.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
fails=0
ref=0123456789abcdef0123456789abcdef01234567
# A Mac that has everything, not set up yet.
good=(CI_HELFER_TEST_ARCH=arm64 CI_HELFER_TEST_MACOS=26.6 CI_HELFER_TEST_RAM_GB=32
      CI_HELFER_TEST_XCODE=27.3 CI_HELFER_TEST_FREE_GB=60 CI_HELFER_TEST_RUNTIME=no
      CI_HELFER_TEST_ADMIN=yes CI_HELFER_TEST_REGISTERED=no CI_HELFER_TEST_INSTALLED=no
      CI_HELFER_TEST_CI_USER=none
      CI_HELFER_REF=$ref)

# expect <exit code> <text the output must hold, or !text it must not> <description> -- <args> [-- <env>]
expect() {
    local code="$1" want="$2" what="$3"; shift 4
    local args=() env=() out got
    while (( $# )) && [[ "$1" != -- ]]; do args+=("$1"); shift; done
    (( $# )) && shift
    env=("$@")
    got=0
    out="$(env -i PATH="$PATH" "${good[@]}" ${env[@]+"${env[@]}"} "${TEST_SH:-sh}" "$here/helper.sh" ${args[@]+"${args[@]}"} 2>&1 </dev/null)" || got=$?
    local ok=yes
    [[ "$got" == "$code" ]] || ok=no
    if [[ "$want" == !* ]]; then grep -qF -- "${want#!}" <<<"$out" && ok=no
    else grep -qF -- "$want" <<<"$out" || ok=no; fi
    if [[ "$ok" == yes ]]; then echo "ok    $what"
    else echo "FAIL  $what: exit $got (wanted $code), output:"; sed 's/^/      /' <<<"$out"; fails=$((fails + 1)); fi
}

expect 0 "Es wurde nichts verändert"       "a good Mac: the dry run goes through"                  -- --dry-run
expect 0 "Würde jetzt den Einmal-Code"      "the dry run asks for no code"                          -- --dry-run
expect 0 "codeload.github.com/Philipp-solutions-de/iphoneblog-matrix-ios/tar.gz/$ref" \
                                            "it fetches the fixed commit"                           -- --dry-run
expect 0 "ci-helfer remove"                 "it says how to remove it before anything happens"      -- --dry-run
expect 0 "iOS-Laufzeit fehlt noch"          "a missing runtime is said, not a stop"                 -- --dry-run
expect 0 "✓ iOS-Laufzeit ist da"            "a present runtime"                                     -- --dry-run -- CI_HELFER_TEST_RUNTIME=yes
expect 1 "Kein Apple-Chip"                  "an Intel Mac stops"                                    -- --dry-run -- CI_HELFER_TEST_ARCH=x86_64
expect 1 "braucht macOS 26.6"               "macOS 26.5 is too old"                                 -- --dry-run -- CI_HELFER_TEST_MACOS=26.5
expect 0 "✓ macOS 27.2"                     "macOS 27.2 is fine"                                    -- --dry-run -- CI_HELFER_TEST_MACOS=27.2
expect 0 "✓ macOS 26.10"                    "26.10 counts as newer than 26.6"                       -- --dry-run -- CI_HELFER_TEST_MACOS=26.10
expect 1 "8 GB Arbeitsspeicher: zu wenig"   "8 GB stops with a reason"                              -- --dry-run -- CI_HELFER_TEST_RAM_GB=8
expect 0 "spürbar voller"                   "16 GB goes, with a warning"                            -- --dry-run -- CI_HELFER_TEST_RAM_GB=16
expect 0 "!spürbar voller"                  "24 GB without the warning"                             -- --dry-run -- CI_HELFER_TEST_RAM_GB=24
expect 1 "Xcode fehlt. Bitte Xcode 27.3 aus dem App Store" \
                                            "no Xcode: it names the way"                            -- --dry-run -- CI_HELFER_TEST_XCODE=none
expect 1 "gebraucht wird genau Xcode 27.3"  "another 27.x stops"                                    -- --dry-run -- CI_HELFER_TEST_XCODE=27.2
expect 1 "Nur 45 GB frei, gebraucht werden etwa 49 GB" \
                                            "space counts the runtime still to come"                -- --dry-run -- CI_HELFER_TEST_FREE_GB=45
expect 0 "✓ 45 GB frei"                     "45 GB do with the runtime in place"                    -- --dry-run -- CI_HELFER_TEST_FREE_GB=45 CI_HELFER_TEST_RUNTIME=yes
expect 1 "kein Administrator"               "a standard user stops"                                 -- --dry-run -- CI_HELFER_TEST_ADMIN=no
expect 1 "Es wurde nichts verändert"        "every stop says nothing changed"                       -- --dry-run -- CI_HELFER_TEST_ADMIN=no
expect 1 "Kein Apple-Chip"                  "all gaps at once: the chip"                            -- --dry-run -- CI_HELFER_TEST_ARCH=x86_64 CI_HELFER_TEST_XCODE=none
expect 1 "Xcode fehlt"                      "all gaps at once: Xcode"                               -- --dry-run -- CI_HELFER_TEST_ARCH=x86_64 CI_HELFER_TEST_XCODE=none
expect 1 "schon einen Benutzer „ci“"      "a foreign user ci stops it before the password"        -- --dry-run -- CI_HELFER_TEST_CI_USER=foreign
expect 0 "!schon einen Benutzer"            "our own user ci from an aborted run goes on"           -- --dry-run -- CI_HELFER_TEST_CI_USER=ours
expect 0 "chmod go-rwx"                     "it says the other users' folders get closed"           -- --dry-run
expect 0 "bleibt auch nach dem Entfernen"   "and that they stay closed after removal"               -- --dry-run
expect 1 "schon ein anderer Runner"         "one of our own Macs is never touched"                  -- --dry-run -- CI_HELFER_TEST_REGISTERED=yes
expect 0 "schon angemeldet"                 "a second run asks no code again"                       -- --dry-run -- CI_HELFER_TEST_REGISTERED=yes CI_HELFER_TEST_INSTALLED=yes
expect 0 "!Einmal-Code"                     "a second run: no code prompt"                          -- --dry-run -- CI_HELFER_TEST_REGISTERED=yes CI_HELFER_TEST_INSTALLED=yes
expect 1 "nennt keinen festen Stand"        "a real run without a commit stops"                     -- install -- CI_HELFER_REF=main
expect 1 "nennt keinen festen Stand"        "a branch name is no fixed commit"                      -- install -- CI_HELFER_REF=
expect 0 "kein Runner eingerichtet"         "status before setup"                                   -- status
expect 1 "kein Runner eingerichtet"         "pause before setup"                                    -- pause --dry-run
expect 0 "Würde /Users/Shared/ci-runner-hold anlegen" \
                                            "pause"                                                 -- pause --dry-run -- CI_HELFER_TEST_INSTALLED=yes
expect 0 "Würde /Users/Shared/ci-runner-hold löschen" \
                                            "resume"                                                -- resume --dry-run -- CI_HELFER_TEST_INSTALLED=yes
expect 0 "Entfern-Code"                     "remove"                                                -- remove --dry-run
expect 2 "Möglich: install"                 "an unknown word"                                       -- start

# What setup.sh must do for a helper Mac.
setup="$here/setup.sh"
check() { if grep -qE -- "$1" "$setup"; then echo "ok    setup.sh: $2"; else echo "FAIL  setup.sh: $2"; fails=$((fails + 1)); fi; }
check 'default_labels=\(--no-default-labels\)'           "a helper registers without the default labels"
check 'machine=helper runner_count=1 slot_count=1 priority=nice' "a helper: label helper, one instance, nice 20"
check '"\$helper" == no && -x /opt/homebrew/bin/brew'       "a helper gets no Ruby"
check '\[\[ "\$helper" == no \]\] \|\| break'                 "a helper gets no signing certificates"
check 'helper" == yes && ! -f "\$support/user-created"'   "a helper never takes over a user ci it did not create"
check 'touch "\$support/user-created"'                     "setup.sh marks the user it creates"
if grep -qF '"$delete_user" == "yes" && "$ours" == no' "$here/remove.sh" &&
    grep -qF 'ours=no' "$here/remove.sh"; then echo "ok    remove.sh: deletes only a user setup.sh created"
else echo "FAIL  remove.sh: deletes only a user setup.sh created"; fails=$((fails + 1)); fi
if [[ "$(sed -n 's/^xcode_version="\(.*\)"$/\1/p' "$here/helper.sh")" =~ ^[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then
    echo "ok    helper.sh names one Xcode version setup.sh can read"
else echo "FAIL  helper.sh: xcode_version"; fails=$((fails + 1)); fi

(( fails == 0 )) || { echo "$fails failed"; exit 1; }
echo "all passed"
