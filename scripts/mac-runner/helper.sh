#!/bin/sh
# A team member's Mac as a low-priority CI runner, in one line (docs/mac-runner.md, "Helper Macs").
# What it prints is German: the people who run it read German. Comments stay English.
#
#   curl -fsSL https://raw.githubusercontent.com/Philipp-solutions-de/iphoneblog-matrix-ios/<commit>/scripts/mac-runner/helper.sh | CI_HELFER_REF=<commit> sh
#   ci-helfer status | pause | resume | remove        (installed by the first run)
#   ... | sh -s -- --dry-run                           checks and says what it would do, changes nothing
#
# install (the default): checks the Mac (Apple chip, macOS, memory, the exact Xcode our Macs
# build with, free space, an admin user), says in a few lines what it sets up and how to remove
# it, asks for the one-time registration code Thorsten made (read from the terminal, never shown,
# kept only in a file of mode 600 that is deleted at the end), downloads scripts/mac-runner at
# the commit CI_HELFER_REF names and runs setup.sh --helper, which asks for the Mac password once
# (sudo). Then it checks that the iOS runtime's download really began. A second run changes
# nothing that is in place and continues an aborted one; the code is asked only while the runner
# is not registered yet.
#
# pause and resume create and delete /Users/Shared/ci-runner-hold, which both switches obey
# (power-switch.sh on a laptop, studio-switch.sh on a desktop). remove runs remove.sh, with a
# remove code from Thorsten or without one.
#
# For the tests (test-helper.sh) every fact about the Mac can be given in the environment:
# CI_HELFER_TEST_ARCH, _MACOS, _RAM_GB, _XCODE ("none" for no Xcode), _FREE_GB, _RUNTIME (yes/no),
# _ADMIN (yes/no), _REGISTERED (yes/no), _INSTALLED (yes/no), _CI_USER (none, ours or foreign).
set -eu

repo="Philipp-solutions-de/iphoneblog-matrix-ios"
# Exactly the Xcode our Macs build the test products with: a shard compares only the major
# version (ci-xcode.sh), and nothing checks that products built with one 27.x run with another.
# Change it together with the Macs' Xcode (docs/mac-runner.md, "Xcode").
xcode_version="27.3"
min_macos="26.6"        # what Xcode 27.3 needs (LSMinimumSystemVersion)
min_ram_gb=16
full_ram_gb=24          # below this a test run fills the Mac noticeably (one simulator: up to 10 GB)
job_gb=40               # what setup.sh asks for: derived data, Swift packages, simulators
runtime_gb=9            # the iOS simulator runtime, when it still has to come (8.3 GB)
hold=/Users/Shared/ci-runner-hold
xlog=/var/log/ci-runner-xcode.log   # xcode-upkeep.sh
support="/Library/Application Support/ci-runner"
hooks=/usr/local/libexec/ci-runner
ref="${CI_HELFER_REF:-}"

cmd=install dry=no
for arg in "$@"; do
    case "$arg" in
    install|status|pause|resume|remove) cmd="$arg" ;;
    --dry-run|-n) dry=yes ;;
    -h|--help) sed -n '2,8p' "$0" 2>/dev/null || true; exit 0 ;;
    *) echo "Unbekannt: $arg. Möglich: install, status, pause, resume, remove, --dry-run" >&2; exit 2 ;;
    esac
done

say() { printf '%s\n' "$*"; }
fail() { printf '%s\n' "$*" >&2; exit 1; }

