//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Aufholen, the screens** (hub#202, design C): the stack, its end, and nothing to catch up on.
// The two buttons do everything; the swipe is a shortcut for them (right "Gelesen", left
// "Ungelesen lassen"), and VoiceOver has both as actions on the card.

import SwiftUI
import UIKit
import IBChatKit

struct CatchUpView: View {
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @ObservedObject private var store = ChatNewsStore.shared
    @ObservedObject private var blocked: BlockedPeople
    @StateObject private var walk: CatchUpWalk
    /// New for every opening: the cards are fetched fresh.
    @State private var loader: CatchUpLoader

    init(session: ChatSession, router: Router) {
        self.session = session
        self.router = router
        blocked = session.blocked
        _walk = StateObject(wrappedValue: CatchUpWalk(groups: CatchUpGroups.current(in: .shared, session.catchUpPlaces)))
        _loader = State(initialValue: session.makeCatchUpLoader())
    }

    var body: some View {
        NavigationStack(path: $router.catchUpPath) {
            content
                .background(Theme.background)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { router.closeCatchUp() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Schließen")
                            .accessibilityIdentifier("catchup.close")
                    }
                    ToolbarItem(placement: .principal) { title }
                }
                .navigationDestination(for: Router.ChatRoute.self) { route in
                    chatRouteScreen(route, screens: ChatScreens.element, session: session, router: router)
                }
        }
        .onChange(of: store.rooms) { _, _ in
            walk.update(with: CatchUpGroups.current(in: store, session.catchUpPlaces))
        }
        .onChange(of: blocked.ids) {
            walk.blockedChanged(CatchUpGroups.current(in: store, session.catchUpPlaces))
        }
        // The app's notices (a "Gelesen" that did not go through, C41) show over the stack too:
        // the one in MainView lies under this cover. The same words, the same 2.5 s.
        .overlay(alignment: .bottom) {
            if let notice = router.notice {
                Text(notice)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 110)
                    .transition(.opacity)
                    .accessibilityIdentifier("catchup.notice")
                    .task {
                        UIAccessibility.post(notification: .announcement, argument: notice)
                        try? await Task.sleep(for: .seconds(2.5))
                        withAnimation { router.notice = nil }
                    }
            }
        }
        .animation(.default, value: router.notice)
        // A link in a post goes the way of a link in a room; the card stays as it is.
        .environment(\.openURL, OpenURLAction { url in
            session.openURL(url)
            return .handled
        })
        // Here, not on MainView: its sheets cannot come up over this cover.
        .sheet(item: $router.profile) { person in ProfileSheet(person: person, session: session, router: router) }
    }

    @ViewBuilder private var title: some View {
        if walk.groups.isEmpty || walk.isAtEnd {
            Text("Aufholen").font(.headline)
        } else {
            let position = walk.position
            Text("\(position.number) von \(position.total)")
                .font(.headline)
                .monospacedDigit()
                .accessibilityIdentifier("catchup.position")
        }
    }

    @ViewBuilder private var content: some View {
        if walk.groups.isEmpty {
            CatchUpEmpty { router.closeCatchUp() }
        } else if let group = walk.current {
            VStack(spacing: 0) {
                ProgressView(value: Double(walk.index), total: Double(max(1, walk.groups.count)))
                    .tint(Theme.teal)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 4)
                    .accessibilityLabel("Fortschritt")
                    .accessibilityValue("\(walk.index) von \(walk.groups.count) erledigt")
                // A stack: the next card stands behind, and the swipe uncovers it.
                ZStack {
                    if let next = walk.next {
                        CatchUpBackCard(card: loader.cached(next))
                            .scaleEffect(0.95, anchor: .bottom)
                            .offset(y: 10)
                            .task(id: next.id) {
                                guard let card = await loader.card(for: next) else { return }
                                ChatPosts.preload((card.before + card.new).map(\.post))
                            }
                    }
                    CatchUpStackCard(group: group, loader: loader, blocked: blocked, decide: decide, open: { open(group) })
                        .id(group.id)
                }
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, 12)
                .padding(.bottom, 22)
                CatchUpButtons(decide: decide)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.bottom, 12)
            }
        } else {
            CatchUpEnd(walk: walk, loader: loader, open: open, done: { router.closeCatchUp() })
        }
    }

    private func decide(_ outcome: CatchUpWalk.Outcome) {
        guard let group = walk.current else { return }
        if outcome == .read { session.catchUpRead(group, card: loader.cached(group)) }
        walk.decide(outcome)
    }

    /// "Im Thread öffnen": over the stack, and back leads to the same card.
    private func open(_ group: CatchUpGroup) {
        if let root = group.root, group.roomID == session.blogRoomID {
            // The article's title over its comments, as from the Threads list.
            router.catchUpPath.append(.discussion(rootEventID: root))
        } else if let root = group.root {
            router.catchUpPath.append(.thread(.init(roomID: group.roomID, rootEventID: root)))
        } else {
            router.catchUpPath.append(.room(group.roomID))
        }
    }
}

