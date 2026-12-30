# Boltty brand guidelines

How Boltty looks and speaks. [AGENTS.md](AGENTS.md) holds the design contract for
the code (grids, metrics, motion); this file says what the brand is and where its
colour goes.

## The idea

Boltty is a small warm thing on a Mac that gets out of the way: one key, a panel,
an answer. The brand is **a honey-coloured hexagon and a name in rounded type**, on
top of a Mac that otherwise looks like a Mac.

Three rules follow from that:

- **Native first.** Windows, controls and materials are the system's, and so is the type.
  Boltty adds a colour, faces and a voice, not a skin.
- **Yellow is rare, so it means something.** It says "on", "chosen" or "this is
  the one to press". A screen with yellow everywhere has said nothing.
- **Yellow is a fill, never words.** Yellow on white can't be read, and darkened
  until it can it turns brown, which is no colour of ours. So a chosen thing is a
  yellow shape with black words on it, in both themes.

## Name

| Write | For |
|---|---|
| **Boltty** | the product. One word, capital B, two t's. Never BOLTTY or boltty in prose |
| **Boltty AI** | the panel on ⌥Space. Never "Spotlight" |
| **Ask Boltty** | selecting an area of the screen and asking about it out loud |

An agent's own name appears only where Boltty is naming that agent: a picker row,
a status line, an error.

## The icon

A soft hexagon in Boltty's yellow with a happy face, leaning in from the lower left so
the tile's edge crops it. It is defined in `apps/macos/AppIcon.icon` (Icon Composer:
the body and the face are its two layers) and rendered to `.github/icon.png` (the
light one). Glass of 20% translucency with a neutral shadow.

| | Field | Body | Face |
|---|---|---|---|
| **Light** | the system's light field | yellow, `srgb(1, 0.776, 0.122)`, as an automatic gradient | automatic (black) |
| **Dark** | the system's dark field | the same yellow | automatic |
| **Clear and tinted** | the system's | the system's | glass |

- The icon is the logo. There is no separate wordmark: where the name stands beside
  it, it is set in SF Pro Rounded.
- Use the rendered icon, never a redrawing. Don't recolour, outline or flatten it,
  and don't set the icon on a yellow ground.
- Leave at least a quarter of its width clear on every side.
- The icon's face is the logo's, not an agent's. It is also **Boltty's own face in the
  app** (`MascotLook.boltty`): it stands where Boltty itself speaks, in setup, in a notice,
  where no agent is found, at the end of the launch film, and never on an agent's words. Each agent wears its own face, and
  those faces' gradients are the agents' colours, not the brand's. The app icon can
  be an agent's instead (Settings › General): the same drawing with that agent's shape
  in one colour. It is the agent's, never the logo.

## Colour

Every colour with a hue is written in OKLCH (`OKLCH(l, c, h)`, `NSColor(oklch:)`:
lightness 0–1, chroma, hue in degrees), which lands in Display P3; the hex is the
sRGB reading, for people. A variant of a colour moves its lightness alone, so its hue
holds, and colours are mixed in Oklab.

| Token | Light | Dark | Swift | For |
|---|---|---|---|---|
| **Honey** | `#FFEB01` | | icon only | the field's top |
| **Amber** | `#FFA500` | | icon only | the field's foot |
| **Accent** | `#FFBF00` `oklch(0.845 0.2 82.7)` | `#FFC800` `oklch(0.86 0.203 87.2)` | `BolttyBrand.accent`, `Color.bolttyAccent` | always a fill: what waits on the person, what is selected, a switch that is on, a chosen tile's ring |
| **On accent** | `#000000` | `#000000` | `BolttyBrand.onAccent`, `Color.bolttyOnAccent` | words and glyphs on an accent fill |

### Greys

On the dark theme a drop of honey in the panel's ground, too little to be seen as a colour: chroma about 0.01,
hue 75. On the light theme the ground is white and the greys are plain: the same drop there read as yellow, and in
dark Settings as olive.
The panel's colour is what lies over its glass, which lets a little of the desktop through.

| Ground | Light | Dark |
|---|---|---|
| **Panel** | `#FAFAFA` `oklch(0.985 0 0)` | `oklch(0.17 0.01 75)` |
| **Card** | white at 68% | white at 8% |
| **Settings** | `#FAFAFA` `oklch(0.985 0 0)` | `oklch(0.235 0 0)` |

What stands on the panel's glass is see-through, so it takes the glass's own tint: an opaque grey there read as
beige or olive. Black on light, white on dark, in four steps:

| Grey | Light | Dark | For |
|---|---|---|---|
| **Faint** | 4% | 6% | an answer not chosen, a tag |
| **Fill** | 8% | 12% | a button, a chip, the question's bubble |
| **Selected** | 12% | 18% | what is chosen, a button under the pointer |
| **Track** | 16% | 24% | what a ring or a meter has not filled |

