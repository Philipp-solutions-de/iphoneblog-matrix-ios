import IBChatKit
import OSLog
import SwiftUI

/// A thread, opened only on its real root.
///
/// A link, a push or a list can carry the ID of a reply in the thread instead of its root. A
/// thread timeline built on a reply sends its read receipts with that reply as `thread_id`, and
/// Synapse refuses each one with 400 "is not related to thread" (Alex's build, 2026-11-17, nine
/// times in #bugs; ReceiptsUITests). So the route's ID is checked against the server first: an
/// event with an m.thread relation is a reply, and the route moves to its root.
struct ResolvedThreadScreen: View {
    let thread: Router.ThreadRoute
    /// Element's views (ChatScreens).
    let screens: ChatScreenProviding
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    /// Opened from "Für dich": at the new mention it lists the thread for (ios#551, C27). Without
    /// one, as from anywhere else: at the first reply not read yet.
    var atMention = false
    /// Over a screen without a navigation bar (a #one room): the header is drawn in the page and
    /// the bar hidden. With the bar, the interactive pop to the bar-less room let UIKit move
    /// the back arrow and the menu on their own, lagging and jumping behind the page (#330).
    var headerInPage = false
    /// An iPad card without a header (Threads, Für dich): the way to the room and the thread menu
    /// in its top corner (ThreadCardCorner).
    var onCard = false
    /// The Foyer's thread column: the ✕ at the header's end, in place of the way back.
    var close: (() -> Void)?
    @State private var checked: String?
    /// Whether the reader may name this thread now (ThreadNames' rule): only then the menu names it.
    @State private var mayRename = false

    var body: some View {
        Group {
            if checked == thread.rootEventID {
                // Element X's own header (the room's coloured letter) gives way to ThreadHeader.
                screens.discussionScreen(roomID: thread.roomID, rootEventID: thread.rootEventID, host: session,
                                         startPostInHeader: false)
                    .modifier(PageHeader(on: headerInPage && !router.wide) { pageHeader })
                    .toolbar {
                        if !headerInPage {
                            ToolbarItem(placement: .principal) {
                                ThreadHeader(thread: thread, session: session, router: router)
                            }
                        }
                        // For everyone: the notification switch (ios#418); naming for those who may.
                        // Never in the bar of an iPad card: the round button sat on the card's edge
                        // under the profile picture (Thorsten, 2026-12-10). There it stands in the
                        // page: cardHeader and ThreadCardCorner (hub#165).
                        if !headerInPage, !router.wide {
                            ToolbarItem(placement: .topBarTrailing) {
                                ThreadNameMenu(thread: thread, session: session, mayRename: mayRename)
                            }
                        }
                    }
                    .task(id: thread) {
                        mayRename = await session.threadNames.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID)
                    }
                    // A new title can take the right away (a member's first name) or give it.
                    .onReceive(session.threadNames.$names.dropFirst()) { _ in
                        Task { mayRename = await session.threadNames.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID) }
                    }
            } else if router.wide {
                // The card's header and corner stand from the start, at the card's edges.
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView()
            }
        }
        // On the iPad round both states: the ✕ and the way back work while the thread is checked.
        .modifier(PageHeader(on: headerInPage && router.wide) { cardHeader })
        .modifier(CardCorner(on: onCard) {
            ThreadCardCorner(thread: thread, session: session, router: router, isChecked: isChecked)
        })
        .task(id: thread) {
            // Right after launch the session may not answer yet: ask again for up to 30 s, then
            // open the thread as it came rather than not at all.
            let log = Logger(subsystem: Brand.bundleID, category: "receipts")
            for attempt in 0..<30 {
                let relation = await session.threadRelation(of: thread.rootEventID, in: thread.roomID)
                log.info("thread check \(attempt, privacy: .public): \(String(describing: relation), privacy: .public)")
                switch relation {
                case .some(.some(let root)) where root != thread.rootEventID:
                    router.correctThread(roomID: thread.roomID, from: thread.rootEventID, to: root)
                    return
                case .some:
                    focusMention()
                    checked = thread.rootEventID
                    return
                case nil:
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
            }
            focusMention()
            checked = thread.rootEventID
        }
    }

    /// The menu writes push rules and names under the thread's root, so it waits for the check.
    private var isChecked: Bool { checked == thread.rootEventID }

    private var backButton: some View { PageBackButton(id: "thread.back") }

    /// The thread's header in an iPad card of the Foyer (hub#165): the title and, at its right
    /// end, the thread menu, 16 points clear of the card's edge; before it the way back (a thread
    /// over the room), after it the ✕ (a thread beside the room). A long title is cut.
    private var cardHeader: some View {
        CardHeader {
            if close == nil { backButton }
            ThreadHeader(thread: thread, session: session, router: router)
                .frame(maxWidth: .infinity, alignment: .leading)
            ThreadCardMenu(thread: thread, session: session, isChecked: isChecked)
                .modifier(BackButtonSurface())
            if let close {
                Button(action: close) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
                .modifier(BackButtonSurface())
                .accessibilityLabel("Thread schließen")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("thread.cardHeader")
    }

    /// The bar's three parts in the page: the back button as the room draws it (a 44 pt glass
    /// circle), the header in the middle, the thread menu on the right.
    private var pageHeader: some View {
        HStack(spacing: 8) {
            backButton
            ThreadHeader(thread: thread, session: session, router: router)
                .frame(maxWidth: .infinity)
            ThreadNameMenu(thread: thread, session: session, mayRename: mayRename)
                .font(.system(size: 20))
                .frame(width: 44, height: 44)
                .modifier(BackButtonSurface())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Theme.background.ignoresSafeArea(edges: .top))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("thread.pageHeader")
    }

    private func focusMention() {
        guard atMention, let eventID = ChatNewsStore.shared.newMention(roomID: thread.roomID, root: thread.rootEventID,
                                                                       listed: thread.mention) else { return }
        screens.focus(roomID: thread.roomID, threadRootEventID: thread.rootEventID, eventID: eventID, isNews: true)
    }
}

/// The way back in a page without the navigation bar.
struct PageBackButton: View {
    let id: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.backward")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .modifier(BackButtonSurface())
        .accessibilityLabel("Zurück")
        .accessibilityIdentifier(id)
    }
}

/// The header in the page instead of the navigation bar (#330): the bar hidden, the header on
/// top of the page, and the system's back swipe turned on again (SwiftUI turns it off with the
/// bar). On an iPad card it begins at the card's top edge; CardChat, for messages that run up to that
/// edge, begins above it and cut a header's buttons off (hub#254).
struct PageHeader<Header: View>: ViewModifier {
    var on = true
    /// What the card around it lifts its content by (WideCard.barLift).
    var cardLift: CGFloat = 0
    /// A list beside the page has no way back in it, and no swipe.
    var goesBack = true
    @ViewBuilder let header: () -> Header

    func body(content: Content) -> some View {
        if on {
            content
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) { header() }
                .background { if goesBack { InteractiveBackSwipe() } }
                .padding(.top, cardLift)
        } else {
            content
        }
    }
}

/// A thread on an iPad card without a header: CardChat, and the corner over the messages. The timeline
/// hears how far down it reaches, so that the date and the button do not stand under it (ios#676).
private struct CardCorner<Corner: View>: ViewModifier {
    let on: Bool
    @ViewBuilder let corner: () -> Corner
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        if on {
            content.modifier(CardChat())
                .environment(\.chatTimelineCorner, max(0, height - CardChat().top))
                .overlay(alignment: .topTrailing) {
                    corner().onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
                }
        } else {
            content
        }
    }
}