// MARK: - The card

struct CatchUpStackCard: View {
    let group: CatchUpGroup
    let loader: CatchUpLoader
    /// A block or unblock while the card is open: it is built again without, or with, them (ios#609).
    @ObservedObject var blocked: BlockedPeople
    let decide: (CatchUpWalk.Outcome) -> Void
    let open: () -> Void
    @State private var card: CatchUpCard?
    @State private var failed = false
    /// The pictures of a swipe half way (debug runs only): a still drag cannot be photographed.
    @State private var offset: CGFloat = {
        #if DEBUG
        TestSwitches.value("IPHONEBLOG_CATCHUP_SWIPE").flatMap(Double.init).map { CGFloat($0) } ?? 0
        #else
        0
        #endif
    }()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How far a swipe must go before letting go decides.
    private static let decides: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let card {
                // A swipe moves the card many times a second; its posts are not built again for it.
                CatchUpCardContent(card: card, isThread: group.root != nil, open: open).equatable()
            } else if failed {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Das ließ sich gerade nicht laden.").font(.body).foregroundStyle(Theme.ink2)
                    Button("Erneut versuchen") { Task { await load(again: true) } }
                        .foregroundStyle(Theme.teal)
                }
                .padding(16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .accessibilityIdentifier("catchup.card.failed")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The card's shape has the shadow: on the whole card every letter and picture had one too,
        // drawn anew with each move of a swipe.
        .background {
            CardShape.shape.fill(Theme.cell)
                .shadow(color: .black.opacity(abs(offset) > 0 ? 0.14 : 0.06), radius: abs(offset) > 0 ? 12 : 6, y: 3)
        }
        .overlay(CardShape.shape.stroke(Theme.line))
        .offset(x: reduceMotion ? 0 : offset)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(offset / 30)))
        .opacity(reduceMotion ? 1 - min(0.5, abs(offset) / 300) : 1)
        // Where the card was, not on it: in the gap the swipe opens, over the card behind, so the
        // title stays readable (design C). With Reduce Motion the card stays, and so does the pill.
        .overlay(alignment: offset > 0 ? .leading : .trailing) { swipeHint }
        .simultaneousGesture(drag)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("catchup.card")
        .accessibilityAction(named: "Gelesen") { decide(.read) }
        .accessibilityAction(named: "Ungelesen lassen") { decide(.leftUnread) }
        .task(id: group.id) { await load() }
        .onChange(of: blocked.ids) { _, ids in
            card = card?.without(ids)
            Task { await load(again: true) }
        }
    }

    private func load(again: Bool = false) async {
        failed = false
        if !again, let known = loader.cached(group) { card = known }
        if let fresh = await loader.card(for: group, again: again || card != nil) { card = fresh } else if card == nil { failed = true }
    }

    @ViewBuilder private var swipeHint: some View {
        if abs(offset) > 24 {
            let read = offset > 0
            Label(read ? "Gelesen" : "Ungelesen lassen", systemImage: read ? "checkmark" : "arrow.uturn.backward")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(read ? Color.white : Theme.ink)
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(read ? Theme.button : Theme.roomPill, in: Capsule())
                .padding(.horizontal, reduceMotion ? 14 : 4)
                .opacity(min(1, Double(abs(offset) - 24) / 60))
                .accessibilityHidden(true)
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                // Mostly sideways; scrolling the card stays scrolling.
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                offset = value.translation.width
            }
            .onEnded { value in
                let distance = value.predictedEndTranslation.width
                if abs(offset) > 0, abs(distance) > Self.decides {
                    let outcome: CatchUpWalk.Outcome = distance > 0 ? .read : .leftUnread
                    if reduceMotion {
                        decide(outcome)
                    } else {
                        withAnimation(.easeIn(duration: 0.18)) { offset = distance > 0 ? 600 : -600 }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { decide(outcome) }
                    }
                } else {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.3)) { offset = 0 }
                }
            }
    }
}