# The facts, each from the environment in a test.
arch()    { echo "${CI_HELFER_TEST_ARCH:-$(uname -m)}"; }
macos()   { echo "${CI_HELFER_TEST_MACOS:-$(sw_vers -productVersion)}"; }
ram_gb()  { echo "${CI_HELFER_TEST_RAM_GB:-$(( $(sysctl -n hw.memsize) / 1073741824 ))}"; }
free_gb() { echo "${CI_HELFER_TEST_FREE_GB:-$(( $(df -k /System/Volumes/Data | awk 'NR==2 {print $4}') / 1048576 ))}"; }
xcode() {
    if [ -n "${CI_HELFER_TEST_XCODE:-}" ]; then echo "$CI_HELFER_TEST_XCODE"; return; fi
    defaults read /Applications/Xcode.app/Contents/version.plist CFBundleShortVersionString 2>/dev/null || echo none
}
# The iOS simulator runtime for Xcode's SDK. Read from the files: before the licence is accepted
# xcodebuild answers nothing.
runtime() {
    if [ -n "${CI_HELFER_TEST_RUNTIME:-}" ]; then echo "$CI_HELFER_TEST_RUNTIME"; return; fi
    sdk="$(plutil -extract Version raw -o - \
        /Applications/Xcode.app/Contents/Developer/Platforms/iPhoneSimulator.platform/Developer/SDKs/iPhoneSimulator.sdk/SDKSettings.plist 2>/dev/null || true)"
    if [ -n "$sdk" ] && DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer xcrun simctl list runtimes 2>/dev/null | grep -q "^iOS $sdk "; then
        echo yes
    else
        echo no
    fi
}
admin() {
    if [ -n "${CI_HELFER_TEST_ADMIN:-}" ]; then echo "$CI_HELFER_TEST_ADMIN"; return; fi
    if id -Gn | tr ' ' '\n' | grep -qx admin; then echo yes; else echo no; fi
}
# The runner's LaunchDaemon is written only after config.sh registered it (setup.sh).
registered() {
    if [ -n "${CI_HELFER_TEST_REGISTERED:-}" ]; then echo "$CI_HELFER_TEST_REGISTERED"
    elif [ -f /Library/LaunchDaemons/de.iphoneblog.ci-runner.plist ]; then echo yes
    else echo no; fi
}
# setup.sh --helper writes the Xcode version only on a helper Mac. A runner without it is one of
# our own Macs' runners, which this script must never touch.
other_runner() { [ "$(registered)" = yes ] && [ "$(installed)" != yes ]; }
installed() {
    if [ -n "${CI_HELFER_TEST_INSTALLED:-}" ]; then echo "$CI_HELFER_TEST_INSTALLED"
    elif [ -f "$support/xcode-version" ]; then echo yes
    else echo no; fi
}
# A user "ci" on this Mac: none, ours (setup.sh left user-created when it made it) or foreign.
# setup.sh never takes over a foreign one, and remove.sh never deletes it.
ci_user() {
    if [ -n "${CI_HELFER_TEST_CI_USER:-}" ]; then echo "$CI_HELFER_TEST_CI_USER"
    elif ! dscl . -read /Users/ci UniqueID >/dev/null 2>&1; then echo none
    elif [ -f "$support/user-created" ]; then echo ours
    else echo foreign; fi
}
# a.b[.c] >= x.y?
at_least() { [ "$(printf '%s\n%s\n' "$2" "$1" | sort -t. -k1,1n -k2,2n -k3,3n | head -1)" = "$2" ]; }

# ---- status: one sentence, at any time ----
status() {
    if other_runner; then say "Hier läuft ein Runner unserer eigenen Macs, kein Helfer-Runner."; return; fi
    if [ "$(installed)" != yes ]; then say "Auf diesem Mac ist kein Runner eingerichtet."; return; fi
    if [ -e "$hold" ]; then say "Pausiert. Fortsetzen mit: ci-helfer resume"; return; fi
    have="$(xcode)"; want="$(cat "$support/xcode-version" 2>/dev/null || echo "$xcode_version")"
    if [ "$have" != "$want" ]; then
        say "Wartet: Xcode $have ist installiert, gebraucht wird genau Xcode $want."; return
    fi
    if [ ! -f "$support/xcode-ready" ]; then
        case "$(tail -3 "$xlog" 2>/dev/null || true)" in
        *"needs Xcode"*) say "Wartet: hier ist eine andere Xcode-Version als auf unseren Macs; gebraucht wird Xcode $want." ;;
        *"runtime still missing"*) say "Wartet: die iOS-Laufzeit fehlt. Bitte Xcode öffnen, Einstellungen › Komponenten, iOS laden." ;;
        *downloading*) say "Wartet auf die iOS-Laufzeit, die gerade geladen wird (etwa 8 GB)." ;;
        *) say "Wartet, bis Xcode bereit ist (Lizenz, erster Start, iOS-Laufzeit)." ;;
        esac
        return
    fi
    if pmset -g batt 2>/dev/null | grep -q InternalBattery && ! pmset -g ps | head -1 | grep -q "'AC Power'"; then
        say "Pausiert, solange der Mac am Akku läuft."; return
    fi
    if /Applications/Xcode.app/Contents/Developer/usr/bin/gamepolicyctl game-mode status 2>/dev/null | head -1 | grep -q 'is .*on'; then
        say "Pausiert, solange der Spielmodus an ist."; return
    fi
    if pgrep -u ci -f 'Runner\.Worker' >/dev/null 2>&1; then say "Bereit, führt gerade einen Testlauf aus."
    elif pgrep -u ci -f 'Runner\.Listener' >/dev/null 2>&1; then say "Bereit, wartet auf Aufträge."
    else say "Eingerichtet, der Runner läuft aber gerade nicht. Neustart des Macs hilft meist."
    fi
}

