//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The room and thread screens behind ChatKitSession.roomView and threadView. They assemble
// Element X's timeline and composer view models as its room and thread coordinators do, and
// present the sheets those screens ask for (emoji picker, photo picker, upload preview).
// Everything Element X routes to its app (calls, polls, location, forwarding, reports) is
// either left out or handed to the app's ChatKitHost.

import Combine
import Compound
import MatrixRustSDK
import SwiftUI
import WysiwygComposer

// MARK: - Presenting sheets and notices

/// One screen's sheets and its toasts and spinners (Element X's user indicators).
@MainActor
final class ChatScreenPresenter: ObservableObject {
    struct Sheet: Identifiable {
        let id = UUID()
        let coordinator: CoordinatorProtocol
        let view: AnyView
    }

    /// The sheet on screen. A sheet that leaves, closed, swiped away or replaced by the next one
    /// (the photo picker by the upload preview), stops its own coordinator here. Stopping in the
    /// sheet's onDismiss stopped the wrong one: by then `sheet` already held the next screen,
    /// and the upload preview's preparation was cancelled before Senden could use it.
    @Published var sheet: Sheet? {
        didSet {
            if let oldValue, oldValue.id != sheet?.id { oldValue.coordinator.stop() }
        }
    }
    let userIndicatorController = UserIndicatorController()

    /// `inNavigation` gives screens with a toolbar (the upload preview's Abbrechen) the
    /// navigation bar Element X's navigation stack would.
    func present(_ coordinator: CoordinatorProtocol, inNavigation: Bool = false) {
        coordinator.start()
        let view = coordinator.toPresentable()
        sheet = Sheet(coordinator: coordinator, view: inNavigation ? AnyView(NavigationStack { view }) : view)
    }

    func dismiss() {
        sheet = nil
    }
}

/// A screen ChatKit builds asynchronously: the room proxy and timeline load first.
@MainActor
protocol ChatScreenCoordinator: AnyObject {
    func start()
    func stop()
    func toPresentable() -> AnyView
    /// Returns once the screen has messages to show, not an empty timeline with its spinner.
    func timelineShown() async
}

extension ChatScreenCoordinator {
    func timelineShown() async {}
}

/// Shows a spinner while the screen loads, then the screen with its sheets and notices.
struct ChatScreenLoader: View {
    let id: String
    let make: @MainActor (ChatScreenPresenter) async throws -> ChatScreenCoordinator

    @StateObject private var presenter = ChatScreenPresenter()
    @StateObject private var holder = CoordinatorHolder()
    @State private var failure: String?
    @Environment(\.chatScreenReady) private var ready
    @State private var place = ChatScreenPlace()

    var body: some View {
        Group {
            if let coordinator = holder.coordinator {
                coordinator.toPresentable()
            } else if let failure {
                ContentUnavailableView(L10n.commonError, systemImage: "exclamationmark.bubble",
                                       description: Text(failure))
            } else {
                ProgressView()
                    .accessibilityLabel(L10n.commonLoading)
                    .accessibilityIdentifier("chat.loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(.compound.bgCanvasDefault)
            }
        }
        .background { ChatScreenPlaceView(place: place).accessibilityHidden(true) }
        .task(id: id) {
            guard holder.coordinator == nil else { return }
            do {
                #if DEBUG
                // The UI test of the spinner's label (ios#540): the screen comes this many seconds late.
                if let wait = ProcessInfo.processInfo.environment["IPHONEBLOG_SLOW_CHAT_SCREEN"].flatMap(Double.init) {
                    try await Task.sleep(for: .seconds(wait))
                }
                #endif
                let coordinator = try await make(presenter)
                coordinator.start()
                holder.coordinator = coordinator
                ChatOpenTrace.mark("screen shown")
                if ready != nil {
                    await coordinator.timelineShown()
                    ready?()
                }
                await place.moveVoiceOver()
            } catch {
                MXLog.error("ChatKit could not open \(id): \(error)")
                #if DEBUG
                failure = "\(L10n.errorUnknown)\n\(error)"
                #else
                failure = L10n.errorUnknown
                #endif
                ready?() // the error shows instead of the timeline
            }
        }
        .sheet(item: $presenter.sheet) { sheet in
            // The sheet covers the screen, so its spinners and errors (preparing an upload,
            // a failed one) show on top of it, as Element X's window-wide indicators do.
            sheet.view.overlay {
                UserIndicatorPresenter(userIndicatorController: presenter.userIndicatorController)
                    .allowsHitTesting(presenter.userIndicatorController.activeIndicator?.type == .modal)
            }
        }
        .overlay {
            UserIndicatorPresenter(userIndicatorController: presenter.userIndicatorController)
                .allowsHitTesting(presenter.userIndicatorController.activeIndicator?.type == .modal)
        }
    }
}

/// Where a chat screen sits in its window, to move VoiceOver into it: it stood on the spinner,
/// which is gone (ios#540). On the iPad the room is one column of several, so "the first element
/// on screen" would be the wrong one.
@MainActor
private final class ChatScreenPlace {
    weak var view: UIView?

    func moveVoiceOver() async {
        guard UIAccessibility.isVoiceOverRunning else { return }
        await Task.yield()   // SwiftUI takes the spinner away first
        guard let view, let window = view.window else { return }
        let area = view.convert(view.bounds, to: window)
        UIAccessibility.post(notification: .screenChanged, argument: Self.messages(in: window, area: area))
    }

