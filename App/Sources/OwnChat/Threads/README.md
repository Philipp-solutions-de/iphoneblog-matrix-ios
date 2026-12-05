# Threads for #two

Our own threads data and Threads list, without ChatKit (only SwiftUI and `MatrixRustSDK`).
Same threads, order, unread state, names and German texts as tab "one".

| Call | For |
|---|---|
| `OwnThreads.start(host:)` | provider's `start(host:)`: one store per account |
| `OwnThreads.screen(host:)` | `threadsScreen(host:)`; a tap calls `host.openThread` |
| `OwnThreads.entry(host:open:)` | `threadsEntry(host:open:)`: "Threads" row with the news count |
| `OwnThreads.involved()` | `involvedThreads()`: `[InvolvedThread]`, newest activity first |
| `OwnThreads.markSeen(_:)` / `markSeen(roomID:rootEventID:)` | `markThreadsSeen`; #two's thread screen on open and close |
| `OwnThreads.setNames(_:)` / `setBots(_:)` / `isBot(_:)` | thread names; bots for other #two views |
| `OwnThreads.summary(roomID:rootEventID:)` | replies and server count for a thread summary |
| `OwnThreads.reset()` | sign-out |

Data: `OwnThreadsStore` (one ThreadListService per joined room, `include=participated` from the
server). Seen state: `UserDefaults` key `chatkit.threadSeen`, shared with tab "one".
