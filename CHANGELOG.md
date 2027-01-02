# Changelog

What changed from release to release. The newest is at the top.

## Unreleased

- Ask about something on the screen with one click: open Boltty AI, hold ⌘ and point. What a click will take stands out,
  a row, a list, an image or a whole window, and the agent's face beside the pointer names it. Scroll up to take more.
  Dragging across an area works as before.
- A chat's model is chosen in the menu itself, however many there are: the models of the provider in use come first, and
  the other providers open at the side. Each model wears the mark of the company that made it.
- What is selected on the screen has no frame: it stays lit while the rest dims. The marks at its corners are gone.

## 0.31.0

- The film at the first launch shows the glowing faces and the new colours, and its music plays through as one piece.
- A chat's words and cards stand a little further from the panel's edges.
- The model's menu in a chat is four short rows, Model, Effort, Mode and Continue In. Each says what is chosen and opens
  its list at the side, so nothing is cut off by the screen's foot.
- In a chat the menus of the model, the folder and the branch open upward.
- On the first screen a button's tag stands under the panel. It used to cover the button it was about and the one
  beside it.
- A button's tag has more room round its words and keys, and between its actions. A key with one letter is a square,
  as the rest are.
- Menus show their pictures again on macOS 27: how much effort, what a mode lets through, the agents' faces, and the
  apps in Open With.

## 0.30.0

- New colours in both themes. A card is white glass on light and pale glass on dark, so it no longer looks beige or
  brown over your desktop, and its words are plain black or white. What waits for you is Boltty's yellow: the button
  to press, the badge on a face and a limit's countdown.
- Work is blue on both themes, and a plan's limit goes from green to yellow with no olive between. Settings is a
  plain grey on the dark theme.
- Glass is glass on the light theme again: the desktop shows through the whole panel, most at its foot,
  with enough white under the words to read them over anything. Since 0.29.0 it looked the same as Solid.
- The faces glow: a full colour at the top runs to a light foot, and the edge is soft. Fluffy is in the
  same light.
- Two new gradients, Mint and Watermelon. Grok wears Mint unless you chose its face yourself.
- The faces' shapes are named in your language: Daisy, Sausage, Dumpling, Bun and Onigiri. The hexagon
  is Boltty.
- Sunrise is a clear morning: a blue sky over peach light.
- The chat list is a to-do list the agents work through: Active, Up Next and Chats, in place of Now,
  Chats and Automations.
- + on Active and Up Next (⌘N) writes a to-do on a line at the top, and it is added the moment you choose when: Now,
  Later, or a day and time, once or again and again. It picks the agent by itself, or you do.
- A to-do whose time comes while its agent's limit is used up says what it waits for and starts once it can. One whose
  folder is gone says so, with Choose Folder… to go on in another.
- A finished to-do stays on Active until you tick it off, with its box or Space, and Keep Chats leaves it alone until
  then. One that repeats says when it is back. Your automations are on Up Next as to-dos that repeat.
- Pausing a to-do is in its right click now, with Edit, Start and Delete.
- Group chats, on a page of their own: several agents in one chat, each with its own task. Type @ and a name, then what
  that agent is to do, and name another for the next task: they work at the same time, and you see who does what.
- Write to a group with no name and one agent divides the work among them, and you get one answer. Add Agent, in a
  chat's menu, makes a group of the chat you have. In a new group press a face to take it on or off.
- A question in the list takes one row, with its button beside it, so more of your chats are in sight.
- Opened, a turn at work says how long it has worked and no longer repeats the step under it.
- Search in Settings finds the setting itself, not only its page, and opens the page at it. ⌘F goes to the search.
- Settings › Agents offers only the agents on this Mac for new chats.
- Shorter words everywhere: menus say Delete, Pin, Fork and Open, and notes in Settings and setup say the same in a
  line. Setup says how large a voice is right beside its circle.
- Clearer icons: a video, the keyboard, the bolt and the turning arrows are drawn again, and the small arrows that
  open things are one size. Check with Another Agent is a magnifier now, since the eye is Quick Look, and Show Agents
  by the Notch has an icon of its own.
- A picture's name and the buttons under it stand on dark capsules, clear of the chat behind them, and More (⋯) stands
  in a card's corner, apart from its answers.
- Grok can run on your xAI account again. The new Grok spends a Cursor account's limit; Settings › Agents ›
  Grok shows both, each with what is left, and the one you choose takes new chats. For xAI Boltty installs
  the earlier Grok beside yours, and `grok` in a terminal stays as it was.
- A Grok chat keeps the account it began on, with its models, commands and limit, and one account's used-up limit does
  not hold back the other. Settings says when an account is signed out, and why one can't be used.
- Once Grok refuses a turn because its limit is used up, Boltty shows the limit as used up until it resets.
  Grok itself went on reporting half of it left, so new chats kept going to it.
- A TypeScript file an agent changed is among its changes; it stood there as a video.
- A file OpenCode writes shows how many lines it added at once; it said +0 −0 until the chat was read again.
- Quitting in Boltty's first seconds no longer hangs when OpenCode is on.
- Boltty no longer hangs while macOS waits for your answer about Finder.
- An agent's face in Settings stays whole as it hops. The top of its head was cut flat.

## 0.29.1

- The film at the first launch is set in SF Pro, as the rest of Boltty is.

## 0.29.0

- Tab picks the next agent on the first screen and in the chat beside an area; ⇧Tab did before.
- Everything in the panel can be reached without the mouse. In a chat and in the list Tab goes
  round it, on the first screen ⇧Tab does. The arrows walk
  the chat's buttons, links, files and steps, Return or Space presses, Escape goes back to your
  words. Page Up and Page Down scroll the chat.
- ⌘K begins with what is chosen: a link, a file, a step of the plan, the answer. Ask About the
  Screen… is there too, with a list of your windows.
- One agent can check another's work. The eye under an answer that changed files, or Check With in
  its menu, gives the turn to another agent, which reads and changes nothing. Its verdict
  stands at the end of your chat, and one press sends the problems back to be fixed.
- ⌘⌫ deletes the chosen chat in the list and ⌘Z brings it back. ⇧⌘C copies the last answer.
- Return presses the bright button on a failure's card.
- A list that opens under a resting pointer no longer takes the choice from the first row.
- In Settings and setup, segments take the arrow keys and tiles take Space.
- An agent's face shows how its chat is going: it thinks at work, worries when it needs you, is
  glad when it is done, sad when it failed and asleep while a limit runs out. In the list, by the
  notch and in Settings alike.
