# Claude Code adapter facts

Measured against the installed CLI; versions say what was measured. The rules for the
whole app are in the repository's AGENTS.md (*Adapter facts*, *Reading the CLIs' records*).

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
- An edit's place in the file is in its result, not its call (2.1.321–2.1.352, measured):
  `toolUseResult` (live, `tool_use_result`) of `Edit` holds `structuredPatch`, hunks of
  `oldStart`, `oldLines`, `newStart`, `newLines` and `lines` (" ", "+", "-", three of context);
  of `Write`, `type` `update` with the same, or `create` with an empty one and the `content`.
  Boltty's diff is that one once the result is in (`ClaudeCodeFrames.patch`).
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
- Read-only chats run with `--tools Read,Glob,Grep,WebSearch` and
  `--allowedTools WebSearch` (variadic flags: another flag must follow each).
  Never WebFetch: a read-only chat refuses every permission, so a fetch would be
  allowed up front, and a planted instruction could send what was read anywhere.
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
  with the last model used; with it, on that one (2.1.319). Effort goes the same way:
  `apply_flag_settings {settings: {effortLevel}}` changes `get_settings`' effort at once,
  and the next turn thinks to it (20–30 thinking tokens at high, 0 after low; 2.1.346).
  Back to the default effort, and the read-only tools, are launch flags: the process is let
  go and resumed, 0.3 s.
- `--resume <id>` from another folder goes on in that conversation, working in
  the new folder; the record stays in the first folder's project file, its `cwd`
  changing from then on (2.1.322). So a folder change lets the process go too.
- `generate_session_title {description}` on the control channel answers `{title}` in the
  description's language (Ukrainian came back Ukrainian), 1–2.5 s, and does not do what the
  words ask (2.1.346). It needs no turn, so a throwaway process answers it as well as the
  chat's own. Fast mode is not offered to an SDK host (`fast_mode_state: off`,
  `sdk_opt_in_required`). The control table also holds `set_cwd {path}` (answers
  `needs_trust` for an untrusted folder), `get_session_cost`, `get_plan`, `get_settings`.
