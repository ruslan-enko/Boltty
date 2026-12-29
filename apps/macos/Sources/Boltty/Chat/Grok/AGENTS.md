# Grok adapter facts

Measured against the installed CLI; versions say what was measured. The rules for the
whole app are in the repository's AGENTS.md (*Adapter facts*, *Reading the CLIs' records*).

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
- A finished edit says where it stands: its `diff` content carries `_meta.details`
  (`old_string`, `old_line`, `new_string`, `new_line`, counted from 1; all 101 in 1.x's
  `updates.jsonl`, not yet recorded on 2.0), read by `ACPToolCall.diff(of:)`; an empty `old_string`
  is a new file. The update before it has the texts alone, and so has 1.x's `chat_history.jsonl`,
  so a re-read keeps the place seen live (`ConversationMessage.keepingEditPlaces`).
- Grok mints session ids (`session/new`). `session/load` replays history as
  notifications into the asking process and is **not** a read. 2.0.25 offers `resume`,
  `close` and `list` in `initialize`'s `sessionCapabilities`: `session/resume` loads with no
  replay, and `session/close` lets a session go without the process; Boltty takes each
  where offered (`sessionOffers`), for Antigravity alike; read the record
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
  `session/new` is the fallback only, because it starts MCP servers. 2.0.25 lists there one
  model, `default` named "Auto" (`acceptsUnlistedModelIds: true`; `session/new` says it runs
  `grok-4.7`), so the menu reads "Default"; 2.0.15 listed `grok-4.7` with no efforts, and `session/set_config_option reasoning_effort`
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
  in a second process, the same `ACPClient`'s apart lane (`ACPAgent.apart`; a chat whose
  mode changes is let go on one lane and loaded on the other before its next send);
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
- **Two accounts, two Groks** (`GrokAccounts`, one `AgentClient` over two `ACPClient`s). `grok` 2.x spends
  the Cursor account; 1.x, still released (`x.ai/cli/stable`, 1.0.122 on 2026-12-29), the xAI one, where X Premium and
  SuperGrok count (`_x.ai/billing`: `subscription_tier`). The xAI one lives in `~/.grok-classic` (`GROK_HOME`) with its own
  login and sessions, since 2.x clears earlier builds out of `~/.grok/downloads`. The maker's installer puts it there
  with `HOME` set to that folder, and with a bare `PATH`: it links `grok` into any writable `~/.local/bin` or
  `/usr/local/bin` on it. `grok update` under `GROK_HOME` writes to `$GROK_HOME/bin` and leaves `~/.grok` alone;
  Boltty runs it daily while that account is chosen, unless the CLI's `auto_update` is off. Chosen by
  `boltty.grokAccount` (`xai`, absent is Cursor), for new chats: a session belongs to the account
  whose record holds it, listed once by `probe` (`readOwners`), so asking reads no disk on the main actor. Cursor counts as
  signed in when `~/.grok/auth.json` has a `cursor…` login or `grok usage` answers. 1.x takes `reasoning_effort`; signed out, it initializes and lists models,
  and `session/new` says "Authentication required", so signed in is read off `auth.json`.
- Skills reach only a session: `available_commands_update` after `session/new`
  or a load lists them with `_meta.path` and `scope`, beside the CLI's own
  commands (no `_meta`; `/always-approve` among them). `initialize` names only
  its own (1.0.88), and an empty `session/new` stays in Grok's history, so the
  list is the one a chat's session sent (by folder, else the person's own
  skills): none until a Grok chat has run. `/name args` as text runs the skill;
  `chat_history.jsonl` keeps it inside `<user_query>`.
- A spent plan is no stop reason (2.0.25, measured): `session/prompt` answers JSON-RPC
  `-32003` "Rate limited", `data: {failure: "rate_limited_changeable", message: "You've hit
  your usage limit: …"}`, with no reset, while `grok usage --json` said 50.5 %. The peer keeps
  `data` (`JSONRPCPeer.Failure.reason`, `detail`) and `RateLimitHit.acp` reads it, so the turn
  fails as a limit and the agent counts as spent; read as a transport error, the chat was a
  plain failure and an `.idle` after it hid even that.
- **`usedPercent` is not to be believed on Grok 2's Free plan.** Grok 2 spends the Cursor
  account it signs in to (`grok models`: "logged in with cursor.com"; `auth.json`'s
  `cursor::session`), not the xAI plan of 1.x. Every turn was refused at 50.5 % in one period and at
  50.0 % in the next (2.0.25, 2.0.30; `~/.grok/logs/unified.jsonl` has the refusals). So a
  refusal that says "usage limit" (`RateLimitHit.usesUpPlan`) outweighs the reading:
  `PlanRefusal` shows the plan's one window as used up until its reset, another plan's name
  (the window's, or `AgentUsage.plan`: X Premium and SuperGrok both call theirs weekly), or a turn that is answered, and is kept in `plan-refusals.json` over a relaunch.
