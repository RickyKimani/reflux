# reflux's design system

The rules every screen of reflux's application follows (M14's D8). They
come before any screen is built, so that twenty screens are one design.
Every colour, size and font is a token in `ui/src/tokens.css` (step 0's
draft: `spike/m14/design/tokens.css`), and nothing else names one
(criterion 11, held by a test).

Status: **approved by the owner on 2026-12-15,** with plots as documents
(his question about the plot tab). The same day he asked for the layout
to be measured again against the best engineering software, for reflux
to be its own while easy to find one's way in, and for changing models,
adding components and tweaking reactions and their sets to be as easy as
DWSIM makes them. "How it compares" below is that review; the layout,
navigation and basis sections are reworked from it, **approved by him
as amended** the same day.
The screens: `spike/m14/design/main_window.png` (and `_dark`),
`components.png`, `models.png`, `reactions.png`.

## The aim

Engineering software that looks the part: the line of HYSYS, gPROMS and
JetBrains' IDEs, not a web dashboard. A process engineer reads numbers
all day, so the screen is dense, calm and exact:

- **Information first.** Every pixel shows the model, its numbers or what
  can be done to them. No hero areas, cards, illustrations or empty
  states that are mostly picture. A small drawing of a flowsheet, on the
  start page and among the examples, isn't an illustration: it's the
  flowsheet, laid out as its file has it, its streams in the phases it was
  last solved in (M15's step 9, amended with the approved mockup).
- **Every number with its unit,** in tabular figures, right-aligned, the
  unit in its own column or after the field, never inside the number.
- **Colour only for meaning:** selection, a state (solved, warning,
  failed), a phase. Everything else is neutral grey on white.
- **Nothing moves by itself.** No animation, transitions, toasts or
  spinners that aren't progress. A message stays where it was put until
  it's dealt with.
- **Everything by keyboard,** and every command in a menu with its
  shortcut, so the toolbar is a shortcut, never the only way.

What it must never look like: a component kit's defaults (shadcn,
Material, Bootstrap), rounded cards with shadows, gradients, big type,
pill buttons, emoji, KPI tiles, a node editor's default boxes.

## How it compares

What the established tools do well, and what reflux takes from each:

