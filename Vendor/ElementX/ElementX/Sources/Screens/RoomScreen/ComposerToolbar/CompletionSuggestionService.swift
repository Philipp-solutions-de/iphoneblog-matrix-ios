//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Combine
import Foundation

private enum SuggestionTriggerRegex {
    /// Matches any string of characters after an @ or # that is not a whitespace
    static let atOrHash = /[@#]\S*/
    
    static let at: Character = "@"
    static let hash: Character = "#"
}

final class CompletionSuggestionService: CompletionSuggestionServiceProtocol {
    private let roomProxy: JoinedRoomProxyProtocol
    private var canMentionAllUsers = false
    
    private(set) var suggestionsPublisher: AnyPublisher<[SuggestionItem], Never> = Empty().eraseToAnyPublisher()
    /// iPhoneBlog: whether the ＠ list is open in a room with authors imported from Slack, who
    /// can't be mentioned; the composer then says so above the list (ImportedAuthor.mentionHint).
    private(set) var importedAuthorsHintPublisher: AnyPublisher<Bool, Never> = Empty().eraseToAnyPublisher()
    /// iPhoneBlog: whether the ＠ list is open in an article discussion, which offers only the
    /// people there; the composer then says so above the list (ChatMentionScope.listHint, ios#450).
    private(set) var discussionHintPublisher: AnyPublisher<Bool, Never> = Empty().eraseToAnyPublisher()
    
    private let suggestionTriggerSubject = CurrentValueSubject<SuggestionTrigger?, Never>(nil)
    
    private var cancellables = Set<AnyCancellable>()
    
    private var updateMembersTask: Task<Void, Never>?
    
    /// iPhoneBlog: in an article discussion, the people who wrote in it (ChatMentionScope);
    /// nil everywhere else.
    private let threadRootEventID: String?
    private let participantsSubject: CurrentValueSubject<Set<String>?, Never>
    private var updateParticipantsTask: Task<Void, Never>?
    
    init(roomProxy: JoinedRoomProxyProtocol,
         roomListPublisher: AnyPublisher<[RoomSummary], Never>,
         threadRootEventID: String? = nil) {
        self.roomProxy = roomProxy
        self.threadRootEventID = threadRootEventID
        participantsSubject = .init(ChatMentionScope.limits(roomID: roomProxy.id, threadRootEventID: threadRootEventID) ? [] : nil)
        
        suggestionsPublisher = suggestionTriggerSubject
            .combineLatest(roomProxy.membersPublisher, roomListPublisher, participantsSubject)
            .map { [weak self, ownUserID = roomProxy.ownUserID] suggestionTrigger, members, roomSummaries, participants -> [SuggestionItem] in
                guard let self,
                      let suggestionTrigger else {
                    return []
                }
                
                switch suggestionTrigger.type {
                case .user:
                    return membersSuggestions(suggestionTrigger: suggestionTrigger, members: members, ownUserID: ownUserID, participants: participants)
                case .room:
                    return roomSuggestions(suggestionTrigger: suggestionTrigger, roomSummaries: roomSummaries)
                case .emoji:
                    return EmojiCodes.suggestions(suggestionTrigger)
                }
            }
            // We only debounce if the suggestion is nil
            // iphoneblog: nor for an emoji's code, whose list is here already.
            .debounceAndRemoveDuplicates(on: DispatchQueue.main) { [weak self] _ in
                let type = self?.suggestionTriggerSubject.value?.type
                return type != nil && type != .emoji ? .milliseconds(500) : .milliseconds(0)
            }
        
        discussionHintPublisher = suggestionTriggerSubject
            .combineLatest(participantsSubject)
            .map { trigger, participants in trigger?.type == .user && participants != nil }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
        
        importedAuthorsHintPublisher = suggestionTriggerSubject
            .combineLatest(roomProxy.membersPublisher)
            .map { trigger, members in
                trigger?.type == .user && members.contains { ImportedAuthor.isImported($0.userID) }
            }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .eraseToAnyPublisher()
        
        roomProxy.infoPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] roomInfo in
                self?.updateRoomInfo(roomInfo)
            }
            .store(in: &cancellables)
        