Words are the system's label colour, untinted. The notch island is black, as the notch is.

### The sky

One sunrise, blue above and orange at the foot, is the place Boltty lives in: the install
window, the stage behind Settings' samples, the launch film's waves, the README's pictures.
It is drawn by `scripts/render-dmg-background.swift` (`--sky` for the sky alone). No other
wallpaper and no other colour of wave.

### Errors

Two colours of their own, for a line icon or a few words, never a fill:

| Token | Light | Dark | Swift | For |
|---|---|---|---|---|
| **Failure** | `oklch(0.556 0.24 29)` | `oklch(0.68 0.24 29)` | `BolttyBrand.failure` | something broke: a turn, a capture, a tool; a diff's removed lines |
| **Waiting** | `oklch(0.62 0.175 45)` | `oklch(0.76 0.19 55)` | `BolttyBrand.waiting` | a warning, where yellow could not be read: a mode that asks nothing, a model that has gone, two shortcuts that clash |

A hint that is neither keeps the secondary label colour.

### States

A ring round an agent's face or a disc at its corner, on the notch island, in the chat list and in its tabs, says a
state by its colour (`RingInk`); the face says who, and how it goes by its look: thinking, worried, glad, sad, asleep. Each colour is flat, with no gradient, and has one shade for either theme,
and what is not done of a ring is the same hue at 24%; a plain
measure's and Needs you's is the track's grey. A ring is drawn only where something is measured, and a
disc only for what wants the person: work has none.

| State | Light | Dark | For |
|---|---|---|---|
| **Works** | `oklch(0.62 0.17 248)` | `oklch(0.76 0.14 240)` | a turn at work |
| **Needs you** | Accent | Accent | it asks, or its turn stopped at a spent limit |
| **Done** | `oklch(0.61 0.17 146)` | `oklch(0.87 0.21 142)` | finished and not read yet; lines added |
| **Failed** | `oklch(0.6 0.225 25)` | `oklch(0.69 0.2 22)` | it did not finish |
| **Measure** | `oklch(0.42 0 0)` | `oklch(0.94 0 0)` | time, a context: nothing to tell |

A card that says something happened (`SignalInk`: a permission, a question, a plan, a failure, a spent
limit, background work) is a card like any other, black on the island. Its words are black or white, and its state's
colour is in its solid sign and, where it waits on the person, in the button to press: Accent under black words. Black on orange was refused.
Any other main button is the primary, white on dark and near-black on light. No gradient, no glow.

