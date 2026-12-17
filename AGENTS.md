# AGENTS.md — Boltty

Rules and hard-won facts for anyone, human or agent, changing this code. Read
it before non-trivial work. [ARCHITECTURE.md](ARCHITECTURE.md) is the gentler
overview; [CONTRIBUTING.md](CONTRIBUTING.md) is how to build and test.

## What Boltty is

A native macOS client for the agent CLIs the person already has installed.
Two features:

- **Boltty AI** — a floating panel on ⌥Space (rebindable). Return starts a
  conversation in the background; the same panel is the chat list and the
  open chat.
- **Ask Boltty** — select an area of the screen and ask about it out loud:
  open the panel with its usual key, drag a region, speak; the
  agent's face answers beside the pointer, in typed words and blips, and can
  point and draw.

Settings and a small permissions window are the only windows. There is a menu
bar item and a face beside the notch.

Five adapters, each behind `AgentClient`, each over the interface its CLI
really offers:

| Agent | How Boltty drives it |
|---|---|
| **OpenCode** | the user's `opencode serve --service` when running, else a managed `opencode serve`; HTTP for requests, SSE for events |
| **Claude Code** | one `claude --print` process per conversation, stream-json both ways, the SDK control channel for permissions |
| **Codex** | one `codex app-server`, JSON-RPC over stdio, threads and turns |
| **Grok** | one `grok --permission-mode default agent stdio`, ACP JSON-RPC over stdio |
| **Antigravity** | one `agy acp` (ACP JSON-RPC over stdio), a second `agy acp --dangerously-skip-permissions` for Skip Permissions chats |

**Every adapter reads history from the CLI's own record** — Claude Code's
`.jsonl`, Codex's rollout, Grok's `session.sqlite`, Antigravity's
conversation `.db`, OpenCode's database through the server. The process is for
*doing* things: starting a turn, answering a permission. Never ask a process to
replay history.

**Model lists are read from each CLI, never written down**: at launch, as Settings
opens, on Scan for Agents, and as the panel opens once an hour has passed
(`refreshModelsIfStale`, in the background). A list that did not come leaves the
last one standing. A chosen model the list no longer has gives way to the agent's
default for new chats, and Settings says so; the stored choice stays, in case it
comes back. OpenCode reads sooner: its `model.updated` / `provider.updated` events
and a reconnect read the list again at once, and the panel opening does after 5
minutes (`modelListLifetime`), since that is one HTTP request; a failed turn does on
every agent, at most once a minute. A CLI updated under a process kept running (Codex's
app-server, Grok's stdio, Boltty's own OpenCode server) restarts it once nothing of
its is running or waiting (`restartOutdatedProcesses`, by `--version`).

**A process at rest is let go.** Each `claude` holds ~250 MB and its MCP servers, so a
Claude Code chat with no turn, card or background command for 10 minutes loses its
process (`idleReleaseDelay`) and the next message resumes it: "Always Allow" rules of
that process go with it. Codex's app-server goes 10 minutes after its last thread is
unsubscribed (a thread with a background terminal running stays), the ACP processes (Grok, Antigravity) 10 minutes after the last turn
(`idleExitDelay`); a reload puts the session's mode back. Plan limits are read at most
every 5 minutes per agent, and that agent's again after its turn ends (`usageRefreshInterval`,
`usageStale`): read all at once, every turn of one ran Antigravity's 4 s `/usage`.

**What each agent can do is declared, not assumed.** `AgentCapabilities` is
what the UI reads. A model menu, a permission card, an attach button and a stop
button each appear only where the adapter can carry the action out. A control
the CLI cannot honour is the specific failure this prevents.

**Boltty is not a terminal emulator and must not become one.** No VT engine,
PTY, panes, shell integration or terminal renderer. Never restore one to make
an old test compile; delete the test. Metal is fine: the mascot, the voice glow
and the panel's shader effects are Metal renderers by design.

### Names

The panel is **Boltty AI**; the screen-and-voice feature is **Ask Boltty**.
They used to be *Ask Boltty* and *Talk*, and **stored keys keep the old
spelling**: `boltty.askBoltty.*` and `boltty.askBolttyHotkey*` (the panel),
`boltty.talk.*`, the shortcut id `askBoltty`, `Conversation`'s `"isTalk"` key,
the Settings page raw value `"talk"`, the `talk-` prefix of screenshot files.
Never call the panel "Spotlight" in UI text. An agent's own name is used only
where Boltty names that agent (a picker row, a status line, an error).

## Architecture

