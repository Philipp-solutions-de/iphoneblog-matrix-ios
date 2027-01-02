# Architecture

The iPhoneBlog app is our own SwiftUI app on the Matrix engine (matrix-rust-sdk).
It does what a community needs: channels, threads, direct messages, mentions, images and
reactions. It has no calls, no spaces and no encryption screens. One codebase serves iPhone,
iPad and Apple-silicon Macs.

## The pieces

```
 iPhone / iPad / Mac                                   alex (behind edge)
 ┌───────────────────────────────┐                     ┌───────────────────────────┐
 │ SwiftUI screens               │                     │ chat.iphoneblog.de        │
 │   AppModel (signed out / in)  │  sliding sync, REST │   Synapse, server name    │
 │   ChatSession → RoomListModel │ ──────────────────► │   iphoneblog.de           │
 │                 → Timeline    │                     │   /_matrix/push → Sygnal  │
 │ MatrixRustSDK (pinned)        │                     ├───────────────────────────┤
 │   sqlite store per account    │  OAuth 2.0 + PKCE   │ auth.iphoneblog.de (MAS)  │
 │ Keychain: session, tokens     │ ──────────────────► │   upstream: WordPress     │
 ├───────────────────────────────┤                     │   OpenID Connect          │
 │ Notification service ext.     │ ◄── APNs ◄── Sygnal └───────────────────────────┘
 │   fetches the event, writes   │
 │   "Name in #channel: text"    │
 └───────────────────────────────┘
```

## Decisions

