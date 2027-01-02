#!/usr/bin/env bash
# A throwaway Synapse on 127.0.0.1, one script for every local server (#406):
#
#   scripts/homeserver.sh test  start|stop   port 8008, build/synapse, server name localhost:
#                                             the UI and integration tests' users and rooms
#                                             (below); env in build/test-homeserver.env
#   scripts/homeserver.sh perf  start|stop   port 8048, build/perf-synapse: the same seed, for
#                                             scripts/perf.sh, which adds its history
#                                             (seed-perf-data.py); env in build/perf-homeserver.env
#   scripts/homeserver.sh store start|stop   port 8018, build/store-synapse, server name
#                                             iphoneblog.de: the App Store screenshots' invented
#                                             cast (scripts/store-seed.py); env in
#                                             build/store-homeserver.env
#   scripts/homeserver.sh oauth start|stop   port 9008 (the test server's + 1000),
#                                             build/oauth-synapse: sign-in in the browser only,
#                                             through scripts/test-account-service.py on the next
#                                             port (#653); one member with #one; env in
#                                             build/oauth-homeserver.env. scripts/build.sh ui
#                                             starts it when the browser sign-in is tested
#
# HOMESERVER_PORT puts a server on another port, beside one already running (the Mac Studio
# runner shares the machine with local test runs; docs/mac-runner.md); for `test` also
# TEST_HOMESERVER_PORT, as before. scripts/test-homeserver.sh and scripts/store-homeserver.sh
# still work and call this script. Needs uv (brew install uv). Everything lives in the server's
# folder under build/ and goes with it.
set -euo pipefail

here="$(cd "$(dirname "$0")/.." && pwd)"
profile="${1:-}"
case "$profile" in
test)  dir="$here/build/synapse";       port="${HOMESERVER_PORT:-${TEST_HOMESERVER_PORT:-8008}}"
       server_name=localhost;      env_file="$here/build/test-homeserver.env" ;;
perf)  dir="$here/build/perf-synapse";  port="${HOMESERVER_PORT:-8048}"
       server_name=localhost;      env_file="$here/build/perf-homeserver.env" ;;
store) dir="$here/build/store-synapse"; port="${HOMESERVER_PORT:-8018}"
       server_name=iphoneblog.de;  env_file="$here/build/store-homeserver.env" ;;
oauth) dir="$here/build/oauth-synapse"; port="${OAUTH_HOMESERVER_PORT:-$(( ${HOMESERVER_PORT:-${TEST_HOMESERVER_PORT:-8008}} + 1000 ))}"
       server_name=localhost;      env_file="$here/build/oauth-homeserver.env" ;;
*) echo "usage: $0 test|perf|store|oauth start|stop" >&2; exit 2 ;;
esac
# The newest stable Synapse (https://github.com/element-hq/synapse/releases). **Raised within a week
# of each stable release**, by the session that works on the app then, in a pull request with the
# label full-tests: docs/architecture.md, "The test server's Synapse".
synapse_version="1.167.1"
url="http://127.0.0.1:$port"
run() { uv tool run --python 3.12 --from "matrix-synapse==$synapse_version" "$@"; }
say() { echo "homeserver.sh $profile: $*"; }

# What a server that did not start had to say, for the CI job's log: its files are not kept.
# Only this server's test data is in them, and the secret it shares with the account service goes.
show_logs() {
    local log
    for log in homeserver.out homeserver.log account-service.log; do
        [[ -s "$dir/$log" ]] || continue
        echo "--- the last lines of $log"
        tail -n 25 "$dir/$log" | sed "s/${secret:-no secret made}/(secret)/g"
    done >&2
}

stop() {
    local pid
    for pid in "$dir/homeserver.pid" "$dir/account-service.pid"; do
        if [[ -f "$pid" ]]; then kill "$(cat "$pid")" 2>/dev/null || true; fi
    done
}
case "${2:-start}" in
stop) stop; exit 0 ;;
start) ;;
*) echo "usage: $0 $profile start|stop" >&2; exit 2 ;;
esac

# A server this folder still runs goes first: its port would refuse the new one.
if [[ -f "$dir/homeserver.pid" || -f "$dir/account-service.pid" ]]; then stop; sleep 1; fi
rm -rf "$dir"
mkdir -p "$dir"
cd "$dir"

