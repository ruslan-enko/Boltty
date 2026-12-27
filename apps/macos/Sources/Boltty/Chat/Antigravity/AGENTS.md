# Antigravity adapter facts

Measured against the installed CLI; versions say what was measured. The rules for the
whole app are in the repository's AGENTS.md (*Adapter facts*, *Reading the CLIs' records*).

Measured on agy 1.5.18 over `agy acp` (`AntigravityClient.make()`: `ACPAgent.antigravity`, whose
version, models, limits, skills and chat names are its CLI's one-shot commands, `ACPAgent.Reads`,
in one `ACPClient` whose apart lane is the second process;
`AntigravityTranscript`). Print mode with a hook of Boltty's own was used before; it
could not ask, so Boltty decided every call.

- ACP as Grok's: `session/new` mints the id (the conversation's), `session/load`
  resumes, in another folder too, `session/prompt` runs a turn, `session/cancel` stops.
  Pictures go as `image` blocks (`promptCapabilities.image: true`).
- Modes are `session/set_mode` per session: `default`, `accept-edits`, `auto` ("Approve
  edits and safe commands; ask before irreversible actions"; it ran `rm` and `curl`
  unasked, in its sandbox with no network), `plan`. Skip Permissions is the launch flag
  `--dangerously-skip-permissions`, for the whole process, so those chats run in a second
  one (`ACPAgent.apart`, a lane of the same `ACPClient`).
- It asks with `session/request_permission`: Allow / Deny only, so no "Always Allow".
  It asks so before every MCP call too (`call_mcp_tool`, `ServerName` and `ToolName` in its
  record).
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
- Edits come with a `diff` in `tool_call_update`: old and new text, no line numbers. The record has
  them, in what the model read back (140.2.1; `AntigravityTranscript.diff`). Two sets of tools are
  in use: `replace_file_content` (`TargetFile`, `TargetContent`, `ReplacementContent`) answers with a
  patch between `[diff_block_start]` and `[diff_block_end]`; `edit_file` (`Path`, `Target`,
  `Replacement`, or `Edits` of them) says "Made 1 replacement in … starting at line 136", and for
  several edits no place at all. `write_to_file` (`CodeContent`) and `write_file` (`Content`) say
  "Created file". A plan file is its card's, never a changed file.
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
- **`agy -p` opens the browser to sign in**, `/usage` and `/skills` too (1.6.4): at once when
  signed out, and 15 s in when its token has run out and the network is down, though the person is
  signed in. So each is asked only after `agy login --status` (0.3 s, exit 0 signed in, 1 not,
  never a browser) and is ended at 12 s (`AntigravityClient.answer`, `askDeadline`). `agy models`
  signed out exits 1, and `agy acp` answers `session/new` with -32000 "Authentication required";
  neither opens a browser. A chat's name goes by `-p` as well, but only once `agy models` has answered.
- The record is the same SQLite `conversations/<id>.db`, in WAL: open `mode=ro`
  while `agy` runs, `immutable=1` after it exits.
- Steps are protobuf without a schema (`ProtoFields`): `step_type` 14 is the
  person (text 19.2), 15 the reply (text 20.1, thinking 20.3 never shown, calls
  20.7), 17 an error (24.3.1), 132 a call's run (1.5.21; why it failed at 31.2);
  status 7 refused/failed, 6 cut off, 3 done; call id 5.4.1,
  time 5.1; 101 is scaffolding. Usage: tokens at 5.9 (2 in, 3 out, 5 cached),
  model at 5.9.1.
- 1.6.1 (measured): `initialize` offers `sessionCapabilities` `resume`, `close`, `load`, `list`,
  `additionalDirectories` and `fork`. `session/fork {sessionId, cwd, mcpServers}` answers a new
  id whose `.db` holds the source's steps, from a cold process too; it takes no point, so
  Antigravity declares `.forkingAtEnd`: a fork from the last answer is made at once, before the
  source can go on, and a fork from an earlier turn is carried.
  `session/resume` replays nothing. `session/prompt` answers `usage` (tokens) and the last
  `usage_update` carries `_meta.antigravity.turnUsage`. Models are `gemini-helium` and
  `gemini-4-hydrogen`, `thought_level` gains `xhigh` ("Extra"), all read live. 1.6.1 fixed
  resume and load in another `cwd` still running commands in the first folder.
