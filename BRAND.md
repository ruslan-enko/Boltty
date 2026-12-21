# Boltty brand guidelines

How Boltty looks and speaks. [AGENTS.md](AGENTS.md) holds the design contract for
the code (grids, metrics, motion); this file says what the brand is and where its
colour goes.

## The idea

Boltty is a small warm thing on a Mac that gets out of the way: one key, a panel,
an answer. The brand is **a honey-coloured hexagon and rounded type**, on top of a
Mac that otherwise looks like a Mac.

Three rules follow from that:

- **Native first.** Windows, controls, materials and neutral colours are the
  system's. Boltty adds a colour, a typeface and a voice, not a skin.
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
- The icon's face is the logo's, not an agent's. Each agent wears its own face, and
  those faces' gradients are the agents' colours, not the brand's. The app icon can
  be worn as an agent's face instead (Settings › General); that is the agent's, never
  the logo.

## Colour

Every colour with a hue is written in OKLCH (`OKLCH(l, c, h)`, `NSColor(oklch:)`:
lightness 0–1, chroma, hue in degrees), which lands in Display P3; the hex is the
sRGB reading, for people. A variant of a colour moves its lightness alone, so its hue
holds, and colours are mixed in Oklab.

| Token | Light | Dark | Swift | For |
|---|---|---|---|---|
| **Honey** | `#FFEB01` | | icon only | the field's top |
| **Amber** | `#FFA500` | | icon only | the field's foot |
| **Accent** | `#FFBF00` `oklch(0.845 0.2 82.7)` | `#FFC800` `oklch(0.86 0.203 87.2)` | `BolttyBrand.accent`, `Color.bolttyAccent` | always a fill: what is selected, a switch that is on, a meter, a chosen ring |
| **On accent** | `#000000` | `#000000` | `BolttyBrand.onAccent`, `Color.bolttyOnAccent` | words and glyphs on an accent fill |
| **Accent on glass** | | `#FFC800` `oklch(0.86 0.203 87.2)` | `BolttyBrand.accentOnGlass` | the accent on the panel's glass, always dark; fixed because it ends up as a `CGColor` |

### Errors

Two colours of their own, for marks only, never fills or words, on the panel's glass:

| Token | Dark | Swift | For |
|---|---|---|---|
| **Failure** | `oklch(0.68 0.24 29)` | `BolttyBrand.failureOnGlass` | something broke: a turn, a capture, a tool; a diff's removed lines |
| **Waiting** | `oklch(0.76 0.19 55)` | `BolttyBrand.waitingOnGlass` | something waits on the person or on time: a limit, a sign-in, a permission |

A hint that is neither keeps the secondary label colour.

### Contrast, measured

| Pair | Ratio | Verdict |
|---|---|---|
| Black on Accent | 12:1 and up | use this |
| **White on Accent** | 1.5:1 | **never** |
| **Accent on white** | 1.6:1 | **never as words**; as a shape only, with its figure or name beside it |

### Where the colour goes

| Yes | No |
|---|---|
| A chosen tile's ring and its name's capsule | Words or icons in yellow, in either theme |
| A shortcut's key while it listens for a new one | A darkened yellow or brown, anywhere |
| A chosen name under a face: a yellow capsule | Button and menu labels (they stay in label colour) |
| | Large backgrounds and page washes |
| A switch that is on | A warning or an error (those have their own two colours, above) |
| A chosen ring or outline | Agents' faces and chat backdrops |
| | The selected page in the sidebar (grey) and a chosen segment (glass) |
| A plan limit's meter, with its figure beside it | Every button in a row, and a button's fill (the primary word button is white) |

While the window is not the one in use, a selection goes the system's quiet grey,
as a Mac's own selections and switches do.

Everything else is the system's: label and secondary colours, window and card
surfaces, separators. So are the **focus ring and text selection**, which follow the person's own accent colour: they are about the
person's Mac, and macOS gives an app no way to change them while that colour is
set.

The panel's Send disc is white, with Return in black, the composer's one
pure-white fill. A word button's primary is that same white, with black words
(`BolttyWordButtonStyle`); a quiet one is a faint fill and a hairline.

Permission tiles (microphone, Screen Recording, notifications, Finder) keep their own
colours so they can be told apart at a glance. They are
icons, not accents. Settings' sidebar icons are grey, with no tile. The selected
page is a quiet grey fill with semibold words, not yellow.

### In code

- Use `BolttyBrand` and `Color.bolttyAccent`. Never `controlAccentColor`,
  `Color.accentColor` or a colour written out elsewhere.
- Don't set `.tint` on a page or a window. It reaches every button's and menu's
  words, yellow on white. Put it on the switch: `BolttySwitchStyle`.
  `.bolttyProminentButton()` is the white primary word button;
  `.bolttyQuietButton()` is the hairline one.
- A system `List` selection and a segmented `Picker` take the person's accent and
  can't be told otherwise, so Settings draws its own: `SettingsSidebarRow` (a grey
  fill) and `GlassSegments` (a glass thumb).
- An `NSAccentColorName` would not do this job: the system honours it only while the
  person's own accent is Multicolor, so a Mac set to blue stays blue.

## Type

**SF Pro Rounded, everywhere**, the same family in the icon's company, in Settings
and in the panel. Whole points only, no tracking (`.kern`).

| Size | In the code | Where |
|---|---|---|
| 20 | `promptFontSize` | the panel's first screen |
| 18 | `typePrimary` | a title, the top of the scale |
| 15 | `typeSecondary`, `typeChat` | the transcript, secondary text, and every word of the agent's work in it |
| 13 | `typeMeta` | what is said about the content |
| 11 | `typeFootnote` | the smallest: tags, footnotes |

Settings uses the system's text styles in the rounded design
(`BolttyInterfaceTypography`), so it follows Dynamic Type.

## Shape

- Soft, continuous corners and no hard vertex, like the hexagon's. Nested corners
  are concentric: outer = inner + inset.
- No borders: a surface is told by its fill or its glass, a chosen thing by a flat
  fill. A quiet word button keeps a hairline; that edge is what says it is a
  button. Where a line is the point (a table's rule) it is filled, not stroked.
  Shadows belong to the panel's glass alone.
- Glass is the system's, and density goes over it, never into its tint. Never tint
  glass with brand yellow as a surface. A button's fill is white when it is the
  primary, and the accent stays off it.
- Icons are Boltty's own (`BolttyIcon`): a 16 × 16 grid, 1.25 stroke, round ends, lines and
  true arcs only, every corner evenly round and none sharp, one colour, outlines only, the ink nearly filling the box and broken where a small solid detail stands. Never SF Symbols.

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
- **Banners name the chat and the state, never the reply.**

Code, identifiers and commits are in English. The app's own words are too; answers
come in the language of the question.

## Motion

Critically damped springs and short fades, no flourishes. A keystroke is answered,
not animated. Yellow never pulses or glows to get attention. Under Reduce Motion
geometry settles directly. Numbers are in AGENTS.md.
