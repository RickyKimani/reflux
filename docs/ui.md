# The application

reflux's application is a window over the same reflux as the command line:
it starts `reflux serve` beside itself and speaks to it ([service.md](service.md)).
The flowsheet's file is the model. Whatever you change, in a form, a table
or on the diagram, is an edit of the file's text, made by reflux and shown
in the text at once, undone by Ctrl+Z with the text's own edits. So the
file stays what `reflux solve` reads, every number and comment where you
left it, and nothing is kept that the file can't say.

The screenshots below are the browser tests' (`ui/e2e/app.test.ts`), taken
on Windows and held there pixel for pixel, so they are the application as
built. Each has its dark twin beside it (`_dark.png`).

![The main window](../ui/e2e/screens/main_window.png)

## Installing

- **Windows 10 and 11:** `reflux_0.13.0_x64-setup.exe` installs for you
  alone, in `%LOCALAPPDATA%\reflux`, with no administrator's rights. It
  needs Microsoft's WebView2, which Windows 11 has; on Windows 10 the
  installer fetches it if it's missing. The installer isn't signed, so
  Windows' SmartScreen asks before it runs.
- **Linux:** the `.deb` (`sudo apt install ./reflux_0.13.0_amd64.deb`) or
  the AppImage. Both need WebKitGTK 4.1. The `.deb` also needs glibc 2.38
  or later (Ubuntu 24.04, Debian 13) and the AppImage glibc 2.43 (Ubuntu
  26.04), so neither runs on Ubuntu 22.04. The window draws with WebKitGTK
  there, so text and lines may differ a little from the screenshots.
- **From the source tree:** Node 24, pnpm 10, Rust and V, then from
  `ui/`: `pnpm install`, `node tools/sidecar.mjs -cc gcc -prod` (reflux
  built for the window) and `pnpm tauri build`. `pnpm tauri dev` runs it
  from the sources.

Each has the licences of everything in it, in `THIRD-PARTY-LICENSES.txt`,
which the build writes (`ui/tools/licences.ts`). A library under a licence
that `licences.ts` has not agreed to stops the build.

Each comes with reflux itself and its data, so a file opened in the window
solves as `reflux solve` solves it. The command line isn't put on your
PATH: the window's copy is its own.

## The window

One window, no modes: the basis, the diagram, the text and the results are
open together.

- **The menu bar:** File, Edit, View, Flowsheet, Basis, Run, Tools and
  Help, and at its right **Go to anything** (Ctrl+P).
- **The toolbar:** open and save, undo and redo, **Solve** (F5), Stop,
  **Auto-solve**, and the basis chip (the model and its components: it
  opens the Simulation tab, where the unit set is chosen too).
- **The tree,** at the left: the flowsheet's Diagram, Feeds, Units,
  Streams, Specifications and Controllers, then its Studies, Optimisations,
  Fits, Reconciliations, Dynamic runs and Plots. Each row has its state: a dot once solved, a ring unsolved or not
  finished, a triangle for a warning, a square for an error or a failure,
  with why on hover. A section shows the worst of what it holds, so a problem shows
  from the top. F8 goes to the next problem and Shift+F8 the one before.
- **The documents,** in the middle: the flowsheet's Simulation tab (its
  basis, pinned first), its diagram and its text, each run's results, each
  plot. Ctrl+\\ splits them side by side; View › Move to new window puts
  one in a window of its own, for a second screen.
- **The results of the selection,** at the right, once there's a solve: a
  unit's heat or work and its streams in and out side by side, a stream's
  state and composition, an exchanger's or a shortcut column's own numbers,
  and every heat and work in the flowsheet. In the Simulation tab the pane
  has the details of the compound or model selected.
- **The tables,** below: Streams, Messages and Convergence, and the
  flowsheet's Plots. Ctrl+J hides and shows them.
- **The status bar:** how the last solve went and how long it took, its
  solver, passes and balance, and the basis; while a run goes on, how far
  it has got and Stop. It only reports: each setting is set where it
  lives, the theme in Settings, the unit set in the Simulation tab and
  Auto-solve in the toolbar.

Selection is one: choose a unit in the tree, on the diagram, in the text
or in a message, and the others follow.

## Opening and starting a flowsheet

