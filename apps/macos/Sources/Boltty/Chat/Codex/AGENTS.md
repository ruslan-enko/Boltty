# Codex adapter facts

Measured against the installed CLI; versions say what was measured. The rules for the
whole app are in the repository's AGENTS.md (*Adapter facts*, *Reading the CLIs' records*).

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
  processes ("Sender process is not authenticated" to any other MCP client). The ChatGPT app writes
  `notify = [SkyComputerUseClient, "turn-ended"]` into `config.toml`; run under Boltty
  after each turn it asked macOS to let Boltty control "Codex Computer Use", so Boltty's
  app-server starts with `-c notify=[]` when that is the hook (`appServerArguments`; the
  person's own hook stays). Codex's own Computer Use is never offered in Boltty: the
  app-server starts with `-c plugins.<id>.enabled=false` for `computer-use@openai-bundled`
  and `unified-computer-use@openai-bundled` (which brings a `cua_repl` server), and
  `mcp_servers.computer-use.enabled=false` only where the config has that table: naming a
  server it lacks makes one with no command and the app-server exits. Quoted keys
  (`plugins."…"`) change nothing (0.175, measured).
- `item/permissions/requestApproval` is granted only by sending the asked
  `permissions` back; an empty object grants nothing. The card shows them.
- `item/tool/requestUserInput` is a real multiple-choice question; the answer
  maps question id to the option's `label`.
- `request_user_input_async` (0.178, offered on gpt-6-luna, not on gpt-5.6-luna) asks
  without waiting: no server request, an `agentMessage` with `delivery: "async"` and
  `questions [{title, options?: [String]}]` whose `text` lists them as markdown; the rollout
  files the same item (`AgentMessage`) under `item_completed`. The turn goes on and the
  answer is the next user message, so it is a late question card from the start
  (`CodexMapper.asyncQuestions`, `askWithoutWaiting`): words always count as an answer
  (0.179, measured).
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
  `turn/start` asks for them with `summary: "auto"` (0.179's `ReasoningSummary`: `auto`,
  `concise`, `detailed`, `none`): without it a thought came empty and the working line
  said only "Thinking".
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
- 0.179's schema (`--experimental`) has an `imageGeneration` item (`savedPath`,
  `revisedPrompt`, `status`, `failure`; `image_generation` is stable and on): the live chat
  shows it as a row whose picture is a file card (`AgentActivity.made`). Its rollout form is
  not measured: asked for a picture on a free plan, Codex went to its `imagegen` skill and
  Runway instead, so the rollout reader takes an `ImageGeneration` item with either spelling
  (`savedPath` or `saved_path`) until a recorded one says which. Also in 0.179, unused:
  `thread/name/updated`, `model/rerouted` (`highRiskCyberActivity`),
  `thread/approveGuardianDeniedAction` and `guardianWarning`, `thread/goal/*`,
  `thread/queue/*`, `thread/settings/update`, `turn/settings/update`, `account/rateLimits/read`'s
  `rateLimitsByLimitId` and `rateLimitResetCredits`; `serviceTiers` is empty on a free plan.
