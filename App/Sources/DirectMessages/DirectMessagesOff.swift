//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A build without direct messages (hub#234; DIRECT_MESSAGES in brand/*.env): what the rest of the
// app asks of them, with nothing behind it. None of their code and none of their words is in it.

#if !DIRECT_MESSAGES
import Combine
import IBChatKit
import SwiftUI

@MainActor
final class DirectMessages: ObservableObject {
    @Published private(set) var conversationIDs: Set<String> = []
    let isOn = false

    func isConversation(_ roomID: String) -> Bool { false }
    func conversations(with people: Set<String>) -> Set<String> { [] }
    func setInFront(_ inFront: Bool) {}
    func lookNow(isFirst: Bool) async -> Bool { true }
    func route(toRequest id: String?) -> Router.DirectRoute? { nil }
    func stop() {}
    static func forget(userID: String) { SharedStorage.conversations = [] }
}

extension ChatSession {
    var partners: [String: ForYouModel.Conversation.Person] { [:] }
    func talks(known: [String: ForYouModel.Talk]) -> [String: ForYouModel.Talk] { [:] }
    func attachDirectMessages() {}
    func readConversation(_ roomID: String) async {}
    func messageOffer(to userID: String) async -> ChatMessageOffer? { nil }
    func readConversations(with userID: String) -> [() async -> Void] { [] }
}

enum DirectMessagesTexts {
    static let title = ""
    static func spoken(_ mark: ChatNews.Mark) -> String { "" }
    static func unread(_ count: Int) -> String { "" }
    static func notice(acceptedBy name: String?, by other: String) -> String { "" }
}

struct DirectsScreen: View {
    let session: ChatSession
    let router: Router
    var body: some View { EmptyView() }
}

struct DirectScreen: View {
    let route: Router.DirectRoute
    let session: ChatSession
    let router: Router
    var body: some View { EmptyView() }
}

struct ConversationScreen: View {
    let roomID: String
    let eventID: String?
    let screens: ChatScreenProviding
    let session: ChatSession
    let router: Router
    let card: CGFloat?
    var body: some View { EmptyView() }
}
#endif