# ---- the checks before install; prints what is missing, fails on what blocks ----
check() {
    blocks=0
    a="$(arch)"; m="$(macos)"; r="$(ram_gb)"; x="$(xcode)"; f="$(free_gb)"; rt="$(runtime)"
    say "Prüfe diesen Mac ..."
    if [ "$a" = arm64 ]; then say "  ✓ Apple-Chip"; else say "  ✗ Kein Apple-Chip ($a): das geht nur mit einem Mac mit M-Chip."; blocks=1; fi
    if at_least "$m" "$min_macos"; then say "  ✓ macOS $m"; else say "  ✗ macOS $m ist zu alt: Xcode $xcode_version braucht macOS $min_macos oder neuer (Systemeinstellungen › Allgemein › Softwareupdate)."; blocks=1; fi
    if [ "$r" -lt "$min_ram_gb" ]; then
        say "  ✗ $r GB Arbeitsspeicher: zu wenig. Ein Testlauf startet einen iPhone-Simulator, der bis zu 10 GB braucht; unter $min_ram_gb GB wäre der Mac dabei kaum noch benutzbar."; blocks=1
    elif [ "$r" -lt "$full_ram_gb" ]; then
        say "  ! $r GB Arbeitsspeicher: reicht, aber während eines Testlaufs ist der Mac spürbar voller."
    else
        say "  ✓ $r GB Arbeitsspeicher"
    fi
    if [ "$x" = none ]; then
        say "  ✗ Xcode fehlt. Bitte Xcode $xcode_version aus dem App Store laden (mit deiner Apple-ID; öffnen ist nicht nötig), dann diese Zeile noch einmal ausführen."; blocks=1
    elif [ "$x" != "$xcode_version" ]; then
        say "  ✗ Xcode $x ist installiert, gebraucht wird genau Xcode $xcode_version, dieselbe wie auf unseren Macs. Ältere Fassungen: developer.apple.com/download/all (Apple-ID). Danach diese Zeile noch einmal ausführen."; blocks=1
    else
        say "  ✓ Xcode $x"
    fi
    need="$job_gb"
    if [ "$rt" = yes ]; then say "  ✓ iOS-Laufzeit ist da"; else need=$(( job_gb + runtime_gb )); say "  · iOS-Laufzeit fehlt noch, sie wird nach der Einrichtung geladen (etwa 8 GB, rund eine Stunde)."; fi
    if [ "$f" -ge "$need" ]; then say "  ✓ $f GB frei"; else say "  ✗ Nur $f GB frei, gebraucht werden etwa $need GB. Bitte erst Platz schaffen."; blocks=1; fi
    if [ "$(ci_user)" = foreign ]; then
        say "  ✗ Auf diesem Mac gibt es schon einen Benutzer „ci“, den nicht diese Einrichtung angelegt hat. Er wird nicht übernommen; bitte Thorsten Bescheid geben."; blocks=1
    fi
    if [ "$(admin)" = yes ]; then say "  ✓ Dein Benutzer darf Administrator-Aufgaben"; else say "  ✗ Dein Benutzer ist kein Administrator. Bitte mit einem Admin-Benutzer ausführen."; blocks=1; fi
    return "$blocks"
}

