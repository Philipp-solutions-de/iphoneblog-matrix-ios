# Threads for #two

Our own threads data, Threads list and thread screen, without Element's frameworks (only
SwiftUI and `MatrixRustSDK`). Same threads, order, unread state, names and German texts as tab "one".

| Call | For |
|---|---|
| `OwnThreads.start(host:)` / `reset()` | provider's `start(host:)` and `reset()`: one store per account |
| `OwnThreads.screen(host:)` | `threadsScreen(host:)`; a tap calls `host.openThread` |
| `OwnThreads.entry(host:open:)` / `entryLink()` | "Threads" row with the news count; the link pushes `.threads` in "two" |
| `OwnThreads.involved()` | `involvedThreads()`: `[InvolvedThread]`, yours only, newest activity first |
| `OwnThreads.markSeen(_:)` / `markSeen(roomID:rootEventID:)` | `markThreadsSeen`; the thread screen on open and close |
| `OwnThreads.setNames(_:)` / `setBots(_:)` / `isBot(_:)` | names (a named thread joins the list); bots |
| `OwnThreads.nameLoader` / `loadName(roomID:rootEventID:)` | `ChatHost.loadThreadName`, set in `start(host:)`; ask the app for a name |
| `OwnThreads.summary(roomID:rootEventID:)` | replies and server count for a thread summary |
| `OwnThreadScreen(timeline:host:rootEventID:)` | `threadScreen`: start post on top, replies, composer |
| `OwnChatScreens.openThread(roomID:rootEventID:host:)` | the hook our room rows call to open a thread |

Data: `OwnThreadsStore` (one ThreadListService per joined room, `include=participated` from the
server). Seen state: `UserDefaults` key `chatkit.threadSeen`, shared with tab "one".