**SwiftUI, iOS 18.5 and later.** One view tree for iPhone and iPad: a `TabView` with a
`NavigationStack` per tab (`MainView.swift`); in a regular-width iPad window the tab bar stands at the top
and the Mediathek and Foyer tabs are added. There is no split view. The same
build runs on Apple-silicon Macs as an iPad app ("Designed for iPad"); no Mac-specific work.
Which window gets the wide layout is one rule, `LayoutMode` (`Navigation/LayoutMode.swift`,
ios#389): views read `@Environment(\.layoutMode)`, never the size class or the idiom, and ChatKit
gets the same rule through `ChatKitLayout`. `LayoutMode.onPad` is only for what belongs to the
device in any window (the floating tab bar, rotation). When the window's width must decide too,
it enters there.
iOS 18 covers every iPhone from the XS on, the same set as iOS 17; ChatKit (below) needs 18.5.

**The Matrix engine as a pinned Swift package.** `matrix-rust-components-swift`, the same
binding Element X uses, pinned with `exactVersion` in `project.yml`. The SDK does sync,
the room list, timelines, threads, media, sending queues and token refresh; the app does
screens. We keep our own code thin around it: `MatrixClientFactory` builds every client the
same way, `ChatSession` owns sync, `RoomListModel` turns the SDK's list diffs into rows.

**Preset server, no discovery.** The client talks to `https://chat.iphoneblog.de`
directly; people are `@name:iphoneblog.de`. No `.well-known/matrix` on the blog is needed.
Members never see a server field.

**Sign-in through the blog.** The app registers itself with the Matrix Authentication
Service at `auth.iphoneblog.de` as one static client (`OAUTH_CLIENT_ID` in brand.env; WordPress's
web-login accepts only that client's tokens; empty, as on test servers, means dynamic
registration), opens the sign-in page in
`ASWebAuthenticationSession`, and MAS sends the member on to WordPress. The callback uses the
custom scheme `de.iphoneblog.chat:/oauth/callback` with the client URI
`https://chat.iphoneblog.de/app`; MAS accepts a custom scheme when it is the reverse of the
client URI's host, so no apple-app-site-association file is needed for sign-in. The app also
answers the old scheme `de.iphoneblog.matrix`, so a client registered while `matrix.iphoneblog.de`
was the host keeps signing in for as long as that alias lives. The web sheet shares Safari's cookies: someone signed in to the
blog taps once. Tokens live in the keychain; the SDK refreshes them and hands new ones to
`KeychainSessionDelegate`.

**No encryption.** Rooms and direct messages are unencrypted (Thorsten's decision). The app
builds every client with cross-signing and key backup switched off and never creates an
encrypted room. A second or third device signs in and sees all history at once; there is no
"confirm your identity" step. Synapse sets
`encryption_enabled_by_default_for_room_type: off`.

**Sliding sync.** Synapse's native simplified sliding sync (MSC4186, on by default). The
room list loads in one round trip whatever the number of rooms.

**Push through our own Sygnal.** The app registers a pusher with app id
`<BUNDLE_ID>.ios.prod` (`de.iphoneblog.app.ios.prod`, Thorsten's team; see apple-setup.md) and the gateway `https://chat.iphoneblog.de/_matrix/push/v1/notify`.
A notification service extension (second target, shared app group) receives each push,
fetches the event with the SDK's notification client and writes "Name in #channel: text".
A tap opens the channel or the thread. Pushes group by thread, or by room outside threads.
Unencrypted rooms make this simple: no keys to share with the extension.

**A tap never opens another room** (`RoomFinder`, ios#659). A push, a shortcut or a link can lead to
a room the app does not know: a request, a conversation accepted on another device, a room the
account has left. The app then asks the server what it is, opens it once that is known, and otherwise
stays where it is and says so. Before, #one showed its first room, a public one, in its place. A
thread tapped in the iPhone's Threads list or its search opens over that list without asking: no room
shows under it, and a room an admin took out of #one keeps its members and its threads.

**A push for a request** (`RequestPush`, hub#234) carries `"request": true` beside Sygnal's room and
event, a fixed text and `mutable-content`, and names nobody. The extension reads the name from this
account's open invitations; without an answer the push's own text stays. It has no buttons and no
category. A tap opens the request, after asking again whether direct messages are on if the last word
was no. The app removes it once the server no longer names the request as open (`RequestPushes`); while
the app is not running it stays.
The pusher's default payload says `"de.iphoneblog.requests": 1`: only such a device gets the room in
this push, since versions before 1.3 open another room. Every start registers the pusher again.

**Buttons under a push** (`PushActions`, `PushActionHandler`): "Antworten" (text input, so the
Apple Watch answers by dictation in the mirrored push), "👍 Gefällt mir" and "Gelesen"; an
article from the blog's bot has "Gelesen" only. The extension sets the category, and the
pusher's default payload carries `"category":"message"` for a push the extension cannot fill.
iOS starts the app in the background for a button. Running and signed in, the session's client
sends; otherwise a short-lived client opens the shared store from the keychain under its own
cross-process lock holder (`push-action`), as the extension does. An answer is a reply to the
pushed message (in its thread for a thread reply) that mentions its sender, followed by a read
receipt; "Gelesen" is the receipt alone, and both clear the group's other pushes. An answer
that fails comes back as a local notification "Antwort nicht gesendet" with its text. No
server change: Sygnal's `event_id_only` push already holds room and event.

**A push read elsewhere leaves the lock screen** (`ReadPushes`, ios#417). The extension puts
the event's server time in the push (`event_ts`). The app removes every delivered push whose
event this account's receipts cover, by `ReadState`'s rule: when it comes to the front, when the
sync changes the room list, after it applies a receipt, and every 20 s while in front (a thread's
receipt changes no room in the list). The server's badge-only push after a receipt arrives from
Sygnal as a bare `aps.badge`, which wakes neither the extension nor the app, so while the app is
not running a read push stays until the app comes to the front.

**A place rings once, until I look** (`RingsOnce`; the rules are C74 to C79, C101, C106 and C108
of the hub's `docs/read-state.md`). The server pushes every post that notifies; the extension
decides whether it rings. It asks the server once for the room's unread counts and its newest 50
posts, and the app group keeps the post each place last rang at. While that post is unread, a
further post comes silent (`.passive`, no sound) and replaces the earlier push of the same place.
What means me, and every new article, always rings. Without an answer, or with more than 50 posts
in between, it rings. A push that arrives with the app in front shows no banner, so `PushCenter`
takes the note back. `SharedStorage.reportsFollowed` (key `reportsFollowed`) is this device's
switch for what I follow.

**Skip buttons on the lock screen** (`NowPlayingSkip`): 15 s back and 30 s forward in Control
Center, on the lock screen and in the Apple Watch's "Jetzt läuft", for whichever player last
started. The system shows one interval per direction; in the player a double tap on either half jumps 10 s. Apple's notification-filtering entitlement can be requested for Thorsten's
team so the extension may drop pushes it cannot show.

**Ich is an overview with five pages** (Thorsten, 2026-12-06, variant B of three drafts): the
profile, then Mitteilungen, #one, Privatsphäre, Konto and Über die App, each a row with a short
summary that opens its page (`MePages.swift`, `Router.places.mePath`), then Abmelden and the version.
Replies and @mentions share one switch, "Erwähnungen und Antworten", because a reply arrives
as a mention: one push rule.

**Four tabs for members, two for everyone else; the blog as the front page.** #one members see
Blog, #one, Für dich and Ich (Thorsten, 2026-11-17); the #one tab shows one "#", its big symbol,
over the label "one" (Thorsten, 2026-11-20). Everyone else sees Blog and #one: signed out, a neutral
sign-in ("Der Chat für #one-Mitglieder", Anmelden); signed in without #one, "Nur für
#one-Mitglieder" with Abmelden and Konto löschen (App Store 5.1.1(v), since they have no Ich).
No price, no way to buy, no hint where to get #one; they read discussions without writing
(Thorsten, 2026-11-16). The tabs follow membership as it changes (`Router.isMember`). For
members, #one shows the #one rooms (`GET /_iphoneblog/v1/rooms`, else the space #one's
children) in its room bar. every visual value lives in `App/Sources/Theme.swift`, light and
dark by the system. The Blog tab is a `WKWebView` on WordPress's app view (`?app=1`, which
drops banner, header, menu and footer), not native article cards: the blog renders articles,
paywall included, exactly as the site does, and the app adds only the discussion. The web
view routes taps only: a "Diskussion" link opens the native discussion, a link to the blog
keeps `app=1`, any other site opens as `LinkOpener` says (below). Redirects and the page's own loads go where the
server sends them, so beta's staff gate (Authelia at `auth.phso.de`) signs in inside the view.
One web view lives as long as the app (`AppModel.blogWeb`): a tab switch, a sign-in or a
discussion never reloads the page the reader is on. It belongs to `AppModel`, not to the tab,
because the root builds a new tab bar when the sign-in state changes; a web view per tab bar
loaded the blog several times at once and raced at beta's gate (Philip's 500, 2026-11-20).
The hub's episode request (`LiveEpisodesSource`) carries that web view's cookies for the blog's
host, so the gate session on beta, and never follows a redirect: without a session the gate's
302 means no episodes, not a sign-in started outside the web view. The discussion uses the system back
button, so a swipe from the left edge returns to the blog where the reader was; a custom back
button would switch that swipe off (Thorsten's test of build 70). The Blog home and #one's
start screen keep a navigation bar too, with their own header in it (the logo; "#one" and the search):
with the bar hidden on one side of a push, the back button rode with the page and jumped when a
back swipe was let go (Philip, 2026-11-20).

**Links to other sites (hub#190).** `LinkOpener` (`App/Sources/Navigation/`) is the one place that
opens a link which is no screen of the app: from messages, preview cards, captions, comments,
articles, descriptions and search. **In the live app they open in Safari, always**: a browser inside
the app would make it 16+ in the App Store (Thorsten, 2026-12-23: 13+ stays; docs/app-store.md), so
`SFSafariViewController` and the setting are compiled in with `BETA_APP` only. In the beta app
"Links öffnen" on Ich, kept on the device, picks Safari's view in the app
(`SFSafariViewController`, the default) or Safari. Whatever it says: a way to buy opens
nothing, chat links and people open in the app, and mail, phone, App Store and Maps links go to iOS.
With "In der App", an installed app that owns a link (YouTube) still gets it
(`universalLinksOnly`), and a page of the blog opens in `BlogPageSheet`. A video's card in the chat
is the exception: it keeps LinkPresentation's own tap and plays in the card, unless it leads to a
way to buy. Other people's sites never open in a web view of ours, so the app cannot see the page,
what is typed there or its cookies; opened addresses are not logged or counted, and the clipboard is
not read.

**An article's video plays in its card** (Thorsten, 2026-11-20; the field in the WordPress repo's
blog-card-video.md). The discussion's header shows the poster (the card's image without one)
with play; a tap plays it right there with the episode player (`EpisodePlayer`, PiP, captions
drawn). The captions start off and "CC" under the video turns them on; the choice is kept on the
device for the next card video (Thorsten, 2026-11-21: "CC sollen default off sein und brauchen
einen toggle"). The rendition is picked from the manifest when playing starts: the smallest listed
file at least as wide as the screen, `h264.mp4` without a manifest. The title opens the article.
The video comes from the thread file, which carries the backfilled cards' too, so no Matrix edit
is read (`CardVideo.swift`).

**Every article has a thread when someone signed in opens it.** A signed-in tap on
"Diskussion" calls `POST /_iphoneblog/v1/article-thread` with the article's www address and
the Matrix token; the server makes the thread if there is none (idempotent per post) and the
app opens the root it returns. The call needs a token, so nobody can make the bot post a
thread per article from outside. Signed out, the app reads the static files the article bot
writes (`links.json` maps an article URL to its thread, matched by the decoded, lower-case path
with one trailing slash, so `www` and `beta` find the same one; `threads/<root>.json` holds the
replies). An article nobody has opened yet shows "Noch keine Antworten" and "Anmelden, um
mitzudiskutieren", never an empty screen; links.json lists a new thread within a minute.
#one members get the conversation views and write in the thread; the reply count under the
thread's first message counts the live replies, so the header shows the file's count to
readers only (it lags by up to a minute). Readers see each reply's `formatted_body`, which
the server sanitizes with the website's allowlist (`ReplyHTML`, no WebKit), or else its
`body` with its markdown and every address linked (`ReplyText`), and a picture from `media`
(the server's public copy, EXIF stripped; a tap opens the full size). Files and videos show
their body text ("in der App zu sehen"); reply quotes and link previews are not in the files. `scripts/build.sh ui` drives this path in the simulator
against `scripts/blog-fixture-server.py`, and `RichMessagesUITests` checks formatting, links,
replies, pictures, video, files and the composer against the test homeserver.

**An article is read once its card was scrolled past or it was opened** (ios#414, the same rule
as the web chat). A page script (`ArticleSeen.swift`) reports a card (`<article>` with
`a[data-app-discussion]`) that was on screen and left it upwards; an article's own page and its
discussion read it too. Opening the Blog tab reads nothing. What is read is room account data of
the Blog room, `de.iphoneblog.read_articles`: `{ "up_to": <event ID>, "read": [<event IDs>] }`.
An article at or before `up_to`, or listed in `read`, is read; `up_to` moves to the newest article
below which all are read and the IDs at or before it leave `read`. The first client sets `up_to`
to the newest article, so older ones start read. A quiet post, one whose `m.mentions` does not
name the room, counts as read and `up_to` passes it (hub#166): the bot posts an older article that
way when someone first opens its discussion. A post without `m.mentions` counts as announced.
What is unread stays in the model: no card marks it (hub#183, 2026-12-23; a dot "Neu" before) and
no tab counts it. Reading an article also sends the Blog room's main receipt on it if it is
newer, which clears its notification and the older ones' (#374). The receipt runs ahead of what
was read and never says what is unread (`ArticleReads.swift`).

**#one opens on draft B** (Thorsten, 2026-11-20, replacing the hub of 2026-11-18): "Videos"
with "Alle" and the newest episodes as a cover flow (the centred one full size, its neighbours
smaller and turned, each mirrored below; flat with Reduce Motion). Since 2026-12-02 it holds
the route's whole first page (30), 3:2 cards with "Folge N", title, date and length laid over
the poster, a flick brakes harder than a plain scroll, and the last card, "Alle Videos", opens
the list as "Alle" does. The list and small copies of the posters are kept on disk
(`PosterCache.swift`, the first page in Caches), so the hub shows them before the route answers;
where a poster is large (an episode's page, the iPad's carousel, the lock screen) the full
picture replaces the small one once loaded. A kept page stands at full
strength, opens its episodes' pages and refreshes without a sign; only playing waits for the
route's answer, with a spinner in the page's play button. With nothing kept, the spinner stands in
the empty card. Under it, with no
heading, the rooms as tiles two side by side: Philip's icon, "#name" and the unread count, no
message line; Threads first when there are any (`OneRooms` in `OneHubView.swift`). An episode
opens its page, Threads the list, a room the Chat screen below on that room. Without episodes
from the route the rooms show alone.

**On the iPad, #one opens on a Mediathek** (Thorsten, 2026-12-06, design B of three). In a
regular-width window (full screen in either orientation, the larger Split View half, a wide
Stage Manager window) the newest episode, video or Kalenderwoche, fills the width under the tab
bar with "Abspielen" or "Weiter ab", then shelves scroll sideways: Weiterschauen (started on any
device, the last watched first), Videos and Kalenderwochen with "Alle". The rooms are not on it; they live in the Foyer tab
(Thorsten, 2026-12-10; `OneMediathekView.swift`, `Mediathek.swift`). A compact window and every iPhone
keep the cover flow hub: shelves squeezed into a third of the screen read worse than the iPhone
screen. In a regular-width iPad window the mini player is a card of 400 pt in the bottom trailing corner, since the iPad's
tab bar stands at the top. `MediathekUITests` runs on an iPad simulator only.

**"Weiter ab" follows the account** (infra ADR-0001, Thorsten 2026-12-06, replacing the
device-only rule of 2026-11-19). `PlaybackProgress` keeps each episode's place on the device,
which every screen reads; `ProgressSync` carries it to the progress service on the homeserver,
`/_iphoneblog/v1/progress`, with the Matrix token: `GET ?since=` on launch, on opening #one and
in the foreground, `PUT` of the pending keys every 15 s while playing and at once on pause,
seek, the end, closing and the background; the newer `at` wins. Signed out, or while the
service does not answer, the places stay on the device and go up later. The places, and a
deletion that waits for the service, belong to the account: another one on the device starts
empty and sends neither, and one that comes back gets its places back (`PlaybackProgress.use`,
ios#594). A start counts from
5 s, "Gesehen" from 95 %, as on the web. Ich → #one → "Wiedergabeverlauf löschen" sends
`DELETE`. Card videos in the Blog stay on the device.

**#one: a room bar, variant A.** Under the title "#one" (with the open room's topic) a bar of
chips holds every #one room from the server, each with its unread count, "@" for a mention and
99+ as the cap. A tap opens a room; a swipe scrolls the bar and never changes the room; a hold
with a drag along the bar (the lens, not with Reduce Motion) opens the room under the finger. A
teal dot at the bar's edge marks a room with news out of sight. In an iPad window the back button
stands beside the window's own controls (`clearOfWindowControls`, as on the video page).
The open room sits under the bar and shows no title of its own; the tab opens the last
room read (`Router.currentRoomID`, forgotten on sign-out). The bar's counts and dots are the
way to the next room with news; there is no "Weiter" bar over the room (Thorsten, 2026-11-20).
Above the first unread message a teal
"Neu" divider; when it is out of sight a pill "n neue · zur ersten springen" jumps to it, as on
the web. Bots the server lists (`GET /_iphoneblog/v1/bots`) get their name in the strong teal
and a "Bot" pill with a robot, never by name. A room where members may not post (power levels, as on the
server's read-only #releases) shows "Nur das Team schreibt hier" in place of the composer;
reactions stay open.

**Messages imported from Slack are marked, nothing more.** The Slack history sits in the community's own rooms as their first messages. Each imported message carries `de.iphoneblog.imported` (`source` "slack", `channel`, `ts`) in its content, and its event time is the Slack time. The SDK drops unknown content keys, so `TimelineController` reads the event's JSON once per message and `Shim/ChatImported` keeps the result by event ID. The row then shows a grey "Slack" mark beside the author (not for the listed bots) and the channel ("#macos") after the time. Reactions, replies and threads work as in any room. In search they are labelled "Slack" whether the API sends them as chat hits with `origin` "slack" or under its older type `archive`. The "Slack" scope asks for `types=chat&origin=slack` (hub#50); hits of the older type stay readable while the index moves over.

Authors imported from Slack (user IDs in the `@slack_` namespace) can't be reached: a reply would never get to the real person (hub#51). `Vendor/ElementX/Shim/ImportedAuthor.swift` is the one place that decides who counts; ChatKit and the app both compile it, so it stays internal. Their avatars are black and white with a small Slack badge wherever an avatar shows (`LoadableAvatarImage`, the timeline's initials, the app's `MemberAvatar`). `ChatMentionScope.mayMention` never offers them in the ＠ list, and a pill of one is sent as plain text without a mention; a typed `@slack_…` stays plain text anyway. The profile sheet offers no "Kontaktdaten teilen" for them. The composer says so (hub#52, one shared string, `ImportedAuthor.mentionHint`): under the ＠ list in a room with imported authors, and above the send button when the text names one anyway. A pasted link to one is sent as plain text too (`ImportedAuthor.plainMentions`), and no imported author is ever in `m.mentions`. Threads under imported posts stay open; the posts get no lock and no notice.

**A card of "Aufholen" draws its posts as their room does, without a timeline** (hub#250, hub#238). The stack fetches events itself, so looking at a card sends no receipt. `Vendor/ElementX/Shim/ChatPost.swift` takes it from there: the event's content becomes the SDK's message type, the room's `RoomTimelineItemFactory` reads it, and the room's own views draw it (formatted text, mentions, quotes, pictures sent together). There is no second HTML conversion. A picture takes its place, at most 240 × 180 pt, before it loads; videos and files stay a word. Names of people mentioned are asked for before a card shows. Left out on a card: link previews, reactions, and a tap on a picture.

**Für dich: what concerns me, in one list.** Mentions of me (@me, @room, replies to my
messages), threads I take part in with new replies (#one and the Blog's discussions), and the
#one rooms with unread messages on top of "Alles"; "Alles · Erwähnungen · Threads"; newest
first; rows with the sender's picture and plain previews (`MemberAvatar`, `PushText.plain`). "Alle
gelesen" clears exactly what the filter shows; a long press on the tab clears everything, with a
haptic, while the badge shows something. Threads come from ChatKit's thread lists
(`ChatKitSession.involvedThreads`); their "new" follows this account's read receipts, as the
Threads list's does. A row is a preview: it reads nothing until it is opened (hub#54).
What a row opens (a thread, an article's discussion, a room at a mention, a room with news)
goes on top of the list (`Router.places.forYouPath`), so back and the edge swipe return to the list at
the same place (issue 214); a push or a link still opens the place in its own tab.
Every way into the chat (a link, a mention, a search hit, a push, a row) names a `Router.Place`
(room, message, thread, discussion) and calls `Router.open(_:from:)`, whose table says where each
lands by origin and layout; `RouterPlacesTests` holds it. All stacks and selections are one value,
`Router.places`, which a sign-out resets in one assignment.

**One list of blocked people** (ios#609). `BlockedPeople` holds the account's ignore list, from the
device at the start and from the sync after it (before anything is counted the server says it once,
asked or with the first news, for a block made elsewhere while the app was closed, ios#625; the SDK's
listener opens with an empty list at every start, which is nobody's word), and tells
every place each change once: the comments
under articles (`DiscussionStore`), the conversations, "Für dich", "Aufholen", and through
`ChatKitBlocked` the dots, the cards and "Threads". So a block or an unblock on another device
shows here without a restart. Each place first leaves the person out of what it has. Then it asks
the server again where the answer depends on the list: Synapse leaves ignored people out of a
thread's replies, its count and the room's list of threads. An open card of "Aufholen" with nothing
new left goes from the stack; nothing counts as read because of a block.

**Threads work as in Slack.** Under a message with replies, a row shows up to three people who
wrote in the thread, the newest first and who started it last (`ChatThreadFaces`, as the web chat),
"n Antworten" in teal and when the last reply came; unread replies make it bold with a dot. A
tap on a message opens its thread, also to start one (links, mentions and pictures keep their
own tap), and the long-press menu offers "Im Thread antworten" first. The visible way in is the
web's hover bar cut to a phone: on a sender's first message, the name line ends in a reaction
button and a thread button (`row-thread`), in that order; the thread button opens the thread
with the keyboard up (`ChatReplyRequests`), a tap on the message opens it to read. Counts come from the server's thread relations (`ChatThreadActivity`): the SDK's
timeline summary and thread list counted 3 and 9 for a thread with 6 replies. A message whose
thread the SDK does not report takes its card from the server's list of the channel's threads
(`ChatThreadRoots`, hub#198): the SDK stores messages without the server's note about their
thread, so after the app's next start most cards were gone. `GET /rooms/{room}/threads?limit=100`
runs once the channel shows messages, one page and then older ones as far back as the reader
scrolls (at most 20 pages per start), again after 5 minutes for the news and after a day in
full; never per message. A page is about 1 KB per thread, a sixth of that compressed. The list
is kept on the device per account (without a connection the count is the last known one) and
forgotten at sign-out. Cards that come late leave the reader's top message where it is, like
every other row that changes its height, comes or goes (`Shim/ChatPlace.swift`): the timeline's
table looks after each layout whether the message has moved, and puts the list back before a frame
shows it, at most four times per layout. It holds nothing at the newest messages, while the list
moves, and while a jump holds its own message. One message counts at the newest ones too: the first
new one, where the room opened on it. Cards that come late push it up to its place under the bar and
no further, then the list leaves its end; a new message may push it out (ios#632). Every change of the rows goes through
`ChatPlace.rowsChange`; a change made past it is taken for a move by the reader. A new message slides
in only at the newest messages: while a place is held the table would slide rows that come on screen
over the ones that stand (ios#566). One case is left
as it is: nothing is held within 80 points of the end, so when a banner or the composer moves the
end away and a row changes in the very same turn, that one change can still move the reader. Unread is what
this account's read receipts leave unread, on any device and on the web (`ReadState`,
hub#54): opening a thread reads nothing by itself, the receipts its timeline sends for the
replies on screen do. Never "opened on this device", which the web cannot see. The receipts
are cached on the device per account and forgotten at sign-out (ios#378). A thread in the
Foyer's side column on iPad counts as on screen (ios#377). "Gelesen" sends its receipt through the SDK and takes it back, with a notice,
when the server did not get it (ios#379). Not built: "Auch an #one senden" (Matrix has no event that is
both a thread reply and a channel message; it would take two events), push for replies in
threads you are in without a mention (Synapse sends none), and thread rows in the Blog tab,
which shows the website.

**A token error is checked before it signs anyone out.** MAS's access tokens live minutes;
the SDK refreshes them, our own HTTP calls do not, and when the SDK's refresh hits a restarting
MAS (502, 503, reset, timeout) it reports the same "unknown token" as a revoked session. So
`AuthGuard` checks every such report: one SDK request (refreshing on the way), then whoami. The
session ends only when MAS refuses the refresh token (invalid_grant) or the server refuses the
token three times in a row while MAS answers; anything else keeps the session and checks again
after 2, 4, 8 … 60 s. Our own calls retry once after a successful check.
The website's routes (episodes, video feed, Blog files), the playback progress and the profile
picture's upload use the same check (`TokenRetry`): a 401
whose refresh got no answer is a lost connection, never "signed out" (ios#579). Every hand-built Matrix
call (the app's `ChatSession.api` and `.call`, ChatKit's thread list and read start, the
notification extension) goes through one helper, `MatrixREST` (ios#399): it writes IDs into the
path, adds the token and returns that call's own status; ChatKit's calls do not retry yet. Concurrent errors
share one check, so at most one refresh; a 401 for a request sent before the latest refresh,
and refusals counted before it, never count. The app restores its session once per process: a
second restore after iOS rebuilt the scene ran two clients that refreshed the same token 45 ms
apart, which MAS treats as reuse and answers by revoking the session (Alex's logouts,
2026-11-17).
**Where a room opens.** The reading position is this account's read receipt (ios#416), so it is
the same on every device and in the web chat: a room opens with the first message of someone
else after the newest of its receipts (main or unthreaded, public or private) on top, with "Zum
Ende springen"; with nothing unread, at the end. The room screen asks the server before it opens
(Shim `ChatReadStart`: the SDK's receipts, then `/context` on the receipt, at most 5 s behind the
room's spinner, else the end; 2 s was too short on a slow network, ios#535); a thread takes its first new reply from `ChatThreadActivity` by the same receipts. Scrolling
back and leaving is not remembered, since a receipt never moves back. Until ios#416 the position
was the message at the top of the screen, kept on the device only (`ChatReadPositions`, removed
with its UserDefaults keys).

**A jump to one message** (hub#164: a search hit, a quote, a link, a notification, a mention)
puts it in the middle of what the reader sees, one taller than that from its top edge, and
lights it up once when the table has arrived (Shim `ChatJump`). The first unread message a room
or thread opens on is no jump and goes to the top. Element X puts a message at the bottom edge,
because the middle gave a small bump: rows on the way get their real heights only when they
appear. The table therefore goes there in one step first, which measures the rows, then glides
over measured rows only, and for 1.5 s keeps the message in the middle while heights around it
still change. With Reduce Motion there is no glide; the light, a fade, stays. A timeline built
around the message can come after the jump has landed, or be emptied and filled again: the table
then goes back to the message, unless the reader has moved the list (ios#555).

While the room's first messages load, the loading sign stands in the middle of the part still empty
(Shim `ChatFirstPage`); once they fill half the room, it is the row above the oldest message. As that
row alone it sat right above the composer in an empty room, where nobody saw it (hub#151).

**A room that shows no message says so** (Shim `ChatEmptyRoom`, hub#251). Once a room in front has
rested for five seconds without a loading sign and no message is drawn between its bars, it says "Hier
werden gerade keine Nachrichten angezeigt." and offers "Neu laden". Drawn means: a message's row lies
there, is not see-through, and once per open room a picture of the screen shows more than one colour. A
room nobody wrote in says "Noch keine Nachrichten", without a button; the SDK's "start reached" is not
enough for that, the marks and the room list must know of no message either. The app repairs nothing by
itself, since that would hide the fault. "Neu laden" lays the list out anew at its newest message, and if
that shows nothing it asks the server for the newest message and shows the timeline around it; that one
then does not go live by itself. `ChatDisplayLog` keeps the last 50 lines on the device: how the list
stood before, what helped, the app, the system, the model, the text size and whether "Transparenz
reduzieren" is on (no other accessibility setting), never a text, a name or an ID. Ich › Über die App ›
"Protokoll teilen" shows the whole log, and it leaves the device only through the share sheet.

**The Neu divider.** A room shows "Neu" above the first message after the reader's
`m.fully_read`, which moves only when the reader leaves the room (Shim `ChatScreens`,
`moveFullyRead`). The SDK draws its read marker only when that event came with the room's first
events (about 20), so a reader with more unread, or a room the app had cached before opening,
got no divider (measured 2026-11-21: 30 new messages, no divider in 6 of 8 local attempts and
every CI attempt). The timeline controller therefore places the divider itself when the SDK sent
none: after the read-position event, once it is loaded and a message from someone else follows
(patch to `TimelineController`). Rejected: a larger room subscription window, which only moves
the limit.

**Mentions turn read when seen, "read up to here".** Opening a mention's thread or room marks
it read, without "Alle als gelesen": the timeline sends a read receipt for the newest message
on screen (Element X), and every mention up to it counts as read, in rooms and in threads
(Thorsten's decision A, 2026-11-17, as Element and the web chat do). Read or not comes from the
account's own receipts (`ReadState`): a receipt of the mention's thread, or of the room's
timeline for a room message, or an unthreaded one, at an event no older than it.
Synapse's own `read` flag in /notifications is not used: it takes one receipt row per room,
whichever the database returns last, of any thread. "Alle als gelesen" sends one receipt per
thread and per room timeline on the newest listed mention, and says when one fails.

**One receipt lookup: `ReadState`** (`Vendor/ElementX/Shim/ReadState.swift`, ios#412). It answers
"read up to here" per room timeline and per thread, `(room, thread) → time of the newest message
read`, for @Mentions, Für dich, the Threads list, its badge and the thread rows; nothing else
compares receipts. Three things feed it: the receipts the sync has brought (the SDK's store, read
by `refresh`, which never moves a mark back), every receipt this device sends, applied before the
server answers (`sending`: the timelines, "Gelesen", "Alle gelesen", the unthreaded catch-up), and
a receipt that failed, which puts the mark back (`failed`; with a notice when the reader asked for
it). Lists follow its `revision`, so a badge drops the moment a receipt goes out, without the
timed reloads the mentions had (1 s and 3 s after every receipt). The marks are cached on disk per
account and forgotten at sign-out.

**Messages the SDK does not count, or counts though they are read** (`HiddenNews`, hub#148). The
SDK's room list syncs only each room's newest event; when that is a reaction, an edit or a thread
reply, it counts 0 unread, whatever came before. When the app was open and saw the messages
arrive, the SDK has a count for such a room, but passes over a receipt on a thread reply: a room
read elsewhere kept its mark. So for every room whose newest event is no room message (named by
the answer the server's counts come from anyway) the app asks the server for the latest 100 events
and this account's receipts, three rooms at a time, once per newest event, after the list is on
screen. The newest receipt decides, on a thread reply too, and the answer goes before the SDK's
count until something newer arrives in the room. Without a receipt among those events, or without
an answer, the SDK's count stands; a request that failed is sent again with the next counts. The
SDK's `enableAutomaticBackPagination` stays off: it passes over receipts on thread replies and
marked rooms read to the end.

**A room read to its end also gets an unthreaded receipt.** The timelines send threaded
receipts only ("main" and one per thread), but the Rust SDK counts a room's unread messages from
the main and unthreaded receipts, so thread replies kept a room's badge at 1 while the server
had 0 (Alex's #entertainment, 2026-11-17). When the room's timeline has shown its newest
message, an unthreaded receipt goes on the room's newest event (`ChatSession+Receipts.swift`),
hidden ones included: a room push rule "notify" counts redactions, reactions and edits that no
timeline shows, so no receipt ever reached them (Philip's #bugs, 2026-11-18). The main receipt
follows to the newest of those the server files under "main" (never a thread's reaction, which
the server refuses). Neither passes a message or thread reply not yet seen, and the unthreaded
one waits while a thread mention in the room is unread, because it would mark that mention read. The badge
does not take the server's counts instead: they follow push rules, and the app turns
`.m.rule.message` off for members who want no message pushes.

**An invitation does not count as something new** (ios#571). For Synapse it is a notification of
the room, and in a room this account never read, the push's number and, once summed, the room's
own count hold it. The app leaves one private unthreaded receipt on this account's join
(`InviteReceipts`), where Synapse starts to count in a room without one and where the marks start
too, so nothing after the join is read. It goes out once per room, after the marks' first requests.
Synapse says what came before the join only with a timeline event, not with the room's state: with
more posts since than the marks load first, one `/context` request asks for it.
Where posts came before it, a second one follows after Synapse's next summing: Synapse keeps the
count it gave out until the room's next post or receipt. While the app is closed after the join, the
icon keeps the push's number until the app has run once.

**A new name or picture is not a join** (ios#599). Both are member events, and nothing from before the
join counts as new. Synapse says what was before such an event only for one of the timeline; for an
older one, from the room's state, just that something was (`replaces_state` without `prev_content`).
`ChatNewsFeed` takes that one for the join for the time being (`wasInvited` nil) and asks (`/context`,
which does say it) only where the answer decides something: not everything up to that event is read.
The answer never changes, so the device keeps it per member event (`chatkit.joins`) until sign-out.

**"Keine Verbindung" stands above the input field** (ios#610). In a room, a thread and an article's
discussion the banner is part of the composer's block (`ChatComposerNoticePlace`,
`Vendor/ElementX/Shim/ChatComposerNotice.swift`), whose measured height is the timeline's bottom inset: the
newest message stays in sight above it, and the text of a reader further up does not move. A post under the banner is not on screen and
stays new; when the banner goes, `ChatVisit` looks again. The banner never slides: on its way in "Nochmal" passed over the
send button and took its tap. The app hands the view in (`ChatComposerNotice.view`); while such a field is on screen `MainView` shows no banner above the tab
bar. On the iPad a thread beside its room has the banner, the room does not (`chatNoticeIsBeside`).

**A thread says that the server refuses its older replies** (ios#640). "Ältere Antworten fehlen noch" with
"Nochmal" stands above the first reply after the gap (`ChatMissingRepliesLine`,
`Vendor/ElementX/Shim/ChatMissingReplies.swift`), only when replies are missing there and a request for them
has failed: a slow answer shows nothing. "Nochmal" asks at once and is off while the server is asked; the
app's own tries go on, and the line goes with the answer. It changes nothing about what counts as read.
Often only the newest reply is filled in, because the list of threads names it. Whether others are missing
before it then says that list's count (`ChatNews.Thread.Counted`); without a count that settles it there is no line.

**The timeline shows no one else's read receipts:** no avatars under the newest message and no
"Gelesen von" (Philip, 2026-11-20; the website shows none). The app's own receipts go out as
before, public: Element X ties both to `sharePresence`, so only the display is cut
(`TimelineViewModel`, patch).

**A reply in a thread shows while it is sent, by the SDK's own local echo.** Until 2026-12 the app kept
its own rows for thread replies on their way (#88), because the SDK's thread timeline showed none. The
SDK echoes in threads now (26.12.11): measured with the test server paused at each send, its echo shows
0.3–0.6 s after Send and stays, as sending, until the server answers; plain, mention, quote-reply and
media alike. The app's rows went (ios#528); sending, failed with Erneut senden, and remove are the SDK's.

**What is written while the connection drops goes out once it is back.** After a network failure the SDK
keeps the message and switches its room's sending off, for every later message too, until the app
switches it on again. `SendQueueKeeper` does so when the network or the app is back or the sync has run
for two seconds, at every start, with the next message, and else after 2, 4, 8 … 60 s. Until then the
message shows as being sent, not as sent. One the server refused is not tried again (ios#606).

**A message the server refuses says so.** Element X's failure sign sits in the bubble our rows do not
have, so a refused message looked sent. The row shows "Senden fehlgeschlagen" under it
(`ChatSendFailedMark`); a tap opens Element X's own choice, "Erneut versuchen" and "Nachricht
entfernen", and a refused reply is not in the thread's number (ios#530). The choice gives the reason in our
words, never the server's: those go to the log (`ChatSendFailure.explain`).

**An emoji by its code.** After ":" and two small letters the composer's ＠ list offers up to six
emoji; a whole code, `:sweat_smile:`, becomes its emoji at the typed closing colon (hub#147). The rules
and their order are the web chat's (`src/emojicode.ts` there), in `Vendor/ElementX/Shim/EmojiCodes.swift`,
tested with the same cases in `EmojiCodesTests`; the codes are those of the emoji picker's data, no list
of our own. Code, links, times and smileys stay as typed, and so does a pasted code. Two things
the web does not need: a capital the keyboard writes at the start of a sentence counts as small, and
autocorrection leaves a code alone. The composer with text formatting on has no codes.

**A thread opens only on its root.** A thread timeline built on a reply's ID sends receipts
naming that reply as the thread, and Synapse refuses each with 400 (Alex's #bugs, 2026-11-17).
`ResolvedThreadScreen` asks the server first and moves the route to the real root.

**Contact details go by mail, not into the chat.** A tap on a name, an avatar or a mention
opens the person's profile; a long press on a name or avatar opens "Kontaktdaten teilen" at
once. Members choose their email address and/or a phone number, see who gets it and a warning, and
confirm by name; the chat server mails the recipient (`ContactShare`; contract in infra's
docs/matrix.md, "Sharing contact details"). The address is the blog account's, held by the
server, or another one typed here ("Andere Adresse", hub#163), and then the mail says so. **Another
address is offered only when the server's GET says `custom_email: true`:** an older server ignores
it and mails the account's address without an error. The number and the other address of the last
share are filled in next time, with the switches off. They are kept per account in this device's
keychain only (`RememberedContacts`: not in iCloud or a backup, in a keychain group the extensions
don't have) and deleted on sign-out, which deleting the account also does. The server stores
neither. Not offered with oneself or the room bot. A message with an email address or a
phone number asks first (`ChatContactWarning`); the server stores email addresses in messages
masked.

**Message links on our own domain.** "Link kopieren" copies and "Link teilen" shares (system
share sheet) `https://ipho.fi/r/<room>/$<event>` in the live app (ios#429; beta writes
`https://chat.beta.iphoneblog.de/r/…`, both from `CHAT_LINK_URL` in brand.env), where `<room>` is the room alias's
localpart (`one-chat`), else the percent-encoded room ID (`ChatLink`; every segment encoded but
`A-Za-z0-9 - . _ ~ $`). Both are in a message's menu and in a thread row's long-press menu in
the Threads list. The web chat at that address copies and routes the same form (web
`messagePath`, #287 and web #111), so a link works without the app; with the app installed, iOS
hands it over as a universal link (`applinks:chat.iphoneblog.de`; the chat server's
apple-app-site-association names the app for `/r/*`, and for `/` with a fragment, the older form
`/#/<room>/$<event>` that the app still opens). The live app also opens, and writes, the same path on the
permanent link domain, `https://ipho.fi/r/<room>/$<event>` (hub#107, `applinks:ipho.fi`,
`CHAT_LINK_URL` in brand.env): ipho.fi redirects `/r/*` to the web chat, today
chat.iphoneblog.de, later www.iphoneblog.de, so such a link never changes. The link names
no thread: the opener reads the event and opens its thread if it replies in one, else the room
scrolled to the message, so a link stays right when a message moves into a thread. A message in the Blog room, root or reply,
opens its Beitragsdiskussion. The app also reads the path form `/r/<room>/$<event>` agreed with the
web for later; both apps write it only after the AASA names `/r/*`, which waits for a release
that reads it (web #80). A room the member cannot open shows a notice. Signed out, the web
chat opens in a sheet. matrix.to links to rooms and messages open the same way. A
matrix.to link to a person (`matrix.to/#/@user:server`) opens their profile in the app, in a room
or a thread, never the browser (`ChatLink.userID`, `AppModel.open`); signed out it opens the
browser, since a profile needs a session. The thread screen does not yet scroll to the reply.

**Pushes for mentions, not for every message.** At an account's first sign-in the app turns the
default underride `.m.rule.message` off, once, marked in account data
(`de.iphoneblog.push_defaults`) so a later choice stays: every message then only counts towards
the badge, while @mentions (a reply to one's own message carries one) and new articles push.
Under Ich › Mitteilungen each #one room has "Alle / Nur Erwähnungen / Aus" as a room rule on top. Later: pushes
for replies in threads one takes part in need thread subscriptions (MSC4306), experimental and
off on the server.

**Direct messages** (hub#234, "Erst fragen"; `App/Sources/DirectMessages`). A member asks another one
with one sentence from their profile: an ordinary Matrix invitation, the sentence its reason, whose room's
creation event the server marks. Only a yes makes it a conversation. A no is hidden on this account's own
devices (`de.iphoneblog.dm_seen`), never a leave, which the other one would see. They stand under "Direkt" with the requests on top: a tile in #one, in the
iPad's wide layout a row in the Foyer's sidebar above the rooms (`Router.hasDirects`). Both open the same list, with what a
row of it opened on top; turning the window moves that from one to the other. A waiting request also puts a dot on the tab, "one"
or "Foyer". "Neue Nachricht" over the list
(`NewMessageSheet`) finds a person with the member search; a hit opens the request, or the conversation there is. An
unread conversation also has one row in Für dich, whose number the tile only repeats. They are never in
Aufholen, Threads or the search. All calls are in `DirectMessagesServer`. Both apps have the feature built in, and
show nothing of it until the server says it is on for this account; they ask at every start and then once a day. `DIRECT_MESSAGES` in `brand/`
is a compile condition: a build with "off" has `DirectMessagesOff` in their place, and `scripts/check-direct-messages.sh` checks either. Other direct rooms
stay out of #one, Threads and Für dich.

**The green dot** (hub#237; `App/Sources/Active`). A dot at the bottom right of a person's picture says that
they are active right now: at messages, on the profile sheet and in "Direkt". Nobody else has a sign, a grey
one neither. The rules are the server's (infra `docs/presence.md`): who has the dot, and who sees whose.
`ActivePeople` asks for one's own presence first, and only the server's own word in that answer is a yes.
Without it there is no dot, no "Zeigen, wenn ich aktiv bin" (Ich › Privatsphäre) and no request but that
question, once an hour. With it the app sends a short `/sync` once a minute that carries nothing but presence
and says that this account is active, because the sliding sync has no presence. It does so only in front and
in use: behind, or ten minutes after the last touch or key (`ActiveUse`), it says once that it is gone and
asks nothing more. The pushes' `/sync` (`ReadPushCounts`) says `set_presence=offline`, for without a word
Synapse takes it for somebody who is there. **A dot that comes or goes moves nothing**: every person is an
observed object of their own (`ChatActive`), only the overlay on the picture reads it, and it takes no room.

**One search for blog and #one** (ADR-0010 in the WordPress repository, Thorsten 2026-11-21).
The magnifier in the Blog tab's bar and on the #one hub opens one search as a sheet:
`GET <homeserver>/_iphoneblog/v1/search` with the Matrix token when signed in, none when not; the
server decides from the token what the reader may see, the app keeps no rights of its own. It
searches as you type, 120 ms after the last keystroke, from two letters; a new keystroke
cancels the request in flight and drops its answer (`SiteSearchModel`). One mixed list in the
server's order, each hit with its type badge (coral only for #one, the colour rule), and the
chips Alle · Beiträge · Medien · Links · Foyer with the server's counts; Foyer holds the Blog's
discussions too. The snippet's `<mark>` becomes teal semibold text; the answer is decoded and
every row's text built off the main thread, so scrolling only lays out (`SiteSearchPage.prepare`,
`testScrollSearch`). A 401 refreshes the token once, then searches as anonymous. A tap closes
the sheet and opens the hit where it lives (`Router.target(for:chat:)`): a post or #one post in
the Blog tab's web view (www's address moved to the blog the tab shows), a video passage on the
episode's page playing from `t` (for #one members; others get the article at `?t=`), a chat
message in its room scrolled to it or its thread, a discussion reply in the article's discussion,
a link as `LinkOpener` says. The sheet keeps its query and hits for the next time it opens. Under a hit,
"und 3 weitere Antworten" (chat, discussion) or "und 1 weitere Stelle" (video) counts the other
matches in its group (`more`). In Alle a post merged with its own video and discussion carries
two teal lines, "Im Video ab 12:34" and "3 Antworten in der Diskussion"; each opens like a video
or discussion hit, the discussion by the article's root (`discussion.thread_root`).

**Mitglieder, the search's last chip** (hub#206; the row fades out where it goes on past the screen): a #one member finds another by name, from three
letters on, 300 ms after the last keystroke. It asks the chat server's user directory
(`POST /_matrix/client/v3/user_directory/search`, `MemberSearch`), not the search API. There is no
list, no suggestion and no total. The server answers #one members only, with #one members only, and leaves out who does not want to
be found, the reader, people they blocked, bots, deleted accounts and authors imported from Slack;
the app leaves out the same people it knows, so a block shows at once. The ＠ suggestions come from
the room's members and stay as they are.
**Only where the server says that these rules hold** (`"de.iphoneblog.member_search": true` in its answers):
without them Matrix's own search would find people who do not want to be found. The app asks at every
start with a search for nothing (`ServerOffer`) and keeps no answer. Until a clear yes, and after a
no, an error or an answer it does not know, there is no filter, no switch under Privatsphäre and no "Neue
Nachricht", and no name goes out. An answer to a search without the word shows nobody and takes all three away.
A tap opens the profile. "In der Mitgliedersuche erscheinen" under Ich › Privatsphäre is the
account data entry `de.iphoneblog.member_search`, `{"listed": false}`; no entry means listed
(`AccountSwitch`). The app only writes it, the server enforces it.

**One person's messages** (hub#236; `PersonPosts`). "Beiträge" in a person's profile lists what they wrote, newest first,
20 at a time, as the search's rows; a tap closes the profile and opens the message as a hit of the search
does. `POST <homeserver>/_iphoneblog/v1/search/person` with the Matrix token, never without one; the person
stands in the body, not in the address, and in no log. `next` goes back as `before`, unchanged. Whose
messages a reader sees is the server's business, and an empty answer does not say why: "Keine Beiträge".
**Only where the server has it**: the app asks at the start and then once a day, about the reader
(`ServerOffer`). Until a yes, and after a no, there is no row and no switch; an error keeps what
was known since the start. People from the old Slack, deleted accounts, bots and whoever the reader blocked
have no row. "Meine Beiträge im Profil zeigen" under Ich › Privatsphäre is the account data entry
`de.iphoneblog.profile_posts`, `{"show": false}`; no entry means on. Turned off, one's own list is
empty too, and the app says that it is off.

**Search in a room is Matrix's own.** The magnifier in the open room sends `POST /_matrix/client/v3/search`
(room_events, in every #one room or, with the chip, only the open one; newest first,
`next_batch` paging); the rooms are
unencrypted, so Synapse can read them, and there is no index of our own. A hit shows sender,
time and the words marked; a thread reply opens its thread, a channel message scrolls the
channel to it (`ChatKitSession.focus`, Element X's focus on an event). Synapse stems in English
only, hard-coded in its source, so German inflections may not match; the empty state suggests
the word stem.

**Tab badges come from the server's counts.** The SDK counts a room's unread mentions in the
last few events it holds, so a mention with six or more messages after it dropped out. A room's
mention count is the larger of the SDK's and the server's notification list (the one Für dich
reads); `ChatSession` puts the #one and Für dich badges on `Router`, which `MainView`
observes. Für dich's number is the server's (`ForYouBadge`), each place by the step it has now
(`ForYouSteps`): on Folgen its `notification_count`, on Normal and Stumm its `highlight_count`,
and the list leaves out what has no highlight there. The numbers on places on Folgen come from the
same answer; `CountsAsk` asks for it about a second after something moved, once for all of it. iOS 26's tab bar does not expose badges
to accessibility, so the sign-in test checks the counts and `BadgesUITests` keeps a screenshot.

**Members read #one articles in the Blog tab.** Once the page shows a blog page, a signed-in
app asks WordPress for a one-time sign-in address (`POST /wp-json/iphoneblog/v1/chat/web-login`
with the Matrix access token, iphoneblog-wordpress PR #276) and opens it; WordPress sets its
cookie (14 days, read-only) and returns to the page. The request is a `fetch` from inside the
web view, because on beta only the web view holds the staff gate's cookie, and it runs in its
own JavaScript world, so the blog's scripts never see the token. Asked once per app start and
person; a 401 refreshes the token and asks once more; a used link (410) asks once more. Only
tokens of the app's static MAS client count, so sign-in must use that fixed client id.
Signing out removes WordPress's cookies from the web view.

**Mentions from the server.** Für dich lists `GET /notifications?only=highlight`: the server
already decides what mentions me (read state: see "read up to here" above). The push switches
on Ich are server push rules for the same reason: "Neue Artikel" is an override rule
(`de.iphoneblog.new_articles`) on events in the Blog room that carry the bot's
`de.iphoneblog.article` field, while the Blog room itself stays on mentions only, so replies
under articles do not ring. The bot announces an article with a mention of the whole room, so "off"
needs a rule as well: `de.iphoneblog.no_new_articles`, the same conditions without an action, stays
below the first one for good (hub#279). Without it Matrix's default rule for "@alle" took the article.
The app writes it, and the Blog room's own quiet rule, only once the article's rule was set for the
account: the silence alone means "switched off", on the next device as well.

**Stumm, Normal, Folgen** (concept "Punkt, Zahl, Stumm", Thorsten, 2026-12-24). Every room and
every thread has this one choice; without one it is on Normal. `ChatSteps` in ChatKit holds what
the account chose and says which step counts: a muted room mutes its threads too, until the reader
picks another step on one; following a room covers its own messages only. It is set in a room's
long press (on the iPad also with a swipe in the Foyer), a thread's long press (in "Threads" and
on its card in the room), swipe and menu (…), and for the rooms under Ich › Mitteilungen. A
thread's menu and header say "Stumm durch den Raum" when the silence comes from there. "Threads"
leaves a muted room's threads out and folds a thread muted by itself away at its end; a mention
brings either back. A thread set to Stumm loses its pin, "Rückgängig" brings it back at its old
place. Until the settings are read, every control is greyed out. The views never
touch a push rule: they call `ChatSteps.choose`, and the app writes (`actions`). Choosing Stumm
shows a short notice with "Rückgängig" (`ChatStepNotice`). Leaving Stumm first reads what came
meanwhile; "Rückgängig" (`isUndo`) reads nothing: everything is as before the muting (C61).
Stumm also reads a conversation of two. Its dot and number go at once, but the receipt waits until
the notice is gone and the server has the step, because a receipt cannot be taken back. If the app
ends before that, the conversation stays unread on the server.

`StepsModel` (App/Sources/Matrix) is the app's side: it reads the push rules, `de.iphoneblog.steps`
and the hidden list, and writes a choice new before old (`StepRules`, pure and unit-tested).
Today's rules and the hidden list stay the truth, because app 1.1 and the web chat read and write
them; `de.iphoneblog.steps` says only which silent room rules are Stumm and which threads were let
back into a muted room. Before its first change the model saves the account's own rules once in
`de.iphoneblog.steps_backup`. Every read repairs what older versions wrote since (an old "Aus", a
hidden thread with notifications on, "Alle" in the wrong order); "Frühere Einstellungen
wiederherstellen" puts the saved rules back (`StepsMigration.wayBack`). The rule: hub
docs/read-state.md, "The three steps".

**"Threads" is every thread of every room** (Thorsten, 2026-12-24; hub#214), whether the reader
writes there or not. The server lists threads per room only, 5 a page, newest reply first, so
`ChatThreadPager` puts the rooms together: one page per room at the start, and a row shows once no
room could still have a thread above it. Opening the list and "Mehr anzeigen" ask only the rooms
that hold a row back. A room that fails or takes more than 5 s holds nobody up; its threads slot in
when they come. Pinned threads and those with news show however old they are. The order: pinned, a
number, a dot, the rest. The count beside a section waits until every thread is loaded. A thread
started after its room was loaded is missing from the SDK's list; a second, short list of the room
(`ChatThreadNewer`) brings it with one page.
The list's rows are kept on the device per account (`ChatThreadsKept`, ios#596), the 100 newest of
each room among those loaded, and forgotten at sign-out. They stand in for a room whose first page
fails or is overdue, without a mark, because the thread may have been read elsewhere, and only in the list
(not in "Für dich"). The hub's tile stays as long as they name a thread. When the server answers
again, the rooms still missing are asked at once. Without any network (`ChatKitNetwork`) nobody waits
the 5 s. After such a start the first contact also asks `joined_rooms`, once: the SDK does not learn
of a room that ended while the device was away, and the server lists the threads of a room one has left.
The rows of a room without access go, from the device too. Where the device knows none either, the list says
"Keine Verbindung". A
reader who gives their own thread its first name gets it pinned (`ThreadNames.pins`).

**Notifications for one thread** (ios#418, the web's chat-web#128). A thread is not a
notification by default; a mention in it still is. An entry in the
thread's menu (on the iPad inside the thread's card, hub#165) and in the Threads list's row menu
writes an account push rule, so every device and the web follow it. The entry is the choice below;
Folgen writes this rule:

    kind        underride
    rule_id     de.iphoneblog.thread.<room ID>.<root event ID>
    conditions  event_match room_id = <room ID>
                event_match content.m\.relates_to.rel_type = m.thread
                event_match content.m\.relates_to.event_id = <root event ID>
    actions     notify, {set_tweak: sound, value: default}

Off deletes the rule. An underride, not an override: a user's override runs before the server's
own overrides, so on Synapse it took the highlight off a mention in the thread; after them a
mention keeps its highlight, and reactions, edits and notices stay quiet. A room set to "Aus"
(an override) silences its followed threads too. The Blog room has a silent `room` rule of the app's
own, which comes before every underride: there a followed discussion rings only through the two
overrides `StepRules` adds, on the choice and at every start. The app writes that `room` rule itself
(`StepRules.silenceBlog`), because the SDK's `setRoomNotificationMode` also deletes every other rule that names the
room, followed discussions with them (ios#567). The app reads the followed threads back from
the rules' conditions (`NotificationPrefs.followedThreads`), so a rule the web wrote counts.

**Saved videos** ("Gespeichert", hub#153). #one videos and Wochenrückblicke kept for later, a
bookmark and no download, in the account's global account data. The app alone reads and writes
it; the web chat has no videos area (Thorsten, 2026-12-22) and leaves it alone.

    type     de.iphoneblog.saved_videos
    content  { "version": 1,
               "videos": { "<post ID>": { "saved": true, "ts": 1766400000000,
                                          "published": "2026-10-15T13:31:08Z" } } }

- `ts`: when it was saved or removed, whole milliseconds since 1970; a change takes the clock, but
  at least the old `ts` + 1. `published`: the post's time as the episode route writes it; it finds
  an episode behind the loaded pages.
- Two lists are one, video by video: the higher `ts` wins; the same `ts`: removed wins. So a
  removed video stays as `"saved": false`.
- A change reads the server's list, merges and writes; other keys of the content stay. Matrix
  cannot refuse a write over a newer one, so a client keeps its own changes while it runs and
  writes again when the synced list lacks one and has nothing newer for that video.
- At most 300 saved and 100 removed ones; the oldest go. A 301st is refused with a message.
- A higher `version`, or a content that is not this list, shows as empty and is never written over.
  An entry without a boolean `saved` or a whole `ts` is left out.
- Order: `ts`, newest first; the same: the higher post ID first.
- One behind the loaded pages is asked for with `?before=<published + 1 s>`. One the route does not
  list (deleted, or not for this member) is left out and stays stored.

The app reads the list from the SDK's store when Videos or a player shows, never at the start
(`SavedVideos.swift`, `EpisodesModel.locate`).

**The app in the share sheet** (Thorsten, 2026-11-26: "Die app soll unter 'share' auftauchen.
Mit raumauswahl"; content at 22:02: "Webseiten, Bilder, text, links", no videos). A share
extension (`ShareExtension/`, bundle id `<BUNDLE_ID>.share`) takes a web page or link, text and
up to ten pictures, offers the #one rooms the member writes in, preselects the last one shared
to, and posts. The rooms come from the app: after every fresh look at the server it writes
them beside its WarmStart into the app group's defaults (`ShareTargets`, room ids and names
only; forgotten at sign-out). The extension opens the app's store in the app group with the
shared session and `process: "share-extension"` (`ShareSender`), loads only the chosen room
(`RoomLoadSettings.one`) and sends with `Room.sendRaw`, which waits for the server's answer:
the SDK's send queue would still be sending when iOS ends the extension. The events are plain
(`ShareMessage`): an `m.text` with the words and then the link, or one `m.image` per picture
with the words as the first one's caption (MSC2530), so stock Matrix clients show them as any
message. Pictures are written anew at most 2560 px on the long side, upright and without
metadata (no camera location goes along); a GIF stays as it is, a PNG stays a PNG. Signed out,
or with no #one room, the sheet says what to do in the app. The id needs its app group ticked
once by hand (docs/apple-setup.md, step 6).

**Reuse before writing: the SDK's UI layer plus Element X's chat views.** The Matrix engine's
UI layer (`matrix-sdk-ui`, Apache-2.0, inside the Swift bindings) does the chat logic. For the
views we take Element X iOS's timeline, thread and composer code instead of writing our own
(decision 2026-11-14, from the reuse survey `2026-11-14_research-matrix-reuse.md`, option 1).
That code is AGPL-3.0, so this app is AGPL-3.0 too; the repository is public, as AGPL asks.

| Part | From matrix-sdk-ui | From Element X (transplanted, AGPL) | Our own code |
|---|---|---|---|
| Sync | `SyncService` | | start and stop with the app's life cycle |
| Room list | `RoomListService`, filters, diffs, unread and mention counts | | `RoomListModel`, the channel list view (our design) |
| Timeline | `Timeline`: pagination, local echo, send queue, edits, reactions, receipts | `Screens/Timeline` (cells, list, reactions, replies, thread summaries), `Services/Timeline` (SDK wrapper, view items) | adapters, our colours and type, cells we do not want removed; 16 pt between two messages of a group and above a new sender, 4 pt after a paragraph inside a message, a run of blank lines one paragraph, a `<br>` a line break without space (`Shim/ChatParagraphs.swift`, values shared with the web, chat-web PR #23); swipes on a message (`Shim/MessageSwipe.swift`): right as in Apple Mail (hub#145, no setting): a full swipe opens the thread, inside a thread it quotes the message; a short one leaves the row open with "Thread öffnen" and "Zitieren", inside a thread "Zitieren" alone; left the menu with its reactions; across the whole row width (beside a short message too), never within 30 pt of the left edge, where swipe-back lives |
| Threads | thread focus, `ThreadListService`, thread subscriptions | `Screens/ThreadTimelineScreen`, `Screens/RoomThreadListScreen` | the article discussions and the threads in #one |
| Composer | send queue, replies, edits, `Mentions`, markdown to HTML, media upload | the composer, its formatting toolbar (+ › Textformatierung) and mention suggestions from `Screens/RoomScreen`, `Other/Pills` | no polls, no voice messages |
| Media | thumbnails, files, upload with progress | `Screens/FilePreviewScreen`, `Screens/MediaPickerScreen`, `Screens/MediaUploadPreviewScreen`; link previews through Apple's `LPMetadataProvider` (the phone fetches the page, not Synapse's preview_url) | the upload progress bar under a sending photo, video or file (`Shim/ChatUploadProgress.swift`); animated GIFs play from the original and go out unchanged (Element X), with Reduce Motion as their first frame (patch); with a caption, the picture alone gets the rounded corners, so the caption keeps its first letter (patch); Markieren in the upload preview draws on a photo, not a GIF, with PencilKit and sends the marked-up copy (`Shim/ChatMarkup.swift`); "GIFs aus dem Chat" in the + menu of #one rooms and threads, for members, never the Blog room: Beliebt, Neu and a search over the server's library of GIFs posted in #one (gif-library.md, `App/Sources/GIFs`); a tap sends an m.image with the library's mxc, no upload (`Shim/ChatGIFLibrary.swift`, `TimelineController.sendMessageEventContent` patch, behind the posting notice); a long press edits tags or reports; a GIF of one's own that is new to the library asks for tags above the caption, with on-device Vision suggestions, and sends them after the GIF (`Shim/ChatGIFTags.swift`) |
| Design system | | `compound-ios` (needed by the views), recoloured through its override API | our tokens: teal, coral, greys; teal for content outside #one, and inside the #one tab the #one red (#EB686E family) for everything, chat views included, with no teal but the bot marks (Thorsten, 2026-11-20). A bridged trait, `OneTintTrait`, set on the #one tab, turns every teal token red there (the colour rule in `App/Sources/Theme.swift`; it overrides the coral badges and mentions in `design/screens.html`) |
| Push | `NotificationClient` | | extension text, pusher registration, tap routing |
| Sign-in | OAuth 2.0, PKCE, dynamic registration | | one button, `ASWebAuthenticationSession` |

Left out while transplanting: encryption and verification UI, calls, location (it needs a map
provider), pinned messages, analytics and crash reporting. Voice messages and polls from other
clients still show; our app cannot record or create them. Element's name and logo never appear
(trademark). The full list with reasons: `Vendor/ElementX/UPSTREAM.md`.

**Kept apart so it can be re-synced or swapped.** Element X's code is Swift 6 with main-actor
default isolation, so it builds as its own framework, `ChatKit`; the app imports it.

```
Vendor/ElementX/            Element X files (Element's headers kept) and our code around them
  UPSTREAM.md               upstream tag, what is copied and left out, every local edit and why
  paths.txt, patches/       what scripts/sync-elementx.sh copies, and our edits to those files
  ElementX/, compound-ios/  the copy, same relative paths as upstream
  Shim/                     our code in ChatKit: ChatKitSession, room and thread screens, stand-ins
  Adapter/                  our code in the app target: implements ChatScreenProviding
App/Sources/Bridge/         the app's contract: ChatHost (app) and ChatScreenProviding (Vendor)
App/Sources/...             our shell: sign-in, room list, settings, navigation, push
```

- `scripts/sync-elementx.sh <tag>` copies the listed paths from an Element X release into
  `Vendor/ElementX/`, strips SwiftUI previews and mocks, and reapplies
  `Vendor/ElementX/patches/*.patch` (one per upstream file; [elementx-patches.md](elementx-patches.md)
  lists each with its reason). A re-sync is a diff to review; patches that
  no longer fit are merged by hand. We re-sync when a fix we need lands upstream, not on every
  release.
  CI checks that the copy matches tag plus patches.
- Where upstream code names a part we left out, a same-named file in `Shim/` stands in, so the
  upstream file needs no patch.
- Our shell never reaches into Element X's code; it talks to ChatKit only through
  `App/Sources/Bridge/` and `Vendor/ElementX/Adapter/`. Swapping the views for exyte/Chat (MIT)
  later means replacing `Vendor/ElementX/`, not the shell.
- One channel each way (ios#401). ChatKit asks the app through one protocol, `ChatKitHost`
  (`Shim/ChatKit.swift`): a screen's navigation, and the signed-in account's answers (read
  receipts, the composer's GIF and text-only rules, ＠ in discussions, thread names, marks and
  notifications). The adapter starts the account's host in `start(host:)`
  (`ChatKitAccount.start`) and `reset()` ends it, so nothing of a signed-out account answers.
  ChatKit's lookups such as `ChatTextOnly.isTextOnly` or `ChatKitReads.seen` read that host;
  the app sets no closure on them. The app tells ChatKit what changed only through
  `ChatScreenProviding` (bots, thread names, marks, followed threads, pinnable rooms). App-wide
  settings stay set once at launch: the layout rule (`ChatKitLayout.isWide`, ios#389), the link
  "Link kopieren" copies (`ChatKitLinks`) and the start trace; the receipt lookup is
  `ChatKitReadState` (ios#412).
- The SDK pin and the vendored Element X tag move separately. The bump workflow moves the SDK;
  a red build after an SDK bump may need a re-sync of the matching Element X release, which
  pins the same SDK line.

**Deleted accounts** ("Konto löschen", option B; the contract between WordPress, the bot, the
website and this app: the WordPress repository's docs/chat.md). The bot keeps room state
`de.iphoneblog.deleted`: state key "" lists every deleted account, which every view shows as
"Gelöschtes Konto" with the letter avatar, whatever name the old member event carries; a
thread root as state key lists the replies it erased there with their times. An erased message
is redacted with the reason "Account wurde gelöscht" (only the bot may give it) and reads so
in its place. Synapse drops a redacted reply's thread relation, so the thread view (and #two's) puts a
display-only row at each erased reply's time; the public thread file carries such a reply as
`"deleted": true`. Previews and reply quotes get no redaction reason from the SDK: there a
redacted message of a listed account reads "Account wurde gelöscht". A deleted account's ID
never shows (Thorsten, 2026-12-06): every fallback that would print it goes through
`DeletedAccounts.shownName`, mention pills read "@Gelöschtes Konto", and a tap on its name or
avatar opens no profile sheet. The app reads the list
from its rooms after sync starts and again at most every ten minutes
(`Matrix/DeletedAccounts.swift`, `Shim/ChatDeletedAccounts.swift`).

**#two: our own chat views** (Thorsten, 2026-12-04; paused 2026-12-06). The paused code and its
`TWO` compiler flag left main for the branch `two` (#411, 2026-12-19); main is #one alone, on
Element's views. What #two is, how far it got and how to take it up again: docs/two.md.

**Licence.** `LICENSE` is AGPL-3.0. `NOTICE` names Element Creations Ltd and New Vector Ltd
for the files under `Vendor/ElementX/` (their headers stay), and the Apache-2.0 matrix-rust-sdk.
Publishing AGPL code on the App Store under Thorsten's account is a question to settle before
launch, not before TestFlight.

**What the screens offer** (see the design proposal): channel list with unread markers,
channel timeline with thread summaries, a thread view, direct messages, mentions with
@-completion, images (send and view), reactions, a settings screen (name, picture, push,
sign out). Left out: calls, spaces, polls, location, voice messages, encryption UI.

## Following the SDK with near-zero upkeep

The bindings ship about twice a week and change their API often. The app follows them in
small steps, by machine, and a person only looks when something breaks.

1. **Pin.** `project.yml` names one exact SDK version. A build never changes by itself.
2. **Weekly bump.** `.github/workflows/sdk-bump.yml` checks every Monday. If a newer release
   exists it pushes the branch `sdk-bump` with the new pin and builds it. (The organisation
   does not let Actions open pull requests today; the branch build is the signal, and an
   agent opens the pull request.)
3. **Tests decide.** The branch build runs every test: the unit tests, a sign-in test against a
   throwaway Synapse on the runner (sign in, sync, the expected channels appear) and the UI
   tests. Green: an agent merges. Red: `.github/workflows/sdk-report.yml` opens an issue with the
   label `sdk-update`, the version and the run, or adds to the open one; a green branch build
   closes it. The nightly's issue (`build-failure`) is another one. Usually the SDK changed an API
   we use; the compiler error names the line, often a renamed parameter. Our SDK-touching code
   sits in `App/Sources/Matrix/`, so a break stays there.
4. **TestFlight.** A merge to `main` uploads a build (once the account exists); Thorsten,
   Alex and Philip get it on their phones.

Expected effort: most weeks nothing; a red bump an hour of agent time. Weekly steps keep each
API change small, which costs less than a monthly jump over eight releases.

### The test server's Synapse

The UI, sign-in and performance tests run against a throwaway Synapse, one exact version in
`scripts/homeserver.sh` (`synapse_version`). Newer releases can count unread messages, sort threads
or apply push rules in another way, and an old test server would hide that. So **within a week of
each stable release** the session that works on the app then raises the number, never to a release
candidate:

1. Change `synapse_version` in a pull request with the label `full-tests`, so the whole UI suite and
   the sign-in test run against it.
2. A test that turns red shows a real difference. It gets its own issue; the test is not bent to
   pass.
3. Compare that pull request's performance table with the last one on `main`. If the numbers moved,
   write new baselines from runs after the change ([performance.md](performance.md)).

## Build and CI

- `brand.env` holds what both apps share, `brand/beta.env` and `brand/live.env` what makes each
  one (name, icon, bundle id, servers; [releasing.md](releasing.md)). `scripts/configure.sh`
  merges them for the app `IPHONEBLOG_APP` names (beta when unset), writes
  `App/Generated/Brand.swift` and `App/Generated/brand.env` and generates the Xcode project with
  xcodegen; none of it is committed.
- `scripts/build.sh build|test|integration` builds for the arm64 simulator (the SDK ships no
  x86_64 simulator slice), ad-hoc signed.
- **Lowest CPU priority on Thorsten's Mac** (Thorsten, 2026-11-21): `scripts/build.sh` and
  `scripts/perf.sh` start xcodebuild with `nice -n 20` and, every 20 s while it runs, renice
  the test simulator's process tree and the build services to 20 (`scripts/low-priority.sh`);
  not the background QoS class (`taskpolicy -b`), which starved builds on a busy Mac (Thorsten,
  2026-12-06). The performance tests measure at normal priority and say so: perf.sh lowers only
  the build services. GitHub's hosted runners keep normal
  priority; `IPHONEBLOG_PRIORITY=normal` turns it off anywhere.
- CI builds once, then runs the unit, sign-in and UI smoke tests on one simulator for every pull
  request and push; the full UI suite in four shards, balanced by measured test time
  (`scripts/ui-shards.py`), runs on a release tag, nightly on `main` and weekly
  (docs/mac-runner.md, "Smoke and full runs"). It runs on Thorsten's Mac Studio, four runner
  instances under their own user, when it is online and idle and the code is ours; on GitHub's
  hosted `xcode-27` image otherwise: forks, the weekly run, and every fallback
  (docs/mac-runner.md).
- On `main`, TestFlight uploads right after the build, without waiting for the tests; a red test
  holds back the next upload, not the current one (docs/mac-runner.md, "TestFlight"). The beta's
  upload runs on the MacBook Pro while it is online, else on GitHub (Thorsten, 2026-12-04). Pull requests need every shard green.
- One run per branch at a time. A new push to a pull request's branch cancels its older run;
  on `main` a new merge waits for the running build, and GitHub keeps only the newest waiting
  run, so `main` still builds its newest commit next. Cancelling on `main` too stopped every
  2.5-hour build when merges came hourly, and no build reached TestFlight for a day
  (2026-11-20/21).
- TestFlight: `fastlane/Fastfile`, switched on with the repository variable
  `TESTFLIGHT_ENABLED` once the App Store Connect key exists (README).

## Open points

- **CI time.** Decided and built: "Build" builds once, then the full suite runs as four parallel
  UI test shards (`scripts/ui-shards.py`, `build.yml`), each with its own test homeserver; a pull
  request runs the smoke set on one shard. Runners: the Mac Studio and a second Mac, forks and
  overflow on GitHub (docs/mac-runner.md). Measured before the split (2026-11-19, one job, 74 UI
  tests): 87 minutes, and over 120 on busy evenings. A full run is about 62 minutes of Mac
  time, a smoke run about 15 (docs/mac-runner.md, "Smoke and full runs").

- Fonts: the blog uses Foro and Foro Sans, licensed for the web. Using them in the app needs
  an app licence from the foundry; until then the app uses the system font (SF Pro).
- Licence: AGPL-3.0, because of the transplanted Element X views (above). App Store question before launch.