| | Does well | reflux takes | reflux leaves |
|---|---|---|---|
| Aspen HYSYS | The workbook's stream tables; a unit's property view, its pages down the side (Connections, Parameters, Worksheet); the object palette; the basis (component lists, fluid packages, reaction sets) in an environment of its own | stream tables across, properties down; a unit's own editor with pages; the palette; the basis as editors of their own | the environments: in HYSYS the flowsheet is hidden while the basis is open. reflux opens the basis as tabs beside the diagram. Floating windows that pile up. The ribbon. |
| Aspen Plus | A navigation tree mirroring the input, each form marked incomplete or complete; "Next", which goes to the next input still needed; the Methods Assistant | the tree's states, from the service's diagnostics; F8, the next problem, in the diagram, the forms or the text alike | input files no one edits by hand; forms that hide what they write |
| DWSIM | The basis in one place: compounds searched across databases and ticked in; a property package added and configured where it's chosen, its interaction parameters in a table beside it; the reactions manager, a reaction's stoichiometry with its balance checked and its ΔH shown, reaction sets ticked from the reactions; the new-simulation wizard (compounds, package, units) | all of it, as the basis editors below, and the wizard's order for a new flowsheet (components and model first), without the wizard's modal steps | modal dialogs; slowness; silent failures; LHHW rates as text nothing checks |
| gPROMS, JetBrains, VS Code | Editor first, language intelligence; tabs and splits; a command palette; Search Everywhere; a problems view with next and previous | the text editor and its intelligence (from reflux's parser); documents in tabs and splits; Go to anything (Ctrl+P); the commands (Ctrl+Shift+P); Messages with F8 | the IDE's density of chrome |

What's left is reflux's own, below.

## What makes it reflux's

Five things no other simulator does, each built on what reflux already
is:

1. **Text and forms are equals.** The file is the model. The diagram, the
   inspector and the basis editors are forms on it; every form field shows
   where it lives in the file (`reference.toml:27`, on hover, Ctrl+click to
   go there), and every key in the text opens its form (Ctrl+click). An
   edit in either is a text edit that keeps every other byte (D5).
2. **Always solved.** reflux solves the reference flowsheet in about
   20 ms, so with Auto-solve on (the toolbar's toggle, on by default for a
   flowsheet that solves under a second) every valid edit solves again,
   cancelling the run before it; the status bar says how long it took. A
   result that's out of date is shown greyed as stale, never hidden.
   (Built in step 9: an edit solves once the service has checked it and
   found no error, 120 ms after its diagnostics so a burst of keys solves
   once; a solve of older text is stopped for it; a flowsheet whose last
   solve took a second or more waits for F5. Opening a file doesn't
   solve it, and a study, optimisation or fit under way is never stopped
   for a solve.)
3. **Every number explains itself.** Hover any value: its number, unit,
   and where it came from: a component file's line, a bank's pair and
   reference, a paper's table, IAPWS, a conversion from what you typed. A
   unit's result opens its balance; a rate opens its factor table
   (`kinetics explain`). The status bar's balance opens the worst unit.
4. **Equations are maths, and checked as typed.** A rate, a conversion or
   a spec is typed as text and shown typeset beside it, its units checked
   as you type, its names resolved: the answer to DWSIM's "LHHW typed as
   text". A reaction's balance, its ΔH°, ΔG° and K(T) appear as the
   equation is typed.
5. **Data coverage before you choose.** The components browser shows
   which models each compound has parameters for (PC-SAFT, CPA, LKP,
   UNIFAC's groups); the model picker shows, for this flowsheet's
   components, which compounds or pairs it lacks and where each pair
   comes from. You see the gaps before the solver refuses them.

## Type

- **IBM Plex Sans** for the interface and **IBM Plex Mono** for the
  editor and code, bundled with the application (SIL Open Font License),
  so it looks the same on every machine and in every screenshot test.
  Segoe UI and Consolas are the fallbacks.
- **Three sizes:** 11 px (secondary labels, units, the status bar), 12 px
  (the interface's text, tables, the inspector), 13 px (the editor, panel
  titles). Line height 16 px. Weights 400, 500 (table headers), 600
  (panel titles, section labels).
- **Tabular figures everywhere** (`font-variant-numeric: tabular-nums`),
  so columns of numbers line up digit for digit.
- **Minus is U+2212 (−),** not a hyphen; exponents are superscripts
  (1.3×10⁻¹⁶), never `e-16` on screen. The clipboard and CSV get the
  report's own numbers, in the report's notation.
- **Typeset maths** (an expression shown as maths) italic for symbols and
  upright for units and functions, from `expr`'s own rendering, at
  `--text-math` (16 px: a fraction's sub- and superscripts stay
  readable). *Amended in step 8:* not in Plex Sans, which has no OpenType
  MATH table, so no stretchy brackets or fraction rules; in Noto Sans
  Math (SIL OFL), bundled as Plex is, a sans to sit with Plex
  (`--font-math`). MathML by Temml, never `{@html}`.

## Numbers

- **Five significant figures by default** (a setting), decimal from 10⁻³
  to 10⁶, otherwise a×10ⁿ.
- **Fractions** (vapour fraction, mole and mass fractions) to four
  decimals, so a column lines up: 0.0000, 0.4836, 1.0000.
- **No thousands separators** inside a value: they're read as decimal
  commas in half the world. Large values go to a×10ⁿ.
- **Units by the session's unit set** (D12), converted by the service. The
  set is chosen in one place, the Simulation tab's Units of measure (the
  owner's notes, 2026-12-23); every column and field says its unit.
- **A number with no value** is an em dash (—), with why on hover, never
  0 or NaN.

## Space

- **A 4 px grid.** Spacing is 4, 8, 12, 16 or 24 px.
- **Rows are 22 px:** table rows, tree rows, inspector fields, inputs.
- **Bars:** the menu bar 24 px, the toolbar 32 px (24 px buttons, 16 px
  icons), tab strips 26 px, a document's own toolbar 28 px, the status
  bar 22 px.
- **Rules are 1 px,** `--rule`; nothing has a shadow. Corners are square,
  but buttons' and inputs' 2 px.
- **The layout's sizes are tokens too** (step 7): the bars (`--menu`,
  `--button`, `--doc-bar`), the panes' first widths (`--tree`,
  `--inspector`, `--results`, `--palette`), a pane's least (`--pane-min`),
  the splitters, an overlay's and the start page's widths, an icon, a
  state's mark and the tree's indent, so a component names no size of its
  own.

## Colour

Neutral greys on white, one accent, and colours that mean something. Every
theme is the same 32 colours by name with other values, and nothing else;
light is the default. The theme is the application's, chosen in Settings
from a list (`settings.ts`'s `themes`; the owner's notes, 2026-12-23).
"Themes" below has the seven, and what a new one needs.

| Token | Light | Dark | Use |
|---|---|---|---|
| `--bg` | #ffffff | #1b1d21 | content: tables, the diagram, the editor |
| `--bg-chrome` | #f4f5f7 | #24272c | panel frames, toolbars, headers |
| `--text` | #16181b | #e6e8eb | text |
| `--text-2` | #4b5159 | #aeb4bc | labels, units, secondary text |
| `--accent` | #0b57d9 | #78a9ff | selection, focus, a form's default action's edge and word (step 15), and words that are a button with nothing round them, All examples…, Find it… and Lesson on the start page and among the examples (M15's step 9); nothing else |
| `--ok` | #17722f | #57c27a | solved, converged, complete |
| `--warn` | #8a6100 | #e3b341 | a warning, a missing parameter |
| `--error` | #c62828 | #ff7b72 | failed, an error |
| `--vapour` | #b54708 | #f08c4a | the vapour phase |
| `--liquid` | #0e6e78 | #4cc4c8 | the liquid phase |
| `--liquid2` | #6d3fc4 | #b598f7 | the second liquid (Dark's two liquids moved apart in M15's step 10) |
| `--push` | #ebedf0 | #2e3237 | a form's action, its ground (step 15); `--push-hover` #e3e6ea / #33373e, `--push-active` #dcdfe4 / #26292e, its lower edge `--push-edge` #7c838c / #0d0f12 |