summary() {
    say ""
    say "Das richtet die Einrichtung ein:"
    say "  • einen versteckten Benutzer „ci“ ohne Admin-Rechte und ohne Passwort, der nur Testläufe der iPhoneBlog-App ausführt"
    say "  • eine Netzsperre: „ci“ erreicht das Internet, aber nicht dein Heimnetz"
    say "  • die Ordner aller Benutzer dieses Macs werden für andere Benutzer geschlossen (chmod go-rwx), auch deiner;"
    say "    das bleibt auch nach dem Entfernen so (die alten Rechte werden dann angezeigt)"
    say "  • einen GitHub-Runner mit niedrigster Priorität; am Laptop nur am Netzteil, Pause im Spielmodus; keine Schlüssel, keine Uploads"
    say "  • den Befehl „ci-helfer“: ci-helfer status | pause | resume | remove"
    say "Wieder loswerden: „ci-helfer remove“ entfernt alles, auch den Benutzer „ci“."
    say ""
}

valid_ref() { printf '%s' "$1" | grep -Eqx '[0-9a-f]{40}'; }

fetch() { # → the folder with scripts/mac-runner of commit $ref
    dir="$(mktemp -d)"
    curl -fsSL "https://codeload.github.com/$repo/tar.gz/$ref" |
        tar -xzf - -C "$dir" --strip-components 1 '*/scripts/mac-runner/*'
    [ -x "$dir/scripts/mac-runner/setup.sh" ] || fail "Die Skripte von GitHub kamen nicht an. Bitte später noch einmal versuchen."
    echo "$dir"
}

# After setup: did the iOS runtime's download begin? As root it failed on one of our Macs, so
# look rather than trust: xcode-upkeep.sh logs "downloading", and its xcodebuild must still be
# at it half a minute later. Only the log lines this run added count.
new_log() { tail -n +"$(( ${log_lines:-0} + 1 ))" "$xlog" 2>/dev/null || true; }
runtime_started() {
    if [ "$(runtime)" = yes ]; then say "Die iOS-Laufzeit ist da; der Runner geht in wenigen Minuten online."; return; fi
    say "Warte bis zu fünf Minuten, ob die iOS-Laufzeit zu laden beginnt ..."
    for _ in $(seq 1 30); do
        case "$(new_log)" in
        *"still missing"*|*"Failed"*|*"needs Xcode"*) break ;;
        *downloading*)
            sleep 30
            if pgrep -f 'xcodebuild -downloadPlatform' >/dev/null 2>&1 || [ "$(runtime)" = yes ]; then
                say "Die iOS-Laufzeit wird geladen (etwa 8 GB, rund eine Stunde). Danach geht der Runner von selbst online."
                return
            fi
            break ;;
        esac
        sleep 10
    done
    say "Die iOS-Laufzeit lädt nicht von selbst. Bitte Xcode öffnen, Einstellungen › Komponenten, bei iOS auf „Laden“ klicken."
    say "Sobald sie da ist, startet der Runner von selbst (spätestens nach dem nächsten Neustart)."
}

