//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Requests (hub#234, design B): the ones others sent, with Annehmen and the three ways to decline,
// and the reader's own while it waits.

#if DIRECT_MESSAGES
import SwiftUI

/// "Anfragen". One request stands there whole, with its buttons; of several each is a card with its
/// whole text, so opening this is having seen them.
struct RequestsScreen: View {
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    @ObservedObject var router: Router
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if direct.requests.count == 1, let only = direct.requests.first {
                RequestView(request: only, session: session, direct: direct, router: router)
                    .id(only.id)
            } else if direct.requests.isEmpty {
                RequestClosed()
            } else {
                cards
            }
        }
        .requestTitle(direct.requests.count == 1 ? "Anfrage" : "Anfragen", wide: router.wide)
        // One that arrives while this is in front is on screen too; one behind a card, a conversation
        // or another tab, or with the app away, waits until this is back.
        .onChange(of: direct.hasNewRequest && router.showsRequests && scenePhase == .active, initial: true) { _, isSeen in
            if isSeen { direct.markSeen() }
        }
    }

    private var cards: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(direct.requests) { request in
                    Button { router.openDirect(.request(request.id)) } label: { card(request) }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("requests.card")
                }
            }
            .padding(Theme.Space.page)
        }
        .background(Theme.background)
    }

    private func card(_ request: DirectMessagesAnswer.Received) -> some View {
        let name = direct.name(of: request.from)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                MemberAvatar(userID: request.from, name: name, size: 36)
                Text(name).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.ink3)
            }
            Text(request.text).font(Theme.Font.body).foregroundStyle(Theme.ink).multilineTextAlignment(.leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: CardShape.shape)
        .accessibilityElement(children: .combine)
    }
}

/// One of several.
struct RequestScreen: View {
    let id: String
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    @ObservedObject var router: Router

    var body: some View {
        Group {
            if let request = direct.requests.first(where: { $0.id == id }) {
                RequestView(request: request, session: session, direct: direct, router: router)
            } else {
                RequestClosed()
            }
        }
        .requestTitle("Anfrage", wide: router.wide)
    }
}

private struct RequestClosed: View {
    var body: some View {
        ContentUnavailableView("Keine offene Anfrage", systemImage: "bubble.left",
                               description: Text("Sie ist beantwortet, zurückgezogen oder abgelaufen."))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.background)
            .accessibilityIdentifier("request.closed")
    }
}

private struct RequestView: View {
    let request: DirectMessagesAnswer.Received
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    let router: Router
    @State private var declines = false
    @State private var isWorking = false
    @State private var error: String?

    private var name: String { direct.name(of: request.from) }

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Button { session.openUser(userID: request.from) } label: {
                    VStack(spacing: 6) {
                        MemberAvatar(userID: request.from, name: name, size: 72)
                        Text(name).font(.system(size: 22, weight: .semibold)).foregroundStyle(Theme.ink).padding(.top, 4)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(name)
                .accessibilityHint("Öffnet das Profil")
                .accessibilityIdentifier("request.person")
                Text(request.text)
                    .font(Theme.Font.reading)
                    .foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
                    .background(Theme.tealSoft, in: CardShape.shape)
                    .padding(.top, 16)
                    .accessibilityIdentifier("request.text")
                HStack(spacing: 12) {
                    button("Ablehnen", color: Theme.ink, ground: Theme.roomPill, id: "request.decline") { declines = true }
                    button("Annehmen", color: .white, ground: Theme.button, id: "request.accept") { Task { await accept() } }
                }
                .disabled(isWorking)
                .padding(.top, 14)
                if isWorking { ProgressView().padding(.top, 8) }
                if let error { Text(error).font(Theme.Font.footnote).foregroundStyle(.red).accessibilityIdentifier("request.error") }
                Text("\(name) erfährt nicht, wenn du ablehnst.")
                    .font(Theme.Font.footnote).foregroundStyle(Theme.ink3)
                    .padding(.top, 8)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
        .sheet(isPresented: $declines) {
            DeclineSheet(name: name, days: direct.answer?.limits.againDays ?? 30) { way in Task { await decline(way) } }
        }
    }

    private func button(_ title: String, color: Color, ground: Color, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(Theme.Font.button).foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: Theme.Size.buttonHeight)
                .background(ground, in: CardShape.shape)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }

    private func accept() async {
        await work { () async throws(DirectMessagesFailure) -> Void in
            try await direct.accept(request)
            let room = request.id
            // The room comes with the next sync.
            for _ in 0..<100 where !session.rooms.rooms.contains(where: { $0.id == room }) { try? await Task.sleep(for: .milliseconds(100)) }
            router.replaceRequest(with: room)
        }
    }

    private func decline(_ way: DeclineWay) async {
        await work { () async throws(DirectMessagesFailure) -> Void in
            try await session.decline(request, way)
            router.replaceRequest(with: nil)
            router.notice = way.notice(name: name)
        }
    }