    /// The timeline's table in that area; nil lets VoiceOver choose.
    private static func messages(in view: UIView, area: CGRect) -> UITableView? {
        if let table = view as? UITableView, let window = table.window {
            let frame = table.convert(table.bounds, to: window)
            if area.contains(CGPoint(x: frame.midX, y: frame.midY)) { return table }
        }
        for child in view.subviews.reversed() where !child.isHidden {
            if let table = messages(in: child, area: area) { return table }
        }
        return nil
    }
}

private struct ChatScreenPlaceView: UIViewRepresentable {
    let place: ChatScreenPlace

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        place.view = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { }
}

/// Keeps a screen's coordinator alive for as long as SwiftUI keeps the view's state, and stops it
/// after (which saves the composer's draft).
@MainActor
private final class CoordinatorHolder: ObservableObject {
    @Published var coordinator: ChatScreenCoordinator?

    isolated deinit {
        coordinator?.stop()
    }
}

// MARK: - Sheets both screens open

/// The sheets the timeline asks for, shared by the room and thread screens.
@MainActor
private struct ChatSheets {
    let session: ChatKitSession
    let presenter: ChatScreenPresenter
    let timelineController: TimelineControllerProtocol
    /// The room, for the caption's @ suggestions.
    let roomProxy: JoinedRoomProxyProtocol
    /// The screen's timeline context, set once its timeline exists: pills in a caption need it.
    let timeline = ChatTimelineContextBox()
    /// Picked photos waiting above the composer, sent by its Senden (#233).
    let attachments: ChatAttachmentTray

    init(session: ChatKitSession, presenter: ChatScreenPresenter, timelineController: TimelineControllerProtocol,
         roomProxy: JoinedRoomProxyProtocol) {
        self.session = session
        self.presenter = presenter
        self.timelineController = timelineController
        self.roomProxy = roomProxy
        attachments = ChatAttachmentTray(onSend: timeline.goToEnd) { urls in
            MediaUploadPreviewScreenViewModel(mediaURLs: urls,
                                              caption: nil,
                                              title: nil,
                                              shouldShowCaptionWarning: false,
                                              galleryEnabled: false,
                                              mediaUploadingPreprocessor: MediaUploadingPreprocessor(userSettings: session.userSession.userSettings),
                                              timelineController: timelineController,
                                              clientProxy: session.clientProxy,
                                              userIndicatorController: presenter.userIndicatorController)
        }
    }

    func emojiPicker(selectedEmojis: Set<String>, continuation: EmojiPickerScreenContinuation) {
        let coordinator = EmojiPickerScreenCoordinator(parameters: .init(mode: .reaction,
                                                                         selectedEmojis: selectedEmojis,
                                                                         emojiProvider: session.emojiProvider,
                                                                         continuation: continuation))
        var cancellable: AnyCancellable?
        cancellable = coordinator.actions.sink { [presenter] action in
            switch action {
            case .dismiss:
                presenter.dismiss()
                cancellable?.cancel()
            }
        }
        presenter.present(coordinator)
    }

    func mediaPicker(source: MediaPickerScreenSource, caption: NSAttributedString) {
        let mode = MediaPickerScreenMode(source: source, selectionType: .multiple(galleryEnabled: false))
        let coordinator = MediaPickerScreenCoordinator(mode: mode,
                                                       userIndicatorController: presenter.userIndicatorController,
                                                       orientationManager: ChatOrientationManager()) { [self] action in
            switch action {
            case .selectedMediaAtURLs(let urls):
                // Into the strip above the composer, no preview (#233).
                attachments.add(urls)
                presenter.dismiss()
            case .cancel:
                presenter.dismiss()
            }
        }
        presenter.present(coordinator)
    }
}

// MARK: - Room

/// "Show this message in its room": set by a search result, taken by that room's screen when it
/// is (or becomes) live. Element X's own focus then loads the message in context. A request
/// with a thread root is for that thread's screen (a link to a reply), never the room's.
@MainActor
final class ChatFocusRequests: ObservableObject {
    struct Request: Equatable {
        let roomID: String
        let eventID: String
        var threadRootEventID: String?
        /// From a notification or Für dich: read up to there. Else a search hit or a link.
        var isNews = false

        var arrival: ChatNews.Arrival { isNews ? .notification : .search }
    }
    static let shared = ChatFocusRequests()
    @Published var pending: Request?
}

/// "Reply in thread": set by the thread button on a message, taken by that thread's screen,
/// which opens with the keyboard up. A tap on the message itself opens the thread to read.
@MainActor
final class ChatReplyRequests {
    static let shared = ChatReplyRequests()
    var rootEventID: String?

    /// Whether the thread with this root was opened to write in, once.
    func take(_ rootEventID: String) -> Bool {
        guard self.rootEventID == rootEventID else { return false }
        self.rootEventID = nil
        return true
    }
}


/// A channel or direct message. Element X's room coordinator, without the room screen view
/// model's calls, pinned messages, knock requests and identity warnings.
@MainActor
final class ChatRoomCoordinator: ChatScreenCoordinator {
    private let session: ChatKitSession
    private let roomProxy: JoinedRoomProxyProtocol
    private weak var host: ChatKitHost?
    private let screenViewModel: ThreadTimelineScreenViewModel
    private let timelineViewModel: TimelineViewModel
    private let timelineController: TimelineControllerProtocol
    private let composerViewModel: ComposerToolbarViewModel
    private let sheets: ChatSheets
    private var cancellables = Set<AnyCancellable>()

    private let opensAt: ChatReadStart.Start
    private var placeWatch: Task<Void, Never>?
    /// The reader opened something from the room, a menu over it, or left it or the app (ios#587).
    private var hasBeenAway = false