- Boltty has a face of its own, the icon's yellow hexagon: it takes you through setup and stands
  beside whatever Boltty itself has to say.
- The dark theme's greys are warmer, in the panel and in Settings.
- Every button with a word on it has one shape, and titles are lighter: size and room set them apart, not weight.
- One sunrise everywhere: behind Settings' samples, in the installer and in the launch film, which
  is new, soundtrack and all, and shows Boltty as it is now.
- An open chat has one face, and it goes where the news is: into the line that says what the agent
  does, onto the card that asks you, back beside the name.
- Allow Once is bright orange, so the button to press is the first thing you see.
- With nothing waiting, the agents sleep on the Now page. In setup an agent you do not have sleeps
  until you install it.
- An area of the screen is marked by four round corners in the agent's colours.
- An agent's page in Settings opens with its face, large.
- What a chat tells you is a card with one colour, dark on the dark theme and pale on the light one: a permission, a
  question, a plan, a failure, a used-up limit, a queued message, work in the background. Most
  are one line with their buttons beside the words.
- The dark theme is darker, and what is behind the panel shows through the glass toward its
  foot.
- A used-up limit shows how much of the wait is left as a row of ticks, with the time beside
  its buttons.
- A ring stands only where something is measured, and a face wears a sign only when its chat
  asks, failed or is done.
- Fewer words everywhere: a row says one thing once, a failure says what to do and no more,
  and each thing has one name. Folders, steps and changed files show that they open before
  you point at them.
- The meters of a plan's limits no longer shine or pulse.
- The face by the notch is a small island now, as on an iPhone. While an agent works it is a
  drop no larger than a menu bar icon, with a ring round its face that shows how much of its
  plan is done. The ring turns orange when a chat waits for you, green when it is done, red
  when it failed.
- When a chat is done or needs you, the drop runs into the notch and the notch grows into a
  card. A command you can read whole is allowed or denied right there, a short question is
  answered there, and a used-up plan counts down to its reset.
- Resting the pointer on the notch opens it: the plan, how much of the limit and the context
  is left, and what the agent does now. Several chats stand as a ring each. A press opens
  the chat. On a Mac with no notch it stands in the middle of the menu bar.
- It keeps out of the way: the pointer in the menu bar sends it into the notch, and a card
  stands for five seconds and never comes up under the pointer.
- Settings › General › While Agents Work switches it off.
- The Automations page shows each automation in its agent's ring: how long until it runs
  again, how far it is while it works, and what it said the last time. What asks or failed
  stands first. The arrow keys walk the page, Return opens the chat, and Space switches an
  automation off or on.
- Ready-made automations are tiles on that page: a name, when it runs, and a plus.
- One colour means one thing everywhere: blue works, orange needs you, green is done, red
  failed. The colours are chosen for the light and the dark theme apart.
- The list's tabs say what is new before you open them: how many chats want you, and how
  soon the next automation runs.
- At the foot of the list stands every agent in a ring of how much of its limit is left; the
  numbers are on its help tag. Settings and the composer show what is left, too. A limit's
  colour runs from green through yellow and orange to red as it is used.
- The menu bar's menu says what goes on: the chats that ask, work or are done, each with a
  mark of its state, and when the next automation runs. It opens Boltty AI and switches the agents by
  the notch. The limits are no longer in it.
- A chat started right after Boltty opens shows its steps and its end at once. Before, they
  waited until every agent's list of models had been read.
- A message that never reached the agent is back in the composer, as its card says, and Retry
  can be pressed again when a second try fails the same way.
- Boltty no longer opens Antigravity's sign-in page in the browser by itself. It did when it
  read the plan's limits while you were signed out or the network was down.
- An agent switched off in Settings › Agents is no longer asked for its limits.
- The light panel is white down to its foot. Before, a warm desktop showed through it and
  turned the chat's foot cream.
- The panel's shadow falls under it, and there is no dark line round the light panel.
- Boltty is set in SF Pro, the font the rest of the Mac is in, and emphasis in an answer is a
  real italic. Words that are both bold and italic keep their weight.
- The app icons are drawn anew: flat and in one colour, like Boltty's own. Each agent you
  have switched on has one, in its face's shape and colour, and it changes by itself when
  you give the agent another face.
- A chosen icon is worn everywhere: the Dock, Finder, Spotlight and, after you next log
  in, notifications. It follows the Mac's icon style, clear and tinted too.
- The faces have new names. Shapes: Romashka, Kovbaska, Halushka, Boltyk, Pampuh and Onigiri.
  Gradients: Sunrise, Citrus, Candy, Paprika, Blueberry and Grape. Finishes: Smooth and Fluffy.
- On Auto, the panel follows the Mac as it turns dark or light: no bright line along its
  top and foot, and no light boxes under white words in permission and failure cards.

## 0.28.0

- Boltty has a light theme. Settings › General › Appearance › Theme has Light, Dark and
  Auto, which follows the Mac and is what Boltty starts with. The panel, its menus and
  Settings change at once, and the Sky and Space backdrops have a daylight of their own.
- An agent's work reads as plain lines: one for a run of it, opening to a line per step,
  and only a step you open is a card. A finished turn folds to its answer under "Worked
  for 41s".
- An edit shows its changed lines with the file's own line numbers.
- The files a turn changed stand in one card, with Undo and View Changes.
- A command's output is cut to its last lines, where the result or the error is.
- The panel wears one glass in every state. There is a new Solid backdrop, and Standard
  is now called Glass.
- Settings no longer names an agent whose plan is used up as the one that takes the next
  chat, and going on in another agent stops the old one's background work showing.

## 0.27.0

- The chat list has three pages: **Now**, with what waits for you, works or has just
  finished; **Chats**, grouped by the folder each works in; and **Automations**, each
  with its switch. A permission or a short question can be answered from Now.
- Folders in the list fold, sort by most chats, name or latest activity, and start a
  new chat there.
- A running turn is one line saying what the agent does now; a press, or ⌃O, opens its
  steps. A finished turn folds into one line, "Worked 42s · 9 steps", over the answer.
- A step opens to its command and output or its changed lines, with Ask About This Step
  and Copy Output.