A plan's limit is told by how much is left, wherever it is drawn, with no step between:
green (`oklch(0.7 0.2 143)` light, Done's on dark) from half, yellow (`oklch(0.82 0.17 92)` light, `oklch(0.91 0.18 103)` dark) at
35%, orange (`oklch(0.735 0.185 53)`) at 20%, Failed's red at none. What is used is see-through.

### Contrast, measured

| Pair | Ratio | Verdict |
|---|---|---|
| Black on Accent | 12:1 and up | use this |
| **White on Accent** | 1.5:1 | **never** |
| **Accent on white** | 1.6:1 | **never as words**; as a shape only, with its figure or name beside it |

### Where the colour goes

| Yes | No |
|---|---|
| What waits on the person: the button to press, a card's solid sign, a badge | Words or line icons in yellow, in either theme |
| A chosen tile's ring and its name's capsule | |
| A shortcut's key while it listens for a new one | A darkened yellow or brown, anywhere |
| A chosen name under a face: a yellow capsule | Button and menu labels (they stay in label colour) |
| | Large backgrounds and page washes (the dark greys' drop of honey is not seen as yellow) |
| A switch that is on | A warning or an error (those have their own two colours, above) |
| A chosen ring or outline | Agents' faces and chat backdrops |
| | The selected page in the sidebar (grey) and a chosen segment (glass) |
| | A plan limit's meter (green, yellow, orange, red by what is left) |
| | Every button in a row, or a button that waits for nobody (the primary is white, near-black on light) |

While the window is not the one in use, a selection goes the system's quiet grey,
as a Mac's own selections and switches do.

Everything else is the system's: label and secondary colours, separators. So are the **focus ring and text selection**, which follow the person's own accent colour: they are about the
person's Mac, and macOS gives an app no way to change them while that colour is
set.

The panel's Send disc is white, with Return in black, the composer's one
pure-white fill. A word button's primary is that same white, with black words
(`BolttyWordButtonStyle`); a quiet one is a faint fill. Every word button is a capsule.

Permission tiles (microphone, Screen Recording, notifications, Finder) keep their own
colours so they can be told apart at a glance. They are
icons, not accents. Settings' sidebar icons are grey, with no tile. The selected
page is a quiet grey fill, not yellow.

### In code

- Use `BolttyBrand` and `Color.bolttyAccent`. Never `controlAccentColor`,
  `Color.accentColor` or a colour written out elsewhere.
- Don't set `.tint` on a page or a window. It reaches every button's and menu's
  words, yellow on white. Put it on the switch: `BolttySwitchStyle`.
  `.bolttyProminentButton()` is the white primary word button;
  `.bolttyQuietButton()` is the quiet one.
- A system `List` selection and a segmented `Picker` take the person's accent and
  can't be told otherwise, so Settings draws its own: `SettingsSidebarRow` (a grey
  fill) and `GlassSegments` (a glass thumb).
- An `NSAccentColorName` would not do this job: the system honours it only while the
  person's own accent is Multicolor, so a Mac set to blue stays blue.

## Type

**SF Pro in the app**, the Mac's own: the panel, the chats, Settings, setup and the
notch. Code and output are in SF Mono, and Japanese, Chinese and Korean in the fonts
macOS gives them. Whole points only, no tracking (`.kern`).

**SF Pro Rounded is the name's**, and only where "Boltty" stands as a logo: beside the
icon, on the site, in a film, on a release's picture. Inside a sentence the name is set as
the sentence is ("Boltty is up to date"), and nothing else is set in it.

| Size | In the code | Where |
|---|---|---|
| 20 | `promptFontSize` | the panel's first screen |
| 18 | `typePrimary` | a title, the top of the scale |
| 15 | `typeSecondary`, `typeChat` | the transcript, secondary text, and every word of the agent's work in it |
| 13 | `typeMeta` | what is said about the content |
| 11 | `typeFootnote` | the smallest: tags, footnotes |

**Two weights: regular is read, medium names.** Titles, names, numbers and buttons are medium at every
size, setup's titles and the name in the launch film too; everything else is regular. What matters more
is larger, has more room or a stronger ink, never a heavier weight. Semibold is only for the bold
words and headings inside an answer.

Settings uses the system's text styles (`BolttyInterfaceTypography`), so it follows
Dynamic Type.

## Shape

- Soft, continuous corners and no hard vertex, like the hexagon's. Nested corners
  are concentric: outer = inner + inset.
- No borders: a surface is told by its fill or its glass, a chosen thing by a flat
  fill, and a word button is a capsule by its fill alone. Where a line is the point (a table's rule) it is filled, not stroked.
  Shadows belong to the panel's glass alone.
- Glass is the system's, and density goes over it, never into its tint. Never tint
  glass with brand yellow as a surface. A button's fill is white when it is the
  primary, and the accent on a card that waits on the person.
- Icons are Boltty's own (`BolttyIcon`): a 16 × 16 grid, 1.25 stroke, round ends, lines and
  true arcs only, every corner evenly round and none sharp, one colour, an outline (solid only as a card's sign or on a badge's disc), the ink nearly filling the box and broken where a small solid detail stands. Never SF Symbols.

## Voice

Boltty speaks like a helpful person who respects your time.

- **Plain and short.** "Transcripts stay on this Mac." Not "Your data privacy is
  our priority."
- **Say what will happen, then stop.** "Boltty asks GitHub once a day and tells you;
  it installs only when you say so."
- **Say why when something can't happen, and what to do.** "Signed out. Run
  `claude auth login` in a terminal, then refresh."
- **Refusals are said, not hidden.** A control that can't work isn't shown, and an
  agent that isn't ready is refused out loud, never swapped.
- **No exclamation marks, no emoji, no "AI magic".** A friendly word is allowed
  where it is earned: the first run ends on "Let's Go".
- **A chat is a chat.** Never "conversation", "thread" or "session" where the person
  reads it; a shortcut is never a "chord" or "hotkey".
- **Mac conventions:** title case on buttons and menu items ("Show in Finder"), an
  ellipsis when a press asks something more ("Clear History…"), sentence case
  everywhere else. British spelling ("Behaviour").
- **Progress is one or two words:** `Working`, `Thinking`, `Reading upscale.py`,
  `Needs your approval`, `Listening`.
- **Banners name the chat and say who did what** ("Codex needs your approval"), never the reply.
- **One word for one thing:** Allow Once, Deny, Done, Failed, Stopped, "limit is used up".
- **As few words as will do.** No slogans or cute headings, and nothing joined by a dot or a bar:
  a sentence, a comma or two places. What only explains goes on the help tag.

Code, identifiers and commits are in English. The app's own words are too; answers
come in the language of the question.

## Motion

Critically damped springs and short fades, no flourishes. A keystroke is answered,
not animated. Yellow never pulses or glows to get attention. Under Reduce Motion
geometry settles directly. Numbers are in AGENTS.md.
