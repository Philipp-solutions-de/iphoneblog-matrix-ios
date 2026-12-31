#!/bin/sh
# Lets every developer account on this Mac use iOS simulators, whoever starts the first one.
#
#   sudo scripts/mac-runner/sim-prefs-shmem.sh           set up (can be run again at any time)
#   sudo scripts/mac-runner/sim-prefs-shmem.sh remove    undo
#
# Apple's cfprefsd in every iOS 27 simulator uses one memory object for the whole Mac. The account
# that starts the first simulator after a restart owns it, and no other account can write to it.
# Simulators of other accounts are then slow or run no UI tests. A start-up job creates the object
# first, for the group _developer. It holds only counters, no settings.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin; export PATH
LABEL=de.iphoneblog.sim-prefs-shmem
DIR=/Library/PrivilegedHelperTools
TOOL=$DIR/$LABEL
PLIST=/Library/LaunchDaemons/$LABEL.plist
LOG=/var/log/$LABEL.log
CI_USER=ci
BUSY="Es läuft noch ein Simulator, nichts geändert, bitte später noch einmal."

stop() { echo "$1" >&2; exit 1; }
[ "$(id -u)" = 0 ] || stop "Nichts geändert. Bitte mit sudo starten."

unload() {
  launchctl bootout "system/$LABEL" 2>/dev/null || true
  i=0
  while launchctl print "system/$LABEL" >/dev/null 2>&1; do
    i=$((i + 1)); [ $i -le 20 ] || stop "Der alte Startjob ließ sich nicht entladen. Bitte noch einmal starten."
    sleep 0.5
  done
}

if [ "${1:-}" = remove ]; then
  unload
  rm -f "$PLIST" "$TOOL" "$LOG"
  echo "Entfernt. Ab dem nächsten Neustart gilt wieder Apples Verhalten."
  exit 0
fi

# Root runs this file at every start: nobody else may be able to replace it or a folder above it.
for d in / /Library "$DIR" /Library/LaunchDaemons; do
  [ ! -L "$d" ] && [ "$(stat -f %u "$d")" = 0 ] && [ -z "$(find "$d" -maxdepth 0 -perm +022)" ] &&
    [ "$(ls -lde "$d" | wc -l | tr -d ' ')" = 1 ] ||
    stop "Nichts geändert: In den Ordner $d darf nicht nur root schreiben."
done
for f in "$TOOL" "$PLIST"; do
  [ ! -L "$f" ] || stop "Nichts geändert: $f ist ein Verweis."
done

NEW=$(mktemp "$DIR/.$LABEL.XXXXXX")
trap 'rm -f "$NEW"' EXIT
cat > "$NEW" <<'PERL'
#!/usr/bin/perl
# Creates the simulators' shared preference counters for the group _developer. Installed by
# install.sh. Exit: 0 right, 1 failed, 2 wrong but a simulator runs (nothing changed).
# "check" only looks, "write" tries to open it for writing. Plain Perl, because /usr/bin/python3
# runs a file in /Applications, where other accounts may write.
use strict; use warnings; no warnings 'deprecated';
use Errno qw(ENOENT);
my ($OPEN, $UNLINK) = (266, 267);                    # shm_open, shm_unlink in <sys/syscall.h>
my ($RDONLY, $RDWR, $CREATE) = (0, 2, 0x0A02);       # O_RDWR | O_CREAT | O_EXCL
my $NAME = 'apple.sim.cfprefs.user.daemonv';
my ($SIZE, $MODE) = (16384, 0660);
my $mode = shift // '';
my $gid = getgrnam('_developer') // die "no group _developer\n";

sub state_now {
    my $n = $NAME;
    my $fd = syscall($OPEN, $n, $RDONLY, 0);
    if ($fd < 0) { return undef if $! == ENOENT; die "open: $!\n" }
    open(my $h, '<&=', $fd) or die "fdopen: $!\n";
    my @s = stat($h);
    return [$s[4], $s[5], $s[2] & 0777, $s[7]];
}
sub right { my $s = shift; $s && $s->[0] == 0 && $s->[1] == $gid && $s->[2] == $MODE && $s->[3] >= $SIZE }
sub text { my $s = shift; $s ? sprintf('uid %d gid %d mode %o size %d', @$s) : 'missing' }

if ($mode eq 'write') {
    my $n = $NAME;
    exit(syscall($OPEN, $n, $RDWR, 0) < 0 ? 1 : 0);
}
my $now = state_now();
if (right($now)) { print scalar(localtime), " already right: ", text($now), "\n"; exit 0 }
my @running = grep { m{(?:^|/)launchd_sim\s*$} } `/bin/ps -axo comm=`;
die "ps failed\n" if $?;
if (@running) { print scalar(localtime), " a simulator runs, nothing changed: ", text($now), "\n"; exit 2 }
if ($mode eq 'check') { exit 0 }
if ($now) { my $n = $NAME; syscall($UNLINK, $n) == 0 or die "unlink: $!\n" }
$) = "$gid $gid";                                    # the object takes its group from the process
umask 0;
my $n = $NAME;
my $fd = syscall($OPEN, $n, $CREATE, $MODE);
die "create: $!\n" if $fd < 0;
open(my $h, '+<&=', $fd) or die "fdopen: $!\n";
truncate($h, $SIZE) or die "size: $!\n";
close $h;
$now = state_now();
print scalar(localtime), right($now) ? ' created: ' : ' WRONG after creating: ', text($now), "\n";
exit(right($now) ? 0 : 1);
PERL

# Look first: with a simulator running and the object still wrong, nothing is installed.
r=0; /usr/bin/perl "$NEW" check >/dev/null || r=$?
[ $r != 2 ] || stop "$BUSY"
[ $r = 0 ] || stop "Nichts geändert: Der Block ließ sich nicht prüfen."

r=0; /usr/bin/perl "$NEW" || r=$?
[ $r != 2 ] || stop "$BUSY"
[ $r = 0 ] || stop "Nicht eingerichtet: Der Block ließ sich nicht anlegen."

chown root:wheel "$NEW"; chmod 755 "$NEW"; mv -f "$NEW" "$TOOL"
unload
cat > "$PLIST" <<X
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$LABEL</string>
<key>ProgramArguments</key><array><string>/usr/bin/perl</string><string>$TOOL</string></array>
<key>RunAtLoad</key><true/>
<key>StandardOutPath</key><string>$LOG</string>
<key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
X
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
plutil -lint "$PLIST" >/dev/null || stop "Der Startjob ist fehlerhaft."
i=0
until launchctl bootstrap system "$PLIST" 2>/dev/null; do
  i=$((i + 1)); [ $i -le 20 ] || stop "Der Block stimmt, aber der Startjob ließ sich nicht laden. Bitte noch einmal starten."
  sleep 0.5
done

for u in "${SUDO_USER:-root}" "$CI_USER"; do
  sudo -u "$u" /usr/bin/perl "$TOOL" write || stop "Eingerichtet, aber das Konto $u darf noch nicht schreiben."
done
echo "Eingerichtet, der Block gehört jetzt beiden Konten."