run synapse_homeserver --server-name "$server_name" --config-path homeserver.yaml \
    --generate-config --report-stats=no >/dev/null

cat >> homeserver.yaml <<EOF
pid_file: $dir/homeserver.pid
enable_registration: false
# A test server: no rate limits, so the test never waits.
rc_message: {per_second: 1000, burst_count: 1000}
rc_registration: {per_second: 1000, burst_count: 1000}
rc_login:
  address: {per_second: 1000, burst_count: 1000}
  account: {per_second: 1000, burst_count: 1000}
  failed_attempts: {per_second: 1000, burst_count: 1000}
rc_joins:
  local: {per_second: 1000, burst_count: 1000}
# Room creation too: Synapse's default lets ten through, then about one a minute, and the UI
# tests make three per run of the room-bar test. Back-to-back local runs hit 429
# (rc_room_creation) where CI's fresh server did not (2026-11-21).
rc_room_creation: {per_second: 1000, burst_count: 1000}
# Invitations: the default lets five through to one person, then one every five and a half minutes.
# A test that asks the same account each time was refused from its sixth run in a row (ios#643).
rc_invites:
  per_room: {per_second: 1000, burst_count: 1000}
  per_user: {per_second: 1000, burst_count: 1000}
  per_issuer: {per_second: 1000, burst_count: 1000}
# Cheap password hashing (Synapse's default is 12 rounds): every test signs in at least once,
# and on a loaded runner a login took 41 and 56 s, the app gave up and the sign-in test failed
# with "Anmeldung fehlgeschlagen" (main, 2026-11-28 02:59 UTC). Test passwords only.
bcrypt_rounds: 4
# As on our server: no encryption for any room type.
encryption_enabled_by_default_for_room_type: "off"
EOF
sed -i.bak "s/port: 8008/port: $port/" homeserver.yaml
sed -i.bak 's/bind_addresses: \[.*\]/bind_addresses: ["127.0.0.1"]/' homeserver.yaml

# Sign-in in the browser only: Synapse asks the account service whose token it got, and takes no
# password itself. The secret between the two is made here, at every start.
if [[ "$profile" == oauth ]]; then
    accounts="http://127.0.0.1:$((port + 1))"
    secret="$(openssl rand -hex 32)"
    cat >> homeserver.yaml <<EOF
password_config: {enabled: false}
matrix_authentication_service: {enabled: true, endpoint: "$accounts/", secret: "$secret"}
EOF
    # Whatever fails from here on, the seed too, shows both servers' logs.
    trap '(( $? == 0 )) || show_logs' EXIT
    (trap '' HUP; ACCOUNT_SERVICE_SECRET="$secret" exec python3 "$here/scripts/test-account-service.py" "$((port + 1))" "$url") \
        >account-service.log 2>&1 </dev/null &
    echo $! > account-service.pid
fi

if [[ "$profile" == oauth ]]; then
    # Without --daemonize: with an account service Synapse makes an HTTPS client while it starts,
    # and macOS ends a process that forked and then asks the keychain ("crashed on child side of
    # fork pre-exec", 2026-12-30). Nor with nohup: macOS's wants a window session, which a CI
    # runner (a LaunchDaemon) lacks, and ends at once with "can't detach from console".
    (trap '' HUP; exec uv tool run --python 3.12 --from "matrix-synapse==$synapse_version" \
        synapse_homeserver --config-path homeserver.yaml) >homeserver.out 2>&1 </dev/null &
    echo $! > homeserver.pid
else
    run synapse_homeserver --config-path homeserver.yaml --daemonize
fi
for _ in $(seq 1 60); do
    curl -fs "$url/_matrix/client/versions" >/dev/null && break
    [[ "$profile" != oauth ]] || kill -0 "$(cat homeserver.pid)" 2>/dev/null || { say "Synapse ended while it started, see $dir" >&2; break; }
    sleep 1
done
curl -fs "$url/_matrix/client/versions" | grep -q '"org.matrix.simplified_msc3575":true' \
    || { say "Synapse did not start, or has no native sliding sync" >&2; exit 1; }