        updateRoomInfo(roomProxy.infoPublisher.value)
        updateParticipants()
    }
    
    func processTextMessage(_ textMessage: String, selectedRange: NSRange) {
        setSuggestionTrigger(detectTriggerInText(textMessage, selectedRange: selectedRange))
    }
    
    func setSuggestionTrigger(_ suggestionTrigger: SuggestionTrigger?) {
        let isNewUserMention = suggestionTrigger?.type == .user && suggestionTriggerSubject.value?.type != .user
        
        suggestionTriggerSubject.value = suggestionTrigger
        
        // Refresh the members each time a new user suggestion is triggered to pull in the latest profiles.
        guard isNewUserMention, updateMembersTask == nil else { return }
        
        updateMembersTask = Task { [weak self, roomProxy] in
            await roomProxy.updateMembers()
            self?.updateMembersTask = nil
        }
        updateParticipants()
    }
    
    /// iPhoneBlog: who wrote in the discussion so far, fetched again with each new ＠.
    private func updateParticipants() {
        guard participantsSubject.value != nil, let threadRootEventID, updateParticipantsTask == nil else { return }
        updateParticipantsTask = Task { [weak self, roomID = roomProxy.id] in
            let participants = await ChatMentionScope.participants(roomID, threadRootEventID)
            guard let self else { return }
            participantsSubject.value = participants
            updateParticipantsTask = nil
        }
    }
    
    /// iPhoneBlog: whether a mention may go out from this composer, checked again at sending
    /// (a pill pasted in or kept in a draft). Everyone outside an article discussion, except an
    /// author imported from Slack.
    func mayMention(userID: String) -> Bool {
        guard !ImportedAuthor.isImported(userID) else { return false }
        guard let participants = participantsSubject.value else { return true }
        let bots = ChatKitBots.ids
        return ChatMentionScope.mayMention(userID, participants: participants,
                                           team: Self.team(of: roomProxy.membersPublisher.value, bots: bots), bots: bots)
    }
    
    /// iPhoneBlog: whether "@room" may go out from this composer.
    var mayMentionEveryone: Bool {
        ChatMentionScope.mayMentionEveryone(participants: participantsSubject.value)
    }
    
    private static func team(of members: [RoomMemberProxyProtocol], bots: Set<String>) -> Set<String> {
        ChatMentionScope.team(powerLevels: members.reduce(into: [:]) { levels, member in
            switch member.powerLevel {
            case .infinite: levels[member.userID] = .max
            case .value(let value): levels[member.userID] = value
            }
        }, bots: bots)
    }
    
    // MARK: - Private
    
    private func updateRoomInfo(_ roomInfo: RoomInfoProxyProtocol) {
        if let powerLevels = roomInfo.powerLevels {
            canMentionAllUsers = powerLevels.canOwnUserTriggerRoomNotification()
        }
    }
    
    private func membersSuggestions(suggestionTrigger: SuggestionTrigger,
                                    members: [RoomMemberProxyProtocol],
                                    ownUserID: String,
                                    participants: Set<String>?) -> [SuggestionItem] {
        // iPhoneBlog: in an article discussion only those who replied in it and the team.
        let bots = ChatKitBots.ids
        let team = Self.team(of: members, bots: bots)
        var membersSuggestion = members
            .compactMap { member -> SuggestionItem? in
                guard member.userID != ownUserID,
                      member.membership == .join,
                      ChatMentionScope.mayMention(member.userID, participants: participants, team: team, bots: bots),
                      Self.shouldIncludeMember(userID: member.userID, displayName: member.displayName, searchText: suggestionTrigger.text) else {
                    return nil
                }
                return .init(suggestionType: .user(.init(id: member.userID, displayName: member.displayName, avatarURL: member.avatarURL, status: member.status)),
                             range: suggestionTrigger.range, rawSuggestionText: suggestionTrigger.text)
            }
        
        if participants != nil {
            let order = ChatMentionScope.ordered(membersSuggestion.map(\.id), participants: participants)
            let byID = Dictionary(membersSuggestion.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            membersSuggestion = order.compactMap { byID[$0] }
        }
        
        if canMentionAllUsers,
           ChatMentionScope.mayMentionEveryone(participants: participants),
           !roomProxy.infoPublisher.value.isDM,
           Self.shouldIncludeMember(userID: PillUtilities.atRoom, displayName: PillUtilities.everyone, searchText: suggestionTrigger.text) {
            membersSuggestion
                .insert(SuggestionItem(suggestionType: .allUsers(roomProxy.details.avatar), range: suggestionTrigger.range, rawSuggestionText: suggestionTrigger.text), at: 0)
        }
        
        return membersSuggestion
    }
    
    private func roomSuggestions(suggestionTrigger: SuggestionTrigger,
                                 roomSummaries: [RoomSummary]) -> [SuggestionItem] {
        roomSummaries
            .compactMap { roomSummary -> SuggestionItem? in
                guard let canonicalAlias = roomSummary.canonicalAlias,
                      Self.shouldIncludeRoom(roomName: roomSummary.name, roomAlias: canonicalAlias, searchText: suggestionTrigger.text) else {
                    return nil
                }
                
                return .init(suggestionType: .room(.init(id: roomSummary.id,
                                                         canonicalAlias: canonicalAlias,
                                                         name: roomSummary.name,
                                                         avatar: roomSummary.avatar)),
                             range: suggestionTrigger.range, rawSuggestionText: suggestionTrigger.text)
            }
    }
    
    private func detectTriggerInText(_ text: String, selectedRange: NSRange) -> SuggestionTrigger? {
        let matches = text.matches(of: SuggestionTriggerRegex.atOrHash)
        let match = matches.first { matchResult in
            let lowerBound = matchResult.range.lowerBound.utf16Offset(in: matchResult.base)
            let upperBound = matchResult.range.upperBound.utf16Offset(in: matchResult.base)
            return selectedRange.location >= lowerBound
                && selectedRange.location <= upperBound
                && selectedRange.length <= upperBound - lowerBound
        }
        
        guard let match else {
            return EmojiCodes.trigger(text, selectedRange: selectedRange) // iphoneblog: hub#147
        }
        
        var suggestionText = String(text[match.range])
        let firstChar = suggestionText.removeFirst()
        
        switch firstChar {
        case SuggestionTriggerRegex.at:
            return .init(type: .user, text: suggestionText, range: NSRange(match.range, in: text))
        case SuggestionTriggerRegex.hash:
            return .init(type: .room, text: suggestionText, range: NSRange(match.range, in: text))
        default:
            return nil
        }
    }
    
    private static func shouldIncludeMember(userID: String, displayName: String?, searchText: String) -> Bool {
        // If the search text is empty give back all the results
        guard !searchText.isEmpty else {
            return true
        }
        let containedInUserID = userID.localizedStandardContains(searchText)
        
        let containedInDisplayName: Bool
        if let displayName {
            containedInDisplayName = displayName.localizedStandardContains(searchText)
        } else {
            containedInDisplayName = false
        }
        
        return containedInUserID || containedInDisplayName
    }
    
    private static func shouldIncludeRoom(roomName: String, roomAlias: String, searchText: String) -> Bool {
        // If the search text is empty give back all the results
        guard !searchText.isEmpty else {
            return true
        }
        return roomName.localizedStandardContains(searchText) || roomAlias.localizedStandardContains(searchText)
    }
}

extension PillUtilities {
    static var everyone: String {
        L10n.commonEveryone
    }
}