install() {
    other_runner && fail "Auf diesem Mac läuft schon ein anderer Runner dieses Projekts. Hier ist nichts zu tun."
    if ! check; then
        say ""
        fail "Bitte das Fehlende nachholen und die Zeile dann noch einmal ausführen. Es wurde nichts verändert."
    fi
    summary
    if [ "$dry" = no ] && ! valid_ref "$ref"; then
        fail "Diese Zeile nennt keinen festen Stand (CI_HELFER_REF fehlt). Bitte die vollständige Zeile von Thorsten nehmen."
    fi
    token=""
    if [ "$(registered)" = yes ]; then
        say "Der Runner ist schon angemeldet; die Einrichtung prüft und ergänzt nur."
    elif [ "$dry" = yes ]; then
        say "[Trockenlauf] Würde jetzt den Einmal-Code abfragen (unsichtbar, nur in einer Datei mit Rechten 600)."
    else
        token="$(mktemp)"; chmod 600 "$token"
        trap 'rm -f "$token"; stty echo </dev/tty 2>/dev/null || true' EXIT INT TERM
        printf 'Einmal-Code von Thorsten einfügen (wird nicht angezeigt), dann Return: ' >/dev/tty
        stty -echo </dev/tty
        IFS= read -r code </dev/tty || code=""
        stty echo </dev/tty
        printf '\n' >/dev/tty
        printf '%s' "$code" | grep -Eqx '[A-Za-z0-9]{20,}' || fail "Das sieht nicht wie ein Einmal-Code aus. Bitte die Zeile noch einmal ausführen."
        printf '%s' "$code" > "$token"
        code=""
    fi
    if [ "$dry" = yes ]; then
        say "[Trockenlauf] Würde laden: https://codeload.github.com/$repo/tar.gz/${ref:-<commit>} (nur scripts/mac-runner)"
        say "[Trockenlauf] Würde ausführen: setup.sh --helper --token-file <Datei>  (fragt einmal nach deinem Mac-Passwort)"
        say "[Trockenlauf] Danach: prüfen, ob die iOS-Laufzeit zu laden beginnt. Es wurde nichts verändert."
        return
    fi
    dir="$(fetch)"
    log_lines="$(wc -l < "$xlog" 2>/dev/null | tr -d ' ' || echo 0)"
    say "Jetzt fragt der Mac einmal nach deinem Passwort (sudo)."
    if [ -n "$token" ]; then
        bash "$dir/scripts/mac-runner/setup.sh" --helper --token-file "$token" </dev/tty
    else
        bash "$dir/scripts/mac-runner/setup.sh" --helper --token-file /dev/null </dev/tty
    fi
    rm -rf "$dir"
    say ""
    runtime_started
    say ""
    say "Fertig. Stand: ci-helfer status · Pause: ci-helfer pause · Entfernen: ci-helfer remove"
}

pause() {
    [ "$(installed)" = yes ] || fail "Auf diesem Mac ist kein Runner eingerichtet."
    if [ "$dry" = yes ]; then say "[Trockenlauf] Würde $hold anlegen."; return; fi
    touch "$hold"
    say "Pausiert. Am Laptop endet ein laufender Testlauf noch, am Desktop stoppt er sofort. Fortsetzen: ci-helfer resume"
}

resume() {
    [ "$(installed)" = yes ] || fail "Auf diesem Mac ist kein Runner eingerichtet."
    if [ "$dry" = yes ]; then say "[Trockenlauf] Würde $hold löschen."; return; fi
    rm -f "$hold" 2>/dev/null || fail "Die Pause hat ein anderer Benutzer gesetzt: sudo rm $hold"
    say "Geht weiter. Der Runner nimmt in etwa einer Minute wieder Aufträge an."
}

remove() {
    say "Das entfernt den Runner, den Benutzer „ci“ mit seinem Ordner, die Netzsperre und den Befehl ci-helfer."
    say "Die gesperrten Benutzerordner bleiben gesperrt; ihre früheren Rechte werden angezeigt."
    if [ "$dry" = yes ]; then
        say "[Trockenlauf] Würde einen Entfern-Code abfragen (leer lassen geht) und sudo $hooks/remove.sh ausführen."
        return
    fi
    token="$(mktemp)"; chmod 600 "$token"
    trap 'rm -f "$token"; stty echo </dev/tty 2>/dev/null || true' EXIT INT TERM
    printf 'Entfern-Code von Thorsten einfügen, oder nur Return (dann löscht Thorsten den Eintrag auf GitHub): ' >/dev/tty
    stty -echo </dev/tty
    IFS= read -r code </dev/tty || code=""
    stty echo </dev/tty
    printf '\n' >/dev/tty
    printf '%s' "$code" > "$token"; code=""
    script="$hooks/remove.sh"
    if [ ! -x "$script" ]; then
        valid_ref "$ref" || fail "Hier fehlt remove.sh, und die Zeile nennt keinen festen Stand. Bitte die Zeile von Thorsten mit „remove“ nehmen."
        dir="$(fetch)"; script="$dir/scripts/mac-runner/remove.sh"
    fi
    say "Jetzt fragt der Mac einmal nach deinem Passwort (sudo)."
    sudo bash "$script" --as-root "$token" yes </dev/tty
    if [ -s "$token" ]; then say "Entfernt."; else say "Entfernt. Bitte Thorsten sagen, dass er den Eintrag auf GitHub löscht."; fi
}

case "$cmd" in
install) install ;;
status) status ;;
pause) pause ;;
resume) resume ;;
remove) remove ;;
esac
