# #two parity suite: every #one feature and its planned test

**Status 2026-12-15: planned only.** The test target `ParityUITests` (`Tests/ParityUITests/`), the
base class `ParityCase` and the script `scripts/parity-tests.sh` described below do not exist yet;
`docs/two.md` says the same.

Thorsten, 2026-12-05: "Bitte erstelle anhand von #one umfangreiche (UI)Tests über jedes Feature.
Die sollen nicht in CI. Aber ich will dass du #two Test-Driven entwickelst. Du bist fertig wenn
alle Test grün sind. Ich will identisches Verhalten, Features und Optik."

## How the suite works

- **Target:** a new UI test target, `ParityUITests` (Tests/ParityUITests/). It is not in the iphoneblog scheme's test plan, the smoke set, the shards, nightly or release.
- **Running it:** locally with `scripts/parity-tests.sh one|two [Group]`, through the lock, on its own simulator, one group at a time. The simulator is shut down between groups.
- **One test, two tabs:** each scenario is written once in a base class (`ParityCase`). `…One` and `…Two` subclasses set the tab (`chat` or `two`), and every query goes through `Parity` helpers.
- **"one" first:** "one" is the reference and must be green first. The same test then drives "two".
- **Identifiers:** "two" adopts one's identifiers where they are ours (shim/app: `row-react`, `row-thread`, `thread-row`, `row.senderName`, `row-edited`, `bot-badge`, `room.jumpToEnd`, `timeline.readMarker`, `text-selection.*`). Where "one" uses an Element X identifier (`room-send_button`, `room-message_composer`, `composer_toolbar-open_compose_options`, `room-attachment_picker_*`, `timeline-image.loaded`), the harness maps it to a "two" identifier with the same role. "two" uses the same German labels.
- **Look:** every scene saves a screenshot pair (`<group>-<scene>-one.png` / `-two.png`). Where it can be measured, a test asserts geometry: text starts at the sender name, avatar size, gap between messages, card height.

## Feature list → planned test (P = planned, E = an existing one-only test it ports)

### A Rooms (group `Rooms`)