    /// - Parameter start: where the room opens (ChatReadStart).
    init(session: ChatKitSession, roomProxy: JoinedRoomProxyProtocol, start: ChatReadStart.Start, presenter: ChatScreenPresenter,
         host: ChatKitHost) {
        self.session = session
        self.roomProxy = roomProxy
        self.host = host

        let itemFactory = session.timelineItemFactory()
        opensAt = start
        // The first new message, unless a search result or a notification is about to show one of
        // its own.
        let pending = ChatFocusRequests.shared.pending
        let request = pending?.roomID == roomProxy.id && pending?.threadRootEventID == nil ? pending : nil
        ChatVisits.shared.open(.init(roomID: roomProxy.id, root: nil), start: start, request: request)
        let readPosition = request == nil ? ChatReadStart.shared.start(start.eventID) : nil
        let timelineController = session.timelineControllerFactory.buildTimelineController(roomProxy: roomProxy,
                                                                                            initialFocussedEventID: readPosition,
                                                                                            timelineItemFactory: itemFactory,
                                                                                            mediaProvider: session.userSession.mediaProvider)
        self.timelineController = timelineController
        sheets = ChatSheets(session: session, presenter: presenter, timelineController: timelineController, roomProxy: roomProxy)

        // The thread screen's view model holds what a conversation screen needs: title, avatar,
        // whether the reader may write, the media preview. It is not specific to threads.
        screenViewModel = ThreadTimelineScreenViewModel(roomProxy: roomProxy, userSession: session.userSession)

        timelineViewModel = TimelineViewModel(roomProxy: roomProxy,
                                              focussedEventID: readPosition,
                                              timelineController: timelineController,
                                              userSession: session.userSession,
                                              mediaPlayerProvider: session.mediaPlayerProvider,
                                              userIndicatorController: presenter.userIndicatorController,
                                              appMediator: session.appMediator(host: host),
                                              analyticsService: session.analytics,
                                              emojiProvider: session.emojiProvider,
                                              linkMetadataProvider: session.linkMetadataProvider,
                                              timelineControllerFactory: session.timelineControllerFactory)

        composerViewModel = ChatComposer.make(roomProxy: roomProxy, threadRootEventID: nil, session: session,
                                              itemFactory: itemFactory, timelineContext: timelineViewModel.context)
        sheets.timeline.context = timelineViewModel.context
        composerViewModel.attachments = sheets.attachments
    }

    func start() {
        timelineViewModel.actions
            .sink { [weak self] action in self?.handle(action) }
            .store(in: &cancellables)

        composerViewModel.actions
            .sink { [weak self] action in self?.timelineViewModel.process(composerAction: action) }
            .store(in: &cancellables)

        composerViewModel.start()

        // A search result asked to show a message here (ChatKitSession.focus).
        ChatFocusRequests.shared.$pending
            .compactMap { [roomID = roomProxy.id] in $0?.roomID == roomID && $0?.threadRootEventID == nil ? $0 : nil }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] request in
                ChatFocusRequests.shared.pending = nil
                ChatVisits.shared.goes(.init(roomID: request.roomID, root: nil), to: request.eventID, as: request.arrival)
                self?.timelineViewModel.context.send(viewAction: .focusOnEventID(request.eventID))
            }
            .store(in: &cancellables)