- The agent's plan stands under the running line: drop a step, move it, or add a note,
  and the agent is told.
- Cards in a chat are all built one way, and a question shows its keys as keycaps.
- A long chat opens at once, on its last page.
- OpenCode's skills are all listed the first time a folder is opened.
- Messages say what to do next in plainer words. The Black backdrop is gone.

## 0.26.0

- While an agent works, its light runs across the working line, and a press opens the
  line to what it is doing: its thoughts, the commands it ran and the one running.
- Codex says what it is thinking, and the summary of a turn's changes shows the lines
  removed in red beside those added.
- Ask Boltty answers in a small chat beside the area you selected, already listening,
  and the rest of the screen stays still while it is open.
- ⌘K lists what can be done in the panel, and + opens Add to Message: files, an area of
  the screen, or a chat.
- A used-up plan is recognised for every agent, so the next chat goes to one with plan left.
- Antigravity forks a chat from its last answer; Claude Code names chats in their own language.
- Models in the Menu and Boltty's own Computer Use are gone.

## 0.25.0

- The menu bar's menu is your plan limits, Check for Updates, Settings and Quit.
  Each limit is a small ring with how much is used and the time left until it resets.
- In a repository the branch stands beside the folder on a chip of its own; its menu
  asks the chat's agent to switch branch, or copies the branch's name.
- Settings › Shortcuts shows one group of keys at a time, each key drawn as a keycap,
  and Privacy is a page of its own.

## 0.24.0

- A chat can be pinned from its right click: pinned chats stand in a group of their
  own over the days, in the order pinned, and Keep chats never moves one to the Trash.
  Show in Finder leaves the chat's menu; the folder chip still has it.
- The usage ring is one unbroken stroke, so it no longer reads as a spinner, and the
  composer's controls rest brighter.
- Send stays quiet while a card waits on an empty composer, and "Always Allow" says
  what it applies to in one sentence.
- A tab's badge is its blue count alone, and the limits capsule on All leads with the
  face of the agent the next chat goes to.
- Ask Boltty's "⏎ Ask" fills as a pill of its own, and VoiceOver says it is about to ask.
- The open chat's name is larger.

## 0.23.1

- A failure card reads as a Mac's alert: its mark, the sentence, the agent's own
  words under it and the buttons, with nothing to open. Red and orange are as vivid
  as the accent.
- Code in an answer is coloured by its keywords and calls, and a command's output by
  its errors, warnings and passes.
- Work left running after a turn is a row per task, each with its own Stop.
- The panel's glass has a soft light rim at the top and the foot, fading down the
  sides.

## 0.23.0

**Automations**
- A chat can repeat: Repeat ▸ on a chat, on a question or under the open chat's
  name runs its request again every day, every weekday, every week or every
  hour, at the time you choose. Each run is a new chat with the same agent,
  model, mode and folder.
- Settings › Automations lists every repeating chat. A run missed while the Mac
  slept goes once on waking, and a gone folder or three failures in a row pause
  it.

**What a turn changed**
- A turn that changed files ends in one summary: how many files, the lines
  added and removed, and each file opening to its lines. ⌘-click opens a file in
  its editor at the change.
- Undo Changes from Here… stands on each question whose turn changed files.

**Finding and moving**
- ⌘F finds in the open chat, and ⌥↑ ⌥↓ go from question to question.
- A chat is renamed with a double-click on its name, or Rename on its row.
- A question asked after a pause shows its time above it.
- `@` lists Boltty's own chats too: chosen, the chat goes to the agent as
  context.

**Background work**
- Commands and agents left running after a turn (Claude Code, Codex, OpenCode)
  show at the chat's end and can be stopped.
- An agent's to-do list leads the working line: "2 of 5 · Running npm test".

**Also**
- Icons are drawn anew: a lighter stroke, and round and square ones of one weight.
- Word buttons are Boltty's own, white for the one that answers.
- A turn cut off because Boltty quit says so, and Retry goes on from there.
- A scroll of your own during a reply is no longer pulled back to the end.

## 0.22.0

**Changing agent**
- Continue In, and Ask <agent> or Choose Agent… on a failure, switch the chat
  itself to another agent instead of making a second chat. "Continued in
  <agent>" marks where the answers change hands, and an unanswered or cut-off
  request goes to the new agent at once.
- The new agent gets the chat so far: the first request always, each command
  with its exit code and the end of its output, and the latest to-do list.
  Codex takes it as messages of its own.
- A spent plan with a known reset offers Continue at <time>: the chat goes on
  by itself then, across a relaunch too.

**Chats**
- A reply grows in one piece as it is written.
- Edit keeps a question's attachments.
- Plan limits are read again only for the agent whose turn ended.

## 0.21.0

**Grok**
- Works with Grok 2: chats keep their history after a relaunch, Show All Output
  and chat names read its new record, and limits come from `grok usage`.
- Grok 2 has no reasoning levels, so none are offered for it.

**Failures**
- A failed turn says why when the cause is plain: signed out, servers busy, no
  network, the CLI stopped.
- A spent plan offers Ask <agent> when another agent has room; a signed-out
  agent offers Copy Command.
- Errors wear two colours of their own: red for something broken, orange for
  something waiting.

**Chats**
- The working line glides away at a turn's end, and a queued request flies up
  from its slot.
- A quote card is as wide as its words.
- Cards fade in and out; buttons press and swap their glyphs more gently.
- Resizing the panel gives a little past its limits and ticks there.

**Ask Boltty**
- With "Questions can be typed" on, a question about a region can be typed.

## 0.20.4

**Ask Boltty**
- Under the hood: who answers, the steps and the frozen screen each have one
  home, so Ask Boltty behaves as before and is easier to keep right.

## 0.20.3

**Notifications**
- A banner is titled as the chat's row is, without Boltty's paths, and leaves
  Notification Center once the chat is opened or deleted.
- A failure marks the chat unread; a Stop you asked for says nothing.
- A reply typed into a banner while a card waits goes to the chat's composer.

**Chats**
- Stop is asked for once: the Send slot says Stopping… until the turn ends.
- An answer sent from a card holds its buttons, so it is not sent twice.
- Show All Output says Reading Output… while it reads.
- The speaker turns into Stop while an answer is read aloud.

**Settings**
- Copy Command says Copied.
- The voice being played can be stopped from its circle.

## 0.20.2