The first time, the start page offers examples: flowsheets that are
already solved, from one flash drum to a fuel cell with its own reformer.
Click one and a copy of it opens, so you can change anything and the
example stays as it was; Save asks where to keep yours. At the top of each
one's text (Ctrl+E) is what it does, what to look at and what to try.
**All examples…**, and **Help › Examples**, has all twenty-five by level,
the easiest first.

Eighteen of them have a **Lesson** under them, which opens in your
browser: a PDF of three pages with how to build the flowsheet step by
step, why it answers as it does, a sum by hand to check it with, and
things to try. It's on GitHub, so it needs a network.

![The start page, the first time](../ui/e2e/screens/start_page.png)

After that it has the files you opened last, the latest ones drawn. Each
stream is in the colour of what was in it at the last solve: vapour,
liquid, both, or no flow. The mark beside a name says how that solve went.
A file that has changed since then, in another program say, is drawn in
plain ink and marked as not solved. Older files are in the table below, and
a file that has gone says so, with **Find it…** for where it is now and
**Remove from list**.

![The start page](../ui/e2e/screens/start_recent.png)

**New flowsheet** (Ctrl+N) begins an untitled one with its
Components in front, as DWSIM's wizard begins, and Save asks where to keep
it; **Open…** (Ctrl+O) opens any `.toml` reflux reads, flowsheets and files
of reactions alike. A flowsheet with a unit opens in
its diagram, any other file in its text; Ctrl+E switches, and each tab
keeps the view you left it in.

Saving writes the whole flowsheet to a new file beside the old one, which
then takes its name, so if the application crashes or the power goes in the
middle of a save, the old text or the new is still whole on the disk. That can
leave the new file behind, named like `flowsheet.toml.saving-3f9a1c07`: if your
flowsheet opens as you left it, delete it. Exported tables and plots are
written the same way.

## The diagram

![The diagram](../ui/e2e/screens/diagram.png)

Units are drawn in the style of ISO 10628, line art in one stroke, every
stream orthogonal with its arrow at the inlet. **Help › Unit symbols**
shows all twenty. A flowsheet can be built here from start to finish
without opening its text.

- **The palette,** at the diagram's left edge, holds all twenty unit
  types by name, in groups, and a feed and a controller besides. Type in **Find a unit** to narrow it, by the
  unit's name or by what it's called elsewhere (cooler, turbine, throttle);
  Enter puts the first one down. Drag a unit onto a stream, or click it and
  then the stream: it goes in on that stream. Dropped anywhere else, it
  goes in with its ports open. **«** folds the palette to its symbols.
