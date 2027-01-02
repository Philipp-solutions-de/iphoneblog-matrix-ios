# The App Store

What Apple needs before this app goes to the App Store, and where each answer lives. The open
work is the plan https://github.com/Philipp-solutions-de/iphoneblog/issues/5; this page is how things
are. Apple's texts quoted here were read on 2026-11-16.

## The app's own answers

| Apple asks | Answer | Where |
|---|---|---|
| In-app purchase (3.1.1) | None. #one is sold on the website; the app has no price, buy button or link to buy anywhere in its code, and the Blog tab's web view sells nothing (iphoneblog-wordpress `docs/app-view.md`, "No purchase in the app"). A free app beside a paid web service, 3.1.3(f) | review notes |
| User content (1.2) | Report a message or a person (mailed to the moderation contact ao@iphoneblog.de), block a person, in a conversation of two as in every room; no word filter (Thorsten, 2026-11-16: added only if review refuses for its lack) | `App/Sources/Moderation/`, server module (infra) |
| Display name | Ich → Konto → Anzeigename ändern → the website's `/konto/name/`, which holds the name alone. `/konto/` itself, with the subscription, stays closed in the app (3.1.3(f)) | `NameChange.swift`, `BlogLinks.isPurchase`, iphoneblog-wordpress |
| Account deletion (5.1.1(v)) | Ich → Konto → Konto löschen → the website's `/konto/loeschen/` | `AccountDeletionView.swift`, iphoneblog-wordpress |
| Privacy manifest | `PrivacyInfo.xcprivacy` in the app, the notification extension and ChatKit | below |
| Push permission | Asked on the first visit to #one-Chat, after one sentence; not at sign-in | `PushPrimer.swift` |
| Web view | Its main frame stays on iphoneblog.de; other sites open in Safari. The live app has no browser of its own; only the beta app can show other sites in `SFSafariViewController` (hub#190) | `BlogURLPolicy.swift`, `LinkOpener.swift` |
| Store texts, review notes | `fastlane/metadata/` (deliver's layout) | below |

## Privacy manifests

Four files, one per bundle that runs code: `App/Resources/PrivacyInfo.xcprivacy`,
`NotificationExtension/PrivacyInfo.xcprivacy`, `ShareExtension/PrivacyInfo.xcprivacy` and
`Vendor/ElementX/Shim/PrivacyInfo.xcprivacy` (ChatKit). xcodegen adds each to its target's resources by itself.

- **Required reasons**: UserDefaults `CA92.1` (the app's own settings: emoji, read threads, the
  article rule) in the app and ChatKit, `1C8F.1` (the #one rooms the app keeps in the app
  group for the share sheet) in the app and the share extension; file timestamps `C617.1` (files in the app's container
  and app group: the SDK's store, log rotation in `Tracing.swift`) in all four. Nothing reads
  disk space, boot time or the keyboard list. Check again when a package is added or the SDK
  bumped: `grep -rE "UserDefaults|modificationDate|creationDate|systemUptime|volumeAvailableCapacity"`.
- **Tracking**: none, no tracking domains. Element X's PostHog and Sentry are cut
  (`Vendor/ElementX/Shim/Analytics.swift`).
- **Collected** (the app's file only), all linked to the person, for app functionality, none for
  tracking: email address, user ID, messages, photos or videos, audio (voice messages),
  other user content (reactions, reports), product interaction (where a member stopped in a
  #one video or podcast, synced to the server by `ProgressSync.swift`).
- Of the 21 packages only Kingfisher and Mantis ship their own manifest.

## App Privacy labels (App Store Connect → App Privacy)

Enter the same as the manifest: **Data Linked to You**, purpose **App Functionality** only, for

| Category | Type | Why |
|---|---|---|
| Contact Info | Email Address | the account, from iphoneblog.de's sign-in |
| Identifiers | User ID | `@name:iphoneblog.de` and the nickname shown with it; Apple counts a screen name or handle as a user ID |
| User Content | Emails or Text Messages, Photos or Videos, Audio Data, Other User Content | messages, pictures, voice messages, reactions and reports, kept on the chat server |
| Usage Data | Product Interaction | the place a member stopped in a #one video or podcast, kept with the account so another device resumes there; Apple names "saved place in a video or song" as product interaction |

**The rule behind them** (Thorsten, 2026-11-19): we store no personal data beyond the email
address and the nickname, plus what WordPress and Stripe already hold. What members write,
send and react with is kept on the chat server so the conversation can be shown; Apple counts
that as collected, so it is declared.

**Data Used to Track You**: none. **Not collected**: a name (members have a nickname, under User
ID); the phone number of "Kontaktdaten teilen" (`ContactShare.swift`): our server passes it to the
recipient by mail and doesn't store it. The app fills it in next time from this device's keychain
(`RememberedContacts.swift`), and what stays on the device is not collected in Apple's sense. The
same holds for another email address typed there; Email Address is declared anyway. Apple's
optional-disclosure exception is no second argument any more: it wants the sender's account shown
in the form, and the form does not show it while another address is chosen; purchases (Stripe on the website, not in the
app), location, contacts, browsing history, search history (the chat search sends the term to
our server and keeps nothing), other usage data (no analytics or advertising data), and diagnostics: `MetricsReporter` reports only from
TestFlight and Xcode builds, and the labels describe the App Store build. The push token is not a
label type. The blog loads no analytics; articles may embed YouTube, Vimeo or X players, which
are web content, not code in the app. Privacy policy URL `https://www.iphoneblog.de/datenschutz/`.

## Age rating

App Store Connect → App Information → Age Rating. Apple's questionnaire (tiers 4+, 9+, 13+, 16+,
18+) has a list of in-app controls and capabilities, then content questions by frequency.

- **Capabilities**: User-Generated Content and Messaging and Chat: **yes** (both alone give 4+).
  Unrestricted Web Access: **no**, because the live app shows no other website inside itself (yes
  would give 16+): `BlogURLPolicy` keeps the web views on iphoneblog.de, and links to other sites
  open in Safari. The in-app browser (hub#190) is compiled into the beta app only (`BETA_APP`),
  because Apple's text for this question names an embedded browser too. Asked
  whether the App Store rating should be 16+ instead of 13+, Thorsten said on 2026-12-23: "Nein,
  bei 13 bleiben".
  Social Media: **no**: Apple means "a social feed or similar discovery method that visibly spreads
  content to many users"; #one's rooms are a group chat and "Für dich" lists only one's own mentions
  and threads (yes would give 13+ and a Social Media label).
  Advertising, Parental Controls, Age Assurance: **no**.
  What the live app's web views can reach, checked in the code on 2026-12-23: the Blog tab, a post
  from the search and `BlogPageSheet` (rules, Datenschutz, Impressum) send every tap, redirect,
  script and new window off the blog to Safari. An article's embedded player stays in its frame.
  The account page opens in Safari, and its share extension's rules page follows no link. Not a
  page to browse, but shown inside the app: iOS's own preview while a link in those views is
  pressed long.
- **Content** (mature themes, medical or wellness, sexuality or nudity, violence, chance-based
  activities including contests and loot boxes): **none** everywhere; no location sharing (the
  SDK's live location is not offered in the composer).
- **Result**: the answers give 4+; Thorsten raises it to **13+** with "Override to Higher Age
  Rating" (hub docs/app-store/age-rating.md, ios#292): member conversations have no word filter.
  Apple's tiers are 4+, 9+, 13+, 16+ and 18+; there is no 12+.

## Export compliance

The app uses HTTPS, which is exempt, and ships the Matrix SDK's own cryptography (vodozemac:
Curve25519, Ed25519, AES-256, HMAC-SHA-256, HKDF), standard algorithms not provided by iOS.
Thorsten's answer (2026-12-09, ios#292): "Declare."

- **Availability**: Germany, Austria, Switzerland, Finland and the USA (Pricing and
  Availability; the USA added on 2026-12-10, Thorsten: "USA auch"). No France, so no ANSSI
  declaration.
- **App Store Connect**: "Standard encryption algorithms instead of, or in addition to, using
  or accessing the encryption within Apple's operating system"; available in France: no.
- **Extensions**: `scripts/configure.sh` gives the notification and share extensions the same
  keys as the app.
- **The live app** has no `ITSAppUsesNonExemptEncryption` key (`brand/live.env` leaves
  `USES_NON_EXEMPT_ENCRYPTION` unset; `scripts/configure.sh` then deletes the key). Each live
  build shows "Missing Compliance" in App Store Connect, and the answer there is: yes, standard
  encryption algorithms in addition to the OS's; available in France: no. That path needs no
  documents.
  - Why not `true`: `true` without `ITSEncryptionExportComplianceCode` tells Apple an approved
    encryption document exists. For "standard, not France" App Store Connect creates none and
    issues no code (saving that dialog sends nothing), so v1.0.0-rc11's upload failed with
    altool 90592 ("export compliance key value []"). The same case elsewhere:
    [keycard-pal#343](https://github.com/mmlado/keycard-pal/pull/343),
    [s.is#219](https://github.com/Hcagil/s.is/pull/219).
  - Why not `false`: the Matrix SDK ships its own cryptography (vodozemac, rustls, OpenSSL).
  - If App Store Connect ever gives a code, it goes into `EXPORT_COMPLIANCE_CODE` together with
    `USES_NON_EXEMPT_ENCRYPTION="true"`, and live builds stop asking.
  - The beta app still says `false`, so its TestFlight builds reach testers without an answer
    per upload (a separate decision).
- **US**, where the app is offered: nothing to file. A free mass-market app with standard encryption is 5D992.c, and since
  BIS's rule of March 2021 it needs no annual self-classification report.

## The External Link Account Entitlement (one link to #one on the website)

Thorsten (2026-11-17): go for it, as a news publication's reader app; it is how the app may point
to #one without In-App Purchase. Until Apple grants it the app shows no link and no buy prompt
(3.1.3(f)). Apple's terms, read 2026-11-17 on
[Distributing "reader" apps with a link to your website](https://developer.apple.com/support/reader-apps/):

- **Eligible:** apps whose primary functionality is magazines, newspapers, books, audio, music or
  video; people sign in to an account and reach content bought outside the app. Not eligible:
  apps with In-App Purchase on iOS, and real-time person-to-person services.
- **Who and how:** the **Account Holder** only (Thorsten), one request **per bundle id**, through the
  form `developer.apple.com/contact/request/external-link-account/` (behind sign-in; its questions
  are not readable without it).
- **The link:** shown once per screen, the same text wherever it appears; styled as a plain link
  (blue, underlined) that contains the domain; no price and no words about prices; opens a new
  window in the default browser, never a web view; goes to a site we own, with no query
  parameters, no redirect and no landing page in between. The URL goes in `Info.plist` and must
  match the binary App Review got; a new URL means a new submission.
- **The sheet:** before leaving the app, Apple's modal sheet. From iOS 16 it must be the system's,
  through StoreKit's External Link Account API; the app needs iOS 18.5, so always the system
  sheet. The app checks first that the person may make payments.
- **Keys:** entitlement `com.apple.developer.storekit.external-link.account` = true;
  `Info.plist` `SKExternalLinkAccount`, a dictionary of region code to URL with a `*` default
  (https, absolute, no query, at most 1,000 characters).
- **Review:** screenshots of the link and the sheet go into the review notes. No link to buy in
  the store texts: reader apps may link out only from inside the app.
- **Commission and reporting:** Apple's page states none. Secondary sources (2026) say the
  account link itself costs nothing in any storefront, because nothing is sold through it, and
  that the EU's commission applies to out-of-app *offers* under a different entitlement
  (StoreKit External Purchases or Offers, from 2026-10-01), which we do not use. **Unverified
  against Apple's own terms:** the terms Thorsten accepts in the request form are where this is
  settled; he reads the fee and reporting clauses before agreeing.
- **United States:** since May 2025 US apps may link out without the entitlement. We still
  request it, because it covers every storefront.

**Our case for it:** iPhoneBlog.de is a news publication about Apple. The app opens on its
articles, readable without an account; every article has a discussion, which is its comment
section; #one is the publication's paid content (#one articles, videos, the podcast), sold on
the website. The members' room exists to talk about that news, a side effect of the content,
not a product of its own (Thorsten, 2026-11-17). From 1.2 on members can also write to each other in
twos ("Direkt", hub#234), but only once the other one has said yes to a request; that comes with the
membership and is not sold on its own.
**The risk** is that room, and since 1.2 "Direkt" more than the room: Apple's page rules out apps that
"facilitate real-time, person-to-person services" (read 2026-12-27). Its examples are tutoring, medical
consultations, real estate tours and fitness training, services one person gives another, which
messages between members are not. But "there are no direct messages" was the plain answer to that point
until 1.1.1, and it is gone; what is left is that the primary functionality is the publication. So
the request names them. If Apple refuses, the app stays as it is (3.1.3(f), no link).
**A second risk** since 2026-11-21: the developer account is Thorsten's, while the website and
its Stripe account are Alex's, and Apple's terms speak of the developer's own website. The
request says so openly (paragraph "Who publishes"), and Alex's signed authorization is ready if
Apple asks.

### Thorsten's steps (Account Holder)

1. Wait until `de.iphoneblog.app` exists in team W9N692KH39 and the app record exists in App
   Store Connect ([apple-setup.md](apple-setup.md), "The release id replaces the preview").
2. Sign in at developer.apple.com, open the reader-apps page above and follow its link to the
   **External Link Account Entitlement** request form.
3. Choose the app `de.iphoneblog.app`. Paste the answers below. Where the form asks something
   they do not cover, answer it in the form and add the answer here.
4. Read the terms before agreeing: **the clauses on commission, reporting and storefronts.**
5. Apple answers by mail. If granted, add the entitlement to the app id and the provisioning
   profile; the app gets the link (below) in the next build, with screenshots of link and sheet
   in the review notes.

### The request text (English, to paste)

> **About the app.** iPhoneBlog is the app of iPhoneBlog.de, an independent German news
> publication about Apple, the iPhone and the App Store, published since [YEAR, Alex tells Thorsten].
> The app's primary functionality is the publication itself: every article, readable without an
> account, as on the website. Each article has a discussion section where readers comment on it.
>
> **Content type.** Newspapers and magazines: a news publication.
>
> **What is bought outside the app.** #one, the publication's paid content: #one articles,
> videos and the podcast. Members can also talk about the news in a members' discussion room
> that comes with it, and write to each other in twos once the other member has agreed to it. Neither is
> sold separately, and the app has no way to offer or pay for a service between members. Readers buy and manage #one
> only on the publication's website, iphoneblog.de, paid through Stripe. Members sign in to the app with the
> same iphoneblog.de account to reach what they bought. The app offers no In-App Purchase and
> will not.
>
> **Accounts.** Readers sign in with their iphoneblog.de account. Accounts can be deleted inside
> the app.
>
> **Who publishes.** iPhoneBlog.de and its website belong to its publisher. I build and
> publish the app for the publication under a written agreement with the publisher, who
> authorizes the use of the name, the logo and the content; the signed authorization is
> available on request. The website iphoneblog.de, where #one is sold, is the publication's
> own.
>
> **The link.** One link, on the screen a signed-in reader without #one sees in the members'
> area: "Gehe zu iphoneblog.de, um #one abzuschließen oder zu verwalten." It opens
> https://www.iphoneblog.de/one/ in the default browser, after Apple's sheet. The page is the publication's,
> with no redirect.

### The link in the app, once granted (code only after the grant)

- **Where:** the #one tab's "Nur für #one-Mitglieder" screen (`OneMembersOnly` in
  `OneChatTab.swift`), under the sentence, above "Abmelden" and "Konto löschen". Nowhere else:
  not in Ich, not on the signed-out screen, not in the blog's web view.
- **Text:** "Gehe zu iphoneblog.de, um #one abzuschließen oder zu verwalten." in link style;
  no price, no "jetzt", no button look.
- **Action:** `ExternalLinkAccount.canOpen`, then `ExternalLinkAccount.open()` (Apple's sheet,
  then Safari). Hidden when `canOpen` is false.
- **Plist:** `SKExternalLinkAccount` = `{"*": "https://www.iphoneblog.de/one/"}`.
  `/one/` answered 200 with no redirect on 2026-11-17; keep it so (iphoneblog-wordpress smoke
  test checks `/one/`).
- **Tests:** a unit test that the link is shown only for a signed-in non-member when `canOpen`
  is true; a UI test that it is on that screen and nowhere else.
- **Review notes:** replace "the app does not mention or link to any purchase" with the
  paragraph on the link, and attach screenshots of link and sheet.

## Store listing

`fastlane/metadata/{de-DE,en-US}/`, `fastlane/metadata/primary_category.txt`. The app is the
companion to iPhoneBlog.de, a news site, not a chat app (Thorsten, 2026-12-10: "We don't want
to be seen as a chat app"). The listing leads with the articles; comments and the #one members'
rooms come second. **No "Chat"** in name, subtitle, description, screenshots or the entitlement
request (Thorsten, 2026-11-17), and no voice messages, which the app does not have. Texts are
plain language, short sentences. **The name is "iPhoneBlog"** (Thorsten, 2026-11-21); the
German subtitle is "Mehr als nur mitlesen." (Thorsten, 2026-12-11; 22 characters). The English texts translate
the German ones; the description adds "The articles are in German."

Category: **primary News, no secondary.**
Social Networking would invite the reviewer to judge the app as a social network first, and
the reader-app case rests on it being a publication.

**Screenshots**: the app is on iPhone and iPad (`DEVICE_FAMILY="1,2"`), so the store needs both
sets. `scripts/store-screenshots.sh` takes seven on an iPhone 17 Pro Max (1320 × 2868, Apple's
6.9" size, which App Store Connect scales down for smaller iPhones) and, run again with an iPad
Pro 13-inch (2064 × 2752 portrait, Apple's 13" size), the same seven as `ipad-*.png`. Apple also
requires a set for the 6.3" iPhone (1206 × 2622, as of 2026-12): run it again with "iPhone 17
Pro". That size scrolls the discussion and #one a little too far, and the thread is taller than
the screen, so it opens scrolled with the first avatar cut; the script cannot scroll. So it takes
only the shots that sit right there (1, 2, 6, 7) and names them `6.3-*.png`. German,
light, with Apple's status bar (9:41), into `fastlane/screenshots/de-DE`. Its first argument is the simulator type ("iPhone 17 Pro Max", "iPad Pro 13-inch (M5)"); the run uses its simulator slot's own simulator of that type. Articles come from live www's app
view, the article list through a local copy of the blog API with every member trace removed
(`scripts/store-blog-api.py`: no repliers, no reply counts, no real discussion); the one
discussion it serves is the staged one, so the shot shows its article's title. The front page
in the shots is a copy without its #one posts (`blog.html`, #516): to a signed-out reader they
show a PREVIEW watermark and the subscription text. Shot 1 still leads with the newest free
article, so look at it before uploading. Take the shots from the **live** app
(`IPHONEBLOG_APP=live scripts/configure.sh`, then build): the iPad's status bar shows the app's
name, and the script refuses the beta, whose name is "iPhoneBlog β". Every shot, signed out too,
talks only to the local store server: the script refuses any other chat server and logs it per
shot, because the live app's default is the real one. The signed-in shots from the store server (`scripts/homeserver.sh store start`, port 8018,
server name iphoneblog.de), which `scripts/store-seed.py` fills with an invented cast: the demo
member Lena Hoffmann and four others, all fictional, so nobody's consent is needed. They talk in
German about the news: a real public article's discussion, episode #532 in Allgemein, a thread
about the Passwords app, and a mention of Lena.

**In the store since 1.2.2, and in the folder:** six for the iPhone (`1_artikel`, `2_artikel-hoeren`:
an article that is read aloud, `3_one`, `4_raum`, `5_thread`, `6_fuer-dich`) and two for the iPad
(`ipad-1_artikel`, `ipad-2_foyer`). They were chosen by hand. The script still writes the older
names below beside them, so take the old files out again after a run.

The script's seven:

1. `1_artikel`: the article list, signed out.
2. `2_artikel-offen`: one public article, open.
3. `3_diskussion`: the discussion under an article.
4. `4_one`: #one, the members' room.
5. `5_thread`: a thread in the members' room.
6. `6_fuer-dich`: Für dich, the mention of Lena.
7. `7_ich`: Ich, the profile and its five pages (Mitteilungen, #one, Privatsphäre, Konto, Über die App).

The iPad set has four of them (1, 2, 4, 7), and the script takes only those: on the iPad's top
tab bar the start tabs for 3, 5 and 6 land on the wrong page (an error on Mediathek, the room
again, an empty Für dich), so they are left out until the script follows the iPad layout.

No prices, no "Chat" in a caption; the tab is "#one". Take the shots from the build that is
submitted: run the script on that commit.

A #one article open for a member is not among them: the screenshot run has no signed-in session
on www.

## Review notes and demo account

`fastlane/metadata/review_information/notes.txt` (English). Its last line points App Review to
the contact entered by hand under App Review Information: a phone number in this public file
would publish it. Before submitting, add a line on the word filter if it is on by then. **Before
submitting 1.2, add direct messages** ("Direkt", hub#234), also while the live chat server has them
off: guideline 2.5.19 forbids "hidden, dormant, or undocumented features" (read 2026-12-27), and they
are in the build. The notes then say what they are (a request of one sentence, a conversation only
after a yes, report and block as everywhere), whether they are on, and how the reviewer sees them. The
paragraph "PUBLISHER (5.2.1)" says that Thorsten publishes for the publication under a written
agreement; Alex's signed brand authorization (iphoneblog-wordpress `docs/work/app-go-live.md`,
step 1) is uploaded to App Review only if Apple asks.

**The demo account** (#331) is `appreview`, a #one member **on live**: Apple reviews against the
App Store build, which signs in through live. Thorsten decided on 2026-12-10 ("Wire up the
reviewer in CI") that nobody types it any more; this replaces the earlier rule that it is entered
by hand and kept in no secret.

- **Password:** generated, never printed. It is `app_review_account` in infra's
  `secrets.sops.yml` and the Actions secrets `REVIEW_ACCOUNT_USER` and `REVIEW_ACCOUNT_PASSWORD`
  here. Never in git, an issue or a log.
- **The WordPress account:** infra's role `review_account` makes it on live through WordPress:
  Gold without Stripe, and the chat handle set to the login. A WordPress exemption keeps the
  nightly Stripe reconcile from taking Gold from it.
- **The check:** the workflow "Review account" (`scripts/review-signin-check.py`) signs in
  through live the way the app does, then checks the chat ID, and that #one's episodes answer
  200. It posts nothing and revokes its token. It runs by hand and before every listing upload.
- **App Store Connect:** `fastlane ios store_listing` fills the demo user and password under App
  Review Information from the same secrets.

## Upload

`fastlane ios testflight` uploads a build to TestFlight; a release tag uploads the live app ([releasing.md](releasing.md)). `fastlane ios store_listing` uploads the App
Store page: `fastlane/metadata` (texts, categories, review notes) and `fastlane/screenshots`, no
binary, and it **never submits**. A person picks the build and presses "Submit for Review" in App
Store Connect. The workflow "App Store listing" runs the lane by hand on `main`, after the
"Review account" check, with the `apple`
environment's key. The demo account comes from the Actions secrets (#331, above).

**Do not start "App Store listing" while the review notes in the repository are older than those in
App Store Connect:** the run would put the older ones back. Compare the two first.

Not through the lane, because Apple's API does not take them with an API key: the App Privacy
labels and the age rating. Thorsten answers them as Admin in App Store Connect, from the sections
above.

The lane runs only against the team in the `apple` environment, Thorsten's, and needs the app
record `iPhoneBlog` for `de.iphoneblog.app` ([apple-setup.md](apple-setup.md)).