    private func work(_ work: () async throws(DirectMessagesFailure) -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        error = nil
        do { try await work() } catch {
            // Gone: this view goes with the request, so the notice says why.
            if error == .gone { router.notice = error.message(name: name) } else { self.error = error.message(name: name) }
        }
        isWorking = false
    }
}

enum DeclineWay: CaseIterable {
    case only, block, report

    func notice(name: String) -> String {
        switch self {
        case .only: "Anfrage abgelehnt."
        case .block: "Anfrage abgelehnt, \(name) ist blockiert."
        case .report: "Anfrage abgelehnt und gemeldet."
        }
    }
}

private struct DeclineSheet: View {
    let name: String
    let days: Int
    let choose: (DeclineWay) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text("Anfrage ablehnen").font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink).padding(.vertical, 8)
                    .accessibilityAddTraits(.isHeader)
                way("Nur ablehnen", DirectMessagesTexts.declineOnly(name: name, days: days), .only, id: "decline.only")
                way("Ablehnen und blockieren", "\(name) kann dir nie mehr schreiben.", .block, id: "decline.block")
                way("Ablehnen und melden", "Die Moderation sieht den Satz und wer ihn schrieb.", .report, id: "decline.report")
                Button("Abbrechen") { dismiss() }
                    .font(Theme.Font.button)
                    .tint(Theme.teal)
                    .frame(minHeight: Theme.Size.smallButtonHeight)
                    .accessibilityIdentifier("decline.cancel")
            }
            .padding(Theme.Space.page)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.group)
    }

    private func way(_ title: String, _ detail: String, _ way: DeclineWay, id: String) -> some View {
        Button {
            dismiss()
            choose(way)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(way == .only ? Theme.ink : .red)
                Text(detail).font(Theme.Font.footnote).foregroundStyle(Theme.ink3)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.cell, in: CardShape.shape)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(id)
    }
}

/// The reader's own request: its text, how long it waits, and "Zurückziehen".
struct SentRequestScreen: View {
    let id: String
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    @ObservedObject var router: Router
    @State private var isWorking = false
    @State private var error: String?

    private var sent: DirectMessagesAnswer.Sent? { direct.waiting.first { $0.id == id } }

    var body: some View {
        Group {
            if let sent { waiting(sent) } else { RequestClosed() }
        }
        .requestTitle(sent.map { direct.name(of: $0.to) } ?? "Anfrage", wide: router.wide)
        // Accepted while this is open: the conversation takes its place.
        .onChange(of: direct.isConversation(id)) { _, isOpen in if isOpen { router.replaceRequest(with: id) } }
    }

    private func waiting(_ sent: DirectMessagesAnswer.Sent) -> some View {
        let name = direct.name(of: sent.to)
        return ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Deine Anfrage").font(Theme.Font.name).foregroundStyle(Theme.ink)
                        Spacer()
                        Text(MentionRow.shortTime(Date(timeIntervalSince1970: Double(sent.sentTS) / 1000))).font(Theme.Font.time).foregroundStyle(Theme.ink3)
                    }
                    Text(sent.text).font(Theme.Font.reading).foregroundStyle(Theme.ink)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
                .background(Theme.tealSoft, in: CardShape.shape)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("sent.text")
                Image(systemName: "clock").font(.system(size: 26)).foregroundStyle(Theme.ink3).padding(.top, 18).accessibilityHidden(true)
                Text(DirectMessagesTexts.waiting(name: name, days: direct.answer?.limits.lapseDays ?? 14))
                    .font(Theme.Font.footnote).foregroundStyle(Theme.ink3).multilineTextAlignment(.center)
                Button("Zurückziehen") { Task { await withdraw(sent, name: name) } }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .tint(Theme.ink2)
                    .disabled(isWorking)
                    .accessibilityIdentifier("sent.withdraw")
                if let error { Text(error).font(Theme.Font.footnote).foregroundStyle(.red) }
            }
            .padding(Theme.Space.page)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.background)
    }

    private func withdraw(_ sent: DirectMessagesAnswer.Sent, name: String) async {
        isWorking = true
        error = nil
        do {
            try await direct.withdraw(sent)
            router.replaceRequest(with: nil)
            router.notice = "Anfrage zurückgezogen. " + DirectMessagesTexts.later(name: name, nil)
        } catch {
            if error == .gone { router.notice = error.message(name: name) } else { self.error = error.message(name: name) }
        }
        isWorking = false
    }
}

private extension View {
    /// In the bar on iPhone; on the iPad's card, which has no bar, above the content.
    @ViewBuilder func requestTitle(_ title: String, wide: Bool) -> some View {
        if wide {
            VStack(spacing: 0) {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .accessibilityAddTraits(.isHeader)
                self
            }
            .background(Theme.background)
            .modifier(CardChat())
        } else {
            navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        }
    }
}
#endif