**What the agent ran**
- A command's row shows what was run over its output, with its exit code and
  how long it took, for every agent; a failed one ends its line with the error.
- A cut output offers Show All Output, read again from the agent's own record.
- While a command runs, its last lines of output stand under the working line.
- Retries and servers that did not start are said on the working line.
- A subagent is one row with its steps and what it found (Claude Code, Codex).
- Output is cleaned of terminal colour codes.

**Chats**
- Edit (a pencil beside a question) goes on in a new chat from before that
  question, its words in the composer; Try Again asks the last question again.

**Ask Boltty**
- While it works, the last two steps done stand under what it is doing.

**Also**
- The chat list's tab names sit at one height.

## 0.20.1

- Help tags in the panel name the action and its key, in a word or two
  ("Attach ⇧⌘A"), in place of a sentence.
- Send over a running turn lists what it can do: Queue ↵, Send Now ⌘↵ where the
  agent takes words mid-turn, and Stop ⌘..
- An attachment card's tag is the panel's own, like every button's.

## 0.20.0

**What the agent changed**
- An edit says "+3 −1" after its words and opens to the lines it changed, two of
  context round each, for every agent.
- An agent's to-do list is a checklist in the chat (Codex, Grok, OpenCode,
  Antigravity).

**Questions**
- Claude Code's multiple-choice questions are asked on a card, as the other
  agents' are.
- Return with nothing chosen says so under the card; a second press shakes it.
- A card the agent still waits on no longer goes away when a chat is read again.

**Files**
- A file opened over the panel has Open in its app and Show in Finder under it.
- A file's right click, wherever it stands, is Quick Look, Open in…, Open With,
  Show in Finder and Copy Path.

**Antigravity**
- A spent quota fails the turn as a limit, with when it comes back, rather than
  standing as the answer. Its newer builds' permission asks are answered.
- The composer's ring shows the chat's context.

**Also**
- Streamed words fade in as they come, more slowly.
- An installed copy shows its new icon in Finder and the Dock at once.

## 0.19.2

- Nothing new to see: the code keeps only the comments that say why.

## 0.19.1

- A new app icon: Boltty's yellow hexagon with a happy face, leaning in from the
  corner.
- The menu bar's Limits set every agent's name in the same weight.

## 0.19.0

**Side chats**
- Select words in an answer and a bar comes over them: Start a Side Chat goes on
  from that answer in a new chat with the words quoted, Quote puts them in this
  chat's composer, and the microphone quotes them and starts dictating.
- A quote is a wide card over the words, as other attachments are, never a `>` in
  them, and stays a card in the chat once sent.

**Fork into another agent**
- Fork Chat In and Fork from Here In carry a chat to any other ready agent, with
  what was said so far. A last request nobody answered waits in the new chat's
  composer.

**What you asked before**
- ↑ in an empty field brings back what you asked, as Spotlight does: on the first
  screen what was sent from it, kept when its chat is deleted, and in a chat that
  chat's own. It comes back selected on a faint ground, and Return sends it again.
  Clear History forgets the first screen's list.

**Thinking**
- What the agent thinks is a row of its work, titled by its heading or first line
  and opened to the rest. While it thinks, the working line says what about.

**Limits**
- Each agent's limits are on its own page in Settings, in place of the Usage page.
- The menu bar's Limits are narrower, with no faces and every percentage shown. An
  agent still being read stands as an empty meter that fills as its reading comes.

**Composer and chat**
- A second Return while a turn runs adds to the waiting message instead of
  replacing it, and pictures wait with it.
- A free model's used-up allowance says so and offers Choose Model.
- Grok's live reply no longer stands above its question or repeats itself.

**App icon**
- The agents' icons have a soft glow and the edge light Boltty's own has, choosing
  Boltty's own icon again really brings it back, and the choices are named by the
  face's shape. Daybreak is brighter.

## 0.18.0

**App icon**
- Settings › General › Appearance chooses Boltty's icon: its own, or any of the
  five agents' faces, drawn by Boltty from the face chosen for that agent: happy,
  leaning in from the corner. Light or dark follows the system's icon style, and
  Finder and the Dock show it too.

**Limits**
- Limit meters grow to their reading as they appear, with a light run along them;
  from 80% the end of the fill glows. The fill no longer fades out at its end.
- A limit whose reset has passed reads empty at once and is read again, and a slow
  agent no longer holds up the others' limits. The composer's ring keeps its place
  while the first reading comes in, and the list's capsule counts down each minute.

**Settings**
- Updates are one row: Boltty's icon with a badge, the state in words, the version
  and when it was last checked.

**Composer**
- A card's × sits on its corner's curve, and Backspace on the first screen no
  longer takes a card.

## 0.17.0

**Plan**
- Planning is one of each agent's own modes, chosen in the model chip's menu or
  with ⇧Tab in a chat, where its CLI puts it: after Accept Edits for Claude Code,
  after Auto for Antigravity, last for Codex and Grok, and OpenCode's Plan agent.
  Boltty's own Plan First and `/plan` are gone.
- The plan card offers the answers its CLI offers (Claude Code's auto mode,
  manual approval or keep planning; Codex's implement or stay in plan mode;
  Grok's approve, request changes or quit; Antigravity's Proceed). Only an
  approval leaves plan mode.

**Lighter on the Mac**
- An agent's process goes after 10 minutes at rest and comes back with the next
  message, so a quiet Claude Code chat no longer holds ~250 MB until Boltty quits.
- Only recent chats are read at launch; older ones are read when opened.
  Transcripts keep only what is shown, and the face at rest draws less often.

**Interface**
- Keys look the same everywhere: round glass keycaps, as in Ask Boltty's hints,
  on help tags and in setup.
- Copying shows a check for the same moment everywhere.
- Setup and the permissions window show an allowed permission the same way, with
  a check.

**Chat list and limits**
- Each agent's tab carries a badge with its unread or waiting chats, or a dot
  while one of them works.
- The limits capsule under the list says how much is used and when it comes back
  ("33% · 22d 2h"); its help tag lists every window's reset. The tray's Limits
  rows say when each window resets.

## 0.15.0

**Permissions**
- Each agent's permission modes are its own, in its CLI's words and order:
  Claude Code Ask · Accept Edits · Auto · Bypass Permissions; Codex Ask for
  Approval · Approve for Me · Full Access; Grok Ask · Auto-review · Always
  Approve; Antigravity Default · Skip Permissions. Boltty's own Auto Mode, which
  judged commands itself, is gone.