- **The editor's colours** (step 8): five more tokens, each a kind of
  token the service names (semantic tokens, `service/language.v`), never a
  rainbow: `--code-key` (a key; a table's header in `--text`, bold),
  `--code-number`, `--code-unit` (units of measure and `in`, so the
  binding reads as one), `--code-name` (species, streams, variables,
  definitions, constants), `--code-comment` (italic). A name read as an
  input is underlined. Light #4b5159, #1c4f8c, #8b2c7e, #7a4614, #5f656e;
  dark #aeb4bc, #8db7ee, #e295d6, #e0ad7a, #9aa0a8: 5.88:1 at the lowest on
  `--bg`, 4.76:1 on a selection. Only these are styled: a header and
  `in` bold, a family bold, a constant (`R`, π) italic, a comment
  italic, an input underlined. The editor's scrollbars are always shown,
  not faded in, so the screen is the same at every moment.
- **Every text colour is at least 4.5:1** against every background it's
  drawn on, and 7:1 in a high contrast theme, in every theme listed (step
  0's `contrast.mjs`; `ui/test/contrast.test.ts` since step 15, 78 pairs a
  theme). Light's lowest is the vapour colour on a hovered row, 4.59:1; on a
  push button, the accent pressed, 4.65:1.
- **Phases are the same colour everywhere:** the stream table's swatches,
  plots' curves, the diagram's stream tags. A two-phase stream is shown
  half and half, and in a small drawing as the vapour's line with the
  liquid's dashed over it. The three are at least 8 apart in every theme, in
  OKLab ×100, to the usual eye and with protanopia, deuteranopia and
  tritanopia (M15's step 10, in the same test).
- **State is never colour alone:** a mark and a word (Solved, 2 warnings,
  Failed, Incomplete), so it reads in grey and to the colour-blind.

### Themes

Seven (M15's step 10, D13): **Same as the system, Light, Dark, High contrast
light, High contrast dark, Catppuccin Mocha** and **Gruvbox Dark**. The
palettes of the last two are their projects' own, MIT-licensed, with a few
colours lightened to reach 4.5:1 and Gruvbox's purple moved away from its
aqua, which it couldn't be told from with deuteranopia. `tokens.css` names
each colour's origin.

- **A theme changes colours alone,** and each keeps its meaning: orange is
  still vapour in every one. Sizes, fonts and lines are the same.
- **What a new one needs:** an entry in `settings.ts`'s `themes`, with the
  ground it's on, light or dark, and its 32 colours in `tokens.css`. The
  title bar, the logo and the editor go by the ground, and the contrast
  test reads the list, so a theme that's missing a colour, or has one too
  faint, fails.
- **Same as the system** is Light or Dark, and follows as the system
  changes.
- **An exported plot is in Light** whatever is on the screen, since a figure
  usually goes on white paper. Settings has the other choice, the theme
  shown.
- **Under a contrast theme of Windows',** the browser gives the page the
  system's colours and leaves the drawings alone. So the drawings take the
  high contrast theme of the same ground, whatever theme is chosen, and
  what's selected or pressed is filled with the system's own selection
  colour, since a ground of ours can't be seen there.

## Layout

One window, no modes: the basis, the diagram, the text and the results
are open together.

- **Menu bar:** File, Edit, View, Flowsheet, Basis, Run, Tools, Help; on
  its right, **Go to anything** (Ctrl+P): units, streams, components,
  reactions, keys, plots and commands by name.
- **The toolbar, what applies everywhere:** open, save; undo, redo;
  Solve, Stop, and **Auto-solve**; the **basis chip** (Peng–Robinson ·
  5 components, which opens the Simulation tab, the unit set among it).
  The unit set's list here (the owner's notes, 2026-12-21) went with the
  notes of 2026-12-23: one home for each control.
- **Left, the model tree** (232 px), in two sections, each row with its
  state (below):
  - *Flowsheet:* Diagram, Feeds, Units, Streams, Specifications,
    Controllers;
  - *Analysis:* Studies, Optimisations, Fits, Reconciliations, Dynamic
    runs, Plots. A run that can't start yet has a ring, its reason on
    hover, whether its page has been opened or not.

  The basis, once the tree's third section, is the Simulation tab's (the
  owner's notes, 2026-12-21).
- **Centre, documents in tabs,** split side by side or moved to a window
  of their own (a second monitor): first, pinned and never closed while
  its flowsheet is open, the flowsheet's **Simulation** (the basis,
  below); then the diagram, the text, a unit's own editor, each plot, a
  study's results. Ctrl+W leaves Simulation open.
  - *A study, optimisation or fit* (step 9) opens from its row in the
    tree as a document of its own, "Study temperature": Run (Ctrl+F5) or
    Stop, what its last run did and how long it took ("50 points: 48
    solved, 2 with no value"), its tables in the session's units (a
    study's points, each with its status and why on hover; an
    optimisation's inputs, objective, constraints and iterations; a fit's
    parameters with their errors and intervals, its residuals and the
    constants as the file writes them, to copy), Copy and Export CSV…
    (the command's own `--csv`), and Show in text. A study's and an
    optimisation's setup is at its top, above the results (M15's D7), since
    it's something you run and read: a line for each thing it varies, reports
    or holds, folding away to one line that says it whole ("varies cooler and
    valve · 5 × 3 points · reports 2"). Under a study's points it says where its
    derivatives came from: all of them exact, or how many are differences and
    how good those are, then what `reflux study` says of them (M13).
  - *A reconciliation* and *a run through time* are documents of the same kind
    (M13; "Reconciling and running through time", below).
  - *Tools › Steam table:* water at two of T, P, h, s, x and ρ, each typed
    with its unit, by IAPWS-95 or IF97, as `reflux water` gives it. A document has its own
  toolbar: the diagram's holds the grid, snap, align (six), distribute
  (two), flip (two), Lay out (Ctrl+Shift+L) and zoom (out, the
  percentage, in, fit), each
  button a command of the Flowsheet or View menu with its key in its
  title; on a narrow document it wraps to a second row.
  - *A flowsheet with a unit opens in its diagram* (the owner's word,
    2026-12-22); one with none, or a file of reactions alone, in its text.
    Ctrl+E switches; each tab keeps the view it was left in.
- **The diagram's palette** on its left edge, 168 px (the owner's review,
  2026-12-23: symbols alone were hard for someone new): a field to find a
  unit by its name or what it's called elsewhere (cooler, turbine,
  throttle), then the feed's tag and all twenty types, each its symbol
  and its name, under their groups (mixing and splitting; heat transfer;
  pressure change; separation and storage; reactors; columns; your own), and
  last a controller, which goes in by its form and on no stream. « folds it to
  the 40 px strip of symbols, named on hover, and is kept. Drag one onto a
  stream, or click it (it stays outlined) and then click where it goes;
  Esc or another button puts it back. While it's carried, its symbol
  follows the pointer, and the stream it would take is drawn in the
  accent: it goes in on that stream, which becomes its inlet. Anywhere
  else it goes in with its ports open (D5). By pointer events, not the
  browser's drag and drop, which Tauri's window keeps for file drops on
  Windows.
- **A block's form** beside it (the owner's review, 2026-12-23), 368 px, a
  column's 400: at every click on it, new or not, on the diagram, not in a
  pane, so what's being set is beside what it sets. Its heading is the
  unit's name and type; it's dragged by it. Once it's in use it keeps the
  side of the block it's on, however it grows or shrinks. *Connections*, then *Settings*,
  a row each: the label left, the field, its unit's list, and at the end a
  hollow ring where it's still needed (the foot says what the ring
  means). Where any one of several keys will do, the row's label is the
  list of them, so one row asks one thing. Optional parts are folded, open
  if the file has any. Every field is written as it's left, one edit and
  one undo: no Apply, since nothing is held back. A feed's alone has one
  (Add feed, Apply): its numbers mean nothing apart. A refusal is said
  under its field, the file as it was. Never a number of reflux's own in a
  field: a default is said in the empty field, greyed ("lowest inlet"). It
  goes where it covers neither its block nor, if it can, the streams, and
  is never wider than the canvas.
