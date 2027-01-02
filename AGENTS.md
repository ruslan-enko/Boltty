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
  open the panel with its usual key, drag a region, speak; a small chat beside
  the region answers, and the agent can point, draw and walk through steps on
  the screen itself.

Settings and a small permissions window are the only windows. There is a menu
bar item and an island at the notch.

Five adapters, each behind `AgentClient`, each over the interface its CLI
really offers:

| Agent | How Boltty drives it |
|---|---|
| **OpenCode** | the user's `opencode serve --service` when running, else a managed `opencode serve`; HTTP for requests, SSE for events |
| **Claude Code** | one `claude --print` process per conversation, stream-json both ways, the SDK control channel for permissions |
| **Codex** | one `codex app-server`, JSON-RPC over stdio, threads and turns |
| **Grok** | one `grok --permission-mode default agent stdio`, ACP JSON-RPC over stdio, for each of its two accounts, xAI and Cursor (`GrokAccounts`) |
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
`usageStale`): read all at once, every turn of one ran Antigravity's 4 s `/usage`. An agent
switched off is not asked, and is as it is switched on.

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
| A spent plan, recognised from each CLI's own evidence | `Chat/Agent/RateLimitHit.swift` (Claude Code's `rate_limit_event`, Codex's `codexErrorInfo`, ACP's refusal code and `data`, Antigravity's record); an adapter hands it what it read and marks the failure, so routing, the card and hand-over see one `.rateLimited` |
| Line-protocol plumbing | `Chat/Agent/JSONLineProcess.swift`, `JSONRPCPeer.swift` (calls, deadlines, requests and `IdleReaper` for Codex and ACP), `OneShotCommand.swift`, `JSONObject.swift` |
| Adapters | `Chat/OpenCode/`, `Chat/ClaudeCode/` (live and record read one frame alike: `ClaudeCodeFrames`), `Chat/Codex/`, `Chat/Grok/`, `Chat/Antigravity/` |
| CLI records, transcript readers, usage stats | `Chat/Native/` |
| Agents' installers | `Services/AgentInstaller.swift`, `UI/Settings/AgentInstallButton.swift` |
| Panel ↔ conversations | `Chat/BolttyAIConversations.swift` (implemented by `ChatWorkspaceCoordinator`, no default no-ops; a seam with two adapters, the coordinator and the tests' fake, kept whole; what a chat can do now is one `ChatOffers`); a card and its typed `CardAnswer`: `Chat/PendingCards.swift` |
| Panel | `UI/AgentPalette*`, metrics in `UI/AgentPaletteMetrics.swift`; what the shell is, the chat beside a region (`RegionChat`, one value held by `RegionSession`, which the view only draws), what the field is for (`ComposerUse`) and what every key does in `UI/PaletteSurface.swift` (`PaletteSurface.steps(for:in:)`: the view turns a selector into a `PaletteKey` and carries out the `PaletteKeyStep`s, a rule of keys is added there); every chord in `Models/PanelChord.swift`; the composer's foot (Send and Stop, which chips stand, the placeholder and the key hints) is one value, `Models/ComposerFoot.swift`, applied in the view's one `syncFoot`; a dictation take's words in the field: `Models/DictationTake.swift` |
| Chat list: which rows, which page, which row is chosen | `Models/ChatPicker.swift` (`AgentHistory` and `BolttyAISessionList` beneath it); `UI/ChatListView.swift` holds the picker and draws it, its pages, rows and foot, reads what it lacks through `ChatListReads` and says what was done as one `ChatListEvent`; what a chat's turn has come to (its plan's share, time, files) `Models/ChatProgress.swift` (`ChatProgress`, `ChatRing`); the ring `UI/RingView.swift`, its five colours `Models/RingInk.swift` (the island's too), round a face with its badge `UI/ChatRingFaceView.swift` (`RingBadge`); a number at a row's end and what it counts `UI/RowFigureView.swift`, words that say a time `Models/LiveWords.swift` (`LiveWords`, `RowFigure`); a row of Up Next: what it says `Models/AutomationListRow.swift`, drawn `UI/HistoryAutomationRows.swift`; a row's box `UI/HistoryTickBox.swift`; a to-do being written `Models/ToDoDraft.swift`, `UI/HistoryToDoEditor.swift`, its menus `UI/ToDoMenu.swift`; the tabs `Models/HistoryPage.swift`, `UI/HistoryPageStripView.swift`; the limits at the foot `UI/HistoryLimitsCapsule.swift` |
| A card that says something happened | `UI/SignalCard.swift` (`SignalCardView`, its strip of ticks `SignalStrip`), its colours `Models/SignalInk.swift`; who wears it: `UI/BolttyAIFailureCard.swift`, and in `UI/BolttyAIPreviewCard.swift` the card that asks, the queued message and background work; the notice `UI/PaletteNoticeView.swift` |
| Where the keys stand | the round of places Tab makes: `UI/PaletteKeyPlaces.swift`; the lines the arrows walk: `Models/KeyWalk.swift`; what can be stood on (`KeyStop`, `KeyStopping`) and its mark: `UI/PaletteKeyWalk.swift` |
| Answering a card from the keys: the lit answer, chosen options, what Return does | `Models/CardAnswering.swift` (its `Step`; the card and the composer both ask it) |
| Open chat | what is drawn and offered: `UI/ChatTimeline.swift`; following the end: `UI/TranscriptFollow.swift`; a message: `UI/PaletteChatMessageView.swift`, and what the open chat asks for, one `ChatAction` (a message's `ChatMessageAction` among them) up to the controller's `perform`; a reply's words arriving: `UI/WordArrival.swift`; a turn's work: its words in `Models/ChatDeck.swift`, its lines `UI/PaletteWorkLine.swift`, `UI/PaletteActivityRowView.swift`, a step opened `UI/PaletteStepCard.swift`, an edit's lines `UI/PaletteDiffView.swift`; the chat's one face and the places it stands: `UI/ChatFace.swift` (`ChatFace`, `FaceSlot`); the files a turn changed: `Models/TurnChanges.swift`, `UI/PaletteChangeSummaryView.swift`, opened at the change by `Services/EditorLink.swift`; finding in it: `Models/ChatFind.swift`, `UI/ChatFindHighlights.swift` |
| What comes with the words | `UI/Prompt/PromptAttachmentStrip.swift`, `PromptAttachmentCard.swift`, `Models/PromptDraft.swift`, `Services/PasteboardIngest.swift` |
| Notch island | which chats and what state each is in: `Models/NotchStatus.swift`; a turn in numbers and all else it knows of a chat: `Models/NotchTurn.swift` (`NotchTurn`, `NotchFacts`, `NotchAction`), read and carried out by `Chat/NotchReader.swift`; what a ring says: `Models/NotchRing.swift`; when it stands, tucks, speaks or opens: `Models/NotchIsland.swift`; `UI/Notch/`: `NotchMascotController` (the window, the pointer, the words' time), `NotchGeometry` (every place, and what takes a press), `NotchIslandView`, `NotchCard` (what a card says and which answers it offers), `NotchCardLayout`, `NotchCardView`, `NotchRingView`, `NotchGaugeView`, `NotchArcs` (`NotchArc`, every arc, and `NotchSpring`), `NotchInk`, `NotchOutline` (its black: the card, the drop, the neck between), `NotchMotion` (its springs); `Services/FullScreenSpace.swift` |
| The menu bar's menu | what it says `Models/TrayMenu.swift`, its rows `UI/TrayMenuItems.swift`, the item `UI/StatusBarController.swift` |
| What is told to the person (banner, unread, read aloud, the words for a state) | `Models/Attention.swift` (`Attention`, `Attention.Notice`) |
| Mascot | `Chat/UI/ConversationAvatar.swift`, `MascotRenderer.swift`, `MascotShaders.metal`; `Models/MascotShape.swift`, `MascotPalette.swift`, `MascotLook.swift` |
| Screen selection | `Services/ScreenRegionCapture.swift`, `ScreenTextReader.swift`, `RegionReading.swift`, `Models/ScreenSelection.swift`, `Models/ScreenGate.swift`, `UI/ScreenSelectionOverlay.swift`; pointing with ⌘ held: what stands in the picture `Models/ScreenBlocks.swift`, what a click takes `Models/ScreenPointing.swift`, the arrow and its capsule `UI/ScreenPointer.swift`; the question's phase, typing and key hints: `Models/RegionQuestion.swift` (the view draws it and says what happened as one `RegionQuestion.Event`) |
| Boltty's icons | `UI/BolttyIcon.swift`, `Resources/Icons`, drawn by `scripts/render-icons.py` and judged by `scripts/check-icons.py` |
| Brand colours | `UI/Appearance/BolttyBrand.swift`, [BRAND.md](BRAND.md) |
| Shader effects | `UI/Effects/` |
| App icon | `Models/AppIconChoice.swift`, `Services/AppIconWearer.swift`, `Services/BundleIcon.swift`, `Resources/AppIcons` drawn by `scripts/render-app-icons.swift` |
| Theme (light, dark, the Mac's) | `Models/AppTheme.swift`, `UI/Appearance/AppThemeWearer.swift` (`CALayer.paint`), chosen in `UI/Settings/ChatBackdropPicker.swift` |
| Backdrops | `UI/Backdrop/`, `Models/ChatBackdrop.swift`, chosen under the panel's glass in `UI/Settings/ChatBackdropPicker.swift` (`AppearancePicker`) |
| First run | `UI/FirstRunShowController.swift`, `UI/Settings/SetupWindow.swift` |
| Permissions window | `Services/AccessPermissions.swift`, `UI/Settings/AccessPermissionsWindow.swift` |
| Who takes a new chat | `Models/AgentRouting.swift` (`AgentRouting`, `AgentHandOver`), `Chat/NewChatRouting.swift` (the order, who is spent, who takes the next; the panel, Settings, Ask Boltty and automations all ask it), `ChatOutbox` (`AgentHandOver.decide`) |
| Settings | `UI/Settings/`; its sidebar and search `UI/Settings/SettingsSidebar.swift`, `Models/SettingsSearch.swift`, what can be found `UI/Settings/SettingsSpots.swift`; what a setting changes, shown live: `UI/Settings/SettingsStage.swift`; an agent's model, effort and mode as one `AgentPreferences` (`AppSettings.preferences(for:)`, stored under the old per-key maps) |
| Ask Boltty | `AskBolttyController.swift`, `Chat/AskBoltty/` (the session; its steps and the answer read off the transcript in `AskBolttySteps.swift`), `UI/AskBolttyMarks.swift` (the pointer, drawings and step hints on the screen), `UI/AskBolttyDrawingLayer.swift`; the region, from the drag to its one ending (`end(_:)`), with its chat, its frozen screen (`Services/ScreenGrab.swift`), the draft it put aside and the question on its way, is `Chat/AskBoltty/RegionSession.swift`, which hands questions over through one seam, `RegionAsking` |
| Group chats | who is in one, its parts and tasks: `Models/GroupChat.swift`; who is named with `@` and for what: `Models/GroupMentions.swift`; which part runs when, a pure value: `Models/GroupRun.swift`; the agents' words, the `<task>` tags, what the chat shows of them: `Models/GroupProtocol.swift`; carried out by `Chat/GroupChats.swift`; a part as a step of the chat: `Models/GroupWork.swift`; the messages of all its chats as one stream `Models/GroupTalk.swift`; what the open chat and the list say of its members `Models/GroupRoom.swift`; the members under the title `UI/GroupCrowdView.swift`; a group in the list `UI/GroupListViews.swift` |
| One agent checking another's work | the request, the verdict and what the chat is told: `Models/WorkCheck.swift`; starting one, sending its findings back: `Chat/ChatWorkspaceCoordinator+Checks.swift`; its card: `UI/PaletteWorkCheckView.swift` |
| To-dos and automations | `Chat/Automations/` (`Automation`, `AutomationSchedule`, `AutomationStore`, `AutomationScheduler`, `AutomationWords`, the coordinator's `startAutomationRun`; adding, starting and ticking off in `ChatWorkspaceCoordinator+AutomationList.swift`), `UI/RepeatMenu.swift`, `UI/Settings/AutomationsSettings.swift` |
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

**Forks.** Fork from Here (an answer's right click) and Fork (a list row's)
make a new chat that goes on from the end of that turn: a fork of the CLI's session where
the agent declares `.forking` (Claude Code, Codex, OpenCode), or `.forkingAtEnd` and the
turn is the chat's last (Antigravity: `session/fork` copies a whole session), else its
messages carried as under *Fork In* (Grok). A native fork opens
at once with the messages it goes on from, copied in Boltty
(`ConversationEngine.fork`); its session is made from `Conversation.forkedFrom` by
its first message (`AgentSessionOptions.forkFrom`), so a fork never written to
leaves nothing in the CLI's history. A `.forkingAtEnd` fork is made at once: its copy is the
source's whole session, and made later it took in what the source said meanwhile.

**Fork In** and **Fork from Here In** go on in another agent: each ready,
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

**One agent checks another's work** (`check(_:with:)`): Check With on the last answer's right
click and in ⌘K, and a magnifier beside its Copy (the check's card has the same; an eye is Quick Look) where the turn changed files, each of the other
ready agents, the one with the most of its plan left first. It is a chat of its own,
**read-only** and in the same folder, named "Check: …", given the conversation
(`CarriedHistory.reference`), the turn's diffs (24 000 characters, the rest named) and what to
look for; the person sees "Check this work." over that one card. It ends its answer with
`<verdict problems="N"/>`, which is taken off wherever the chat is shown (`WorkCheckVerdict`);
with none, the card claims nothing ("Codex has checked this"). **The chat that was checked says
how it goes** in one card at its end (`WorkCheckReport`): checking, no problems, or how many,
with Open Check and **Ask Claude to Fix**, which sends the findings back as its next message and
tells it to verify each first. The card goes with the next question, since what was checked has
changed (`WorkCheck.questions`). A check raises no banner while its chat is open, does not count
as the agent that answered last, and is not handed over: its agent was chosen. One at a time in
a chat. Checking by itself after every turn is not there: it spends a second plan unasked.

**A group chat is one chat with several agents, and each can have a task of its own** (`GroupChats`). Groups have a
page of their own in the list (*The chat list*); **+** there, or New Group in ⌘K, opens an empty one at once, with
every ready agent that has plan left in it, and it is let go if nothing was written (`isUntouched`). **Add Agent** in any chat's menu and
in ⌘K makes a group of that chat (`ForkInMenu.members`), and so does naming another agent in it with `@`.
- **`@Name` gives that one agent what follows it** (`GroupMentions`): "@Claude fix the login @Antigravity draw a logo"
  is two tasks, done at the same time, each agent reading only its own. Words before the first name go to all named;
  names side by side share their words; words with no name go to everyone, and the lead divides them (below). A
  second task for a busy agent waits for its first ("Comes next"), ⌘Return steers it. A name chosen from the `@` list
  after a task starts a line of its own; it stands on a ground in the composer, and the hint says who is asked.
- **A task given so is a `GroupJob`**, sent straight to that member's chat, the lead's own for the lead: nobody
  divides it or sums it up. What the others were asked and answered since goes with it, so an agent can be asked
  about another's work.
- **It is one stream**: a question with the face of who it is for before its words, then that agent's answer under a
  line of its face, its name and "worked for 1m 12s", which opens to the steps. No running deck, no plan card, and no face
  in the header: they would speak for one of several.
- **The members stand under the title** (`GroupCrowdView`), each with a live face, its name, what it does now, and a
  badge where it asks (a lock for leave, a question mark for an answer, as on its card: `Member.ask`), is done or failed. At rest they
  stand close, and draw apart on a spring once one has something to say. A press puts its `@Name` in the composer; its right click gives it a task or stops it alone.
  **Until something is asked the group is a card** (`PaletteInk.card`), and who does not stand on it is not in: small, asleep, its name secondary. A press takes a face on or off it (two at least stay), the
  card and the faces going there on one spring (`GroupCrowdView.Stand`), and the first question takes the card away.

**Underneath, a group is its lead's chat with helpers nobody sees.** The first member leads. Asked with no name, it does the
job itself, or ends its answer with a `<task>` tag for each part, naming
who, which files and after what. Boltty hides the tags as it hides `<verdict>`, and gives each part to a
helper `Conversation` of that agent (`Conversation.groupID`, the lead's chat's id, on the lead too), in the same
folder. Parts run together unless they share an agent or a file (`GroupProtocol.meet`) or wait for one another; the
reports go back to the lead once all are over, and it answers or divides again, three rounds at most
(`GroupRun.mostRounds`). `GroupRun` only decides; `GroupChats` reads the chats' states on every change of the
store and carries it on, so a lost event stops nothing. What holds:
- `ConversationStore.orderedConversations` is what every list reads. It leaves helpers out and says a group works
  or waits while its helpers do (`asListed`), since the lead's own chat is idle meanwhile. Read
  `store.conversations` only to mean every chat there is, and a chat's state through `asListed`: ticked off by its
  lead's own state, a group at work was taken for done. Helpers go to the Trash with their group.
- One group, one voice: a helper that asks calls the person to the group (`GroupChats.speaker`), its end says
  nothing, and the run's end is told once (`onNews`), not read off the lead's state, but for a turn that ran before
  there was a group.
- A helper's permission is always the person's. Its **question goes to the lead first** (`relayQuestions`,
  `GroupProtocol.question`), one at a time, and rings nobody: the lead answers in `<answer>`, and `<ask-person/>`, a
  choice that is not among the offered ones, or no tag at all hands it to the person, once (`GroupRun.forPerson`).
- What the person writes to a helper (`tell`) stands in its report to the lead as `<person-said>`.
- **A part is a step of the chat** (`GroupWork.step`, a `SubagentRun` with its `agent`), put where its report came
  (`placed`): so it folds with the turn, opens to its report, and its files are in the turn's card, each with the face
  of who changed it (`TurnChanges.File.agent`). It holds what the CLI reported as edits: a file written by a shell
  command is not there, as in any chat.
- A live face over each part, in an outline that rose round the chosen one with its brief and last steps, stood at the
  chat's end while a group worked, and was removed: it showed one division of one request, where each agent has its own.
- A fork of a group is an ordinary chat that keeps `groupID`, so what was said still reads as it did.
  Undo Changes from Here… is not offered once a helper has worked: it would undo the lead's edits alone.
- An agent's words never answer a permission: a part, a report and a brief are marked as an agent's, and tags or
  a `[Boltty:` inside them are broken (`quoted`). A mode that asks nothing (`PermissionMode.asksNothing`) is not
  taken from Settings into a group: the last rung that asks is.
- Words sent to the group are dressed on their way out (`ChatOutbox.dress`), so Retry, the queue and a banner's
  reply all work; the chat shows them bare (`GroupProtocol.shown`). Queued ones wait until the lead's answer has
  been read (`ChatOutbox.holds`), or the tags in it would be lost.
- A part whose agent fails before doing anything goes to another member with plan left, and so does the lead's
  place; one that fails midway is told to the lead, and what waited for it is left out. After a quit nothing starts
  by itself: the chat says it was cut off, though its lead stood idle, and Retry goes on with the parts
  (`GroupChats.resume`).
- Measured, one run each (`.scratch/group-chats/PLAN.md`): slower than Claude Code alone on jobs of 1 to 5 minutes,
  24% faster on one of 40, with the same tests passing. A light lead matters: OpenCode divided in 18 s, Claude Code
  in 51.

**Undo Changes from Here…** (a question's right click, where the agent declares
`.fileUndo`: Claude Code, OpenCode) puts the agent's changes to files back as they
were before that question, after an alert that says what changes back
(`AgentClient.previewUndo` / `undo`, `FileUndo`). Claude Code's chat stays and a
line says so; OpenCode's question and all after it leave the chat
(`FileUndo.cutsHistory`) and its words come back to the composer. A question is
named to the CLI by its place among the chat's questions, since a live chat's
ids are not the record's. Not while a turn runs. Codex's `thread/revert` changes
no file, so Codex declares none.

**Who takes a new chat.** Nobody chosen with Tab, a new chat goes to the ready,
enabled agent with the most of its plan left (`AgentRouting.ranked`,
`boltty.agentRouting` = `automatic`, the default; `fixed` is always
`boltty.agentPreset`). Plans are in different units, so only the percentage used
and the time it comes back are compared, never summed: the most pressing live
window counts, at half if it is back within the hour. Within 15 points the agent
that answered last keeps the chats, then the person's own agent, so the choice
does not jump about; an agent that reports no percentage comes after those that
do, a spent one last (soonest back first). A request with pictures goes only
among agents that take them. The first screen wears the face of who would get
it, and Tab still fixes one agent for one chat.
**A first turn that fails before the agent says or does anything is handed
over** (`ChatOutbox.handOverIfDue`; whether and to whom `AgentHandOver.decide`, shared with Ask Boltty): the same words and files go
to the next agent in that order, each once, in the same chat — its dead session
is released, its transcript cleared, its name and sent files kept
(`ConversationEngine.handOver`, `ConversationStore.moveToProvider`). One line
under the panel says who and why ("Claude Code's limit is used up. Codex
answers", `AgentHandOver`, the preview's `handOverNote`). Only on the automatic
route: an agent chosen with Tab, or by `fixed`, fails as it did. A Stop is not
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
| Agent choice | Tab on the first screen walks ready, enabled agents (`AgentHistory.tabOrder`); `nil` is automatic routing: the agent with the most of its plan left (*Who takes a new chat*), or always one agent when Settings › Agents says so. Fixed once the conversation has a session. An agent the person chose that stops being ready is refused out loud, never swapped |
| Tab and ⇧Tab | Where an agent can be chosen (the first screen, the chat beside a region) Tab is the next agent and ⇧Tab goes round the controls: cards → folder → branch (in a repository) → microphone → text. The other way round was there and was changed. With one agent, in an open chat and in the list Tab goes round (*Everything from the keyboard*). Space presses the focused icon, which stands on a flat fill (`keyboardTargetFill`): a brighter ink alone was not seen |
| Working folder | New chats start in `$HOME`, or, opened over Finder, in its front window's folder (`FinderSelectionService.frontFolder`, with Settings › General's Finder switch). Boltty is a Siri replacement first, not a tool for one repository. Chosen with the folder chip; once the session exists, changed only where the agent declares `.folderMoving` (all but Grok), applied before the next send |
| Persistence | Conversations persist and are never replayed or re-executed. Kept forever unless Settings › Privacy › Keep chats says otherwise (`boltty.history.keepDays`: 7, 14, 30, 182, 365; absent is Forever): a chat untouched for longer goes to the Trash, at launch, every 6 h and on a change (which asks first when it moves any); one working, waiting, pinned or open in the panel stays, and so does a to-do's not yet ticked off (`ConversationStore.standing`). Only chats touched in the last 3 days,
or working, waiting or chosen, are read at launch (`ConversationStore.warmAge`); the
rest are read from disk when asked for and let go when the panel hides
(`letColdTranscriptsGo`). A transcript keeps only what is shown: 4 000 characters of
reasoning, a tool's output to 40 lines and 16 000 characters (a command's last, `showsItsEnd`, `hiddenBefore`;
another's first), the rest counted, and no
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
  `CGEventTap` (`Services/ModifierHotkeyMonitor.swift`: the opt-in ⌥⌘ chord,
  and `ScreenEventTap`, which freezes the screen around an Ask Boltty region).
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
  deadlines, and fails every call when its lines end or the process exits. The asks a CLI
  waits on are an `AskLedger` (Codex, ACP, Claude Code's live session): it lists them for a
  re-read and expires them when the process goes; each adapter keeps its own turns.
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

macOS counts every CLI Boltty starts, and all it runs, as Boltty (its responsible
process: a plain `Process`), so they use Boltty's privacy grants — Screen Recording,
the microphone, Finder automation, folders — without a prompt of their own. A
terminal does the same with its grants, and so do Codex's and Claude's apps, T3 Code
and the editors. Kept on purpose: disclaiming the children
(`responsibility_spawnattrs_setdisclaim`) would have macOS ask "node" or "claude" for
each folder, again after every CLI update. README and SECURITY.md say so.

## Adapter facts

What each CLI really does, measured against the installed CLI (most produced a wrong
implementation first; versions say what was measured), lives beside its adapter and
comes in with the adapter's files: `Chat/ClaudeCode/AGENTS.md`, `Chat/Codex/AGENTS.md`,
`Chat/Grok/AGENTS.md` (with the ACP plumbing Antigravity shares), `Chat/Antigravity/AGENTS.md`,
`Chat/OpenCode/AGENTS.md`. Read the adapter's before changing what Boltty sends to that
CLI or reads from it, the engine included. A fact measured goes there, in the same change.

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
- **The composer's glass shows as much as the shell covers it** while the shell drips in or
  out (`revealComposerGlass`): it ignores its layers' opacity and masks, so the drip's fade
  left it whole at its place before the shell had reached it.
- **Sizes:** first screen 540 × 92 capsule; once the draft wraps or holds a
  card it widens to 680 (until emptied) and grows up to five lines, with the
  cards' band over them; list five rows; chat 584 × 680 default. They reserve their space; short content does
  not shrink them.
- **Return while a turn runs queues** (one slot, shown, cancellable; sent at the
  turn's end, its words fly up from that slot, `queuedWordsSnapshot`); a second
  Return adds to it, a blank line between, never in its place. Pictures wait with
  it, and Edit puts its cards back in the composer, not their paths.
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
  `PaletteInk.faintFill` with round corners, under the words and a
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
- **A composer button has its own key**, shown as keycaps on its help tag:
  ⌘D the microphone, ⌘O the folder, ⇧⌘A attach, ⇧⌘M the model (`ComposerChord`, through
  the field's `performKeyEquivalent`). A hidden or disabled button's key does
  nothing. ⇧⌘A and a press on + go straight to the file picker. A list of what could be
  added (Add to Message: files, an area, `@`, Finder's selection) opened from + was there and
  was removed: one more step before the picker the press was for.
- **Everything from the keyboard** (`PaletteKeyPlaces`): nothing in the panel needs the
  mouse. Tab goes from the words to each card over them, the notice's button, the open
  chat, each control of the foot, and back; in a chat ⇧Tab goes the other way once the keys have
  left the words (in them it is the mode's). On the first screen and in the chat beside a region
  Tab is the agent's and ⇧Tab goes round (`PaletteSurface.tabIsTheAgents`). The field keeps the focus all
  along, its caret put away, so a letter typed anywhere goes on with the words, and Escape
  goes back to them. Space presses what is lit; so does Return, but for a card or the foot
  over typed words, which it sends.
  In the chat Tab stops once, at the last line in sight, and the arrows walk it
  (`KeyWalk`): what stands side by side is one line, ↑ ↓ go line by line to its lead (a
  question's Copy, a card's first answer), ← → along it, and an answer taller than the view
  is scrolled through 120 at a time (`keyWalkReach`), so nothing said is jumped over; ↓ past
  the end leaves. In the list it goes to the chosen row's own buttons, then the foot's.
  **A control says for itself how it is stood on** (`KeyStopping.keyStops`: its place, its
  words for VoiceOver, what a press does, its menu for ⌘K); an `NSButton` needs nothing. A new
  control with no button of its own is made `KeyStopping` in the same change. The mark is a
  flat fill a little larger than the control (`PaletteKeyMark`), on an icon button its own.
  Page Up and Page Down scroll the open chat, Home, End, ⌘↑ and ⌘↓ take its ends while the
  field is empty.
- **⌘K lists what can be done here** (`ActionPalette`, `PaletteAction`, `MenuActions`),
  as Raycast's ⌘K does: the `@` list's glass and rows, with a search line at its foot,
  in sections: first what the keys stand on (its right click), then This Answer or This
  Question (the one stood on, else the last answer), This Chat (the chat's menu, or the chosen row's in the list), Composer
  (Files…, Model…, Folder…, Branch…, Dictate, Ask About the Screen…,
  Find in Chat), and
  Boltty AI (New Chat, New Group, New To-Do, Settings…), each with its keys. A row that opens more (Model…,
  Repeat, Fork In) opens a page of its own with its own search; Escape or
  Backspace on an empty search goes back a page. The rows are made from the same
  `NSMenu`s the right click and the chips open, so the two never disagree. A chat's own
  keys: ⌥⌘R Rename, ⇧⌘P Pin, ⌥⌘U Mark as Unread, ⌥⇧⌘C Copy Chat, ⇧⌘C Copy the last answer (`ChatChord`).
  A list that opens under a resting pointer (this one, `@`, `/`) is not pointed at until the
  pointer moves (`stillPointer`): it took the choice from the first row.
- **A chat's composer foot is two groups.** Left, what shapes the request:
  + (attach), the folder, the model.
  Right, what is read and pressed: the usage ring, the microphone, Send. Send
  is a white disc with Return in black (the composer's one pure-white fill;
  the glass's fill while there is nothing to send, and while a card waits on an
  empty composer, where Return presses the card's lit answer: two white fills
  were two defaults; a stop square while
  it stops). The foot's controls rest in `footInk` (white at 72%): at the 50% the
  transcript's Copy keeps, what is pressed was the dimmest thing in the panel. Their menus open upward in a chat
  (`showFootMenu`), as the `@` and ⌘K lists stand over the composer, and downward on the first screen, which hangs
  from the top. The ring is thin, from twelve o'clock
  clockwise, track (white 22%, 13% of the ring's width) and fill each one
  unbroken stroke (a faint track left the fill alone as an open arc, a spinner; cut into arcs, a track of dashes, or a nearly full fill of them, read as a spinner); it shows
  what is left, as every limit in Boltty does, in a limit's colours (*A limit's colour is how much is left*). An agent
  that reports no plan (OpenCode's free models) has the chat's context drawn
  there instead (`shownPercent`), in the group's inks and a limit's colours once little is left: an empty ring read as broken. The first screen keeps ring, folder and microphone together on the
  right; the folder's slot moves between the two stacks
  (`placeDirectorySlot`).
- **The model chip says what the chat runs on, in words** ("Opus  High", the effort and mode dimmer, two spaces before each; a
  CLI that lists only ids gets them read as a name, `ModelSelection.readable`:
  `claude-opus-4-6-thinking` is "Claude Opus 4.6 Thinking"), in the
  group's inks; a long name gives way at its end, never the effort after it,
  and the padding in its pill holds. It gives way only where the composer runs out of
  room: capped at 260, a name beside "Approve for Me" was cut in the widest chat. Its menu (`ModelMenu`) is **a row
  for each choice, with what is chosen at its end**, and the row's list opens at the side: Model (under their
  providers when there are several), Effort, each on a meter of as many arcs as there are efforts
  (`EffortMeter`), and Mode, the agent's modes, Plan among them, with its CLI's words
  for each and an icon (lock, pencil, bolt for the CLI's own judge, brain for Plan); the
  mode that asks nothing (`PermissionMode.asksNothing`) wears a warning in Waiting's
  orange. All of them in one list were there, 25 rows with OpenCode's: half stood under the screen's foot, what was
  chosen with them. The Model list is always the
  menu's own, however long: the chosen model's provider with its models first, then a row for each other provider, which
  opens at the side; ⌘K › Model… lists every provider's under headings and is searched by name. Past 14 models the row
  was Model… and opened the ⌘K list over the menu: refused. **A model wears its maker's mark** (`ModelMaker`, told by the
  words of its id, `Resources/ModelIcons`, one colour), whoever serves it; where the maker is not known, its provider's
  mark, else `brain`. The marks are other companies' (*THIRD_PARTY_NOTICES.md*): they say whose model it is and stand
  nowhere else. A failure's Choose Model opens the list of models at once.
  A mode other than the first is a word on the chip ("Opus  High  Plan"), as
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
  read as a second answer, so neither Tab's next agent nor ⌘Return or ⌘. is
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
- **`@` brings a file, and in a group an agent** (its members lead the list under In This Group, *A group chat*)
  (`ComposerSuggestionPicker`, `ComposerToken`, `FileMention`, `FileMentionSearch`),
  the same for every agent, since no CLI offers a search all five share: an `@`
  at the start of a word (never inside one, `me@site.com`) opens a list as wide as
  the composer, standing over it in a chat, else as wide as the shell under it (the
  first screen, whose line is at its top), on the panel's frosted glass: up to 30, eight
  rows seen and the rest scrolled, Chats and Files under headings, a chat with its
  agent's face. What follows the `@` filters it; ↑ ↓ choose, Return
  or Tab adds the file as a card and the `@word` goes, Escape lets that `@` be.
  The chat's folder is walked (hidden files, `skippedNames` and the plain lines
  of its `.gitignore` left out; 40 000 entries or 2 s); where a file is gives way
  at whole folders from the front ("…/Screenshots", `SuggestionPlace`), or not at all; home, the default, and
  any folder holding it are Spotlight's, Library and dot-folders left out. A
  bare `@` lists the newest (each row wearing its kind, `BolttyIcon.file`: photo, film, code, folder,
  doc): modified there, or used in the last 14 days, files before folders (a typed search puts a folder `FileMention.folderPenalty` lower, so a file named so comes first). A file or folder chosen for 0.9 s is previewed over its row (`MentionPreview`, on the list's own glass, 220 wide and only as tall as what it shows: a picture, PDF or video whole, at its own shape up to 120 high, its reveal in the same frame (at 0.4 s it flashed up as the arrows passed, and the reveal's centred crop gave way to a crop from the top), four lines of a text file or a folder's names, else the file's icon beside its name), its name and kind, size and pixels under it; on a help tag's grey with a fixed well it stood too large; it follows the choice at once after that, and stands inside the list at its trailing edge, level with the row (`place`): over the row it covered the answer above the list. Chats have none. Not in
  the list's search, while listening, or over a region. From two letters it also
  lists up to three of Boltty's chats whose name holds them, first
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
- **One background everywhere** (`bolttyAIPrompt`, `bolttyAIPromptRamp`): the first screen,
  the orb, the list, the chat, the `@`, `/` and ⌘K lists and setup stand on the system's regular
  glass, the one it calls Tinted, under one ramp: on dark alpha 0.96, 0.9 at 0.4, 0.78 at 0.7, 0.52 at the foot (at 0.88 there the glass was not felt and Glass read as Solid), the foot
  showing what is behind. **On light it is open over its whole height, most at the
  foot**, 0.82, 0.64 at 0.4, 0.42 at 0.7, 0.2 at the foot, the ground white: the least white that keeps secondary words at
  4.5:1 with a dark window behind (measured; it goes grey there, as any glass does).
  At 0.88 to 0.74 the glass was still taken for Solid; with none at the foot it was too clear. Open at the foot
  alone (1 to 0.5) a warm desktop gathered there. Dark opened to 0.34 at the foot before, and the desktop through the glass turned the lower half grey: refused. Only the Solid, Sky and Space backdrops put another under the chat and the
  list (`bolttyAISolidRamp`, 1 to 0.97 on dark, blending as the shell changes; on light a step greyer, L 0.955, as under Reduce Transparency, or white cards are not seen on it). It is
  in `OKLCH(0.17, 0.01, 75)`, with a drop of honey in it (*Colour*), on the light theme #FAFAFA, white with no honey (`PaletteGlassVerticalOverlay.ground`, the rim's shade too): `OKLCH(0.96, 0.014, 83)` there read as yellow and was refused; #0D0D0D stood on dark, plain grey as any app's, and before them #161616, #060606 and pure black. Regular glass blurs what is behind it past reading; on clear glass, which
  was there and was refused, a white page's words stood among the chat's own at 0.5. A choice of
  Clear or Frosted (`boltty.panel.clearGlass`) was removed; its key is inert. The glass lights its own rim, strongest
  along the foot and thinning up the corners; through the ramp's thin end that
  crescent read as a second, tighter corner inside the shell's, so the ramp is
  denser over the rim, at the foot and fading up the corners (`rimShade`). Shaded
  all the way round, with the glass half a point inside the ramp, the edge was a
  black line: the glass runs to the shell's very edge. On light the system's glass draws a dark hairline
  of its own along that edge, so there it stands 1 in (`glassInset`), under a point of the opaque ground all the
  way round (`rimCover`). Over the shade lies a light
  rim of Boltty's own, as Siri's panel has (`rimLight`: white at 0.18 and 0.065, on light 0.9 and 0.4, half a
  point and a point): full at the top and the foot, fading over about a corner's
  radius to nothing down the sides, the same whether the panel is key or not. Only
  where the rim is shaded. It is worn by the shell
  in every state
  — first screen, listening, list and chat — never by the composer, and only
  once the state has settled (`applySurfaceStyle` defers changes *to* a wash to
  the end of the turn).
- Opened over Finder with an empty first screen, the panel attaches the files
  selected there (`FinderSelectionService`, Finder Automation). Settings ›
  General › Finder switches it (`boltty.finderSelection.enabled`, on). Whether Boltty may ask Finder is read off the
  main thread and given 1.5 s (`authorization`): while macOS's own question is open the read waits for the person, and on
  the main thread it held all of Boltty, 30 s at a time where nobody answered.
- Refreshing rows never orders the window forward or steals first responder.
- Hiding gives the Mac back to the app before it, unless another has come
  forward meanwhile (a link's browser, Finder), which stays (`handBack`).
- **Clicking outside** (a click, not a drag) hides; the panel takes every press
  on the screen, so a click outside does not reach the window below. While a
  region chat is up, the screen lock takes that over (*Selecting the screen*).

### The transcript

- The question is a bubble of a button's grey (`previewUserBubbleFill`) with primary words, round and with no tail
  (`MessageBubbleView`: a continuous corner of 12, 18 at the sides, 42 high on one line; a
  capsule of one line was there; a Messages tail was tried and removed; a white bubble with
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
  that holds a match is open while the find stands (`ChatTimeline.turns(mentioning:)`); it folds
  again as the find ends, but for the turn of the match last stood on.
  Work rows and outputs are not searched.
  The open chat's header names it, centred at the top between the back disc and its mirror
  (`headerTitle`, 15 medium: at 13 it read as a caption over the answer's 15), the agent's face
  beside it (`headerFace`); the name is a button (`HeaderMenuButton`, no chevron),
  lit by a pill under the pointer, opening the chat's menu (the list row's, without Open). Rename there edits the name in place,
  Return keeps it, Escape puts it back, and a click elsewhere keeps it (`beginRenaming`). A name the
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
  ("Ask OpenCode"; "Describe a task or ask" only with no agent). Until an `@` or `/` list
  has been chosen from three times (`boltty.composer.listsUsed`), both add "@ for files,
  / for skills", as Raycast's placeholder teaches its lists.
- **Selecting never takes the keyboard from the composer.** A press in an
  answer gives focus back as it ends, the words staying selected
  (`returnFocusAfterReadingPress`), and ⌘C copies them while the composer has
  nothing selected. A selectable label loses its selection with the focus, so
  it keeps the focus until a key goes to the composer
  (`routeKeyFromReadingText`).
- **Words selected in an answer get a bar over them** (`PaletteSelectionBar`, on
  the help tags' grey, its two words quiet word buttons, `syncSelectionBar`): **Side Chat** forks the chat
  from that answer with the words as a quote card in the new chat's composer
  (`sideChat(_:after:quoting:)`; an agent without `.forking` carries the messages
  to a new chat of its own), **Quote** adds them to this composer as a quote card,
  and the microphone does that and starts dictating. Before them stands **Ask about
  this…**, a field of the bar's own, as Raycast's comment on a selection: Return puts the
  words as a quote card and the question in the composer and sends them (into a composer
  that already holds a draft, they are added and not sent); Escape takes the bar away.
  A `>` written into the words
  read as markup left half done. It follows its words as the
  transcript moves under them. A press elsewhere, a scroll or a key typed takes the
  bar away, and Escape takes only the bar; the selection stays for ⌘C.
- **The work is lines, and only what is opened is a card** (`PaletteWorkLine`,
  `PaletteActivityGroupView`, `PaletteActivityRowView`, `PaletteStepCard`), as Codex's app shows
  it. A run of work between two pieces of prose is one line, 28 high: the kind of its first call
  as an icon, what was done in all of it ("Edited 2 files, ran 2 commands",
  `AgentActivityGroup.summary`: each file counted once, thoughts left out) and a chevron after
  the words. Opened, its steps stand under it, a line each, in from a thin thread that falls from
  the icon (`workThreadFill`). A run of one call has no line over it: it is that step
  (`hasHead`). A step says what was done to what (`ChatDeck.words`: "Created a.py", "Edited
  b.py", "Read c.md", "Searched …", "Visited …", "Ran npm test") and, right after the words, never
  at the far edge, its one fact: "+14 −3" (both numbers, a nought too: "+14 −0"), "9s", "Exit 2" in the removed red. Its chevron
  stands faint at rest, so a line says it opens before the pointer comes, and is brighter under it; one with nothing more to show has none and takes
  no press. A web search is a search, not a visit (`AgentActivityGroup.kind`: what was looked for
  is no address), a read or a search made by a command line is that line (`runsInShell`), and a
  call over several files is a step for each (`AgentActivity.perFile`).
  **An opened step is a card as a code block is**: the cards' fill, corner 10, a head of 36
  with a label in 13 (the file and its counts, "Shell", a page's host) and two icon buttons, **Ask
  About This Step** (the step as a quote card in the composer) and **Copy**; what it shows is on
  the wells' darker fill to the card's edges. A file is `PaletteDiffView` (*An edit shows what it
  changed*); a command is `$ <line>`, its output in secondary ink in a code block's mono (13 on
  19.5), and how it ended at the foot ("✓ Success", "✕ Exit 2"). The line keeps to "Created
  file" while its card names the file. Steps stand folded, whatever they hold: nothing opens
  itself but **a picture the step read, viewed or got** (`picture(of:)`: a read, a visit or
  another tool, never an edit, whose file is a picture on disk), up to 240 high at its own shape;
  a press opens it over the panel. `expandedActivities` holds the rows pressed, not the rows
  open (`isOpen(_:in:)`). Output is cut at 12 lines: a command's to its last,
  under "… 10 earlier lines", since a result and an error come at the end, anything else's to its
  first, ended by "… 10 more lines". Nothing opens the rest: Show All Output, which read it again from the CLI's record
  (`AgentClient.fullOutput`), was there and was removed. Heights are arithmetic and snap; the
  card fades in (0.12 s) and the chevron turns, still under Reduce Motion.
  Every step a card of its own, standing open with its head inside it and no chevron, and before
  the answer a panel of rows with a rule between them and two word buttons under each, were there
  and were removed: a turn's work outweighed its answer, and a step said its words three times,
  on its row, in its card and on a help tag. A line's help tag shows only words it cut.
  **A chat has two faces of type**: the answer's (15) for every word, the work's lines and
  thoughts included, and a code block's mono (13) for code and output, with 13 for a card's label;
  14 and 12 beside them read as a third and fourth. Every icon in the transcript is 16. Messages with
  no words of their own join the next (`PaletteTranscript.joined`), so every agent's turn draws
  alike. A tool id with no description of its own is read as words (`run_command` → "Run
  command"), and a bare id of a known kind as that kind ("execute" → "Ran 1
  command", `saysOnlyItsName`); Antigravity's calls fall back to their command
  and file, OpenCode's `shell` to its command line (its record keeps no title). **What a call
  is, is the adapter's to say** (`AgentActivity.kind`, from each CLI's own tool
  names); a name is guessed at only where none was said, by whole words
  (`AgentActivityGroup.words(in:)`: "thread" is not "read"). Output is cleaned of terminal
  escapes (`TerminalText`). A subagent is one step, its own steps in its card, its doing as the
  running line's words.
- **A running turn is one line of its work** (`PaletteDeckView`, the same
  `PaletteActivityGroupView` a finished run wears, its head live): the chat's face, thinking
  (it came down from the header; in the chat beside a region an arc turns there, `DeckSpinnerView`, still under Reduce Motion), what it does now ("Running a command",
  a thought's heading, else "Thinking"; `ChatTimeline.liveWords`) and its time, then a
  chevron. A press, or ⌃O (`PanelChord.showWork`), opens the steps so far on its thread,
  as a finished run's; opened, the line says "Working" and its time, since the last step under it
  says what (a note stays). What the agent thinks is not shown under
  the line: it is a step among the others. What the CLI says about the turn itself, a retry,
  a server that did not start, a status, is an `AgentNote` (`AgentEvent.note`,
  `ConversationEngine.notes`): said as the line's words ("Retrying: …"), never stored in the
  transcript. Stop is the composer's. A Deck of cards was there and was removed: edges of
  past steps over a Now card with the thought's prose, its output and Stop and Skip this step,
  each on a frost; their icons and words stood crooked over one another, the frost lagged, and
  it said more than the person read. A permission or a question waiting stands under the line
  on its card. When the line goes at a turn's end the transcript glides on the follow spring's
  time (`glideScroll`).
- **An open chat has one face, and it stands where the news is** (`ChatFace`, `BolttyAIPreviewCard.placeFace`): on the card that
  asks, with its sign as a badge (`SignalMark.face`), else before the running line, else in the header beside the
  name. It flies from one place to the next on a critically damped spring (0.42, over in 0.54 s), sideways first on the way
  down and last on the way up, so it crosses no words, and the badge comes once it has landed; under Reduce Motion, or
  when either place is out of sight, it is simply there. An arc turning before the running line and a lock of 28 on the
  card, with the face always in the header, were there: three marks for one agent. None in the chat beside a region,
  whose face is on its corner. While a card asks, the running line reads as a finished run, or is not there with no steps.
- **The open chat's header** is the back disc and the chat's name,
  centred at the top (a press on the name opens the chat's menu), with the face before it at rest. A line under the name with the
  agent's eyes, its name and the state ("Codex CLI · Finished") was there and was removed: the face
  says whose chat it is, and the deck says what it does.
- Work the agent left running after its turn (Claude Code's background commands and
  agents, Codex's background terminals, OpenCode's background jobs; `AgentEvent.backgroundWork`,
  `ConversationEngine.backgroundWork`) is a card
  each at the chat's end while no turn runs (`PaletteBackgroundWorkView`, `SignalCardView`): its sign (terminal or
  the agent's face, `solid-agent`) and what it is in blue and, where the agent declares `.backgroundStop`, its own
  Stop, which stops that one alone. One card with a block for each, a green dot before it, a strip of 13-point rows, and one caption with
  Stop All were each there and were removed. Not stored: it goes with the process.
- **A finished turn folds to its answer** (`PaletteTurnWork`, `PaletteTurnWorkView`,
  `PaletteTranscript.items`): "Worked for 9m 43s" and a chevron, plain secondary words with no
  fill and no count of steps, stand between the question and the answer; then the last words said
  (`PaletteTurnWork.answer(of:)`, with every file the turn made for the person), the files it
  edited and Copy. What was said on the way folds with the work. A press opens the turn as it
  happened: its prose whole, and each run of work between as one line. The answer stays the view it
  was, so it does not blink, and the rest fades in together over it (`syncSegments` keeps the parts
  that end a message as it keeps those that begin it). A turn of one run opens
  with that run's steps in sight (`ChatTimeline.onlyRun`). A turn that ends while the reader is
  scrolled up stays open until they are back at the end (`foldHeldTurnsAtTheEnd`), so the words
  being read are not taken away. Under the answer,
  Copy then 36 to the next question (`previewTurnGapAfterCopy`); the question stands 48 over what
  answers it (`previewQuestionAnswerSpacing`), the row under the bubble its trailing ink on the
  bubble's edge. A chevron is centred on the words' capitals, not the line box. Nothing new is
  stored. Keeping every word said on the way in view, with the steps in a list over it, was there
  and was removed: the answer stood last under a page of "Now I'll check…". Forking stays on a
  message, after it.
- **What the agent thinks is a row of its work** (`AgentActivityGroup.thought(id:text:)`,
  `reasoning`), as Codex's app shows it: titled by the reasoning's bold heading (Codex's
  summaries) or its first line, opened to the rest under its line in the answer's prose (15 on 24), with no card. A
  run of thinking with no tool is a line of its own. While it thinks
  and no tool has run since, the running turn's line says that title.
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
  they stand, in ink (`PaletteChatMessageView.arrive`), a burst spread over at most
  0.06 s, each word in 0.12 s on an ease-out; none under Reduce Motion. A light of the
  agent's colours running to ink was there and was removed: it was slow and loud. It
  always ends by a timer too (`WordArrival.endByTimer`), and a render
  clears from the first word it ever lit: a display link that stopped with the panel or a
  word dropped from the list left words in the light for good. **While a turn runs the chat stands at its end at once**
  (`TranscriptFollow.contentChanged` answers `.jump`): eased after on a spring, every new
  line was added under the view and then risen to, and what stood under the words fell
  and rose with each line. The turn's last change eases (`followLatest`, 0.32 s); a
  scroll of the person's own lets go of the end (any wheel event upward, `TranscriptScrollView`: a slow trackpad moves under a point an event, and each streamed word pulled it back), and only the end itself or a move down into the last 40 takes it back, and the Latest pill's trip is the same
  spring at 0.4 s (`glideToLatest`). A row is sized as it takes new words
  (`PaletteChatMessageView.fit`), not only in its layout. The fade is
  the layout manager's temporary colour (`WordArrival`): the text is set once
  per change, not once a frame. The listening words still wear the agent's light
  (`MascotPalette.arrivalLight`): a face of one hue (Paprika, Blueberry, Grape) has it fanned
  80° round that hue, since lifted as it was it read as no light at all.
  A bare link to a GitHub pull request, issue or commit reads as "boltty#5" or
  "boltty@1a2b3c4" (`GitHubLink`), still the link.
  A single newline in an answer is a line, as in Messages: plain markdown read
  it as a space and one-item-a-line answers ran together
  (`PaletteAnswerText.keepingLineBreaks`). Inline code wears the prose's face, not
  mono, on a chip of white at 10% (`answerInlineCodeFill`): mono stood out of the sentence.
  It keeps a closing mark (". , ) »")
  a point off its well and an opening one before it, a space or a letter further
  (`roomAroundInlineCode`): at a fixed 8 it read "ends in (2) .". A list's items stand
  8 apart, paragraphs 20, so a wrapped item ends where it is seen to. A table's words are the answer's (15), and a table and a code
  block stand a paragraph's gap from what follows. A code block names its fence's
  language (13) over the code beside its Copy (`CodeBlock`, `answerCodeBlockHeaderHeight`),
  wraps at words, and is coloured quietly by a small scanner of Boltty's own
  (`CodeHighlighting`: comments, strings, numbers, keywords, calls, capitalised names, a
  diff's lines) only for languages it knows; no package. Output (a fence with no language,
  a command's well) colours what a person scans for
  (`outputSpans`): a line of errors or failures in the removed red, warnings in Waiting's
  orange, PASS or ok in the added green, a file with its line at a line's head in tertiary
  (a path with no space, holding a `/` or an extension: "Screenshot 2026-10-24" is a date);
  "0 errors" is not an error.
- **An edit shows what it changed** (`AgentActivity.diff`, `FileDiff`, `PaletteDiffView`): "+3 −1"
  after its line's words, in green and red written in OKLCH, and opened, the lines to the card's
  edges: a bar of the line's colour at the leading edge, its number in that colour, a tint of it
  (`stepDiffTint`) under the code, which is coloured as a code block's; ⋯ between hunks. The first
  12 lines, then "Show 30 More Lines" (200 kept). The numbers are the file's own
  (`FileDiff.hunks`), from what the CLI gives (Claude Code, Codex, OpenCode, Grok, Antigravity's
  record), never looked for in the file, which may have changed since; where it gives only old and
  new text there are none, and the gutter holds + and −, as it does under Differentiate Without
  Color. It is built from the call's input where the CLI gives old and new text (Claude Code
  `Edit`/`Write`/`MultiEdit`, Grok `search_replace`/`write`, OpenCode `write` and an `edit` not yet done,
  Antigravity's calls) and read as given where it gives a diff (Codex `fileChange`
  `changes[].diff`, a rollout's `apply_patch`, ACP `diff` content). A failed edit shows
  its error instead. A call that edits several files keeps each one's diff as well
  (`AgentActivity.fileDiffs`: Codex's `changes`, a patch's `*** Update File:` sections,
  ACP's `diff` items).
- **A finished turn that changed files ends in one card of them**, as Codex's app
  does (`TurnChanges`, `PaletteChangeSummaryView`, under the turn's last message, folded
  or not, above Copy), on the cards' fill. Its head (68) is a tile with ±, "Edited 5 files" over
  "+188 −6", and at the far end **Undo** (bare, its arrow after the word) and **View Changes**,
  which opens every file's lines and then says Hide Changes. A row per file stands on the wells'
  darker fill, edge to edge: its folder (from the chat's) in secondary ink before its name, its
  own "+41 −8" at the end, no icon; a faint chevron stands after the name. A row opens
  to that file's lines from every edit of the turn (`PaletteDiffView`), each file's on a critically
  damped spring of its own (`PaletteDiffOpening`, `GlassGrowth`): the lines are uncovered from under
  their row and push the rows below, and closed, the rows draw up over them, always on whole pixels: between them each strip uncovered
  left a hairline across the lines' bar. With the rows put at
  their places at once and the card growing after them, opening read as a cut. Its
  right click is the file's menu; ⌘-click opens the file in its editor at the first line the turn
  added, where that editor takes a line in a URL (Cursor, VS Code, VSCodium, Windsurf, Zed:
  `EditorLink`), else in its app. Past four files, three show and the card's foot says "Show 2 More
  Files". Undo stands only on the latest turn, where the agent declares `.fileUndo`, and is Undo
  Changes from Here… from that turn's question. A card per edited file, with its size
  and an empty thumbnail, was there and was removed: it said nothing of the change and
  stood taller than the answer.
- **An agent's to-do list is a checklist** (`AgentPlan`, one per turn by `AgentPlan.fold`
  where the transcript is drawn): Codex `update_plan`, Grok `todo_write`, OpenCode
  `todowrite`, ACP `plan` updates, Claude Code's `TodoWrite` (`ClaudeCodeFrames.toolUse`)
  and any call whose input is `todos`. Claude Code's `TaskCreate` and `TaskUpdate` name one
  task a call and are not read as a plan. **While a turn with one runs it hangs under the
  running line** (`PaletteDeckPlanView`, `DeckPlan`, `ChatTimeline.livePlan`): "Next in Codex's
  plan", the steps not yet started, three and "+N more", an open circle each and no
  numbers, so it never reads as the person's own list. Every change to it is one plain
  message to the agent, shown at once and given way to by the agent's next plan: × drops a
  step ("Skip the step 'x'.", struck through with "You dropped this step" for a beat), a drag
  moves one ("Do 'x' before 'y'."), and words sent while a step is chosen (a press on it; the
  composer says "Add a note to this step…") are a note on it ("For the step 'x': …"), shown
  under it with a bar of the accent and "Codex has it" where the agent steers, else "Sends
  when this step starts" (queued, `ChatAction.steer`). With none chosen, words sent while a
  turn runs steer as before ("Steer the next step…").
- Only what a turn **made for the person** gets a file row (`PaletteFileRowView`, with
  its actions in reach; `ConversationMessage.fileCards`), all of a turn's in one card of the
  answer's width under its words, as the files changed are (`fileCard`, `previewFileListInset`:
  the card's corner 30, a row's hover 20, its thumbnail 10, concentric); kept when the turn's
  work folds (`PaletteTurnWork.words(of:)`). A PDF shows its first page whole, as a sheet. A card
  of 300 per file, each on its own fill, was there and was removed: half the chat's width stood
  empty beside them. What is made: a picture, a video, a PDF, a document that is not text, an
  attachment. A text file it wrote or edited is a change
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
  only preview could not be got at. Over it the name, size and "2 of 5" stand as a
  caption on a dark capsule of their own (`captionPill`: bare, they lay among the chat's words); Copy and Share… stand beside the pills for a picture. ← and → walk the
  pictures that stand beside the one pressed (the chat's, or the composer's cards),
  crossfading. A picture zooms by pinch, ⌘= and ⌘−, ⌘0 back; a double-click goes to its
  own pixels at the point and back; zoomed, a drag or a scroll moves it and the caption
  and pills fade. ⌘C copies it. A press outside the picture, Escape, Space or Return puts
  it back. It is a window of its own over the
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
  stood squeezed. While a picture is open its place in the chat stands empty (the source's alpha),
  so it is seen to rise out of it and to land back in it. The pills under it stand on the caption's opaque ground
  (`lightboxActionFill`): see-through, at 4% and at 16%, the chat was read through them. They light and wear the
  hand though the lightbox's window is not key (`PaletteIconButton.tracksInAnyWindow`). A file pressed outside the panel still goes to Quick Look's panel.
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
  (Whole Screen, `BolttyIcon.expand`, in ⌘K too; `region` is an area or a window) shows the picture the agent was sent.
- A tool cut off with its turn (OpenCode's `error.type` `aborted`) is
  `AgentActivity.State.interrupted`: no warning and none of "Tool execution
  interrupted", since the turn's "Stopped" says it.
- **A card that says something happened** (`SignalCardView`, `SignalInk`) stands on the card every surface has (`PaletteInk.card`, *Colour*), laid out as a Live
  Activity is: a permission, a question, a plan, a failure, a used-up limit, the queued message, background work and Active's
  waiting card; the island's cards wear the same colours on its black. No gradient, no light, no shadow. **Its words are in the panel's own ink**, the title 15
  medium, the second line secondary, and one flat hue says what kind of thing it is, in the sign before them (`BolttyIcon.solid…`, 28), the badge on a face and the ticks. Where it waits on the person the button to press
  is that hue too, Boltty's yellow under black words (`SignalInk.press`), the brightest thing in the chat; elsewhere the main button is the panel's own primary (`PaletteInk.action`),
  and the others are grey, all capsules of 34. Black on orange was there, on the button and the badges, and was refused: orange is not Boltty's colour. Greys of its own (L 0.27, on light 0.945), with the title and the button in the hue, were
  there: opaque on tinted glass, the light one read as beige and the dark one as olive. Black cards were refused on both themes. Yellow waits on the person or on time, red broke, blue works or goes on by itself, white is
  only a hint. One line where the words and the buttons fit beside each other (64 high, corner 30); else the buttons
  stand across the foot, the main one last; one button never does. An answer's buttons always stand across the foot
  (`Content.answersAtFoot`). **What answers nothing stands apart in the corner**, a bare icon with no fill (`extras`: ⋯, a plan's Copy), after the buttons on
  one line, else at the title's: filled as an answer is, ⋯ came first on one card and last on another. A limit whose reset is known has a strip of ticks in place of the sign (`SignalStrip`): what is left of the wait in the hue, what
  has gone in grey, the ends blurring away a step more each, and the time left beside the buttons at 32 light. Radial light in the state's colour over near-black, a whole card in the
  hue on light, a ring round every sign and a sign in a disc were each there and were refused: the light read as mud, and a ring that measured nothing as nothing.
- **Any other card in a chat is a card on the glass** (`transcriptCard*`, `transcriptBlock*`): an opened step, the files changed. One fill (`transcriptCardFill`, as a code block's),
  the bubble's corner of 12, and the wells' darker fill to its edges inside. A code block on the glass is a block of the card's fill. Never a card in a card.
- A failure belongs to the turn that produced it; once the agent speaks again
  it draws no card. A failure is never a bubble. Its title says what happened and the line under it only what to do
  (`AgentFailureReport.Words`); "Your chat is saved" under every one was there and was removed. A used-up plan has a title of its own, and so
  have a free model's spent allowance (`saysFreeLimitIsUsed`) and a model that has gone (`saysModelIsGone`), whose card
  offers Choose Model, its Retry sends the request again, and the chip wears the
  failure's accent. A turn that failed before any reply keeps its words on an empty
  agent message. A turn cut off by Boltty quitting says so (a hint,
  no CLI words), and its Retry sends "Continue where you left off.". A re-read keeps a
  failure the CLI's record does not hold; the CLI's words are the latest turn's alone. A
  cause the evidence names plainly (signed out, servers busy, no
  network, the CLI stopped) is said in the title (`AgentFailureReport.words`, its title and the line under it; `reason`, by
  whole words and whole status codes); anything else is "This turn didn't finish", and the CLI's
  own words stand under it, or behind Show Details in the card's ⋯ where the title says it all (`opensDetails`); on a limit's card, over its strip. A used-up plan offers no Retry until its reset (it would
  fail again, `retryReturns`). Any failure offers **Ask <agent>** where another is ready
  with plan left (`nextAgent`), beside Retry but for a used-up plan: the chat switches to
  that agent as Continue In does, its unanswered request sent at once. The card's ⋯ lists every other
  agent there is (`otherAgents`), so the person picks where the chat goes on, and Copy Details.
  On an empty composer ← and → walk its buttons and Return presses the lit one
  (`failureTakesReturn`), but not for the first half second (`pressGuard`): a Return meant for the
  words that failed was a Retry nobody chose. A card that waits for its time has none lit.
  A used-up plan with a known reset offers **Continue at 14:30** (`AgentFailureReport.resumesAt`):
  pressed, the chat goes on by itself then (`Conversation.resumesAt`, stored, so a relaunch keeps
  it; `ChatWorkspaceCoordinator.watchResumes`, a timer that checks the clock each minute, so a
  sleep does not skew it), with "Continue where you left off." to a live session, else its
  request again, as t3code does; the card says so and offers Don't Continue. Any message sent,
  or a switch of agent, lets it go. Not in Ask Boltty.
  A signed-out agent offers **Copy Command** (its `signInCommand`, "Copied" for 1.2 s) in
  Retry's place, since signing in is the person's, in a terminal.
  Retry takes the card away as it is pressed; it comes back if no turn starts within 3 s.
  **Words that never reached the agent go back into the composer** (`takeUnsentDraft`,
  `takeBackUnsentWords`), as the cards they were, before anything typed since, and once no other
  agent takes them; never in Ask Boltty. Retry stays, and takes them out of the composer only
  while it holds nothing else.
- **An error's mark says how bad it is** (`PaletteNoticeView.Look`, `AgentFailureReport.Kind`),
  in the cards' hues: something broke is red with an exclamation mark (a turn, a capture, a tool); something waits on the person or on time is
  yellow with what it waits for (a person to sign in, a lock to allow, an hourglass for a limit, the folder,
  power for an agent not ready); a hint is white (an
  arrow up to the question above). One colour for all of them read as one alarm.
- **Errors are said in the panel, never in an `NSAlert`**: an alert activates Boltty,
  which the panel never does, and the panel hides under it. A failure of a turn is its
  card; anything else is the notice over the composer (`PaletteNoticeView`, a capsule of 42 on the help tags' opaque ground, since it lies over the chat's words, Boltty's face before its words with the sign as its badge, sad, worried or curious as the news is, as the line that says who took over a chat is), one sentence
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
- **A chat opens on its last page** (`BolttyAIPreviewCard.earlierItems`): 14 items back to a
  question, the rest built a page at a time as the reader nears the top, whole for ⌘F. Built
  whole, 391 messages held the main thread 2.7 s in Debug and the shell's morph never played.
  Nor does the shell's spring count time the main thread was held (`PaletteSurfaceMotion.step`):
  0.2 s spent building was most of its 0.3, and the chat stood open at once.
- **The card stands in the panel at its width before it measures a chat**
  (`enterAddressing`). Measured with no width, the words wrapped narrow and the
  first long chat since launch opened on the blank under its end. A new width
  wraps the words in a pass after the card's own, so the place at the end is
  worked out again once it has (`scheduleReflowSettle`).

### The permission card

- Asked the way a Mac asks: the sentence as title ("Run this command?"), what
  it is about verbatim under it (command in mono, long
  commands cut at four lines with "Show N More Lines") and the folder it runs in as the second line, the answers as
  buttons across the foot, the default last, as a Mac's dialog has them. The reach of "Always Allow" is its
  help tag, one sentence ("Always Allow applies to ls in this chat.",
  each adapter's reach written to follow "applies"); "Always Allow: …" read as a label.
- **Return confirms the first answer**, as the CLIs do. Do not change this
  without a new reason. On an empty composer ← and → walk the lit answer
  across the buttons in the order they stand (`moveApprovalFocus`), and Return
  presses the lit one; with words typed the arrows stay with the words.
  The lit one is Boltty's yellow under black words (`GlassPillLabelButton.signal`, `isPrimary`). The quiet answers keep the same inset, so nothing
  moves as the light does. Titles are title case, as
  a Mac's buttons are ("Allow Once").
- **Words typed on a permission card refuse it and go to the agent**
  (`.permissionMessage` where the protocol carries them; otherwise refuse,
  stop, and queue the words). A refusal this press did not deliver stops and
  queues nothing and keeps the words.
- Questions: digits answer on an empty composer (not on a permission); a
  question that takes typed answers says so in the field ("Or type your own answer"); only a choice of several has a line of its own, naming its keys (`AgentQuestion.hint`). Each option ends in the
  key that picks it, the lit one in ↵ on a cap of the cards' yellow; one that may be chosen with others ends in its check. A row of keycaps with a word each at the foot, and a sentence of arrows and dots, were there and were removed. Return with nothing chosen says so under the
  card with the system alert, and a second press shakes that line and alerts again
  (`refuse`, `shakeNotice`: even swings that die away over 0.4 s, as a Mac's password
  field shakes); the line goes with its question, with a choice made or a
  key typed.
- A re-read closes every open card its snapshot leaves out, so each adapter lists the
  asks its CLI still waits on (`AskLedger` in ACP, Codex and Claude Code's live session,
  the server in OpenCode). Left out, a connection anywhere (OpenCode's stream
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
- A card that asks or waits fades in as it arrives (0.2 s); an answer takes it away at once,
  and one the agent takes away fades out of a picture of itself (`leaveFading`, 0.12 s).

### The chat list

- **Four pages: Active · Up Next · Chats · Groups**, a to-do list the agents work through (`HistoryPage`, held by `ChatPicker.page`), in one
  glass capsule centred over the list, the limits' twin (`HistoryPageStripView`, `HistoryPageTab`): 36 high,
  each page a circle of 30, and a lens of brighter glass that opens to the chosen page's name. **A tab
  says what its page has to say** (`HistoryPagesReading`): Active wears a disc in the most urgent
  chat's colour with the count of what waits and what is unread, not what works (`NowFeed`), 20 wide in the tab's 30, so the glass stands evenly round it: at the tab's full height it stuck out of the capsule;
  Up Next a ring round its clock, how long until the next run; with nothing to say each is its
  icon. On a change the lens slides, one name closes as the other opens and the capsule draws round
  them on one spring; under Reduce Motion it jumps. Three names in a strip, a badge beside the first,
  were there before, and so were pages named Now and Automations with Chats between them. ←/→ on an empty field walk the pages. The list opens on
  **Active** when a chat waits for the person or finished unread, else on Chats
  (`HistoryPage.opening`), and never changes page by itself while open; typing searches Chats
  from any page.
- **Groups** (`ChatPicker.groups`, `HistoryGroupRowView`): every group reads alike, its name over what one of its agents does
  now, with the time ("Antigravity: Drawing the second picture 1:10"), or what was last said, and at its end all of its
  members' faces side by side, whole, each with its own badge, so no count stands there ("1 of 3" said it twice). Every row
  is 60 and has a ground only where it is chosen: a card under one at work read as a second choice. Pinned ones stand first. A group is not on
  Chats; Active has it while it is live, and a search finds it from anywhere, there with a cluster of its faces. The page is there only with two listed
  agents or a group already (`HistoryPage.offered`), and with none it says what a group is over New Group. Faces spread along
  the foot of a card of 146, one with nothing to do sunk behind its edge, were there and were refused: too large, and it read as cut off.
- **The colour is the state, the face is who** (`RingTone`, `RingInk`), on the island, on every page
  and in the tabs alike: blue works, yellow needs the person (it asks, or its turn stopped at a spent
  limit), green is done (and lines added), red failed, and a neutral ink is a plain measure: a countdown,
  a context, a turn cut off. That yellow is the accent itself (`BolttyBrand.accentOnLight`, `accentOnDark`): what calls the person is Boltty's own colour. Rings in each
  agent's own colour, with blue, violet and yellow for kinds of work, were there: nobody could tell what a
  colour meant. Each tone is written twice, for dark and for light, and is one flat colour, with no gradient along the arc or across it; **what is not done is the same hue at 24%**, on the island a dark shade of it, never grey; a plain
  measure's and Waiting's is the see-through grey of the composer's ring (`PaletteInk.track`). An opaque pale blue was lost on blue glass, and a grey of its own on
  a lit row.
- **The face says the same news as its ring** (`ChatRing.mood`): thinking at work, worried while it asks, glad when done and
  unread, sad when it failed, asleep while a spent limit runs out, and its own calm look at rest. The list, the tabs' limits
  (a spent agent sleeps), the island and Settings (an agent switched off or not here sleeps) all wear it. A row's face is a still per
  mood (`MascotSnapshotCache`), and one mood turns into the next through a live face
  (`ChatRingFaceView.syncLiveFace`), which is let go once it stands still. Each face calm whatever had happened was there: only the
  small badge told one row from another.
- **A limit's colour is how much is left** (`LimitRing`, `RingInk.left`), the same wherever a plan's limit
  is drawn (the list's foot, the composer, Settings, the island): green from half, through yellow at 35% and
  an orange of its own at 20% to red at none (with green from 80% and yellow at half, what lay between them was olive), as a battery's but with no step between, mixed in OKLCH by hue, so green to
  yellow never greys. What is used is the see-through track, never a shade of the colour: orange's own dark shade was mud
  brown on glass, and white arcs were grey there. A spent limit is a whole red ring, and in the list its face is
  faint; a bar in Settings is then empty.
- **A ring stands only where something is measured** (`ChatRing.drawn`, `RingView`): a plan's steps
  done, the time left to a run or a reset. Anywhere else there is no ring: the face takes its room and wears a disc of the state's colour
  at its lower right (`RingBadge`) with a solid sign on it: a
  lock or a question mark for what asks, a check, an exclamation mark, an hourglass (`ChatRing.badge`). **The sign is only for what wants the person**: work and a
  countdown have none, since the ring, the thinking face and the words say them; a sign of what the agent does now (a pencil, a terminal) was there and was removed. A whole ring round a chat that had no plan was there and was refused: nobody could
  tell what it measured. Large (56, on Active and Up Next) the ring is open at the lower right,
  280°, with the badge of 23 in the gap, and closed where there is none (`RingView.Look.closes`).
  A badge on a bare face is placed by `RingBadge.frame(on:side:)` everywhere, its middle on the diagonal and as far along it; the
  room round its sign is in whole points (`signSide`): at 3.5 AppKit rounded it, and the sign stood a pixel off the middle. Small (36, on Chats and folders) it is closed, from twelve o'clock, and has the badge (17) only where
  there is no ring. A to-do paused by three failures is three red arcs. A state turns into the next: the arc runs on from where it stood
  on a spring, colours cross in Oklab, the badge's icon changes; under Reduce Motion it
  fades. Beads for work with no plan were there and were refused, on light above all: small marks that
  said nothing. No light runs round a ring: moving light on an edge was refused as cheap.
- **At a row's end stands what matters now, as a number over what it counts** (`RowFigure`, `RowFigureView`): 15
  medium, a title's size, over 13 in secondary ink: "3 of 5" over "0:43", "22m"
  over "Hourly", "+96" in green over "4 files". It is in primary ink, never the ring's colour. At 28 it was
  refused as too large. Words that say a time go on by themselves, each second or each 20 s
  (`LiveWords.beat`), and only while one is in sight. One figure a row, and none where the line already says it
  (`NowFeed.saysWhy`): no "Asks" beside the question, no "Failed" beside why, no count of how long it has waited.
- **Active with nothing on it is the agents asleep** (`HistoryRestPage`), leaning on one another over "Nothing needs you right now", with
  no full stop and nothing to press. A face under the pointer wakes and dozes off 1.2 s after it leaves.
- **Active** (`NowFeed.rows`): what asks, what failed, what works, what is done and unread or not yet ticked off, newest first
  in each, with no headings: the rings say it. Rows of 78: the title over the step, and at the end the
  chat's one number (`ChatRing.figure`). A failed chat
  has Retry there. A waiting chat is a card
  (`HistoryNowCardView`, on the chat card's ground): a permission shows its command, at most three lines,
  with Deny and Allow Once (⌘↩ on the first card, on its help tag); the choice a page opens with is not shown on it (`ChatPicker.isFirstChoice`), since it stands out as it is. A longer
  command shows Review instead,
  since nobody allows what they cannot read whole. A question is answered from the card only
  when its few options say everything (no explanation, no own words, one choice); else Answer…. A card whose one button only
  opens the chat (Answer…, Review Plan) is a row's height, 78, the button beside the words (`openingTitle`): across the foot it left half the card empty. A press on the card opens its chat. Answers go the chat card's way (`PendingCards.answer`).
- **Chats**: the rows as below, every listed agent's, with nothing over them: typing searches. A
  search line always in view and a filter of the agents' faces under it were there and were
  removed. They stand under Pinned, then under the folder each works in (`AgentHistory.sections`,
  headed by the folder icon and `ChatFolder.label`: home is "Home", none is "No Folder"), the folder
  with the most chats first. A folder's heading is a row of its own, as Codex's app lists projects: a row's
  height, the folder icon in the faces' column and the name at the titles' size on their line,
  so headings and chats read as one list (`historyHeaderHeight(for:followsRows:)`, a row's height
  and 8 over it after chats). A faint chevron stands on the capitals' middle after the name. Under the pointer it wears a row's hover fill and shows + (New Chat Here: the first screen in that folder) and the sort icon,
  a system menu (Sort Folders By: Most Chats, Name, Latest Activity; Sort Chats By: Latest
  Activity, Name; `AgentHistory.FolderOrder`, `ChatOrder`, stored as `boltty.history.folderOrder`
  and `boltty.history.chatOrder`). Its right click is its menu: New Chat Here, Collapse or Expand,
  Collapse All, Expand All, Show in Finder, Copy Path. A ⋯ for that menu was there
  and was removed. A folded folder has its count (13, tertiary, on the name's baseline) and wears the ring and word of its most urgent
  chat (`AgentHistory.Section.lead`), its icon inside. A heading is a stop of the keys as a chat is
  (`ChatPicker.stops`, `selectedFolder`): ↑ ↓ choose it, the pointer chooses it, Return folds or
  opens it, and it lights as a chosen row does; its hover is read again on every scroll
  (`syncHover`), as a row's is, so it goes with the pointer. A press anywhere on it folds the
  folder to its heading or opens it, ⌥-press folds or opens them all (`ChatPicker.toggleFolder`,
  `setAllFolders`; kept while Boltty runs). A small semibold heading with the chevron in the margin
  before it, and before that folding to the newest three with "+5", were there and were removed. Headings of days, and a tag naming the folder at each row's end, were there and were
  removed: the heading says it once. A chat that has something to say wears its ring and one word at
  the row's end ("3 of 7", "Asks", "Failed", "Stopped", "49m", "Done"), and before it, in secondary ink, what it
  does, asks or why it failed (`AgentFailureReport.brief`); read, a chat has none: most rows are quiet, and
  rings on all of them would say nothing.
- **A to-do is an `Automation`** whose schedule may be none (`Automation.repeats`): it repeats, runs once at a day and
  time (`AutomationSchedule.once`), or waits for Start. It stands on one page at a time: on Active from its run's start until it is
  ticked off (`AutomationRun.stands`, `Automation.standing`), read or not, else on Up Next.
- **Up Next** (`AutomationListRow`) is Active's twin: the agent's face in its ring, the name over
  **what its last run said** (its answer's start, why it failed, or why it was skipped), or "Once"; the number and a box.
  A to-do with a time counts down: a neutral ring of what is left of its schedule's period
  (`AutomationSchedule.last(before:)`) and the time to its next run over its schedule, the sync sign before one that
  comes round again (`RowFigure.repeats`). One with no time has a Start button, a paused one Resume and no box, and Space does nothing on it.
  A one-time to-do whose time came while it could not start says what it waits for ("Waits for the limit to reset", its ring the time to it;
  `AutomationWords.waiting`) with Start where no time is known. One whose folder is gone has Choose Folder… (`Press.chooseFolder`), and a
  folder chosen, there or in Edit…, lets it go on (`move(toDo:to:)`). What a run came to is kept
  with the run (`AutomationRun.said`, `failed`, `why`; `recordAutomationOutcome`, from Attention's notice), since
  its chat may be gone. The soonest stands first, then what waits for Start, then paused, with no ring and its face alone faint when the person
  paused it (its words fainter too, the schedule could not be read); the order holds while the list is open. With no agent of its own a to-do wears the face of who would get it. A press opens its latest chat
  (`AutomationListRow.latestChat`), or, never run, its line to change it; the row takes the press itself
  (`HistoryPressRow`; left to the list, the press never came back). Its right click (`ToDoMenu`): Open, Start, Edit…,
  Pause or Resume, Delete ⌘⌫, with Undo Delete as a chat has.
- **A box ticks a row off** (`HistoryTickBox`), on Active and Up Next, by a press or **Space**: green with a check, a line drawn through
  the name (`HistoryStrike`), and the row holds its place until the list closes, so the same press takes it back
  (`ChatPicker.tick`; `letTickedGo` as the panel hides). On Active a one-time to-do is then gone, its chat kept on Chats; a repeating one says
  "Back tomorrow at 9:00" and is on Up Next again; a chat that is no to-do is read, as opening it reads it. Ticked at work it goes on
  and ends in silence, but a failure is news (`ChatWorkspaceCoordinator.settle`). On Up Next a one-time to-do is done with, and a repeating one
  lets its next run go by, one more with each tick (`Automation.tickedThrough`, stored as `skips`). Unticked, a chat that was unread is unread again (`readByTick`). A chat that asks has no box: it is answered. A switch of Boltty's own on each row was there and
  gave way to the box; pausing is the menu's.
- **+ writes a to-do on a line at the top of the page** (`HistoryToDoEditor`, `ToDoDraft`), on Active and Up Next: the words, and under them
  Now, Later, Schedule… (Once ▸ a day and time, or Repeat's rows) and the folder; the face at its head chooses the agent, automatic until then. **Choosing when adds it**: a press on Now, Later or a time sends the to-do as it is, and Return does what the lit one says ("— Now"), Now on Active,
  Later on Up Next; with no words yet they are off. Chosen first and added by Return alone, Now looked like a button that did nothing. The list goes to the page it stands on, Tab walks the choices, Escape puts the line away, its words kept for
  the next + (`ChatListView.unfinished`). A time already past starts at once. Edit… opens the same line filled.
- **With nothing on it, Up Next offers ready-made to-dos** not yet added (`HistorySuggestionsPage`, `AutomationSuggestion`) under "Nothing to do yet", or "Nothing up next" while others stand on Active: an icon, the name, what it
  does and Add, a line each. Add opens the line filled, since added by a press it ran words the person never read; a to-do half written waits for the next +. Tiles side by side
  with empty rings, under the automations too, were there before.
- Boltty's conversations only, grouped by folder. The agents that are switched on and on this Mac
  (`AgentHistory.listed`; signed out still counts) have no tabs. An agent not listed is gone
  from the rows and the search, and from Limits, until it is switched on
  again; its chats stay on disk, and one still working is reached from the tray
  and the notch. Settings › Agents lists every agent, since that is where one is
  switched on. A strip of tabs, All and one per agent, was there and was removed; its
  cluster of faces lives on in Settings' Automatic tile (`FaceClusterLayout`).
- Ask Boltty's chats are chats like any other; their
  row carries the latest region asked about, at the face's size, as far in from the
  trailing edge as the face from the leading one
  (`BolttyAISessionItem.askedRegionPath`), so one is told at a glance. A list of
  their own behind a foot capsule, and a tab of their own, were tried and removed.
- **Nothing offers a choice with nothing to choose among.** With one agent there is
  no Tab for the agent in Settings › Shortcuts and none
  suggested when it is not ready, no New Chats strip in Settings › Agents, and the first
  run's list and its walk do the same.
- **A working chat's face is alive in its row** (`ChatRingFaceView.liveFace`), thinking as
  the open chat's header face does: it wakes out of the row's picture over 0.3 s as the turn
  starts and returns to it as the turn ends. Every other row is a picture, which draws nothing;
  so is every row under Reduce Motion.
- Rows are built lazily near the viewport (`ResultsListView`); a filtered row is
  hidden in place. A row's preview stops at 400 characters.
- A row's title is the chat's name once it has one, until then the first
  request, cleaned of brackets and Boltty's paths (`ChatTitle`). **The name comes
  once, after a turn that ended well with something said** (`nameIfDue`,
  `AgentClient.chatTitle`, `ChatNaming`, `Conversation.hasOwnName`), fades in on
  the row, keeps the row's place and stays when the talk moves on. OpenCode,
  Grok and Codex name their sessions themselves, so it is read off their records
  (waited for over 22 s). Claude Code names a chat on request: its control channel's
  `generate_session_title` answers from the chat's request in its language (2.4 s), in
  the chat's own process or a throwaway one. Antigravity names nothing, so it is asked
  of the smallest model it lists, in a folder of its own, at a small cost to the plan.
  `agy` cannot keep no record: each name leaves one conversation, which is
  left alone. No name is no failure: the request stays, and
  the next turn tries again. Ask Boltty chats are not named, and what the
  person typed is still found by search, off the transcript. A row's title is regular, in an ink as strong as the answer's (`historyRowRestingInk`, white at 85%, on light black at 72%; at 62% the list was hard to read; never a system colour given an alpha, which is resolved where it is made); the chosen row, the one under the pointer and an unread one are in primary ink, the change fading as the fill does. An unread or working row's title is medium. **A row on Chats is
  one line**: a second line of preview or step was there and was
  removed (the preview is still searched and read out to VoiceOver).
  A blue dot for unread and a band of light sweeping across a working title were there and gave
  way to the ring. Nothing
  runs round the pill: an orbiting outline read as a border and a second
  selection.
- **What the list holds and which row is chosen is `ChatPicker`'s**: the held order, the
  page, the search, the row chosen after a change (the same chat, else the current one
  outside a search, else the first), the keyboard keeping the choice from a still pointer,
  and the row Escape returns to from a chat. The view turns keys into its calls and draws
  what it says; a rule of choosing added to the view is added there instead.
- The order holds while the list is open.
- **The chosen row is a flat fill, no edge.** A row works out its colours
  again once it stands in the panel: lit before, it took Light's black on a
  light Mac. ↑/↓ scroll the least they must, a day's
  first row brings its heading, and a chosen row never stands under the strip
  or the foot's discs. ⌘↑/⌘↓ (Home/End) take the ends, Page Up/Down a page;
  Tab goes to the row's buttons and the foot's (*Everything from the keyboard*); ⌘⌫
  deletes the chosen chat or to-do while nothing is searched for, and ⌘Z presses Undo Delete while
  it stands. A new page starts at its top.
- The foot holds two glass discs, apart on purpose (a shared capsule would
  say they act on one thing): **+** (⌘N) lower right is New To-Do on Active and Up Next, New Group on Groups, and on Chats New Chat, the first
  screen on automatic routing, disabled while no agent can take a prompt — and **Settings** (hex nut) lower
  left, 18 from the foot and side (`historyFootDiscInset`). Between them, alone in the middle,
  a glass capsule of the discs' height holds **every listed agent's limit**
  (`HistoryLimitsCapsule`, `HistoryLimit`): its face in a ring of 29 of what is **left** of its most pressing
  window, in a limit's colours. No numbers on it: each face's help tag has every
  window, what is left and its reset, pinned by a press. An agent that reports no plan is not there, and with
  none the capsule goes. One agent's ring with "33% · 22d 2h" beside it, then a panel of rings with
  percentages, were there and were refused: too large. They stand inside
  the corner resize grips, which give way on a disc; the rows dissolve under
  them, gone by the discs' middle (faded only to the foot, a day's heading read
  beside a disc, cut by it).
- Right click (and ⌘K on the chosen row): Open · Rename ⌥⌘R (the chat opens with its
  name being edited), Pin or Unpin ⇧⌘P · Fork, Fork In, Repeat · Mark
  as Unread ⌥⌘U (back to the list with its ring), Copy Chat ⌥⇧⌘C (its questions and
  answers as Markdown, `ChatMarkdown`) · Delete
  (Boltty's own, to the Trash). It asks nothing: the row goes at once and an Undo
  Delete pill stands in the limits capsule's place for 6 s (`undoDeleteDelay`),
  the two crossfading as it comes and as it times out (pressed, it goes at once); the
  chat is trashed when it goes, or when the panel hides. An alert for a thing the
  Trash keeps anyway trained the hand to click through. Show in Finder was there and was
  removed: most chats are in home, and the folder chip has it.
- **A pinned chat stands in Pinned**, over the folders, in the
  order pinned (`Conversation.pinnedAt`, `AgentHistory.pinnedID`); a new message does not
  move it. At most five (`pinLimit`): past that it is a second list. No mark on the row,
  the group says it. Keep chats never moves one to the Trash (`ConversationStore.chats(untouchedSince:)`).
- A row has no ⋯: one at its end over the region or clock was there and was removed. Its menu is
  the right click and ⌘K.
- Typing after ↓ searches, the field saying how many chats hold the words ("build — 4 chats"). Chats
  named so come first (`BolttyAISessionList.namedFirst`); the rest quote the line that holds them
  (`ChatPicker.snippet`), the words on a soft ground (`SearchMarkView`), and each row ends in its
  folder. `/` and `@` are plain text there, with no list of their own.

### Selecting the screen

Selecting an area and asking about it is Ask Boltty, and there is one way in:
the panel's first screen, where a press on empty glass that moves past 4 pt
draws a region. Nothing switches it on. A chord of its own (⌃⌥⌘) was tried and
removed: one key to remember is the point. ScreenCaptureKit freezes the display (Boltty's windows excluded), the
outside dims to 40%, and **the region is what stays lit, with no frame round it** (chosen 2027-01-02, its corners 10,
less on a thin row), and the shell stands beside the region. Four arcs in the agent's colours at its corners shrank to
stray marks on a thin row, and a rim of light with a dot at each handle looked like any screenshot tool's: both were
there and were refused. A region put in an open chat as a card is not marked on the screen after: the card shows it.
It is held by its corners and its edges (`grips(on:)`); the
pointer stays an arrow and shows a resize cursor only there. While a drag
would select, the pointer resting on the empty glass gets "Drag an area, or hold ⌘
and click" beside it ("Drag to add an area" over a chat;
`ScreenSelectionPointerHint`, help-tag style, after the help tag's rest),
following it until it reaches the shell or presses. Three regions drawn
(`boltty.selection.regionsDrawn`) and it has done its work: shown for good, it
stood over the page each time the panel opened.

Once a region is drawn **it is asked of the panel's own agent**, the one the first
screen wears (chosen with Tab, else the one a new chat would go to). Tab in the chat
beside the region walks the same agents (`onRegionChatAgent` → `switchRegionChat`): the
next one gets a chat of its own for the region, warmed as the first was, and the chat
beside it changes to that one (not while a turn runs). **There is one surface for the answer: the chat beside the
region.** A face that flew from the orb to the pointer and answered in a bubble there, an
orb that listened by itself when no chat could be warmed, and ⌥Space going on with a
question while that face was up, were there and were removed: two answers in two places
were two products. With no agent that can see the screen, the region is let go and the
first screen says so (`regionReady`). The region is cut off the main thread (the region
at display pixels, the whole screen at 1568 with the region outlined, the app and window
under it, Vision's text) and goes with the words to `AskBolttySession.ask`.

**Or hold ⌘ and click** (`ScreenPointing`, `ScreenPointer`): what the pointer is on stays lit as a
region does, and a click takes it as if it had been drawn (`askAbout`); over an open chat it is a card. A scroll up, or ↑, goes
from a row to its list, its pane, its window and the whole screen, and a choice made wider stays while the pointer is
in it. ⌘ has to be held 0.18 s (`pointingHold`), so ⌘C captures nothing, and any other key ends it. Held, since a plain
click outside hides the panel. The pointer is an arrow in the agent's colours (a real `NSCursor`, so it never lags) and
beside it a capsule with the agent's face and the name of what a click takes. **The face is the prompt's own**: it
comes out of it, goes back as ⌘ is let go, and after a click flies to the chat's corner. A face trailing the arrow on a
spring with no name, and a small one fixed to the arrow, were drawn and not chosen; nor were a drag that fits itself to
what it covers and several regions at once.
What is under the pointer is read off a picture of the screen, with no Accessibility asked for (`ScreenBlocks`): a part is
cut at its empty rows and columns, and at lines that run right across it, again and again. Rows are cut before columns
only where the lines on both sides of the widest gap stand level, as a table's do; two panes' do not. Reading a
1300 × 850 window takes 50 ms, a point 0.2 ms at most (M1 Pro, Release). It tells a row, a list, a table, text and an
image, never what a thing is for, so a part of a window is "Area". A text in a table with lines between its columns is a
cell first, its row one scroll further. Without Screen Recording only windows are found.

**From the keyboard the region is a window**: ⌘K › Ask About the Screen… lists the whole
screen and the windows on it, front first (`FrozenScreen.Window.askable`), and the one chosen is
the region as if it had been drawn (`AgentPaletteView.askAbout`), so all that follows is the same.

**It is one movement.** The shell stands at the corner of the region where the
drag ended, on that side if the prompt fits there (`shellAnchor`), and is the
orb from the first frame, growing out of a speck on the region's edge on the shell's spring
(`regionSeed`); the orb's key hints stay hidden on the turn the chat opens
(`opensRegionChat`). **Drawn, the region gets a small chat beside it at once, already
listening** (`regionReady` → `openRegionChat`, `listenInRegionChat`,
`AgentPaletteView.regionChat`): select, then speak. The chat's composer takes the take as
any chat's does (*Listening*), but a silence after speech sends, as the orb did; a key
typed over the heard words ends the take and leaves them to edit, and Escape is × first.
The chat is 360 × 440
(`regionChatSize`), beside the region where it fits (left first), with the agent's face
on its top-left corner (`regionChatFace`) and the region lit on the live screen
(the frozen screen goes; the dim stays round the region, 40%, the live screen under it).
It grows there out of its own corner nearest the region, from 0.6 of its size on the
shell's spring (`regionChatSeed`, `regionChatSeedScale`), its content fading in: moved
from where the shell last stood, it fell from over the top of the screen, where the
shell goes while a region is drawn. It is the open chat at its barest
(`BolttyAIPreviewCard.isMinimal`): the transcript and its cards, then the words, the
microphone and Send; no name, back disc, repeat, attach, folder, branch, model chip or
usage ring, no "No output yet." while it is empty, and no resizing. The region keeps its
grips: dragged, it changes what the next question is about and the chat follows it
(`resizeRegionChat`), moving 1:1 with the hand: on the shell's spring the glass trailed
the words and the composer, which go to their place at once. Top right stand two small glass
discs (28, `minimalChatDiscDiameter`; the back disc's 36 stood too large on the small chat), Expand and Close (✕, Escape). Expand turns it into the
open chat it is, at the top centre (`RegionSession.end(.expanded)`, `RegionAsking.regionExpanded`), the region and its marks let go; entering or
leaving, its words and composer fade in on the shell's way (`fadeInChatContent`), never a
swap. It holds still until Escape, Close or the launch key, and losing the key does not hide it.
**While the region chat is up the rest of the screen is locked** (`ScreenEventTap`, `ScreenGatePolicy`): swipes, scrolls and clicks outside the region are dropped; a click, drag or scroll inside goes through to the app under it (`ignoresMouseEvents` only while the pointer is in the region and clear of the chat, its face and the grips); a drag that starts on the chat or a handle keeps passing until the mouse comes up.
**Steps free it** (`regionGuiding`, `isGuidingInRegion`): while the agent walks through
steps the hole is every screen and the dim goes (`regionChatIsGuiding`), since a step is
a click on the menu bar or another window; the lock and the dim come back as the walk
ends. Locked through the steps, a step's click never reached the app nor moved the walk on.
A follow-up typed or said there is another Ask Boltty question
about the same region, its screen taken afresh (`askAgainInRegionChat`), not a message
that makes the chat the person's own. **One rule for going on**: while the chat beside the
region stands, every question goes on in it however long it was open; once it is closed,
expanded or the panel hides, the next region starts a chat of its own (`RegionAsking.regionDropped`,
`AskBolttySession.letGo`). Ten minutes since the last answer, a window of time, used to
decide it and could not be seen. Closed before anything was asked, the warmed chat goes.
Closing stops the voice and takes the marks away but not a running turn: the chat goes on
working in the list. A hand-over to another agent and a question that could not go are
said on the notice under the chat (`RegionAsking.onNotice`).

What the prompt held, words and files, waits out the question: taken out as the
region begins, and back in the prompt afterwards. Over an open chat a dragged
region is a card in its composer; a click outside still hides. Screen
Recording is asked the first time; refusals are said in the panel.

### The folder chip

Home is the folder glyph alone; elsewhere the folder's name on a light pill. Its help
tag is "Choose Folder ⌘O" ("Working Folder" where the chat cannot move), the folder
under it in secondary ink as Home or `~/…` (`WorkingDirectoryChip.shortPath`): a bare
`/Users/…` read as noise. A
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
of its own but is a ⇧Tab stop after the folder. Its help tag is "Switch Branch", with the name under it only where
the pill cut it. Its menu is two rows
(`BranchMenu`): **Switch Branch ›**, whose badge says who is asked ("Asks Claude
Code": the chat's agent, on the first screen the one a new chat would go to) over
the other local branches, and **Copy Name**. Boltty never switches a branch
itself: a choice sends "Switch to the git branch `x`." to that agent as any message
goes (`askToSwitchBranch`), or, with words already typed, adds it after them for the
person to send. Switch Branch is off in a read-only chat and where there is no other
branch. The branch used to share the folder's pill as "folder · branch", with the
folder's menu under it.

### Listening

Pressing the microphone on the first screen collapses the shell into an
orb of the panel's own glass under its ramp, and the prompt's face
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
of the voice runs leftward (`DictationWaveView`, a bar of 3 every 1/20 s, 4 high at its
quietest, and nothing where nothing was heard yet: faint 2-point dots there read as a dotted
rule, gated as the glow is but quicker), the time it has run, and a lit microphone that ends the
take and leaves its words to edit; Send stays Send and sends what was said.
The empty field says "Listening…". Escape is ×, ⌘D is the microphone, the
foot's other chords do nothing, and an empty Return is the alert. A pause
never sends here: the take ends only by a press. Enter is ✓, which waits for the engine's
final text **as the orb**, then goes from the orb straight to the chat (or the
prompt) in one move while the orb fades on the shell's spring
(`voiceGlowOrbReleaseDuration`). The orb casts no shadow: the shell's shadows
read as a dark rim round it. A long silence sends, but only after speech was
heard. Escape lets the take go and
gives the prompt back with its draft, as in a chat; it does not hide the panel. The face in the orb hears: it swells a little and widens its eyes with
the voice's level (`MascotMotion.hear`), so it is seen to listen before a word
is recognised.

## Ask Boltty

- **One gesture: select, then speak.** The region, the listening and the
  chat beside it are the panel's (*Selecting the screen*); Ask Boltty is the session,
  and the marks it leaves on the screen. The freehand trail and the ring at the pointer
  were removed: a region says what is meant exactly.
- A region drawn warms up the chat and its session (`RegionAsking.regionReady`); let go of
  unasked, a chat made for it goes (`letGo`).
- Sent: the screen at 1568 px with the region outlined (what 0–1000 measures
  across) and the region up close, the window under the region, Vision's text
  in `<screen-text>`, and `AskBolttyPrompt.bracket`, headed `[Ask Boltty:` (the answer
  is shown in a small chat beside the area and its first sentences may be read aloud:
  the answer first, more only when asked for, markdown but no headings, in the asker's
  language; point, draw and give steps with tags). It says nothing of the lock: the lock
  is the person's, the agent has no hands on the screen, and "do it only inside that
  area" read as a limit or a licence that did not exist. Nothing said is nothing sent.
- **The picture holds only what the question is about** (`FrozenScreen.layers`):
  the windows the region shows, what they have open over them (a menu, a
  popover: the same owner above layer 0), the menu bar ("where is Export?") and
  the region. The rest is painted out where it stands, so the coordinates hold
  and a window or another app's banner lying over a shown one stays hidden; the
  prompt says it is hidden on purpose. A window above layer 0 as big as the screen
  is ignored: some are clear (the system's Screenshot keeps one at the menu bar's
  level). The whole screen selected, the whole screen goes. A region's card
  in a chat goes the same way. People read "this area" as what is sent, and the
  picture is something Boltty makes (*Boltty is a wrapper*), so README says so.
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
  **They are drawn on the screen itself** (`AskBolttyMarks`, one `PassivePanel` over
  the screen that takes no clicks, frames snapped to pixels): said aloud, each when the
  voice reaches its sentence; else as it arrives. The chat strips the tags, and its
  region card shows them again (*The transcript*). A `<point>` is a pointer of its own
  (`AskBolttyPointerMark`, the face's colours under a white edge, tip on the spot; a
  ring was tried and refused) that grows in and taps as it moves. Marks stay until the
  next question or the chat beside the region goes. Before, they waited for a face to
  land that, in the chat beside the region, never came: nothing was drawn at all.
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
- **Steps.** Three steps or more come as one sentence each on a line of its own after its
  own `<step text x y/>`, pointed at one at a time (`AskBolttySession.isGuiding`,
  `stepNumber`); a click anywhere (`leftMouseUp`, a global monitor that takes nothing from
  the app) moves on after 0.45 s, and the screen is free while it walks (*Selecting the
  screen*). Each step after the first is found by its words on
  the screen as it is then (`look`: a fresh capture read locally, nothing sent),
  so a menu's item the agent never saw is still pointed at; looked for twice,
  else the pointer goes where the agent put the step, or away; a
  step whose words are still streaming waits for them. Under the pointer stands
  "Step 2 · Click to go on · esc Stop" (`AskBolttyController.stepHints`, `PaletteKeyHints`).
  Escape ends the walk, and so does a minute with no click (`guideIdleLimit`): Escape is a
  Carbon hotkey (`AskBolttyController.escapeKey`) held only while it walks, since the
  click that moves it on may leave another app in front.
- At most two sentences of an answer are said (`answerSentences`); the chat shows it all,
  so every mark of a later sentence is drawn as it arrives. The answer
  ends when the voice falls silent; `$speakingID` tells before the value changes,
  so it is read on the next turn of the run loop (asked at once, the voice was
  still saying it, and nothing ended the answer until the store moved).
- **Drawings are a marker's** (`AskBolttyDrawingLayer`, `MarkerLine`): one colour,
  the face's strongest, with no gradient and no edge, a faint shadow of the same
  colour; the line sways, changes width with the hand and the direction, overshoots
  where it closes, and is the same each time it is drawn. A glow, a white edge and a
  gradient were tried and refused. A board is the marker's too, straight on the screen
  beside the region: on glass and on a sheet of paper it was refused. Labels are white
  pills with black words. It draws quickly, stroke after stroke, as a hand does. Saying it aloud
  (`SpeechOutput`: Supertonic's 31 languages, once it is downloaded) follows
  Settings › Voice › "Read answers aloud" (`AnswerReading`, by voice meaning a dictated
  question), read into `AskBolttySession.speaksAloud` as a
  question is sent; a region drawn warms the voice unless that is Never. A voice still loading
  (a new build compiles Supertonic for 47 s) is not waited for: that answer is not said
  (`AskBolttySpeaking.isReady`; a region drawn loads it). Typed words with blips and a
  bubble that grew round them were the face's, and went with it.
- Ask Boltty chats raise no banner, unread mark or notch line. They are kept, as
  any chat is (Settings › Privacy › Keep chats), with the region and the whole
  screen each question was about (`AskedRegion`, on its `SentFile`; both counted
  in `filesInUse`), and are listed with the rest, marked by their region (*The chat list*). Ten minutes after the last answer, unless working, waiting or open in
  the panel, the chat's session is let go (`settleAskBolttyChats`,
  `ConversationEngine.releaseSession`, `AskBolttySession.releaseAfter`): that saves the
  process, and decides nothing about which chat a question goes to. A chat nothing was asked in,
  and one from before Ask Boltty chats were marked, is forgotten. Gone on with in
  the panel it is the person's own chat
  (`keepChat`): no longer read-only, its process let go before the next send, and
  a new region starts a chat of its own. A chat waiting on the person opens the
  panel on it, every time it waits.
- **It works as the agent's chats do**: not read-only, in the agent's own permission
  mode from Settings › Agents (`defaultPermissionMode`), so it
  asks where that mode asks. It does what it is clearly asked, told not to narrate.
  A switch of its own ("Can make changes", read-only by default) was there and was
  removed with the Ask Boltty page: access is the agent's. A stored read-only Ask
  Boltty chat is not asked in again (`choosePlace`). Back at work after saying
  something it returns to the step, and what it says when done has its own two
  sentences.
- Who answers: the panel's agent (Tab's, else the one a new chat would go to),
  in its default model; with none, whoever a new chat would go to among agents
  that take pictures. **A used-up
  plan does not refuse a question**: unlike the panel, Ask Boltty passes over an
  agent, chosen or not (`AskBolttyConfiguration.lineup`, in `AgentRouting`'s order or
  `AskBolttyConfiguration.ranked`'s), whose plan window is exhausted or that hit its
  limit here (until the reset, else 15 minutes), and says so under the chat
  ("Claude Code's limit is used up. Codex answers"). A turn that fails before
  any word — a limit, a model gone, any failure — gives the same question to the
  next agent, each once (`AskBolttySession.handOver`), but not after an agent that can make changes ran anything; with none left the notice
  says why, with the reset time for a limit. Spent agents are tried last, not
  never, since the usage read may be stale. No model is
  hunted for by name: an "Automatic" that meant Claude Code on Haiku was tried and
  removed. Settings › Ask Boltty, its own agent and model, its access switch and its
  voice, was removed: the panel always named the agent, so its choice only stood in
  where that agent could not see, and its model only where the two agreed. Its keys
  (`boltty.talk.agent`, `.model`, `.readOnly`, `.speaksAloud`) are inert on disk, and a
  stored page `talk` opens General. Always at the model's lowest
  effort, never the effort the agent's chats use and never stored
  (`boltty.talk.effort` is retired, inert), `low` before `minimal`
  (`AskBolttyConfiguration.fastestEffort`):
  a CLI's own default is its highest, and Antigravity's Flash took 14 s at
  high, 7 s at low (1.4.12). Antigravity still spends ~3 s on a turn that
  only opens the screenshot; `content` is text, and `@path` does not inline it.
- A question asked while an answer runs stops the voice **and the agent's
  turn** (`stopTurn`), so the old turn doesn't keep spending the plan.
- **Escape is the chat's**: it ends a take first, then closes the chat beside the region
  (*Selecting the screen*). Only while steps walk is Escape held for Ask Boltty, and then it
  stops the walk and the turn (`AskBolttySession.stop`).

## Automations

A chat can repeat: its request runs again by itself on a schedule (`Automation`,
`AutomationSchedule`: daily at a time on chosen weekdays, or every hour; `once` is a to-do's). One menu does it all,
the system's, as Boltty's menus are (`RepeatMenu`): **Repeat ▸** on a chat row's right click, on
a question's (that question is what repeats; from the row, the chat's last), and in ⌘K. **The schedule is a
chip in the composer** (`RepeatChipButton`: Boltty's clock and "Weekdays 9:00", "Fri 15:47", "Hourly",
`AutomationWords.chip`, on the model chip's fill): in a chat after the model chip, on the first
screen before the ring; a press opens the Repeat menu. It stands while a chat repeats, or while a
schedule waits for the next send. A clock disc at the open chat's top right, the schedule under its
name, and a "Repeats · …" line under the panel were each there and were removed. **`@` repeats what is sent**
(`RepeatMention`): from two letters of "repeat", "every", "daily", "hourly" or a row's own words, the
`@` list leads with Repeat's rows (Every Day, Every Weekday, Every Week on <today>, Every Hour, at
the time it is chosen); chosen, the `@word` goes, the chip shows the schedule, and the
words sent next, on the first screen or in that open chat, are what repeats (`repeatSentRequest`; a
chat that already repeats takes the new schedule). Not in a region's chat or Ask Boltty's. It offers
Every Day, Every Weekday, Every Week on <the request's weekday>, Every Hour, the chosen one
checked, then Time, a time field in the menu itself (`RepeatTimeView`, an `NSDatePicker`): a
list of hours there was refused. The time first offered is when the question was asked. Once a
chat repeats: Start and Don't Repeat. Settings › To-Dos lists what repeats, one row each:
name and schedule (a press opens its latest chat), the frequency menu with Delete, and the
time. A form per automation, with request, agent, folder and access, was built and refused as too
much. Under them, **Suggestions** (`AutomationSuggestion`): ready-made requests (Unfinished
Work, Downloads Clean-Up, Disk Space). A press opens Up Next with the suggestion on the new to-do's line
(`AgentPaletteController.write(_:)`), where it is read, changed and added. Gone from the list once a chat repeats its request.
To-dos with no schedule, and those that run once, are the list's alone (*The chat list*).

- **A run is a new chat** (`ChatWorkspaceCoordinator.startAutomationRun`), as its chat was: the
  same agent, model, effort, mode, read-only and folder, sent through `ChatOutbox.start`, so
  Attention's banner and unread, cards and Keep chats treat it as any chat. A card waits for the
  person, as in any chat; nothing is decided for them. The chat it was made from joins it
  (`Conversation.automationID`). Stored in `automations.json` beside the index, by the one writer.
- **`AutomationScheduler`**, owned by AppDelegate: one timer to the next run (at most a minute),
  checked again on wake, clock, time-zone and day changes, and once the agents are probed. Runs
  due together start 20 s apart. After a sleep only the latest due run goes, and only within
  half its period (12 h for daily, `grace`); else it is recorded as missed. A to-do that runs once runs however late: while the last
  run still works, its agent is not ready or spent, or its folder is gone, it waits, checked each minute, and is noted once
  (`Automation.isOverdue`). For one that repeats that run is skipped; a gone folder or three
  failures in a row pause it (`pausedBecause`, said in the menu), and choosing a schedule again
  goes on from then (`reschedule`), so nothing missed meanwhile runs. While a run works the Mac
  is kept from idle sleep (a `BackgroundActivityAssertion` of its own).
- **The chat list shows one row per repeating chat**, its latest run, with a clock where Ask
  Boltty shows its region (`BolttyAISessionList.latestRunOnly`, `BolttyAISessionItem.repeats`);
  a run working, waiting, unread or open keeps its own row, and a search finds every run.

## Computer Use

Boltty's own Computer Use, an MCP server in Boltty that let any agent read, click and type in
the Mac's apps (`@computer`), was there and was removed: it never worked well enough to keep.
Codex's own is still never offered (*Adapter facts*).

## Other surfaces

- **Notch island** (`NotchMascotController`, Settings › General › While Agents Work,
  `boltty.notch.enabled`, on): the iPhone's Dynamic Island, on a Mac's notch, drawn in rings. **At rest it is a
  drop**: a black circle of 28 beside the notch, 4 off it, the agent's face in its ring; up to three agents share
  one capsule, 26 apart, the most urgent nearest the notch. **An event or the pointer makes the drop run into the
  notch, and the notch grows into a card**, the drop's ring growing into the card's. It folds back into the drop.
  No island when there is nothing to say. Never key, never activates, so no key of the keyboard is offered on it.
  - **The ring is the list's** (`NotchRing`; *The chat list*): the state's colour, always the dark theme's since the
    island is black, and only where something is measured: closed on the drop and at work, else open with its badge on a card; as the drop grows such a
    ring opens and turns, and the badge grows into the gap. With nothing measured the face takes the ring's room (`NotchRingView.face(in:)`), and
    on the drop a badge of 13 at its lower right, cut out of it by a black rim, says what waits, failed or is done; at work the thinking face says it. A used-up plan's ring is the time left of its window.
    A ring cut into a part per step, coloured by kind, 48 ticks in it counting seconds, chips of files and runs, and
    the last ten steps as bars were there and were refused: "tiny strips" nobody could read.
  - **A card at work or done** has the ring or the face in the middle and a gauge at each side, what is left of the plan's limit
    and of the chat's context. The foot is the chat's name over what it does now or its answer's start, and at
    its end a number: "3 of 7" at work (with no plan the time in the bar is enough), "+188" over "5 files" done. Only what the agent reports is
    drawn: no limit, no gauge. The limit is read again, that agent's alone, as such a card opens and as a turn ends
    (`refreshUsage(for:)`, within the 5 minutes): read only as the panel opened, it stood for hours at what it was before the work.
  - **A card that asks answers in place** (`NotchCard.of`, `NotchReader.perform`), in the chat card's colours (`SignalInk`; its grey buttons are `NotchInk.fill`, white at 20%, since the panel's 12% is not seen on black), by the path the chat's card takes
    (`PendingCards.answer`): Deny and Allow Once only while the whole command is on the card, four lines at most, since
    nobody allows what they cannot read whole; an option for each answer of a question of up to three, with no
    explanations and one choice; a plan is reviewed in the chat. A used-up plan counts down, with Ask <the next
    agent> and Continue at 14:30; a failure has Retry. Anything else is Open, and an answer that did not reach
    the agent opens it too. An answer takes a press half a second after its card came (`takesPress`), and a card under
    the pointer is never changed for another chat's: a second click would have allowed what nobody had read.
  - **It covers as little as it can, and the menu bar is the app's while the person is in it.** The pointer in
    the bar, or a menu opened from it, sends the drop into the notch at once; it comes back 0.45 s after
    (`NotchIsland.posture`, `.delay`). A card is the notch and 64 a side (never under 344), the room its name and time
    need beside the camera, for 5 s, never where the pointer is (`cardWouldCover`, by the height of the card to come); beside it every press goes to the
    app below (`takesPress`). Where the menu items stand cannot be read: macOS 27 draws the whole bar as one window,
    and Accessibility is not asked for. Menus are told by `com.apple.HIToolbox.beginMenuTrackingNotification` and
    `endMenuTrackingNotification` (distributed, no permission), the pointer by a global `.mouseMoved` monitor
    (none either), kept only while the island is out.
  - **Work is shown, an event is said.** At work the face thinks, and nods at each real step (`NotchTurn.made`).
    Done, it does a trick on the card; waiting, it knocks, again after 8, 16, 45, 90 and 180 s and then no more.
    A card whose chat goes back to work folds at once.
  - **The pointer resting on it (0.12 s) opens it**: one chat is its card, several are a ring each, up to five, "+2" in
    the bar for the rest; the foot speaks of the ring under the pointer, and a press on a ring opens its chat. On a
    card that speaks it keeps that card until it leaves. Right click: Open Boltty AI, Settings….
  - **The motion is the island's look.** Everything is springs (`NotchMotion`, `NotchSpring`): it grows wide first,
    then down, past its size and back; it folds with less of a bounce, and the drop lets go of the notch by a neck
    that thins and snaps (`NotchOutline.neck`). A card's words come 0.14 s after its ring sets off, and leave twice as
    fast, so no two cards are read at once. Black always follows the faces (`NotchOutline.drop`), so none is seen bare
    on the way. The card's foot has the system's continuous corner, written out, since a path has none. A face on
    its way is drawn once at its larger size and scaled. At rest nothing is drawn over the notch itself: the
    housing rounds its corners its own way. As the panel drips into the notch, the notch gives under it
    (`swallow`). Under Reduce Motion one state fades into the next.
  - **Arcs are filled shapes** (`NotchArc`), never strokes (*The transcript*, Core Animation's wide-line renderer).
  - No notch: the drop stands in the middle of the menu bar and grows into a card under it; tucked, a sliver of 3
    is left. In full screen it goes away there; by a notch it stays and says nothing. Full screen
    is the Space's type (`CGSSpaceGetType` 4, private, `dlsym`): `currentSystemPresentationOptions` and the window list
    do not tell it on macOS 27.
  - **It stands for hours, so it is cheap.** Only the face draws at rest: 20 fps, 30 in its thinking bops
    (`isCompany`), 60 only for a trick; a ring is drawn when its turn has moved, and a card's clock ticks once a second.
    A light run round the island for as long as a chat waited cost WindowServer 30% of a core.
  - Judged on scenes (`notch-…`, over a stand-in desktop with a full menu bar, `NotchDesk`) and, for its motion, on
    film: `TEST_RUNNER_BOLTTY_NOTCH_FILM=<dir>`, `_HANGING=1` for a Mac with no notch.
  - The first drop was 34 across and its words ran along the menu bar, over the app's last menus. The notch grown
    262 wide for good, with an ear for the faces and a rim of running light, sparks for steps and an orange glow,
    was there and was refused: too large, and the light looked cheap. No light runs round the island. A card of one
    row, face, name and a disc of its state, and a list of rows for several chats, came after it and gave way to
    the rings, chosen from drawn variants.
- **Permissions window**: four rows (Microphone + Speech, Screen Recording,
  Notifications, Finder Automation), each Allow / spinner / check / Open
  Settings…, re-read every 1.5 s. Allow All asks in order, Screen Recording
  last. Permission callbacks are never main-actor isolated (TCC calls them on
  its own queue).
- **First run**: the launch film (`Resources/first-run.mp4`, with its own sound and in
  English), played once by `FirstRunShowController` over the whole screen, filling it.
  It is drawn 1.54:1, a MacBook's shape, with nothing that matters in the 84 of 1248
  at the top and foot, so a 16:9 screen loses only those. Skip Intro or Escape ends it; under Reduce Motion
  it is left out; the Sounds switch mutes it. Its words are in SF Pro as the app's are, the name at its end alone in SF Pro
  Rounded. Its page is `OKLCH(0.99, 0.007, 85)`, which the window is filled with (`FirstRunFilmView`), and its
  waves are the installer's sunrise. Its sound (`snd11.c`) is one piece of music from the first hit to the last, at 83 to
  the minute, the pace at which the agents walk in: a beat, and a bass and chords that hold from one hit to the next.
  **Nothing in it goes quiet or begins again for an action** (a beat that did was there and was refused), and **three
  sounds stand over it, no more**: a tap where a person presses, one soft note where an agent or Boltty speaks (the five
  agents are five notes of one tune, heard again together at the end), air where the whole picture moves. Each falls on the fastest moment of its movement (0.364 into the
  film's easing), not on its start, which is heard as early. A marimba (dull), sine tones on sixty events, a dense track
  and a voice for every action (too many, belonging to nothing) were each there and were refused. It fades into the Sunrise sky
  (`AgentBackdropView`), which stands under the setup card. The film is made in
  `.scratch/launch-film` (`build6.py` writes the scene, `film6r.mjs` draws it, `film6.sh` draws and encodes each of its
  sizes, the faces are `MascotRenderer`'s own frames, taken by `FilmTakes6.swift`), not in the app: a show drawn live by Boltty's own views
  (1 900 lines) was there and was removed. Then the setup card (agents, faces, keys, voice,
  permissions) on the panel's glass, with **Boltty's own face** over its words, one live face through every step: it hops as the
  step changes, worries while there is no agent, and is glad once all is allowed. With no agent on the Mac the first
  step says Boltty needs one, the face step is left out, and Not Now goes on. An agent that is not here, or is switched off, sleeps in
  grey; installed or switched on, it wakes in its colours with a hop. The voice step offers Parakeet and
  Supertonic, both unticked, each with its size by the circle, where it is agreed to; a ticked one is chosen and downloaded in the
  background once setup ends (`installSetupVoices`), Apple's engine standing
  in until then. `-boltty.replayIntro YES`, `-boltty.skipShow YES`,
  `-boltty.setup.step N` in Debug. Launch with `open`, never the binary from a
  shell (TCC would attribute the request to the shell's app).
- **The menu-bar mark** (`StatusBarIconRenderer`, the hexagon with soft corners)
  stands still. Moves of its own, blinks and glances, were tried and removed; work is
  the notch island's to show. Any click opens one system menu (`StatusBarController`),
  its live part `TrayMenuItems`, from `TrayMenu` (`ChatWorkspaceCoordinator.trayMenu`), read again each second while
  it is open: what the rows say changes, the rows themselves hold, or another would come under the pointer. First the chats Active lists but Ask Boltty's, at most five, then "2 More…" (the list on Active): a ring of the
  state's colour where something is measured, else a disc of it with the state's sign, the name, and one word at the end ("Asks", "3 of 7", "1h to reset"); a press opens the chat, and the
  agent and the step are on its help tag. Then Open Boltty AI with the chord applied now, Up Next with the time to the
  soonest run (its page; not there while it is empty, and no time while nothing has one), and Show Agents by the Notch with its check (its icon is `notch`: the lightning is Active's). Then Settings,
  Check for Updates (or the update that is out) and Quit. With nothing going on there are no chats and it is short.
  - **One grid** (`TrayRow`): every row is one line, 28 high, a mark of 16, the name, and what stands at its end on one
    right edge, in secondary ink. Faces in rings of 30 over two lines were there and were refused: too many
    elements, colours and insets. So no row has a submenu, a key equivalent, a badge or a state: the system keeps a
    column for each across the whole menu, and every other row's end then stood in from the edge.
  - A row is a system item, so the arrows, Return and VoiceOver work. macOS 27 hides a menu item's image unless
    `preferredImageVisibility` is `.visible` (every other menu's row asks for it in `WorkingDirectoryMenuItem`). On the menu's highlight, the person's accent, the ring is white.
  - The plans' limits, a ring and a percent for each window, stood first in it and were removed: they are at the list's
    foot, on the island, by the composer and in Settings. A panel of its own on panel glass with the menu behind a More
    disc was there and was removed: two layers to reach Quit.
- **Settings**: a sidebar of pages (General, Agents, Voice,
  To-Dos, Shortcuts, Privacy: the chats on disk, Keep chats and Permissions, which
  stood as a group at General's foot), standard parts but for what is selected: the sidebar's rows and
  the segments are drawn here, since a `List`'s selection and a segmented
  `Picker` take the person's accent. The sidebar wears the page's grey: the
  system's sidebar glass took the wallpaper's tint beside it. A row (`SettingsSidebarRow`) leads with its page's
  icon (`SettingsPage.icon`, 18 in secondary ink, no tile: the maintainer's pictures
  on 24 pt tiles were tried and removed); the chosen row a
  quiet grey fill, its words the same weight as the rest so nothing shifts: a yellow fill there shouted over the
  page. Every segmented choice is `GlassSegments` (one glass thumb on a grey
  track); a yellow one was drawn beside it on Usage and was retired. The sidebar
  takes the focus as it appears, so the arrows walk the pages and no control opens
  wearing a ring. A search field heads it (⌘F) and **finds settings, not pages**
  (`Models/SettingsSearch.swift`): each stands under its page, or under its agent's face, a
  shortcut by its name (four, then "2 More…", which fills that page's own filter). Every word asked must begin a
  word of the setting's name, its other words (`SettingsSpot`, translated, and the English ones in any language), its page or its agent, in any
  order; one slip is forgiven only when nothing matches. Only what stands on a page now is found
  (`searchEntries`). Typing changes no page; ↑ ↓ walk what was found, Return or a press opens the page scrolled to the row, lit for 1.8 s
  (`SettingsNavigation.land`, `.settingsSpot`). A new setting gets a `SettingsSpot` in the same change. Pages alone
  were found before, by a list of words each, and each letter typed changed the page. Bare faces with the chosen one on a soft grey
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
  1280 px: the installer window's sunrise, `render-dmg-background.swift --sky`; a field of flowers was there), changing as the control
  does: built of the parts the product draws with (its glass host, faces,
  backdrop renderer, attachment card, listening words), never a picture of them.
  Either it opens its group, the row's whole width an even 8 from the group's
  edges (`SettingsPreview`): Finder's selection (`FinderSelectionSample`, the files
  faded on the prompt while the switch is off, which says "Ask <the next chat's agent>"
  as the panel does), the notch island at work (`NotchSample`, done over and over, going into its notch as the switch goes off),
  and dictation's words (`DictationSample`). Or the choice itself is tiles, each the thing in small
  (`AppearancePicker`, on `RingedChoice` with a `tile`): Theme's Light, Dark and Auto
  (`ThemeSwatch`, Auto a tile cut down the middle), then Backdrop's Glass, Solid,
  Sky and Space (`BackdropSwatch`, in the theme worn, the sky a still from the backdrop's own
  renderer, `AgentBackdropRenderer.still`); side by side in one row the tiles
  were too small to hold the panel. A slider and three large stages there made
  General three screens long. A switch of behaviour with nothing to see has
  none; New Chats and an agent's model had one and lost it.
- **App icon**: Boltty's own or an agent's, chosen in Settings › General › Appearance
  under the backdrop (`AppIconChoice`, `boltty.icon`: `standard` or an agent's id). One
  sideways row (`ChoiceStrip`) of the backdrop's tiles over the stage's wallpaper, each
  with the icon's light and dark look, 40 and 4 apart: **Boltty**, then the agents switched
  on and on this Mac (`AppIconChoice.offered`), named by their face's shape (Dumpling,
  Daisy…; "shape · gradient" where two share one), the agent's name on the help tag.
  - **An agent's icon is Boltty's own, with another body**: flat, one colour and no
    gradient, cropped by the same edge, with the same ^ ^ and smile. It follows the agent
    by itself: its shape and gradient (`AppIconArt`, a colour for each gradient), and an
    agent switched off gives way to Boltty's icon until it is on again (`worn`; the stored
    choice stays). A gradient on the body, straight or leaning, and the group's
    translucency, which lit its foot, were tried and refused, as were the ray-marched
    faces before them.
  - `scripts/render-app-icons.swift` draws all 48 into `Resources/AppIcons` as Icon Composer
    documents made from `AppIcon.icon`: the outlines from `MascotShaders.metal`, the
    gradients' ids from `MascotPalette.catalog`, the colours and each shape's place in the
    script. Run it again when an outline, a gradient or `AppIcon.icon` changes (2 min;
    `--sheet <png>` draws them all to look at). Each is an asset catalog of 42 KB: actool's
    2 MB of sizes for older systems are taken out through CoreUI, since macOS 26 draws the
    layers, in every icon style (light, dark, clear, tinted).
  - **It is worn by the bundle** (`BundleIcon`): the catalog is written over the app's own
    `Contents/Resources/Assets.car`, and Boltty's own waits beside it as `Assets.own.car`.
    That is the one way macOS 27 shows it everywhere (measured): `NSWorkspace.setIcon`
    reaches only Finder, alternate icons are refused on macOS, a banner's own icon is
    ignored, and Info.plist is in the signature. Boltty's own put back is byte for byte, so
    the seal is whole again; until then `codesign --verify` fails and the app still opens.
    So Debug builds and a second, read-only Boltty write nothing and only their Dock tile
    changes. An update brings a clean bundle, and the choice is written again at launch.
  - **Pictures kept by bundle id never look at the bundle again**, not after a new
    registration, version or copy; banners use those. `SystemIconCache` has IconServices
    (private) draw each size and style anew. Notification Center also makes one icon
    for an app and keeps its picture for as long as it runs. It looks an app up again only
    when `usernoted` says the app moved on disk (`appLocationUpdated`), so nothing Boltty can
    safely do reaches it: not new categories, permissions or a registration, nor restarting
    `usernoted`. A process started afterwards draws the new icon, so the next login brings it
    (expected, not yet seen). Restarting Notification Center for it was asked and refused.
    Until then a line under the row says so (`BannerIcon`, `bannersAreBehind`: what it started
    with against what is worn).
  - **The running Dock tile** follows only a picture handed to it (`AppIconWearer`), drawn
    by macOS from a bundle made for the moment, since the app's own icon is answered from
    what was read at launch. Handed over it is flat, so it is drawn again as the system's
    icon style changes; at the next launch the Dock reads the bundle and nothing is handed.
    The update row shows the same picture (`dockPicture`, else `applicationIconImage`).
  - A cluster of every agent on one icon, five drawn faces with a ground chosen light or
    dark, and a choice of four worn only on the running app were tried and removed.
    `boltty.appIcon` is that last one's retired key, inert on disk.
- **Settings › Agents** opens on **New Chats** (two agents or more): a strip of
  tiles as Appearance's are (`AgentChoiceStrip`, `RingedChoice` with a `tile`): each
  face on a plain grey 60 × 60 tile (on the stage's wallpaper it outshone the faces), the chosen one ringed in the accent
  over its name's accent capsule. Automatic first (the last face in front and the
  others behind its shoulders, `FaceCluster`, All's frames scaled into the tile) then
  each agent that is switched on and on this Mac (`NewChatsPicker`, `newChatAgents`); under it a line
  saying who takes the next chat. A picture of the first screen and of each
  agent's plan under the strip was tried and removed: the strip says it. A
  "Preferred" tag with a Make Preferred button on each agent's page was there
  before: to change it one had to open an agent. ⇥ under the line is a keycap, as
  keys are drawn everywhere. Then the list, one row per agent: face, short name (the
  strip's; the full one stays on its page),
  one line of what a new chat would use (or why it can't), its switch.
  A row opens the agent's own page (`SettingsLocation`, in the back/forward
  history; only the page is stored): the agent's face, large, leaning in from the lower left so the card's edge crops it, as
  the app icon does (`LeaningFace`; it looks after the pointer, and hops low enough to keep its head under the card's top in
  every shape: `MascotMotion.staysLow`), its name with the character's under it and its switch (the CLI's
  version is on the name's help tag, and a state only when it is not ready),
  model, reasoning,
  permissions (the chosen mode's words when it is not the first), its
  limits (*Limits in Settings*), and the face's shape, gradient and finish, each a strip
  of named tiles (`MascotChoiceRows`, `RingedChoice`), at its start unless the chosen one is past its end; a grey square round the chosen
  face, unnamed, was there and was retired. Models in the Menu, a switch per model
  hiding it from a chat's model menu, was there and was removed: a list of switches to
  find a model in; `boltty.hiddenModelsByProvider` is inert on disk. Never expand every agent on
  the list again. `-boltty.settings.agent claude` opens an agent's page.
- **An agent with two accounts shows both** (`AgentAccount`, `AgentAccountsSection`; Grok's xAI and Cursor): over the
  model, a row each with its plan, its meter and a check on the one that takes new chats, in place of Limits. One
  not installed has Install, one signed out Copy Command, one that can't be used says why. The row says the plan; its window is on the
  meter's help tag. **An open chat stays with the account it began on, and shows that one's**: its models and efforts, its commands, its ring
  (`ConversationEngine.models(for:)`, `usage(for:)`, `clientServing`), and a limit met in it is that account's alone
  (`accountKey`, `NewChatRouting.markSpent(_:in:until:)`). What an account is, how it is installed and signed in to is the adapter's to say
  (`AgentAccount.State`); the engine and Settings name no account. There is no choice
  where `grok` is 1.x. A row naming the account alone, and segments over the page, were drawn and not chosen.
- **Installing an agent** (`AgentInstaller`): one not here has Install in place of
  its switch (setup's first step, Settings › Agents). A press downloads the maker's
  own script, the one its site gives for `curl | sh`, over HTTPS and runs it off
  stdin, with no terminal, no `sudo`, 10 minutes at most; never without the press.
  All five ran so in 13–25 s and put the CLI where `ExecutableLookup` looks
  (2026-11). It runs on the person's own PATH, since the installers add their folder
  to the shell's profile only when PATH lacks it. `opencode.ai/install` is
  OpenCode 1; Boltty takes `/v2/install`. Signing in stays the person's, in a terminal.
- **A plan window's meter is segmented** where it stands as a bar (an agent's
  page in Settings; the composer's ring is whole, *The panel*, and so are the list's and the island's, *The chat list*): one segment per hour of a window shorter than a day, per day
  otherwise (5-hour 5, weekly 7, 30-day 30), **filled with what is left** in a limit's colours
  (`SegmentedUsageMeter`, `RingInk.left`), each a capsule, the fill running across them as one solid run with a round end, no fade (a fade
  over the last 30% made 40% read as a tenth), across segment edges. Seen, it grows
  from nothing to the reading on a spring (0.7 s, `MeterMotion`, on a 60 Hz timer only while it moves), and a new reading moves it there;
  under Reduce Motion it stands at the reading. A band of light along the fill and a breathing glow near the limit were there and were removed.
  (`UsageSegments`, `SegmentedUsageMeter`, `UsageMeter(window:)`).
  Segments are equal capsules, at least twice as long as they are high and 3 pt, else one bar; a window of no length (OpenCode's
  named ones, a budget) is one bar. A window whose reset has passed reads as unused at once and the
  limits are read again (`ConversationEngine.watchForResets`); each agent's read has 15 s
  (`usageReadDeadline`), so a slow one never holds the rest. The composer's ring keeps its
  place while a ready agent's first read is out (`awaitsUsage`), and the list's capsule
  counts down each minute.
- **Limits in Settings** stand on each agent's own page, under its model and
  permissions, while it is switched on and ready (`AgentLimitsSection`, from
  `ChatWorkspaceCoordinator.usageGlanceRow(for:)`): a row per plan window — its name,
  its meter, how much is left ("64% left") and when it comes back ("resets in 1h 55m"; a bare
  time read as time used or left; never summed across agents' different units), the meters,
  percentages and times each in one column. Every window is shown at once. A spent
  agent's heading says "Limit used up". The foot is empty but when a read did not come: then it says so and how old the limits
  are (`usageReadAtByProvider`, `usageMissed`; the meters dim). An agent that has reported none says so. A signed-out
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
  a sentence of who and what ("Codex needs your approval", `Attention.sentence`), never the reply. Opening the chat or deleting it takes its
  banner out of Notification Center (`notificationWithdrawal`). A reply typed into
  a banner while a card waits goes to the chat's composer, not away.
  Xcode registers every build product with LaunchServices; unregister scratch
  builds (`lsregister -u`) or banners show a stale icon. Notification Center keeps
  the icon it first read for a bundle id until the next login (*App icon*).

## The mascot

- A ray-marched plush solid (`MascotShaders.metal`): six outlines (`MascotShape`,
  stored as `bloom`, `capsule`, `daisy`, `hex`, `orb`, `triangle`, named by the word for
  the thing, translated in each language: Daisy, Sausage, Dumpling, Bun, Onigiri,
  and the hexagon Boltty in every one), stuffed by a
  harmonic-distance field computed once per outline; eyes and smile are black
  plugs set into it; finishes Smooth and Fluffy (stored as `velvet`, `fur`).
- **A face glows, it is not lit**: a full colour at the top runs to a light foot of a
  neighbouring hue, and the edge gets lighter and softer, never darker (`glowing`, `shadeSolid`, in
  Oklab). Depth is only hinted at: the black of an eye is a little lighter low on its right, and a thin
  light lip stands under the eyes and the smile. The edge's normal is taken wide (`broadNormal`), or the soft
  edge breaks up in an outline's notches. Matte cloth under a studio of four softboxes was there before. A
  shadow inside the body, new shapes for the eyes and smile, and glints in them were drawn and refused.
- Eight gradients (`MascotPalette`), written in OKLCH and mixed in Oklab: Sunrise, Citrus, Candy,
  Paprika, Blueberry, Grape, Mint, Watermelon, stored as `daybreak`, `citrus`, `candy`, `ember`, `lagoon`, `slate`, `mint`,
  `watermelon`. Retired ids still load. Grok opens on Mint: in Citrus it was nearly the green that means done. Sunrise is a
  blue sky over peach: three far hues in it, violet-blue, pink and gold, went to dust on Fluffy at a row's size.
- **Every agent wears its own face**, chosen on its page in Settings › Agents; no two alike
  (`MascotRoster`). Stored as names in `boltty.mascotByProvider`. Where no agent
  speaks, Boltty does, in **a face of its own** (`MascotLook.boltty`: the icon's hexagon in Honey,
  `MascotPalette.honey`, outside `catalog`, so no agent can wear it): setup, a notice over the
  composer, no agent found, an empty search with nobody to ask, the film's end. Never on an agent's
  words or work. A sample in Settings that needs an agent shows the preferred one (`restingAgent`).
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
  Appearance (`boltty.backdrop`): Glass (stored `standard`: the panel's one background, the desktop seen through it, blurred: at its foot on dark, all over on light), Solid (stored `dark`, its name until there was a dark theme), Sky, Space (Black was removed; stored, it reads as Glass). The first
  screen and the listening orb stay glass: a sky squeezed into them read as
  flattened. Its colours are the face shown (the chat's agent);
  the list wears a neutral grey sky (`AgentBackdropSky.slots(for: nil)`),
  and a change of face blends the ramp in Oklab over 0.6 s rather than jumping. The sky
  drifts at 1.6× its scene clock (`AgentBackdropView.pace`) and fades both in and
  out. It was a choice per agent for open chats only;
  `boltty.chatBackdrop.<agent>` is retired, inert. Matrix was removed; a stored
  `matrix` reads as Glass. Glass is the default, and nothing stores
  another for the person. Settings chooses it on tiles, each an open chat in small over the stage's wallpaper wearing that
  backdrop (`BackdropSwatch`): the backdrop's own renderer, not a mock-up. It
  was `GlassSegments` over a large live chat (a
  dark capsule with one thumb of the system's glass, untinted, stretching toward
  the choice and swelling while pressed; the system's segmented `Picker` drew the
  person's blue, and `NSSegmentedControl` has no glass thumb outside a toolbar). Over the glass, under the
  transcript, dark at the top for the white prose (light, on light). Each face has its own sky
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
  between them (Sunrise's violet, with rose cloud light): blue straight into
  orange mixed through grey. Space is a night of that sky: the
  ramp from a soft light in the middle (the middle tone, warmed a little by
  the glow: dark orange read as mud on Sunrise) to zenith at the edges, its shape loosened by drifting noise, at a lightness of
  about 0.1 and a fifth of its chroma, so the colour is seen to change, quietly
  (a near-black field with one blurred glow in a corner read as a stain; the
  same field coloured from that corner, as too loud), and stars in four depths: gathered in loose drifts, mostly faint, white,
  bluish, warm or in the face's light, the brightest with a halo and faint
  rays. No clouds, no milky way (each was tried and refused). **On the light theme** both are the
  same scene in daylight (`u.light`): Sky's tones lifted into the top of the lightness, paler
  still behind the header (`backdropDaylight`), and Space a pale dawn of the face's colours with
  white stars; stars in dark ink read as dust. The sky is after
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
  its place over the bubble. Each always ends by a timer, is made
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
  a joint, the ink clear of the edge. One colour, and an outline: a solid version (`solid…`, `isSolid`) is only for a card's sign and a badge's disc, where a stroke
  of 1.25 is lost. On a tile of its own colour (the permission window) it stands in white. An icon is sized by its box (a chat's composer
  `ComposerControlGroup.iconSize`, a point over `glyph`; elsewhere about a
  fifth over the point size its symbol had, since the ink stops short of the
  box), and its stroke grows with the box. In the panel every icon's box then
  goes through `AgentPaletteMetrics.iconSide` (15% larger, `iconScale`), the
  buttons round them keeping their size. A chevron that opens what is under or beside it is `iconSide(12)` wherever it stands in the panel. A small round mark is solid:
  stroked, it reads as a ring round a pinhole. So is Stop's square, which
  stroked read as an empty frame on the Send disc. So are the stars of `sparkles`, which
  stroked only fill up; that icon is the maintainer's own drawing, curves and all, kept
  to the letter by the generator and passed over by the check. **Nothing wears it**: a star says nothing of what it stands for. An agent is
  `agent` (a face), a skill or command `slash`, a model its maker's mark (`ModelMaker`). `NSImage` draws the files as
  template images, so they are black, not `currentColor`, and **it blurs an
  SVG mask**: a solid with marks cut out is one plain path. Refresh shows the system's spinner while a press is at work: an arrow turned by
  hand could stop at any angle. The ink fills the box to about 1 from each edge,
  and a stroke breaks to let a small solid detail stand in the gap (a dot, a check).
  Every round body is one circle, r 6.25, and a framed square sits inside it (11.5 a
  side), a solid one smaller still, so they weigh alike; no ink comes nearer the edge
  than 1, and a slant is 0°, 45° or 90°.
  Icons stand still: a movement as the pointer came to a button was tried and removed.
- **Glass is the system's**, in four kinds: the shell (`PaletteGlassHost`,
  regular glass under its ramp), controls (regular
  glass), glass discs (`NSButton` with `.glass` bezel — `GlassCircleButton`),
  and the list's capsules, the tabs' with its lens and the limits' (`PaletteGlassCircle.makeCapsule`). Help tags are not glass (*Help tags*). Density goes *over* the
  glass, never into its tint. The system's Tinted/Clear setting is respected.
  A glass host's corner must be set again whenever its size changes.
- **A word button is drawn here** (`GlassPillLabelButton` in the panel,
  `BolttyWordButtonStyle` in Settings, setup and the permissions window):
  one form everywhere, a capsule with no edge: 32 high, 14 of inset, 13 medium; in the panel 28 high, 12 of
  inset (`paletteWordButton*`: wider, a card's answers outweighed its
  sentence); in a row of a Settings page 24
  high, 12 of inset, 12 (`settingsWordButtonsInRows`): at 32 the rows grew and their
  titles stood above the buttons. Quiet is a faint fill. Rounded rectangles of 10 and 8, framed in Settings, were
  there beside the cards' capsules: two forms for one thing. The primary is white with black words
  (`.bolttyProminentButton()`): Open Boltty AI, Allow All, Retry on a card, and Install once an update is ready; only
  the button that waits on the person is yellow (`SignalInk.press`). On a light page it is near-black
  with white words, no hairline: white with a hairline stood weaker than the grey quiet
  ones beside it. Icon discs, Send, chips and rows stay glass or flat.
- The shell casts two shadows, lit from above: a contact line (radius 1.5, 1 down) and a pool under
  it with the shell's shape cut out, 12 in from its edge and 16 down (`ambientShadowInset`, radius 13),
  so it lies under the foot and the top and sides stay nearly clean. Each theme has its own strength
  (`floatingShadowInk`, `ambientShadowInk`). Close, not spread: at radius 50 the pool read as a haze, at
  28 still too diffuse; at 16 round every side, with a contact one of 6, it drew a dark line round
  the light panel.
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
- The transcript and the list dissolve under floating controls by a plain gradient mask
  (`ScrollEdgeFade`), as Raycast Agents' do: gone at the title's foot, whole at the header's foot;
  at a chat's foot the words go on fading a little way under the composer's glass
  (`scrollEdgeFootFade`), and the list's rows are gone by its foot discs' middle. A progressive blur
  (a private `variableBlur` filter) was there and was refused; the scroll indicator bends round the
  shell's corners (`PaletteCornerScrollIndicator`).
- **Type**: five sizes in `AgentPaletteMetrics` — 18, 15 (`typeSecondary` and
  `typeChat`), 13, 11; the first screen's 20 is the exception (key hints
  take the typed size), and so are a chat's folder
  and model chips at 14.5 (`folderChipFontSize`), an answer's H1 at 21 and H3 at
  16 (Codex's proportions, *The transcript*), and the notch island's countdown at 32. Whole points only, no `.kern` but the room round
  inline code. **The app is set in SF Pro**, the Mac's own (`appFont(size:weight:)`,
  `BolttyInterfaceTypography`), code and output in SF Mono. SF Pro Rounded was the whole
  app's face and is now only the name's, where "Boltty" stands as a logo ([BRAND.md](BRAND.md));
  the design linter refuses it here. **Two weights**: regular is read, medium is a name, a title,
  a number or a button; rank is told by size, room and ink, never by more weight. Semibold is
  left to the bold words and headings of an answer and to a label drawn over the screen. Setup's title is
  30 medium (`BolttyInterfaceTypography.display`; Settings and setup take their sizes from
  that one list): at 34 heavy it was refused as far too fat, and semibold titles beside it as loud. An answer's emphasis is SF Pro's own italic, its traits
  added to the font's (`union`): set alone, `.italic` took the weight off bold words.
- **Increase Contrast** (`MotionPreferences.increaseContrast`) raises the panel's own
  fills and inks (`PaletteInk.contrasted`, the composer's resting and disabled inks,
  the word buttons' fills and hairlines) and frosts the shell as Reduce Transparency does; the
  system's glass and label colours follow it themselves. With Differentiate Without
  Colour a nearly spent plan ring also wears a dot in its middle.
- **Theme** (`AppTheme`, `boltty.theme`: `light`, `dark`, `auto`; absent is `auto`, the Mac's):
  Settings › General › Appearance. It is worn by the whole app as `NSApp.appearance`, so no panel,
  menu or window sets one of its own, and it changes with the panel open. Always dark, since they
  stand on something dark: the notch island, the lightbox and the first run's film.
  **Every colour on a surface is written for both themes** (`NSColor.themed(light:dark:)`,
  `PaletteInk.tint` and `.ink`), and **a layer is given it with `CALayer.paint`**, never as a
  `.cgColor`: a layer holds a resolved colour, so `paint` keeps the themed one beside it, resolves
  it in the appearance worn over it (`wornAppearance`), and `AppThemeWearer` paints every layer ever
  painted again when the theme changes, not a walk of the windows: a card waiting outside them kept
  light wells under white words, a permission's command among them. Never in a child view's
  `effectiveAppearance`: AppKit tells the parent first, so the child still holds the old one. What draws by hand (a rendered picture, a shader, a cached still) redraws in
  `viewDidChangeEffectiveAppearance`. Light is dark turned over, not greyed: a very light grey ground,
  black inks, white cards over it, the primary near-black with white words. The alphas in this file
  are the dark theme's; the light ones stand beside them in the code. Both themes are photographed
  for a change to the panel (`TEST_RUNNER_BOLTTY_SCENE_THEME=light`; `switch` turns one into the
  other with the panel open).
- **Colour**: `PaletteInk` — the system's label colour (on dark, secondary is white at 68% and tertiary at 45%, the system's 55% and 25% being too faint to read; on light, black at 60% and 42%) and fills written as
  values. Pure white (near-black on light, `PaletteInk.action`) only for primary-action fills.
  **A colour with a hue is written in OKLCH** (`OKLCH(l, c, h)`, `Models/OKLCH.swift`),
  never as hex or RGB, and lands in Display P3, giving up chroma, never hue, past it.
  White, black, greys and the system's colours stay as they are. **Colours are mixed in
  Oklab**: a gradient of hues goes through `OklabGradient`, since Core Animation and
  Core Graphics mix stops in RGB and two far hues met in grey, and a shader mixes
  through `UI/Effects/OklabShading.h` (`srgbMix`, `oklabToSRGB`, `oklabCeiling`).
  **A solid colour is a step of a scale** (`ColorScale`: neutral, yellow, orange, red, green,
  blue, each 50 to 950, written by `scripts/render-color-scales.py`): a step's lightness is the
  same in every hue, its chroma peaks at 400–500 within Display P3, and Boltty's own colours are
  steps where they stood (neutral has the hue of honey, 78, and a chroma of 0.013 at most; the accent yellow 300, Waiting orange 400, a failure and a removed line
  red 400, an added line green 300). A new solid colour takes a step; one that
  must sit between steps is anchored in the script. The rings' and cards' five tones are their own (`RingInk`), flat and saturated, read off iOS's Live Activities, each
  chosen for its theme: one colour for both was pale on white. **What stands on the panel's glass is see-through,
  black on light and white on dark** (`PaletteInk`), so it takes the tint the glass has from the desktop. Four greys and no more: `faintFill` (4%, on dark 6: an answer
  not chosen, a tag, an icon's tile), `fill` (8%, 12: a button, a chip, the question's bubble, inline code, a row under the pointer), `selectedFill` (12%, 18: what is
  chosen, a button under the pointer, a key's hairline) and `track` (16%, 24: what a ring or a meter has not filled). **A card is white** (`card`, 68%, on dark 8%), with a `well` in it (black at 4%, on dark 25).
  What lies over other words (a notice, the line under the panel, a help tag) is opaque (`helpSurface`): white at 68% let them through. On a fill with a hue, words and signs are black where it is light
  (L over 0.65, so on yellow), else white (`RingInk.onFill`). Chosen 2026-12-30 over grey cards with white buttons and over no cards at all. A warm grey at 40%, 60% where chosen, was there and read as olive on dark
  and as beige on light; it had taken the place of white at 8 to 14%, which is back. The faces, the backdrops and code's colours are their own.
- **The dark panel's greys are warm, all others are plain.** On dark the panel's opaque grounds, its own and a help tag's, hold a drop of honey: a chroma of about 0.01 at a hue of
  75, too little to be seen as a colour. The pages of Settings and the permissions window (`SettingsSurfacePalette.background`) held it too and hold none: under macOS's own grey groups it read as olive. On light the same drop, on a panel's whole ground, read as yellow: the ground is white, whatever the glass lets through it.
  Words stay the system's label colour and the notch island black.
- **The accent is Boltty's, not the system's** (`BolttyBrand`, off the app icon;
  [BRAND.md](BRAND.md) says where it goes). `controlAccentColor` and
  `Color.accentColor` are not used: an `NSAccentColorName` counts only while the
  person's own accent is Multicolor. It is always a fill, under black words (white
  is 1.5:1): words in it were unreadable on white, and an ink dark enough to read
  was brown and was refused. One word button takes it, the one that waits on the person (`SignalInk.press`): any other primary is
  white. `.tint` goes on the switch (`BolttySwitchStyle`), never a page: on Settings' root it turned every
  button's and menu's words yellow on white. Focus rings and text selection stay
  the person's, but for a recalled request's (*The panel*).
- **As little as possible stands on a surface** (the maintainer's rules, 2026-12-23). Words the person can act without go; what
  explains stands on the help tag; a fact is said once on a page. A command doesn't name what it stands on: in a chat's or a to-do's
  own menu it is Delete, Pin, Open, not Delete Chat. The object stays only where two things could be meant (Copy Chat, Stop Reading). One word for one thing everywhere: Allow Once, Done, Failed, Stopped,
  "limit is used up". No slogans, and a button names what it does ("Open Boltty AI", not "Let's Go"). Facts are never joined by a dot or a bar
  ("a · b"): two places, a sentence or a comma. A sign or a badge is for what is out of the ordinary, colour only for a meaning, no glow, no gradient
  and no pulse to be noticed. What opens shows that it does before the pointer comes, and choosing a thing never changes the weight of its words.
- **No borders.** A surface is told by its fill or its glass, a chosen thing by
  a flat fill; nothing is finished with a stroke or a hairline round it. The
  glass's own edge is the system's. Left on purpose: table rules, a quote's bar, the
  rule between Boltty's icon and the agents' in Settings, a keycap's hairline wherever a key is drawn,
  the Ask pointer's white edge
  (it stands on any screen), `RingedChoice`'s ring, a help tag's,
  the shell's light rim (`rimLight`), which is the glass's edge lit, not a frame, and the notch island's card
  (white at 14%): black, over a black window it had no shape.
- **Spacing**: numbers read off a mock go through `fromMock` / `fromHistoryMock`,
  snapped to the half-point grid. The shell's inset is 12, and nested corners are
  concentric (`outer = inner + inset`), in Settings too: a stage that fills its
  section stands an even `sectionGap` from every edge with the section's corner
  less that (`SettingsStageMetrics`; the section's 11 and the rows' insets, 10
  each way, read off the pixels on macOS 27, not by eye: a `Form` ignores
  `listRowInsets` across, and keeps its inset over an AppKit view that fills its row
  unless the row's top is its baseline, `fillsSettingsRow`). The composer's content stands 16 from
  its rim, measured to the ink. An open chat's words and cards stand 6 further in than the composer, 18 from the
  shell's edge (`previewContentHorizontalPadding`): on the composer's own line they read as stuck to the edge.
- **Motion**: `Motion.quick`, `.standard`, `emphasizedCurve`, `standardCurve`,
  `pressSpring`; springs as duration + bounce. The panel appears at once. A
  keystroke is answered, not animated. New clocks read `Motion.now` so
  `-boltty.slowMotion N` slows them.
- **Buttons**: every control has hover, press and disabled states; a `PaletteIconButton` is
  hovered where a click would press it (`reaches`, the window's hit test), not by its tracking
  rectangle: the lower part of a message's Copy lit nothing; the pointer is the pointing hand there
  (`wearHand`, through `BackgroundCursor`), on every button, disc, chip and word button: the arrow
  alone, as a Mac's own buttons keep it, left the panel's controls reading as not pressable;
  `PaletteIconButton`, glass discs, word buttons (`GlassPillLabelButton`,
  `BolttyWordButtonStyle`), or rows. Whatever a press does something on wears the hand: a
  view of its own adds it in `resetCursorRects` (a list row, a work row's `PaletteDisclosureButton`,
  a file row, an attachment card that opens), and in Settings and setup `.pointerStyle(.link)` (every
  button style of Boltty's, a plain button, a tile pressed by a tap, `GlassSegments`). Presses scale about the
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
  450 ms delay, instant when moving between controls. **On the first screen they stand under the panel**, in line with
  the control and with a light shadow (`helpShell`, `helpShadowInk`), under a notice where one stands: inside its 92
  they lay on the button itself and the one beside it, and on a longer draft's words. A cold one fades in and grows
  from 0.97 (`MotionPreferences.popIn`), as the selection bar does from 0.96. They stand on a dark
  grey with a light hairline round it (`helpSurface`, neutral 800, on light neutral 50, and
  `helpEdge`; `PaletteHelpBackdrop`): solid black with no edge was too
  heavy, and neutral 950 read as a hole in the card under it. The system's glass with black
  density over it was there before. A tag names the action in a word or two, title case, with its key
  ("Attach ⇧⌘A"), never a sentence about it; a line under it only where something
  is lost or refused. More than one action is a row each, its keys on the right
  (`PaletteHelpRow`): Send over a running turn is Queue ↵, Send Now ⌘↵ (where the
  agent steers) and Stop ⌘.. One line is 42 high, as the notice is, with the words 18 in
  and the keys 14; the actions stand 28 apart, as a menu's rows, and a second line 4 under
  the first. At 8 round the keys and 2 between the rows it was refused as cramped. An
  attachment card shows the panel's tag, not the system's.
- **A key is drawn one way** (`PaletteKeycapView`, `Keycap` in SwiftUI, `KeyCaps`
  in Settings — one shape): a squircle whose corner is 30% of the cap's height, a
  hairline (`keycapEdge`) round a mark of white at 40% (`keycapInk`; in secondary ink the keys outshone the action they named), a Boltty icon for ⌘ ⌥ ⌃ ⇧ ↵ ⌫ ⇥ sized by its own ink to
  weigh as a letter's capitals (by the box, ⇧ stood taller than ⌥ and ↩ beside it;
  full-height icons stood larger than the O), at any size —
  help tags, the key hints pill and the first run's keys alike. One letter is a square, as
  an icon is, and only a word is wider: M wider than ⌘ made a chord uneven. A lit cap in the filling
  pill wears `keyHintsFilledCap` and its hairline.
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
  from the next launch, so a change offers Relaunch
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
- SF Pro has no CJK glyphs: the system font's cascade
  draws them in Hiragino Sans (ja), PingFang SC (zh-Hans) or Apple SD Gothic
  Neo (ko), chosen by the app's language, inside SF Pro's line height
  (measured). Nothing in Boltty names a CJK font. IBM Plex Sans for them was tried and
  refused: it runs wider (a line of the setup card broke) and adds 24 MB or more.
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
  Open Anyway. Every release has the hardened runtime, whichever identity signs
  it, and `release.sh` refuses one without: without it `DYLD_INSERT_LIBRARIES`
  could load code into Boltty and use its microphone, screen and Automation grants. A stable identity keeps microphone, Input Monitoring and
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
  shows the Glass backdrop whatever this Mac chose). The PNGs go in
  as WebP: `cwebp -q 92 -m 6 -sharp_yuv -metadata icc`.
- **Updates** (`AppUpdater`): `GET api.github.com/repos/ruslan-enko/boltty/releases/latest`
  at launch and hourly when a day has passed, switchable in Settings. Settings › General
  shows it as one row (`UpdateStatusRow`): Boltty's icon with a badge (the accent's arrow when one is out, a spinner while it checks or
  installs, none while it is current), the state in words, the version, when it was last checked on its help tag, and the button. A newer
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
    (`AppDelegate.isHostingUnitTests`), asks Finder nothing and runs as `.accessory`. Live tests shut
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
  `lint`). CI (`.github/workflows/ci.yml`) runs the linters on Linux and the unit tests
  (which build the app in Debug) on GitHub's `xcode-27` image; a Build job of its
  own was removed, since it waited for a runner of its own and was cancelled. Its
  jobs are skipped while the repository is private. **A job cancelled after 15 minutes with
  no steps got no Mac**, which GitHub is short of (all ten red runs of December 2026):
  `rerun-without-runner.yml` runs it again, three times at most, and never one that is red by itself.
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