- The mode is chosen on each agent's page in Settings › Agents, and switched
  per chat in the model chip's menu or with ⇧Tab in an open chat; a mode other
  than the first shows on the chip.
- "Always Allow" saves the rule where the CLI itself chooses, and says where.

**Antigravity**
- Antigravity runs over `agy acp`: it asks before commands and edits itself,
  takes pictures directly, and its plan becomes the plan card.

**Settings**
- Usage shows plan limits only; Activity is gone.

## 0.14.0

**Menu bar**
- One click on Boltty's mark opens one menu: plan limits at the top, then
  Boltty AI, your chats, updates, Settings and Quit. Each agent with limits is
  one line, with its face and a meter for each plan window; agents with nothing
  to show are left out.

**Plan limits**
- Every plan meter is split into segments, one per hour or day of the window
  (five for the 5-hour limit, seven for the week), and its fill fades out
  softly. The ring in the composer is drawn in arcs, and the bars under the chat
  list are thicker.

**Settings**
- Activity in Usage shows this week in Boltty: how many chats, and each day's
  chats as a stack of the agents' faces. It no longer counts every CLI's
  history on the Mac.
- Explanations under most settings are gone; what remains says something has
  gone wrong, needs you, or has a cost.

## 0.13.1

**Boltty AI**
- In the `@` list, Computer Use's description stands on the right, in line with
  where the files are.
- A command written over several lines no longer spills its script over the
  answer: its row says only the first line.

**Settings**
- Appearance shows Panel glass and Backdrop as two rows, with larger tiles that
  hold the whole panel.

## 0.13.0

**Computer Use**
- Agents can use the apps on your Mac. Write `@computer` in a request (it is the
  first row of the `@` list) and from then on, in that chat, the agent can read a
  window, click, type, press keys and scroll, in the background. Claude Code, Codex,
  Grok, Antigravity and OpenCode all can.
- Boltty asks before each app, on the chat's own card. Terminals, password managers
  and System Settings stay closed to it, and it never types into a password field.
- While it works, the foot of the screen says so, and Escape stops it.
- The first time, macOS asks to let Boltty use Accessibility.

**Ask Boltty**
- A question can be typed as well as spoken, where Settings › Ask Boltty says so.

**Grok**
- Always Allow on a picture no longer refuses it, and the rest of the chat's pictures
  go without asking.

**Settings**
- The sidebar has Boltty's own grey icons.
- Backdrop has a Black choice: solid, with no glass through it.

## 0.12.10

**Ask Boltty**
- The face comes at once. The first question in each new version waited about a minute
  for macOS to get its text recognition ready.
- An answer said aloud no longer waits for a voice still loading, or is lost when the
  voice fails.
- Answers in Japanese and Chinese, and long links, break over lines instead of being cut.
- Another model chosen in Settings takes the next question.
- An agent that already changed something is not followed by another doing it again.

**Settings**
- The answer and dictation samples fit their words.

**First run**
- The intro is the launch film.
- Faces in setup are drawn sharp.

## 0.12.9

**Ask Boltty**
- Drawings are a marker's: one strong colour, a line that sways and changes width as
  a hand's does, drawn quickly. Labels are white with black words.
- The answer's bubble is on the panel's glass and keeps off the region and the
  drawings where the other side is free.
- Key hints are capsules of the same glass, also after the answer ("Ask more",
  "Close"). The one that sends fills in the face's colours, smoothly.
- "Thinking…", steps and failures arrive out of the blur too.
- The selection's glow is fainter, so what is selected keeps its colours, and a
  small region has handles at its corners alone.

**Panel**
- A file link in an answer opens over the panel; a folder opens in Finder.
- Closing the panel no longer takes you away from an app that has come forward since.
- The first screen's face is sharper.

**First run**
- The intro is faster, moves on one curve, and shows Ask Boltty over a window.

**Settings**
- New pictures in the sidebar.

## 0.12.8

**Agents**
- An agent that is not on this Mac has an Install button, in setup and in
  Settings › Agents. It runs the maker's own installer, with no terminal.
- With no agent at all, setup says so, and the panel says whether one is missing
  or only signed out or switched off.
- Setup looks again at what is installed as you come back to it.

## 0.12.7

**First run**
- A new intro: Boltty's own face up close, one large thing a scene, and every
  agent in a row at the end. Its music and sounds are new.
- No two faces in the intro share a colour.
- In setup, an agent that is here but signed out says "Signed out", not "Not
  installed", and "Start here" chooses who takes new chats.
- Setup stands on the panel's glass.

## 0.12.6

**Panel**
- Icons are drawn with a thinner line, and several are redrawn.
- Every glass button is one size.
- The folder chip has lost a warning no agent needs.

**Ask Boltty**
- The answer's bubble is rounder and lighter, and stands further from the face.

**Boltty**
- The app icon is white, flat and a little larger.

**For contributors**
- Boltty Design (`make design`): every element and panel state, live, with
  sliders that write the Swift source. An app of its own, not in Boltty.

## 0.12.5

**Panel**
- The panel's glass has no black line round its edge, and its capsule is one
  smooth curve; its shadow is lighter and closer.
- The face on the first screen has one help tag, not two.

## 0.12.4

**Chats**
- The caret stands where the words are when the panel opens, wraps or takes a
  draft, and ⌘Z over a draft put in place no longer fails.
- The model chip always shows the effort; a long name gives way at its end.
- Answers are no longer cut by rounded corners.

## 0.12.3

**Chats**
- Codex: Computer Use asks for each app on a permission card, in Auto Mode too;
  before, it was refused without asking.
- Claude Code and Grok: what an MCP server asks is a permission card; before, it
  was cancelled without asking.
- Codex: allowing extra access grants it.

## 0.12.2

**Chats**
- Your question is a round white bubble; its time and Copy show under the
  pointer, and it stands nearer its answer than the turn before.
- What the agent is doing is said on the working line, by its face, and the
  answer's words fade in one after another.
- A file opens over the panel, so the panel no longer hides.
- Models are shown by name ("Claude Opus 4.6"), not by their ids.
- OpenCode: commands are named by their line; the ring shows the chat's
  context on the free models.
- The Copy button under an answer is no longer cut off.

**Look**
- A new app icon.
- Settings' sidebar has new page icons, at System Settings' size.