# The test seed: the UI and integration tests' users, rooms and messages (test, perf).
seed_test() {
    user="tester"
    password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u "$user" -p "$password" --no-admin "$url" >/dev/null

    login() {
        curl -fs -X POST "$url/_matrix/client/v3/login" \
            -d "{\"type\":\"m.login.password\",\"identifier\":{\"type\":\"m.id.user\",\"user\":\"$1\"},\"password\":\"$2\"}" \
            | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])'
    }

    # A second person who writes to the tester: one message and one mention in Allgemein.
    writer_password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u writer -p "$writer_password" --no-admin "$url" >/dev/null

    token="$(login "$user" "$password")"
    writer="$(login writer "$writer_password")"
    curl -fs -X PUT "$url/_matrix/client/v3/profile/@writer:localhost/displayname" -H "Authorization: Bearer $writer" \
        -d '{"displayname":"Stefan L."}' >/dev/null
    rooms=(Allgemein Artikel)
    allgemein=""
    create() { # token, json → room id
        curl -fs -X POST "$url/_matrix/client/v3/createRoom" -H "Authorization: Bearer $1" -d "$2" \
            | python3 -c 'import json,sys; print(json.load(sys.stdin)["room_id"])'
    }
    for name in "${rooms[@]}"; do
        alias=""; [[ "$name" == Allgemein ]] && alias=',"room_alias_name":"allgemein"'
        id="$(create "$token" "{\"name\":\"$name\",\"preset\":\"public_chat\"$alias}")"
        [[ "$name" == Allgemein ]] && allgemein="$id"
    done

    # As on the real server (2026-11-14_interfaces.md, "Matrix Blog feed"): #one is a space whose
    # children are the #one rooms (Allgemein, Raum 2, as on the live server); the tester is a member.
    one="$(create "$token" '{"name":"#one","preset":"private_chat","room_alias_name":"one","creation_content":{"type":"m.space"}}')"
    curl -fs -X PUT "$url/_matrix/client/v3/rooms/$one/state/m.space.child/$allgemein" \
        -H "Authorization: Bearer $token" -d '{"via":["localhost"],"order":"a"}' >/dev/null
    raum2="$(create "$token" '{"name":"Raum 2","preset":"public_chat"}')"
    curl -fs -X PUT "$url/_matrix/client/v3/rooms/$one/state/m.space.child/$raum2" \
        -H "Authorization: Bearer $token" -d '{"via":["localhost"],"order":"b"}' >/dev/null

    curl -fs -X POST "$url/_matrix/client/v3/join/$allgemein" -H "Authorization: Bearer $writer" -d '{}' >/dev/null
    # The tester has read the posting notice (ChatPostingNotice), so the tests that send are not
    # stopped by it; Ben, a #one member, has not.
    curl -fs -X PUT "$url/_matrix/client/v3/user/%40$user%3Alocalhost/account_data/de.iphoneblog.posting_notice" \
        -H "Authorization: Bearer $token" -d '{"acknowledged":true}' >/dev/null
    ben_password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u ben -p "$ben_password" --no-admin "$url" >/dev/null
    ben="$(login ben "$ben_password")"
    for room in "$one" "$allgemein"; do
        curl -fs -X POST "$url/_matrix/client/v3/rooms/$room/invite" -H "Authorization: Bearer $token" \
            -d '{"user_id":"@ben:localhost"}' >/dev/null || true
        curl -fs -X POST "$url/_matrix/client/v3/join/$room" -H "Authorization: Bearer $ben" -d '{}' >/dev/null
    done
    curl -fs -X POST "$url/_matrix/client/v3/logout" -H "Authorization: Bearer $ben" >/dev/null
    send() { # room, txn, json
        curl -fs -X PUT "$url/_matrix/client/v3/rooms/$1/send/m.room.message/$2" -H "Authorization: Bearer $writer" -d "$3" \
            | python3 -c 'import json,sys; print(json.load(sys.stdin)["event_id"])'
    }
    send "$allgemein" t1 '{"msgtype":"m.text","body":"Hallo zusammen"}' >/dev/null
    hello="$(send "$allgemein" t1b '{"msgtype":"m.text","body":"Hat jemand schon das neue iPad mini im Alltag?"}')"
    send "$allgemein" t1c "{\"msgtype\":\"m.text\",\"body\":\"Ja, seit einer Woche. Der Dock-Adapter passt.\",\"m.relates_to\":{\"rel_type\":\"m.thread\",\"event_id\":\"$hello\"}}" >/dev/null
    # A busy thread for the thread row: five more replies from three people (Tests/UITests/ThreadsUITests).
    reader_password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u anna -p "$reader_password" --no-admin "$url" >/dev/null
    anna="$(login anna "$reader_password")"
    curl -fs -X PUT "$url/_matrix/client/v3/profile/@anna:localhost/displayname" -H "Authorization: Bearer $anna" \
        -d '{"displayname":"Anna K."}' >/dev/null
    curl -fs -X POST "$url/_matrix/client/v3/join/$allgemein" -H "Authorization: Bearer $anna" -d '{}' >/dev/null
    # An author imported from Slack in Allgemein: the ＠ list leaves them out and shows its hint under
    # the real people (hub#52, ios#353).
    slack_password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u slack_u0test -p "$slack_password" --no-admin "$url" >/dev/null
    slack="$(login slack_u0test "$slack_password")"
    curl -fs -X POST "$url/_matrix/client/v3/join/$allgemein" -H "Authorization: Bearer $slack" -d '{}' >/dev/null
    curl -fs -X POST "$url/_matrix/client/v3/logout" -H "Authorization: Bearer $slack" >/dev/null
    reply() { # token, txn, text
        curl -fs -X PUT "$url/_matrix/client/v3/rooms/$allgemein/send/m.room.message/$2" -H "Authorization: Bearer $1" \
            -d "{\"msgtype\":\"m.text\",\"body\":\"$3\",\"m.relates_to\":{\"rel_type\":\"m.thread\",\"event_id\":\"$hello\"}}" >/dev/null
    }
    reply "$anna" r1 "Ich warte noch auf das Cellular-Modell."
    reply "$writer" r2 "Das kommt laut Gerüchten im Frühjahr."
    reply "$token" r3 "Ich nutze meins vor allem zum Lesen."
    reply "$anna" r4 "Mit welcher App liest du?"
    reply "$writer" r5 "Bei mir sind es Comics in Panels."
    send "$allgemein" t2 "{\"msgtype\":\"m.text\",\"body\":\"tester: schau mal\",\"m.mentions\":{\"user_ids\":[\"@$user:localhost\"]}}" >/dev/null
    # A busy channel: ten messages and the rich set (six) after the mention. The SDK alone loses a mention behind six;
    # the sign-in test and BadgesUITests check that it still counts (RoomListModel, ChatSession).
    for n in $(seq 1 10); do
        send "$allgemein" "busy$n" "{\"msgtype\":\"m.text\",\"body\":\"Nachricht $n im vollen Kanal\"}" >/dev/null
    done
    # Then one message of every rich kind (formatting, link, reply, image, video, file), last in
    # Allgemein where Tests/UITests/RichMessagesUITests.swift looks for them.
    python3 "$here/scripts/test-rich-messages.py" "$url" "$writer" "$allgemein"

    # The Blog room: the writer plays the article bot, one article root with the bot's field and a
    # reply in its thread. The app joins it by itself (public).
    blog="$(create "$writer" '{"name":"Blog","preset":"public_chat","room_alias_name":"blog"}')"
    root="$(send "$blog" a1 '{"msgtype":"m.text","body":"Ein Testartikel\nhttps://www.iphoneblog.de/test/","de.iphoneblog.article":{"title":"Ein Testartikel","link":"https://www.iphoneblog.de/test/","teaser":"Zwei Zeilen Vorschau auf den Artikel.","image_url":null,"published_ts":1763200000000}}')"
    send "$blog" a2 "{\"msgtype\":\"m.text\",\"body\":\"Erste Antwort\",\"m.relates_to\":{\"rel_type\":\"m.thread\",\"event_id\":\"$root\"}}" >/dev/null

    # The same set in the article's thread (Tests/UITests/RichMessagesUITests.swift).
    python3 "$here/scripts/test-rich-messages.py" "$url" "$writer" "$blog" "$root"
    # The start line for threads never opened (ios#551, C53), as a client that ran before leaves it:
    # what a test writes before the app's first start then counts as new.
    curl -fs -X PUT "$url/_matrix/client/v3/user/%40$user%3Alocalhost/account_data/de.iphoneblog.read_base" \
        -H "Authorization: Bearer $token" -d "{\"ts\":$(date +%s)000}" >/dev/null
    curl -fs -X POST "$url/_matrix/client/v3/logout" -H "Authorization: Bearer $token" >/dev/null
    # A server admin who reads the reports Synapse received (Tests/UITests: "Melden" reaches the server).
    moderator_password="$(openssl rand -hex 16)"
    run register_new_matrix_user -c homeserver.yaml -u moderator -p "$moderator_password" --admin "$url" >/dev/null

    cat > "$env_file" <<EOF