        ChatVisits.shared.ways[.init(roomID: roomProxy.id, root: nil)] = { [weak self] eventID in
            self?.timelineViewModel.context.send(viewAction: .focusOnEventID(eventID))
        }
        ChatVisits.shared.writes[.init(roomID: roomProxy.id, root: nil)] = { [weak self] in
            self.map { ChatWritingReport.isWriting($0.composerViewModel.context) } ?? false
        }
        if case .at(let eventID) = opensAt { watchPlace(eventID) }
        if opensAt == .notFound { lookLate() }
    }

    /// The room opened at its end without its place (C23): it goes on asking, and when the answer
    /// comes an untouched list goes to the first new message, once (ios#587).
    private func lookLate() {
        let place = ChatNewsStore.Place(roomID: roomProxy.id, root: nil)
        NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)
            .sink { [weak self] _ in self?.hasBeenAway = true }
            .store(in: &cancellables)
        // A message's menu, its reactions or who read it: something is open over the list.
        timelineViewModel.context.$viewState
            .map { $0.bindings.actionMenuInfo != nil || $0.bindings.reactionSummaryInfo != nil || $0.bindings.readReceiptsSummaryInfo != nil }
            .filter { $0 }
            .sink { [weak self] _ in self?.hasBeenAway = true }
            .store(in: &cancellables)
        placeWatch = Task { [weak self, client = session.clientProxy] in
            let answer = await ChatReadStart.late(client: client.client, roomID: place.roomID, ownUserID: client.userID,
                                                  within: ChatReadStart.lateLimit - ChatReadStart.patience)
            guard let self, !Task.isCancelled else { return }
            let late = ChatReadStart.late(answer: answer, known: ChatNewsStore.shared.sureOpening(roomID: place.roomID, root: nil),
                                          mayMove: mayMoveLate, isShown: { ChatVisits.shared.shows[place]?($0) == true })
            switch late {
            case .stays: break
            case .nothingNew: _ = ChatVisits.shared.change(place) { $0.hasNothingNew() }
            case .goes(let eventID): _ = ChatVisits.shared.goesLate(place, to: eventID, from: [.fallback])
            case .shows(let eventID):
                // Read as where the place was not found and all that is new is in sight (C31).
                guard ChatVisits.shared.visits[place]?.rule.arrival == .fallback else { return }
                _ = ChatVisits.shared.change(place) { $0.hasNothingNew() }
                ChatVisits.shared.starts(place, at: eventID)
            }
        }
    }

    /// Whether a late answer may move the list: the room is in front, and the reader neither writes
    /// nor has opened anything from it. The list's own touches are the visit rule's (`isUntouched`).
    private var mayMoveLate: Bool {
        !hasBeenAway && UIApplication.shared.applicationState == .active
            && !ChatWritingReport.isWriting(composerViewModel.context) && !Self.isVoiceOverOnMessage
    }

    /// The element that holds an accessibility element: SwiftUI's are no UIAccessibilityElement.
    private static func container(of element: Any) -> Any? {
        let key = NSSelectorFromString("accessibilityContainer")
        guard let object = element as? NSObject, object.responds(to: key) else { return nil }
        return object.perform(key)?.takeUnretainedValue()
    }

    /// VoiceOver's cursor rests on a message: the list does not move away under it.
    private static var isVoiceOverOnMessage: Bool {
        guard UIAccessibility.isVoiceOverRunning, let focused = UIAccessibility.focusedElement(using: .notificationVoiceOver) else { return false }
        var next: Any? = focused
        while let current = next {
            if current is UITableView { return true }
            next = (current as? UIView)?.superview ?? Self.container(of: current)
        }
        return false
    }

    /// The first new message did not come (the network, or it is gone): the controller then shows
    /// the live timeline, and the room stands at its end without having been read to it (C23).
    private func watchPlace(_ eventID: String) {
        placeWatch = Task { [weak self] in
            for _ in 0..<60 {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self, !Task.isCancelled else { return }
                let items = timelineController.timelineItems.compactMap { $0.id.eventID }
                if items.contains(eventID) { return }
                if !items.isEmpty, timelineController.timelineKind == .live {
                    return ChatVisits.shared.gaveUp(.init(roomID: roomProxy.id, root: nil), on: eventID)
                }
            }
        }
    }

    func stop() {
        placeWatch?.cancel()
        ChatVisits.shared.close(.init(roomID: roomProxy.id, root: nil))
        moveFullyRead()
        composerViewModel.stop()
        screenViewModel.stop()
    }

    /// The Neu divider follows m.fully_read, and Element X moves it only on "mark all read", so it
    /// stayed days old (Thorsten's #one/Allgemein, build 178). On leaving, it moves to the newest
    /// message the reader's receipts named this visit; never backwards.
    func moveFullyRead() {
        let seen = Set(ChatReadStart.shared.takeSeen(room: roomProxy.id))
        guard !seen.isEmpty else { return }
        let loaded = timelineController.timelineItems.compactMap { $0.id.eventID } // oldest first
        guard let newest = loaded.lastIndex(where: seen.contains) else { return }
        if let current = timelineController.fullyReadEventID {
            if let index = loaded.firstIndex(of: current) {
                guard newest > index else { return }
            } else if timelineController.timelineKind != .live {
                return // a window of older messages: the marker may be newer than all of it
            }
        }
        let eventID = loaded[newest]
        Task { [roomProxy] in _ = await roomProxy.timeline.sendReadReceipt(for: eventID, type: .fullyRead) }
    }

    /// The first messages are in (a cached room has them at once), or 1 s has passed; then a
    /// moment for the table to take them. The #one room bar swaps rooms after this.
    func timelineShown() async {
        for _ in 0..<20 where timelineController.timelineItems.isEmpty {
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(60))
    }

    func toPresentable() -> AnyView {
        let info = roomProxy.infoPublisher.value
        let conversation = ChatConversations.shared.rooms[roomProxy.id]
        let title = conversation?.name ?? (info.isDirect ? info.displayNameOrID : ChatKitStrings.channel(info.displayNameOrID))
        return AnyView(ChatRoomScreen(context: screenViewModel.context,
                                      timelineContext: timelineViewModel.context,
                                      onLeave: { [weak self] in
                                          self?.hasBeenAway = true
                                          self?.moveFullyRead()
                                      },
                                      composerToolbar: ComposerToolbar(context: composerViewModel.context),
                                      title: title,
                                      // The room's topic if it has one; no member count, which is the same
                                      // everywhere (Thorsten).
                                      subtitle: info.topic.flatMap { $0.isEmpty ? nil : $0 })
            .environment(\.chatComposerPlaceholder, ChatKitStrings.messageTo(title))
            .environment(\.chatAttachmentTray, sheets.attachments)
            // A conversation of two says it in the line of the yes (ChatConversations).
            .environment(\.chatShowsEncryptionNote, info.isDirect && conversation == nil))
    }

    private func handle(_ action: TimelineViewModelAction) {
        switch action {
        // The list's scroll direction and the composer's own state: no way of the reader's from here.
        // Scrolls and writing count by themselves (the visit rule, `mayMoveLate`).
        case .hasScrolled, .composer: break
        default: hasBeenAway = true // a thread, a photo, a profile, a picker: the reader went somewhere from here
        }
        switch action {
        case .displayThread(let itemID):
            guard let eventID = itemID.eventID else { return }
            host?.openThread(roomID: roomProxy.id, rootEventID: eventID)
        case .displayEmojiPicker(let selectedEmojis, let continuation):
            sheets.emojiPicker(selectedEmojis: selectedEmojis, continuation: continuation)
        case .displayCameraPicker:
            sheets.mediaPicker(source: .camera, caption: composerViewModel.context.plainComposerText)
        case .displayMediaPicker:
            sheets.mediaPicker(source: .photoLibrary, caption: composerViewModel.context.plainComposerText)
        case .displayDocumentPicker:
            sheets.mediaPicker(source: .documents(), caption: composerViewModel.context.plainComposerText)
        case .displayGIFLibrary:
            host?.pickGIF(roomID: roomProxy.id) { [weak self] gif in
                guard let self else { return }
                ChatGIFLibrary.send(gif, on: timelineController, timeline: sheets.timeline, host: host)
            }
        case .displayMediaUploadPreviewScreen(let mediaURLs):
            sheets.attachments.add(mediaURLs) // pasted: into the strip too (#233)
        case .displayMediaPreview(let mediaPreviewViewModel):
            screenViewModel.displayMediaPreview(mediaPreviewViewModel)
        case .displaySenderDetails(let userID):
            host?.openUser(userID: userID)
        case .displayRoom(let roomID, _):
            host?.openRoom(roomID: roomID)
        case .composer(let action):
            composerViewModel.process(timelineAction: action)
        case .displayReportContent(let itemID, _):
            if let eventID = itemID.eventID {
                host?.reportMessage(roomID: roomProxy.id, eventID: eventID)
            }
        default:
            // Calls, polls, location, forwarding and the pinned timeline are not part of our app.
            break
        }
    }
}

