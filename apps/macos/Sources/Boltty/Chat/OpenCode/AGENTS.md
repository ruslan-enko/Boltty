# OpenCode adapter facts

Measured against the installed CLI; versions say what was measured. The rules for the
whole app are in the repository's AGENTS.md (*Adapter facts*, *Reading the CLIs' records*).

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
- The first prompt in a folder waits until OpenCode has started that folder, its plugins'
  `setup()` included (2.6.7): one waiting on a server that was off held `POST …/prompt` 75 s,
  past Boltty's 30 s, and the message was never recorded (404).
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
  The first read of a folder the server has not opened answers with none, then some,
  and all 0.3 s later (2.6.6), so it is read until two answers agree and none is kept.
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
- A finished `edit` carries its patch, with the file's own line numbers, at
  `metadata.files[].patch` (2.6.6; the older `part` table at `metadata.diff`), read by
  `OpenCodeMapper.diff(in:)`. 1 218 of 1 234 had one; a `write` never does, and its lines are the
  file's.
- `session.tool.called` names no tool, only `input.started` before it does (the recording in
  `Fixtures/opencode-commands.json`; 2.6.6), so a live call is told by its input: `command` is a shell,
  a file with `content` a write (`OpenCodeMapper.toolName`). Untold, a write counted no lines until a re-read.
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
- A reconnect re-reads every attached chat: `/history`, which once said what was missed,
  is gone (404), and so are `/api/session/{id}/question` and its replies (2.6.4): questions
  are forms only, and Boltty speaks no route of 1.18's questions.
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
- 2.6.4 (measured): `GET /api/experimental/session/{id}/context/usage` gives the chat's
  context: `window.measured` of `window.limit` after a step, 0 after a compaction until the
  next one, then `estimatedTotal` stands in (`AgentContextUsage.openCode`). `POST
  /api/session/{id}/compact {}` queues a summary that steers in ahead of queued words
  (`session.compaction.started` / `delta` / `ended`); the record files it as a message of
  type `compaction` with its `summary`, read as the Compacted row. Not used yet: `POST
  …/command {name, text}`, `PATCH|DELETE …/inbox/{id}` (change or drop a queued item),
  `GET …/diff` (per-turn diffs), `POST …/background`.