/// The next card, behind the current one: its title, the rest left to the card itself.
struct CatchUpBackCard: View {
    let card: CatchUpCard?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let card {
                Text(card.roomName.map { "#\($0) · Thread" } ?? "Raum").font(.footnote).foregroundStyle(Theme.ink3)
                Text(card.title).font(.headline).foregroundStyle(Theme.ink).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { CardShape.shape.fill(Theme.cell).shadow(color: .black.opacity(0.06), radius: 6, y: 2) }
        .overlay(CardShape.shape.stroke(Theme.line))
        .accessibilityHidden(true)
    }
}

struct CatchUpCardContent: View, Equatable {
    let card: CatchUpCard
    let isThread: Bool
    let open: () -> Void

    nonisolated static func == (one: Self, other: Self) -> Bool { one.card == other.card && one.isThread == other.isThread }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(card.roomName.map { "#\($0) · Thread" } ?? "Raum")
                            .font(.footnote)
                            .foregroundStyle(Theme.ink3)
                        if let mentions = card.mentions {
                            NewsMark(mark: .mentions(mentions))
                        }
                    }
                    Label { Text(card.title).font(.headline).foregroundStyle(Theme.ink) } icon: {
                        Image(systemName: isThread ? "bubble.left.and.text.bubble.right" : "number")
                            .foregroundStyle(Theme.ink2)
                    }
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("catchup.card.title")
                }
                ForEach(CatchUpCard.rows(card.before)) { row in CatchUpRowView(row: row).opacity(0.55) }
                if !card.before.isEmpty, !card.new.isEmpty {
                    HStack(spacing: 8) {
                        Rectangle().fill(Theme.teal).frame(height: 1)
                        Text("Neu").font(.caption.weight(.semibold)).foregroundStyle(Theme.teal)
                        Rectangle().fill(Theme.teal).frame(height: 1)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Ab hier neu")
                }
                if card.more > 0 {
                    // Older than those below, and "Gelesen" reads them too.
                    Text(card.more == 1 ? "und 1 weitere davor" : "und \(card.more) weitere davor")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Theme.ink3)
                        .accessibilityIdentifier("catchup.more")
                }
                ForEach(CatchUpCard.rows(card.new)) { row in CatchUpRowView(row: row) }
                Button(action: open) {
                    Text(isThread ? "Im Thread öffnen" : "Im Raum öffnen").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Theme.teal)
                .accessibilityIdentifier("catchup.open")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A post under its author's name, drawn as in its room (ChatPostView).
struct CatchUpRowView: View {
    let row: CatchUpCard.Row
    @Environment(\.openURL) private var openURL