| Layer | Where |
|---|---|
| Conversation model | `Chat/Model/` |
| Store, ordering, persistence | `Chat/Store/Conversation{Store,Persistence}.swift` |
| A chat's outbox: send, queue, retry, hand over | `Chat/Store/ChatOutbox.swift` (`ChatOutbox`, `QueuedWords`) |
| Engine — the one seam between store and adapters | `Chat/Store/ConversationEngine.swift` |
| Adapter protocol, capabilities, registry | `Chat/Agent/AgentClient.swift`, `AgentCapabilities.swift`, `AgentRegistry.swift` (`FakeAgentClient` drives tests) |
| Line-protocol plumbing | `Chat/Agent/JSONLineProcess.swift`, `JSONRPCPeer.swift` (calls, deadlines, requests and `IdleReaper` for Codex and ACP), `OneShotCommand.swift`, `JSONObject.swift` |
| Adapters | `Chat/OpenCode/`, `Chat/ClaudeCode/` (live and record read one frame alike: `ClaudeCodeFrames`), `Chat/Codex/`, `Chat/Grok/`, `Chat/Antigravity/` |
| CLI records, transcript readers, usage stats | `Chat/Native/` |
| Agents' installers | `Services/AgentInstaller.swift`, `UI/Settings/AgentInstallButton.swift` |
| Panel ↔ conversations | `Chat/BolttyAIConversations.swift` (implemented by `ChatWorkspaceCoordinator`, no default no-ops); a card and its typed `CardAnswer`: `Chat/PendingCards.swift` |
| Panel | `UI/AgentPalette*`, metrics in `UI/AgentPaletteMetrics.swift`, what the shell is and what Escape does in `UI/PaletteSurface.swift` |
| Chat list: which rows, which tab, which row is chosen | `Models/ChatPicker.swift` (`AgentHistory` and `BolttyAISessionList` beneath it); the view only draws it |
| Open chat | what is drawn and offered: `UI/ChatTimeline.swift`; following the end: `UI/TranscriptFollow.swift`; a message: `UI/PaletteChatMessageView.swift`, and what it asks of the chat, one `ChatMessageAction` up to the controller's `perform`; a reply's words arriving: `UI/WordArrival.swift`; the files a turn changed: `Models/TurnChanges.swift`, `UI/PaletteChangeSummaryView.swift`, opened at the change by `Services/EditorLink.swift`; finding in it: `Models/ChatFind.swift`, `UI/ChatFindHighlights.swift` |
| What comes with the words | `UI/Prompt/PromptAttachmentStrip.swift`, `PromptAttachmentCard.swift`, `Models/PromptDraft.swift`, `Services/PasteboardIngest.swift` |
| Notch face | `UI/NotchMascotController.swift` |
| What is told to the person (banner, unread, read aloud, the words for a state) | `Models/Attention.swift` (`Attention`, `Attention.Notice`) |
| Mascot | `Chat/UI/ConversationAvatar.swift`, `MascotRenderer.swift`, `MascotShaders.metal`; `Models/MascotShape.swift`, `MascotPalette.swift`, `MascotLook.swift` |
| Screen selection | `Services/ScreenRegionCapture.swift`, `ScreenTextReader.swift`, `RegionReading.swift`, `Models/ScreenSelection.swift`, `UI/ScreenSelectionOverlay.swift`; the question's phase, typing and key hints: `Models/RegionQuestion.swift` (the view draws it and says what happened as one `RegionQuestion.Event`) |
| Boltty's icons | `UI/BolttyIcon.swift`, `Resources/Icons`, drawn by `scripts/render-icons.py` and judged by `scripts/check-icons.py` |
| Brand colours | `UI/Appearance/BolttyBrand.swift`, [BRAND.md](BRAND.md) |
| Shader effects | `UI/Effects/` |
| Backdrops | `UI/Backdrop/`, `Models/ChatBackdrop.swift`, chosen under the panel's glass in `UI/Settings/ChatBackdropPicker.swift` (`AppearancePicker`) |
| First run | `UI/FirstRunShowController.swift`, `UI/Settings/SetupWindow.swift` |
| Permissions window | `Services/AccessPermissions.swift`, `UI/Settings/AccessPermissionsWindow.swift` |
| Who takes a new chat | `Models/AgentRouting.swift` (`AgentRouting`, `AgentHandOver`), `ChatWorkspaceCoordinator.routingOrder`, `ChatOutbox` (`AgentHandOver.verdict`) |
| Settings | `UI/Settings/`; what a setting changes, shown live: `UI/Settings/SettingsStage.swift` |
| Ask Boltty | `AskBolttyController.swift`, `Chat/AskBoltty/` (the session; its steps and the answer read off the transcript in `AskBolttySteps.swift`), `UI/AskBolttyOverlayController.swift`, `UI/AskBolttyDrawingLayer.swift`; the region is the panel's, its frozen screen and readings `Services/ScreenGrab.swift`, and the panel hands the question over through one seam, `RegionAsking` |
| Automations | `Chat/Automations/` (`Automation`, `AutomationSchedule`, `AutomationStore`, `AutomationScheduler`, `AutomationWords`, the coordinator's `startAutomationRun`), `UI/RepeatMenu.swift`, `UI/Settings/AutomationsSettings.swift` |
| Computer Use | `Services/ComputerUse/` (`ComputerUseServer`, `MacControl`), `Chat/ComputerUseController.swift`, `UI/ComputerUseIndicator.swift`, `Models/ComputerUseMention.swift` |
| Dictation, speech, sounds | `Services/` (`BilingualDictationEngine`, `SpeechOutput`, `InterfaceSounds`), sounds rendered by `scripts/render-sounds.py` |
| Local voice models | `Services/LocalVoice/` (`LocalModelStore`, `LocalVoiceModel`, `LocalVoiceCatalog` written by `scripts/pin-local-model.py`); Supertonic in `Supertonic/` (`SupertonicText`, `SupertonicSynthesizer`, `SupertonicSpeaker`) |
| Strings and translations | `Resources/Localizable.xcstrings`, `Resources/InfoPlist.xcstrings`, `scripts/sync-strings.sh` (*Languages*) |
| Updates, login item, releases | `Services/AppUpdater.swift`, `Services/LoginItem.swift`, `scripts/release.sh`, `scripts/bump-version.sh` |

**A chat's model is the conversation's, and the engine applies it.**
`Conversation.model`, `reasoningEffort`, `permissionMode` and `readOnly` are what the
chat asks for; `settingsInForce` is what its session was last told. Before every send
that differ (always, the first time after a relaunch) and
`AgentClient.prepareSession` closes the gap, never during a turn. A refusal keeps the
words in the composer and says why. Declared as `.modelSwitching`.

**Plan is a mode, as in each CLI.** `Conversation.planMode` asks that the chat's
next turn plan and change nothing until the plan is approved; the engine applies it
with the rest (`AgentSessionOptions.planMode`, `.planMode`). It is a rung of the chat's
modes where the CLI's own key walks it (`PermissionMode.walk`): Claude Code after
Accept Edits, Antigravity after Auto, last for Codex and Grok, and OpenCode's Build ·
Plan, its two agents. Chosen in the model chip's menu or by ⇧Tab; never in a read-only
chat, never in Settings, and no `/plan` or switch of Boltty's own. The plan is one card
(`PendingInteraction.Kind.plan`) with the answers its CLI offers, in its words
(`PlanAnswer`, `PlanPrompt.answers`): Claude Code "Yes, and Use Auto Mode" (or Bypass
Permissions, in a process launched for it) · "Yes, Manually Approve Edits" · "No, Keep
Planning", the work going on in the mode chosen; Codex "Yes, Implement This Plan" ·
"No, Stay in Plan Mode"; Grok Approve · Request Changes · Quit; Antigravity Proceed.
Where the CLI waits on it (Claude Code, Grok) the card holds the turn; where the plan
ends the turn (Codex's plan item, Antigravity's plan file) it holds nothing up
(`PlanPrompt.endedTurn`): Codex's yes sends its own "Implement the plan.", Antigravity's
Proceed its own "The user has approved this document.", words go as the next message,
and another message lets it go. OpenCode's plan is its reply and has no card: Build is
chosen as in its TUI. An approval turns plan mode off; nothing else does.

**Forks.** Fork from Here (an answer's right click) and Fork Chat (a list row's)
make a new chat that goes on from the end of that turn: a fork of the CLI's session where
the agent declares `.forking` (Claude Code, Codex, OpenCode), else its messages carried
as under *Fork Chat In* (Grok, Antigravity). A native fork opens
at once with the messages it goes on from, copied in Boltty
(`ConversationEngine.fork`); its session is made from `Conversation.forkedFrom` by
its first message (`AgentSessionOptions.forkFrom`), so a fork never written to
leaves nothing in the CLI's history.

**Fork Chat In** and **Fork from Here In** go on in another agent: each ready,
enabled agent but the chat's own, for any agent's chat (`forkAgents`, `ForkInMenu`:
a submenu of faces, one item when there is one agent). No CLI reads another's
session, so the messages are copied as carried (`ConversationMessage.carriedFrom`,
first through every re-read) and go to the new agent as words with its first
message, once (`Conversation.carriesHistory`, `CarriedHistory`; Codex takes them as
messages of its own, *Adapter facts*, the rest as an
`<earlier-conversation>` block before the words, after them when the words open
with a command, the latest 60 000 characters and always the first request). A command
is its line and exit code, and a failed one's or the last one's output ends it (800
characters), as t3code hands it over: told only "Ran a command", the agent ran it
again to learn the outcome. The new chat is the agent's own
model, effort and mode, in the same folder. A last request nobody answered goes to
its composer, not into the history: a spent plan is the usual reason to move. A
last turn cut off midway (a failure that is not a Stop) goes whole into the history,
what was done of it too, and its request to the composer; sent as it was, the block says
it is asked again and to go on from what was done (`ConversationEngine.cutOff`). The
latest to-do list goes at the block's foot, step by step, while a step is left. Undo
counts only the chat's own questions; Fork from Here on a carried answer carries
again, in the same agent too.

**Edit and Try Again** go on in a new chat, where the agent declares `.forking` (else the
messages are carried): Edit (a pencil beside a question's Copy) opens it from before that
question with its words in the composer; Try Again (beside the last answer's Copy) sends
the question again there (`ConversationEngine.branch`, `ChatTimeline.edits` /
`regenerates`). The first question branches into a fresh chat of the same agent, folder,
model and mode. Not while a turn runs or a card waits.

**Undo Changes from Here…** (a question's right click, where the agent declares
`.fileUndo`: Claude Code, OpenCode) puts the agent's changes to files back as they
were before that question, after an alert that says what changes back
(`AgentClient.previewUndo` / `undo`, `FileUndo`). Claude Code's chat stays and a
line says so; OpenCode's question and all after it leave the chat
(`FileUndo.cutsHistory`) and its words come back to the composer. A question is
named to the CLI by its place among the chat's questions, since a live chat's
ids are not the record's. Not while a turn runs. Codex's `thread/revert` changes
no file, so Codex declares none.

**Who takes a new chat.** Nobody chosen with ⇧Tab, a new chat goes to the ready,
enabled agent with the most of its plan left (`AgentRouting.ranked`,
`boltty.agentRouting` = `automatic`, the default; `fixed` is always
`boltty.agentPreset`). Plans are in different units, so only the percentage used
and the time it comes back are compared, never summed: the most pressing live
window counts, at half if it is back within the hour. Within 15 points the agent
that answered last keeps the chats, then the person's own agent, so the choice
does not jump about; an agent that reports no percentage comes after those that
do, a spent one last (soonest back first). A request with pictures goes only
among agents that take them. The first screen wears the face of who would get
it, and ⇧Tab still fixes one agent for one chat.
**A first turn that fails before the agent says or does anything is handed
over** (`ChatOutbox.handOverIfDue`, its reason `AgentHandOver.verdict`, shared with Ask Boltty): the same words and files go
to the next agent in that order, each once, in the same chat — its dead session
is released, its transcript cleared, its name and sent files kept
(`ConversationEngine.handOver`, `ConversationStore.moveToProvider`). One line
under the composer says who and why ("Claude Code's limit is used up · Codex
answers", `AgentHandOver`, the preview's `handOverNote`). Only on the automatic
route: an agent chosen with ⇧Tab, or by `fixed`, fails as it did. A Stop is not
a failure, and a second message fixes the agent for good. An agent that hit its
limit here counts as spent until the reset, else 15 minutes (`markSpent`), for
the panel and Ask Boltty alike. A limit met in the middle of a chat is not
handed over: the session is the agent's.

**A provider is added behind `AgentClient` or not at all**: an adapter, and one
line in `AgentRegistry.live()`. The store, engine, panel and Settings speak that
protocol and nothing below it. Pi and Gemini are discoverable on PATH but have
no adapter; never offer a toggle for them.

## Locked decisions

| | |
|---|---|
| Stack | Swift, AppKit; SwiftUI only in `UI/Settings/`. No web view, no embedded terminal |
| Platform | macOS 26.0+, hardened runtime in Release. Universal DMG on GitHub releases, MIT. Not the App Store (private API, no sandbox) |
| Return in the panel | Starts a conversation **in the background**: no window raised, no `NSApp.activate`. An empty Return starts nothing and plays the system alert |
| Agent choice | ⇧Tab on the first screen walks ready, enabled agents (`AgentHistory.tabOrder`); `nil` is automatic routing: the agent with the most of its plan left (*Who takes a new chat*), or always one agent when Settings › Agents says so. Fixed once the conversation has a session. An agent the person chose that stops being ready is refused out loud, never swapped |
| Tab on the first screen | Walks folder → branch (in a repository) → microphone → text; Space presses the focused icon, which stands on a flat fill (`keyboardTargetFill`): a brighter ink alone was not seen |
| Working folder | New chats start in `$HOME`, or, opened over Finder, in its front window's folder (`FinderSelectionService.frontFolder`, with Settings › General's Finder switch). Boltty is a Siri replacement first, not a tool for one repository. Chosen with the folder chip; once the session exists, changed only where the agent declares `.folderMoving` (all but Grok), applied before the next send |
| Persistence | Conversations persist and are never replayed or re-executed. Kept forever unless Settings › Privacy › Keep chats says otherwise (`boltty.history.keepDays`: 7, 14, 30, 182, 365; absent is Forever): a chat untouched for longer goes to the Trash, at launch, every 6 h and on a change (which asks first when it moves any); one working, waiting, pinned or open in the panel stays. Only chats touched in the last 3 days,
or working, waiting or chosen, are read at launch (`ConversationStore.warmAge`); the
rest are read from disk when asked for and let go when the panel hides
(`letColdTranscriptsGo`). A transcript keeps only what is shown: 4 000 characters of
reasoning, a tool's output to 40 lines and 16 000 characters, the rest counted, and no
carried `<earlier-conversation>` in a request
(`keepOnlyWhatIsShown`, `AgentActivity.hiddenLines`); the CLI's record has it all.
Streamed deltas change the transcript in place (`warmTranscripts` is not `@Published`;
changes send `objectWillChange`). Pasted files (`Boltty/Pasteboard`) go a week after no stored chat shows them (`ConversationStore.filesInUse`). A chat stored mid-turn (working or waiting) comes back `interrupted`, not `idle`, with its open permissions and plans expired and its questions late (*The permission card*) |
| One writer | `ConversationPersistence` takes a `flock` on `owner.lock`; a second Boltty runs read-only and the tray says so. It starts no session or turn (`ConversationEngine.secondCopyRefusal`) and never stores a fallback chord |
| Closing | Closing a window backgrounds it. ⌘Q is **Close Boltty**: windows go, Boltty drops to `.accessory`, work continues. A real quit is only *Quit Boltty* (tray or app menu), with no chord; it stops every turn and adapter on an 8 s deadline, waiting for each turn's stop (3 s timer), not the first to answer |
| Dock click | Brings Settings forward, never the panel |
| Launch order | Hotkey, menu, tray, `.accessory` — then load conversations, so ⌥Space works from the first moment |
| Execution states | `idle`, `working`, `waiting`, `failed`, `interrupted`, `rateLimited` |
| Progress words | `Working`, `Thinking`, `<verb> <object>` for tool events, `Needs your approval`, `Needs your answer`, `Listening`; while the agent thinks, its reasoning's title (*The transcript*) |
| Permissions | Each agent's own modes, in its CLI's words and order (`PermissionMode.ladder`), and nothing of Boltty's: Claude Code Ask · Accept Edits · Auto · Bypass Permissions; Codex Ask for Approval · Approve for Me · Full Access (its app's own presets); Grok Ask · Auto-review · Always Approve; Antigravity Default · Accept Edits · Auto · Skip Permissions; OpenCode none (Build does what its config says). The first asks and is the default; chosen on each agent's page in Settings › Agents, copied into each new chat, switched per chat in the model chip's menu or by ⇧Tab in an open chat. Everything-without-asking is a mode like any other: chosen, it is chosen. A read-only chat runs none of them. Plan is among them in the chat, not in Settings (*Plan is a mode*) |
| History | Boltty's own conversations only. CLI sessions started in a terminal are not listed or adopted |
| Settings holds only what exists | A stored value with no control is removed. Removed keys stay inert on disk: never rewritten, never deleted |
| Updates | Asked, then installed by Boltty's own `UpdateInstaller`. No installer framework, no signing key to guard |
| Packages | None. A dependency is asked about first |

## Invariants (the linter fails on each)

`scripts/lint-architecture.sh`:

- Execution does not belong to a view. `AppDelegate` owns store, engine and
  coordinator; nothing under `UI/` mentions `Process(`, `JSONLineProcess` or a
  `*Client`. The palette controller holds only a `weak` reference to the
  conversations.
- Hiding the panel never touches a process. Only
  `applicationShouldTerminate` → `prepareForTermination` ends CLIs.
- SwiftUI state lives only in `UI/Settings/`.
- One home each for `NSPanel` (`UI/KeyablePanel.swift`), `NSStatusItem`
  (`StatusBarController`), `RegisterEventHotKey` (`GlobalHotkeyService`), and
  `CGEventTap` (`Services/ModifierHotkeyMonitor.swift`, for the opt-in ⌥⌘
  chord).
- Resume only by stored id: `--resume <id>`; never `--last` or `--continue`.
- `bypassPermissions` and `--dangerously-skip-permissions` appear only in the
  mode table and the adapters that apply it (`AgentCapabilities`, `ClaudeCodeClient`,
  `AntigravityClient`).
- The shell is called in two places: `JSONLineProcess.locate`'s `command -v`
  fallback, and `AgentInstaller`, whose script goes down stdin. Prompts go down
  stdin, never through `sh`.

`scripts/lint-bans.sh` refuses, with no baseline, what this file says never to use: SF
Symbols, the system accent, `Date.FormatStyle`, `ISO8601DateFormatter` outside
`ISO8601Stamp`, `NSGlassEffectContainerView`, `presentsWithTransaction`, `NSAlert` outside
the files that confirm, Swift packages, `typeText` and bare or real defaults in tests, and an
agent's credit in a commit, and a `…ForTesting` hook no test reads. A rule a pattern can
hold goes there, not into prose here.

A check that could not run is not a check that passed: every linter fails when
a directory they guard is missing or a rule's regex does not compile.

## A child process can die at any moment

- Boltty ignores `SIGPIPE` (`main.swift`); a write to a dead CLI throws `EPIPE`
  and the adapter's exit path takes over.
- Writes to one child are serialised (`JSONLineProcess.writeLock`).
- An actor that suspends while starting publishes its start task first, so a
  second caller does not start a second server.
- The exit report carries the CLI's last stderr line, read non-blocking before
  reporting the exit. A CLI that refuses its arguments says why on stderr and
  exits; `createSession` throws `serverStartFailed` with that line.
- An exit handler checks it is still current before clearing state.
- Codex and ACP talk through one `JSONRPCPeer` per process: it holds the calls and their
  deadlines, and fails every call when its lines end or the process exits; each adapter keeps
  its own cards and turns.
- A process kept for many chats (Codex, Grok) that dies ends every turn it was
  running with a failure, takes its open cards away, and forgets which sessions
  it had loaded; nothing else would say the turn ended.
- JSON-RPC requests have a deadline (120 s), but for Grok's `session/prompt`,
  which answers only when the turn ends.
- A deadline is a timer, not a check in a read loop. A timer inside a task group
  is not a deadline (the group waits for every child). Model scans race a timer
  per agent (`ConversationEngine.modelList`, 30 s).
- A blocking call never runs inside an actor. Every one-shot CLI read
  (`--version`, `login status`, `opencode models`, `command -v`) goes through
  `OneShotCommand`: handlers, a deadline, SIGTERM then SIGKILL, and no waiting on
  a grandchild that holds the pipe.
- A provider that has forgotten a session is recoverable: the engine drops the
  dead id and opens a new session, once per send (`ConversationEngine.deliver`), and
  gives it the chat so far as carried history: a gone session's messages become carried
  (`.sessionDeleted` in `ConversationStore.apply`), so a re-read of the new one keeps them.
- A chat whose folder is gone sends nothing (`ConversationEngine.folderIsGone`,
  checked before every send): every CLI then fails in a way that reads as a
  forgotten session. The card says so and offers Choose Folder… where the
  agent can move.
- Work per token is coalesced: tray rebuilds on a changed snapshot, preview
  observers once per run-loop turn, the SSE parser resumes its scan.

## Boltty is a wrapper

An agent launched through Boltty can do what the same CLI does from the
person's terminal. App Sandbox is off by design. **"Boltty lets the agent see or
do X" is not a finding.** A finding is Boltty *widening* what the CLI had, or
something Boltty generates escaping where it should not. So the environment is
inherited whole (filtering breaks `gh` and `git push` and removes no
capability); what Boltty generates stays its own — `OPENCODE_SERVER_PASSWORD`
goes to its own server's process only. Boltty controls what the agent *does*
(approvals, working folder, permission mode), not what it can reach.

## Adapter facts

Each of these was measured against the installed CLI, and most produced a wrong
implementation first. Versions say what was measured.

### Claude Code

- `--session-id` takes a UUID Boltty mints and nothing else; anything else is
  refused with exit 1 before stdout. Session id format belongs to the adapter
  (`AgentClient.makeSessionID()`).
- The `initialize` control request returns the model list (with effort levels),
  the account, slash commands and permission mode, at no token cost; `probe()`
  and `availableModels()` use a throwaway process for it. That process runs with
  `--strict-mcp-config` and `--settings {"disableAllHooks":true}` so it starts
  none of the person's MCP servers or hooks.
- An expired login still answers `initialize` with an `account`:
  `{"tokenSource": "none", "apiProvider": "firstParty"}`, no email (2.1.296;
  `claude auth status` says "Login: Expired"). `ClaudeCodeClient.isSignedIn`
  reads that; `probe()` drops the cached handshake so a new sign-in is seen.
- `--permission-prompt-tool stdio` is what makes it ask; without it print mode
  decides alone.
- Modes are `--permission-mode` at launch and `set_permission_mode` mid-chat:
  `default` (`manual` is its alias), `acceptEdits`, `auto`, `plan`, `dontAsk`, each
  answered by a `system status {permissionMode}` frame (2.1.332). `bypassPermissions`
  mid-chat is refused unless the process was launched with
  `--allow-dangerously-skip-permissions`, so a chat entering it lets its process go.
  In `auto` the CLI's classifier decides; `ls`, `rm -rf ./junk` and `git push --force`,
  each asked for, ran with no `can_use_tool` (2.1.296, Haiku).
- A `deny` answer to `can_use_tool` carries a `message`, which the model reads
  as the tool's result; Boltty frames the person's words as theirs
  (`ClaudeCodeClient.denialMessage`).
- "Always Allow" sends the CLI's own `permission_suggestions` back as they came,
  where it chose to save them (`sessionRules`); its caption says where (`reach`).
  With none, there is no "Always Allow".
- An MCP server's ask is a control request `elicitation`, answered `{action,
  content}`; an error cancels it (2.1.330). Its card offers no "Always Allow".
- A question is `can_use_tool` for `AskUserQuestion` (`input.questions`: `question`,
  `header`, `options` of `label`/`description`, `multiSelect`), answered `allow` with
  `updatedInput` its input plus `answers {question text: label}`, a multiple choice's labels
  joined by ", " (2.1.335, measured). The record keeps the same `answers` in `toolUseResult`.
- An `interrupt` cancels what was asking (`control_cancel_request`, or nothing
  at all): Stop takes every open permission card away.
- Text arrives twice (`stream_event` deltas, then the whole `assistant` frame):
  take text and thinking from `stream_event`, tool calls from `assistant`.
- Words written to stdin mid-turn join that turn (2.1.296) — that is ⌘Return
  (`steer`). Send no `priority`. The CLI files them as an `attachment` of type
  `queued_command`; the transcript reader reads that as the user's message.
- A command left running in the background can end after its turn; the CLI then
  opens a turn of its own (`system init` while idle, a reply, a `result`).
  Fixture: `Fixtures/claude-background-wake.jsonl`. `system background_tasks_changed`
  lists what runs (`task_id`, `task_type` `local_bash` or `local_agent`, `description`),
  each time it changes. The control request `stop_task {task_id}` stops one at once:
  `task_notification` `status: stopped`, an empty `background_tasks_changed`, and no
  turn of its own after (2.1.340, measured).
- A subagent (`Agent`/`Task`) streams its own frames with `parent_tool_use_id`, and
  `system` `task_progress` / `task_notification` say what it does and how it ended
  (2.1.337). The main record keeps none of its calls: they are in
  `<session-id>/subagents/agent-<agentId>.jsonl` beside `.meta.json`, `agentId` in
  the result's `toolUseResult`. A background one's result is `status:
  async_launched`, the CLI's note to the model, not what it found. Live and record
  both make one row of it with its steps and result (`SubagentRun`); read as main
  frames, its calls stood in the chat as messages of their own. Fixture:
  `Fixtures/claude-subagent.jsonl`, and `ClaudeCodeLiveRecordTests` holds that
  what is shown live is what the record reads back.
- The record writes each content block of one message as a record line of its own,
  under one `message.id`: parts are numbered per message (`ClaudeCodeBlockIndex`),
  else two blocks took one id.
- History is `~/.claude/projects/<mangled-cwd>/<session-id>.jsonl`. The folder
  name is lossy; take `cwd` from the records. Only that depth is a session:
  `<session-id>/subagents/agent-….jsonl` are its subagents', and one can sit in two
  sessions' folders (2.1.331), so reading deeper listed one id twice.
- `initialize`'s `commands` are skills, plugin commands (`figma:…`) and the
  person's own beside the CLI's (`builtin: true`, which steer its session and
  screen and are left out); a folder's own `.claude/skills` show only to a
  `initialize` made in that folder (cached 5 minutes). A request that starts
  `/name args` runs the skill in print mode (2.1.325); the record files it as
  `<command-message>name</command-message><command-name>/name</command-name>
  <command-args>…</command-args>`, then the skill's body as an `isMeta` record
  opening "Base directory for this skill:". The CLI's own commands open with
  `<command-name>` and stay hidden (`InjectedText.claudeCommand`).
- Read-only chats run with `--tools Read,Glob,Grep` (variadic flag: another
  flag must follow it).
- Plan mode is `--permission-mode plan` / `set_permission_mode plan`. The plan
  comes as `can_use_tool` for `ExitPlanMode`, the markdown in `input.plan`
  (2.1.325). Allowed with `updatedPermissions: [{type: setMode, mode, destination:
  session}]`, the same turn goes on in that mode (a `system status` frame says
  so); denied with words, it plans again. Re-read, the tool's plan is the turn's text.
- A fork is `--resume <source> --resume-session-at <record uuid> --fork-session
  --session-id <new>` (2.1.325; `--resume-session-at` is not in `--help`): the new
  file holds the history through that record, written only once a message is
  sent. The cut is the last record of the chosen turn
  (`ClaudeCodeTranscript.forkAnchor`).
- `rewind_files {user_message_id, dry_run}` on the control channel puts files back
  as they were before that question, from the CLI's own snapshots
  (`~/.claude/file-history`); `dry_run` answers `canRewind`, `filesChanged`,
  `insertions`, `deletions` (2.1.325). The chat's record stays. A chat with no
  process runs it in one resumed for the call, which writes nothing.
- `set_model` over the control channel takes effect on the next turn and keeps the
  process, so "Always Allow" rules survive it. `--resume` without `--model` goes on
  with the last model used; with it, on that one (2.1.319). Effort and the read-only
  tools are launch flags: the process is let go and resumed, 0.3 s.
- `--resume <id>` from another folder goes on in that conversation, working in
  the new folder; the record stays in the first folder's project file, its `cwd`
  changing from then on (2.1.322). So a folder change lets the process go too.

### Codex

- `codex app-server` is the surface (JSON-RPC over stdio, one server, every
  thread). `codex app-server generate-json-schema --out DIR` writes the schema;
  read it instead of guessing.
- A local picture is `localImage` with a `path`.
- Approval decisions are `accept` / `acceptForSession` / `decline` (and
  amendments, `cancel`). None carries words, so a refusal in words is decline,
  `turn/interrupt`, and the words as the next message.
- An MCP server's ask is `mcpServer/elicitation/request`; Computer Use asks so
  for each app ("Allow Computer Use to use "OrcaSlicer"?", `_meta.persist`
  `session`/`always`). Answered `{}` it is refused, and under `approvalPolicy:
  never` Codex refuses it without asking, so Full Access is `granular` with only
  `mcp_elicitations` on (0.171). Shown as a permission when its schema has no fields, else declined.
  "Always Allow" sends `_meta.persist: session`, never `always`.
- A command's ask lists `availableDecisions`, and only those are sent: measured
  `["accept", {acceptWithExecpolicyAmendment}, "cancel"]`, with no `decline` or
  `acceptForSession` (0.171). "Always Allow" is `acceptForSession` where offered, else
  the amendment, saved for good in Codex's rules; a refusal is `decline`, else `cancel`
  (`offeredDecisions`).
- Modes are Codex's own presets, sent with `thread/start`, `thread/resume` and every
  `turn/start` (0.171, measured): Ask for Approval `permissions: ":workspace"`,
  `on-request`, `approvalsReviewer: user`; Approve for Me the same with `auto_review`
  (its reviewer decides and sends `item/autoApprovalReview/*` with risk and reason;
  nothing reaches the person; each decision is a work row of the live chat,
  `CodexMapper.review`, since the rollout keeps no record of it); Full Access `":danger-full-access"`. The reviewer is
  always named: the person's `config.toml` may say `auto_review`, and unnamed it
  answered for them.
- Codex's own Computer Use comes with the ChatGPT app and answers only OpenAI's own
  processes ("Sender process is not authenticated" to any other MCP client). Boltty's
  is beside it (*Computer Use*), not in its place. The ChatGPT app writes
  `notify = [SkyComputerUseClient, "turn-ended"]` into `config.toml`; run under Boltty
  after each turn it asked macOS to let Boltty control "Codex Computer Use", so Boltty's
  app-server starts with `-c notify=[]` when that is the hook (`appServerArguments`; the
  person's own hook stays). Its plugin is skills only, and its MCP server is off there
  (0.172).
- `item/permissions/requestApproval` is granted only by sending the asked
  `permissions` back; an empty object grants nothing. The card shows them.
- `item/tool/requestUserInput` is a real multiple-choice question; the answer
  maps question id to the option's `label`.
- A turn is the message: one bubble per turn.
- `thread/resume` writes to the rollout, so threads are **read** off the rollout
  (`CodexRolloutTranscript`) and resumed only to send, with `excludeTurns: true`.
- Unread notification methods are refused at `initialize`
  (`optOutNotificationMethods`); a method Boltty starts handling comes off the
  list.
- An idle thread is unsubscribed after 10 minutes so its MCP servers stop, unless a
  background terminal of it runs: an unsubscribed thread hears no more of it.
- A command the model leaves running is a background terminal (0.175, measured): its
  `commandExecution` item (`source: unifiedExecStartup`) is still `inProgress` at
  `turn/completed` and completes when it ends, with no turn of its own.
  `thread/backgroundTerminals/list {threadId}` (experimental) lists them (`processId`,
  `command`, read after each turn), and `thread/backgroundTerminals/terminate {threadId,
  processId}` ends one at once (`terminated: true`, its item `failed`, exit -1). The
  app-server's exit takes them all with it.
- Boltty runs its own app-server over stdio and does not use the terminal's
  shared daemon.
- Requests sent with files or from the in-app browser wrap the typed words under
  `## My request for Codex:`; `CodexRolloutTranscript.request(in:)` unwraps it
  *after* dropping scaffolding (the reviewer's wrapper carries the heading too).
- Read-only chats use `sandbox: read-only`.
- A `reasoning` item's `summary` and `content` are arrays of strings (0.172); the
  rollout keeps the summary as `summary_text` parts, empty unless summaries were asked
  for. Read as one string, a finished thought wiped the words it had streamed.
- The rollout files each finished item as `event_msg` `item_completed` in the
  app-server's shape, but PascalCase (`CommandExecution`, `McpToolCall`); read
  through `CodexMapper.rolloutItem`, a command keeps its command line, exit code
  and duration. A code-mode `exec` or `js` call is a wrapper: what it ran stands in
  its place, and its own output is a script's log (0.174).
- A subagent (0.174) is a `subAgentActivity` item in the parent's turn (`kind` started, interacted,
  interrupted, completed; `agentThreadId`, `agentPath`), and its own thread's items and messages
  come on the same connection under that thread's id; `collabAgentToolCall` (spawn, wait…) says
  nothing worth a row. Its rollout is a file of its own whose first lines copy the parent's history,
  to `subagent_history_start_ordinal`. Live and record both make one row of it (`SubagentRun`).
  Fixture: `Fixtures/codex-subagent.jsonl` and `codex-subagent/`; `AgentLiveRecordTests` holds that
  each agent shows live what its record reads back.
- `item/commandExecution/outputDelta` is the command's output as plain text while it
  runs; the row's detail is its last 32 000 bytes, sent at most every 0.25 s.
  `error` with `willRetry` is a retry, and `mcpServer/startupStatus/updated` with a
  failure says a server did not start: each is an `AgentNote` (0.174).
- With its in-app browser Codex closes the browser's work with a commentary message
  that is only `::browser-complete{title="…"}`, meant for its own app; both readers
  take the line out (`InjectedText.codexDirectives`), else it stood in the answer.
- Plan mode is experimental (0.169): `initialize` opts in with
  `capabilities.experimentalApi`, and `turn/start` takes `collaborationMode {mode:
  plan|default, settings: {model, reasoning_effort, developer_instructions: null}}`,
  which needs a model and holds for later turns, so the turn after a planning one
  says `default`. Plan mode is read-only; asked to act, it said so and planned
  nothing until asked for a plan. The plan is an item of type `plan` and the turn
  ends; the rollout files it as an assistant message in `<proposed_plan>`.
- A fork is `thread/fork {threadId, lastTurnId}` (0.169). Its rollout holds only
  what comes after: `session_meta` names `forked_from_id` and
  `forked_from_ordinal_exclusive`, the source's lines it carries, and the reader
  reads those first (`CodexRolloutTranscript.forkPrefixes`). `thread/revert` only
  cuts the history; it changes no file.
- Skills are `skills/list {cwds}` (name, path, `shortDescription`; one name can
  come twice, from two places: the first stands). A request opening with
  `/name` goes as a `skill {name, path}` input before the words, as Codex's own
  composer sends it (0.169). The rollout files the words, then the skill's body
  as a user `<skill><name>…` record; the reader puts `/name` back in front of the
  words (`CodexRolloutTranscript.prependSkill`).
- `thread/resume` and `turn/start` take `cwd`; on a turn it holds for the turns
  after (0.167 schema). Boltty sends the chat's folder with both.
- Carried history goes in as messages of Codex's own: `thread/inject_items` before the
  first turn, a note of where it came from as a user message, then each message as a
  Responses `message` (`input_text` / `output_text`; `CodexClient.carry`, `historyItems`,
  t3code's way). Asked after, the model answered from it (0.174, measured). The rollout
  files them as `response_item`s before any `task_started`, with no `event_msg`, so the
  reader leaves out messages outside a turn in a rollout that marks turns: the chat holds
  them already, as carried. Other agents get the `<earlier-conversation>` block
  (`AgentClient.carry` answers false).
- `turn/start` takes `model` and `effort`, per turn; the rollout's `turn_context`
  shows each (0.167). Neither has a "none": a level stays until another is sent,
  so Codex and Grok do not declare `.effortReset` and their menu offers no way back
  to Default.

### Grok

- `grok agent stdio` is the surface (ACP). Not `headless`, `serve` or `leader`.
- **Start it as `grok --permission-mode default agent stdio`**: otherwise the
  person's `~/.grok/config.toml` decides and may be `always-approve`. The flag
  is global, before `agent`. `acceptEdits` changes nothing over ACP.
- The native installer puts `grok` in `~/.grok/bin`, which is in
  `ExecutableLookup.searchDirectories` (a GUI launch has a short PATH).
- **Grok 2 (2.0.15) is another engine**, Cursor's agent under Grok's ACP: the stream,
  modes, permissions and `/always-approve` are as before, the record, efforts and limits
  are not. Its record is `~/.grok/agent-host/sessions/<id>/session.sqlite`
  (`GrokSessionRecord`): blobs in `cursorDiskKV` keyed `agentKv:blob:<sha256>`,
  `ItemTable`'s `agentHost:sessionManifest` naming the root, whose protobuf field 1 lists
  the messages in order, each JSON (`role` user, assistant, tool; `tool-call`,
  `tool-result`, `providerOptions.cursor.highLevelToolCallResult`); `meta.json` has the
  title and `workspacePaths`. The record names a call by Cursor's tool (`Shell`, `Read`,
  `StrReplace`, `CallDynamicTool`), the stream by Grok's (`run_terminal_command`,
  `read_file`, `search_replace`, `web_fetch`): the reader turns one into the other
  (`liveName`). A request carries `<timestamp>…(UTC+2)</timestamp>` before its
  `<user_query>`, the only time the record keeps. `agent-transcripts/<id>.jsonl` beside it
  keeps no tool results. 1.x sessions in `~/.grok/sessions` are still read there; one
  without `rewind_points.jsonl` does not load in 2.0 ("Path not found"), so its chat goes
  on in a new session.
- Grok mints session ids (`session/new`). `session/load` replays history as
  notifications into the asking process and is **not** a read; read the record
  (`GrokChatHistoryTranscript`, Grok 2's first). `send` loads a session it
  has not seen (`ensureLoaded`). **`session/load` requires `cwd`** (1.0.77: "missing
  field `cwd`"); without it every chat after a relaunch read as forgotten and went on
  in a new session.
- The record is written behind the stream. While a turn
  runs here, a read is the record up to its request and then the live turn; a request
  sent here keeps the time it was sent (`ACPClient.record(_:joinedWith:running:)`).
  Read alone, the live reply stood above its question and its words came twice.
- A command's call (1.0.104) is named by `_meta["x.ai/tool"].name` (`run_terminal_command`); its
  title turns into "Execute `…`" as it runs, so the name is taken from `_meta`. Its first content is
  `rawInput.description`, not output; each `in_progress` update carries the output so far, whole.
  `rawOutput.exit_code` is 0 until it ends. The record's `tool_result` opens "exit: N", and the whole
  output is kept as `<session>/terminal/<call>.log`.
- Text after a tool call starts a new part (`textSegment`): one part ran the turn's
  sentences together ("…in the hole.Low is hollow…").
- `session/set_model` and `session/set_config_option` work on a loaded session; the
  session keeps its model across a load (`summary.json`'s `current_model_id`).
- A session cannot change folder: `session/load` with another `cwd` answers
  "Path not found" (1.0.77), the record living under the first folder's name. So
  Grok does not declare `.folderMoving`.
- `session/prompt` returns only when the turn ends; streaming is
  `session/update`. `session/cancel` is a notification, not a request.
- The model catalogue is in `initialize`'s `_meta.modelState` (1.0.52); a throwaway
  `session/new` is the fallback only, because it starts MCP servers. 2.0.15 lists one
  model, `grok-4.7`, with no efforts, and `session/set_config_option reasoning_effort`
  answers "unknown config option" (its only option is `model`): the effort is the
  model's (the record says `grok-4.7-medium`) or `grok agent --reasoning-effort` for a
  whole process. So Grok declares no `.reasoningEffort` and sends no effort
  (`ACPAgent.effortConfigID` nil); a stored one would have refused every send.
- Pictures: `initialize` says `image: false`, but an ACP `image` block reaches
  the model (1.0.50). The adapter declares `.images`.
- Typed text sits inside `<user_query>`, beside `<image_files>` and
  `<user_info>`; the reader takes it out with `InjectedText.inside`.
- Permissions are `session/request_permission`, answered with a response by
  option `kind`. An edit offers allow-for-session / allow-once / reject-once;
  a command also offers always-allow / reject-always. `reject_once` ends the
  turn (`stopReason: cancelled`), so a refusal in words is reject,
  `session/cancel`, and the words as the next message.
  A picture (`image_gen`, `image_edit`, kind `other`) offers allow-once / reject-once
  only (1.0.92), so it has no "Always Allow". `allow_always` ("don't ask again for bash
  commands") remembers that exact command in every Grok chat, past a new `agent stdio`.
  `touch` never asks. `reject_always` is the card's Never Allow. The card is named by
  `_meta["x.ai/tool"].label`. An answer Grok did not offer is never sent as a refusal:
  "Always Allow" was, and three pictures were denied.
- `session/set_mode` takes `ask`, `default` and `plan` only (1.0.92). Auto-review is
  the launch flag `--permission-mode auto`, for the whole process, so its chats run
  in a second process (`ModeSplitClient`, moved by `session/load` before a send);
  `/auto-review` sent over ACP is words to the model. Always Approve is the text
  `/always-approve on|off` as a `session/prompt`: no model turn, that session only,
  not written to `chat_history.jsonl`.
- Extension methods arrive with a leading `_` (`_x.ai/exit_plan_mode`, 1.0.88);
  both spellings are taken.
- Plan mode is per session: `session/set_mode {modeId: plan|default}`, answered by
  `current_mode_update` (the permission mode stays the process's).
- Questions are `x.ai/ask_user_question` (from t3code's adapter, not yet seen
  live); plans are `x.ai/exit_plan_mode` with `planContent`, answered
  `approved` / `cancelled` (+ `feedback`) / `abandoned`. A plan is
  `PendingInteraction.Kind.plan`, drawn as the turn's text with Approve /
  Request Changes / Quit, Grok's own three; Quit leaves plan mode on, as it does in
  Grok.
- An MCP server's ask is `_x.ai/mcp/elicit`, answered `{outcome: accept|decline,
  content}`; any other shape is a cancel (1.0.92).
- Plan limits are `grok usage --json` (2.0.15; `_x.ai/billing` is gone, "Method not
  found"): `{status, plan, period, usedPercent, resetsAt}`, `period` null on Free, so
  that window is named by the plan (`AgentUsage.grok`); when `grok usage --json` exits
  non-zero or without JSON (1.x), `ACPClient.usageLimits` falls back to `_x.ai/billing`.
- Skills reach only a session: `available_commands_update` after `session/new`
  or a load lists them with `_meta.path` and `scope`, beside the CLI's own
  commands (no `_meta`; `/always-approve` among them). `initialize` names only
  its own (1.0.88), and an empty `session/new` stays in Grok's history, so the
  list is the one a chat's session sent (by folder, else the person's own
  skills): none until a Grok chat has run. `/name args` as text runs the skill;
  `chat_history.jsonl` keeps it inside `<user_query>`.

### Antigravity

Measured on agy 1.5.18 over `agy acp` (`AntigravityClient.make()`: `ACPAgent.antigravity`, whose
version, models, limits, skills and chat names are its CLI's one-shot commands, `ACPAgent.Reads`,
in `ModeSplitClient` over two `ACPClient`s;
`AntigravityTranscript`). Print mode with a hook of Boltty's own was used before; it
could not ask, so Boltty decided every call.

- ACP as Grok's: `session/new` mints the id (the conversation's), `session/load`
  resumes, in another folder too, `session/prompt` runs a turn, `session/cancel` stops.
  Pictures go as `image` blocks (`promptCapabilities.image: true`).
- Modes are `session/set_mode` per session: `default`, `accept-edits`, `auto` ("Approve
  edits and safe commands; ask before irreversible actions"; it ran `rm` and `curl`
  unasked, in its sandbox with no network), `plan`. Skip Permissions is the launch flag
  `--dangerously-skip-permissions`, for the whole process, so those chats run in a second
  one (`ModeSplitClient`).
- It asks with `session/request_permission`: Allow / Deny only, so no "Always Allow".
  From 1.5.21 its requests carry a string id (`"id":"1"`), answered as it came
  (`JSONRPCID`, which Codex's requests go through too: its schema allows either); read
  as numbers only, the ask was dropped and the turn waited for good. Auto asks too when
  its safety check's model answers 503.
- A spent quota is no error over ACP (1.5.21): the turn ends `end_turn` with "⚠ Individual
  quota reached… Resets in 150h57m56s." as its reply. The record files it as an error step
  (HTTP 429 at 24.3.7, `QUOTA_EXHAUSTED` and a `RetryInfo` `retryDelay` at 24.3.10), so a
  turn ending on one is read there (`ACPAgent.turnLimit`, `AntigravityTranscript.lastTurnLimit`):
  the words leave the reply and the turn fails as a limit with its reset.
- `usage_update {used, size}` gives the chat's context (`.contextUsage`).
  `session_info_update` names the chat, in English whatever was asked, so Boltty's own
  naming stays.
  Default asks before commands and edits, `ls` included; reads in the folder go.
- Model and effort are config options: `set_config_option model` takes the base id
  (`gemini-3.8-flash`), `thought_level` the level. `session/new` lists ids with the level
  in them (`gemini-3.8-flash-high`).
- Edits come with a `diff` in `tool_call_update`.
- A call's run is step 132 (1.5.25): the command's own output at 140.2.3.10.3.4, its exit code at
  .3, the whole output's file at 140.2.7, started 5.6, ended 5.8 (`AntigravityTranscript.run`).
  Over ACP a command's output comes only when it ends, after "Command exited with code N.
  Command output:", which is taken off (`ACPToolCall.withoutPreamble`); the call's `name` is
  `run_command`, its `title` the command line.
- Plan mode writes its plan as markdown into `~/.gemini/antigravity-cli/brain/<conversation>/`
  (`rawInput` `Path`, `ArtifactMetadata.RequestFeedback`) and ends the turn; the file becomes
  the plan card (`ACPAgent.planFile`). It asks before commands even there.
- Skills: `agy -p=/skills --output-format json` in the folder (~7 s, no model
  call, the folder's `.agents/skills` among them, 1.5.11). `/name args` in the
  words runs the skill; the record keeps `/name args` as the person's text.
- Plan limits: `agy -p=/usage --output-format json` (~4 s, no model call);
  groups of weekly buckets, each labelled (`AgentUsageWindow.title`).
- The record is the same SQLite `conversations/<id>.db`, in WAL: open `mode=ro`
  while `agy` runs, `immutable=1` after it exits.
- Steps are protobuf without a schema (`ProtoFields`): `step_type` 14 is the
  person (text 19.2), 15 the reply (text 20.1, thinking 20.3 never shown, calls
  20.7), 17 an error (24.3.1), 132 a call's run (1.5.21; why it failed at 31.2);
  status 7 refused/failed, 6 cut off, 3 done; call id 5.4.1,
  time 5.1; 101 is scaffolding. Usage: tokens at 5.9 (2 in, 3 out, 5 cached),
  model at 5.9.1.

### OpenCode

OpenCode 2.0 renamed much of its API; one build of Boltty speaks both 2.0 and
1.18, and the code accepts both spellings. **Take the version from
`opencode --version` when measuring.**

- **Use `/api/*`**, not the legacy routes: it accepts caller ids and has a
  durable per-session sequence (sent-exactly-once, reconnect without
  duplicates). The OpenAPI document is `GET /openapi.json` on 2.0.
- Live events are `session.*` (2.0) / `session.next.*` (1.18), never
  `message.*`. An inbox item is the person's only when its `type` is `user`: a
  background shell that ends comes as `synthetic` (`<shell id=…>`, 2.3.2), and
  the record files it under `synthetic` too. A turn ends with `session.step.ended` `finish: "stop"`, then
  `session.execution.succeeded` on 2.0. `OpenCodeLiveEventShapeTests` pins it.
- 2.0 field renames: `ordinal` instead of `textID`/`reasoningID`, `id` for
  `callID`, the tool name only on `session.tool.input.started`, user messages as
  `inboxID` + `item.payload`, `permission.*` instead of `permission.v2.*`.
- An interrupted turn is `aborted` on 2.0 (`MessageAbortedError` on 1.18);
  `MessageFailure.isAbort` takes both.
- No event marks a reply complete; the store stamps the last reply finished when
  the turn goes idle.
- 2.0 content parts have no `id`; every field in `OpenCodeDTO` is optional.
- Prompt body on 2.0 is flat `{id, text, files}`; `delivery: "steer"` (2.0.27)
  joins the running execution — that is ⌘Return.
- Permission answers are `decision` on 2.0 (`reply` on 1.18). Send 2.0's and, on
  a 400 only, retry with 1.18's. A gone permission is `404
  PermissionNotFoundError` → `requestGone`.
- "Always" is sent as `always`, as OpenCode's own client does: it saves the rule
  for the whole project (`/api/permission/saved`).
- **Build allows everything** (2.3.2): its rules are `* * allow` but `.env` reads,
  and the last rule that matches wins; Plan denies edits but allows `shell`. A
  session's own `permissions` (`POST /api/session`, `PATCH`) come after the agent's
  and win. A read-only chat gets `edit`/`write`/`patch`/`shell` → `deny`
  (`OpenCodeClient.readOnlyRules`). `POST …/permission {action, resources}` only
  evaluates (`effect`), with no model turn.
- Questions are forms on 2.0 (`form.created` / `form.replied` /
  `form.cancelled`, `POST …/form/{id}/reply` with `{"answer": {key: value}}`,
  `DELETE` to cancel). **A field's answer is in its type**: string, boolean,
  number, `true` for external, an array only for `multiselect`. The `question`
  tool's form always allows a typed answer (`custom: true`). An already settled
  form answers `409` → `requestGone`.
- Auth is Basic with user `opencode`; Boltty's own server gets a fresh
  `OPENCODE_SERVER_PASSWORD`, never logged. The port is read from the server's
  stdout (`--port 0`).
- **Boltty uses the user's background service when it runs** (`opencode serve
  --service`, url and password in `~/.local/state/opencode/service.json`), and
  never starts, stops or reconfigures it. A refused connection or a 401 makes
  `OpenCodeServer` re-read the file (upgrades replace the process). With no
  service, Boltty starts and owns its own server, reaped after a crash from a
  ledger in Application Support (tests use their own ledger).
- **The service cannot open Desktop, Documents, Downloads, iCloud or
  `/Volumes`** (launchd starts it, so no app answers for it to TCC; 2.2.0
  answers the first prompt with an empty HTTP 500 and logs
  `DirectoryAccessDeniedError`). A session in such a folder runs on Boltty's own
  server beside the service (`OpenCodeClient.isPrivacyProtected`), which
  reaches what Boltty was allowed. Both share one database; every
  `/api/session/<id>/…` request goes to the session's server, placed by the
  folder on its record, and the second server's events come on a second stream.
- Undo is `POST …/revert/stage {messageID, files: true}`, which puts the files back
  at once and answers each file's patch, then `POST …/revert/commit`, which takes
  that message and all after it out of the session; `DELETE …/revert` drops a
  staged one (2.3.2). There is no look without the change.
- A fork is `POST /api/session/{id}/fork {before}`: the history up to, not
  including, `before`, copied with new message ids, the folder and model kept
  (2.3.2); `before: null` copies it all.
- Plan mode is the `plan` agent (read-only), `build` the default:
  `POST /api/session/{id}/agent {agent}` (2.3.2). Its plan is its reply; the
  record gains `agent-switched` and `synthetic` entries.
- Skills are `GET /api/skill?location[directory]=…` (2.3.2); a session made with
  no `location` is in home and cannot use a folder's skill ("Skill not found").
  A request opening with `/id` goes as `skills: [{id}]` beside the rest of the
  words, and the record keeps them apart (`text`, `skills`); the mapper puts
  `/id` back in front. `/api/command` (init, review, goal) is not offered: the
  record keeps only the template a command expands to, not its name.
- The model catalogue is `/api/model` on 2.0 (`/provider` on 1.18); free models
  have `settings.apiKey == "public"`.
  `GET /api/model/default` names what a session made without a model starts with
  (2.2.5); that one is the list's default.
- Reasoning levels are a model's `variants` (`[{id, settings: {reasoningEffort}}]`,
  2.2.5); the chosen one goes as `model.variant` when the session is made.
- An effort needs a model (`model.variant`), so a chat with a default model and a
  chosen effort names the default.
- An MCP server's ask with an empty schema OpenCode accepts itself: no form comes
  (2.3.2).
- The record keeps no title for a tool call (2.3.2): a `shell` call is named by its
  command line, and a file tool's (`read`, `write`, `edit`, `multiedit`, `patch`)
  file comes from its input (`filePath`, `path`, `file`). Another tool's path is
  not taken, so it gets no file row.
- **The free tier refuses a session whose id is not in OpenCode's own
  spelling** (`FreeTierError`, measured 2.0.12–2.0.27; on 2.2.5 it is a 429
  `provider.free-limit`, "Free usage limit reached", which reads as a spent
  plan but is not; its card says the free model's limit is used up and offers Choose
  Model, `saysFreeLimitIsUsed`). So the server names every session: any chat can be switched
  onto a free model later. A chat from before that, on a Boltty id, still fails the
  same way on a free model. Do not report this upstream on the person's behalf.
- `POST /api/session/{id}/move` `{directory}` moves a session to another folder
  (2.2.7, from the OpenAPI document; answers 204). `prepareSession` moves it when
  the record's `location.directory` differs, on the server that can open the new
  folder. A prompt to a session whose folder is gone answers 404.
- `POST /api/session/{id}/model` `{model: {id, providerID, variant?}}` answers 204
  and the next turn runs it (2.2.5). Each switch leaves a `model-switched` record,
  which the transcript reader passes over, so an unchanged chat sends none. 1.18 has
  no such route: there the chat keeps its model.
- **A session accepts any model at all**, a made-up one included; the first anyone
  hears is `session.execution.failed` `provider.no-route` ("Model unavailable: …"),
  with no step and no reply. Unread, the chat stood at Working until Stop.
  `session.execution.interrupted` ends a turn the same way.
- **Plan limits** (2.2.6): `GET /api/experimental/usage/limits` gives OpenCode
  Go's `rolling` / `weekly` / `monthly` meters (`percent`, `limited`, `resetsAt`
  in ms) and the Console's budgets (`spent` of `limit` in dollars), `data: null`
  until OpenCode is signed in to its Console. The free models' daily allowance
  is the server's alone: hit after 55, 198 and 141 steps on three days, so no
  percentage is ever shown. Limits show only Go and the Console, or the line
  asking to sign in; nothing is said of the free models.
- `model.updated` / `provider.updated` arrive on `/api/event` when a config edit
  changes the catalogue (seconds, with no restart) and when a folder's instance
  opens; reading `/api/model` raises none.
- `GET /session/{id}/message` caps `limit` at 200; page with
  `order=desc&limit=200`, then `cursor=` alone (never with `order`), up to
  `transcriptMessageCap` (1 000).
- A reconnect asks `GET /api/session/{id}/history?after=<seq>` what was missed;
  only a definite "nothing" skips the re-read.
- OpenCode labels foreign errors `type: "unknown"` with the real JSON nested in
  the message; `OpenCodeMapper.unwrapProviderEnvelope` reads it out.
- A bare `OpenCodeClient` subscribed to `/api/event` hears nothing in tests;
  drive OpenCode through `ConversationEngine`.
- `"\r\n"` is one `Character` in Swift; the SSE parser is byte-based.
- Measured on OpenCode 2.4.5: a tool's `metadata` holds `exit` and `truncated`, and a cut
  output ends "full output saved to <path>]"; `time.ran` is when it started. A code-mode
  `execute` call lists what its script called in `metadata.toolCalls`. A running shell's output
  is only on `GET /api/shell/{id}/output?cursor=&limit=` (with the session's `location`), its id
  in `session.tool.progress` `metadata.shellID`; Boltty reads it every 0.4 s while the call runs.
  `session.tool.called` carries no tool name. `session.retry.scheduled` is a retry note. The
  `/history` route is gone (404).
- A background shell (2.5.0, measured) is the `shell` tool with `background: true`: it is a
  job, `experimental.job.updated` `{info: {kind, id, sessionID, status, title, command}}`
  (`shell`, `subagent`, `image`, `video`, `codemode`; `running`, `completed`, `error`,
  `cancelled`), each time it changes, and `GET /api/experimental/job` lists those still
  running (read again on a reconnect). `POST /api/experimental/job/{id}/cancel` ends it at
  once (204) but **wakes the model**: a `synthetic` `<background-result … state="cancelled">`
  steers in and a short turn of its own follows, as when the shell ends by itself.
  `DELETE /api/shell/{id}` does the same with `state="error"`.

## Reading the CLIs' records

Where each CLI keeps sessions (private formats — read defensively):

| CLI | Where | What Boltty reads |
|---|---|---|
| Codex | `~/.codex/sessions/YYYY/MM/DD/rollout-…-<id>.jsonl` | the rollout; `session_index.jsonl` only for titles (it is not an index) |
| Claude Code | `~/.claude/projects/<mangled cwd>/<uuid>.jsonl` | the file |
| Antigravity | `~/.gemini/antigravity-cli/conversations/<id>.db` | `steps` rows |
| Grok | `~/.grok/agent-host/sessions/<id>/` (2.0); `~/.grok/sessions/<encoded cwd>/<id>/` (1.x) | `session.sqlite`, `meta.json`; 1.x `summary.json`, `chat_history.jsonl` |
| OpenCode | `~/.local/share/opencode/opencode.db` | nothing: its server reads it (`GET /session/{id}/message`); the file also holds credentials |

- One timestamp reader, `ISO8601Stamp` (a scan; `ISO8601DateFormatter` per
  stamp is ~3000× slower).
- Transcripts are read from the end (`FileTail`, scanned with `memchr`); rows
  from the head (`FileHead`).
- Absent is `sessionNotFound`, unreadable is `transport`. A session running here
  that the CLI has not written yet is answered from what is live.
- Every CLI files scaffolding under `role: user`. `InjectedText` holds the
  measured tag lists per CLI — named tags, never a `<` or `#` prefix test.
  Claude Code also files image bookkeeping (`[Image: source: …]`) as separate
  user records.
- Directory names are lossy; paths come from the records.
- Nothing in Boltty deletes a CLI's session. Boltty's own Delete and Clear
  History trash Boltty's records only.
- Two sweeps check the readers against every chat on the machine
  (`TEST_RUNNER_BOLTTY_SWEEP=<dir> ./scripts/test.sh NativeTranscriptSweep`,
  `TEST_RUNNER_BOLTTY_OPENCODE_SWEEP=<dir> … OpenCodeTranscriptSweep`): nothing
  invented, no assistant turn lost, and a histogram of what is shown as the
  user. The ground truth is a second reader written in the sweep. Write
  fixtures from real files, not from what the parser expects.

## The panel

The loop that must keep working:

```
⌥Space → the panel (drips out of the notch)
  → or drag across the screen: that is Ask Boltty (select, speak,
    answered beside the face; the panel hides)
  → type or dictate, Return → conversation starts in the background
  → the shell morphs into the open chat
  → follow up in the same composer; ↓ lists saved chats (from a draft's last line:
    above it ↓ walks the lines); ↑ in an empty field brings back what was asked
  → Escape: chat → (list if it came from there) → first screen → hidden
  → a click outside or the hotkey hides it without stopping work
  → reopened within a minute it returns to the chat it left
  → notify when the agent needs attention or finishes
```

- **One shell, one spring.** Prompt, list, chat and listening orb are states of
  one glass shell (`PaletteGlassHost`), morphing on a critically damped spring
  (`surfaceResponse` 0.3). Content is never scaled. Under Reduce Motion
  geometry settles directly and the content fades in (0.15 s), as a sent question
  does: a cut of the whole panel is not what Reduce Motion asks for.
- **It drips out of the notch** (or the top edge): the shell itself, on its own
  retargeted spring (`beginDrip` / `beginDripOut`, `PaletteDrip`). Keyframes on
  a glass view's layer do not move the glass; the view's frame does. Never put
  the shell in an `NSGlassEffectContainerView` (it draws the glass above the
  host and ignores its clip). The prompt takes keys from the first frame. Off in
  the unit-test host.
- **Locked to the top centre** (`lockedTopGap`), never movable. The open chat
  and the list resize by sides, foot and an iPadOS-style corner grabber; the
  centre stays put. The cursor reaches the screen from a non-activating panel
  through `BackgroundCursor` (private `CGSSetConnectionProperty`, looked up with
  `dlsym`). Sizes are kept in `BolttyAISurfaceSizes`.
- **Resizing gives a little past its limits** (`resisting`, `surfaceResizeGive`):
  a rubber band, resisting from the first point past the limit and never a wall
  (`surfaceResizePull` 0.55 at the edge, at most 120): 1:1 at the edge, it followed
  freely and then stopped dead. The trackpad ticks once as a limit is reached
  (`NSHapticFeedbackManager` `.alignment`), and it springs back on release: the drag
  is let go before the size is put back, or the shell snapped there.
- **Sizes:** first screen 540 × 92 capsule; once the draft wraps or holds a
  card it widens to 680 (until emptied) and grows up to five lines, with the
  cards' band over them; list five rows; chat 584 × 680 default. They reserve their space; short content does
  not shrink them.
- **Return while a turn runs queues** (one slot, shown, cancellable; sent at the
  turn's end, its words fly up from that slot, `queuedWordsSnapshot`); a second
  Return adds to it, a blank line between, never in its place. Pictures wait with
  it, and Edit Message puts its cards back in the composer, not their paths.
  **⌘Return** steers where the agent declares `.steering`. **⌘.** stops where it
  declares `.interrupt` or `.terminableTurn`; the Send slot turns into Stop.
- **↑ in an empty field brings back what was asked**, as Spotlight does
  (`EarlierRequests`, `AgentPaletteView.beginRecall`): on the first screen what was
  sent from it, Boltty's own list apart from the chats
  (`ConversationStore.sentRequests`, `sent-requests.json` beside the index: the
  newest 100, each once), so deleting or forking a chat, by hand or by Keep chats,
  changes nothing in it. Clear History empties it (`forgetSentRequests`) and stands
  while it holds anything, asking only about it once no chat is left. In a chat, ↑
  brings back that chat's own. Every request of every chat, then the request each
  chat opened with, stood there before, and were refused. Words as its bubble shows
  them, each once; the cards in the field stay as they are. A request stands
  selected, so Return sends it again and a keystroke replaces it, and while all of
  it is, the selection is Spotlight's and Siri's: each line on a ground of
  `PaletteInk.tertiaryFill` (white at 5%) with round corners, under the words and a
  little past them (`showsSoftSelection`), not the system's colour. The ground is
  1.2 of the type's size and centred on the small letters, so as much of it stands
  over them as under: on the line's own height it stood high and the descenders
  touched its foot. A long request's lines share one height, a tenth of the size
  apart. ↑ goes further back from the first line, ↓ comes forward from the last, and
  past the newest the field is as it was (↓ is then the list again). An edit makes
  the words a draft like any other; untouched, Escape, leaving the chat, a region or
  a card that asks puts the field back, and hiding keeps the field as it was
  (`keptDraft`), put back as the panel next opens, so the shell does not change
  shape on its way out. Not over typed words, a question or permission card, the
  microphone, a region or the list. ↑ on a chat's first line used to open the list.
- **A composer button has its own key**, shown as glass keycaps on its help tag:
  ⌘D the microphone, ⌘O the folder, ⇧⌘A attach, ⇧⌘M the model (`ComposerChord`, through
  the field's `performKeyEquivalent`). A hidden or disabled button's key does
  nothing.
- **A chat's composer foot is two groups.** Left, what shapes the request:
  + (attach), the folder, the model.
  Right, what is read and pressed: the usage ring, the microphone, Send. Send
  is a white disc with Return in black (the composer's one pure-white fill;
  the glass's fill while there is nothing to send, and while a card waits on an
  empty composer, where Return presses the card's lit answer: two white fills
  were two defaults; a stop square while
  it stops). The foot's controls rest in `footInk` (white at 72%): at the 50% the
  transcript's Copy keeps, what is pressed was the dimmest thing in the panel. The ring is thin, from twelve o'clock
  clockwise, in the group's inks, track and fill each one unbroken
  stroke (cut into arcs, a track of dashes, or a nearly full fill of them, read as a spinner); from 80% used its arc is the accent on glass
  (`planRingWarningPercent`): in the ink, nearly full read as empty. An agent
  that reports no plan (OpenCode's free models) has the chat's context drawn
  there instead (`shownPercent`): an empty ring read as broken. The first screen keeps ring, folder and microphone together on the
  right; the folder's slot moves between the two stacks
  (`placeDirectorySlot`).
- **The model chip says what the chat runs on, in words** ("Opus · High"; a
  CLI that lists only ids gets them read as a name, `ModelSelection.readable`:
  `claude-opus-4-6-thinking` is "Claude Opus 4.6 Thinking"), in the
  group's inks; a long name gives way at its end, never the effort after it,
  and the padding in its pill holds. It gives way only where the composer runs out of
  room: capped at 260, a name beside "Approve for Me" was cut in the widest chat. Its menu (`ModelMenu`) is the
  models (under their providers when there are several, in submenus past 14), the
  chosen model's efforts, and the agent's modes, Plan among them, with its CLI's words
  for each. A mode other than the first is a word on the chip ("Opus · High · Plan"), as
  the CLIs say theirs; ⇧Tab in an open chat walks them. A choice waits for the
  next message, whatever is running. Last, **Continue In** lists the other agents
  (`forkAgents`) while no turn runs and **switches the chat itself** to the one chosen
  (`ConversationEngine.switchAgent`, `ConversationStore.switchProvider`): its session is
  let go, its messages become carried, the new agent starts on its own model, effort and
  mode, and a caption "Continued in Codex" stands where the answers change hands
  (`PaletteAgentChange`). The typed words go with it, else its unanswered or cut-off
  request is sent at once. Forking into a new chat made two rows of one task. The first screen has no chip: a new chat starts on Settings' choice.
- **Key hints after the typed text** read like Siri's "ds — Ask Siri": an em
  dash, then the first hint in secondary ink at the typed size, with no capsule
  and no key ("— Ask Claude", "— Queue"). Only ever that one: a second hint
  read as a second answer, so neither ⇧Tab's next agent nor ⌘Return or ⌘. is
  suggested (the Send slot turning into Stop says the last). None while an `@` or
  `/` list is open: Return chooses from it. They appear after a 1 s rest, drop from the end when short of room, and
  stand on the typesetter's baseline.
- **What comes with the words stands over them as cards, never in the
  sentence** (`PromptAttachmentStrip`, `PromptAttachmentCard`): 100 × 100, side
  by side, scrolling sideways (a mouse's wheel too), the ends dissolving only
  where there is more. A picture or a region fills its card. A file says where
  it is (`~/Desktop/Upload 1.mp4`, the leading folders giving way first, so the
  name always shows) over a tag saying what it is (`MP4`, `Folder`): video and
  PDF too, with no thumbnail. Pasted text says how it begins. A quote is the one
  card wider than it is tall (`PromptAttachmentKind.quote`, `attachmentQuoteCard*`):
  as wide as its words want from 200 to 320, up to three lines in primary ink over its
  tag, with no bar beside them; square, it showed too few words to tell what was quoted.
  It goes to the agent as a markdown `>` quote before the words, and is lifted back
  into its card from the bubble (`SentFile.expansion`, a `quote…txt` of Boltty's own).
  It is words, not a file: no press, help tag, hover light or file menu (only Use in
  Follow-up); Quick Look showed Boltty's own `.txt` and its path.
  The tag is a filled
  capsule, since borders are never stroked. The × comes with the pointer and
  stands centred on the corner's curve at 45° (`attachmentCloseOverhang(corner:)`): past the
  frame's corner it floated off the first screen's rounder cards; a press is Quick Look; in a
  chat Backspace with nothing before the caret takes the last card and ⌘Z brings it back,
  and on the first screen it takes none. A link is not a card: it
  stays words, drawn as a link. Dropped anywhere on the panel it goes through
  `PasteboardIngest`: the field takes no drags of its own, or a file dropped on
  the words became its path in words.
- **`@` brings a file** (`ComposerSuggestionPicker`, `ComposerToken`, `FileMention`, `FileMentionSearch`;
  its first row, where the agent declares `.computerUse`, is Computer Use, which writes
  `@computer`, *Computer Use*),
  the same for every agent, since no CLI offers a search all five share: an `@`
  at the start of a word (never inside one, `me@site.com`) opens a list of up to
  eight at the `@`, above the line where there is room inside the shell (a
  chat's composer), else under the shell (the first screen, whose line is at its
  top: a one-row list fitted above stood over its edge),
  on the panel's frosted glass. What follows the `@` filters it; ↑ ↓ choose, Return
  or Tab adds the file as a card and the `@word` goes, Escape lets that `@` be.
  The chat's folder is walked (hidden files, `skippedNames` and the plain lines
  of its `.gitignore` left out; 40 000 entries or 2 s); where a file is gives way
  at whole folders from the front ("…/Screenshots", `SuggestionPlace`), or not at all; home, the default, and
  any folder holding it are Spotlight's, Library and dot-folders left out. A
  bare `@` lists the newest: modified there, or used in the last 14 days. Not in
  the list's search, while listening, or over a region. From two letters it also
  lists up to three of Boltty's chats whose name holds them, after Computer Use
  (`ChatMention`, the open chat left out): chosen, the chat is a card tagged Chat
  (`PromptAttachmentKind.chat`) that goes to the agent as a `<referenced-conversation>`
  block saying it is context, not a chat to go on with (`CarriedHistory.reference`),
  past 8 KB as a file, as pasted text does. Its own tag, since a request's
  `<earlier-conversation>` is left out of the stored transcript and the bubble's card
  went with it.
- **`/` at the very start lists the agent's skills and commands**, read from its
  CLI (`.commands`, `AgentClient.commands(folder:)`, `AgentCommand`), never
  written down: the open chat's agent, else the one the first screen wears, in
  the chat's folder. The same list as `@`, the description after the name. The
  chosen one goes into the words as `/name `; each adapter carries it the way
  its CLI takes it (*Adapter facts*), and every transcript reads `/name …` back
  as the person's words. A new chat is held to that agent (`holdAgent`), so
  automatic routing never hands a skill to another. The CLIs' own commands are
  never offered: they steer the CLI's session (Grok's `/always-approve` would
  undo Boltty's asking). A slash later in the words is a path, not a command.
- **The caret is placed by frame, never by a constraint's constant**
  (`PromptOverlayView`, over the scroll view, with the key hint): it moves inside
  the layout pass that rewraps the words, where a new constant waits for the next
  pass. The panel opens with it at the draft's end; every other return of focus
  leaves it where the person did (`focusField(caretAtEnd:)`). A draft put in place
  by code drops the whole undo stack: typing is registered on the text storage,
  and undone over other words it throws.
- **The agent reads the words, then the files** (`PromptDraft.separated`,
  `PromptExpansion`): a blank line, then the paths in the cards' order, with
  a space between. A draft stored while files stood in the sentence is read into
  this shape, losing the space either side of each. So nothing is said about
  which file a word meant but the order of the cards.
- **The strip's band comes out of the shell's foot on the first screen**, whose
  top is held under the notch: the line under it and the strip go down with the
  foot (`rideAttachmentBand`, one constraint on the spring's clock), the strip
  uncovered from under the shell's top. Moved at once, the line stood below a
  foot that had not got there, and the mask cut it away. Cards hold the width
  at 680 until the last goes. In a chat the band comes out of the transcript, at
  once. The band is 120 on the first screen (corner 26) and 116 in a chat
  (corner 13), both concentric with their shells; it is nothing while the list
  is up. The placeholder stands beside cards: `isEmptyPrompt` means no words,
  `isWhollyEmpty` nothing at all.
- **The black ramp** (`bolttyAIPrompt`) is on clear glass and runs from alpha
  1 to 0.5; Settings › General › Appearance › Panel glass
  (`boltty.panel.clearGlass`, on) puts it back on regular glass, same ramp,
  chosen as the system's Liquid Glass setting is: the shell itself over the
  stage's wallpaper (`StageWallpaper`), as a
  Clear and a Frosted tile (`AppearancePicker`, `GlassSwatch`). Regular glass adds a neutral grey to what is behind it (about +30
  sRGB over a dark wallpaper), so bare at the foot it read as grey, and darkened
  to hide that it read as too black. The glass lights its own rim, strongest
  along the foot and thinning up the corners; through the ramp's thin end that
  crescent read as a second, tighter corner inside the shell's, so the ramp is
  denser over the rim, at the foot and fading up the corners (`rimShade`). Shaded
  all the way round, with the glass half a point inside the ramp, the edge was a
  black line: the glass runs to the shell's very edge. Over the shade lies a light
  rim of Boltty's own, as Siri's panel has (`rimLight`: white at 0.18 and 0.065, half a
  point and a point): full at the top and the foot, fading over about a corner's
  radius to nothing down the sides, the same whether the panel is key or not. Only
  where the rim is shaded. It is worn by the shell
  in every state
  — first screen, listening, list and chat — never by the composer, and only
  once the state has settled (`applySurfaceStyle` defers changes *to* a wash to
  the end of the turn).
- Opened over Finder with an empty first screen, the panel attaches the files
  selected there (`FinderSelectionService`, Finder Automation). Settings ›
  General › Finder switches it (`boltty.finderSelection.enabled`, on).
- Refreshing rows never orders the window forward or steals first responder.
- Hiding gives the Mac back to the app before it, unless another has come
  forward meanwhile (a link's browser, Finder), which stays (`handBack`).
- **Clicking outside** (a click, not a drag) hides; the panel takes every press
  on the screen, so a click outside does not reach the window below.

### The transcript

- The question is a bubble of white at 12% with white words, round and with no tail
  (`MessageBubbleView`: a capsule while it is one line, else the layer's
  continuous corner of 18; a Messages tail was tried and removed; a white bubble with
  black words was there and outshone the answer it asked for); the answer is prose on the
  glass, Codex's proportions (headings 1.5/1.25/1.125×, line 24 on 15). A
  turn's last answer always has Copy and, where it can be read, the speaker
  under it; a question's row (status, time, Copy) fades in under the pointer, 6
  below the bubble, in room kept for it, and stays until Copy's check has shown.
  Where its turn changed files and the agent declares `.fileUndo`, the row also holds
  Undo Changes from Here… as a button (`undoCircle`, `offersRestore`), as Cursor's
  checkpoints stand on each message.
- **⌘F finds in the open chat** (`ChatFind`, `ChatFindHighlights`): the composer
  becomes the find field ("Find in Chat"), its words put aside as ↑'s recall puts
  them and back with Escape (`EscapeStep.endFind`), Send or a chat left. Matches in
  questions, answers and code stand on white at 20%, the current one on the accent
  under black words, and "— 2 of 7" follows the typed words at once; Return or ↓ goes
  to the next, ⇧Return or ↑ to the one before, the chat gliding there. A folded turn
  that holds a match is open while the find stands (`ChatTimeline.turns(mentioning:)`).
  Work rows and outputs are not searched.
  The open chat's header names it, centred between the back disc and its mirror
  (`headerTitle`, 15 semibold: at 13 it read as a caption over the answer's 15); a double-click edits the name there, Return keeps it,
  Escape puts it back, and a click elsewhere keeps it (`beginRenaming`). A name the
  person gave is the chat's own (`Conversation.hasOwnName`), so no naming replaces it.
  ⌥↑ and ⌥↓ on an empty composer go to the question before or after, the chat gliding
  there (`jumpToQuestion`); past the last one, to the end.
  Over a question that comes an hour or more after what stood before it, or on
  another day, its time stands centred as a caption, as Messages puts it ("Yesterday
  at 18:40", a weekday within the week; `PaletteTimeCaption`).
  A question stands nearer its answer (`previewQuestionAnswerSpacing`) than
  the turn before it (`previewTurnSpacing`), so each pair reads as one; a question
  with no answer, and a time or agent caption, stand a turn's gap below what is over
  them, since each opens the next turn. An open
  chat's empty composer says "Reply…"; the first screen's names who answers
  ("Ask OpenCode"; "Describe a task or ask" only with no agent).
- **Selecting never takes the keyboard from the composer.** A press in an
  answer gives focus back as it ends, the words staying selected
  (`returnFocusAfterReadingPress`), and ⌘C copies them while the composer has
  nothing selected. A selectable label loses its selection with the focus, so
  it keeps the focus until a key goes to the composer
  (`routeKeyFromReadingText`).
- **Words selected in an answer get a bar over them** (`PaletteSelectionBar`, on
  the help tags' grey, its two words quiet word buttons, `syncSelectionBar`): **Start a Side Chat** forks the chat
  from that answer with the words as a quote card in the new chat's composer
  (`sideChat(_:after:quoting:)`; an agent without `.forking` carries the messages
  to a new chat of its own), **Quote** adds them to this composer as a quote card,
  and the microphone does that and starts dictating. A `>` written into the words
  read as markup left half done. It follows its words as the
  transcript moves under them. A press elsewhere, a scroll or a key typed takes the
  bar away, and Escape takes only the bar; the selection stays for ⌘C.
- **Tool calls are rows, folded into one line per run of work**
  (`PaletteActivityGroupView`), said in one line ("Thought • Read 3 files •
  Edit config.ts") with a small chevron after its last word. No box: opened,
  the rows hang off a hairline thread at the leading edge, and an opened
  row's output sits in a filled well. Messages with no words of their own join the next
  (`PaletteTranscript.joined`), so every agent's turn draws alike. A tool
  id with no description of its own is read as words (`run_command` → "Run
  command"), and a bare id of a known kind as that kind ("execute" → "Ran 1
  command", `saysOnlyItsName`); Antigravity's calls fall back to their command
  and file, OpenCode's `shell` to its command line (its record keeps no title).
  Work rows of two messages in a row stand as close as rows of one. **What a call
  is, is the adapter's to say** (`AgentActivity.kind`, from each CLI's own tool
  names); a name is guessed at only where none was said, by whole words
  (`AgentActivityGroup.words(in:)`: "thread" is not "read"). A row keeps what was
  run (`input`: a command line, a pattern, a URL, an agent's prompt), shown over
  its output, and its exit code and time ("Exit 1 · 3 s"); a failed row's line
  ends with its first line of error. Output is cleaned of terminal escapes
  (`TerminalText`). A cut output offers **Show All Output**: the whole of it, read
  again from the CLI's record (`AgentClient.fullOutput`), opened as a text file
  over the panel. Opened, a row's steps fade in (0.12 s) while its height snaps
  (sizes are arithmetic); pressed, its words dim at once. A command's output well is
  the permission card's, black 22%. A subagent is one row, its steps in the well, its doing on the
  working line.
- While a command runs, the working line has its last three lines of output under
  it (`workingOutput`). What the CLI says about the turn itself, a retry, a server
  that did not start, a status, is an `AgentNote` (`AgentEvent.note`,
  `ConversationEngine.notes`): said on the working line ("Retrying · …"), never
  stored in the transcript.
- Work the agent left running after its turn (Claude Code's background commands and
  agents, Codex's background terminals, OpenCode's background jobs; `AgentEvent.backgroundWork`,
  `ConversationEngine.backgroundWork`) is a strip
  at the chat's end while no turn runs (`PaletteBackgroundWorkView`), as a Live Activity
  stands: on the card's fill, a row each, a small green dot, what it is (its command line,
  its agent's task) and, where the agent declares `.backgroundStop`, its own Stop, a square in a circle (`stopCircle`),
  which stops that one alone. One caption with Stop All was there and was removed: it said
  how many, not which, and could stop only all of them. Not stored: it goes with the process.
- A finished turn with work gets "Worked for …" and folds to its last prose, but one
  that ends while the person reads above the end stays open until they come back to it
  (`heldTurns`): folded, what they read went from under them. While they read there,
  what changes above leaves the row they read where it stands (`readingAnchor`). That
  line is a caption (11, tabular figures, `previewTurnHeaderFontSize`): at a work
  row's size and ink it read as one more run of work. A
  running turn, the first one included, shows the transcript and under it a
  working line with the agent's face; under a question it stands where the answer
  will, at their gap (`gapUnderTranscript`): at the gap under the transcript it floated
  twice as far down, between turns. **The work since the agent's last words
  is said there**, not as a line of its own above it ("Reading config.ts",
  "Running npm test", else "Thinking"; `liveWork`, `liveWords`), and joins the
  transcript as its folded line once the agent speaks again or the turn ends:
  a line of work over a "Thinking" line read as two statuses. Its words, the running
  command's output under it and a queued request are in secondary ink: in primary they
  stood level with the answer streaming above. **While the agent writes words it stands
  aside** (`isWriting`: the live reply ends in text), keeping its room, and fades back in
  as work or thinking starts again: taking its room away as words began, the chat sank by
  its height and rose again. When it goes at a turn's end the
  transcript glides on the follow spring's time (`glideScroll`), as words that
  came during a send flight do when it lands (`followLatest`), never a jump. VoiceOver
  hears it when the work changes kind, at most every 2 s (`announce`).
- **What the agent thinks is a row of its work** (`AgentActivityGroup.thought(id:text:)`,
  `reasoning`), as Codex's app shows it: titled by the reasoning's bold heading (Codex's
  summaries) or its first line, opened to the rest in the well, in prose rather than mono. A
  run of thinking with no tool is a folded "Thought" line of its own. While it thinks
  and no tool has run since, the working line says that title in place of "Thinking".
- **A reply grows in its own row**, one text view from its first word to its last
  (`ConversationMessage.growingForm`, `StreamingProse.shown`), set as markdown all the
  way, and keeps that row when the CLI's record names it anew: the turn's last reply
  shown goes on in its row if its id has left the chat (`adoptStandIn`); a row only
  folded away is not handed on, and renamed rows do not fade in as new. A paragraph that grew in a view of its own (a tail) and moved into the row as it
  closed was there and was removed: at every close the two views' heights met a frame
  apart, the clip view pulled the chat back by the difference, and patches for each
  case left others. What changes shape once whole waits until it is (`steady`: a link, a
  table's first rows, a fence, a lone `1.` or `#`), and a cut inside `**` or a backtick
  is closed for the moment (`closingOpenMarks`), so words do not flip from marks to
  style. Words are shown as they come, no pacing: each delta's new words fade in where
  they stand through the agent's light (`MascotPalette.arrivalLight`,
  `PaletteChatMessageView.arrive`), a burst spread over at most 0.1 s, each word fading
  in over 0.16 s on Codex's curve (0.37, 0.55, 0.86, 0.88) while its colour runs from
  the light to ink in 0.28 s. **While a turn runs the chat stands at its end at once**
  (`TranscriptFollow.contentChanged` answers `.jump`): eased after on a spring, every new
  line was added under the view and then risen to, and what stood under the words fell
  and rose with each line. The turn's last change eases (`followLatest`, 0.32 s); a
  scroll of the person's own lets go of the end (any wheel event upward, `TranscriptScrollView`: a slow trackpad moves under a point an event, and each streamed word pulled it back), and only the end itself or a move down into the last 40 takes it back, and the Latest pill's trip is the same
  spring at 0.4 s (`glideToLatest`). A row is sized as it takes new words
  (`PaletteChatMessageView.fit`), not only in its layout. The light is
  the layout manager's temporary colour (`WordArrival`): the text is set once
  per change, not once a frame. A face of one hue (Ember, Mist, Lilac)
  has its light fanned 80° round that hue: lifted as it was, it was one
  pastel and read as no light at all.
  A single newline in an answer is a line, as in Messages: plain markdown read
  it as a space and one-item-a-line answers ran together
  (`PaletteAnswerText.keepingLineBreaks`). Inline code keeps a closing mark (". , ) »")
  a point off its well and an opening one before it, a space or a letter further
  (`roomAroundInlineCode`): at a fixed 8 it read "ends in (2) .". A list's items stand
  5 apart, so a wrapped item ends where it is seen to. A code block names its fence's
  language over the code beside its Copy (`CodeBlock`, `answerCodeBlockHeaderHeight`),
  wraps at words, and is coloured quietly by a small scanner of Boltty's own
  (`CodeHighlighting`: comments, strings, numbers, keywords, calls, capitalised names, a
  diff's lines) only for languages it knows; no package. Output (a fence with no language,
  a command's well, the working line's last lines) colours what a person scans for
  (`outputSpans`): a line of errors or failures in the removed red, warnings in Waiting's
  orange, PASS or ok in the added green; "0 errors" is not an error.
- **An edit shows what it changed** (`AgentActivity.diff`, `FileDiff`): its row says
  "+3 −1" after its words, in green and red written in OKLCH, and opens to the lines
  with two of context and ⋯ between hunks (`previewActivityDiffLineCap` 80; 200 kept).
  It is built from the call's input where the CLI gives old and new text (Claude Code
  `Edit`/`Write`/`MultiEdit`, Grok `search_replace`/`write`, OpenCode `edit`/`write`,
  Antigravity's calls) and read as given where it gives a diff (Codex `fileChange`
  `changes[].diff`, a rollout's `apply_patch`, ACP `diff` content). A failed edit shows
  its error instead. A call that edits several files keeps each one's diff as well
  (`AgentActivity.fileDiffs`: Codex's `changes`, a patch's `*** Update File:` sections,
  ACP's `diff` items).
- **A finished turn that changed files ends in one summary of them**, as Codex's app
  does (`TurnChanges`, `PaletteChangeSummaryView`, under the turn's last message, folded
  or not, above Copy): "3 files changed +62 −13", then a row per file, its folder
  (from the chat's) in secondary ink before its name and its own "+41 −8"; a row
  opens to that file's lines from every edit of the turn, and its right click is the
  file's menu; ⌘-click opens the file in its editor at the first line the turn added,
  where that editor takes a line in a URL (Cursor, VS Code, VSCodium, Windsurf, Zed:
  `EditorLink`), else in its app. Past five files, four show and "Show 3 More Files". **Undo…** stands in
  its head only on the latest turn, where the agent declares `.fileUndo`, and is Undo
  Changes from Here… from that turn's question. A card per edited file, with its size
  and an empty thumbnail, was there and was removed: it said nothing of the change and
  stood taller than the answer.
- **An agent's to-do list is a checklist** (`AgentPlan`, one per turn by `AgentPlan.fold`
  where the transcript is drawn): Codex `update_plan`, Grok `todo_write`, OpenCode
  `todowrite`, ACP `plan` updates and any call whose input is `todos`. Claude Code's print
  mode has no such tool (2.1.335's `tools` list neither `TodoWrite` nor `TaskCreate`).
  While a turn with one runs, the working line leads with it: a segmented meter of its
  steps in the accent and "2 of 5 · Running npm test" (`ChatTimeline.planProgress`,
  `PlanProgress`), the step at work on the meter's help tag; the checklist itself stays
  in the turn and scrolls away with it.
- Only what a turn **made for the person** gets a file card (`PaletteFileRowView`, with
  its actions in reach; `ConversationMessage.fileCards`): a picture, a video, a PDF, a
  document that is not text, an attachment. A text file it wrote or edited is a change
  and goes in the summary (`TurnChanges.isChange`); reads and searches leave activity
  rows only. Pictures get
  Quick Look thumbnails that resolve out of a blur. **A file opens over the
  panel itself** (`PaletteLightboxView`, through `FileQuickLookStore.show(url:from:)`
  and `LightboxHosting`), never in Quick Look's panel, which took the key and the
  panel hid. A picture grows out of what was pressed over a dimmed panel; anything
  else (PDF, video, text) is Quick Look's own view (`QLPreviewView`) there, at its
  page's or frame's shape, fading in, with its controls in reach. Under it stand
  Open in <the file's app> and Show in Finder, glass pills, and its right click is the
  file's menu (`FileActions`: Quick Look, Open in…, Open With, Show in Finder, Copy
  Path), as is a file link's, a file row's and a sent card's: a file the panel could
  only preview could not be got at. A press outside
  it, Escape, Space or Return puts it back. It is a window of its own over the
  panel's, which keeps the key: drawn inside the panel, the chat's content stood
  over it and the controls under it still lit and opened. Every key is its while
  it is up, and nothing else opens over it. Its closing ends by a timer too
  (`lightboxCloseGrace`), and a key or press while it closes ends it at once and
  goes on: waiting on the animation alone, a lost completion left a clear window
  over the screen taking every key and click. A file link in an
  answer opens there too, fading in (a folder goes to Finder): the system's own
  way with one is Finder, which hides the panel. A file that is gone plays the system
  alert. The whole screen opens out of the region it holds (`crop`, the layer's
  `contentsRect`) and closes back into it: grown from the region's frame, it
  stood squeezed. A file pressed outside the panel still goes to Quick Look's panel.
- What the person sent stands over their words as the cards it came as, in rows
  from the right (`AgentPaletteMetrics.sentCardFrames`; `Conversation.sentFiles`,
  `SentFile.lift`), stored on the conversation because providers re-file requests
  under their own ids. A follow-up's words fly up as Messages sends them: a picture
  of the typed words leaves the composer where they stood and fades into the
  bubble, which grows round them from 0.9 on the way (only the bubble: the words keep
  their size, the typed picture fading into one of the bubble's words on the same path; where the
  composer wraps them otherwise, the typed words fade where they stand) (`makeWordsMorph`,
  `PromptTextView.wordsSnapshot`). Pasted text too: its words go inline, and a file written
  beside them is what its card stands on. A card flies there from the strip
  without changing shape. Right click: Quick Look, Show in Finder, Use in Follow-up.
- An Ask Boltty question stands under what it was about, in place of its cards
  (`PaletteAskedRegionView`, `ConversationMessage.askedRegion`): the app and window
  in secondary ink, then the region at the column's width (at most 240 high, its
  edge with the bubble's), with what the answer drew and pointed at on it in the
  marker's colour (the answer's tags, laid over the region's thousandths;
  `ChatWorkspaceCoordinator.withAnswers`). Drawn again, the drawings stand still;
  ones that arrive while it is open are drawn. A press is Quick Look; the expand disc in its corner
  (Whole Screen, `BolttyIcon.expand`) shows the picture the agent was sent.
- A tool cut off with its turn (OpenCode's `error.type` `aborted`) is
  `AgentActivity.State.interrupted`: no warning and none of "Tool execution
  interrupted", since the turn's "Stopped" says it.
- A failure card stands as a Mac's alert now does, every part on one leading edge: its mark
  on top (24, 12 above the title), the sentence under it as the title, at 16 medium, an answer's H3 (`failureSentenceFontSize`;
  at the answer's 15 it read as one more line of prose, at 18 it shouted), the CLI's own words under it
  (`AgentFailureReport.details`, mono in secondary ink, three lines at most, the whole on the
  help tag, Copy on the card's right click), then the buttons. A Details disclosure was there,
  first in the buttons' row and then under them, and was removed: a click to read one line.
  The mark beside the sentence read as four cards built differently. The queued message stands the same way: its eyebrow, the
  words in primary ink, "Sends after this turn finishes." under them, Edit Message under all.
- A failure belongs to the turn that produced it; once the agent speaks again
  it draws no card. A failure is never a bubble. One sentence serves every failure,
  but for a used-up plan, a free model's spent allowance (`saysFreeLimitIsUsed`) and a
  model that has gone (`saysModelIsGone`): that card
  offers Choose Model, its Retry sends the request again, and the chip wears the
  failure's accent. A turn that failed before any reply keeps its words on an empty
  agent message. A turn cut off by Boltty quitting says so (`quitSentence`, a hint,
  no CLI words), and its Retry sends "Continue where you left off.". A re-read keeps a
  failure the CLI's record does not hold; the CLI's words are the latest turn's alone. A
  cause the evidence names plainly (signed out, servers busy, no
  network, the CLI stopped) is said in the sentence (`AgentFailureReport.reason`, by
  whole words and whole status codes); anything else is the one sentence, and the CLI's
  own words stay under the sentence. A used-up plan offers no Retry until its reset (it would
  fail again, `retryReturns`). Any failure offers **Ask <agent>** where another is ready
  with plan left (`nextAgent`), beside Retry but for a used-up plan: the chat switches to
  that agent as Continue In does, its unanswered request sent at once. **Choose Agent…** beside it lists every other
  agent there is (`otherAgents`), so the person picks where the chat goes on.
  A used-up plan with a known reset offers **Continue at 14:30** (`AgentFailureReport.resumesAt`):
  pressed, the chat goes on by itself then (`Conversation.resumesAt`, stored, so a relaunch keeps
  it; `ChatWorkspaceCoordinator.watchResumes`, a timer that checks the clock each minute, so a
  sleep does not skew it), with "Continue where you left off." to a live session, else its
  request again, as t3code does; the card says so and offers Don't Continue. Any message sent,
  or a switch of agent, lets it go. Not in Ask Boltty.
  A signed-out agent offers **Copy Command** (its `signInCommand`, "Copied" for 1.2 s) in
  Retry's place, since signing in is the person's, in a terminal.
  Retry takes the card away as it is pressed; it comes back if no turn starts within 3 s.
- **An error's mark says how bad it is** (`PaletteNoticeView.Look`, `AgentFailureReport.Kind`),
  in Boltty's own two colours on glass (`BolttyBrand.failureOnGlass`, a coral red, the diff's
  removed ink; `waitingOnGlass`, a warm orange between it and the honey accent): something broke
  is the red warning (a turn, a capture, a tool); something waits on the person or on time is
  Waiting's colour with what it waits for (a lock to sign in or to allow, a clock for a limit, the folder,
  power for an agent not ready, a warning for a gone model); a hint is in secondary ink (an
  arrow up to the question above). One orange for all of them read as one alarm. Both are as vivid as the accent (chroma near
  0.2): paler, the red and the orange read as dull beside the yellow.
- **Errors are said on Boltty's glass, never in an `NSAlert`**: an alert activates Boltty,
  which the panel never does, and the panel hides under it. A failure of a turn is its
  card; anything else is the notice over the composer (`PaletteNoticeView`), one sentence
  ending in a stop, Mac's contractions ("Couldn't", "isn't"), never an error's raw
  `localizedDescription`. A notice that needs the person elsewhere carries the one button
  that takes them there (Screen Recording: Open System Settings). It rises in as it comes
  and fades out (0.12 s) before the shell closes round where it stood. `NSAlert` is kept
  for confirming what cannot be undone (Undo Changes from Here…).
- The answer text view is contiguous layout: non-contiguous layout drew long
  answers blank when first shown at their foot.
- Where a line is the point (a table's rule, a quote's bar) it is filled, never
  stroked (wide strokes hit Core Animation's
  wide-line renderer, which can hand Metal a zero-instance draw). A Debug build
  stopped on a Metal assertion is paused, not hung — `sample <pid>` it.
- Sizes are arithmetic: the same function measures and draws.
- **The chat rests on its last words**, as Messages does, never on blank under
  them: a floor that let the question stand at the top of the view, during a
  turn or after it, was tried and removed. Nor does it bounce past either end
  (`verticalScrollElasticity` `.none`): the trackpad's rubber band showed blank
  under the last words.
- **The card stands in the panel at its width before it measures a chat**
  (`enterAddressing`). Measured with no width, the words wrapped narrow and the
  first long chat since launch opened on the blank under its end. A new width
  wraps the words in a pass after the card's own, so the place at the end is
  worked out again once it has (`scheduleReflowSettle`).

### The permission card

- Asked the way a Mac asks: the sentence as title ("Run this command?"), what
  it is about verbatim in a well (tool name as a label, command in mono, long
  commands cut at six lines with "Show N More Lines"), the answers as dialog
  buttons, right to left from the default. The reach of "Always Allow" is a
  caption over the buttons, one sentence ("Always Allow applies to ls in this chat.",
  each adapter's reach written to follow "applies"); "Always Allow: …" read as a label.
- **Return confirms the first answer**, as the CLIs do. Do not change this
  without a new reason. On an empty composer ← and → walk the lit answer
  across the buttons in the order they stand (`moveApprovalFocus`), and Return
  presses the lit one; with words typed the arrows stay with the words.
  The lit one is white with black words (`GlassPillLabelButton.isPrimary`).
  A glass bezel's `bezelColor` drops while the panel is not key, so the fill
  is the button's own. The quiet answers keep the same inset, so nothing
  moves as the light does. Titles are title case, as
  a Mac's buttons are ("Allow Once").
- **Words typed on a permission card refuse it and go to the agent**
  (`.permissionMessage` where the protocol carries them; otherwise refuse,
  stop, and queue the words). A refusal this press did not deliver stops and
  queues nothing and keeps the words.
- Questions: digits answer on an empty composer (not on a permission); a
  question that takes typed answers says so. Return with nothing chosen says so under the
  card with the system alert, and a second press shakes that line and alerts again
  (`refuse`, `shakeNotice`: even swings that die away over 0.4 s, as a Mac's password
  field shakes); the line goes with its question, with a choice made or a
  key typed.
- A re-read closes every open card its snapshot leaves out, so each adapter lists the
  asks its CLI still waits on (`OpenAsks` in ACP and Codex, the live session in Claude
  Code, the server in OpenCode). Left out, a connection anywhere (OpenCode's stream
  reconnecting re-reads every chat) took the card away while the CLI waited for good.
- An ask that is gone (`requestGone`) takes its card away, raises no notice and
  re-reads the conversation. **A question is the exception: it outlives its
  ask.** A form lives only in the memory of OpenCode's process (2.2.5), and a
  real quit stops every turn, so a question left waiting would otherwise be lost
  with the answer typed to it. It becomes late (`Resolution.askGone`, from a quit,
  a relaunch, a gone ask, or a read that no longer lists it with no turn working):
  its card stays, holds nothing up, and its answer goes as the chat's next message
  saying what it answers (`QuestionPrompt.lateAnswer`, `PendingCards`), by the
  path any message takes. Another message or a Stop lets it go; a later read that
  lists the ask reopens it, as after a crash with the service up. Permissions and
  plans are never answered late: a yes to a tool no longer waiting means nothing.
- All cards that ask or wait share one scale and one set of gaps
  (`serviceEyebrow*`, `service*Gap`). A card that holds the turn stands on the
  densest fill in the transcript (`askingCardFill`, 14%, the question's bubble 12%; a failure's
  is 8%): with no borders, at a code block's fill it did not outrank one. Its corner
  is concentric with its wells (`failureCardCornerRadius` = well + padding). It fades
  in as it arrives (0.2 s); an answer takes it away at once, and one the agent takes
  away fades out of a picture of itself (`leaveFading`, 0.12 s).

### The chat list

- Boltty's conversations only, grouped by day, with tabs: **All** (stored and
  coded as Latest) then one per agent that is switched on and on this Mac
  (`AgentHistory.listed`; signed out still counts). With one there is no All, and
  its tab stands alone at its own size in the middle. An agent not listed is gone
  from the tabs, the rows and the search, and from Limits, until it is switched on
  again; its chats stay on disk, and one still working is reached from the tray
  and the notch. Settings › Agents lists every agent, since that is where one is
  switched on. All wears the faces of enabled agents with the last of them in
  front, at a single tab's size, and the others behind its shoulders
  (`AgentHistoryTabView.faceFrames`); the group stays about one column wide, and
  what stands above that size grows up into the tab's padding.
- Ask Boltty's chats are chats like any other, in All and their agent's tab; their
  row carries the latest region asked about, at the face's size, as far in from the
  trailing edge as the face from the leading one
  (`BolttyAISessionItem.askedRegionPath`), so one is told at a glance. A list of
  their own behind a foot capsule, and a tab of their own, were tried and removed.
- **Nothing offers a choice with nothing to choose among.** With one agent there is
  no All, no ⇧Tab or ←/→ in Settings › Shortcuts and none
  suggested when it is not ready, no New Chats strip in Settings › Agents, and the first
  run's list and its walk do the same. Any number from two to five is All and that
  many tabs, sharing the strip.
- Only the chosen tab's face is alive; the live face wakes out of, and returns
  to, the still picture (`handOver`, `awake`) so switching never jumps.
- Rows are built lazily near the viewport (`ResultsListView`); a filtered row is
  hidden in place. A row's preview stops at 400 characters.
- A row's title is the chat's name once it has one, until then the first
  request, cleaned of brackets and Boltty's paths (`ChatTitle`). **The name comes
  once, after a turn that ended well with something said** (`nameIfDue`,
  `AgentClient.chatTitle`, `ChatNaming`, `Conversation.hasOwnName`), fades in on
  the row, keeps the row's place and stays when the talk moves on. OpenCode,
  Grok and Codex name their sessions themselves, so it is read off their records
  (waited for over 22 s). Claude Code's print mode and Antigravity name nothing,
  so it is asked of the smallest model they list, in a folder of its own, at a
  small cost to the plan (5.5 s; `--no-session-persistence`, nothing left on
  disk). `agy` cannot keep no record: each name leaves one conversation, which is
  left alone. No name is no failure: the request stays, and
  the next turn tries again. Ask Boltty chats are not named, and what the
  person typed is still found by search, off the transcript. A row's title is regular and rests in a quieter ink (`historyRowRestingInk`, label at 62%, made by `labelInk` to resolve in the panel's dark appearance: a system colour given an alpha is resolved where it is made, and on a light Mac the titles were black), as the tabs' names do; the chosen row, the one under the pointer and an unread one are in primary ink, the change fading as the fill does. Unread rows have a blue dot and a semibold title. A tab's badge is that blue, counting its chats unread or waiting (`setBadge`); a white dot there for work was removed: a white dot, a blue number and a blue row dot were three marks to learn, and work shows on its row. **A row is
  one line, the title**: a second line of preview or step was there and was
  removed (the preview and step are still searched and read out to VoiceOver).
  A working row's title has a band of the agent's light sweeping across it, as
  the CLIs' shimmer does. Nothing
  runs round the pill: an orbiting outline read as a border and a second
  selection.
- **What the list holds and which row is chosen is `ChatPicker`'s**: the held order, the
  tab, the search, the row chosen after a change (the same chat, else the current one
  outside a search, else the first), the keyboard keeping the choice from a still pointer,
  and the row Escape returns to from a chat. The view turns keys into its calls and draws
  what it says; a rule of choosing added to the view is added there instead.
- The order holds while the list is open.
- **The chosen row is a flat fill, no edge.** A row works out its colours
  again once it stands in the panel: lit before, it took Light's black on a
  light Mac. ↑/↓ scroll the least they must, a day's
  first row brings its heading, and a chosen row never stands under the strip
  or the foot's discs. ⌘↑/⌘↓ (Home/End) take the ends, Page Up/Down a page;
  Tab and ⇧Tab do nothing here (Tab used to type into the field and turn the
  list into a search). A new tab starts at its top.
- The foot holds two glass discs, apart on purpose (a shared capsule would
  say they act on one thing): **New Chat** (+, ⌘N) lower right opens the first
  screen on the chosen tab's agent — All on automatic routing; a tab whose
  agent cannot take a prompt keeps it disabled — and **Settings** (hex nut) lower
  left, 18 from the foot and side (`historyFootDiscInset`). Between them, alone in the middle,
  a glass capsule of the discs' height holds the plan's thin bars
  (`HistoryLimitsCapsule`): the chosen tab's agent, on All the first in the order new
  chats go that has a reading (`newChatOrder`, `HistoryLimitsReading.shown`: OpenCode's
  free models report none, and the foot stood empty), its face leading the bars there, since on All nothing else says whose; one bar, its most pressing window, or one per group where windows
  come in groups (Antigravity's two). Used, not left, in the accent, each bar
  followed by what is used and the time until it resets ("33% · 22d 2h"), the
  capsule as wide as its words; on its help tag every window with its reset
  date, and on All every listed agent's, pinned by a press. None without a reading. They stand inside
  the corner resize grips, which give way on a disc; the rows dissolve under
  them, gone by the discs' middle (faded only to the foot, a day's heading read
  beside a disc, cut by it).
- Right click: Open Chat, Rename (the chat opens with its name being edited), Fork Chat,
  Fork Chat In, Pin Chat or Unpin Chat, Delete Chat
  (Boltty's own, to the Trash). It asks nothing: the row goes at once and an Undo
  Delete pill stands in the limits capsule's place for 6 s (`undoDeleteDelay`),
  the two crossfading as it comes and as it times out (pressed, it goes at once); the
  chat is trashed when it goes, or when the panel hides. An alert for a thing the
  Trash keeps anyway trained the hand to click through. Show in Finder was there and was
  removed: most chats are in home, and the folder chip has it.
- **A pinned chat stands in Pinned**, over the days, on All and its agent's tab, in the
  order pinned (`Conversation.pinnedAt`, `AgentHistory.pinnedID`); a new message does not
  move it. At most five (`pinLimit`): past that it is a second list. No mark on the row,
  the group says it. Keep chats never moves one to the Trash (`ConversationStore.chats(untouchedSince:)`).
- Typing after ↓ searches. `/` and `@` are plain text there, with no list of their own.

### Selecting the screen

Selecting an area and asking about it is Ask Boltty, and there is one way in:
the panel's first screen, where a press on empty glass that moves past 4 pt
draws a region. Nothing switches it on. A chord of its own (⌃⌥⌘) was tried and
removed: one key to remember is the point. ScreenCaptureKit freezes the display (Boltty's windows excluded), the
outside dims to 40%, the border is light in the agent's gradient
(`ScreenSelectionGlowView`, its inner glow faint, so what is selected keeps its
colours; handles at the corners alone under 120 a side), and the shell stands beside the region. The
pointer stays an arrow; only handles show resize cursors. While a drag
would select, the pointer resting on the empty glass gets "Drag to ask about
an area" beside it ("Drag to add an area" over a chat;
`ScreenSelectionPointerHint`, help-tag style, after the help tag's rest),
following it until it reaches the shell or presses. Three regions drawn
(`boltty.selection.regionsDrawn`) and it has done its work: shown for good, it
stood over the page each time the panel opened.

Once a region is drawn the shell is the face, the words and the microphone:
no folder chip or usage ring, and ↓ ↑ Tab do nothing (↓ used to open the
list over the region), but for ↑ ↓ in a question being typed (below). ⇧Tab still changes the agent; it wears Ask
Boltty's (`RegionAsking.answeringAgent`) from the selection's first frame, and the first
screen gets its agent back afterwards. **Escape or a click off the region lets
go of the whole question** (`letGoOfRegion`): the microphone stops first (left
running, its silence sent the words as a chat with the first screen's agent),
what was said goes, the prompt is as it was before the region, and the panel
closes. The microphone opens by itself — select, then speak. **The question is
spoken, unless Settings › Ask Boltty › "Questions can be typed" is on**
(`boltty.talk.takesTyping`, off). Off (`asksByVoice`), the shell is the orb for as
long as the region stands and keys that would type or paste do nothing. On
(`regionTakesTyping`), the microphone still opens, and the first key that says
something (a paste too; not a space or a Backspace over nothing) stops it and the
orb becomes the first screen's field, with the words already heard in it
(`RegionQuestion.isTyped`, `takesEdit`): no folder chip or ring, always 540 wide (at
680 it could change sides of the region), ↑ ↓ walk its lines, ⌘D dictates into it
as on the first screen. A microphone that fails leaves that field, in place of
letting go (`typeAboutRegion`). Either way only words are sent: a paste is plain
text, nothing is dropped, and ⌘D is the one composer chord left. Return, ✓, a
silence after speech sends; Return or ✓ with nothing said is the system alert and
the listening goes on, and the take's × lets go of the question as Escape
does. So the orb is never left with a microphone that is not listening
(`listenForRegion`): a redrawn region listens again, an engine that ends its
take with nothing heard is started again, a microphone slow to start says
"Getting the microphone ready…" in the orb in secondary ink
(`showRegionVoiceStatus`), and one that fails is tried once more
("Trying the microphone again…"); a second failure lets go of the region and
the first screen says why (`regionMicrophoneFailed`). Words already heard
when it fails stay in the orb, for Return. The region is cut off the main thread (the
region at display pixels, the whole screen at 1568 with the region outlined,
the app and window under it, Vision's text) and goes with the words to
`AskBolttySession.ask`.

**It is one movement.** The shell stands at the corner of the region where the
drag ended, on that side if the prompt fits there (`shellAnchor`), and is the
orb from the first frame, growing out of a speck on the region's edge on the shell's spring
(`regionSeed`); the face does not fly in, since the prompt it would come from
was never seen. The edge by the region and the shell's top hold as it grows
with the words. Sent, the turn starts at once and the shell closes into the orb
round the face while the words and the dim fade (`collapseToFace`, 0.26 s).
Said rather than typed, the shell stays round the words while the region is cut
(`holdWordsForQuestion`): let go of as the take ended, they went out and the
prompt stood there for that moment, which read as the words vanishing.
Then the panel goes at once, and the face beside the pointer takes up from
where the orb's stood, at its size (`handRegionOver` →
`AskBolttyOverlayController.arrive`). It flies on a low arc (0.55–1.1 s by
distance, at most 80 pt up, a little larger at the top), landing at its own
size, and only then does its bubble come out of it (`popBubble`). The answer
done, the bubble draws back into the face (`rest`). A bare version, face and
words on the dimmed screen with no glass, was tried and refused: the face hung
in nothing.

What the prompt held, words and files, waits out the question: taken out as the
region begins, so the microphone opens, and back in the prompt afterwards. Over an open chat a dragged
region is a card in its composer; a click outside still hides. Screen
Recording is asked the first time; refusals are said in the panel.

### The folder chip

Home is the folder glyph alone; elsewhere the folder's name on a light pill. A
click opens a menu: Show in Finder, Copy Path, Open on GitHub, No Folder, Recent
(up to five, from Boltty's chats), Open Folder…. Once a chat has a session the
folder can still be changed where the agent declares `.folderMoving`
(`canChangeWorkingDirectory(of:)`); the session goes on in the new folder from
the next message (`ConversationEngine.moveToFolder`, carried by
`prepareSession`). Elsewhere, and in Ask Boltty chats, only the actions remain.

**In a repository the branch stands beside it on a pill of its own** (the same
view, `WorkingDirectoryChipView(part: .branch)`, with Boltty's `git-branch` icon,
in a slot after the folder's; read from the repo's files without running `git`, so
`GitRepository.localBranches` is `refs/heads` and `packed-refs`). It has no key
of its own but is a Tab stop after the folder. Its menu is two rows
(`BranchMenu`): **Switch Branch ›**, whose badge says who is asked ("Asks Claude
Code": the chat's agent, on the first screen the one a new chat would go to) over
the other local branches, and **Copy Branch Name**. Boltty never switches a branch
itself: a choice sends "Switch to the git branch `x`." to that agent as any message
goes (`askToSwitchBranch`), or, with words already typed, adds it after them for the
person to send. Switch Branch is off in a read-only chat and where there is no other
branch. The branch used to share the folder's pill as "folder · branch", with the
folder's menu under it.

### Listening

Pressing the microphone on the first screen collapses the shell into an
orb of the panel's own glass under its black ramp, and the prompt's face
**flies into it** (`beginFaceFlight`, 0.55 s on a
small arc, from its place and size on the prompt to 48 in the 84 orb). The
orb draws nothing of its own: a black orb, lit gradients and an aurora were
each tried and refused. Once words are heard it grows into a capsule (up to 380 wide,
`listeningMaxWidth`): the face rises to its top with the spring and
**watches the newest word** (`MascotNSView.lookAtWindowPoint`; the
`.listening` mood's gaze and turn were widened so it is seen to) and nods
at each new one (`MascotNSView.nod`), and the
words stand under it in centred lines that **run downward**, the capsule
growing a line at a time to five (`listeningMaxLines`); past five the oldest
line rises under the face and fades through a gradient mask over the room
above the lines (`ListeningWordsView.headroom`), never cut at an edge. A word a line re-centres glides there. **Each word
arrives slowly in the face's colours**
(`ListeningWordsView`, 1.1 s: the sharp word fading in, its colour running from
the face's gradient to white; a blur round it and a shadow under it read as a glow
and were removed: no text glows), rising a
little into place; words heard together a beat apart. Only words past the
end arrive: a word the engine revises changes in place (arriving again, the
last few words blinked on every result). **An open chat never becomes the
orb** (`dictatesInChat`): the transcript and composer stay, the words go
straight into the field, and the composer's foot becomes the take
(`ChatDictationBar`): × lets it go and puts the draft back, a neutral wave
of the voice runs leftward (`DictationWaveView`, a bar a frame, gated as the
glow is but quicker), the time it has run, and a lit microphone that ends the
take and leaves its words to edit; Send stays Send and sends what was said.
The empty field says "Listening…". Escape is ×, ⌘D is the microphone, the
foot's other chords do nothing, and an empty Return is the alert. A pause
never sends here: the take ends only by a press. Enter is ✓, which waits for the engine's
final text **as the orb**, then goes from the orb straight to the chat (or the
prompt) in one move while the orb fades on the shell's spring
(`voiceGlowOrbReleaseDuration`). The orb casts no shadow: the shell's shadows
read as a dark rim round it. A long silence sends, but only after speech was
heard. The face in the orb hears: it swells a little and widens its eyes with
the voice's level (`MascotMotion.hear`), so it is seen to listen before a word
is recognised. A region's microphone that has given no sound at all (only zeros: a quiet room
reads as `VoiceDictationService.quietRoom`, not 0) 5 s after its first take says
so in the orb ("No sound is reaching the microphone…",
`watchForSilentMicrophone`): a muted or wrong input otherwise waited in silence.

## Ask Boltty

- **One gesture: select, then speak.** The region, the listening and the
  words are the panel's (*Selecting the screen*); Ask Boltty is the session
  and the answer. The freehand trail and the ring at the pointer
  were removed: a region says what is meant exactly.
- A region drawn warms up the chat and its session (`RegionAsking.regionReady`); let go of
  unasked, a chat made for it goes (`cancel`).
- Sent: the screen at 1568 px with the region outlined (what 0–1000 measures
  across) and the region up close, the window under the region, Vision's text
  in `<screen-text>`, and `AskBolttyPrompt.bracket` (answer in one or two
  sentences, in the asker's language, a link as it is, point and draw with
  tags). Nothing said is nothing sent.
- **The picture holds only what the question is about** (`FrozenScreen.layers`):
  the windows the region shows, what they have open over them (a menu, a
  popover: the same owner above layer 0), the menu bar ("where is Export?") and
  the region. The rest is painted out where it stands, so the coordinates hold
  and a window or another app's banner lying over a shown one stays hidden; the
  prompt says it is hidden on purpose. A window above layer 0 as big as the screen
  is ignored: some are clear (the system's Screenshot keeps one at the menu bar's
  level). The whole screen selected, the whole screen goes. A region's card
  in a chat goes the same way. People read "this area" as what is sent, and the
  picture is something Boltty makes (*Boltty is a wrapper*), so README and
  Settings › Ask Boltty say so.
- Over a Finder window or the desktop the prompt names the folder and what is
  selected in it (`ScreenSelection.finderSpot`, `FinderSelectionService.place`,
  on a 1.5 s timer; Settings › General's Finder switch), so "organise this" has a
  "here". The window is told by its name and a point in it, from what Finder
  lists (`parsePlace`), never by a guess: Recents, a search, a refusal or no
  answer name no folder and the prompt says to ask. The chat works in that folder:
  Ask Boltty does not move a session, so one warmed up elsewhere, or going on from another
  folder, gives way to one started there (`reopen`).
- Tags: `<point x y label/>`, `<circle>`, `<box>`, `<arrow>`, `<line>`,
  `<path d>`, `<label>`, `<board>…</board>`, coordinates 0–1000 of the picture.
  Each is shown when the reading reaches its sentence; drawings stay until the
  next question, a click or Escape. The chat card strips the tags. A `<point>`
  is shown by the face flying beside the spot with a small pointer of its own
  (`AskBolttyPointerMark`, the face's colours under a white edge; a ring was
  tried and refused): its tip lands on the spot, its tail lies toward the face
  (`pointerTurn`), and it travels with the face.
- **Nothing waits for the words.** A new build's first accurate Vision reading takes
  about 70 s (macOS compiles the model for the Neural Engine; 0.2 s after, 27.2), and
  the face waited on it. So the region is read from the moment it is drawn
  (`RegionReading`, `ScreenTextReader`, threads of its own), a question sent waits 0.6 s
  at most for the words (`regionWordsWait`) and goes with the pictures alone, a step's
  look 2 s, and 4 s after launch a sample is read so the compiling is done
  (`ScreenTextReader.warmUp`, with Screen Recording allowed). Never `await` Vision
  without `Deadline`.
- **Words, not pixels.** Vision reads the picture the agent is sent (hidden
  windows painted out) into lines and words with their boxes (`ScreenText`,
  `ScreenRegionCapture.labels`), listed in the prompt as `<screen-labels>`
  (`x1 y1 x2 y2 words`, 0–1000), at most 5 KB: the menu bar's and those nearest
  the region kept first, listed in reading order (12 KB was 3–4 thousand tokens
  a question). A `<point>` with `text="…"` lands on those words, matched whole
  (`AskBolttyPoint.placed`, `ScreenText.find`: "Save" never in "Saved"), the
  nearest within 250 of where the agent put it; else where it put it.
- **Steps.** Three steps or more come as one sentence each after its own
  `<step text x y/>`, shown one at a time, numbered (`AskBolttySession.isGuiding`);
  a click anywhere (`leftMouseUp`, a global monitor that takes nothing from the
  app) moves on after 0.45 s. Each step after the first is found by its words on
  the screen as it is then (`look`: a fresh capture read locally, nothing sent),
  so a menu's item the agent never saw is still pointed at; looked for twice,
  else the face goes where the agent put the step, or back to the pointer; a
  step whose words are still streaming waits for them. Escape ends the walk, and so does a
  minute with no click (`guideIdleLimit`): the face holds Escape while it is up.
- **What the keys do is said where they act** (`PaletteKeyHints`, a capsule of
  the shell's glass and ramp, always frosted, its keycaps round and concentric): under the region's orb "esc Cancel" while the
  microphone starts, "Speak your question · esc Cancel" while it listens ("Speak or
  type your question" where it can be typed), "⏎ Ask · esc Cancel" once something was said, Ask alone filling from the left in the face's light as a pill of its own with a round
  front (`PaletteKeyHints.pill`; run across Cancel too, the fill said "ask" and "cancel" at once), each keycap and word turning
  black whole once the fill passes its middle (faded, the words went grey), its first fifth shown as nothing and what is
  drawn easing after it, VoiceOver told "Asking in a moment" as it starts (`PaletteKeyHints.follow`: levels come in steps and fall at every word), as a pause runs
  toward sending by itself (`setRegionSilence`, the silence watcher's progress;
  speech empties it), and "Asking…" from Return or that pause until the face
  takes over (`regionHints`, `layoutRegionKeyHints`, riding the shell's spring,
  above it near the foot of the screen); under the face "esc Stop" while it thinks, and "Click to go on ·
  esc Stop" through steps (`AskBolttyController.keyHints`). At rest "⌥Space
  Ask more · esc Close" stands in the words' place. While no sound comes the
  orb says so and the tag keeps only Cancel.
- At most two sentences of an answer are said, one at a time: a new sentence
  takes the last one's place (`captionSentences`, `answerSentences`). The answer
  ends when the voice falls silent; `$speakingID` tells before the value changes,
  so it is read on the next turn of the run loop (asked at once, the voice was
  still saying it, and nothing ended the answer until the store moved).
- The answer comes beside the face word by word, each arriving as
  the listening words do (`ListeningWordsView`, `isCentred` off; "Thinking…", a step, an ask and a failure arrive so too, all at
  once), the bubble
  growing to fit what has come (`revealWords`, `growBubble`); a new sentence
  starts it afresh. **The words hold still**: the bubble's top stays and lines
  are added below, only the face bobs, and the side stays while the widest
  bubble fits, gliding across when it does not. On the left it stands at its
  whole sentence's width (the words hang from its left edge). The bubble is
  the shell's glass under a ramp of its own, black at 94% to 84% (`askBolttyBubble`):
  at the shell's 50% foot it went grey over a white page and the words fell under
  AA. Its padding is 18 by 12, which reads even round a line's leading, and its corner
  18 (`bubbleCorner`): the worded orb's padding and corner share made a pill of it. Its
  window is never key, so the glass lights no rim and the rim shade, a black line
  there, is off (`shadesRim`). The bubble changes side rather than
  stand on the region or a drawing, where the other side is free (`bubbleSide`).
  **Drawings are a marker's** (`AskBolttyDrawingLayer`, `MarkerLine`): one colour,
  the face's strongest, with no gradient and no edge, a faint shadow of the same
  colour; the line sways, changes width with the hand and the direction, overshoots
  where it closes, and is the same each time it is drawn. A glow, a white edge and a
  gradient were tried and refused. A board is the marker's too, straight on the screen
  beside the bubble: on glass and on a sheet of paper it was refused. Labels are white
  pills with black words. It draws quickly, stroke after stroke, as a hand does. With blips
  (`AskBolttyBlips`, rendered on Core Audio's thread — its block is made
  `nonisolated`). Saying it aloud
  (`SpeechOutput`: Supertonic's 31 languages, once it is downloaded) is
  Settings › Ask Boltty › "Say answers aloud" (`boltty.talk.speaksAloud`,
  off; until Supertonic is here its download stands in the switch's place),
  read into `AskBolttySession.speaksAloud` as a question is sent. Said aloud,
  the words still type out, without blips over the voice. A voice still loading
  (a new build compiles Supertonic for 47 s) is not waited for: that answer is typed
  (`AskBolttySpeaking.isReady`; a region drawn loads it), and a piece the voice could not
  say is shown all the same.
- **The face waits after the answer** (`AskBolttyOverlayController.rest`): its
  words go once said, key hints say what can be done (`restHints`, gone after 5 s, since a bubble riding with the pointer gets
  in the way), and it goes by itself after 12 s. It returns to the pointer unless
  it pointed at something: then the place is the answer and it stays on it.
  **While it is there the launch key goes on with the question**
  (`AskBolttyController.questionToContinue` → `AgentPaletteController.askAgain`):
  no panel to pass through, the same region, the same agent, listening; the
  screen is taken afresh. A question within ten minutes, by either way, continues
  the same chat (`choosePlace`); one that cuts off a first answer still running
  starts a new chat, since that turn has not stopped yet.
  A click or Escape takes it sooner; the panel opening does too. What it drew
  outlasts it, until a click or Escape.
- While it works the words beside the face say what it does, as the chat's working
  line does (`BolttyAISessionList.liveStep`), read-only or not: its reasoning's title
  while it thinks, a tool's file, else the tool's own words ("Editing…" only when it
  gives none). Under them, in the same bubble, the turn's last two steps done stand
  with a check, newest first (`liveTrail`, `AskBolttyStepTrail`), so the work is seen
  to move. They are plain: the chat list's shimmer across them was tried and removed.
- The overlay is one `PassivePanel`; frames are snapped to pixels so the face's
  drawable never reallocates.
- Ask Boltty chats raise no banner, unread mark or notch line. They are kept, as
  any chat is (Settings › Privacy › Keep chats), with the region and the whole
  screen each question was about (`AskedRegion`, on its `SentFile`; both counted
  in `filesInUse`), and are listed with the rest, marked by their region (*The chat list*). Ten minutes after the last answer, unless working, waiting or open in
  the panel, the chat's session is let go (`settleAskBolttyChats`,
  `ConversationEngine.releaseSession`) and the next region starts a new chat; a
  question within those ten minutes continues it. A chat nothing was asked in,
  and one from before Ask Boltty chats were marked, is forgotten. Gone on with in
  the panel it is the person's own chat
  (`keepChat`): no longer read-only, its process let go before the next send, and
  a new region starts a chat of its own. A chat waiting on the person opens the
  panel on it, every time it waits; while it is open there, nothing about it shows
  beside the pointer.
- Read-only by default (`Conversation.readOnly`): the engine refuses every
  permission (what the agent asks the person still reaches them), Claude Code and
  Codex start without write tools, and asked to change something it says where the
  switch is. With "Can make changes" on it does what it is clearly asked, told not
  to narrate. Back at work after saying
  something it returns to the step, and what it says when done has its own two
  sentences. Claude
  Code's read-only tools include WebSearch and WebFetch, let through without
  asking (`readOnlyAllowedTools`): "find where this news is" needs a search.
- Who answers: the chosen agent and model if ready; with none chosen
  ("Automatic", first on the strip and the default), whoever a new chat would go
  to among agents that take pictures, in its default model. **A used-up
  plan does not refuse a question**: unlike the panel, Ask Boltty passes over an
  agent, chosen or not (`AskBolttyConfiguration.lineup`, in `AgentRouting`'s order or
  `AskBolttyConfiguration.ranked`'s), whose plan window is exhausted or that hit its
  limit here (until the reset, else 15 minutes), and says so beside the face
  ("Claude Code's limit is used up · Codex answers"). A turn that fails before
  any word — a limit, a model gone, any failure — gives the same question to the
  next agent, each once (`AskBolttySession.handOver`), but not after an agent that can make changes ran anything; with none left the face
  says why, with the reset time for a limit. Spent agents are tried last, not
  never, since the usage read may be stale. No model is
  hunted for by name: an "Automatic" that meant Claude Code on Haiku was tried and
  removed; today's Automatic names no agent and no model. Chosen in Settings › Ask Boltty on the strip New Chats
  has (`AskBolttyAgentPicker`, `AgentChoiceStrip`); "Can make
  changes" is the one switch for access, in a group of its own, Access, right under
  Who answers, with what is sent; last under Answers it stood beside the voice. Always at the model's lowest
  effort, never the effort the agent's chats use and never stored
  (`boltty.talk.effort` is retired, inert), `low` before `minimal`
  (`AskBolttyConfiguration.fastestEffort`):
  a CLI's own default is its highest, and Antigravity's Flash took 14 s at
  high, 7 s at low (1.4.12). Antigravity still spends ~3 s on a turn that
  only opens the screenshot; `content` is text, and `@path` does not inline it.
- A new region while an answer runs stops the voice **and the agent's
  turn** (`stopTurn`), so the old turn doesn't keep spending the plan.
- **Escape calls an answer off** while it thinks or answers: it stops the turn
  (`ConversationEngine.stop`) and takes the face, its words and its drawings
  away. It is a Carbon hotkey (`AskBolttyController.escapeKey`), so it needs no
  permission, held **only while the face or a drawing is on the screen and the
  panel is not up**: for that time Escape does not reach other apps, which is
  why the face does not stay for good. Before sending, Escape is the panel's: it
  closes the question (*Selecting the screen*).

## Automations

A chat can repeat: its request runs again by itself on a schedule (`Automation`,
`AutomationSchedule`: daily at a time on chosen weekdays, or every hour). One menu does it all,
the system's, as Boltty's menus are (`RepeatMenu`): **Repeat ▸** on a chat row's right click, on
a question's (that question is what repeats; from the row, the chat's last), and under the open
chat's name, where the schedule stands ("Every day at 9:12 · Next tomorrow at 9:12") and a click
opens it, as does a clock disc at the open chat's top right, the back disc's mirror. It offers
Every Day, Every Weekday, Every Week on <the request's weekday>, Every Hour, the chosen one
checked, then Time, a time field in the menu itself (`RepeatTimeView`, an `NSDatePicker`): a
list of hours there was refused. The time first offered is when the question was asked. Once a
chat repeats: Run Now and Don't Repeat. Settings › Automations lists the same, one row each:
name and schedule (a press opens its latest chat), the frequency menu with Don't Repeat, and the
time. A form per automation, with request, agent, folder and access, was built and refused as too
much.

- **A run is a new chat** (`ChatWorkspaceCoordinator.startAutomationRun`), as its chat was: the
  same agent, model, effort, mode, read-only and folder, sent through `ChatOutbox.start`, so
  Attention's banner and unread, cards and Keep chats treat it as any chat. A card waits for the
  person, as in any chat; nothing is decided for them. The chat it was made from joins it
  (`Conversation.automationID`). Stored in `automations.json` beside the index, by the one writer.
- **`AutomationScheduler`**, owned by AppDelegate: one timer to the next run (at most a minute),
  checked again on wake, clock, time-zone and day changes, and once the agents are probed. Runs
  due together start 20 s apart. After a sleep only the latest due run goes, and only within
  half its period (12 h for daily, `grace`); else it is recorded as missed. A run is skipped
  while the last one still works or its agent is not ready or spent; a gone folder or three
  failures in a row pause it (`pausedBecause`, said in the menu), and choosing a schedule again
  goes on from then (`reschedule`), so nothing missed meanwhile runs. While a run works the Mac
  is kept from idle sleep (a `BackgroundActivityAssertion` of its own).
- **The chat list shows one row per repeating chat**, its latest run, with a clock where Ask
  Boltty shows its region (`BolttyAISessionList.latestRunOnly`, `BolttyAISessionItem.repeats`);
  a run working, waiting, unread or open keeps its own row, and a search finds every run.

## Computer Use

Boltty's own, for every agent (`.computerUse`), an experiment turned on per chat by
`@computer` in a request: the first row of the `@` list ("Computer Use"), kept in the
words, read by `ChatWorkspaceCoordinator.takeComputerUse` into `Conversation.computerUse`,
which the engine carries to the session (`AgentSessionOptions.computerUse`, the socket).
Never in a read-only or Ask Boltty chat. Claude Code's own is not offered to `--print`
(its docs), Grok 1.0.92 and OpenCode 2.3.2 have none, and Codex's answers only OpenAI's
processes, so it is Boltty's to give.

- **An MCP server in Boltty, a Unix socket per chat** (`ComputerUseServer`,
  `$TMPDIR/boltty-cu/<chat>.sock`, 0600), joined by each CLI through `/usr/bin/nc -U
  <socket>`. Claude Code: `--mcp-config` and `--allowedTools mcp__boltty` (turned on
  mid-chat, the process is let go). Codex: `config.mcp_servers.boltty` on `thread/start`
  and `thread/resume` (`default_tools_approval_mode: approve`, `tool_timeout_sec: 600`:
  without them Boltty's on-request policy held the call); turned on mid-chat the thread
  is unsubscribed and resumed. Grok: `mcpServers` of `session/new` and `session/load`;
  loading a loaded session again in the same process brings them (1.0.92).
  Antigravity takes them in `session/new` and `session/load` over ACP, as Grok does
  (accepted on 1.5.18; its tools not yet seen in a turn). The plugin and hook Boltty
  installed before (`~/.gemini/config/plugins/boltty`, the `boltty-permission-gate` key)
  are removed at launch (`AntigravityClient.removeOldGate`). OpenCode adds MCP
  servers to a whole server, so Boltty's own OpenCode servers start with the tool
  (`OPENCODE_CONFIG_CONTENT`, one socket, `openCodeSocket`) and a chat with Computer Use
  runs on Boltty's own server beside the person's service, like a protected folder.
  A call is the chat whose session `_meta` names; naming none, it is the OpenCode
  chat whose request runs only when one runs at all, so another chat (read-only, Ask
  Boltty, or without `@computer`) never borrows a chat's apps. All five saw the window's picture and typed in TextEdit
  but Grok, whose turn was not seen (its balance was spent).
- **Only what Boltty started is answered**: the peer's pid (`LOCAL_PEERPID`) must
  descend from Boltty's (`ComputerUseServer.descends`). The socket is a way into
  Boltty's Accessibility grant, which must not open to anything else on the Mac. `nc`
  under every CLI descends. A second, read-only Boltty opens no socket: it would take
  the first one's place.
- **Who may act** (`ComputerUseController`): a chat with Computer Use on whose request is
  running, one chat at a time. Each app is asked on the chat's own permission card
  (`ConversationEngine.ask`, ids `boltty-ask-…`, which a re-read never takes away):
  Allow Once is that app for the request, Always Allow for the chat while Boltty runs.
  Words typed on that card refuse it and go back in the tool's answer ("They said: …"),
  for every agent, so nothing is stopped or queued for them.
  Terminals, password managers, System Settings, script runners and Boltty itself are
  refused (`MacControl.refusedBundles`); password fields are never typed into.
  Accessibility is asked the first time a tool finds it missing.
- While a chat holds the Mac, "<agent> is using <app> · esc Stop" stands at the foot of
  the screen (`ComputerUseIndicator`; under the menu bar it stood behind the panel).
  Escape is Boltty's (`GlobalHotkeyService` number 3) only while the panel is closed,
  as Ask Boltty's is, and the "esc Stop" there only while Boltty holds the key: it stops
  the turn as ⌘. does (`stopConversation`) and refuses the rest of it. Both go when the
  turn ends.
- **Accessibility first, then pixels** (`MacControl`, its own queue, 1.5 s per AX
  call): a reading is the front window's elements, numbered, with their place in a
  picture of that window (ScreenCaptureKit, 1280 on the long side, JPEG). A click on a
  field puts the caret in it (`AXFocused`), on anything else presses it (`AXPress`,
  `AXShowMenu`, up to five parents); only a point with neither brings the app forward
  for a real click, and the pointer goes back. Typing sets `AXSelectedText`, else
  keystrokes to the app's pid. Every action reads the app again 0.45 s later.

## Other surfaces

- **Notch face** (`NotchMascotController`): a black circle beside the camera
  housing, or in the middle of the menu bar on a Mac with no notch
  (`NotchMascotGeometry(topEdgeOf:)`), one face per agent with something to say
  (up to four, most urgent nearest the notch). It speaks a line ("Needs your approval · Claude",
  "Done · <chat>"); approvals and questions hold their line, others fold after
  6 s. No circle when there is nothing to say. Never key, never activates.
- **Permissions window**: four rows (Microphone + Speech, Screen Recording,
  Notifications, Finder Automation), each Allow / spinner / check / Open
  Settings…, re-read every 1.5 s. Allow All asks in order, Screen Recording
  last. Permission callbacks are never main-actor isolated (TCC calls them on
  its own queue).
- **First run**: the launch film (`Resources/first-run.mp4`, with its own sound and in
  English), played once by `FirstRunShowController` over the whole screen, filling it.
  It is drawn 1.54:1, a MacBook's shape, with nothing that matters in the 84 of 1248
  at the top and foot, so a 16:9 screen loses only those. Skip Intro or Escape ends it; under Reduce Motion
  it is left out; the Sounds switch mutes it. It fades into the Daybreak sky
  (`AgentBackdropView`), which stands under the setup card. The film is made in
  `.scratch/launch-film`, not in the app: a show drawn live by Boltty's own views
  (1 900 lines) was there and was removed. Then the setup card (agents, faces, keys, voice,
  permissions) on the panel's glass. With no agent on the Mac the first
  step says Boltty needs one, the face step is left out, and Not Now goes on. The voice step offers Parakeet and
  Supertonic, both unticked; a ticked one is chosen and downloaded in the
  background once setup ends (`installSetupVoices`), Apple's engine standing
  in until then. `-boltty.replayIntro YES`, `-boltty.skipShow YES`,
  `-boltty.setup.step N` in Debug. Launch with `open`, never the binary from a
  shell (TCC would attribute the request to the shell's app).
- **The menu-bar mark** (`StatusBarIconRenderer`, the hexagon with soft corners)
  stands still. Moves of its own, blinks and glances, were tried and removed; work is
  the notch face's to show. Any click opens one system menu (`StatusBarController`):
  **Limits** first (`LimitsMenu`, rows from `ChatWorkspaceCoordinator.usageGlanceRows`),
  a row per plan window: the agent's name on its first, in a column as wide as the longest, a ring (14, 2.5 wide, the segmented meter's motion: growing, the white sweep, the glow from 80%; Waiting's orange when spent), the percent used and the time left ("36%  49m"; the window's title and reset date on its help tag). No faces. The menu is as narrow as its names and times need, never under 200. Read again as it opens and redrawn while open; an agent whose first reading has not come stands as an empty ring beside "Reading limits…" (`UsageGlanceRow.showsBeforeReading`), but OpenCode, which has limits only on a Go or Console plan. An agent with no plan window to show (signed out, none reported, OpenCode's free models) is left out, and with none the Limits heading goes too; below them only Check for Updates, Settings and Quit (Boltty AI, the working chats, unread and Agents in Settings were removed: the hotkey and the notch say them). A panel of its
  own on panel glass with the menu behind a More disc was there and was removed:
  two layers to reach Quit.
- **Settings**: a sidebar of pages (General, Agents, Voice, Ask Boltty,
  Automations, Shortcuts, Privacy: the chats on disk, Keep chats and Permissions, which
  stood as a group at General's foot), standard parts but for what is selected: the sidebar's rows and
  the segments are drawn here, since a `List`'s selection and a segmented
  `Picker` take the person's accent. The sidebar wears the page's grey: the
  system's sidebar glass took the wallpaper's tint beside it. A row (`SettingsSidebarRow`) leads with its page's
  icon (`SettingsPage.icon`, 18 in secondary ink, no tile: the maintainer's pictures
  on 24 pt tiles were tried and removed); the chosen row a
  quiet grey fill with semibold words: a yellow fill there shouted over the
  page. Every segmented choice is `GlassSegments` (one glass thumb on a grey
  track); a yellow one was drawn beside it on Usage and was retired. The sidebar
  takes the focus as it appears, so the arrows walk the pages and no control opens
  wearing a ring. Bare faces with the chosen one on a soft grey
  tile were tried and removed: every choice of a thing seen is a tile. The selected page is
  `boltty.settings.page` (`-boltty.settings.page agents` opens a page). The window
  opens at 760 × 560 (`BolttySettings` keeps its frame; the older
  `BolttySettingsWindow` and `BolttySettingsSidebarWindow` frames are inert) and
  is sized after its view controller is set; the sidebar width modifier is last on
  its column. The launch key on General is a grey capsule (`ShortcutRecorderCapsule`,
  128 × 24, the accent while it listens). **Shortcuts shows one place at a time**, as
  macOS's own Keyboard Shortcuts does, on `GlassSegments` (`ShortcutPlace`: Boltty AI,
  where it opens, Chat, Ask Boltty, App & Edit); the filter over them searches every
  place. Every key is drawn as keycaps (`KeyCaps`, `KeyCapPart`), "or" between two that
  do the same, each a 20 × 20 rounded square (wider only for a word) outlined in a hairline, its
  icon or letter at 12 in secondary ink, as Claude's own Settings draws keys: round caps
  of glass, then white ones, grew and shrank with what they held; one that can be changed stands in a soft well
  (`showsKeycaps`), turns into the accent capsule while it listens, the held modifiers
  as caps in it and no focus ring (a 128-wide yellow box with a blue ring read as a
  system field), orange while it clashes, and has ↺ beside it once changed. App & Edit
  holds the menu keys, which can all be changed, with Restore Defaults at its foot, lit
  only when one was. With every key as text, the changeable Edit keys first and in grey
  capsules, the panel's keys stood a screen down. A whole agent row opens its page, its
  padding too.
- **Settings says only what matters**: a row's title, its control, and a note
  only where something is wrong, waits on the person, costs something (a relaunch,
  deleted chats) or leaves the Mac (what Ask Boltty sends, what a permission mode
  lets through). Notes explaining what a switch obviously does were everywhere and were
  removed: they read as written by a machine.
- **A setting that changes what is seen shows it** (`SettingsStage`): the thing
  itself, a real view of the product in an `NSViewRepresentable`, over one
  wallpaper of Boltty's (`StageWallpaper`, `Resources/stage-wallpaper.webp`,
  1280 px, 40 KB), changing as the control
  does: built of the parts the product draws with (its glass host, faces,
  backdrop renderer, attachment card, listening words), never a picture of them.
  Either it opens its group, the row's whole width an even 8 from the group's
  edges (`SettingsPreview`): Finder's selection (`FinderSelectionSample`, the files
  faded on the prompt while the switch is off, which says "Ask <the next chat's agent>"
  as the panel does),
  dictation's words (`DictationSample`) and Ask Boltty's answer beside the face
  (`AskAnswerSample`). Or the choice itself is tiles, each the thing in small
  (`AppearancePicker`, on `RingedChoice` with a `tile`): Panel glass's Clear and
  Frosted (`GlassSwatch`), then on a row of its own Backdrop's Standard, Sky,
  Space and Black (`BackdropSwatch`, the sky a still from the backdrop's own
  renderer, `AgentBackdropRenderer.still`); side by side in one row the tiles
  were too small to hold the panel. A slider and three large stages there made
  General three screens long. A switch of behaviour with nothing to see has
  none; New Chats and an agent's model had one and lost it.
- **App icon**: Boltty's own or an agent's, chosen in Settings › General › Appearance
  under the backdrop (`AppIconChoice`, `boltty.icon`: `standard` or an agent's id). One
  sideways row (`ChoiceStrip`, the backdrop's gap) of tiles of the backdrop's height over
  the stage's wallpaper (`SettingsStage`), each showing every look its icon has, the
  squircles 40 and 4 apart: **Boltty** (`AppIcon.icon`, Icon Composer; light, dark and
  clear, so one tile wider), a rule, then all five agents (`AgentHistory.tabOrder`; light
  and dark), named by their face's shape (Blossom, Spotty…; "shape · gradient" where a
  name would come twice, Boltty's own among them), the agent's name on the help tag. An agent's icon is drawn by Boltty
  (`AgentAppIcon`): its own face (Settings › Agents), happy (eyes ^ ^), half again the
  squircle's size and leaning in from the lower left, so the icon's edge crops it, looking
  up and out, seen by a nearer camera than the face's own (`MascotRenderer.Frame.camera`,
  carried in `build.z`; 0 is the shader's 90) on a quiet ground: on light, white down to
  a pale grey with no colour; on dark, deep and running down from its gradient's first
  hue to its last. A centred face, a diagonal sweep of three hues with a light behind the
  face, one tint, graphite, and the face's hues on the light ground were each tried and
  refused. The fur's faint edge is cut away (`trimmed`: on a
  dark ground the lit tips read as a glow), all inside Icon Composer's squircle, 824 in
  1024 over a soft shadow, cut to it once (`cut`: ground and face each clipped let the
  white ground through the edge's soft pixels). Under the face, a light glow of its own
  colours (`glow`: the face blurred, 16 lower, at 0.35), as Icon Composer's coloured shadow
  falls under a layer; Core Image's blur is the linter's, so it is Accelerate's tent filter. The system lights the edge of an icon made
  in Icon Composer, light along the top and foot and shade down the sides, over its layers
  too, but not of a picture handed to it, so that light is laid on here: added to the
  colours as ictool adds it to a grey fill (half a level off on yellow and purple), from
  `edge-light` and `edge-dark`. The look worn is the system's icon style, not dark mode and
  not the person's
  (`SystemIconStyle`): System Settings › Appearance › Icon & widget style is SkyLight's
  (`SLSIconAppearanceConfiguration`'s `appearanceTheme`: 1 Light, 2 Dark, else dark
  mode), and `AppleIconAppearanceTheme` stays unset however it is chosen (macOS 27,
  measured). Its changes come as `kSLSCoordinatedIconAppearanceConfigurationChangeNotificationName`,
  distributed, so heard with `.deliverImmediately` (an inactive app's are held back),
  and `NSWorkspaceIconAppearanceConfigurationDidChangeNotification`. The icon is drawn
  0.35 s after the choice, so a tile's spring is not held up, and only when the choice,
  the face or the look has changed. macOS has no alternate icons, so `AppIconWearer`
  sets `applicationIconImage` for the running Dock tile and writes the picture onto the
  bundle (`NSWorkspace.setIcon`, off the main thread) for Finder and a kept Dock tile;
  Boltty's own takes it off. Boltty's own is `nil` on the Dock, which then draws the
  bundle's icon itself, glass and every icon style; a picture handed over is flat. But
  AppKit keeps the first icon it read, which may be an agent's written onto the bundle,
  so once one has been there this run Boltty's own is read afresh from the bundle
  (`NSWorkspace.icon(forFile:)`) after the file is gone, at 512 points: it comes at 32,
  64 pixels, and the Dock blurred it. The update row in Settings shows the same picture
  (`dockPicture`, else `applicationIconImage`). The written file breaks
  the bundle's seal (`codesign --verify` fails; the app still opens), so Debug builds and
  a second, read-only Boltty skip it: Xcode's codesign refuses it on the next build. An update brings a clean
  bundle and the choice is written again at launch. `scripts/render-app-icons.swift`
  (pass it `ictool`'s path) renders Boltty's looks, the squircle and the edge light
  (what it adds in red, takes away in green; Dark's own gradient fitted out) into
  `Resources/AppIcons`; the clear one is `ictool`'s `ClearLight`, a still stand-in for the
  glass. `-boltty.dumpAppIcons <dir>` (Debug) writes every agent's icon to look at. A
  cluster of every agent on one icon, five drawn faces with a ground chosen light or
  dark, and a choice of four worn only on the running app (it showed only while a
  window was open) were tried and removed. `boltty.appIcon` is that last one's retired
  key, inert on disk.
- **Settings › Agents** opens on **New Chats** (two agents or more): a strip of
  tiles as Appearance's are (`AgentChoiceStrip`, `RingedChoice` with a `tile`): each
  face on a plain grey 60 × 60 tile (on the stage's wallpaper it outshone the faces), the chosen one ringed in the accent
  over its name's accent capsule. Automatic first (the last face in front and the
  others behind its shoulders, `FaceCluster`, All's frames scaled into the tile) then
  each enabled agent (`NewChatsPicker`); under it a line
  saying who takes the next chat. A picture of the first screen and of each
  agent's plan under the strip was tried and removed: the strip says it. A
  "Preferred" tag with a Make Preferred button on each agent's page was there
  before: to change it one had to open an agent. ⇧⇥ under the line is keycaps, as
  keys are drawn everywhere. Then the list, one row per agent: face, short name (the
  strip's and the tabs'; the full one stays on its page),
  one line of what a new chat would use (or why it can't), its switch.
  A row opens the agent's own page (`SettingsLocation`, in the back/forward
  history; only the page is stored): the agent and its switch,
  model, reasoning, permissions (the chosen mode's words when it is not the first), its
  limits (*Limits in Settings*), and the face's shape, gradient and finish, each a strip
  of named tiles (`MascotChoiceRows`, `RingedChoice`); a grey square round the chosen
  face, unnamed, was there and was retired. Never expand every agent on
  the list again. `-boltty.settings.agent claude` opens an agent's page.
- **Installing an agent** (`AgentInstaller`): one not here has Install in place of
  its switch (setup's first step, Settings › Agents). A press downloads the maker's
  own script, the one its site gives for `curl | sh`, over HTTPS and runs it off
  stdin, with no terminal, no `sudo`, 10 minutes at most; never without the press.
  All five ran so in 13–25 s and put the CLI where `ExecutableLookup` looks
  (2026-11). It runs on the person's own PATH, since the installers add their folder
  to the shell's profile only when PATH lacks it. `opencode.ai/install` is
  OpenCode 1; Boltty takes `/v2/install`. Signing in stays the person's, in a terminal.
- **A plan window's meter is segmented** wherever it stands as a bar (the tray menu, an agent's
  page in Settings, the list's capsule; the composer's ring is whole, *The panel*): one segment per hour of a window shorter than a day, per day
  otherwise (5-hour 5, weekly 7, 30-day 30), each a capsule, the fill running across them as one solid run with a round end, no fade (a fade
  over the last 30% made 40% read as a tenth), across segment edges. Each meter moves
  (`MeterMotion`, Core Graphics on a 60 Hz timer only while something moves): seen, it grows
  from nothing to the reading on a spring (0.7 s) and a band of white light runs along the
  fill twice, a pause between; a new reading moves it there. From 80% a white glow inside the
  fill's end breathes (2.2 s, drawn at 30 fps), steady under Reduce Motion, which also drops
  the growing and the sweep. The tray's meters grow only the first time the menu shows them (`UsageSegments`, `SegmentedUsageMeter`, `UsageMeter(segments:)`).
  Segments are equal capsules, at least twice as long as they are high and 3 pt, else one bar; a window of no length (OpenCode's
  named ones, a budget) is one bar. A window whose reset has passed reads 0% at once and the
  limits are read again (`ConversationEngine.watchForResets`); each agent's read has 15 s
  (`usageReadDeadline`), so a slow one never holds the rest. The composer's ring keeps its
  place while a ready agent's first read is out (`awaitsUsage`), and the list's capsule
  counts down each minute.
- **Limits in Settings** stand on each agent's own page, under its model and
  permissions, while it is switched on and ready (`AgentLimitsSection`, from
  `ChatWorkspaceCoordinator.usageGlanceRow(for:)`): a row per plan window — its name,
  its meter, how much is used and when it comes back ("resets in 1h 55m", as the menu
  bar says it; a bare time read as time used or left; counted as the composer's ring counts it
  — never what is left; never summed across agents' different units), the meters,
  percentages and times each in one column. Every window is shown at once. A spent
  agent's heading says "Limit reached". The foot says when the limits were read
  (`usageReadAtByProvider`), or that the read did not come and they are that old
  (`usageMissed`; the meters dim). An agent that has reported none says so. A signed-out
  agent's page has Copy Command beside its switch (`AgentId.signInCommand`:
  `claude auth login`, `codex login`) and no limits: its old ones are dropped. Signing in
  happens in a terminal, so the page asks every CLI again whether it is signed in before
  reading limits: when shown, when its window comes forward (at most every 30 s), and on
  Scan for Agents. The list keeps one line per agent. A Usage page of its own, every
  agent's windows in one list in the order new chats go to them, was there and was folded
  into the agents' pages; a stored `boltty.settings.page` of `usage` opens General. Before
  it, a card per agent with a heading over each window took two screens for five agents,
  and an overview of every CLI's history on the Mac (`AgentStatisticsReader`), then
  Activity, a week of Boltty's own chats as faces and then as a streak, were each there
  and were removed: they said nothing the person acted on.
  `Application Support/Boltty/Usage/statistics.json` is the first one's cache, inert on
  disk.
- **Reading aloud** (`SpeechOutput`) is Supertonic's (below) or nothing:
  the Mac's own voices are never used. In Boltty's process they are the
  compact ones (Siri's are spoken only for Apple's apps, as compact Samantha
  for anyone else), and they could not read Ukrainian at all. Until
  Supertonic is downloaded, Settings › Voice shows only its download, the
  per-answer speaker button does not appear, and nothing is said.
  **"Read answers aloud"** (`boltty.speech.readAnswers`: empty = Never,
  `voice` = When I Asked by Voice, `always`): when a chat's turn ends well
  (`ChatWorkspaceCoordinator.onTurnFinished`, never Ask Boltty), the start of
  its last reply is read — up to three sentences, code and marks dropped
  (`AnswerReading`). "By voice" is the panel's mark that dictation wrote into
  the prompt sent (`onPromptSent`'s `byVoice`, not stored). It never talks
  over something else being said; hiding the panel does not stop it; a new
  request or the microphone opening does. `boltty.speech.voiceByLanguage`
  and `boltty.speech.engine` are retired keys, inert on disk.
- **Dictation**: Apple's engine by default, optional second language as a
  second recognizer on the same audio (`BilingualDictationEngine`), decided per
  phrase by confidence (`BilingualTranscript`). `fastResults` lowers
  confidence, so with two languages the transcriber is built from options.
- **Parakeet dictation** (`ParakeetDictationEngine`, Settings › Voice ›
  Dictation, `boltty.dictation.engine` = `parakeet`): once downloaded,
  every take whose dictation language is one of its 25 goes to it
  (`VoiceDictationService.localEngine`, asked at each take); others stay
  Apple's. It hears Ukrainian and English in one take, so while it is chosen
  the language pickers are hidden, and it needs the microphone only, not
  Speech Recognition.
  It reads whole takes: the take so far again every 0.7 s for live words,
  once more on release for the final text. Own Core ML port
  (`ParakeetTranscriber`, `ParakeetTDT`): 15 s windows with 1.6 s of sound on
  each side of what is decoded, the predictor's state carried across. On the
  owner's 30 takes it matches FluidAudio (WER 14.7 %, CER 10.1 % vs 10.0 %;
  Apple bilingual 21.8 / 14.0) at ~0.12 s a take, ~600 MB loaded; first load
  in a new binary 24 s (Core ML compiling), then a fraction of a second.
  Loaded when chosen (dropped after a minute unused), and 10 minutes after the
  last take. No Russian letters appeared in Ukrainian takes, so there is no
  uk/ru filter.
- **Local voice models** (`LocalModelStore`): Parakeet Ultra (dictation,
  632 MB) and Supertonic-3 (speech, int8 Neural Engine buckets, 268 MB), Core
  ML builds from FluidInference on Hugging Face, run by Boltty's own code — no
  package. Downloaded only when the person asks; Apple stays the default.
  On the Voice page choosing Parakeet is asking: its menu item names the
  size, the download starts at once, and Stop takes the choice back; one
  that is here and not chosen gets one line with Remove…. Supertonic has a
  Download button where its rows will be.
  `LocalVoiceCatalog` pins each to a commit with every file's size and
  SHA-256, written by `scripts/pin-local-model.py` (change the revision there,
  run it, review the diff); a file that does not match is not kept. One folder
  per model and revision in `Application Support/Boltty/Models`, a download in
  progress is `<folder>.partial` and resumes with what is missing; folders of
  older revisions are deleted, nothing else there is touched. Right after a
  download every `.mlmodelc` is loaded once so Core ML compiles it (Parakeet's
  first load took 48 s; then 0.3 s). A second Boltty downloads and deletes
  nothing. Hashing and compiling are blocking and run detached. Licences:
  Parakeet CC BY 4.0, Supertonic BigScience OpenRAIL-M (its `LICENSE` is
  downloaded with it). Measurements and the plan: `.scratch/local-voice/`.
- **Supertonic** (`SupertonicSpeaker`, Settings › Voice › Voice, stored as
  `boltty.speech.localVoice` = a preset `F1`…`M5`, default `M3`; chosen on a
  sideways strip of plain circles, each a mesh of two of Boltty's gradients
  (retired ones too), deepened, no faces (the faces' gradients alone read as
  one pale family; faces
  were tried and refused; `VoiceSwatch`, `VoicePicker`): a press chooses and
  plays, a press on the chosen one plays again): once
  downloaded it reads every language it speaks, and nothing else is said.
  Each piece is synthesized on a serial queue while the one before
  plays through one `AVAudioPlayerNode`; `onStart` fires when a piece is
  heard. A piece that fails is skipped.
  Measured on an M1 Pro (Boltty's own port): load 0.5 s from Core ML's cache
  (47 s the first time in a new binary, which "preparing" pays), 0.1–0.2 s
  per sentence, ~104 MB. All three estimator buckets load up front, so there
  is no slow first sentence (FluidAudio loads them lazily: 6.7 s). Loaded at
  launch when chosen, dropped after 10 idle minutes; the audio engine stops
  whenever nothing is queued.
  - **One language per pass.** In a Ukrainian, Russian or Bulgarian answer a
    run of Latin words is its own English pass (`SupertonicText.runs`), joined
    without the silence each pass ends on (`SupertonicSynthesizer.joint`);
    read as Ukrainian, "README" came back "ядм". Tagging the Latin runs inside
    one pass (`<uk>…</uk> <en>README</en> <uk>…</uk>`) made the model drop
    whole words: never do that.
  - A pass is at most 70 characters (57 for ko/ja): the 128-scalar window
    degrades toward its end. The last run of a pass ends on a stop, others on
    a comma, so they do not fall.
- **Sounds**: send (system sound, three variants), done and needs-you (the
  banner's own sound), and the system alert for an empty Return. All synthesized
  by `scripts/render-sounds.py`. One switch silences all. No sound on hover or
  click.
- **Attention** decides, once per change of a chat's state, what the person is
  told (`Attention.notices`): a finished turn, a failure, a spent limit, a wait for
  approval or an answer, each a `Notice` that rings a banner, marks the chat unread
  and, for a finished turn, may be read aloud. Nothing for Ask Boltty, a hand-over,
  or a Stop Boltty asked for (`ConversationEngine.onStopRequested`: an adapter's
  Stop often comes back as a plain idle). The chat on screen is read aloud but
  neither rings nor turns unread. The store sets no unread of its own. The notch and
  the tray take their words, titles and which chats count from it.
- **Banners**: title = the chat's row title (`ChatTitle.forRow`: a Done comes
  before the chat is named, and the raw request held Boltty's paths), body =
  `<status> · <agent>`, never the reply. Opening the chat or deleting it takes its
  banner out of Notification Center (`notificationWithdrawal`). A reply typed into
  a banner while a card waits goes to the chat's composer, not away.
  Xcode registers every build product with LaunchServices; unregister scratch
  builds (`lsregister -u`) or banners show a stale icon. Notification Center keeps
  the icon it first read for a bundle id until `usernoted` restarts.

## The mascot

- A ray-marched plush solid (`MascotShaders.metal`): six outlines (`MascotShape`,
  stored as `bloom`, `capsule`, `daisy`, `hex`, `orb`, `triangle`), stuffed by a
  harmonic-distance field computed once per outline; eyes and smile are black
  plugs set into the cloth; matte soft-touch lighting in Oklab under a written
  studio of four softboxes; finishes velvet and fur.
- Six gradients (`MascotPalette`), written in OKLCH and mixed in Oklab; `lagoon` and
  `slate` are the stored ids of Mist and Lilac. Retired ids still load.
- **Every agent wears its own face**, chosen on its page in Settings › Agents; no two alike
  (`MascotRoster`). Stored as names in `boltty.mascotByProvider`. Where no agent
  speaks, the preferred agent's face is used; Boltty has no face of its own,
  but in the first-run film (the hexagon in Daybreak).
- One `MTKView` per face, one shared pipeline, drawn on demand from the shared
  60 Hz `MascotClock` timer (a display link measured worse). A face at rest (no
  action, no wake, pointer still) draws every other tick: at 60 the panel's face
  cost 7–8% of a core. `currentDrawable`
  only inside `draw(in:)`. Nothing on the canvas may force an offscreen pass (no
  filter, mask, `masksToBounds`). Two rays a pixel live, four for stills; the first screen's
  face is drawn at twice the screen's scale (`promptMascotSupersampling`); extra
  rays only where a 2×2 quad disagrees; `shadeSolid` is `noinline`; the march is
  bounded by a box.
- Motion is Boltty's own (`MascotMotion`): layered attention, breathing and one
  action at a time; pokes pick a different reaction each time. Signs: yaw right,
  positive pitch up, roll clockwise, lift down.
- Judge looks from the contact sheets (`TEST_RUNNER_BOLTTY_CONTACT_SHEET=<dir>`),
  which draw into sRGB on purpose. `half` is a type in Metal.

## The voice glow and shader effects

- The glow (`UI/Voice/`, `VoiceEdgeGlowView`) draws nothing: its rays of the
  face's colours under the shell while listening were refused. The view stays
  for the take's clock and phase. Never `presentsWithTransaction` (it starved
  the run loop).
- The listening orb is the shell's glass and draws no light of its own.
- **Backdrops** (`AgentBackdropView`): what the chat list and the open chat
  wear behind their content, one choice for every agent in Settings › General ›
  Appearance (`boltty.backdrop`): Standard (the glass), Sky, Space, Black (solid, no
  glass through it, its clock stopped). The first
  screen and the listening orb stay glass: a sky squeezed into them read as
  flattened. Its colours are the face shown (the chat's agent, the list tab's);
  the list's All tab wears a neutral grey sky (`AgentBackdropSky.slots(for: nil)`),
  and a change of face blends the ramp in Oklab over 0.6 s rather than jumping. The sky
  drifts at 1.6× its scene clock (`AgentBackdropView.pace`) and fades both in and
  out. It was a choice per agent for open chats only;
  `boltty.chatBackdrop.<agent>` is retired, inert. Matrix was removed; a stored
  `matrix` reads as Standard. Standard is the default, and nothing stores
  another for the person. Settings chooses it on tiles in the row under the
  panel's glass, each an open chat in small over the stage's wallpaper wearing that
  backdrop (`BackdropSwatch`): the backdrop's own renderer, not a mock-up. It
  was `GlassSegments` over a large live chat (a
  dark capsule with one thumb of the system's glass, untinted, stretching toward
  the choice and swelling while pressed; the system's segmented `Picker` drew the
  person's blue, and `NSSegmentedControl` has no glass thumb outside a toolbar). Over the glass, under the
  transcript, dark at the top for the white prose. Each face has its own sky
  (`AgentBackdropSky`: zenith, horizon, cloud light, cloud shade, middle,
  glow, written in OKLCH), the feeling of the face's colour rather than a wall
  of it: a soft gradient through a few related shades, leaning across the chat
  and breathing, with clouds shaded in the sky's own colour; deeper than
  Messages' and rolled off under a brightness ceiling because the prose has no
  bubbles. The sky mixes in Oklab and its ceiling (`oklabCeiling`) lowers
  lightness alone, chroma kept, and cloud tops carry the sky's glow: dimmed in
  sRGB, white read as grey and yellow as olive. High clouds take their light from
  the sky behind them. Space reads the same Oklab ramp: each light (the
  glows, the stars, written in OKLCH, tinted toward the face's light at their
  own lightness) is tinted in Oklab and added in linear light, as light adds,
  then goes under the ceiling and darkens at the top by lightness alone. A sky between two hues opposite each other has a colour standing
  between them (Daybreak's violet, with rose cloud light): blue straight into
  orange mixed through grey. Space is a night of that sky: the
  ramp from a soft light in the middle (the middle tone, warmed a little by
  the glow: dark orange read as mud on Daybreak) to zenith at the edges, its shape loosened by drifting noise, at a lightness of
  about 0.1 and a fifth of its chroma, so the colour is seen to change, quietly
  (a near-black field with one blurred glow in a corner read as a stain; the
  same field coloured from that corner, as too loud), and stars in four depths: gathered in loose drifts, mostly faint, white,
  bluish, warm or in the face's light, the brightest with a halo and faint
  rays. No clouds, no milky way (each was tried and refused). The sky is after
  Messages' (read off `DynamicBackgroundPosterExtension`'s `clouds.vfx`:
  sprites warped by two scrolling noises, edges choked, ramp-tinted, three
  depths), with noise in place of their textures. **The corner is the
  layer's**, from the glass's rendered corner and curve; a squircle formula
  in the shader did not match. Sky draws a pixel per two points, Space at
  full scale; while the shell morphs (`morphingTo`) the sky is drawn
  once at the size it is going to, pinned to the shell's top and uncovered
  as it grows; where the shell is still wider or taller than that size it is
  scaled up just enough to cover (`cover`, through `contentsRect`), since bare
  edges read as a black rim, with its clock stopped so the live sky that takes over on
  settling is the same frame (redrawn at every size of the spring, the
  list-to-chat morph stuttered; held back, it popped in late); 20 fps, and the clock stops while the window is occluded (a hidden
  panel keeps the view).
- `UI/Effects/`: a thumbnail's reveal out of a blur, a sent card's whip to
  its place over the bubble, the selection border's light. Each always ends by a timer, is made
  through `make` (a failable `NSView` init crashes), and uploads textures as
  8-bit sRGB.

## Design contract (AppKit)

- **Icons are Boltty's own** (`BolttyIcon`, `Resources/Icons`;
  `BolttyIconView` in SwiftUI). Never an SF Symbol. A 16 × 16 grid, a 1.25 stroke with round ends, drawn only of lines and
  true circular arcs, every turn a tangent arc (1.25 at a joint, 2 for a medium corner,
  3.25 for a box's; 0.75 only on a pointer's tips; a few shapes keep a
  size of their own, such as the Return arrow's 2.75). The one turn with no arc is a
  tip: an arrow's strokes meet on their round ends, since a fillet made
  a blob of it. So nothing is sharp or nearly so, no curve is by hand, and a shape's
  two sides are one number. An icon is changed in `scripts/render-icons.py`, never in its file,
  and `scripts/check-icons.py` then judges the files: lines and arcs only, no kink at
  a joint, the ink clear of the edge. One colour, outlines only: no icon is a filled version of another. On a tile of its own colour (the permission window) it stands in white. An icon is sized by its box (a chat's composer
  `ComposerControlGroup.iconSize`, a point over `glyph`; elsewhere about a
  fifth over the point size its symbol had, since the ink stops short of the
  box), and its stroke grows with the box. In the panel every icon's box then
  goes through `AgentPaletteMetrics.iconSide` (15% larger, `iconScale`), the
  buttons round them keeping their size. A small round mark is solid:
  stroked, it reads as a ring round a pinhole. So is Stop's square, which
  stroked read as an empty frame on the Send disc. So are the stars of `sparkles`, which
  stroked only fill up; that icon is the maintainer's own drawing, curves and all, kept
  to the letter by the generator and passed over by the check. `NSImage` draws the files as
  template images, so they are black, not `currentColor`, and **it blurs an
  SVG mask**: a solid with marks cut out is one plain path. Refresh shows the system's spinner while a press is at work: an arrow turned by
  hand could stop at any angle. The ink fills the box to about 1 from each edge,
  and a stroke breaks to let a small solid detail stand in the gap (a dot, a check).
  Every round body is one circle, r 6.25, and a framed square sits inside it (11.5 a
  side), a solid one smaller still, so they weigh alike; no ink comes nearer the edge
  than 1, and a slant is 0°, 45° or 90°.
  Icons stand still: a movement as the pointer came to a button was tried and removed.
- **Glass is the system's**, in four kinds: the shell (`PaletteGlassHost`, bare
  clear glass under a black ramp), controls (regular
  glass), glass discs (`NSButton` with `.glass` bezel — `GlassCircleButton`),
  and the selected history tab. Help tags are not glass (*Help tags*). Density goes *over* the
  glass, never into its tint. The system's Tinted/Clear setting is respected.
  A glass host's corner must be set again whenever its size changes.
- **A word button is drawn here** (`GlassPillLabelButton` in the panel,
  `BolttyWordButtonStyle` in Settings, setup and the permissions window):
  32 high, corner 10, 14 of inset, rounded 13 medium; in a row of a Settings page 24
  high, 10 of inset, 12 (`settingsWordButtonsInRows`): at 32 the rows grew and their
  titles stood above the buttons. Quiet is a faint fill
  and a half-point hairline (`wordButtonHairline`): at 1 pt it read as a frame. The primary is white with black words
  (`.bolttyProminentButton()`): Let's Go, Allow All, the lit permission
  answer, and Install once an update is ready. On a light page it is near-black
  with white words, no hairline: white with a hairline stood weaker than the grey quiet
  ones beside it. Icon discs, Send, chips and rows stay glass or flat.
- The shell casts two shadows: a tight contact one and a pool behind the
  glass with the shell's shape cut out. Close and dense, not spread: at radius 50
  the pool read as a haze.
- **One corner for the shell's edge** (`PaletteCorner`): the glass host works it
  out (`PaletteGlassHost.renderedCorner`, radius and curve) and every layer on
  the edge takes it whole — ramp, rim shades, backdrop, content masks, listening
  words, voice glow, shadows. None works it out again from its own bounds. The
  curve is continuous at every size: the glass draws so even in a capsule, and
  circular layers over it left a dark sliver where the arc begins. **A change to
  the edge is read off the pixels** before it is called done: over white and grey,
  with the panel key (the glass lights its rim only then), clear and frosted, at
  the foot's middle, where the arc begins and at 45°, and in the frames of the
  drip. The moving shell is snapped to pixels (`drawSurface`): between them the
  ramp covers half of the rim and it flashes.
  A layer inside the edge is concentric (`inset(by:)`). Clipping is a layer's
  corner, never a `CGPath`: a path has no continuous curve, so `path(in:)` is
  only for what is blurred or stands inside the edge. **No two antialiased
  edges share a pixel**: what lies under the glass's edge runs
  `PaletteCorner.edgeOverlap` (2) under it. The pool's hole cut exactly at the
  edge left a light hairline round the foot where neither covered the desktop.
- The transcript dissolves under floating controls (a gradient mask, and in the
  history a private `variableBlur` filter); in a chat it is gone by the back
  disc's middle, as the list's rows are by its foot discs'; the scroll indicator bends round the
  shell's corners (`PaletteCornerScrollIndicator`).
- **Type**: five sizes in `AgentPaletteMetrics` — 18, 15 (`typeSecondary` and
  `typeChat`), 13, 11; the first screen's 20 is the exception (key hints
  take the typed size), and so are the notch badge's digit at 9 and a chat's folder
  and model chips at 14.5 (`folderChipFontSize`), and an answer's H1 at 21 and H3 at
  16 (Codex's proportions, *The transcript*). Whole points only, SF Pro Rounded everywhere,
  no `.kern` but the room round inline code. SF Pro Rounded has no italic (asked for one,
  it hands back the upright face), so an answer's emphasis leans the same face
  (`.obliqueness`, `answerObliqueness`).
- **Increase Contrast** (`MotionPreferences.increaseContrast`) raises the panel's own
  fills and inks (`PaletteInk.contrasted`, the composer's resting and disabled inks,
  the word buttons' fills and hairlines) and frosts the shell as Reduce Transparency does; the
  system's glass and label colours follow it themselves. With Differentiate Without
  Colour a nearly spent plan ring also wears a dot in its middle.
- **Colour**: `PaletteInk` — system label colours (dynamic) and fills written as
  values (they end up as `CGColor`). Pure white only for primary-action fills.
  **A colour with a hue is written in OKLCH** (`OKLCH(l, c, h)`, `Models/OKLCH.swift`),
  never as hex or RGB, and lands in Display P3, giving up chroma, never hue, past it.
  White, black, greys and the system's colours stay as they are. **Colours are mixed in
  Oklab**: a gradient of hues goes through `OklabGradient`, since Core Animation and
  Core Graphics mix stops in RGB and two far hues met in grey, and a shader mixes
  through `UI/Effects/OklabShading.h` (`srgbMix`, `oklabToSRGB`, `oklabCeiling`).
- **The accent is Boltty's, not the system's** (`BolttyBrand`, off the app icon;
  [BRAND.md](BRAND.md) says where it goes). `controlAccentColor` and
  `Color.accentColor` are not used: an `NSAccentColorName` counts only while the
  person's own accent is Multicolor. It is always a fill, under black words (white
  is 1.5:1): words in it were unreadable on white, and an ink dark enough to read
  was brown and was refused. A word button takes none of it: the primary is
  white. `.tint` goes on the switch (`BolttySwitchStyle`), never a page: on Settings' root it turned every
  button's and menu's words yellow on white. Focus rings and text selection stay
  the person's, but for a recalled request's (*The panel*).
- **No borders.** A surface is told by its fill or its glass, a chosen thing by
  a flat fill; nothing is finished with a stroke or a hairline round it. The
  glass's own edge is the system's. Left on purpose: table rules, a quote's bar, the
  rule between Boltty's icon and the agents' in Settings, a keycap's outline in Settings › Shortcuts,
  the work thread, the screen selection's edge, the Ask pointer's white edge
  (it stands on any screen), `RingedChoice`'s ring, a quiet word button's hairline, a help tag's,
  and the shell's light rim (`rimLight`), which is the glass's edge lit, not a frame.
- **Spacing**: numbers read off a mock go through `fromMock` / `fromHistoryMock`,
  snapped to the half-point grid. The shell's inset is 12, and nested corners are
  concentric (`outer = inner + inset`), in Settings too: a stage that fills its
  section stands an even `sectionGap` from every edge with the section's corner
  less that (`SettingsStageMetrics`; the section's 11 and the rows' insets, 10
  each way, read off the pixels on macOS 27, not by eye: a `Form` ignores
  `listRowInsets` across). The composer's content stands 16 from
  its rim, measured to the ink.
- **Motion**: `Motion.quick`, `.standard`, `emphasizedCurve`, `standardCurve`,
  `pressSpring`; springs as duration + bounce. The panel appears at once. A
  keystroke is answered, not animated. New clocks read `Motion.now` so
  `-boltty.slowMotion N` slows them.
- **Buttons**: every control has hover, press and disabled states;
  `PaletteIconButton`, glass discs, word buttons (`GlassPillLabelButton`,
  `BolttyWordButtonStyle`), or rows. Presses scale about the
  centre (`MotionPreferences.springScale`), by at most 4 pt of width
  (`controlPressedTravel`): 0.95 on a disc, about 0.98 on a wide pill, where 0.95 read
  as a jump. A menu button opens on press (`opensMenuOnPress`, the folder and model
  chips), as a Mac's pop-up does. A focus moved by a key changes its fill at once;
  only hover fades. A glyph the system swaps (Copy's check, Send ↔ Stop when a turn
  starts or ends) crossfades (`MotionPreferences.crossfade`); one a key swaps does not,
  and Copy's check grows from 0.85 (`springImage`, the glyph alone). Dragged off while
  pressed, a button grows back (`PaletteIconButtonCell`), so letting go is seen to do
  nothing. A control in a faded surface is not
  under the pointer (`isOutOfSight`). A wrapping label that is a control's face
  sets `isSelectable = false`.
- A shut card holds nothing required that has a size (unsatisfiable-constraint
  logs cost minutes against the debug dylib).
- Forbidden (the design linter fails): literal `layer.cornerRadius`,
  `NSVisualEffectView`, `CIGaussianBlur`, component colour constructors,
  `NSFont.systemFont(ofSize:)`. `scripts/lint-baseline.txt` holds old lines, not files,
  and `--update-baseline` only takes lines out.
- **Help tags** (a view that shows one keeps its `toolTip` from AppKit, as
  `PaletteIconButton` does, or the system's shows too) are drawn like a menu row inside the panel, above the control,
  450 ms delay, instant when moving between controls. A cold one fades in and grows
  from 0.97 (`MotionPreferences.popIn`), as the selection bar does from 0.96. They stand on a dark
  grey with a light hairline round it (`helpSurface`, OKLCH 0.145 with no chroma, neutral-950, and
  `helpEdge`, white at 16%; `PaletteHelpBackdrop`): solid black with no edge was too
  heavy. The system's glass with black density over it was there before. A tag names the action in a word or two, title case, with its key
  ("Attach ⇧⌘A"), never a sentence about it; a line under it only where something
  is lost or refused. More than one action is a row each, its keys on the right
  (`PaletteHelpRow`): Send over a running turn is Queue ↵, Send Now ⌘↵ (where the
  agent steers) and Stop ⌘.. An attachment card shows the panel's tag, not the
  system's.
- **A key is drawn one way** (`PaletteKeycapView`, `Keycap` in SwiftUI): a round
  cap of the system's glass, a Boltty icon for ⌘ ⌥ ⌃ ⇧ ↵ ⌫ ⇥ sized by its own ink to
  weigh as a letter's capitals (by the box, ⇧ stood taller than ⌥ and ↩ beside it;
  full-height icons stood larger than the O), at any size —
  help tags, the key hints capsule and the first run's keys alike.
- **Copy shows a check for 1.2 s** wherever it stands (`CopyConfirmation`); a
  pill that says it in words says "Copied" for as long.

## Keyboard shortcuts and the hotkey

- The launch chord is Carbon (`GlobalHotkeyService`), needs no permission, and
  registers first at launch. The tray prints the applied chord, not the stored
  one. `applyHotkey` keys idempotence on the last *attempt*, so a refused chord
  stays retryable. Never leave the app with no working hotkey.
- The recorder probes Carbon before storing (`probe`, throwaway id `0xFFFF`) and
  refuses in place, naming the chord. Carbon never says who holds a chord; never
  word a message that names the holder.
- `HotkeyValidation`: no bare key except F-keys and Escape (F-key codes are not
  contiguous); no ⌘ plus one bare key. `reservedBySystem` stays small.
- A default nobody chose gives way: if ⌥Space is taken and the person never
  chose a chord, the first free `HotkeySuggestions.fallbacks` entry is stored —
  unless another Boltty is running (it holds ⌥Space); then it is used for this
  run only.
- ⌥⌘ alone is an opt-in chord through the event tap (Input Monitoring), fired on
  release, spoiled by any key, click, third modifier or a hold over 1 s; while
  access is pending the previous chord stands in.
- Key names are Latin on every layout (`HotkeyBinding.keyLabel`).
- Menu chords route through `BolttyShortcutRouter` to the main menu first; every
  rebindable row must reach a live `NSMenuItem` (a DEBUG assertion checks).
  Shortcut ids are a storage format. `BuiltInKeyCatalog` lists every non-menu
  key; a key added to the panel is added there in the same change.
  The Edit menu carries Undo, Redo and Cut: without them ⌘Z and ⌘X did nothing in
  the prompt. The recorder refuses a chord another row holds and names it.
- Never use `Date.FormatStyle`: on a locale with a regional override
  (`en_US@rg=uazzzz`) it returns empty strings. Use `DateFormatter` built from
  templates.

## Languages

- Every word the person reads goes through the String Catalog
  (`Resources/Localizable.xcstrings`; usage descriptions in
  `InfoPlist.xcstrings`): `String(localized:)` in AppKit and wherever a
  `String` is passed on, a literal in SwiftUI's own `Text`, `Button`, `Toggle`,
  `Picker`, `.help`. English is the source. The language is chosen in Settings ›
  General › Language (`AppLanguage`): the app's own `AppleLanguages`, the
  value System Settings › Language & Region › Applications writes, so the two
  agree; Follow System removes it. Each language is named in itself. It applies
  from the next launch, so a change offers Relaunch Boltty
  (`UpdateInstaller.relaunch`, the new copy waiting for this one to quit).
- A sentence is one key with its values inside (`"\(name) is not ready."`),
  never glued from pieces: word order differs. A count is its own key with
  plural variants (`"\(count) replies"`); Ukrainian has four forms.
- What goes to an agent stays English and is never localized: prompts
  (`AskBolttyPrompt`, `AskBolttyConfiguration`), refusal messages the model
  reads (`readOnlyRefusal`, `denialMessage`, the gate's reasons), the
  `[Selected on screen…]` bracket. So do stored values (`ConversationEngine.untitled`),
  ids, `case` patterns and JSON keys. Key names on keycaps stay Latin.
- One English word in two senses is two keys: "Clear" glass and "Clear the
  filter" read differently in Ukrainian. The catalog holds English,
  Ukrainian, German, French, Spanish, Brazilian Portuguese, Japanese,
  Simplified Chinese and Korean (`uk de fr es pt-BR ja zh-Hans ko`), each
  with its own plural forms; a string added in English is translated into all
  of them in the same change. Russian is not offered.
- SF Pro Rounded has no CJK glyphs, nor does SF Pro: the system font's cascade
  draws them in Hiragino Sans (ja), PingFang SC (zh-Hans) or Apple SD Gothic
  Neo (ko), chosen by the app's language, inside SF Pro Rounded's line height
  (measured). Nothing in Boltty names a CJK font.
- A label in a control of fixed width is measured in every language: the
  shortcut capsule (`ShortcutRecorderMetrics`, 128) took "Record Shortcut" only
  as one short word in Ukrainian, German, French and Japanese.
- Tests read English: `-testLanguage en` in `test.sh` and CI, and `language`
  on the scheme's TestAction only (XcodeGen's `language` would set Run too, and
  the scheme is restored from git after `xcodegen generate` anyway).
- `scripts/sync-strings.sh` builds and merges the compiler's extraction into
  the catalog, as Xcode does on its builds; run it after changing strings.

## Releasing

- `scripts/release.sh` builds the **last commit** in a temporary worktree,
  universal, into `.release/DerivedData`, signs inside out, and writes
  `Boltty.dmg` and its `.sha256` to `apps/macos/.release/<version>/`. It refuses
  an uncommitted version bump, a version not above the latest release, and a
  commit whose CI run has not passed (`--without-ci` only when GitHub cannot say). It
  **publishes nothing**: it prints the `git tag` and `gh release create` for the
  maintainer to run. `--local` builds the working tree for this Mac and installs it
  into /Applications. Before a build only the old binary goes, not the bundle: with
  the bundle gone an incremental build leaves out `default.metallib` and the app has
  no faces, so `release.sh` refuses an app without it. So the product's folder keeps
  the date it was first made, and the system's icon cache, keyed on that date, kept
  the old icon in Finder, the Dock and banners: `release.sh` touches the bundle it
  copies, and `--local` registers the installed copy with LaunchServices again.
  **Run by an agent inside Boltty, `--local` does not quit Boltty** (`under_boltty`,
  by the process's ancestors): quitting stopped that agent's own turn and every other
  chat's, which then read as failures. The build waits in `.release/pending` and a
  detached waiter installs and opens it once the person quits Boltty.
- The DMG window is written onto the disk, not asked of Finder (Finder on macOS
  27 drops AppleScript-set icon size, order and background):
  `scripts/make-dmg-layout.py` writes `.DS_Store` into the writable image, using
  `ds_store` and `mac_alias` (pinned, in `.release/dmg-venv`, release-only). The
  background alias names the volume, so it is written on every build. The
  background is `Resources/DMG/background.png` and `@2x`, drawn by
  `scripts/render-dmg-background.swift` until a designed one replaces it.
- Signing: with `BOLTTY_SIGN_IDENTITY` (Developer ID) and
  `BOLTTY_NOTARY_PROFILE`, hardened runtime, notarized, stapled — written,
  never yet run. Otherwise the self-signed "Boltty Development" identity
  (`setup-local-signing.sh`), else ad hoc; not notarized, so the first open needs
  Open Anyway. A stable identity keeps microphone, Input Monitoring and
  Automation grants across versions. Debug builds sign with the same identity
  (`Config/Signing.local.xcconfig`) with hardened runtime off (library
  validation refuses the debug dylib). A grant pinned to an ad hoc build needs
  `tccutil reset … com.boltty.app`.
- **`install.sh`** (repository root, run as `curl … | sh`) is the way in
  without Open Anyway: Gatekeeper judges only what carries the quarantine
  mark, which a browser sets and curl does not. It takes the latest release's
  `Boltty.dmg`, checks it against `Boltty.dmg.sha256`, checks the app against
  a pinned requirement (the "Boltty Development" root, as `UpdateInstaller`
  does), and swaps it into `/Applications` (`~/Applications` if not
  writable). It refuses while that copy runs, and opens with `open`.
  `release.sh` runs it on every DMG it builds (`BOLTTY_DMG`,
  `BOLTTY_INSTALL_DIR`), so a new signing identity changes the pin in the
  same commit.
- Entitlements: `device.audio-input`, `automation.apple-events`, in every build.
- Fixed by the first release: repository `ruslan-enko/boltty`, bundle id
  `com.boltty.app`, asset name `Boltty.dmg`, tag `v<MARKETING_VERSION>`.
  `scripts/bump-version.sh X.Y.Z` sets the version and bumps the build number.
- `LICENSE` and `THIRD_PARTY_NOTICES.md` ship in every copy.
- The README's pictures (`.github/readme/`) are stills of the real panel and overlay
  over Boltty's own sunset, taken by `ReadmeShotsOnScreen`
  (`TEST_RUNNER_BOLTTY_README_SHOTS=<dir>`; it takes the screen for about 40 s, and
  shows the Standard backdrop on clear glass whatever this Mac chose). The PNGs go in
  as WebP: `cwebp -q 92 -m 6 -sharp_yuv -metadata icc`.
- **Updates** (`AppUpdater`): `GET api.github.com/repos/ruslan-enko/boltty/releases/latest`
  at launch and hourly when a day has passed, switchable in Settings. Settings › General
  shows it as one row (`UpdateStatusRow`): Boltty's icon with a badge (a green check once
  checked and current, the accent's arrow when one is out, a spinner while it checks or
  installs), the state in words, the version and when it was last checked, and the button. A newer
  version turns *Check for Updates…* into *Install Boltty X…*; nothing is
  installed until the person says *Install and Relaunch*. `UpdateInstaller`
  takes only this repository's `Boltty.dmg` and `Boltty.dmg.sha256` assets,
  checks the digest, mounts with `hdiutil`, copies with `ditto` beside the
  running bundle, and swaps it in only if it satisfies the **running copy's
  designated requirement** (same identity, so TCC grants carry over; an ad hoc
  copy can never update itself). It relaunches with `-boltty.updatedFrom <pid>`
  and the new copy waits in `main.swift` for the old one to quit (one writer).
  A release without both assets, or any failure, falls back to the release
  page; the running copy is left as it was. Copies before 0.2.3 only notify.
- **Open at login** (`LoginItem`): `SMAppService.mainApp`; the system's list is
  the only store.

## How to work

1. Read this file, and `.scratch/<feature>/` if work is in flight (gitignored).
2. TDD for pure logic.
3. **Run no tests while working.** Build to check it compiles,
   install with `release.sh --local`, and stop; the maintainer judges by eye. From a
   Boltty chat that install waits for the person to quit Boltty: say so.
   **To see a change to the panel, photograph it**: `apps/macos/scripts/scene.sh
   --list`, then `scene.sh <scene>…` writes `.scratch/scenes/<scene>.png` and `.txt`
   (what VoiceOver reads) of the real panel in that state, and shows them with the change,
   before and after (`-o` a folder each). A state with no scene gets one in
   `SceneShots.swift`.
   **Before any push, run `make check`** (the linters, and the suites
   that name what changed) and fix what is red in the same push. Left to CI, 13 of
   60 runs went red, nine of them a test still holding what a change had just
   changed on purpose (a Grok answer, ⇧Tab, a row's title, a colour's numbers),
   and three releases were built over it. A change of behaviour changes its test in
   the same commit; a timing test waits for its condition, never a fixed delay.
   `--all` when asked; UI tests only when named. `release.sh` refuses a commit
   whose CI has not passed. **A test holds behaviour and measured facts, never
   the look**: what a key does, what an adapter sends and reads, what the store
   keeps. No test of a frame, size, gap, corner, colour, glass, ramp or shader
   input: a number kept twice only breaks when the eye has already judged, and
   the look is judged on the contact sheets. A layout test found is deleted, with
   the `…ForTesting` hook only it used.
4. Commit when asked. "Push" means commit on `main` and push. Other sessions
   may be editing the same checkout: check before committing, and commit only
   your own files. A commit's author is the maintainer: never add a
   `Co-Authored-By:` line (GitHub lists each one as a contributor) or any
   other attribution to an agent, in a commit or a pull request.
5. A resource folder is a folder reference: in both `project.yml` and the
   pbxproj. `Resources/Sounds` is listed file by file on purpose (banners look
   sounds up at the bundle's top level).
6. UI tests name key positions, never characters
   (`UITestKeyboard.key(kVK_ANSI_C, fallback: "c")`); paste text instead of
   `typeText`.
7. Record a CLI rather than imagine it (`scripts/record-cli.py`, replayed by
   `Fixtures/replay-cli.py`). Strip personal data from recordings.
8. Test defaults are `isolatedDefaults(…)`, never `UserDefaults(suiteName:)`.
9. A failing XCTest looks like a hang; `sample` the test host.
10. The unit-test host launches nothing of the product
    (`AppDelegate.isHostingUnitTests`) and runs as `.accessory`. Live tests shut
    down any CLI they start. Its windows go to a Space nobody sees (`HiddenSpace`,
    the test bundle's `BolttyTestHost`): AppKit keeps their frames, order and
    visibility, and the person's screen stays theirs. A run with any `BOLTTY_`
    variable (sheets, shots, films, live agents) keeps them in sight. The panel
    takes the key without activating, so the host drops the keyboard's and the
    mouse's own events and ignores a key lost to another app (`PersonInput`):
    tests make their own, and the person's typing ran into a test's field.
11. **Write no comments.** 99% of comments in code are not needed, so the default
    is none. Forbidden: a comment on what the code already says, a doc comment by
    habit, a section heading, history of what was tried, the story of the bug a
    change fixes (that is the commit message), a fact already in this file. The
    other 1% is a reason that is not obvious and would be missed (a measured CLI
    quirk, a trap): one line, two at most, and it says why. In doubt, leave it out.
    Who decided and when belongs in git.
12. **Keep this file current in the same change** that makes it stale. Where this
    file and the code disagree and it's unclear which is right, ask.
13. Never publish anything outside the repo (issues, comments, releases) on the
    maintainer's behalf.

## Build environment

- One DerivedData: `apps/macos/.derivedData` (Xcode is pointed at it too).
- The root `Makefile` wraps the scripts (`make run`, `install`, `dmg`, `test`,
  `lint`). CI (`.github/workflows/ci.yml`) runs both linters and the unit tests
  (which build the app in Debug) on GitHub's `xcode-27` image; a Build job of its
  own was removed, since it waited for a runner of its own and was cancelled. Its
  jobs are skipped while the repository is private.
- `project.yml` is the source of truth; `xcodegen generate` (2.46) reproduces the
  checked-in Xcode 27 project except `LICENSE`'s `lastKnownFileType` (keep
  Xcode's line). It rewrites the shared scheme — restore it with `git checkout`.
  Xcode's recommended settings live in `project.yml`.
- No Swift packages.
- `scripts/run-isolated.sh` runs a build with a throwaway `HOME` and a re-stamped
  bundle id, reaping any OpenCode server it started (by `HOME`, never by name —
  the user's service is never touched). A staged copy killed outright leaves its server
  to launchd; the next run reaps those, told by the staged app's bundle id.

## Communication

The maintainer often writes in Ukrainian; answer in the language you're addressed in.
Code, identifiers and commits are in English. Product name **Boltty**; features
**Boltty AI** and **Ask Boltty**.

## Docs

| File | For |
|---|---|
| `README.md` | people who want to use Boltty |
| `CONTRIBUTING.md` | building, testing, sending changes |
| `ARCHITECTURE.md` | how the pieces fit |
| `CHANGELOG.md` | what changed per release |
| `AGENTS.md` | the rules and facts above |
| `BRAND.md` | the name, icon, colour, type and voice |
| `SECURITY.md` | reporting a vulnerability, what counts |
| `THIRD_PARTY_NOTICES.md` | licences of what ships |

Work in flight lives in `.scratch/<feature>/` (gitignored) and moves here, if
still true, when it lands. Do not create a `docs/` folder of specs.
