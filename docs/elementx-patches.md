# Element X patches: the record

We copy Element X's chat views into `Vendor/ElementX` and keep editing them through patches: one
patch per upstream file in `Vendor/ElementX/patches/`, applied by `scripts/sync-elementx.sh`
(Refs #410: we keep patching rather than forking or dropping the copy). How the copy works, and the
rule "shim before patch", are in [Vendor/ElementX/UPSTREAM.md](../Vendor/ElementX/UPSTREAM.md).

This page lists every patch: what it changes, why, and whether the change could go to Element X
upstream. What to watch when Element X is updated has its own section below. Each patch is a merge conflict waiting for the next Element X release, so a patch that
upstream could take is one we would rather not carry.

- **Upstream: yes** means a bug fix or a gain any Element X user has, small enough to offer as is.
- **Maybe** (none left) means useful upstream, but it needs a different shape there (a setting, or a fix in
  the SDK instead).
- **No** means it is our product: our design, our German wording, features upstream does not
  have, or cuts that only make sense in our smaller copy.

Patch names drop the `ElementX__Sources__` prefix and write `__` as `/`. 86 patches, as of
#681 (the lost long press) and #619 (the reader's place after a block). When you add, change or drop a patch, change its row here in the same pull request.

## Summary

| Upstream | Patches |
|---|---|
| yes | 6 |
| maybe | 0 |
| no | 80 |

## When Element X is updated

Measured on 2026-12-24: our 78 patches (cut against release/26.11.0) tried on release/26.12.3, the
newest release that day. It pins Matrix SDK 26.12.17; we use 26.12.11. "Fits" means only that
the text applies: nothing was built or run.

| Our patches | Count | What to do |
|---|---|---|
| Upstream did not change the file | 30 | nothing |
| Upstream changed the file, the patch still fits | 25 | build, then check the behaviour in its row |
| Partly upstream already, the rest fits (`TimelineControllerProtocol.swift`) | 1 | the sync stops here too: take out the part that is upstream |
| Upstream now has the whole change | 4 | drop the patch |
| At least one place no longer fits | 18 | merge by hand (26 places, below) |

**Drop these four**, upstream made the same SDK change: `MediaLoader.swift`, `RoomInfoProxy.swift`,
`RoomInfoProxyProtocol.swift`, `RoomPollsHistoryScreenViewModel.swift`.

**Merge these by hand**, then check what the last column says:

| Patch | Places that no longer fit | Check afterwards |
|---|---|---|
| `Other/HTMLParsing/AttributedStringBuilder.swift` | 1 of 6 | line breaks and paragraphs without an indent; an edit keeps a mention's name; a masked address is no link |
| `Other/Pills/MessageText.swift` | 1 of 7 | a double tap selects nothing; scrolling back does not measure every text again |
| `Screens/MediaUploadPreviewScreen/MediaUploadPreviewScreenViewModel.swift` | 3 of 6 | a mention in a caption reaches the person; a new GIF asks for tags |
| `Screens/MediaUploadPreviewScreen/View/MediaUploadPreviewScreen.swift` | 3 of 5 | the text shows read only; drawing on a photo |
| `Screens/RoomScreen/ComposerToolbar/CompletionSuggestionService.swift` | 1 of 8 | who the @ list offers in a discussion; the emoji list |
| `Screens/RoomScreen/ComposerToolbar/ComposerToolbarModels.swift` | 1 of 4 | photos wait above the field; text-only rooms |
| `Screens/RoomScreen/ComposerToolbar/ComposerToolbarViewModel.swift` | 1 of 18 | photos and text go in one post; the space after a mention |
| `Screens/Timeline/TimelineInteractionHandler.swift` | 1 of 3 | "Link kopieren" gives our link; an edit keeps its mentions |
| `Screens/Timeline/TimelineViewModel.swift` | 3 of 16 (2 more are upstream) | a room opens at the first unread message; no empty sheet on a deleted message |
| `Screens/Timeline/View/ItemMenu/TimelineItemMenu.swift` | 1 of 3 | the quick reactions fit without scrolling |
| `Screens/Timeline/View/ItemMenu/TimelineItemMenuAction.swift` | 1 of 5 | our menu entries are there |
| `Screens/Timeline/View/TimelineItemViews/TextRoomTimelineView.swift` | 2 of 4 | a link preview stays with its message; a link opens by the app's rules, a video plays in its card |
| `Screens/Timeline/View/TimelineView.swift` | 1 of 2 | the newest message is not under the composer or the bar |
| `Services/Client/ClientProxyProtocol.swift` | 1 of 2 | cut to what the views use; `Shim/ChatClientProxy.swift` must match |
| `Services/Room/JoinedRoomProxy.swift` | 1 of 8 | membership and name events stay hidden; the typing line shows names; the posting notice knows its room |
| `Services/Timeline/TimelineController/TimelineController.swift` | 2 of 8 (1 more is upstream) | the "Neu" divider and the read position; a thread does not open blank |
| `Services/Timeline/TimelineProxy.swift` | 1 of 16 (3 more are upstream) | a discussion shows all its replies; sending pictures and files |
| `compound-ios/Package.swift` | 1 of 2 | the package builds without its snapshot tests |

**Also watch:**

- `paths.txt` names four files or folders that release/26.12.3 no longer has at that place, and the sync
  stops at the first: `RoundedCornerShape.swift`, `Screens/EmojiPickerScreen` (with its models
  file), `TextBasedRoomTimelineViewProtocol.swift` and `Consumable.swift`.
- **The row reuse set (#520)** belongs together. If one of its patches is lost, a reused row can
  show another message's content; no conflict warns of that.
- **Short IDs:** a new or rewritten upstream view shows the full user ID again. Look for `userID`
  in the changed views.
- **The fully read marker** (section "SDK 26.12 adaptations"): check each patch against upstream's own
  version first; part of them is there already.

## Text, links and mentions

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `Resources/Localizations/de.lproj/Localizable.strings` | Four German strings: "Link kopieren", "Melden", "Profil ansehen", "Nur das Team schreibt hier" | Our shorter menu wording, and read-only rooms say who writes there (#52) | No: our wording |
| `Other/Extensions/Bundle.swift` | `Bundle.app` is ChatKit's framework bundle; the strings are German whatever the device language | The views run in our framework, not in Element X's app; the app is German only (#30) | No: our packaging |
| `Other/Extensions/NSItemProvider.swift` | A pasted GIF is taken as a GIF, before the still JPEG or PNG beside it on the pasteboard | Keyboards and Safari put a still image next to the GIF, and the still won, so a pasted GIF arrived as a picture (#46) | Yes: the same bug is still upstream. Kept local (decision 21.12., see #410); drafts exist |
| `Other/HTMLParsing/AttributedStringBuilder.swift` | Timeline paragraphs and line breaks as the web shows them; no leading space after `<br>`; a link to a masked mail address drops its link; an edit keeps a mention's name | Paragraphs showed as empty lines and broken lines were indented (#79, #58); a masked address is no link (#43); an edit re-sent a mention as its user ID (#167) | Yes: the indent after a top level `<br>` is still an upstream bug; the paragraph spacing, mail masking and an edit's mention name stay ours. Kept local (decision 21.12., see #410); drafts exist |
| `Other/Pills/MessageText.swift` | A double tap starts no selection; 4 pt after a paragraph; text sizes measured once are kept for every row at the same width, Dynamic Type size and weight | Double tap selected text by accident (#40); paragraph spacing (#79); scrolling back re-measured every message with TextKit (#512, Refs #171) | No: the size cache works with our text view pool and needs upstream's own measurements; the tap and spacing are our design |
| `Other/Pills/PillAttachmentViewProvider.swift` | Drops a preview-only mock from the code path that runs in the app and in tests | The mock ran in unit tests and drew a fake "Alice" pill; it also needs mocks we do not copy | No: upstream uses the mock on purpose, for its preview and snapshot tests |
| `Other/Pills/PillUtilities.swift` | A mention without a name shows the short ID | People show as "@name", never with the server part (#443) | No: our ID rule |
| `Other/Pills/PillView.swift` | Mentions of others in soft teal, with room after the pill before the next word | Our colours; the next word sat too close to the pill (#91) | No: the spacing after a pill is a design choice, and the colour is ours |
| `Screens/Timeline/TimelineInteractionHandler.swift` | "Link kopieren" gives the app's readable link on its own domain; an edit in the plain composer keeps its mentions' links; "Text auswählen", "Adresse kopieren" and "Telefonnummer kopieren" | Message links open in our app and web chat (#30, #245); an edit lost its mentions (#139); copying a part (hub#260) | No: our links and plain composer |
| `Screens/Timeline/TimelineModels.swift` | An action for the GIF library picker; mentions in a quoted text with the short ID; `pageChecks` counts the ended page requests, also one the screen never saw | GIFs from the chat (#78); short IDs (#443); a request that began and ended between two updates of the screen was the last one (#568) | No: our features |

## Composer

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `Screens/RoomScreen/ComposerToolbar/CompletionSuggestionService.swift` | The @ list in an article discussion offers only the people there and the team; authors imported from Slack can't be mentioned, with a hint above the list; an emoji's code opens the same list, at once | Mentions stay inside a discussion (#245, #450); imported authors have no account to reach (#285, #362); emoji by code (hub#147) | No: our rooms |
| `Screens/RoomScreen/ComposerToolbar/CompletionSuggestionServiceProtocol.swift` | Suggestions without a display name show the short ID; a kind of suggestion for an emoji | Short IDs (#445); emoji by code (hub#147) | No: our ID rule |
| `Screens/RoomScreen/ComposerToolbar/ComposerToolbarModels.swift` | State for photos waiting above the field, the GIF library entry, text-only rooms and the mention hints | Photos and text go in one post (#233); GIFs from the chat (#78); article discussions take text only (#196); hints (#285, #362, #450) | No: our features |
| `Screens/RoomScreen/ComposerToolbar/ComposerToolbarViewModel.swift` | Waiting photos send with the text as their caption; a question before a mail address or phone number goes to a whole room; mentions outside a discussion or of imported authors go as plain text; a space after a picked mention; text-only rooms refuse pasted files; a picked emoji takes the place of its code; a pick from a list older than the text changes nothing (`Shim/SuggestionPlace.swift`) | #233, #245, #285, #301, #196, #167; hub#147; hub#208: it ended the app | Yes: the space after a mention picked in the plain text composer (upstream's rich text editor adds one already); the rest is ours. Kept local (decision 21.12., see #410); drafts exist |
| `Screens/RoomScreen/ComposerToolbar/View/ComposerToolbar.swift` | One capsule field with + and send inside, on every width; no voice-message button; photos wait above the field; hint lines; no + menu in text-only rooms | Our composer design (#345); no voice messages; #233, #196, #285, #362 | No: our design |
| `Screens/RoomScreen/ComposerToolbar/View/MentionSuggestionItemView.swift` | An emoji's row: the emoji in the avatar's place, its code beside it | Emoji by code (hub#147) | No: our feature |
| `Screens/RoomScreen/ComposerToolbar/View/MessageComposer.swift` | Room inside the field for the + and send; 54 pt tall with round ends | Our composer design (#345) | No: our design |
| `Screens/RoomScreen/ComposerToolbar/View/MessageComposerTextField.swift` | The text view tells `Shim/EmojiCodes.swift` what is typed: a whole code becomes its emoji at the closing colon, autocorrection leaves a code alone | Emoji by code (hub#147) | No: our feature |
| `Screens/RoomScreen/ComposerToolbar/View/RoomAttachmentPicker.swift` | The + menu offers formatting, photos, camera, files and "GIFs aus dem Chat"; no polls; a plain + inside the field | We hide polls; GIFs from the chat (#78); our composer (#345) | No: our menu |
| `Screens/MediaUploadPreviewScreen/MediaUploadPreviewScreenCoordinator.swift` | The upload preview gets @ suggestions and the room's timeline context for drawing pills | A caption's mention reached nobody (#39) | No: a feature, not a fix; upstream would build it with its own rich composer |
| `Screens/MediaUploadPreviewScreen/MediaUploadPreviewScreenModels.swift` | State for caption mentions and for tags of a GIF new to the library | #39, #78 | No: tied to our GIF library |
| `Screens/MediaUploadPreviewScreen/MediaUploadPreviewScreenViewModel.swift` | Mentions in the caption go out as mentions; a new GIF asks for tags, checked before sending | #39, #78 | No: tied to our features |
| `Screens/MediaUploadPreviewScreen/View/MediaUploadPreviewScreen.swift` | No caption field (the text from the composer shows, read only); drawing on a photo with PencilKit; tags for a new GIF; a test identifier on Send | One post for photo and text (#233, #247); drawing on photos (#54); #78 | No: our flow |
| `Services/Media/MediaUploadingPreprocessor.swift` | Photos scaled to the app's size rule, shared with the share extension | One photo size everywhere (#197) | No: our size rule |

## Timeline and threads

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `Screens/ThreadTimelineScreen/ThreadTimelineScreenCoordinator.swift` | The thread gets the GIF picker, the timeline context for pills, waiting photos, the cursor in the composer when opened to write, and the composer's context (is someone writing?) | #78, #39, #233, #118, hub#187 | No: our features |
| `Screens/ThreadTimelineScreen/View/ThreadTimelineScreen.swift` | The article discussion's own header; the composer measured and floating, the connection banner in one block with it (`Shim/ChatComposerNotice.swift`); the iPad card's top fade; the buttons over the composer (`ChatTimelineButtons`, #551) | Threads behave as rooms (#48, #345); discussions have a header (#15); the banner covered the newest message and the input field (#610) | No: our design |
| `Screens/Timeline/TimelineTableViewController.swift` | No scroll bar; no scroll edge effect from iOS 26 on: with Reduce Transparency on it covered every message (hub#251); the timeline runs under a floating bar and the glass composer; a table at the newest message stays there when the inset arrives, also when it comes in two steps around the first appearance (#580); "at the end" re-checked so the jump button hides; no `.id` per row, so a reused cell updates its row instead of building it again, and the table sends a row's appear and disappear; a jump to one message goes through `Shim/ChatJump.swift`, and the table goes back to its message when the timeline around it is swapped in later or filled again, and while the jump holds its message UIKit does not glide the list; whoever has scrolled back keeps the message at the top of the screen in its place, whatever happens to other rows (`Shim/ChatPlace.swift`; each `apply` goes through its `rowsChange`), and at the end of the list rows that grow do not push the first new message out; a glide to the newest message ends there, also when a message comes in or rows are measured right after its last frame; while a room's first messages load, the loading sign stands in the middle of the empty part, not right above the composer (`Shim/ChatFirstPage.swift`); a room opens with its last read message on top and the first new one below, and what counts as seen is `Shim/ChatVisit.swift`; checks again whether its rows fill the screen when `pageChecks` goes up; a timeline built around a message goes live once nothing newer is left and the reader stands at its end, but not after "Neu laden" had to fetch it because the live one showed nothing (`Shim/ChatEmptyRoom.swift`) | Our floating composer and room bar (#225, #345); the newest message was left under the composer (#344); reading position (#48, #440); rebuilding every reused row cost a fifth of the scroll's hitch time (#520, Refs #171); a message jumped to stands in the middle and lights up once (hub#164); after a jump the room could end at older messages (#555); a row that got its preview, its card or its real height moved the reader (#555, #566, #604), or pushed the first new message out (#632); the sign at the bottom was not seen (hub#151); a room kept its loading spinner for good (#568); after reading on from a link the live timeline did not come back (#569); the table put at its newest message when its messages come is no way of the reader's, so a late answer may still move an untouched room (ios#587); a room that shows no message (hub#251) | No: the row reuse is part of a set of 8 patches (#520), too large to offer as is; the inset fix exists for our floating bar and composer; upstream's table gets no such insets |
| `Screens/Timeline/TimelineViewModel.swift` | Pages of 50 events back; the fully read marker comes from the timeline (SDK 26.12); a room opens quietly at the first unread message; no read-receipt avatars; the app's own profile sheet; no empty long-press sheet; text-only rooms refuse drops; a renamed thread's line does not light the "new messages" button; requests for a page go through `Shim/ChatPageRequest.swift`: an ask that comes while one is still ending is not lost, and failed requests have growing pauses; going live at the end is left to the table; a jump that cannot load gives its post up at once, and one the room made by itself fails without a toast (`ChatVisits.failedToGo`, ios#587); no threads in a conversation of two, and the message after its yes names its sender (`Shim/ChatConversations.swift`); a refused message gives its reason in our words; "Neu laden" in a room that shows no message builds another timeline although this one holds the message (`Shim/ChatEmptyRoom.swift`, hub#251) | A room filled its first screen only after four round trips (#64); reading position (#440); no receipts shown (as the web); an empty sheet opened on a deleted message (#475); #184, #196; hub#143; a room kept its loading spinner for good, and failed requests went out in a loop (#568); the "end" came after the check, and a reader further up would have lost their place (#569); hub#234 | Yes: the empty sheet on a deleted message is still an upstream bug (view source off, not pinned); the page size is a trade-off for our rooms; the rest is ours. Kept local (decision 21.12., see #410); drafts exist |
| `Screens/Timeline/View/TimelineView.swift` | Hands the table the floating bar's and the composer's insets; tells the table when to check its rows again (`pageChecks`); no reason with a deletion in a conversation of two | Our floating composer and room bar (#225, #345); #568; hub#234 | No: our layout |
| `Screens/Timeline/View/Style/LongPressWithFeedback.swift` | The text view's own long presses (magnifier, drag) wait until the message's long press has failed | After a moment in which the app stood still, one of them came first and the message menu did not open (#681) | Yes: small, on its own, and the same in upstream |
| `Screens/Timeline/View/Style/TimelineStyler.swift` | Rows in the design's chat-row style (`Shim/TimelineRowStyler.swift`), not bubbles; the delayed delivery status is kept per message | Our design; a reused cell shows another message (#520) | No: our design, and the row reuse set (#520) |
| `Screens/Timeline/View/Style/TimelineItemAccessibilityModifier.swift` | VoiceOver reads a sender without a name by the short ID, and short IDs in a gallery's caption | Short IDs (#463, hub#97) | No: our ID rule |
| `Screens/Timeline/View/ItemMenu/TimelineItemMenu.swift` | Three fixed quick reactions, the emoji this person uses most as far as they fit, then the add-reaction button; no scrolling row; short IDs in the send-failure line | As the web chat's bar (#228); the free space behind it (hub#154); short IDs (hub#97) | No: our design |
| `Screens/Timeline/View/ItemMenu/TimelineItemMenuAction.swift` | Actions for the quick reactions, "Text auswählen", "Adresse kopieren", "Telefonnummer kopieren", sharing a message's link and "Mit Zitat antworten" | #228, #245, #30; quote-reply (#430); copying a part (hub#260) | No: our menu |
| `Screens/Timeline/View/ItemMenu/TimelineItemMenuActionProvider.swift` | "Im Thread antworten" first; quote-reply in rooms and threads; then the address and phone number found in the text (`Shim/ChatTextParts.swift`) and "Text auswählen", also for a picture's text; no forwarding, pinning, translate or caption edits; no menu on an erased reply | Our menu (#245, #465, #247); copying a part was hard to find (hub#260); erased replies (#184) | No: our menu |
| `Screens/Timeline/View/ReadReceipts/ReadReceiptCell.swift` | A reader's name and the line under it without the server part | Short IDs (hub#97) | No: our ID rule |
| `Screens/Timeline/View/Style/TimelineItemBubbledStylerView.swift` | Sender names in the bubble style (which our rows do not use) without the server part | Short IDs (hub#97) | No: our ID rule |
| `Screens/Timeline/View/Polls/PollView.swift` | A poll's author without a name shows the short ID | Short IDs (#463) | No: our ID rule |
| `Screens/Timeline/View/Replies/TimelineReplyView.swift` | A quoted message of a deleted account reads "Account wurde gelöscht"; short IDs | Account deletion (#184); #463 | No: our accounts |
| `Screens/Timeline/View/Supplementary/ReactionsSummaryView.swift` | Who reacted shows by short ID, without repeating it under the name | Short IDs (#463) | No: our ID rule |
| `Screens/Timeline/View/Supplementary/TimelineReactionsView.swift` | Drops a preview container built on mocks | Preview code we do not copy | No: upstream's own `#Preview` uses the container |
| `Screens/Timeline/View/Supplementary/TimelineReadReceiptsView.swift` | A reader without a name shows the short ID | Short IDs (#463) | No: our ID rule |
| `Screens/Timeline/View/Threads/TimelineThreadSummaryView.swift` | The last replier without a name shows the short ID | Short IDs (#463) | No: our ID rule |
| `Screens/Timeline/View/TimelineItemViews/ActiveCallTimelineItemView.swift` | A caller without a name shows the short ID | Short IDs (#463) | No: our ID rule |
| `Screens/Timeline/View/TimelineItemViews/FormattedBodyText.swift` | No inset: the text starts where the sender's name starts; an opened `<details>` block stays with its message (`@RowState`) | Our row design; the inset belonged to bubbles (#40); a reused cell shows another message (#520) | No: our design, and the row reuse set (#520) |
| `Screens/Timeline/View/TimelineItemViews/TextRoomTimelineView.swift` | Fetched link previews are kept per message, and fetched again for the next message a cell shows; a preview card opens through `openURL`, except a video's, which plays in the card | A reused cell shows another message (#520); LPLinkView opens its link past our rules (hub#190) | No: part of the row reuse set (#520), 8 patches across the row views tested only with our row design: not small enough to offer as is |
| `Screens/Timeline/View/TimelineItemViews/CollapsibleRoomTimelineView.swift` | An opened group of events stays with its group (`@RowState`) | As above (#520) | No: part of the row reuse set (#520), 8 patches across the row views tested only with our row design: not small enough to offer as is |
| `Screens/Timeline/View/TimelineItemViews/ImageRoomTimelineView.swift` | With a caption, the picture is rounded and the row is not clipped | The caption lost its first letter (#58) | No: upstream pads a captioned bubble, so its captions are not cut. The clipping comes from our styler, and the patch only sets our corner radius |
| `Screens/Timeline/View/TimelineItemViews/VideoRoomTimelineView.swift` | As for pictures: rounded video, unclipped caption | As above (#58) | No: as for pictures |
| `Screens/Timeline/View/TimelineItemViews/ReadMarkerRoomTimelineView.swift` | The web's "Neu" divider, a teal line above the first unread message | Our design (#33) | No: our design |
| `Screens/FilePreviewScreen/TimelineMediaPreviewViewModel.swift` | Asks for the next page again when the timeline held an ask back; says whether a deletion asks for a reason | Follows from the page requests' pauses (#568); hub#234 | No: part of our page requests |
| `Screens/FilePreviewScreen/TimelineMediaPreviewModels.swift`, `Screens/FilePreviewScreen/View/TimelineMediaPreviewRedactConfirmationView.swift`, `Screens/Timeline/View/RedactConfirmationView.swift` | No field for a reason when a message in a conversation of two is deleted | The server refuses a deletion with a reason in a closed one (hub#234) | No: our conversations |
| `Screens/ThreadTimelineScreen/ThreadTimelineScreenViewModel.swift` | Asks for the other one's encryption identity only in an encrypted room | Nothing is encrypted here, so an account may have none; in a debug build that ended the app when a conversation of two opened (hub#234) | No: our rooms are never encrypted |
| `Screens/FilePreviewScreen/View/TimelineMediaPreviewController.swift` | The full-screen picture's title names a sender without a name by the short ID; links in its caption open by the app's rules; the picture runs on sharp behind the bars (no edge effect), name, date and the menu arrow lie on one dark glass, and close, details and share take the same tint | Short IDs (hub#97); own hosting controller, no inherited `openURL` (hub#190); iOS 26 and later blur what lies at a bar (hub#278) | No: our ID rule |
| `Screens/FilePreviewScreen/View/TimelineMediaPreviewDetailsView.swift` | The picture's details show the short ID under the sender's name | Short IDs (hub#97) | No: our ID rule |
| `Screens/ManageRoomMemberSheet/View/ManageRoomMemberSheetView.swift` | Under "Profil ansehen" a row to write to this person (`Shim/ChatMemberMessage.swift`) | A direct message without the way through the profile (hub#241) | No: our direct messages |
| `Screens/ManageRoomMemberSheet/ManageRoomMemberSheetViewModel.swift` | The notices while removing, banning or unbanning name people by the short ID | Short IDs (hub#97) | No: our ID rule |
| `Other/SwiftUI/Views/AvatarHeaderView.swift` | The short ID as title or under the name, in the sheet for managing a member | Short IDs (hub#97) | No: our ID rule |
| `Other/SwiftUI/Views/UserProfileListRow.swift` | The short ID as title or under the name | Short IDs (hub#97) | No: our ID rule |
| `Other/SwiftUI/Views/LoadableAvatarImage.swift` | Square pictures with continuous corners; authors imported from Slack in black and white with a badge | Our design (#40); imported authors (#278) | No: our design |
| `Other/SwiftUI/Views/ContentScanningView.swift` | A scan's verdict is kept per media source, so a reused cell never shows the previous message's verdict | A reused cell shows another message's media in the same view (#520) | No: part of the row reuse set (#520), 8 patches across the row views tested only with our row design: not small enough to offer as is |
| `Other/SwiftUI/Views/LoadableImage.swift` | The loader follows a new source (the server's copy after the local echo) and retries a failed load; Reduce Motion shows a GIF's first frame; a test flag for a loaded picture | A sent picture kept the local file, which could be gone, and showed only its blurhash (#38); a failed load stayed failed | Yes: the source change is still an upstream bug; the retry, the Reduce Motion frame and the test flag stay ours. Kept local (decision 21.12., see #410); drafts exist |
| `Services/Timeline/TimelineItems/RoomTimelineItemView.swift` | Pictures sent together draw as one group; the row tells its views which message it shows (`\.timelineRowID`), does not animate a switch to another message, and leaves appear and disappear to the table; a separator can be a renamed thread's line (`Shim/ChatThreadRenames.swift`), and the yes to a request is a line in the middle (`Shim/ChatConversations.swift`) | Picture groups (#480, in #484); a reused cell shows another message (#520); hub#143; hub#234 | No: our design, and the row reuse set (#520) |
| `Services/Timeline/TimelineItems/RoomTimelineItemViewState.swift` | A row knows its part in a picture group | As above | No: our design |

## Services and the SDK

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `Services/Client/ClientProxyProtocol.swift` | The client protocol cut to the members the copied views use | The rest of Element X's client is not copied; `Shim/ChatClientProxy.swift` implements this | No: our cut |
| `Services/Session/UserSessionProtocol.swift` | The session without calls, notifications and app hooks | Left out of the copy (`Shim/LeftOut.swift`) | No: our cut |
| `Services/Room/JoinedRoomProxy.swift` | Membership, name, topic and avatar events hidden in every timeline, the focused ones too; no reporting of undecryptable events; the typing line names people by display name or short ID, and anew once the members are loaded (`Shim/ChatTypingNames.swift`), takes the name from the SDK's store when someone starts to type, and asks the server at the first opening who types already (`TypingNow` in the app); a thread's timeline gets the replies the SDK's copy lacks (`Shim/ChatMissingReplies.swift`); in a conversation of two a thread's replies stand in the timeline (`Shim/ChatConversations.swift`) | A bot runs our rooms, so those events are noise (#27); our rooms are not encrypted; the typing line showed full IDs (hub#138), kept the old name of someone renamed while the room was open, and left out who typed before it opened; a thread opened without a reply that came while the app was away (hub#203); a conversation has no threads (hub#234) | No: our rooms |
| `Services/Room/RoomMember/RoomMemberProxy.swift` | Two people with the same name are told apart by the short ID | Short IDs (#463) | No: our ID rule |
| `Services/Room/RoomSummary/RoomEventStringBuilder.swift` | Room list lines name a sender without a name by the short ID | Short IDs (#463) | No: our ID rule |
| `Services/Timeline/TimelineItems/RoomStateEventStringBuilder.swift` | State lines name people by the short ID | Short IDs (#463) | No: our ID rule |
| `Services/Timeline/TimelineItems/RoomTimelineItemFactory.swift` | A message the bot erased for a deleted account reads "Account wurde gelöscht"; a deleted message shows as removed even where the SDK lost the deletion; short IDs; notes which emote is the yes to a request, and shows a request's invitation as its sender's message (`Shim/ChatConversations.swift`) | Account deletion (#184); #577: the SDK can hand a deletion to the wrong thread; #463; hub#234 | No: our accounts |
| `Services/Timeline/TimelineItemSender.swift` | A deleted account shows "Gelöschtes Konto" without a picture; an own row with no profile yet shows the account's own name | Account deletion (#184); the first comment showed a short ID while it was sent (#456, #511) | No: the missing own profile comes from how our rooms are set up; deleted accounts are ours |
| `Services/Timeline/TimelineItemProvider.swift` | When the SDK empties a timeline, the list keeps its rows until the posts are loaded again, and each post its row (`Shim/ChatRefill.swift`) | After a block an open room or thread was empty for a second or two, and the reader's place was lost (#619, #627) | No: the SDK would have to keep what the change does not touch |
| `Services/Timeline/TimelineItemProxy.swift` | No SDK mocks import; each local echo reports its upload progress; a message the network kept back shows as being sent | Mocks are not copied; the upload progress bar (#23); the SDK sends it later, and our rows showed nothing, as if it were sent (#606) | No: our cut and feature |
| `Services/Timeline/TimelineController/TimelineController.swift` | Read state at once in the app's lists before the receipt comes back; GIFs sent by their mxc; the "Neu" divider placed when the read position arrives late; erased replies kept; the lines where a thread was renamed; the own name on a first comment; the fully read marker followed from the timeline, its first rebuild only after the first items; the "Neu" divider above the first new message for a whole visit (`Shim/ChatVisit.swift`, #551), and sending what was seen left to the app; a conversation of two asks for a private receipt and keeps its first message out of the folded lines, and a deletion there goes out without a reason (hub#234); no update lost while the rows of an earlier one are built (`Shim/EveryValue.swift`) | Reading position and receipts (#296, #440, #455); #78; #184; #456; hub#143; SDK 26.12 moved the marker to the timeline (#462, #508); a thread could open blank (hub#142) | No: ours |
| `Services/Timeline/TimelineProxy.swift` | Attachments go through `sendAttachment`; the fully read marker and its updates; a thread's "start reached" without its root is taken back; room-open timing marks; the posting notice before a send, but not in a conversation of two (hub#234); caption mentions; deleted replies stay deleted; the app hears of a deleted message at once; a thread's missing replies stand among its items, and a reaction, an edit or a deletion goes to the timeline that holds them (`Shim/ChatMissingReplies.swift`); an open room or thread the SDK emptied asks for its posts again (`Shim/ChatRefill.swift`); a thread whose root the SDK dropped counts as not at its start | SDK 26.12 deprecates the five send calls and moved the marker (#508); the SDK said "start reached" from a cached chunk, so a discussion showed only its newest replies (#99); start-up timing (#60); #39; #149; a Blog thread's public file holds a deleted reply for up to a minute (#476); hub#203; the SDK forgets every room's posts when the ignore list changes, and an open thread stayed blank after a block (#616, #619, #627); after a sync with a gap the SDK keeps only a thread's newest part, and the list never asked for the rest | No: not for Element X; the false thread start is a matrix-rust-sdk bug to report there |

## Packages

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `compound-ios/Package.swift` | Compound without its snapshot-test target and that target's dependency | The snapshot tests are not copied | No: our cut |

## SDK 26.12 adaptations

These patches only follow SDK 26.12 API changes; Element X adapts its own code to the same SDK. Check
each of them against upstream when we move the copy to a newer Element X release.

| Patch | What it changes | Why | Upstream |
|---|---|---|---|
| `Other/SDKListener.swift` | A listener for the timeline's fully read marker | SDK 26.12 moved `m.fully_read` from the room to the timeline (#462, #508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Screens/RoomPollsHistoryScreen/RoomPollsHistoryScreenViewModel.swift` | Ignores the new fully-read callback | The timeline controller has one more callback (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Services/Media/Provider/MediaLoader.swift` | Media calls pass no progress watcher and ask for still thumbnails | New parameters in SDK 26.12 (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Services/Room/RoomInfoProxy.swift` | Drops the room's fully read event | Gone from the room in SDK 26.12 (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Services/Room/RoomInfoProxyProtocol.swift` | As above, in the protocol | As above (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Services/Timeline/TimelineController/TimelineControllerProtocol.swift` | The active timeline's fully read marker and its callback | The marker is the timeline's in SDK 26.12 (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
| `Services/Timeline/TimelineProxyProtocol.swift` | The timeline's fully read marker and a publisher for its updates | As above (#508) | No: follows the SDK; upstream adapts its own code to the same SDK |