/// The room's name and topic as the title; none under the app's room bar, which names the room.
private struct RoomHeader: ViewModifier {
    let hidden: Bool
    let title: String
    let subtitle: String?
    let style: ChatKitStyle

    func body(content: Content) -> some View {
        if hidden {
            content
        } else {
            content
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 0) {
                            Text(title)
                                .font(style.fonts.roomTitle)
                                .foregroundStyle(style.colors.ink)
                            if let subtitle {
                                Text(subtitle)
                                    .font(style.fonts.roomSubtitle)
                                    .foregroundStyle(style.colors.ink3)
                            }
                        }
                        .lineLimit(1)
                    }
                }
        }
    }
}

/// The room screen: Element X's thread screen layout with the room's name as its title.
private struct ChatRoomScreen: View {
    @ObservedObject var context: ThreadTimelineScreenViewModelType.Context
    @ObservedObject var timelineContext: TimelineViewModelType.Context
    /// The room goes out of sight: m.fully_read follows what was read (ChatRoomCoordinator).
    let onLeave: () -> Void
    let composerToolbar: ComposerToolbar
    let title: String
    let subtitle: String?

    @ObservedObject private var conversations = ChatConversations.shared
    private var style: ChatKitStyle { ChatKitStyle.current }

    /// A conversation nobody can write in any more (the other one left, or a block) says so itself:
    /// the room's own rights only show it once the server took them.
    private var canWrite: Bool { conversations.rooms[timelineContext.viewState.roomID]?.isWritable != false }

    @Environment(\.chatRoomHeaderHidden) private var headerHidden
    @State private var composerHeight: CGFloat = 0
    @State private var composerTop: CGFloat?
    @Environment(\.chatTimelineTopFade) private var topFade

    var body: some View {
        TimelineView(timelineContext: timelineContext)
            .environment(\.chatTimelineBottomInset, composerHeight)
            .environment(\.chatComposerTop, composerTop)
            .modifier(ChatTimelineTopFade(height: topFade))
            .background(.compound.bgCanvasDefault)
            .modifier(RoomHeader(hidden: headerHidden, title: title, subtitle: subtitle, style: style))
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(style.colors.background, for: .navigationBar)
            .timelineMediaPreview(viewModel: $context.mediaPreviewViewModel)
            .onDisappear(perform: onLeave)
            .overlay(alignment: .top) {
                FloatingDateBadge(dateText: timelineContext.floatingDate?.formattedDateSeparator()) {
                    timelineContext.send(viewAction: .scrollToFirstItemForCurrentDate)
                }
                .accessibilityIdentifier("room.floatingDate")
                // Below a bar floating over the timeline (the #one room bar), not behind it
                // (ios#457): the timeline runs on under that bar, its top is the screen's.
                .chatFloatingDatePlace()
            }
            .overlay { ChatEmptyRoomNotice(roomID: timelineContext.viewState.roomID) }
            .overlay(alignment: .bottom) {
                // Tweetbot's way (Thorsten, 2026-11-19): the room opens where the reader stopped;
                // this goes to the newest. It replaces the "zur ersten springen" pill.
                ChatTimelineButtons(context: timelineContext)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if !canWrite {
                        Text(ChatKitStrings.conversationClosed)
                            .font(style.fonts.time)
                            .foregroundStyle(style.colors.ink3)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .accessibilityIdentifier("conversation.closed")
                    } else if context.viewState.canSendMessage {
                        composerToolbar
                    } else {
                        ComposerDisabledView()
                    }
                }
                .padding(.top, 8)
                .modifier(ChatComposerGround())
                .modifier(ChatComposerNoticePlace())
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composerTop = $0 }
                .environmentObject(timelineContext)
                .environment(\.timelineContext, timelineContext)
                .environment(\.shouldAutomaticallyLoadImages, !timelineContext.viewState.hideTimelineMedia)
            }
    }
}

// MARK: - Thread

/// One thread: Element X's thread coordinator as it is, with its sheets handled here.
@MainActor
final class ChatThreadCoordinator: ChatScreenCoordinator {
    private let coordinator: ThreadTimelineScreenCoordinator
    private let sheets: ChatSheets
    private let roomID: String
    private let rootEventID: String
    private let readPosition: String?
    private weak var missingReplies: ChatMissingReplies?
    private weak var host: ChatKitHost?
    private var cancellables = Set<AnyCancellable>()