IPHONEBLOG_TEST_HOMESERVER=$url
IPHONEBLOG_TEST_USER=$user
IPHONEBLOG_TEST_PASSWORD=$password
IPHONEBLOG_TEST_USER2=anna
IPHONEBLOG_TEST_USER3=ben
IPHONEBLOG_TEST_PASSWORD3=$ben_password
IPHONEBLOG_TEST_PASSWORD2=$reader_password
IPHONEBLOG_TEST_ADMIN=moderator
IPHONEBLOG_TEST_ADMIN_PASSWORD=$moderator_password
IPHONEBLOG_TEST_ROOMS='$(IFS=,; echo "${rooms[*]}")'
IPHONEBLOG_TEST_MENTION_ROOM=Allgemein
IPHONEBLOG_ONE_ALIAS=#one:localhost
IPHONEBLOG_BLOG_ALIAS=#blog:localhost
IPHONEBLOG_CHANNEL_ALIAS=#allgemein:localhost
IPHONEBLOG_TEST_CHANNEL_ROOM=$allgemein
IPHONEBLOG_TEST_ROOM2=$raum2
IPHONEBLOG_TEST_BLOG_ROOM=$blog
IPHONEBLOG_TEST_CHANNEL_THREAD='$hello'
IPHONEBLOG_TEST_ARTICLE_ROOT='$root'
IPHONEBLOG_TEST_SYNAPSE_LOG=$dir/homeserver.log
EOF
    say "running at $url with user $user and rooms ${rooms[*]}"
}