- **A unit's form** opens beside it when it's put down, and at every click
  on it after.

  ![An expander's form, just dropped on a stream](../ui/e2e/screens/unit_form.png)

  Its connections come first: the stream on each inlet, to choose, and the
  name of each outlet's stream. Then a row for each thing reflux needs to
  know. Where any one of several will do, an outlet pressure or a pressure
  drop, the row's own label is the choice. Each number has its unit beside
  it, and a fraction may be typed as a percentage, `80%`. A hollow ring
  marks what's needed before the flowsheet solves; reflux makes up no
  number for you. Each field is written to the file as you leave it, one
  step of undo, so there's nothing to save, and what the file can't take is
  refused at its field with why. A solve or a save writes the field you're in
  first, so F5 solves the number you see. The cross closes the form, and keeps
  what you've typed. Esc in a field you've typed in puts back what was there,
  and says so; pressed again, or in any other field, it closes the form. Drag
  the form by its heading if it's in the way.

  What a type may also be given is folded away under a heading (a column's
  side draws, a PFR's catalyst), open if the file has any of it. A column's
  form counts its specifications, how many it has of how many it takes; a
  reactor's lists the file's reactions, typeset, to tick.

  ![A column's form](../ui/e2e/screens/column_form.png)

- **An unfinished unit is kept.** The flowsheet can be saved, closed and
  opened again with settings or connections missing; only Solve waits for
  them. The status bar counts what's left, "2 things to do before it
  solves", and a click there lists them in Messages, where each opens the
  form at its field.
- **The right button** opens a menu on whatever is under the pointer: a
  unit's or a feed's settings, rename, flip, show in the text, remove; a
  stream's rename, a unit inserted in it, its phase envelope, disconnect;
  the empty drawing's add a unit or a feed there, select all, lay out, fit,
  grid and snapping. Shift+F10 or the menu key opens the selection's.

  ![A unit's menu](../ui/e2e/screens/unit_menu.png)
- **A feed** comes from the palette's first button, **Feed**. Drag it onto
  the drawing, or onto a unit's open inlet (ringed as you reach it), and a
  form asks for its name, its state (by temperature and pressure, by either
  with a vapour fraction, or by pressure and enthalpy), and its flow with
  mole or mass fractions or each component's flow, each number in a unit of
  your choice, your unit set's first. **Add feed** writes it as
  `[feed.NAME]`, joined to that inlet, and a feed the file couldn't load is
  refused in the form with why. An open
  inlet dragged to an empty place opens the same form. Click a feed to open
  its form again: **Apply** writes what you changed and nothing else. The
  cross does the same with what you've typed, and stays open if something
  has to be put right first. **Cancel** drops it, and so does Esc, which
  says so and closes the form when pressed again. A feed
  joined to nothing is kept until you drag it to a unit's inlet. By
  keyboard, Enter on Feed puts it at the selected unit's open inlet.

  ![A feed's form, dropped on a heater's open inlet](../ui/e2e/screens/feed.png)
- **Select** by clicking, Shift+click to add, or drag a band over empty
  ground; Ctrl+A selects everything, [ and ] step through the blocks.
- **Move** by dragging or with the arrow keys (a cell, Shift five). Guides
  pull a block into line with its neighbours; Alt holds them off.
- **Connect** by dragging from a port to another; ports show on the unit
  under the pointer. An open outlet dragged to an open inlet gets a new
  stream; dragged to nothing, it becomes a product. An open inlet takes a
  stream something makes, or a product's end.
- **A new flowsheet** (Ctrl+N) opens its Components: add one, and its
  diagram (Ctrl+E) takes feeds and units from the palette. Until the file
  loads, the drawing says why.
- **Flip** horizontally (Ctrl+Shift+H) or vertically (Ctrl+Shift+V); names
  stay readable.
- **Rename** with F2, the unit and every stream that names it; **delete**
  with Delete, its streams joined, so the file still loads.
- **Align** and **distribute** from the diagram's toolbar or the Flowsheet
  menu (Alt+Shift and an arrow, C, M, H or V).
- **Lay out** (Ctrl+Shift+L) draws the whole flowsheet again by its
  streams' order; laid out so already, it says so.
- **The view:** the wheel zooms about the pointer; Shift+wheel, the middle
  button, or Space and drag pan; Home fits. A unit put down or chosen
  elsewhere is brought into view.

Each change is one edit of the text, undone with Ctrl+Z. The places are
kept in the file, in its `[diagram]` table, in grid cells
([flowsheet-format.md](flowsheet-format.md), format 9): a file with none
is laid out when it opens, and keeps that drawing once a block is moved.

## The text

![The text](../ui/e2e/screens/editor.png)

The text is the file, in an editor that knows reflux's language: keys,
units, species and expressions coloured by what reflux makes of them,
problems underlined as you type with why, a hover's explanation of any key
or value, completion of keys, units, types and compounds, and Go to
definition on a name. **Messages** (Ctrl+Shift+M) lists the problems.

![Messages](../ui/e2e/screens/messages.png)

## The basis

The components, the models, the reactions, the solver and the units of
measure are the five sections of the flowsheet's **Simulation** tab (Ctrl+Shift+,, the
basis chip or the Basis menu). Each change is an edit of the file, checked
as it's made, so a basis that won't load says why before it's saved.

- **Components:** one list under a search box, the flowsheet's compounds
  ticked at the top and the database's 640 below, by name, formula or CAS
  number, the nearest names first. Unticking one says first where it's used.

  ![Components](../ui/e2e/screens/components.png)

- **Models:** the model's family (an equation of state, activity
  coefficients, EoS/Gᴱ, water) and its choices, each with a line on when
  it suits; which compounds and pairs it has no parameters for; and the
  binary parameters, each with its source on hover.

  ![Models](../ui/e2e/screens/models.png)

- **Reactions:** each reaction's equation typeset, with ΔH°, ΔG° and K at
  a chosen T; its coefficients edited in a table of the components, the
  equation checked as it's typed; New Conversion, Equilibrium or Kinetic;
  a kinetic reaction's rate law in labelled groups and typeset as reflux
  reads it; which reactors run which reactions, and a conversion reactor's
  steps.

  ![Reactions](../ui/e2e/screens/reactions.png)

- **Solver:** how recycles and specifications are solved, Wegstein's method,
  Newton's, Broyden's or direct substitution, each with a line on what it does; how
  closely; and in how many passes at most. Newton's takes fewest on a loop that's slow.

  ![Solver](../ui/e2e/screens/solver.png)

- **Units of measure:** SI, engineering (°C and bar) and field, and sets of
  your own, begun from the set shown (*New unit set from the one shown*):
  the one place a unit set is chosen. The results,
  the inspector and the hovers show numbers in the set chosen; the file
  keeps what you typed.

  ![Units of measure](../ui/e2e/screens/units_of_measure.png)

## Solving

**Solve** (F5) solves the flowsheet as `reflux solve` does; Stop
(Shift+F5) stops it. **Auto-solve** solves again 120 ms after each
change that leaves the file without errors, while a solve takes under a
second. Press F5, or run a study, while it's at work and yours comes
next, with whatever you've typed. The status bar has how it went. While
something is still to do (no unit or component yet, a setting not given,
a port joined to nothing, a feed no unit takes) it says how much is
left, and Solve shows the list in Messages instead of running.

- **Streams:** a quantity a row, the streams across, grouped by the
  toggles above (State, Molar flows, Mass flows, Mole fractions, Mass
  fractions, each phase); **Copy** for a spreadsheet, and **Export CSV…**,
  `reflux solve --csv`'s file byte for byte.
- **Messages:** the problems and the solve's warnings; F8 steps through
  them.
- **Convergence:** each block that iterated, which method solved it, and a pass a
  row, each tear and specification by name. **How it's solved…** opens the
  Solver's section.

![Convergence](../ui/e2e/screens/convergence.png)

## Specifications

A specification finds a number for you: it varies one that the flowsheet
gives, between a least and a most, until something you name is what you want.
Begin one with the **+** beside Specifications in the tree, from **Run › New
specification…**, or from a unit's own form, by the **↔** beside a number. Its
form opens on the diagram.

![A specification's form](../ui/e2e/screens/spec_form.png)

- **Vary** lists every number the file gives, by feed and by unit, each with
  its present value. One that can't change alone says why: a feed's mole
  fractions have to sum to 1, so one of them can't move by itself.

  ![Choosing what to vary](../ui/e2e/screens/choose_input.png)

- **Until** is what it has to meet. The button beside the field picks a stream
  or a unit, then what to read of it, then a component if there is one. Or type
  it: the names are offered as you go, and an expression may be anything the
  file can hold, `product.n[CH4] / feed.n[CH4]`. Under it is what it reads as,
  and what it's worth at the last solve.

  ![Choosing a variable](../ui/e2e/screens/choose_variable.png)

- **It goes in the file once nothing is missing.** Till then a hollow ring marks
  what's still needed, and the file is as it was. After that each field is
  written as you leave it, one step of undo, as a unit's are.
- **After a solve** the form says whether it's met, the value it found, and what
  that gives. One that can't be met says how near it came, in the units you
  gave its range in.

  ![A target out of reach](../ui/e2e/screens/spec_unreached.png)

- **While the form is open** the diagram boxes what it varies and what it reads,
  with a dashed line between them.

The unit whose number it varies says so in its own form, and a click there
opens the specification.

![Vary this, beside a unit's own number](../ui/e2e/screens/vary_menu.png)

## Studies, optimisations and fits

Each opens from its row in the tree as a document of its own: its setup at the
top, Run (Ctrl+F5) or Stop, what its last run did and how long it took, its
tables in the session's units, Copy and Export CSV… (the command's own
`--csv`), and Show in text. A study's point with no value says why on hover.
Begin a new one as you would a specification: the **+** in the tree, the Run
menu, or the **↔** beside a unit's number.

![A study](../ui/e2e/screens/study.png)

**A study's setup** varies one input or two, each evenly spaced between two
ends or a list of values, and reports as many expressions as you like, each by
a name of yours. Folded under them:

- **Sensitivities,** the derivatives of what you tick with respect to the inputs
  you choose, at every point. They're exact where the units give their own, and the
  results say which had to be differenced and why;
- **Solving,** how many points go from one cold start.

**Plot**, beside its results, draws them.

![A study's setup](../ui/e2e/screens/study_form.png)

**An optimisation's setup** varies as many inputs as you like, each between its
bounds and from a start of your choice, to minimise or maximise an expression,
subject to any constraints. **Use these values** puts the optimum in the
flowsheet, every input at once and one step of undo.

![An optimisation's setup](../ui/e2e/screens/optimisation_form.png)

**Run is always there.** If something is still needed it takes you to it. A setup
folds away to a line, so the results have the room.

![An optimisation](../ui/e2e/screens/optimisation.png)

![A fit](../ui/e2e/screens/fit.png)

## Reconciling a plant's readings

Instruments disagree: the flows into a mixer never quite add up to the one out.
A reconciliation finds the flowsheet nearest to all of your readings, each
trusted as far as its error says, and tells you if one can't be right. Begin one
with the **+** beside Reconciliations.

![A reconciliation's setup](../ui/e2e/screens/reconcile_form.png)

- **Readings:** what each instrument reads, picked or typed as an expression is,
  its reading, and its error as one standard deviation. Beside it is what your last
  solve has there. **Paste a table…** takes the rows from a spreadsheet, and says
  how it read them before it adds any. Untick a reading to leave it out and keep it
  in the file.
- **Free to move:** the flowsheet's inputs the readings are to settle, a feed's flow
  or a cooler's temperature, each between limits if it has any. You need at least as
  many readings as inputs, and more for anything to be checked.

After **Run** the first line is the verdict.

![A reconciliation](../ui/e2e/screens/reconciliation.png)

Each reading then has what it was, what it's reconciled to, and how far apart they
are, in standard errors. Dotted lines mark how far chance alone would take one. If the
readings don't agree, the one furthest out is marked, with **Leave it out** beside it.
A bad reading pulls the others with it, so leave out one and run it again before you
judge the next. **Use these values** puts the inputs in the flowsheet, as one change.

## Through time

A flowsheet's answer is where it settles. A run shows how it gets there: a drum
filling, a tank draining, what a valve closing does to a pressure. Only vessels hold
anything. Between them, everything is taken to settle at once.

1. **Give a vessel its size.** Open **Holds material in a dynamic run** in a flash drum's
   form: its volume, its level at the start, and its shape if you like. A tank and a CSTR
   have a volume already.
2. **Say what sets each flow.** A feed's flow is its own. Out of a vessel, put a valve on
   the stream and give it an opening, or give the vessel's outlet a flow.
3. **Add a run,** with the **+** beside Dynamic runs: how long it lasts, whether it
   starts from the steady solution or from what the vessels hold on their own, and what
   changes when, at once or over a time.

![A run's setup](../ui/e2e/screens/run_form.png)

**What sets each flow** lists every path from one vessel to the next. If something is
missing, it's in red with a button that takes you to where it's put right, and Run says
what it waits for.

![A run that can't start yet](../ui/e2e/screens/run_unready.png)

After **Run**, its pressures, levels, temperatures and flows are drawn over one time.
Drag the line across them, or use **At** below, and the results at the right and the
Streams table are of that moment. **Go to the next change** goes to what you had change.
**Show the steady solution** puts the table back.

![A run](../ui/e2e/screens/run.png)

**A controller** holds a reading at its set point by moving an input: a level, by the
valve below it. Drag one from the palette, or use the **+** beside Controllers. Say what
it reads and where it should be, what it moves, which way (does the valve open as the
level rises?), and its gain and times. The diagram has it as a circle, with a signal from
what it reads and one to what it moves. It acts in runs alone: a solve takes the
opening the file gives.

![A controller's form](../ui/e2e/screens/controller_form.png)

## Plots

Plots are documents too: a column's or a PFR's profile, an exchanger's
T–Q, a stream's phase envelope, a binary's T–x–y or P–x–y, a study's
outputs. A flowsheet has the plots you ask for and no others: **New plot…**
in the Plots tab, or a stream's right-button menu, offers each kind and says
what one that can't be made yet needs. The list is kept between sessions,
and the cross beside a plot takes it off. The crosshair reads values; the
wheel zooms; **Export** writes SVG or PNG, and **Export CSV…** the numbers
drawn, each its command's report to the bit.

![New plot](../ui/e2e/screens/new_plot.png)

![A PFR's profile](../ui/e2e/screens/pfr_profile.png)

![A phase envelope](../ui/e2e/screens/envelope.png)

![A binary's T–x–y](../ui/e2e/screens/binary.png)

## Tools

- **Steam table:** water at two of T, P, h, s, x and ρ, by IAPWS-95 or
  IF97, as `reflux water` gives it.

  ![The steam table](../ui/e2e/screens/steam_table.png)

- **Unit symbols:** every unit type's symbol, with its ports.

## Finding anything

**Go to anything** (Ctrl+P) finds units, streams, compounds, reactions,
keys, plots, recent files and commands by name; **Commands**
(Ctrl+Shift+P) lists every command with its key, so nothing is reached
only by the mouse.

![Go to anything](../ui/e2e/screens/go_to_anything.png)

## Keys

| Menu | Command | Key |
|---|---|---|
| File | New flowsheet | Ctrl+N |
| | Open… | Ctrl+O |
| | Save | Ctrl+S |
| | Save as… | Ctrl+Shift+S |
| | Close tab | Ctrl+W |
| | New window | Ctrl+Shift+N |
| | Settings | Ctrl+, |
| Edit | Undo | Ctrl+Z |
| | Redo | Ctrl+Y |
| | Go to anything | Ctrl+P |
| | Commands | Ctrl+Shift+P |
| View | Switch between the text and the diagram | Ctrl+E |
| | Fit the diagram | Home |
| | Zoom in, out, reset: the whole interface | Ctrl+Plus, Ctrl+Minus, Ctrl+0 |
| | Split right | Ctrl+\\ |
| | Next tab, previous tab | Ctrl+PageDown, Ctrl+PageUp |
| | Messages | Ctrl+Shift+M |
| | Toggle bottom pane | Ctrl+J |
| Flowsheet | Align left, right, top, bottom | Alt+Shift+Left, Right, Up, Down |
| | Align centres, middles | Alt+Shift+C, Alt+Shift+M |
| | Distribute across, down | Alt+Shift+H, Alt+Shift+V |
| | Flip horizontally, vertically | Ctrl+Shift+H, Ctrl+Shift+V |
| | Lay out automatically | Ctrl+Shift+L |
| | Next problem, previous problem | F8, Shift+F8 |
| Basis | Simulation settings | Ctrl+Shift+, |
| Run | Solve | F5 |
| | Stop | Shift+F5 |
| | Run the analysis shown: a study, an optimisation, a fit, a reconciliation or a run | Ctrl+F5 |

On the diagram: Enter opens the selected unit's form, Shift+F10 its menu;
the arrows nudge (Shift five), Delete removes, F2 renames, Ctrl+A selects
all, [ and ] step through the blocks, Esc closes the form, then clears the
selection. **Help ›
Keyboard shortcuts** lists them all.

## Settings

**File › Settings** (Ctrl+,) holds the application's own:

- **The theme:** the same as the system, light, dark, high contrast light
  or dark, Catppuccin Mocha or Gruvbox Dark. The first follows the system
  as it changes. If you use one of Windows' own contrast themes, reflux
  takes its colours for the window and draws the diagram and plots in high
  contrast, whatever is chosen here.
- **What plots are exported in:** light, for white paper, or the theme
  shown.
- **The zoom** of the whole interface, 67% to 200% (also Ctrl+Plus,
  Ctrl+Minus and Ctrl+0).
- **The figures** numbers are shown to.

The rest is set where it's used, each in one place: the unit set and your own sets in the
Simulation tab's Units of measure, Auto-solve in the toolbar (and Run ›
Auto-solve), the grid and snapping on the diagram's toolbar. All of it,
with the stream table's groups, the panes' sizes and the files you opened
last, is kept between sessions in the window's own storage. A flowsheet's
own choices, its model, units and layout, are in its file.

## How quick it is

Against DWSIM's application on the same laptop, and against the targets
M14 set itself (start, opening, a keystroke's diagnostics on a 1,050-unit
file, a solve to its table, the diagram's frames):
[benchmarks.md](benchmarks.md#m14-the-application-opening-and-solving-beside-dwsim).