| Feature | Planned test | Port of |
|---|---|---|
| Room bar switches by tap; chip selected; placeholder "Nachricht an #Raum 2" | testRoomBarSwitchesRoom | FourTabs.testRoomBarSwitchesByTap |
| Tab reopens the last room read | testTabReopensLastRoom | FourTabs (2nd half) |
| Unread chip "…ungelesen" | testUnreadRoomChip | none any more (was FourTabs.testRoomBarLeadsToTheNextRoomWithNews) |
| Read-only room: "Nur das Team schreibt hier", no composer | testReadOnlyRoomHasNoComposer | FourTabs.testReadOnlyRoomShowsNoComposer |
| Background → foreground shows a new message | testMessageWrittenInBackgroundShows | SyncResume |
| Opens at the newest; jump-to-end button only away from the end | testOpensAtNewestAndJumpsToEnd | ReadPosition (part) |
| Older history loads on scroll up without jumping | testScrollUpLoadsHistoryInPlace | none |
| Opens at the first unread message (the read receipt, ios#416) | testReadPositionRestored | ReadPosition.testRoomOpensAtTheFirstUnreadMessage |
| "Neu" divider at m.fully_read | testNeuDivider | ReadPosition.testFullyReadFollowsTheReader, none any more (was FourTabs.testNeuDividerWithoutJumpPill) |
| Receipts reach the server; badge clears | testReadingClearsTheBadge | none any more (was Receipts.testRoomReadToTheEndMovesTheRoomsReceipt) |
| Hidden events after the last message read too | testHiddenEventsAreReadToo | Receipts.testHiddenEventsAfterTheLastMessageAreReadToo |

### B Rows (group `Rows`)

| Feature | Planned test | Port of |
|---|---|---|
| Text starts at the sender name | testTextAlignsWithName | none any more (was ThreadHeader.testMessageTextStartsAtTheSenderName) |
| Sender run: name once, avatar squircle | testSenderRunAndAvatar | none any more (was ThreadHeader.testAvatarsAreSquircles) |
| Markdown/HTML formatting shown (bold, italics, code, list, quote) | testFormattingShows | RichMessages.testChannelShowsRichMessages |
| Links tappable; masked mail no link | testLinksAndMaskedMail | MaskedAddress |
| Mention pill; tap opens profile | testMentionPillOpensProfile | none |
| Edited marker "(bearbeitet)" | testEditedMarker | EditedMarker |
| Reply quote above an answer; tap jumps | testReplyQuoteJumps | none |
| Bot pill only for listed bots | testBotPill | none any more (was FourTabs.testBotBadgeOnlyForListedBots) |
| No others' read receipts | testNoOthersReceipts | none any more (was Receipts.testOthersReceiptsShowNoAvatars) |
| Membership/state events hidden | testStateEventsHidden | none |
| Picture, video, PDF rows; caption not clipped | testMediaRows | none any more (was RichMessages.testCaptionIsNotClippedByThePicturesCorner) |
| GIF animates | testGifAnimates | none any more (was Gif.testGifPlaysInTheChannel) |
| Picture opens full screen; PDF opens preview | testMediaOpens | none |
| Location row opens Maps link | testLocationRow | none |
| Double tap selects nothing | testDoubleTapSelectsNothing | none any more (was ThreadHeader.testDoubleTapSelectsNothingButTheMenuStillSelects) |

### C Composer (group `Composer`) — two-media's area for two

| Feature | Planned test | Port of |
|---|---|---|
| Send text, local echo at once, sent | testSendShowsAtOnce | none any more (was TwoTab.testSendInTwoShowsAtTheEnd) |
| Markdown goes out as HTML | testMarkdownSent | RichMessages.testComposerSendsMarkdown |
| Formatting toolbar bold | testFormattingToolbarBold | none any more (was RichMessages.testFormattingToolbarSendsBold) |
| @-mention picker, plain body + m.mentions | testMentionPicker | MentionComposer |
| Contact-details warning | testContactWarning | Contacts.testWarnsBeforeSendingContactDetails |
| Posting notice before the first post | testPostingNotice | PostingNotice |
| Failed send shows, retry sends | testFailedSendRetries | none |
| Placeholders "Nachricht an #…" / "Antworten…" | testPlaceholders | most |

### D Media sending (group `Media`) — two-media's area

| Feature | Planned test | Port of |
|---|---|---|
| Photo from library | testPhotoFromLibrary | RichMessages.testPhotoFromLibraryIsSent |
| Photo in a thread | testPhotoInThread | RichMessages.testPhotoInThreadIsSent |
| Caption mention | testCaptionMention | RichMessages.testCaptionMentionReachesThePerson |
| Photo markup | testPhotoMarkup | none any more (was RichMessages.testPhotoMarkupIsSent) |
| GIF from library unchanged | testGifFromLibraryUnchanged | Gif.testGifFromLibraryIsSentUnchanged |
| Pasted GIF | testPastedGif | none any more (was RichMessages.testPastedGifIsSentAsAGif) |
| GIF picker into room / thread | testGifPicker | GIFPicker.testATappedGIFGoesIntoTheRoom, …InAThread… |
| New GIF asks for tags | testNewGifAsksForTags | none any more (was GIFPicker.testANewGIFAsksForTagsAndSendsThem) |
| Upload progress shows | testUploadProgress | none |

### E Menu, reactions, swipes (group `Actions`)

| Feature | Planned test | Port of |
|---|---|---|
| German menu, "Text auswählen" selects | testMenuGermanAndSelectText | MessageMenu.testMenuIsGermanAndSelectsText |
| "Link kopieren" opens in the app | testCopyLinkOpensInApp | MessageMenu.testCopiedLinksAreReadableAndOpenInTheApp |
| "Text kopieren" fills the pasteboard | testCopyText | none |
| Bearbeiten keeps the mention | testEditKeepsMention | EditMention |
| Entfernen (room and thread reply) stays gone | testDeleteStaysGone | DeletedReply |
| Melden reaches the server | testReport | Report |
| React button → emoji → m.reaction | testReactButton | none any more (was Reactions.testReactButtonAddsAReaction) |
| Tap chip toggles; own reaction removable | testReactionChipToggles | none |
| Swipe right as in Apple Mail (hub#145): full opens the thread, or quotes inside a thread; short leaves the row open with "Thread öffnen" and "Zitieren", inside a thread "Zitieren" alone | testSwipeRightOpensThread | Swipe.testSwipeRightOpensTheThread, Swipe.testShortSwipeRightOffersQuoteAndThread, Swipe.testSwipeRightQuotesInsideAThread |
| Swipe left offers reactions | testSwipeLeftOffersReactions | Swipe.* |
| Long press on name shares contact | testLongPressNameSharesContact | none |

### F Threads (group `Threads`) — two-threads' area for the list/screen

| Feature | Planned test | Port of |
|---|---|---|
| Thread card count, opens thread | testThreadCardOpens | Threads.testThreadRowShowsCountAndOpensTheThread |
| Existing count, never "Noch keine Antworten" | testExistingCount | none any more (was Threads.testExistingThreadShowsItsCount) |
| Card names / "Thread" | testThreadCardNames | none any more (was Threads.testThreadCardsShowTheirNames) |
| Tap message opens its thread | testTapOpensThread | Threads.testTapOnMessageOpensItsThread |
| Thread button opens ready to write | testThreadButtonKeyboard | ThreadReplyButton |
| Formatted replies all show | testFormattedReplies | none any more (was Threads.testFormattedRepliesAllShowInTheThread) |
| Thread header, tap opens room | testThreadHeader | ThreadHeader.testHeaderNamesStarterAndRoomAndOpensTheRoom |
| Start post shows | testStartPostShows | ThreadName.testTheStartPostShowsInTheThread |
| Thread naming (creator / member) | testThreadNaming | ThreadName.* |
| Thread reply echo and count grows live | testThreadReplyEchoAndCount | none (Discussion only) |
| Thread opens at the first unread reply (ios#416) | testThreadReadPosition | ReadPosition.testThreadOpensAtTheFirstUnreadReply |
| Receipts in threads accepted | testThreadReceipts | none any more (was Receipts.testOpeningAThreadSendsNoReceipt)… |

### G Search, profile, links (group `Navigation`)

| Feature | Planned test | Port of |
|---|---|---|
| Search: channel hit jumps in; thread hit opens thread; "Keine Treffer" | testSearchJumps | Search.* |
| Sender tap → profile | testSenderOpensProfile | Profile.testTappingASenderOpensTheProfile |
| Person link → profile (room, thread) | testPersonLinkOpensProfile | Profile.testPersonLinkOpensTheProfile |
| Für dich mention opens at the message (switch = Eigen) | testFuerDichOpensInTwo | MentionOpen.testMentionsInASecondRoomOpen |

### H Look (group `Look`)

| Feature | Planned test |
|---|---|
| Light and dark screenshot pairs of a room, a thread, the menu, the picker | testLookPairs |
| Geometry: avatar size, name/text x, gap between groups and within a run, card height | testGeometryMatches |

Owners for two's failures: Rows/Actions/Rooms → two-rows (me); Composer/Media → two-media; Threads
screen, list and naming → two-threads; Navigation → whoever owns the route (the master decides).

### I Added after the master's review (2026-12-05)

| Feature | Group | Planned test | Port of |
|---|---|---|---|
| Blog discussion on the chosen views (discussionScreen, start post in the header) | Discussion | testDiscussionOpensWithReplies, testMemberReplyShowsAndStays, testReplyCountGrows | DiscussionUITests.* (9) |
| Room under the bar (roomScreenUnderBar): no own title | Rooms | testRoomUnderBarHasNoTitle | none |
| Threads list: order by activity, unread bold/dot, opening marks seen | Threads | testThreadsListOrderUnreadSeen | none any more (was Threads.testThreadsListShowsEveryNamedThread), ThreadsListPreview |
| Für dich › Threads opens in the chosen views | Threads | testFuerDichThreadsOpen | none any more (was Threads.testThreadsRowListsYourThreads) |
| Pinned threads: swipe to pin on top, swipe to mark read (#159) | Threads | testPinnedThreadsSwipe | the tests of #159 |
| Thread name menu and its alert (#158) | Threads | testThreadNameMenuAlert | the tests of #158 |
| Share sheet into a room or thread (if "one" supports it) | Media | testShareIntoRoomAndThread | the share-sheet session's tests, when they land |

Rule: "one" is a moving target. Before each "two" run, rebase on main, check
`git log <last run>..origin/main -- Tests/UITests`, and add any new one-only test here.