# One member with #one and its first room, as a member of the blog has them.
seed_oauth() {
    local password token room one
    password="$(openssl rand -hex 8)"
    service() { # path, json
        curl -fs --retry 10 --retry-connrefused --retry-delay 1 -X POST "$accounts$1" -H "Authorization: Bearer $secret" \
            -H "Content-Type: application/json" -d "$2"
    }
    service /test/account "{\"name\":\"mitglied\",\"password\":\"$password\",\"display_name\":\"Mitglied\"}" >/dev/null
    token="$(service /test/token '{"name":"mitglied"}' | python3 -c 'import json,sys; print(json.load(sys.stdin)["access_token"])')"
    create() { # json → room id
        curl -fs -X POST "$url/_matrix/client/v3/createRoom" -H "Authorization: Bearer $token" -d "$1" \
            | python3 -c 'import json,sys; print(json.load(sys.stdin)["room_id"])'
    }
    room="$(create '{"name":"Allgemein","preset":"public_chat","room_alias_name":"allgemein"}')"
    create '{"name":"Blog","preset":"public_chat","room_alias_name":"blog"}' >/dev/null
    one="$(create '{"name":"#one","preset":"private_chat","room_alias_name":"one","creation_content":{"type":"m.space"}}')"
    curl -fs -X PUT "$url/_matrix/client/v3/rooms/$one/state/m.space.child/$room" \
        -H "Authorization: Bearer $token" -d '{"via":["localhost"],"order":"a"}' >/dev/null
    curl -fs -X POST "$accounts/oauth2/revoke" -d "token=$token" >/dev/null
    cat > "$env_file" <<EOF
IPHONEBLOG_OAUTH_HOMESERVER=$url
IPHONEBLOG_OAUTH_USER=mitglied
IPHONEBLOG_OAUTH_PASSWORD=$password
EOF
    say "running at $url, its account service at $accounts, with the member mitglied"
}

case "$profile" in
test|perf) seed_test ;;
oauth) seed_oauth ;;
store)
    secret="$(sed -n 's/^registration_shared_secret: *"\{0,1\}\([^"]*\)"\{0,1\}$/\1/p' homeserver.yaml)"
    python3 "$here/scripts/store-seed.py" "$url" "$secret" > "$env_file"
    say "running at $url, env in ${env_file#"$here/"}"
    ;;
esac
