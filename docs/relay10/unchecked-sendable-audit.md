# R2 unchecked-Sendable audit

Count: **17 production sites** (`git grep -n '@unchecked Sendable' -- Sources`), down from 38 after the verified-Sendable conversion batch and below the required at-least-half of the 35-site baseline. Strict-concurrency build remains raw=0 / unique=0.

| Site | Invariant | Concurrent evidence |
|---|---|---|
| `AgentActivityReader.StoreCaches` | rows containing JSON `Any` are mutable only under its lock | parallel provider reads in `sessions` plus agent reader tests |
| `AgentConnection` / `AgentIPCServer` | socket state is confined to the server serial queue; only first reply finishes | IPC/hook integration tests |
| `LapRecorder.SQLiteHandle` | SQLite handle is serialized by the full-mutex handle owner | lap recorder concurrent write tests |
| `FastISO8601.Formatters` | formatters are mutable Foundation objects used only inside the enclosing OS lock | lap/session parser hammer tests |
| `MCPRequest`, `MCPToolResult`, `MCPToolDescriptor` | payload dictionaries contain JSONSerialization `Any` values; values are immutable after construction | MCP protocol/integration tests |
| `MCPStdioTransport` | file-handle lifecycle and write serialization are queue-owned | MCP stdio/integration tests |
| `L10n` | observable revision is main-thread owned; locale override is OS-lock protected | localization tests and locale switching tests |
| `DownloadObserver` | callback state is queue/filesystem-event owned | download observer tests |
| `HangInstrumentation` | timer/pending/recorder state is confined to its serial sampler queue | hang instrumentation tests |
| `NotesDatabase` | SQLite handle/state crosses tasks only through the database's serialized mutex owner | notes database concurrent tests |
| `MainThreadWatchdog` | timer/pending state is confined to its serial queue; test seam uses the same queue | `ResponsivenessTests`, including 20/20 watchdog hammer |
| `UncheckedSendableBox` | deliberately type-erased; every use site documents the immutable or actor-confined crossing | strict build plus focused MCP/transform/capture tests |
| `WeakStatsBox` | weak callback identity only; no mutable value beyond the weak reference | system stats callback tests |
| `WeakTimerBox` | weak timer identity only inside lock-protected registry state | runtime timer registry/probe tests |

The preferred direction is still real Sendable. New unchecked conformances require the same three columns before commit.