    init(session: ChatKitSession, roomProxy: JoinedRoomProxyProtocol, rootEventID: String,
         presenter: ChatScreenPresenter, host: ChatKitHost) async throws {
        self.host = host
        roomID = roomProxy.id
        self.rootEventID = rootEventID
        let place = ChatNewsStore.Place(roomID: roomProxy.id, root: rootEventID)
        ChatNewsStore.shared.complete(place)
        let itemFactory = session.timelineItemFactory()
        // The first reply after this account's receipt (ChatReadStart), asked while the
        // timeline builds; not needed when a link names a reply.
        let linked = ChatFocusRequests.shared.pending.map { $0.roomID == roomProxy.id && $0.threadRootEventID == rootEventID } ?? false
        async let lookup = linked || !ChatReadStart.isOn ? .end : ChatThreadActivity.shared.start(roomID: roomProxy.id, rootEventID: rootEventID)
        let result = await session.timelineControllerFactory.buildThreadTimelineController(threadRootEventID: rootEventID,
                                                                                            initialFocussedEventID: nil,
                                                                                            roomProxy: roomProxy,
                                                                                            timelineItemFactory: itemFactory,
                                                                                            mediaProvider: session.userSession.mediaProvider)
        guard case let .success(timelineController) = result else { throw ChatKitError.threadUnavailable }
        sheets = ChatSheets(session: session, presenter: presenter, timelineController: timelineController, roomProxy: roomProxy)

        // A reply a link named (ChatFocusRequests), else the first reply not read yet
        // (ChatReadStart); nothing new opens at the end. Only the view model gets it: the
        // controller would focus the room's timeline, not the thread's, on an event it lacks.
        let readPosition: String?
        if let request = ChatFocusRequests.shared.pending, request.roomID == roomProxy.id,
           request.threadRootEventID == rootEventID {
            ChatFocusRequests.shared.pending = nil
            readPosition = ChatReadStart.shared.link(request.eventID)
            let known: ChatReadStart.Start = switch ChatNewsStore.shared.opening(roomID: roomProxy.id, root: rootEventID) {
            case .firstNew(let eventID): .at(eventID)
            default: .end
            }
            ChatVisits.shared.open(place, start: known, request: request)
        } else {
            let start = await lookup
            readPosition = ChatReadStart.shared.start(start.eventID)
            ChatVisits.shared.open(place, start: start)
        }
        self.readPosition = readPosition
        missingReplies = ChatMissingReplies.of(place)
        await missingReplies?.settle()
        let parameters = ThreadTimelineScreenCoordinatorParameters(userSession: session.userSession,
                                                                   roomProxy: roomProxy,
                                                                   focussedEventID: readPosition,
                                                                   timelineController: timelineController,
                                                                   mediaPlayerProvider: session.mediaPlayerProvider,
                                                                   emojiProvider: session.emojiProvider,
                                                                   linkMetadataProvider: session.linkMetadataProvider,
                                                                   completionSuggestionService: CompletionSuggestionService(roomProxy: roomProxy,
                                                                                                                            roomListPublisher: Just([]).eraseToAnyPublisher(),
                                                                                                                            threadRootEventID: rootEventID),
                                                                   appMediator: session.appMediator(host: host),
                                                                   analytics: session.analytics,
                                                                   composerDraftService: ComposerDraftService(roomProxy: roomProxy,
                                                                                                              timelineItemfactory: itemFactory,
                                                                                                              threadRootEventID: rootEventID),
                                                                   timelineControllerFactory: session.timelineControllerFactory,
                                                                   userIndicatorController: presenter.userIndicatorController)
        coordinator = ThreadTimelineScreenCoordinator(parameters: parameters)
        sheets.timeline.context = coordinator.timelineContext
        coordinator.attachments = sheets.attachments
    }

    func start() {
        ChatThreadActivity.shared.opened(roomID: roomID, rootEventID: rootEventID)
        coordinator.actions
            .sink { [weak self] action in self?.handle(action) }
            .store(in: &cancellables)
        coordinator.start()
        let place = ChatNewsStore.Place(roomID: roomID, root: rootEventID)
        if let readPosition { ChatThreadPlace.load(readPosition, of: place, in: sheets.timelineController) }
        ChatVisits.shared.writes[place] = { [weak self] in
            self.map { ChatWritingReport.isWriting($0.coordinator.composerContext) } ?? false
        }
        // Not on a timeline of its own: that would be the room's, not the thread's.
        ChatVisits.shared.ways[place] = { [weak self] eventID in
            guard let self else { return }
            ChatThreadPlace.load(eventID, of: place, in: sheets.timelineController) { [weak self] in
                self?.coordinator.timelineContext.send(viewAction: .focusOnEventID(eventID))
            }
        }
        loadRoot()
        if ChatReplyRequests.shared.take(rootEventID) {
            // The composer takes focus only once its view is on screen, after the push.
            focusTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                self?.coordinator.focusComposer()
            }
        }
    }

    private var focusTask: Task<Void, Never>?

    /// The thread's first message, with the reply count under it. A thread whose replies the
    /// app already synced starts with those replies but without its root when the root lies
    /// further back in the room (an older article's discussion, Philip's case); the screen
    /// pages back only on scrolling, which a short thread never does, so the root and its count
    /// never came. One page back brings the root (ThreadRootTests); a few at most.
    private func loadRoot() {
        rootLoad = Task { [weak self] in
            for _ in 0..<5 {
                try? await Task.sleep(for: .milliseconds(400))
                guard let self, !Task.isCancelled else { return }
                let controller = sheets.timelineController
                if controller.timelineItems.contains(where: { $0.id.eventID == self.rootEventID }) { return }
                guard case .success = await controller.paginateBackwards(requestSize: 20) else { return }
            }
        }
    }

    private var rootLoad: Task<Void, Never>?

    func stop() {
        rootLoad?.cancel()
        focusTask?.cancel()
        ChatVisits.shared.close(.init(roomID: roomID, root: rootEventID))
        missingReplies?.close()
        coordinator.stop()
    }

    func toPresentable() -> AnyView {
        AnyView(coordinator.toPresentable()
            .modifier(ChatWritingReport(context: coordinator.composerContext))
            .environment(\.chatComposerPlaceholder, ChatKitStrings.replyPlaceholder)
            .environment(\.chatAttachmentTray, sheets.attachments))
    }

    private func handle(_ action: ThreadTimelineScreenCoordinatorAction) {
        switch action {
        case .presentEmojiPicker(let selectedEmojis, let continuation):
            sheets.emojiPicker(selectedEmojis: selectedEmojis, continuation: continuation)
        case .presentMediaUploadPicker(let mode, let caption):
            sheets.mediaPicker(source: mode.source, caption: caption)
        case .presentMediaUploadPreviewScreen(let mediaURLs, _):
            sheets.attachments.add(mediaURLs) // pasted: into the strip too (#233)
        case .presentGIFLibrary:
            host?.pickGIF(roomID: roomID) { [weak self] gif in
                guard let self else { return }
                ChatGIFLibrary.send(gif, on: sheets.timelineController, timeline: sheets.timeline, host: host)
            }
        case .presentRoomMemberDetails(let userID):
            host?.openUser(userID: userID)
        case .presentReportContent(let itemID, _):
            if let eventID = itemID.eventID {
                host?.reportMessage(roomID: roomID, eventID: eventID)
            }
        default:
            break
        }
    }
}