## 0.12.1

**Limits**
- Each agent stands straight on the glass, with no well round it, so the
  menu is much shorter.

## 0.12.0

**Ask Boltty**
- Ask Boltty's chats are kept like any other and listed with the rest, each
  row marked by the area it asked about.
- In the chat, a question stands under the area it was about, with what the
  answer drew and pointed at; Whole Screen shows the picture the agent was sent.

**Chats**
- A follow-up's words fly up from the composer into their bubble.
- A chat list row is one line, its title; a working chat's title shimmers.
- A chat scrolled up stays where it is while the answer streams.
- OpenCode: a background command that ends is no longer shown as your message.

**Look**
- The panel's edge is one corner for every layer, with deeper shadows.
- Settings' sidebar wears the page's grey.

## 0.11.0

**Languages**
- Boltty speaks Ukrainian, German, French, Spanish, Brazilian Portuguese,
  Japanese, Simplified Chinese and Korean. Settings › General › Language picks
  one, or follows the system; it applies after Relaunch Boltty.

**Limits**
- A window's name and how much is used stand on one line, and when it comes
  back on a line of its own under the meter.
- OpenCode shows only its Go and Console limits.

**Look**
- The faces of Automatic, in Settings and on the chat list's All tab, stand
  together in a loose ring.
- Settings' sidebar has new, larger page tiles.

## 0.10.0

**Chats**
- `@` brings a file into the composer as a card, with every agent: the chat's
  folder is searched as you type, and a bare `@` lists the newest files.
- `/` at the start lists the agent's own skills and commands, read from its CLI.
- Plan first: `/plan` or Plan First in the model chip's menu asks the agent to
  plan and change nothing until you approve. The plan is one card: Approve,
  Request Changes or Quit.
- Fork from Here (an answer's right click) and Fork Chat (a row's) go on from
  that turn in a new chat, with Claude Code, Codex and OpenCode.