    var body: some View {
        let line = row.lines[0], time = OneRooms.time(line.date)
        HStack(alignment: .top, spacing: 10) {
            InitialsAvatar(name: line.name, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(line.name).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink)
                    Text(time).font(.caption).foregroundStyle(Theme.ink3)
                }
                ChatPostView(posts: row.lines.map(\.post))
            }
        }
        // One element for the whole post; its links are actions on it.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(([line.name, time] + row.lines.map(\.post.spoken)).joined(separator: ", "))
        .accessibilityActions {
            ForEach(row.lines.flatMap(\.post.links), id: \.self) { link in
                Button("Link öffnen: \(link.host() ?? link.absoluteString)") { openURL(link) }
            }
        }
        .accessibilityIdentifier("catchup.post")
    }
}

struct CatchUpButtons: View {
    let decide: (CatchUpWalk.Outcome) -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) { leave; read }
            VStack(spacing: 10) { read; leave }
        }
    }

    private var leave: some View {
        Button { decide(.leftUnread) } label: {
            Text("Ungelesen lassen").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.roomPill, in: Capsule())
        .accessibilityIdentifier("catchup.leave")
    }

    private var read: some View {
        Button { decide(.read) } label: {
            Label("Gelesen", systemImage: "checkmark").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
        }
        .foregroundStyle(.white)
        .background(Theme.button, in: Capsule())
        .accessibilityIdentifier("catchup.read")
    }
}

// MARK: - The end, and nothing to do

struct CatchUpEnd: View {
    @ObservedObject var walk: CatchUpWalk
    let loader: CatchUpLoader
    let open: (CatchUpGroup) -> Void
    let done: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark").font(.system(size: 44, weight: .medium)).foregroundStyle(Theme.teal)
                        .padding(.top, 32).accessibilityHidden(true)
                    Text("Aufgeholt").font(.title2.weight(.bold)).foregroundStyle(Theme.ink)
                        .accessibilityIdentifier("catchup.end")
                    Text(summary).font(.subheadline).foregroundStyle(Theme.ink3).multilineTextAlignment(.center)
                    if !walk.leftUnread.isEmpty {
                        Text("Noch neu").font(.footnote.weight(.semibold)).foregroundStyle(Theme.ink3)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 24)
                        ForEach(walk.leftUnread) { group in row(group) }
                    }
                }
                .padding(.horizontal, Theme.Space.page)
            }
            Button(action: done) {
                Text("Fertig").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 50)
            }
            .foregroundStyle(.white)
            .background(Theme.button, in: Capsule())
            .padding(.horizontal, Theme.Space.page)
            .padding(.bottom, 12)
            .accessibilityIdentifier("catchup.done")
        }
    }

    private var summary: String {
        let left = walk.leftUnread.count
        return "\(walk.readCount) gelesen, \(left) ungelesen gelassen"
    }

    private func row(_ group: CatchUpGroup) -> some View {
        let card = loader.cached(group)
        return HStack(spacing: 10) {
            Circle().fill(Theme.oneRed).frame(width: 8, height: 8).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(card?.title ?? "…").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.ink).lineLimit(2)
                if let room = card?.roomName {
                    Text("Thread in #\(room)").font(.caption).foregroundStyle(Theme.ink3)
                }
            }
            Spacer(minLength: 8)
            Button("Öffnen") { open(group) }.font(.subheadline.weight(.semibold)).foregroundStyle(Theme.teal)
        }
        .padding(12)
        .background(Theme.surface, in: CardShape.shape)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("catchup.left")
    }
}

struct CatchUpEmpty: View {
    let back: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Spacer()
            Image(systemName: "checkmark").font(.system(size: 40, weight: .medium)).foregroundStyle(Theme.ink3).accessibilityHidden(true)
            Text("Nichts aufzuholen").font(.title3.weight(.bold)).foregroundStyle(Theme.ink)
                .accessibilityIdentifier("catchup.empty")
            Text("Du hast alles gelesen.").font(.subheadline).foregroundStyle(Theme.ink3)
            Button(action: back) {
                Text("Zurück zu #one").font(.subheadline.weight(.semibold)).padding(.horizontal, 18).padding(.vertical, 10)
            }
            .foregroundStyle(.white)
            .background(Theme.button, in: Capsule())
            .padding(.top, 8)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}