// MARK: - Composer

/// Element X's composer: markdown in plain-text mode, its formatting toolbar behind + ›
/// Textformatierung, mentions and replies.
@MainActor
enum ChatComposer {
    static func make(roomProxy: JoinedRoomProxyProtocol, threadRootEventID: String?, session: ChatKitSession,
                     itemFactory: RoomTimelineItemFactoryProtocol, timelineContext: TimelineViewModel.Context) -> ComposerToolbarViewModel {
        let wysiwygViewModel = WysiwygComposerViewModel(minHeight: ComposerConstant.minHeight,
                                                        maxCompressedHeight: ComposerConstant.maxHeight,
                                                        maxExpandedHeight: ComposerConstant.maxHeight,
                                                        parserStyle: .elementX)
        return ComposerToolbarViewModel(initialText: nil,
                                        roomProxy: roomProxy,
                                        wysiwygViewModel: wysiwygViewModel,
                                        completionSuggestionService: CompletionSuggestionService(roomProxy: roomProxy,
                                                                                                 roomListPublisher: Just([]).eraseToAnyPublisher(),
                                                                                                 threadRootEventID: threadRootEventID),
                                        mediaProvider: session.userSession.mediaProvider,
                                        mentionDisplayHelper: ComposerMentionDisplayHelper(timelineContext: timelineContext),
                                        userSettings: session.userSession.userSettings,
                                        analyticsService: session.analytics,
                                        composerDraftService: ComposerDraftService(roomProxy: roomProxy,
                                                                                   timelineItemfactory: itemFactory,
                                                                                   threadRootEventID: threadRootEventID))
    }
}

// MARK: - Our own strings

/// Texts ChatKit adds to Element X's. German, like the rest of the app.
enum ChatKitStrings {
    static func replies(_ count: Int) -> String {
        count == 0 ? "Noch keine Antworten" : count == 1 ? "1 Antwort" : "\(count) Antworten"
    }

    /// A thread's card before its count is known.
    static let repliesUnknown = "Antworten"

    /// In place of the composer in a conversation that takes no more messages. Never why.
    #if DIRECT_MESSAGES
    static let conversationClosed = "In diesem Gespräch kannst du nichts mehr schreiben."
    #else
    static let conversationClosed = ""
    #endif

    /// Composer placeholder in a channel and in a thread.
    static func messageTo(_ roomName: String) -> String { "Nachricht an \(roomName)" }

    /// A channel's name with one "#" and no space (Thorsten, 2026-12-01: "#bugs statt # bugs"): "#Fotos", and "#one-Chat" as it is (it carries its own).
    static func channel(_ name: String) -> String { name.hasPrefix("#") ? name : "#\(name)" }
    static let replyPlaceholder = "Antworten…"
    /// In a thread whose replies the server refuses (ios#640).
    static let repliesMissing = "Ältere Antworten fehlen noch"
    static let tryAgain = "Nochmal"
    static let tryAgainHint = "Fragt sofort nach den fehlenden Antworten."
    /// A message's menu: reply with the message quoted above, as the web shows it (issue 430).
    static let quoteReply = "Mit Zitat antworten"
    /// The buttons of a message's right swipe (hub#145).
    static let quote = "Zitieren"
    static let openThread = "Thread öffnen"
    static let playVideo = "Video abspielen"
    static let playsVideo = "Zeigt das Video im Chat"
    static let videoFails = "Das Video lässt sich gerade nicht laden."
    static let videoRefused = "Dieses Video lässt sich hier nicht abspielen."
    static let openVideoPage = "Auf YouTube öffnen"
    /// The Threads list's swipe actions (asked for on 2026-12-05).
    static let pin = "Anpinnen"
    static let unpin = "Lösen"
    static let markRead = "Als gelesen markieren"
    static let markUnread = "Als ungelesen markieren"
    static let markAllRead = "Alles gelesen"
    static let markReadShort = "Gelesen"
    static let pinned = "angepinnt"
    /// The Threads list's sections; the third, "Stumm", is named after its step (ChatStep).
    static let sectionPinned = "Angeheftet"
    static let sectionRecent = "Neueste"
    static let showMore = "Mehr anzeigen"
    /// The title of a thread card for a thread without a name (design C+), and VoiceOver's word for it.
    static let unnamedThread = "Thread"