- **A specification's form** (M15's D7) is on the diagram too, beside what it
  varies, a unit's form in its look and its keys: what it varies and between
  what, what that has to meet, and *Found*, what the last solve gave. While
  it's open the diagram boxes what it varies and what it reads, a dashed line
  between them (D19).
- **A form that can't be half in the file waits** (M15's D10): a new
  specification, study or optimisation, or one with a field emptied. Its
  rings are what's still needed, its row in the tree has one too, and its foot
  says which it is ("Needed before it goes in the file"), with *Discard*, or
  *Put back the file's*. A number beside an expression is its worth at the last
  solve, in the secondary colour, since nobody typed it.
- **Vary this…** (M15's D8): ↔ at the end of a unit's own number opens a menu,
  a specification, a study or an optimisation of it, in the place a ring would
  have: a number still needed has none to vary. One a specification varies
  has no ↔ either; under it is whose it is.
- **A button that can't do its work yet says why** instead of greying: Run goes
  to the first field still needed.
- **Right, the results** (288 px), there once there's a solve: the
  selection's heat or work in words that carry its direction ("Heat
  removed 696330 W", "Power produced"), its streams in and out side by
  side, a stream's composition, an exchanger's or a shortcut column's own
  numbers, then *Energy of the flowsheet*, every heat and work, a click
  selecting its unit. Three streams or more take the symbols (T, P, F, H)
  for the names, so a drum's fit without scrolling. In the Simulation tab
  it's the details of the compound or model selected. Nothing is edited
  here: one place for each setting.
- **Bottom, results** (tabs): Streams (a quantity a row, the streams
  across; groups chosen by toggles and kept between sessions: State,
  Molar flows, Mass flows, Mole fractions, Mass fractions, and each phase
  any stream has, its share, H, S, V, transport and composition, a dash
  in a stream without it; the streams chosen, all by default; Copy, the
  streams shown as the solve's CSV cells, tab-separated for a
  spreadsheet; Export CSV…, `reflux solve --csv`'s file byte for byte),
  Messages (with F8 and Shift+F8), Convergence (each block that iterated,
  its units named and what finished it, "by Broyden, after 5 steps by
  Newton", a pass a row and a column for each tear and spec by name, the
  largest last; *How it's solved…* opens the Simulation tab's Solver), Plots (the plots asked for by *New plot…*, none
  until then, each with a cross to take it off, and a small preview of one
  chosen). *New plot* lists every kind with what it's of, or what it needs
  before it can be made ("needs a heat exchanger"). Hidden and brought back by Ctrl+J (as in VS Code) or the double
  chevron at its tabs' right; hidden, the status bar has "Results" to
  bring it back. Its height and whether it shows are kept.
- **Status bar:** the state and its time (Solved in 21 ms), the solver
  and its passes, the balance, the basis; while a run is under way, what
  runs and how far ("Running temperature, 12 of 50 points…", "Solving,
  pass 3…"), a bar where the points are counted, and Stop. It reports and
  sets nothing (the owner's notes, 2026-12-23): the theme is Settings', the
  unit set the Simulation tab's, Auto-solve the toolbar's. Its buttons only
  show something: Results, there while the results pane is hidden, and Not
  finished, there while something is still to do, which opens Messages.

## Navigation

- **States in the tree,** from the service's diagnostics and the last
  solve: complete (no mark), not finished (a hollow mark, what's still to
  do on hover: no unit or component yet, a setting not given, an open port,
  a feed no unit takes; never an error's colour), warning, error, unsolved,
  failed. A section
  shows the worst state of what it holds, so a problem is visible from
  the top.
- **F8 goes to the next problem,** Shift+F8 the previous, whatever has the
  focus: the diagram selects the unit, a form its field, the text its
  line. A thing still to do, clicked in Messages ("Give expander1 its
  efficiency."), opens the unit's form at that field.
- **Selection is one:** select a unit in the tree, the diagram, the text
  or a message, and the others follow; a product or a feed's tag is its
  stream's row, and the empty canvas clicked clears it.
- **Zoom is the interface's:** Ctrl+Plus, Ctrl+Minus and Ctrl+0, from 67%
  to 200%, kept between sessions; the diagram's own is the wheel's and its
  buttons', and Home fits it.
- **Go to anything** (Ctrl+P) and **Commands** (Ctrl+Shift+P), each
  command with its shortcut, so nothing is reachable only by mouse.
- **Breadcrumbs** above a form: `reference.toml › Units › drum ›
  Specification`.

## The basis

The basis is the components, the models, the reactions and the units of
measure: what DWSIM puts in its configuration window and HYSYS in its
properties environment. In reflux they are the first four sections of one
document, the flowsheet's **Simulation** tab (its fifth is how recycles are
solved, below), pinned first among its tabs
(the owner's notes, 2026-12-21): the sections listed on its left (Up and
Down move between them), each opened from the basis chip, Ctrl+Shift+,
(Ctrl+, stays the application's settings), the Basis menu or Ctrl+P,
beside the diagram. Each change is a text edit (D5), checked as it's
made, so a basis that won't load says why before it's saved. Every
section's tables follow the table rules below.

### Components

One list, as DWSIM's, under a search box:
- **In this flowsheet,** pinned at the top and ticked: the compounds in
  their order (drag to reorder), each with formula, CAS, M, Tc, Pc and ω.
  Unticking one (or Delete) first says where it's used (a feed, a
  reaction, a pair) and offers to take it out there too.
- **The database's matches** below: every compound in the data root and
  the file's own directories, searched as you type by name, synonym,
  formula or CAS number. A tick (or Enter) adds one.
- **Each row marks the models it has parameters for** (UNIFAC's and
  Dortmund's groups, PC-SAFT, CPA), so a model isn't refused later:
  methane has no UNIFAC groups in its file, and the list shows it.
- The inspector shows the selected compound's identity, constants,
  coverage and source file.

Side by side, the flowsheet's list and the database's clipped both at
1440 px (step 0 tried it), hence one list.

### Models

- **The flowsheet's models:** the default and each named one (format 6),
  with the units on each.
- **The model:** a family (equation of state, activity coefficients,
  EoS/Gᴱ, water) and its choices (equation, α, mixing rule, liquid and
  vapour models, Poynting, Henry's solutes, missing pairs), each with a
  line on when it suits; changing the family keeps what still applies.
- **Coverage for this flowsheet's components:** which compounds the model
  has no parameters for, and which pairs fall to a default.
- **Binary parameters:** the pairs as a matrix (kᵢⱼ) or a list (NRTL's
  τ and α, as expressions in T), each cell with its source on hover
  (`pr.ipd line 115`), a pair set by hand marked, a missing pair in the
  warning colour. "Fit…" opens a fit of the selected pairs (M8's fits).

A reaction's type and its sets are the application's, not the file's (the
owner's notes, 2026-12-21): the file keeps a reaction as chemistry, its
equation and a rate law if it has one, and each reactor says how it uses
it (a conversion reactor its `conversions`, a PFR or CSTR its
`reactions`, an equilibrium reactor the ones it balances). So one
reaction can be a PFR's kinetics and an equilibrium reactor's at once.

- **The list:** sites, reactions and definitions, each with its state
  (the reformer's site Ni carries `check`'s warning on K_H2O); under it
  *New* Conversion, Equilibrium or Kinetic, which opens an empty table of
  the simulation's components (below) and adds the reaction on *Add*. A
  kinetic one comes with a power law of mass action, k = 1 in the unit
  its orders need, and K from the Gibbs energies, so the file still
  loads.
- **A reaction:** its equation typeset (Temml), ⇌ where it runs both
  ways (an equilibrium reaction, or a rate with a K), → where it doesn't
  (a conversion, or a rate with K none), with ΔH°, ΔG° and K at a chosen
  T beside it. *Edit* opens the table: each of the simulation's
  components with its formula and a signed coefficient (below zero a
  reactant, above a product, blank not in it; whole, decimal or a
  fraction), the equation it makes shown and checked by the service as
  it's typed, written back on *Apply* with each species named as the
  equation had it. A species the table can't match is named, as left
  out.
- **Its type** (Conversion, Equilibrium, Kinetic) decides the form: a
  rate law makes it kinetic, a conversion reactor running it a
  conversion, else equilibrium; a type chosen for a reaction no reactor
  runs yet is the application's, not written in the file. Under it, the reactors that run it and as what,
  or that none does yet.
- **A kinetic reaction's form** in labelled groups: the rate law; the
  rate constant (A and Eₐ with their units); the orders; equilibrium (K's
  source, the driving force); adsorption (site, power); the basis
  (partial pressure, fugacity, concentration or mole fraction, per
  catalyst mass or volume); the rate as reflux reads it, typeset;
  `kinetics check`'s notes and warnings under it. A change of basis
  rewrites k's unit in the same edit and keeps its number, saying so: no
  factor converts one basis's k to another's, so it's to be fitted again.
- **Reaction sets are the reactors' choices:** a matrix of reactions
  against reactors, each cell whether that reactor runs that reaction,
  as DWSIM's sets are ticked. A reactor left to its default (every
  reaction it can run) is shown so. A conversion reactor's row ticks its
  steps, and under the matrix each of its steps has its base component
  (a reactant) and conversion (0 to 1, or an expression in T), run in
  turn.
- **At a state:** T, P and a composition give each rate's factor table
  (`kinetics explain`) and K(T) and the rate against T as small plots.

### Units of measure

The unit sets (SI; SI with bar, °C and kmol/h; field units; your own) as a
table of quantity and unit, the one shown pressed in its column's header,
the one place a set is chosen (the owner's notes, 2026-12-23). A unit set
changes what's shown, never the file. *Step 8:* a set of your own is a
column of its own, begun as a copy of the set shown ("New unit set from the
one shown"), its name typed in its header (a name of reflux's, or one
taken, refused with why), each quantity's unit chosen from the service's
list for it (quantity's common units that show a difference too, so no
gauge pressure), and removed with Remove, SI shown in its place. Your sets
are kept with the settings, in every window.

### Solver

How recycles are solved (M13): the four methods, each with a line saying when
it's the one to choose, the tolerance, the most passes, and the streams torn,
which can only be read here. What's left at its default isn't written, and
with everything at its default the file has no `[solver]`.

### A new flowsheet

File › Start page (M15's step 9, the mockup the owner approved on
2026-12-23) has a rail at the left, as wide as the tree: the logo, New
flowsheet, Open…, and what needs no flowsheet (the steam table, the unit
symbols, the shortcuts). Beside it:

- **Recent,** the latest files drawn on one sheet, hairlines between them
  and no gaps: as many across as fit at 320 px each, one to four, so the
  row is always full. Each has its last result's mark and streams coloured
  by phase, its name, when it was opened (today, yesterday, days ago, then
  the date), its model and counts, and its folder's last two names. The
  older ones are a table below.
- **What a colour says is true of the file as it is.** A result is kept
  with a fingerprint of the text it was solved from. A file that has
  changed since is drawn in ink, with the mark for not solved.
- **A file that has gone** says so where its drawing was, with Find it…
  and Remove from list. One that can't be drawn says why, in a sentence.
- **Examples,** one row, and All examples…. The first time, with no recent
  files, they're all there is: up to eight to start from, in whole rows.

Names are on a drawing only where they can be read. A drawing's lines keep
their width and their arrowheads their size however small it's shown. In a
split narrower than 640 px the rail is a row above. With the page in front
the tree, inspector and results are hidden, and the toolbar keeps open and
save alone (the owner's notes, 2026-12-21).

**Help › Examples** has every example, a heading and a sheet of drawings to
each level. Opening one makes a copy with no file, solved at once.

An example with a lesson has the word Lesson at the foot of its cell, here
and on the start page (2026-12-27). It's a control of its own, after the
example by Tab, and opens the lesson's PDF in the user's browser, so nothing
in the window changes. One without a lesson has nothing there: no word in
grey, since there's nothing to wait for. If no browser opens, Messages says so,
with the address.

"New flowsheet" writes the file's header and opens
Components with the model's family above it: DWSIM's wizard's order
(components, model, units), on the editors themselves rather than in a
modal wizard. The diagram is next, empty, with its palette.

## Components

- **Buttons:** 24 px high; a 16 px icon, or icon and word for the main
  actions (Solve). A toggle shows its state by a sunken ground and a rule.
  No filled colour buttons but Solve's green icon.
- **A form's actions** (step 15, the owner's note of 2026-12-22: Explain
  looked like one more field): a push button, `--push`'s grey ground over
  a darker lower edge (`--push-edge`), a `--rule-strong` border, its word
  centred in 600, so it stands up where a field is a white inset box with
  its value at the right. Pressed, its ground darkens and the edge goes.
  The form's default action (Apply, Explain, Calculate, Run) has the
  accent's border and word; no ground is ever the accent. The toolbars'
  and lists' buttons stay bare.
- **A check's verdict with numbers:** a mark and its word ("Balanced"),
  then the numbers as a grid of name, value and unit, the name and unit in
  `--text-2`, the value in `--text`, never a status colour run into one
  line.
- **Menus by the right button** (the owner's review, 2026-12-23): on a
  unit, a feed, a product, a stream and the empty drawing, each its own
  commands and no other's, headed by the name and type of what it's of, so
  a click that missed is seen. 22 px rows, the key at the right, a rule
  between kinds, the one that removes last. By keyboard, Shift+F10 or the
  menu key; the arrows, Enter, Esc. No menu of the web view's but cut, copy
  and paste in a field.
- **Inputs:** 22 px, a 1 px `--rule-strong` border, the value
  right-aligned, the unit after the field in `--text-2`. Read-only values
  have no border and a `--bg-sunken` ground.
- **Tables:** 22 px rows, a 1 px rule under each, a sticky header on
  `--bg-chrome`, numbers right-aligned, the property's name left, its unit
  in its own column. Streams across, properties down, as process
  engineers read them.
- **Tabs:** text only; the active one on `--bg` with a 2 px accent
  underline; a document's tab has its close box on hover.
- **The tree:** 16 px indents, chevrons, a 22 px row; the selected row on
  `--accent-bg` with a 2 px accent bar on its left; section headings in
  11 px upper case.
- **State marks:** 8 px: a filled dot (solved, complete), a hollow ring
  (not finished, unsolved), a triangle (warning), a square (error or
  failed), a dash (a note), each in its colour and with its word beside
  it or on hover.
- **Section labels** in forms: 11 px, 600, upper case, spaced.
- **Icons:** our own set on a 16 px grid, 1.25 px strokes, round joins,
  `currentColor`; no icon font.
- **Messages:** a row each, its severity's mark and word, the unit and the
  line as links that select both.
- **Focus:** a 2 px accent outline on whatever has the keyboard.

## The diagram

- **Symbols** in the style of ISO 10628: line art, one stroke width
  (1.25 px), white fill, no colour, one set drawn together (step 11). A
  vessel is a capsule, a valve a bow-tie, a pump a circle with its
  triangle, a heater a circle with its arrow, a mixer and a splitter
  triangles; feeds and products are tags with the stream's name.
- **Streams** are 1 px, orthogonal, with a filled arrowhead at the inlet;
  their names in 11 px `--text-2` beside a straight run. Energy streams
  are dashed.
- **Names:** a unit's below it, a vessel's beside it, where its symbol
  puts it; a stream's above its longest straight run across, else below
  it, else beside a run down. Every name is kept off every line, block
  and other name, and off each state's mark: a unit's tries below, above,
  above and clear of its own mark, beside its middle, top or foot, then
  further out; a stream with no free place is unnamed on the
  drawing, and named on hover over its line. A stream whose tag names it
  isn't named again.
- **The grid:** 8 px minor, 40 px major lines, shown or hidden; blocks and
  bends snap to it. Places are whole cells in the file, so Alt holds off
  the guides alone.
- **Flip:** horizontal, vertical or both, each from the unit's own; its
  ports and their sides mirrored, its name and letters never (they're
  read). Ctrl+Shift+H, Ctrl+Shift+V.
- **The view:** the first drawing fitted to the document, and kept fitted
  as the window settles until it's panned or zoomed; the wheel zooms about
  the pointer, Shift+wheel, the middle button or Space and drag pan.
- **Keys** with the diagram focused: the arrows nudge the selection a
  cell (Shift five) or pan with none; Delete removes (its streams joined,
  so the file still loads); F2 renames in place; Ctrl+A, [ and ] select;
  Esc clears. Each is one edit, undone with the text's (D5).
- **An edit is built on the drawing,** so one made as the text changes
  (just after an undo or a keystroke) waits for the drawing to be of the
  text as it is, the service having checked it: moments, or as long as
  the service is loading behind a long solve. The diagram is marked busy
  meanwhile, and a note says so after 10 s.
- **Ports:** a small circle on each port of the unit under the pointer or
  selected; drag from one to another to connect them. An open port (no
  stream yet, file format 9) is always shown, a ring in the drawing's ink:
  it's still to do, not wrong (the owner's review of 2026-12-23). Its hover
  says which way to drag it.
- **Selection:** a dashed accent rectangle 6 px outside the symbol.
- **State:** a unit's state as the tree marks it, a small mark at its
  top right corner in the state's colour (a dot solved, a ring unsolved,
  a triangle warned, a square failed), its reason on hover; never a
  recoloured symbol.
- **A controller** (M13) is ISO 14617's circle with the letters of what it
  reads and does (LC, PC, TC, FC, AC for a composition), as wide as a valve,
  as near as it can be to what it reads and what it moves without covering
  anything. Two dashed lines are its signals: one from what it reads, one to
  what it moves. They cross streams and never a block, and each meets a block
  at a place of its own, straight across if it can. A click opens its form,
  the look and the keys of a specification's. It's on no stream and has no
  place of its own in the file: it follows the two.

## Reconciling and running through time

Both are documents opened from the tree, their setup at the top and what they
found beneath (M13; the owner approved the mockups on 2026-12-27).

- **A reconciliation's setup:** a row to each reading, what was read, its
  value, its error, and beside them what the last solve has there; a tick
  leaves one out and keeps it in the file. *Paste a table…* takes the rows as
  copied from a spreadsheet and says what it read before anything's added.
  Then what may move, each between limits if it has them.
- **What it found** begins with the verdict in a sentence ("The readings
  don't agree"), and names the instrument to look at. Then each reading:
  measured, reconciled, and by how many of its own errors they differ, drawn
  as a bar on one scale. Then each input with its interval. *Use these
  values* writes the inputs it found, one edit and one undo.
- **A run's setup:** how long it lasts and from what, what changes and when,
  and **what sets each flow,** a line to each path from vessel to vessel. A
  flow nothing sets has its remedies beside it as buttons (put a valve on it,
  give the valve an opening, give it a flow), and so has a vessel with no
  start, or a valve with no size, where the run starts from the vessels' own.
  Each button goes to the field itself, on the diagram.
- **What it found** is plots over time on one time axis, pressures, levels
  and flows apart, since they share no unit. A line down all of them is the
  moment shown: drag it, or use the arrows, or *Go to the next change*. The
  results at the right and the Streams table are then of that moment, and the
  table says so ("start at 3.2 min") beside *Show the steady solution*. Two
  variables that are the same throughout (a valve's flow in and out) are one
  line with both names. From the fifth line of a plot a colour comes round
  again, dashed.

## Plots

Plots are documents: they open in the centre as tabs, beside the diagram,
two side by side, or in a window of their own. The Plots tab at the
bottom lists them and previews the selection's own.

Our own SVG chart (D13): 1 px axes with ticks outside, labels with units
(`T / K`), a light grid at the major ticks, curves at 1.5 px in the phase
colours or, for many series, in neutral greys with direct labels rather
than a legend; points as small open marks. A crosshair reads values in
the status line. Export as SVG, PNG and CSV.

Built in step 10 (`lib/chart.ts`, `Chart.svelte`, `lib/plots.ts`,
`PlotDoc.svelte`):

- **What each plots,** every point the service's tables give, in the
  session's units, nothing worked out in the frontend (criterion 8):
  - a phase envelope: dew points in the vapour's colour, bubble points
    in the liquid's, the two sides meeting at each critical point (a
    filled mark); the cricondenbar and cricondentherm open marks; an
    unstable critical point a cross; metastable points as open marks;
  - a binary diagram: each branch's bubble line (x) in the liquid's
    colour and dew line (y) in the vapour's, against T (a T–x–y at a
    pressure) or P (a P–x–y at a temperature); each azeotrope a filled
    mark;
  - a PFR's profile along its length (its volume where it has no length):
    T, P or every compound's molar flow;
  - a column's profile, its stages down the vertical axis from the top:
    T, P, the vapour and liquid flows, or the liquid's or vapour's mole
    fractions;
  - a heat exchanger's curves: each side's T against the duty;
  - a study's output against an input, with two inputs a line for each
    value of the other; a point with no value a gap.
- **The chart:** nice limits, a log axis's ticks at the powers of ten, an
  axis's ticks all ×10ⁿ where its largest is large or small, a true minus. Each label is
  placed where no curve crosses it: a mark's at the clearest of six places
  about it, a series' at the point of its own clearest of the curves, the
  marks' labels and the labels before it, kept off the frame's edges. The
  crosshair reads the nearest point within 24 px in the chart's own line
  beneath it (its series, then each axis's name, value and unit); a drag
  zooms, a double-click sees it whole. A stale plot is greyed and said.
- **Its document:** its choices in the toolbar (the envelope's stream, the
  binary's two compounds and where it's drawn, a profile's quantity, a
  study's input and output), Trace or Run and Stop where it's a run of its
  own, its outcome and time, Export SVG…, PNG… and CSV…. An envelope and
  a binary diagram are traced when first shown (milliseconds); a profile
  is the last solve's, and a study is run from its document or its own.
- **Export:** the SVG standalone, each element's style written in and the
  page's background behind it; the PNG that SVG drawn at twice its size;
  the CSV a row a point, `series,x [unit],y [unit]`, every digit, then
  the marks.
- **The Plots tab** lists the flowsheet's plots (the tree's Plots rows:
  the envelope and binary diagram always, each PFR, column and heat
  exchanger, each study) and previews the selected unit's own, T along
  its length, compact (no reading, its axes' titles at their ends). The
  inspector lists the selection's plots as links.
- **Tokens:** `--curve` (1.5 px), `--plot` (the least height of a plot
  document's chart), `--preview` (the preview's height).

## Motion and feedback

- No animation. A run shows how far it is in the status bar, with Stop
  beside it: a determinate bar for a study's points; a solve's passes
  counted (how many it will take isn't known).
- A result that's out of date (the text changed since the solve) is shown
  greyed with "stale" in its header, never hidden.
- Errors stay in Messages and at their line until fixed.