- Undo Changes from Here… (a question's right click) puts the agent's changes to
  files back as they were before it, with Claude Code and OpenCode.
- Dictating in an open chat keeps the chat: the composer's foot shows the take,
  with a wave of your voice, the time, × and the microphone.
- Settings › General › Keep chats: older chats go to the Trash on their own.

**Ask Boltty**
- The agent gets the words on the screen, and points at them rather than at a
  guessed spot.
- Something that takes three steps or more is walked through one step at a time:
  each click moves on, and each step is found on the screen as it is then.
- What Return, Escape and a click do is shown under the orb and beside the face.
- A microphone that hears nothing says so; the face swells as you speak.

**Auto Mode**
- Links are followed before a path is judged, edits into `.git` ask, and running
  a script by itself, `ln`, `env` and `printenv` ask. Package scripts go through
  only by a build or test name. More credential files are kept out of reach.

**Panel**
- The plan ring turns the accent from 80% used.
- Tab's stop on the first screen has a fill of its own.
- ↓ in a draft of several lines walks its lines before opening the list.

## 0.9.3

- Settings is redrawn. Each page in the sidebar has a tile of its own, and the
  page you are on is marked in grey. The window opens smaller.
- Panel glass and the backdrop are picked from small live tiles at the top of
  General, side by side, in place of a slider and two large previews.
- The other previews open their groups at full width, and show your current
  wallpaper, the animated Mac ones included.
- Every shortcut that can be changed is a grey key; a key being recorded no
  longer shifts its row. Shortcuts can be filtered.
- Usage's tabs slide like the rest; a click anywhere on an agent's row opens it.
- A file's card breaks its path after a slash, so the name stays whole.

## 0.9.2

- The backdrop is one choice in Settings › General, for every agent, and the
  chat list wears it too, in greys on the All tab. Its sky moves a little faster,
  and switching tabs blends its colours instead of jumping. The choice is a glass
  thumb that slides between the segments.
- Space is a quiet night of the face's own sky.
- Faces, skies and lights are mixed in Oklab: gradients between far hues no
  longer pass through grey.
- The panel's corners change with its shape as it moves between states.
- Usage's plan meters are in Boltty's accent again.

## 0.9.1

- A redrawn app icon.

## 0.9.0

**Chats**
- A chat can move to another folder after it has started, with every agent but
  Grok: the folder chip's choice holds from the next message.
- A chat whose folder is gone sends nothing and offers Choose Folder….
- A single line break in an answer is a line, as in Messages.
- ⌘Z, ⇧⌘Z and ⌘X work in the prompt.
- The model chip is smaller and shortens its name before it crowds the
  composer's other buttons.
- Restore Unsent Message is a quiet row under the chat, not a button.

**Settings**
- Usage shows each agent's plan windows on a thinner meter; the 14-day chart
  under each agent is gone.
- The shortcut recorder refuses a key another shortcut holds, and says which.
- Pages no longer run under the title bar.
- Panel glass shows an aerial wallpaper too.

**Elsewhere**
- A new app icon.
- Limits puts each window's reset time on a line of its own.
- Stop's square is solid.

## 0.8.0

**Agents**
- A new chat goes to the agent with the most of its plan left, unless you pick one
  with ⇧Tab. Settings › Agents › New Chats chooses between that and always one
  agent, and shows who takes the next chat.
- A first request an agent could not take, because its limit is used up, its model
  is gone or it failed before saying anything, goes to the next agent in the same
  chat, with a line saying who answers and why.
- Limits says which agent the next chat goes to.
- Ask Boltty has Automatic too: a question goes where a new chat would.

**First run**
- The introduction plays over a moving sky, on the panel's own dark glass, led
  by Boltty's own face. It ends after Ask Boltty: the walk through Settings is
  gone, and so is the whoosh on every move.
- Your messages are bubbles with a tail, as in Messages.

**Settings**
- Settings that change what you see show it, over your own desktop: a chat's
  backdrop, Finder's selection in the prompt, dictation's words in your
  languages, and Ask Boltty's answer beside the face.
- Plan meters and each agent's activity chart in Usage are black, no longer yellow.
- Each voice has a livelier colour of its own.

## 0.7.0

**Chats**
- A chat's model can change. The chip in the composer says what the chat runs on
  ("Opus · High"); its menu offers the agent's models, the model's reasoning levels
  and Auto Mode. A choice takes effect with the next message, never in the middle
  of a turn.
- Auto Mode now works for every agent that asks. Boltty lets through edits in the
  chat's folder and commands that only read, build, test or change files there;
  anything else still asks. Codex keeps its sandbox, and Claude Code its own auto
  mode.
- A question an agent asked still stands after Boltty quits or the agent forgets
  it. Your answer goes as the chat's next message, saying what it answers.
- On a permission card, ← and → move between the answers and Return presses the
  lit one. The answers are in title case, as a Mac's buttons are ("Allow Once").
- A failed turn that used up the plan or lost its model offers Choose Model, and
  Retry sends the request again.

**Limits**
- A click on the menu-bar mark opens Limits: each agent's plan windows and when
  they come back. More, at its foot, is the old menu, and a right-click on the
  mark opens that menu at once.
- OpenCode's plan limits show up, from OpenCode Go and the Console, and so does
  the free models' daily allowance once it is spent.
- Usage shows how much of a plan is used, as the composer's ring does.

**Ask Boltty**
- A question about an area of the screen is only ever spoken. A typed key no
  longer turns the microphone into a text field beside the area, and what was in
  the prompt waits until the question is asked.
- The microphone is never left idle beside the area: a slow start says so, a
  failure is tried once more, and Return with nothing said leaves it listening.
- An agent whose plan is used up is passed over, and the face says who answers
  instead. If an agent fails before saying anything, the next one gets the same
  question.

**Look**
- The panel is clear glass under its black shade. Settings › General ›
  Appearance puts it back on frosted glass, with a Clear–Frosted slider over your
  wallpaper.
- Every icon is redrawn from straight lines and true arcs, and none is filled.
- The Sky backdrop's high clouds take their light from the sky behind them.

**Fixes**
- A chat's name no longer keeps a stop after its closing quote.
- The placeholder and the typed text stand on the same baseline on a 1× display.
- Grok chats go on in their own session after Boltty is relaunched, instead of
  starting a new one.

## 0.6.0

**Boltty AI**
- Chats name themselves. After a turn that ended well, a row in the list changes
  from your first request to a few words about the chat, and keeps its place. You
  can still find a chat by what you typed.
- OpenCode, Grok and Codex already name their sessions, so Boltty reads the name
  from there. Claude Code and Antigravity don't, so Boltty asks their smallest model
  once per chat, which takes a little of your plan. Antigravity also keeps one short
  conversation for each name, and it counts in Usage.
- The prompt stands a little taller.

## 0.5.1

**Settings**
- Boltty has a colour of its own, the yellow of its icon, whatever accent colour
  your Mac uses: on the sidebar, the segments, the switches and the meters in
  Usage.
- The arrow keys walk the pages of the sidebar as soon as Settings opens.

**Fixes**
- A Codex turn that ends the moment it starts, as one that fails at once can, no
  longer leaves the chat working for good.

## 0.5.0

**Files in the prompt**
- What you paste, drop or attach now stands over your words as a row of cards. A
  picture shows itself; a file shows where it is and what kind it is; pasted text
  shows how it begins.
- Hover a card for its ×, click it for Quick Look. Backspace at the start of the
  words takes the last card, and ⌘Z brings it back.
- What you sent stands over your message as the same cards, and flies there from
  the composer without changing shape.
- The agent now reads your words first, then the files in the order of the cards.
  A file can no longer stand in the middle of a sentence.
- Dropping a file on the words attaches it, as dropping it anywhere else on the
  panel does.

**Chats**
- Copy and the speaker always stand under a turn's last answer, with no need to
  hover over it.
- Selecting words in an answer no longer takes the keyboard from the composer. Keep
  typing, or press ⌘C to copy what you selected.

**Fixes**
- Closing a chat with a Sky or Space backdrop no longer shows the sky as a small
  square in the middle of the panel.

## 0.4.0

**Ask Boltty**
- The agent now sees only the window under the area you select and the menu bar.
  The rest of the screen is hidden, unless you select all of it.
- It can do what you ask. Turn on "Can make changes", drag across a Finder window
  and say "organise this". It knows the folder, shows the step it's on, and opens
  the panel when it needs your yes.
- When it shows you something, it points with a small pointer of its own and stays
  there after the answer.
- Once the answer is said, the words go and a line beside the face says what you
  can do: ⌥Space to ask more, Esc to close.
- The chat stays in the list under ↓ for ten minutes, so you can read or copy the
  answer. Go on with it there and it's a normal chat.
- Who answers is simply your choice of agent and model in Settings. Until you
  choose, it's your preferred agent, no longer a hidden pick of Claude on Haiku.
- ⇧Tab changes the agent while you speak about an area.
- Opening the panel no longer erases what it drew.
- Files in the prompt wait while you ask and come back after.
- Dragging over an open chat puts that area in its composer.
- Escape calls the question off while the area is being cut.

**Agents**
- A model an agent stops offering no longer breaks new chats: they use the agent's
  default, and Settings tells you.
- New models show up on their own: the list is read again once an hour when you
  open the panel. When a CLI updates, Boltty restarts it as soon as it's idle.

**Boltty AI**
- The chat list and Usage show only the agents you have switched on and installed.
  With just one there's no All and no other tabs, and nothing offers to switch
  agents. Switch another on and its chats are back.
- A new app icon.
- Boltty has its own softer, thinner icons everywhere.
- Opened over Finder, a new chat works in that folder.

**Fixes**
- The first chat you open after launch no longer comes up blank when it's long,
  and neither does a long chat you make wider.
- An answer said aloud now ends when the voice stops. It could stay up until
  something else happened in Boltty.
- What you say stays beside the face until the question goes, with no flash of the
  prompt.
- A link at the very start of the prompt no longer turns the sentence blue.
- Under Reduce Motion the voice's light stands in the middle.
- The face by the notch also shows on a Mac without one, in the menu bar.
- "Drag to ask about an area" stops showing once you've done it a few times.
- VoiceOver reads Ask Boltty's answers.

## 0.3.0

**Install**
- One line in Terminal installs Boltty, with no trip to Privacy & Security:
  `curl -fsSL https://raw.githubusercontent.com/ruslan-enko/Boltty/main/install.sh | sh`.

**Voice**
- Natural voices that run on your Mac, downloaded only when you ask: in
  setup's new "Your voice" step or in Settings › Voice.
- Parakeet takes dictation in 25 European languages and tells them apart
  itself, Ukrainian and English in one sentence included. It needs only the
  microphone.
- Supertonic reads answers aloud in 31 languages, Ukrainian included. English
  names inside a Ukrainian sentence are said in English. It replaces the
  Mac's voices, which Boltty no longer uses: Settings › Voice lists its ten
  voices and nothing else.
- "Read answers aloud" (Never, When I Asked by Voice, Always) reads the start
  of an agent's answer when it finishes.
- Ask Boltty can say its answers aloud.

## 0.2.9

**Boltty AI**
- The composer stands in two groups: attach, Auto Mode and folder on the
  left; the usage ring, the microphone and Send on the right. Send is a white
  disc.
- Auto Mode is the word "Auto", white when on.
- A chat's backdrop fades in smoothly.

**Agents**
- OpenCode offers reasoning levels and Auto Mode, and Settings names the
  model a new chat uses by default.

**First run**
- The intro shows more of Boltty: the panel growing into a chat, every
  agent's face, the chat list, Ask Boltty pointing at a menu, and Settings.

## 0.2.8

**Fixes**
- After installing an update, the old copy of Boltty quits instead of
  hanging beside the new one. A copy left hanging by an earlier update is
  closed by the new one, so it no longer starts read-only.

## 0.2.7

**Boltty AI**
- An open chat can wear a backdrop, chosen per agent in Settings: Standard
  glass, Sky, Space or Matrix, each in that agent's colours.
- Key hints read like Siri's: what you typed, then "— Ask Claude".
- The chat list shows what a working chat is doing right now ("Reading
  upscale.py") with a soft shimmer; ↑/↓, ⌘↑/⌘↓ and Page Up/Down move through
  it without jumping.
- Auto Mode in the composer is an Ⓐ.

**Agents**
- OpenCode works in Desktop, Documents, Downloads, iCloud Drive and external
  drives. Its background service isn't allowed into those folders by macOS,
  so Boltty runs those chats on its own server.

**Settings**
- Agents is a list; each agent has its own page with its model, reasoning,
  permissions and face.
- Usage meters and charts are drawn in each agent's colours, readable in
  Light and Dark.

**Fixes**
- A second copy of Boltty, running read-only, no longer starts chats or
  changes your shortcut.
- Quit waits for every running turn to stop.

## 0.2.6

**Updates**
- Installing an update no longer hangs on *Installing Boltty…* with a second
  Boltty opening beside it: the old copy quits and the new one takes its
  place. The update *to* 0.2.6 still runs the old code, so if it hangs, quit
  Boltty from the menu bar once; updates after it are fixed.

## 0.2.5

**Boltty AI**
- The chat list has two buttons at its foot: **New Chat** (+, or ⌘N) on the
  right starts a chat with the agent of the tab you're on, and **Settings** on
  the left opens Settings.

## 0.2.4

**Voice**
- The listening orb is dark at rest and lights at its edges as you speak,
  in waves that run round the rim; its colours follow the agent's face.
- Read aloud uses a voice that actually speaks for Boltty. Siri's voices,
  which macOS only plays for Apple's own apps, are no longer offered;
  Settings › Voice has a Reading voice picker with a preview, Automatic
  picking the best voice you have installed.

## 0.2.3

**Updates**
- Boltty installs its own updates. When a new version is out, *Install
  Boltty X…* in the menu bar and in Settings asks first, then downloads it,
  checks it, puts it in place and opens it again. It installs only a copy
  signed the same way as yours, so permissions you granted stay granted;
  anything else opens the release page instead.
- Coming from 0.2.2 or earlier, install this one by hand; updates after it
  arrive on their own.

## 0.2.2

**Boltty AI**
- A chat shows its transcript from the first turn, with the agent's face on a
  working line under it, instead of a separate thinking screen.
- Files in the chat are filled cards with a larger picture; their actions
  appear on hover.
- Prompt chips are glass pictures that name their kind — file, image, text,
  link; what each holds shows under the pointer.

**Ask Boltty**
- What you say shows beside the face while you hold ⌃⌥⌘.
- Answers are at most two sentences, shown one at a time: a new sentence
  replaces the one before.

## 0.2.1

**Usage**
- Plan limits come back after you sign in again in a terminal, without
  restarting Boltty. The page checks every agent's sign-in when it opens, when
  its window comes forward, and on Refresh.
- An agent that is signed out shows its face and the command that signs it in
  (`claude auth login`, `codex login`, `grok login`), with a button to copy it.
- An expired Claude Code login is now recognised as signed out.

## 0.2.0 — first public release

The first version anyone can download.

**Boltty AI**
- ⌥Space opens a floating prompt from anywhere; Return starts the chat in the
  background without taking focus away from what you're doing.
- The same panel shows the chat: answers as they stream, tool calls folded
  into one line per step, files the agent made as cards, a stop button, and a
  queue for what you type while a turn runs (⌘Return adds it to the running
  turn instead, where the agent supports that).
- Permission and question cards that look like a Mac dialog. Type words
  instead of pressing Deny, and they go to the agent as the reason.
- ↓ for recent chats, grouped by day with a tab per agent; right-click a row
  to show it in Finder or delete it (it goes to the Trash).
- Drag across the screen to ask about that region; the agent gets the picture
  and the text read off it.
- Paste or drop files and pictures into the prompt.
- Pick a working folder per chat, with recent folders and the git branch shown.
- Resizable chat and history, remembered between launches.

**Ask Boltty**
- Hold ⌃⌥⌘, ask about the screen out loud and circle what you mean. The
  answer types out next to the pointer, and the agent can point at things and
  draw on the screen while it explains.
- Follow-up questions within ten minutes continue the same chat.
- Read-only by default.

**Agents**
- Claude Code, Codex, OpenCode, Grok and Antigravity, each over its own
  interface, with models, reasoning effort and Ask/Auto permission mode chosen
  per agent in Settings.
- Each agent gets its own mascot: six shapes, six gradients, velvet or fur.
- Usage in Settings: plan limits per agent and activity across every CLI.

**Everything else**
- On-device dictation through Apple's speech engine, with an optional second
  language.
- A face by the notch while something is running, waiting or done.
- A first-run intro and a short setup: agents, faces, keys, permissions.
- Open at login, interface sounds you can switch off, and every keyboard
  shortcut listed in Settings.
- Notify-only updates: Boltty checks GitHub once a day and tells you when a
  new release is out. It never installs anything by itself.