    /// "Letzte Antwort vor 5 Min.", "Letzte Antwort gerade eben".
    static func lastReply(_ date: Date, now: Date = .now) -> String {
        if now.timeIntervalSince(date) < 60 { return "Letzte Antwort gerade eben" }
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .short
        return "Letzte Antwort " + formatter.localizedString(for: date, relativeTo: now)
    }

    /// The Threads row at the top of #one-Chat.
    static let threadsTitle = "Threads"

    /// Under a photo, video or file while it uploads.
    static let uploading = "Wird hochgeladen"

    /// The Threads tab when it is empty.
    static let noThreadsTitle = "Noch keine Threads"
    static let noThreadsText = "Hier stehen die Threads aus allen Räumen."
    /// Every thread there is belongs to a muted room.
    static let allThreadsMutedTitle = "Keine Threads"
    static let allThreadsMutedText = "Threads aus stummen Räumen stehen hier nicht. Du findest sie im Raum."
    /// The server gave no answer, and the device knows no thread (ios#596).
    static let noConnectionTitle = "Keine Verbindung"
    static let threadsNoConnectionText = "Die Threads laden, sobald das Netz wieder da ist."

}

extension EnvironmentValues {
    /// The composer's placeholder for this screen; nil keeps Element X's.
    @Entry var chatComposerPlaceholder: String?
    /// Whether the composer says the room is not end-to-end encrypted: in direct messages only.
    @Entry var chatShowsEncryptionNote = false
}

/// Tells the app whether someone writes in this screen's composer (`chatWriting`).
private struct ChatWritingReport: ViewModifier {
    @ObservedObject var context: ComposerToolbarViewModel.Context
    @Environment(\.chatWriting) private var report

    /// The field has the keyboard, or holds a text or waiting photos.
    private var writing: Bool { Self.isWriting(context) }

    static func isWriting(_ context: ComposerToolbarViewModel.Context) -> Bool {
        context.composerFocused || !context.plainComposerText.string.isEmpty
            || !context.viewState.composerEmpty || context.viewState.hasAttachments
    }

    func body(content: Content) -> some View {
        content.onChange(of: writing, initial: true) { report?(writing) }
    }
}

/// Holds a screen's timeline context for its sheets, which are made before the timeline.
@MainActor
final class ChatTimelineContextBox {
    weak var context: TimelineViewModel.Context?

    /// The reader sent something: they see it at the end.
    func goToEnd() { context?.send(viewAction: .scrollToBottom) }
}

/// "Zum Ende springen": the capsule over the composer while the reader is not at the newest
/// message, in the style of the pill it replaces.
struct ChatJumpToEndButton: View {
    let isHidden: Bool
    /// The new posts further down (C35).
    var newCount = 0
    let action: () -> Void

    var body: some View {
        if !isHidden {
            // A round glass button with an arrow at the right, as Slack has it, on every width
            // (Thorsten, 2026-12-10).
            Button(action: action) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.compound.iconPrimary)
                    .frame(width: 52, height: 52)
                    .modifier(JumpGlass())
                    .overlay(alignment: .top) {
                        if newCount > 0 {
                            Text(newCount > 99 ? "99+" : "\(newCount)")
                                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .frame(minWidth: 20, minHeight: 20)
                                .background(ChatKitStyle.current.colors.news, in: .capsule)
                                .offset(y: -8)
                        }
                    }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.trailing, 16)
            .accessibilityLabel("Zum Ende springen")
            .accessibilityValue(newCount == 0 ? "" : newCount == 1 ? "1 neue Nachricht" : "\(newCount) neue Nachrichten")
            .accessibilityIdentifier("room.jumpToEnd")
            .transition(.opacity)
        }
    }

    private struct JumpGlass: ViewModifier {
        func body(content: Content) -> some View {
            if #available(iOS 26, *) {
                content.glassEffect(.regular.interactive(), in: .circle)
            } else {
                content.background(.regularMaterial, in: Circle())
            }
        }
    }
}

/// The ground under the composer, the same on every width (Thorsten, 2026-12-10: "same code"):
/// no ground, the messages run on under the composer's own glass capsule ("no glass behind
/// glass"), and fade out toward the bottom edge, as they fade in at a card's top: no hard cut.
/// The timeline runs past the bottom edge, so the fade hangs from the composer, not from it.
struct ChatComposerGround: ViewModifier {
    func body(content: Content) -> some View {
        content.padding(.bottom, 8)
            .background(alignment: .top) {
                LinearGradient(stops: [.init(color: .clear, location: 0)] + (1...8).map { i in
                    let t = Double(i) / 8
                    return .init(color: Color.compound.bgCanvasDefault.opacity(t * t * (3 - 2 * t)), location: t * 0.45)
                } + [.init(color: Color.compound.bgCanvasDefault, location: 1)],
                startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
                .offset(y: 12)
                .allowsHitTesting(false)
            }
    }
}

/// The messages fade in over the timeline's top `height` points (the iPad card's edge), along a
/// smooth curve. A gradient of the card's colour over them, not a mask: the composer's glass
/// cannot see through a masked layer, and it turned flat (Thorsten, 2026-12-10). Overlays added
/// after it, such as the floating date, stay sharp in front.
struct ChatTimelineTopFade: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        content.overlay(alignment: .top) { if height > 0 { fade(.top, .bottom) } }
    }

    private func fade(_ from: UnitPoint, _ to: UnitPoint) -> some View {
        LinearGradient(stops: (0...8).map { i in
            let t = Double(i) / 8
            return .init(color: Color.compound.bgCanvasDefault.opacity(1 - t * t * (3 - 2 * t)), location: t)
        }, startPoint: from, endPoint: to)
        .frame(height: height)
        .allowsHitTesting(false)
    }
}
