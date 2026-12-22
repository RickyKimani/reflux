# M14 plan — the UI

M14 gives reflux a desktop application. Everything in it calls reflux
through one service, and every action it offers can also be done from a
script:

- `reflux serve`, a headless service over stdio: the only thing the
  application talks to (I6, K1);
- an editor for flowsheet files, whose colours, errors, hovers and
  completions come from reflux's own parser;
- a process flow diagram of the same file, with a grid, snapping,
  alignment, orthogonal streams and automatic layout (K2);
- solving with progress and cancelling, a stream table in a chosen set of
  units, messages that point at the unit and the line;
- plots: phase envelopes, binary diagrams, studies, and a PFR's and a
  column's profiles (K3).

It's planned as the others were: research first, then exit criteria,
decisions and steps. The roadmap entry is in [roadmap.md](roadmap.md). The
conversation that led here (2026-12-14) settled the shell, the process
model, the look and three features the owner asked for by name: a grid,
alignment, and highlighting for the expression language's `in` binding.

Status: **approved** by the owner on 2026-12-15, as drafted: exit
criteria 1–14, decisions D1–D22 and steps 0–18 in bundles A to E. The
approval settled the two decisions that needed the owner's eye most:
- D1, one milestone, not split (not M14a then M14b).
- D6, the diagram's layout in the flowsheet file itself, a `[diagram]`
  table (file format 9), not a file beside it.

The design system (D8) was **approved** by the owner on 2026-12-15, with
plots as documents in the centre rather than small in the bottom tab (his
question that day). In the same message he asked for the layout to be
measured again against the best engineering software, for reflux to be
its own while being easy to find one's way in, and for changing models,
adding components and tweaking reactions and their sets to be as easy as
DWSIM makes them. That review amends D8, D17, criteria 3, 7 and 11 and
steps 3, 4, 7, 8, 9 and 10 ("Amended in step 0", step 0's write-up has
the review), and the owner **approved them as amended** the same day,
so bundle C waits on nothing of the design.

## Goal

- **Nicer to use than DWSIM,** the README's first complaint. Engineering
  software that looks the part: dense, calm, every number with its unit.
  Not a web dashboard (D8).
- **The text is the model.** The file is what's saved, versioned and
  diffed. The editor and the diagram are two views of it, and an edit in
  either is a text edit that keeps every other byte (D5).
- **reflux never takes the window down.** It runs in its own process, so a
  crash is a message and a restart, not a lost session (D3).
- **Everything from a script** (the roadmap's exit). Every action is a
  text edit any script can make, or a service request whose answer is the
  command line's or Python's, byte for byte (D19).
- **Tauri now, vulpi later** (the owner's word, 2026-12-14). The shell is
  one small module, so the move swaps it and keeps the application (D2).

## What the research found

### The machine

Checked on 2026-12-15:
- Node 24.22.1, npm 11.19.1, pnpm 10.11.1.
- Rust 1.100.0, `stable-x86_64-pc-windows-msvc` the default; Visual Studio
  Build Tools 18.
- WebView2 158.0.4370.61.
- No Tauri application has been built here yet, so Smart App Control's
  answer to cargo's build scripts and to an unsigned application is
  unknown. It's the owner's setting: step 0 tries a throwaway application
  first, and nothing works around it.

### reflux's edges, as a service would use them

- **The command line** has `solve`, `study`, `optimize`, `fit`,
  `kinetics`, `water`, `envelope` and `demo`, with `--json`, `--csv` and
  `--trace`. Each prints a report whose JSON and CSV come from one struct
  (`flowsheet.Report`).
- **Positions.** A load error carries the line and key it's about
  (`FlowsheetError.line`, `key`). V's TOML parser gives each value's
  position, and reflux reads only its line (`flowsheet/section.v`,
  `line_of`). `flowsheet.check_text` already scans the text for strings,
  comments and nesting. Nothing gives a key's or a table's byte range yet,
  and comments are lost on a rewrite (`Loaded.write()` regenerates the
  file), so edits that keep the file's bytes need a scanner of their own
  (step 2).
- **Expressions** know the line and column of every node and every error
  (`expr/parse.v`, `where`). `in` is a keyword, as in `(T in degC)`, and
  also a unit, inches, as in `5 [in]`: only the parser can tell which, so
  highlighting by pattern would get it wrong (D11).
- **Unit types:** 19. M4's twelve (`mixer`, `splitter`, `valve`, `heater`,
  `pump`, `compressor`, `expander`, `flash_drum`, `decanter`,
  `component_separator`, `heat_exchanger`, `python`), the reactors' five
  (`conversion_reactor`, `equilibrium_reactor`, `gibbs_reactor`, `cstr`,
  `pfr`) and the columns' two (`column`, `shortcut_column`). Each needs a
  symbol (step 11). A `Section` notes every key its maker reads, which
  gives completion its keys per unit type (step 3).
- **Progress.** The solver has no callback while it runs: `--trace`
  prints the passes after. That was carried forward from M4 ("a solver
  callback for `--trace` as it happens"). `flowsheet` already takes
  optional interfaces (`Warm`, `Resumes`, `Energies`, `Classes`), so
  progress and cancelling come the same way, with no closure (D14).
- **Files to try it on:** 24 flowsheets in `testdata/flowsheets/`, the
  goldens among them, and none has a layout, so automatic layout is needed
  from the first open (D10).

### The shell

- **Tauri 2's sidecars:** a binary named in `bundle.externalBin`, shipped
  with its target triple in its name, started by the shell plugin's
  `Command.sidecar`. Starting it needs the `shell:allow-execute`
  permission, writing to its stdin `shell:allow-stdin-write`. The plugin
  can be driven from TypeScript alone (`spawn`, `write`, stdout events).
  How it splits stdout into events, and so which framing suits it, is for
  step 0 (D4).
- **Testing a Tauri application:** Tauri's documentation points to
  WebdriverIO with `@wdio/tauri-service`; `tauri-driver` is listed as
  pre-alpha on Windows, over Microsoft's Edge driver, whose version must
  match WebView2's. Playwright attached to WebView2 over its debugging port
  is the other route. Step 0 tries both (D15).
- **vulpi** (https://vulpi-apps.github.io/), read on 2026-12-14: v0.16.9,
  "early-adopter", MIT, built on V 0.5.3 (reflux is pinned to 0.5.2). Its
  backend runs inside the webview's process and answers typed commands;
  sidecars are a plugin. Its maturity ratings and benchmarks are its own.
  None of that changes M14; step 0 measures what moving would cost.

### The editor and the diagram

- **Monaco**'s newest release seen is 0.58.0. It takes semantic tokens
  from a provider (`registerDocumentSemanticTokensProvider`), as VS Code
  does, so reflux's parser can colour the text through the service.
- **Automatic layout:** elkjs (the Eclipse Layout Kernel; EPL-2.0, listed
  in one place as EPL-2.0 or GPL-3.0) has a layered algorithm with
  orthogonal routing. dagre is the smaller alternative. Neither licence is
  checked from its own files yet: step 0 does, and no GPL code goes in
  (the roadmap's "Not planned").

## Exit criteria

All checked by tests in CI on Windows and Ubuntu, but criterion 13's
timings and criterion 11's look, which is judged by the owner against the
screenshots the tests make.

1. **The service is a documented protocol.**
   - `reflux serve` speaks JSON-RPC 2.0 over stdio (D4), every method,
     notification and error in `docs/service.md` with its parameters and
     results.
   - It never panics and never stops reading: seeded fuzzing of frames,
     methods and parameters, as M10a fuzzed the C API, and its heap flat
     over 10,000 requests (M10b's measure).
   - A cancelled solve, study or envelope returns within a pass of being
     asked, and says it was cancelled.
2. **Everything from a script.** Every action in the application is one of:
   - a text edit, which a script can make to the file, or
   - a service request whose result equals the command line's `--json` or
     Python's for the same file, byte for byte.
   A table of every action and its twin is a test (D19).
3. **Edits keep the file.**
   - Every edit the diagram or the inspector makes is a text edit
     computed by reflux, and every byte outside it is unchanged: comments,
     key order, blank lines, quoting.
   - Each edit, applied and reloaded, gives the model it meant (checked on
     every golden flowsheet for every kind of edit).
   - Undo brings back the file byte for byte, whether the edit was made in
     the text or the diagram (one history, D5).
   - *Amended in step 0, approved on 2026-12-15:* the basis editors' edits too, held
     the same way: a compound added, moved or removed (with its uses, when
     asked), the model's family or an option changed, a pair set by hand,
     a reaction added or changed, a reactor's reactions ticked.
4. **The spans are the parser's.** The scanner's tables, keys and values
   agree with V's TOML parser on every file in `testdata/`, and on the
   fuzz's files (D5, step 2).
5. **The editor is reflux's own.**
   - Semantic tokens for every kind the file and expressions have: the
     `in` keyword and the unit after it, a bracketed unit (`[in]` is inches
     there), dotted names, species, constants, definitions, numbers.
   - Every refusal `load`, `check_text` and `expr` give appears at its
     range, checked against the cases their own tests already hold.
   - Hover: a quantity's value in SI and the session's units; a reading's
     scale; a unit's dimension.
   - Completion: the keys a unit type reads, stream and unit names, and
     after `in`, only units of the variable's dimension.
6. **The diagram is drawn, not dragged.**
   - Every one of the 19 unit types has its symbol, with its ports.
   - The grid is shown or hidden, blocks and bends snap to it, and
     alignment (left, centre, right, top, middle, bottom), distribution and
     same-size act on a selection, each by toolbar and key. *Amended in
     step 12, approved on 2026-12-22:* no same-size (D9).
   - Streams are orthogonal, bend on the grid, and cross no block.
   - A layout saved and read back is the same, cell for cell; a file with
     none gets one automatically (D10), the same every time.
7. **Results are reflux's numbers.**
   - The stream table's values are the report's, converted by `quantity`
     in the service (D12); copied or exported, they equal `reflux solve
     --csv` in SI.
   - Every message names its unit and, where there is one, its line, and
     opens both.
   - *Amended in step 0, approved on 2026-12-15:* every value shown says where it
     came from on hover, as the report does: a compound's file, a pair's
     bank line, a parameter file's source, a reaction's K, a conversion
     from what was typed. The basis editors' coverage (which compounds
     and pairs a model lacks) is the service's, the same as `load`'s
     refusals for the same file.
8. **Plots are reflux's points.** A phase envelope, a binary diagram, a
   study, a PFR's profile and a column's profile each plot the points
   their command or report gives, and export them as SVG, PNG and CSV.
9. **A crash is a message.** A killed or crashing service never closes the
   window: the application says so, keeps the unsaved text, and starts a
   new service, checked by killing it mid-solve in a test.
10. **One shell module.** Only `ui/src/shell.ts` imports from
    `@tauri-apps/*`, checked by a lint rule; the rest of the application
    runs in a browser against a service started by the test harness.
11. **It looks professional.**
    - The design system (`docs/ui-design.md`) is approved by the owner
      before any screen is built (D8).
    - No colour, size or font outside its tokens: a test reads the styles.
    - Every screen has screenshot tests, light and dark, on bundled fonts.
    - Its colours meet 4.5:1 contrast for text (a test), and everything is
      reachable by keyboard.
    - *Amended in step 0, approved on 2026-12-15:* it's easy to find one's way in.
      A test opens every item of the tree, every one of Go to anything's
      kinds and every command, and walks F8 through every problem of a
      file with planted ones, each landing on its unit, field or line.
12. **It installs.** CI builds a Windows installer (NSIS) and a Linux
    AppImage and `.deb`, with the service and the data root inside. Each
    installs on a clean machine (Windows Sandbox, an Ubuntu container) and
    solves the reference flowsheet.
13. **It's quick.** Targets set in step 0 from what it measures, then held
    as numbers that can't grow: start to window, open to colours and
    errors, keystroke to diagnostics on the largest file, solve to table
    (beyond the solve itself), and the diagram's frame rate with 100
    units. Opening and solving the reference flowsheet is timed against
    DWSIM's application, by hand.
14. **Released as v0.11.0,** with `docs/ui.md` (its screenshots the tests'),
    the README, the roadmap and the exit review.

## Decisions

| # | Decision | Choice | Why |
|---|---|---|---|
| D1 | Scope | One milestone: the service, the editor, the results, the plots and the diagram, ending in v0.11.0. Not in M14: below. | The diagram's edits and the editor's share one machinery (D5), and the exit criterion needs both. The alternative is a split at the diagram, M14a then M14b, which gives a release sooner with a text-first application. The owner's to choose. |
| D2 | Shell | Tauri 2, its Rust side the template's alone. The frontend touches the shell only through `ui/src/shell.ts`: start, write to and hear from the service, open and save dialogs, the window's title and menus. vulpi later, not in M14. | The owner's word (2026-12-14). Rust's shell has no collector beside V's; with no Rust of our own, moving to vulpi is that one module and the packaging. |
| D3 | Process | reflux runs as a sidecar, `reflux serve`, one per window, never linked into the shell. Its work runs on a worker thread so it keeps reading (D14). A crash or exit is noticed, reported, and a new one started with the open text sent again. | V has no `recover`: a panic must not take a window down (agreed 2026-11-18). It keeps V's collector in its own process under any shell, vulpi's included. |
| D4 | Protocol | JSON-RPC 2.0 over stdio. The editor's methods take LSP's names and shapes (`textDocument/didOpen`, `semanticTokens`, `hover`, `completion`, `publishDiagnostics`, …), so `reflux serve` is also a language server for VS Code or Neovim; reflux's own are `reflux/*` (solve, study, envelope, edits, layout). Framing: one JSON object a line by default, LSP's `Content-Length` with `--lsp`; step 0 confirms which the shell plugin's stdout suits. Not HTTP. | stdio needs no port, no firewall prompt and no authentication, and is what a sidecar has. LSP's shapes are a known, documented contract, and give editors other than ours the same features for free. |
| D5 | The text is the model | The file is what's saved. The diagram and inspector ask the service for a change (`reflux/edit`: add, remove, connect, rename, set a value, move), and get back text edits on the document's own text, computed from spans (step 2), which keep every byte outside them. The editor applies them, so undo is Monaco's one history. An edit that wouldn't load is refused with why. *Amended in step 4, approved on 2026-12-15:* refused when the file loads and the edit would leave it not loading, with the first refusal's line and reason; a file that doesn't load yet (a keystroke half made) takes the edit, which can't make it worse by that measure. Several operations in one request are one edit: a unit between two goes with the `connect` that bridges it. | Comments, order and diffs survive; a script and the application edit the same file the same way; there's no second model to fall out of step. |
| D6 | The layout's place | **Drafted:** in the flowsheet file, in a `[diagram]` table at its end, which the solver reads past (file format 9). Positions in grid cells, integers, so no units: `[diagram.unit.heater] at = [24, 10]`, `flip = true`; `[diagram.stream.hot] bends = [[30, 10], [30, 14]]`. A file without it is laid out automatically, and the table is written only when the user moves something. **The alternative:** a file beside it, `NAME.layout.toml`. **Approved as drafted. Amended in step 14, approved on 2026-12-22:** `flip` is a word, `"horizontal"`, `"vertical"` or `"both"` (the owner's note of 2026-12-22 asked for both ways), not `true`; the `flip` edit takes those or `"none"`, which removes the key. Format 9 isn't released, so no file has `flip = true`. | One file holds a flowsheet, as DWSIM's does; moving a block shows in the diff as a few lines in one table. The alternative keeps the model file free of drawing. The owner's to choose. |
| D7 | Frontend | TypeScript (strict), Svelte 5, Vite, pnpm with its lockfile; Monaco 0.58 or newer, pinned. No component kit (no MUI, shadcn, Bootstrap): reflux's own components on the design system's tokens. | Svelte compiles away and is in both Tauri's and vulpi's templates. A kit brings its own look, the "vibe-coded" one the owner wants avoided. |
| D8 | Design system first | `docs/ui-design.md` and `ui/src/tokens.css`, approved by the owner before bundle C: a 4 px grid; type at 11, 12 and 13 px; IBM Plex Sans and Mono bundled (OFL), tabular figures for every number; neutral greys, one accent for selection, colour only for meaning (converged, warning, failed; vapour, liquid, liquid2, the same everywhere); light by default, dark as an option; no shadows, gradients or animation. Layout: menus, a toolbar, the model tree, the diagram and the editor, the inspector, the results' tabs (streams, messages, convergence, plots), a status bar; panes docked and resizable, kept between sessions. **Approved on 2026-12-15, with plots as documents. Amended in step 0, approved on 2026-12-15:** one window and no modes (the basis never hides the diagram); the tree in three sections, Basis (components, models, reactions, units of measure), Flowsheet and Analysis, each row with its state from the diagnostics and the last solve; the centre a document area (the diagram, the text, each basis editor, a unit's own editor, each plot, a study's results) in tabs that split side by side or move to a window of their own; the diagram's own toolbar (grid, snap, align, distribute, auto-layout, zoom) and its palette of the 19 unit types; Go to anything (Ctrl+P), the commands (Ctrl+Shift+P), F8 to the next problem; the toolbar's Auto-solve and the basis chip; every value's source on hover; equations typeset beside their text. **Amended in step 8:** the editor's five code colours, one a kind of semantic token (key, number, unit with `in`, name, comment), each at least 4.76:1; typeset maths at a fourth size, 16 px (`--text-math`), in Noto Sans Math (OFL, bundled), since Plex has no OpenType MATH table; the editor's scrollbars always shown. **Amended after step 8 by the owner's notes, approved on 2026-12-21:** the basis leaves the tree for one pinned Simulation tab (Components, Models, Reactions, Units of measure; Ctrl+Shift+,); the results pane hidden by Ctrl+J; the start page without the flowsheet's panes; a reaction's equation typeset with a table to edit it. | The owner's aim (2026-12-14): professional engineering software, in the line of HYSYS, gPROMS and JetBrains' IDEs. Written rules before screens are what keep twenty screens one design. The amendment is the owner's review (2026-12-15): `ui-design.md`'s "How it compares" against HYSYS, Aspen Plus, DWSIM, gPROMS and the IDEs. |
| D9 | The diagram | reflux's own SVG renderer. Symbols in the style of ISO 10628, drawn once as one set with one stroke width. A grid shown or hidden, snapping on (Alt to place freely), guides while dragging, align, distribute and same-size, nudge by a cell. Streams routed orthogonally by A* on the grid with a cost per bend, around blocks; a stream's bends may be set by hand and are kept. **Amended in steps 12 to 14, approved on 2026-12-22:** no same-size (a symbol's size is its type's, grown by its ports: nothing to set); places are whole cells, so Alt holds off the guides alone; flips both ways (the owner's note, 2026-12-22); a flowsheet with a unit opens in its diagram (the same note), its text a key away (Ctrl+E); the palette adds, on a stream, the seven types that load with a value that changes nothing, by pointer events (Tauri's window keeps HTML5 drag and drop for file drops on Windows), the other twelve shown disabled, each saying why (deferred.md); names placed off every line, block and other name. | A node-editor library's look is the giveaway the owner named. A grid makes routing a search on cells. |
| D10 | Automatic layout | Layered (Sugiyama): flow left to right, a recycle drawn back below. elkjs if its licence allows (EPL-2.0 chosen, never GPL), else dagre (MIT), else our own; step 0 compares them on the 24 flowsheets. Deterministic: the same file gives the same drawing. | Every existing file has no layout. Layered drawing is what process diagrams are. |
| D11 | Highlighting | A Monarch grammar colours TOML at once; semantic tokens from the service colour what's inside: expressions by `expr`'s parser, keys by what the unit's maker reads. | The parser alone knows `(T in degC)` from `5 [in]`; the grammar keeps the file coloured before the service answers. |
| D12 | Units | SI in the file's meaning, the service and the reports, as always. A session has a unit set (SI; SI with bar, °C and kmol/h; field units; or one of the user's: *built in step 8,* a name and a unit for each of nine quantities, sent whole at `initialize`), and the service converts by `quantity` for what it shows. The frontend never converts. Display rounds to a number of significant figures; copying and export give the report's numbers. | One conversion table, `quantity`'s, which M9 checked against SP 811. |
| D13 | Plots | Our own SVG chart on d3-scale and d3-shape (ISC): axes with units, a grid, a crosshair that reads values, zoom, export as SVG, PNG and CSV. **Amended in step 0, approved on 2026-12-15 with D8:** each plot a document: a tab in the centre, split or in a window of its own; the bottom tab lists them and previews the selection's. | A chart library brings its look; envelopes and studies are thousands of points at most, which SVG draws easily. |
| D14 | Long work | Solves, studies, optimisations, fits and envelopes run on the service's worker thread. `flowsheet` and `study` take an optional observer interface (passes, each tear's residual, a study's points; M4's carried callback, `--trace` then printing as it happens), and a cancel flag read between passes and points. No closures. | The service must keep reading to hear "cancel" and the next keystroke. Interfaces, as `numeric`'s, because V never frees a closure. |
| D15 | Tests | The service in V: in process and through a pipe, its fuzz and heap. The frontend: Vitest for its logic, a browser against a real `reflux serve` for its screens (criterion 10), screenshots on Windows with the bundled fonts, light and dark. End to end through the installed application by WebdriverIO's Tauri service or Playwright over WebView2's debugging port, whichever step 0 finds reliable on both OSes. Planted mistakes as ever: in V as before; in TypeScript by StrykerJS (Apache-2.0) on the logic (protocol, routing, layout, edits' application, formatting). | Screens are judged by eye once and then held by their screenshots, as reports are held by goldens. |
| D16 | Packaging | Tauri's NSIS installer on Windows; AppImage and `.deb` on Linux. The service is the sidecar, built by gcc `-prod`; the data root (`data/components`, `vendor/chemsep`, `data/parameters`) goes in as resources, named to the service by `REFLUX_DATA`. Unsigned, no updater, no macOS in M14. | What CI's two OSes can build and test. Signing costs money and is the owner's decision; Smart App Control's answer to an unsigned installer is recorded in step 0. |
| D17 | Scope of features | In: the editor, the diagram, the inspector, the model tree, solving with progress and cancelling, the stream table, messages, convergence history, the five plots (criterion 8), running a file's studies, optimisations and fits and showing their reports, `reflux water` and `reflux kinetics check` as panels, open, save, recent files, a file changed outside (reloaded, or both kept if the text was edited), one flowsheet a window, many windows. **Amended in step 0, approved on 2026-12-15,** adding the basis editors (`ui-design.md`'s "The basis"): **Components**, one list as DWSIM's, the flowsheet's compounds ticked at the top in their order and the data root's matches below, searched by name, synonym, formula or CAS, each row marking the models it has parameters for (UNIFAC, Dortmund, PC-SAFT, CPA), removing a compound saying where it's used; **Models**, the default and each named model (format 6) with its units, a family and its options each with when it suits, the coverage of this flowsheet's compounds and pairs, the binary parameters as a matrix or list with each value's source, set by hand or Fit… (M8's fits); **Reactions**, sites, reactions and definitions, the equation checked as typed with ΔH°, ΔG° and K, the law's fields, the rate typeset, `kinetics check`'s findings, a reactions × reactors matrix for the sets (each reactor's `reactions` key), and at a state `kinetics explain`'s factors and K(T); **Units of measure**; and a start page whose New flowsheet opens Components with the model's family (DWSIM's wizard's order, without its modal). Auto-solve (each valid edit solves again, the run before cancelled). | The roadmap's editor, tables and plots, and what's already behind the command line. The basis editors are the owner's word (2026-12-15): "easy to change models, add components, tweak reactions and sets", where DWSIM earns its credit; each is a form on the file's own tables, so a text edit (D5) and a script's twin (D19). |
| D18 | Where it lives | `ui/` (the frontend, `ui/src-tauri/` the shell), a new V module `service` for the service, and `reflux serve` in `main`. Node, pnpm, Rust and Tauri versions pinned (`ui/package.json`'s engines, `rust-toolchain.toml`, the lockfiles). | The service is V and tested as V; the application is a separate build with its own checks. |
| D19 | Script parity | `ui/parity.json` lists every action: its service method or edit, and its twin on the command line or in Python. A test runs each pair on the golden flowsheets and compares the bytes. A new action without a twin fails it. | The roadmap's exit criterion, made a test. |
| D20 | Checks | V: as M12's D17, `tools/affected.vsh` inside a bundle; a full tcc check at the end of bundle B (it changes `flowsheet` and `study`) and at the end of E if V changed after B. The frontend's checks (svelte-check, tsc, ESLint, Vitest, screenshots) take minutes and run at every step. CI gains a `ui` job on both OSes. | The owner's word on full checks: 70 to 90 minutes and a loaded laptop. |
| D21 | Version | v0.11.0, the next release on `main`; the application's version is reflux's. V stays 0.5.2. | The CHANGELOG's rules; vulpi's V 0.5.3 isn't needed until the move. |
| D22 | Who writes what | As before, I write it all unless you claim a step. The design system's approval (D8) and the look (criterion 11) are yours. | |

## Steps

```mermaid
flowchart LR
  S0[0 Spikes, design system] --> S1[1 The service]
  S1 --> S2[2 Spans, diagnostics]
  S2 --> S3[3 Language features]
  S2 --> S4[4 Edits, layout table]
  S1 --> S5[5 Runs, progress, cancel]
  S3 --> S6[6 Service docs, parity]
  S4 --> S6
  S5 --> S6
  S0 --> S7[7 Shell, layout, files]
  S6 --> S8[8 Editor]
  S7 --> S8
  S6 --> S9[9 Solving, results]
  S7 --> S9
  S9 --> S10[10 Plots]
  S7 --> S11[11 Symbols]
  S11 --> S12[12 Diagram]
  S12 --> S13[13 Routing, auto layout]
  S4 --> S14[14 Editing on the diagram]
  S13 --> S14
  S8 --> S15[15 End to end, screenshots]
  S10 --> S15
  S14 --> S15
  S15 --> S16[16 Packaging, CI]
  S16 --> S17[17 Speed]
  S17 --> S18[18 Release, docs, review]
```

In five bundles (D20 for the checks):
- **A, step 0:** spikes and the design system, which the owner approves
  before C. No V module changes.
- **B, steps 1 to 6:** the service, in V. `flowsheet` and `study` change
  (D14), so a full tcc check at its end.
- **C, steps 7 to 10:** the application's shell, editor, results and
  plots.
- **D, steps 11 to 14:** the diagram.
- **E, steps 15 to 18:** end-to-end tests, packaging, speed, the release
  and the review.

B and C's step 7 need nothing from each other but step 0, so they can
overlap; as written, B first.

### 0. Spikes and the design system

- **The toolchain:** a throwaway Tauri 2 application built and run here,
  to see whether Smart App Control refuses cargo's build scripts or the
  unsigned binary; a throwaway NSIS install in Windows Sandbox.
- **The pipe:** a stub `reflux serve` in V under Tauri's shell plugin:
  how stdout arrives (by line or by chunk), a 182 kB message (the
  reformer's report) each way, its latency, a killed service noticed and
  restarted. Settles D4's framing.
- **Spans:** a prototype scanner against V's TOML parser on every file in
  `testdata/`: does V's AST give columns and byte offsets, and where do
  the two disagree?
- **The editor:** Monaco with a semantic-token provider fed by a stub,
  timed on the largest flowsheet per keystroke.
- **Layout:** elkjs and dagre on the 24 flowsheets, their licences read
  from their own files, the drawings shown to the owner; an A* router on a
  grid on three of them.
- **Tests:** WebdriverIO's Tauri service and Playwright over WebView2's
  port, each on Windows and in an Ubuntu container: which runs reliably.
- **vulpi:** the stub application's frontend under vulpi with its sidecar
  plugin, in a folder of its own with its own V: what the move would cost.
  Measured, not adopted. **Put off by the owner on 2026-12-15:** vulpi is
  still an early adopter's release, so it waits a few weeks
  (`docs/deferred.md`); nothing in M14 depends on it.
- **DWSIM:** its application opening and solving the reference flowsheet,
  timed by hand, for criterion 13.
- **The design system:** `docs/ui-design.md`, `tokens.css`, the symbols'
  first sheet, and one static screen (the main window on the reference
  flowsheet) for the owner to judge. **Approved on 2026-12-15, then amended (step 0) and approved as amended.**

**Step 0 — in progress** (started 2026-12-15). Everything is in
`spike/m14/`; Node packages and Rust builds are git-ignored. No decision
needs amending yet. What's done, and what it found:

- **The toolchain** (`tauri_probe/`): `create-tauri-app`'s Svelte and
  TypeScript template (Tauri 2, Svelte 5.56, Vite 8.4, TypeScript 6.0)
  with the shell plugin and the stub as a sidecar. The first debug build
  took 16 minutes (434 crates; a full tcc check was running beside it).
  **Smart App Control refused nothing:** cargo's build scripts ran, and
  the unsigned application started its unsigned V sidecar. Not yet done:
  an NSIS installer in Windows Sandbox (step 16 at the latest). Found:
  Tauri refuses an identifier with `_` in it.
- **The pipe** (`serve_stub/`, `tauri_probe/src/routes/+page.svelte`,
  `pipe_report.json`): JSON-RPC, one object a line, through the shell
  plugin's `spawn`, `write` and stdout events.
  - The plugin gives stdout a line an event: 312 events, none broken,
    2 MB lines whole. **D4's framing, a line per message, stands.**
  - With the stub reading fd 0 itself (below): a round trip 2.9 ms
    (median; 4.1 at p99, after a first 144 ms); 182 kB to the service in
    36 ms and back in 35; 2 MB in 271 and 183 ms. Spawning 52 ms.
  - Progress from a worker thread arrives while the reader keeps reading;
    a cancel lands 32 ms after it's sent, mid-run. A panic is noticed in
    17 ms (exit code 1, its message on stderr), and a new service answers
    53 ms later.
  - **Found, for step 1:** V's two ways of reading a line both fail a
    service. `os.get_raw_line()` reads a byte a call (5.5 s for a 2 MB
    line through a pipe, 15.7 s from a file), and
    `io.BufferedReader.read_line()` holds a line back until the next
    arrives, so the application, waiting for each answer, hung. So does
    `os.File.read` (C's `fread`). `os.fd_read(0, …)` returns what the pipe
    has, and a line reader over it answers each line as it comes, 2 MB in
    0.3 s (v-for-go, §14; reports to V in `deferred.md`).
- **Spans** (`spans/spans.v`): a scanner of tables, array tables, keys
  (bare, quoted, dotted), values (strings of all four kinds, numbers,
  dates, arrays over lines, inline tables) and comments, giving each its
  byte range and line.
  - V's TOML AST keeps positions on scalars only: none on keys, tables,
    arrays or inline tables. So the scanner gives those itself.
  - **On all 717 TOML files in `testdata/` and `data/`, 144,854 scalars,
    every one has the scanner's path and V's range**, V's `pos` being one
    byte past the value's start (v-for-go, §14). Neither refuses a file
    the other reads.
  - The scanner takes 2.2 s over the 717 files against V's parser's 8.2 s;
    the largest, `data/parameters/pcsaft.toml` (165 kB), in milliseconds.
- **The editor** (`editor/`, Monaco 0.58.0, MIT): a semantic-token
  provider and markers on a 105-unit flowsheet (12 kB) and a 1,050-unit
  one (122 kB), 40 characters typed at 80 ms each.
  - A keystroke to its frame: 5.1 ms median (2.4 ms on the larger, whose
    first keystrokes Monaco had already settled); 50 markers set to their
    frame, 10 ms.
  - Monaco asks for tokens about once in five keystrokes when typing that
    fast, 56–67 ms after the edit, and drew 13,870 tokens without trouble.
    With the pipe's 3 ms and the scanner's milliseconds, colours and
    errors can follow typing (criterion 13's target below).
  - Monaco 0.58's ESM paths changed: the worker is
    `monaco-editor/editor/editor.worker`, no `esm/vs/`.
  - The test file shows D11's point: `in = "feed0"` is a key there, and
    `(T in degC)` a keyword, which only the parser can tell apart.
- **Layout** (`layout/`, `layouts.html`, `layout_report.json`): the 19
  golden reports' flowsheets (their units' inlets and outlets, each feed
  a source and each product a sink) by elkjs 0.12.2's layered layout with
  its orthogonal routing, and by dagre 3.1.5 with our own A* router on
  the 8 px grid (a cost a cell, 6 a bend, 4 a cell another stream uses).
  - **elkjs:** 0 crossings, 74 bends, no stream through a block; dagre
    with our router: 43 crossings, 176 bends. Both deterministic (two runs
    the same, to the coordinate). elkjs took 20–210 ms a flowsheet, once
    warm (886 ms the first).
  - Licences from their own files: elkjs is "EPL-2.0 OR GPL-3.0-or-later",
    so it's taken under EPL-2.0 alone, per D10; dagre MIT.
  - **So D10's elkjs.** Left for step 13: elkjs attaches streams anywhere
    on a block's side; the symbols' ports (a drum's vapour at its top,
    liquid at its bottom) need its port constraints. Our router stays for
    a stream moved by hand.
- **Tests** (`tests/`): **Playwright (1.66, `playwright-core`, Apache-2.0)
  attached to the running Tauri application** over WebView2's debugging
  port (`WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS=--remote-debugging-port`),
  read its page and took a screenshot, on Windows. The same Playwright
  drives Edge for the design screens' screenshots, fonts loaded first.
  Not yet done: Linux, where WebKitGTK has no such port, so WebdriverIO's
  Tauri service (or `tauri-driver`) in an Ubuntu container.
- **The design system** (`docs/ui-design.md`; `design/tokens.css`,
  `screen.css`): the rules, the tokens for both themes, and the static
  main window on the reference flowsheet, every number the golden
  report's: `design/main_window.png` and `main_window_dark.png`
  (1440×900, Edge, IBM Plex Sans 5.3, OFL). `contrast.mjs` checks every
  text token on every background it's drawn on: all at least 4.5:1, the
  lowest 4.59:1, after four tokens were darkened. The symbols' first
  sheet is the screen's seven (mixer, heater, drum, splitter, valve,
  pump, tags); the other twelve are step 11's. **Approved by the owner
  on 2026-12-15,** with plots as documents.
- **The owner's review** (2026-12-15, the same message): the layout
  measured against HYSYS, Aspen Plus, DWSIM, gPROMS and the IDEs
  (`ui-design.md`'s "How it compares"), and reworked where they do
  better, with the basis editors he asked for. The rework is D8's and
  D17's amendments, approved as amended on 2026-12-15.
  - What reflux takes: HYSYS's workbook tables, a unit's own editor and
    the palette; Aspen Plus's tree with each form's state and "next
    input" (F8 here); DWSIM's basis in one place (compounds ticked in
    from a search, a package configured where it's chosen with its
    pairs beside it, reactions with their balance and ΔH, sets ticked
    from them, the new simulation's order); the IDEs' documents in tabs
    and splits, Go to anything, the command palette, the problems view.
  - What it leaves: HYSYS's separate properties environment (the basis
    hides the diagram there; here it's a tab beside it), floating
    windows, ribbons, modal wizards and dialogs.
  - What's reflux's own (`ui-design.md`'s "What makes it reflux's"): text
    and forms as equals, each field linking to its line; always solved,
    with Auto-solve and the time shown; every number's source on hover;
    equations typeset and checked as typed; a model's data coverage
    shown before it's chosen.
  - The screens (`design/make_screens.mjs`, `screens2.css`;
    `main_window.png` and `_dark`, `components.png`, `models.png`,
    `reactions.png`), every number reflux's own: the golden reports, the
    component and parameter files (`compounds.json`, 643 compounds and
    which models each has parameters for, extracted from `data/`), and
    `reflux kinetics check` and `explain` on `reformer.toml` at 900 K and
    15 bar (`kinetics.json`), K(T) from `explain` at 13 temperatures.
    The chart's style (D13) is first seen there.
  - Found by the coverage marks: methane's component file has no UNIFAC
    or Dortmund groups (only UMR's and a group-contribution method's),
    so a UNIFAC model of the reference flowsheet would be refused; the
    Components editor shows it before the choice.
  - Components went through two layouts: the flowsheet's list beside the
    database's clipped both tables at 1440 px, so it's one list, as
    DWSIM's, the flowsheet's compounds ticked at the top.
- **Put off:** the vulpi probe, by the owner on 2026-12-15 (above).
- **Not yet done:** DWSIM's application timed by hand, WebdriverIO on
  Linux, and the NSIS install in Windows Sandbox. Then
  criterion 13's targets, proposed from the above: start to window under
  2 s; open to colours and errors under 300 ms; a keystroke to its
  diagnostics under 150 ms on a 1,000-unit file; solve to table, beyond
  the solve, under 100 ms; the diagram at 60 frames a second with 100
  units.

### 1. The service — done

The `service` module and `reflux serve`: framing (D4), JSON-RPC dispatch,
documents opened, changed and closed with their versions, typed errors,
cancelling. Its fuzz (frames, methods, parameters), its heap over 10,000
requests.

- **Built** (2026-12-15): `service/frame.v` (messages a line each, or by
  `Content-Length` with `--lsp`: headers by any case, a length of at most
  ten digits, 8 KiB of headers, a bare LF taken; 64 MiB a message, a longer
  one refused once and skipped), `protocol.v` (JSON-RPC 2.0: a request, a
  notification, the spec's error codes and LSP's -32002, -32800, -32801 and
  -32803; nesting past 64 refused before decoding; batches refused; an id
  echoed as it came), `text.v` (documents by version, incremental and
  whole changes, positions in UTF-16 or UTF-8 as `initialize` settles),
  `server.v` (the lifecycle: `initialize` first and once, `shutdown`, `exit`
  0 or 1 as LSP says; notifications before `initialize` or after
  `shutdown` dropped, a failed one logged by `window/logMessage`; an
  unknown method with the names it may have meant), `stdio_*.c.v`, and
  `serve_command.v`. `check.vsh` and `affected.vsh` smoke-test `reflux
  serve` through a pipe (initialize with CRLF, shutdown, exit 0).
  Cancelling is `$/cancelRequest` taken and ignored until step 5 gives the
  service work to cancel.
- **Tests:** `service/frame_test.v`, `text_test.v`, `server_test.v` (20
  tests in all), and `fuzz_test.v`: seeded messages, both framings, every
  well-formed request answered once and every message the server writes
  well formed (seed 20261215 and 3,000 messages by default; seeds 1, 2 and
  3 too, and 50,000 a framing under gcc -O2 in 159 s); the heap over
  10,000 requests within 256 KiB live after a full collection (M10b's
  measure). Through a real pipe: lines with CRLF exit 0, `--lsp` frames
  by `Content-Length` and exits 1 without a shutdown, a wrong option
  exits 2.
- **Found:** the line search rescanned the buffer from its start at each
  chunk, quadratic in a long line (a 32 MiB line in 64 KiB chunks, now
  held by a test); Windows' C runtime turns stdin's CRLF into LF, which
  breaks `Content-Length` (stdin and stdout now binary; v-for-go.md); json2's
  errors are many lines, which a log message can't be (made one line);
  `as_int` converted a double to an int before checking its range, which
  C leaves undefined (now after); and from the planted mistakes, a
  position inside a code point was counted one past it (now its start).
- **Planted mistakes:** 56, 43 caught, 13 caught after tests were added
  (a line of exactly 64 MiB, a refused line refused once, positions inside
  code points, a lone continuation byte, a character of 0 or less, batches,
  sibling arrays' depth, an explicit null, 2³¹ as a version, a fractional
  id, closing what isn't open, UTF-8 offered with others, ANSI codes); two
  of them found the code simpler written otherwise (`id_text` and `as_int`
  over json2's one number type, an early return that changed nothing).

### 2. Spans and diagnostics — done

A scanner giving each table's, key's and value's byte range, with
comments and blank lines, agreeing with V's parser (criterion 4).
Diagnostics with ranges from `load`, `check_text` and `expr`, sent as the
text changes, cheaply enough for step 0's latency.

- **Built** (2026-12-15): `service/spans.v`, a scanner giving every table
  header, key (each part of a dotted one), value, array element and comment
  its bytes, with each top-level entry's and header's whole lines, and
  `find` and `nearest` by a key's path; `service/diagnostics.v`, a
  document loaded as `reflux solve` loads it (a reactions file as `reflux
  kinetics check` does) and its refusal placed: at its key's value, at the
  word where an expression stopped (`FlowsheetError.place`, new, the rune
  within the key's text, from `expr`'s line and column; an escape one
  rune), at a missing key's table header with the key named, else at its
  line; file URIs to paths (drives, `%3A`, UNC hosts). `server.v`
  publishes them (`textDocument/publishDiagnostics`, at the document's
  version, in the session's encoding) at each open and change, and none at
  close. `reflux serve` passes main's makers; the component data is opened
  at the first check, once a session.
- **Criterion 4, as read:** the scanner reads every file V's parser reads,
  V's leniencies too (one comma before an array's first element, any comma
  after a newline in one, one before an inline table's first key), and
  where both read a file every scalar starts and ends where V's does: all
  144,854 scalars in the repository's 717 TOML files, and the fuzz's files
  (3,000 by default; seed 7 at 20,000: 11,177 refused by both, 8,546 read
  by both, 255 refused by V alone, 22 by `check_text` first, none by the
  scanner alone). The files V alone refuses are refused for their content
  (a key given twice, a number like `01`, `[0.\\n, 0.4]`'s period),
  which the load reports as a diagnostic anyway. **For the owner:** this
  reads "agree" as "never refuse what V reads, and agree on all it
  reads".
- **Speed** (criterion 13's targets from step 0): on the 1,050-unit
  flowsheet (`big.toml` ten times, its 150 feeds at their own
  temperatures), through `reflux serve`'s pipe, built by gcc -O2: a
  keystroke to its diagnostics 74–84 ms median, 103 ms the worst of 22
  (a unit's setting, a feed's T, a typo and its mend); opening it 268 ms,
  the component data's first read included. Under 150 and 300 ms. It
  took, measured on the load alone: the scanner's and `check_text`'s
  slices (a V string slice copies: 108 ms to 1.5 for `check_text`, the
  scanner 57–136 ms to 18–35 under tcc), planning (a unit in no loop its own
  block at once; Johnson's search kept to its net), the scopes' and
  streams' names by maps, and `flowsheet.Flashes`, each open document's
  feeds' flashes kept between checks (a check 450–610 ms to 73–95 under gcc -O2).
- **Tests:** `service/spans_test.v` (every scalar of every file against V's
  positions; keys, comments and whole lines; refusals at their places; the
  fuzz; V's commas), `service/diagnostics_test.v` (every flowsheet and
  reactions file clean, with and without kept flashes; values, expressions,
  missing keys and syntax errors marked; URIs; a model of its own's kept
  flash; publishing at open, change and close; UTF-16 and UTF-8 ranges),
  `flowsheet/flashes_test.v` (a kept flash the flash, to the bit, over
  every flowsheet `flowsheet` can load and through a solve; an edited feed
  flashed again and its old flash swept; a failed load keeps them; another
  fluid forgets them), `flowsheet/file_test.v` (V's syntax errors on their
  lines; digit-and-dash keys), `affected/affected_test.v` (a dotfile).
  The 82 test files the change reaches pass under tcc
  (`tools/affected.vsh`), with fmt, vet, the build and the smoke runs.
- **Found:** V's parser reads a digit-and-dash key up to the next `=`
  wherever it is, so `{ 1-butanol  0.2, methanol = 0.05 }` loaded as one
  key (`check_text` now refuses it); V's syntax errors carry no line,
  only an excerpt, and an escape's `(line,col)` is inside its string, so
  such errors went on line 1 (`syntax_error` now finds the excerpt); the
  quadratic slices and planning above; a missing feed port said `in is
  missing`, naming neither the port nor the way out (now `water is
  missing: give it a stream, or in = [...] for ...`); `affected` took
  `.gitignore`'s empty stem as named by every `''`, running 35 test files
  for nothing; V compiles `opt = f() or { ...; none }` to C that doesn't
  build (v-for-go.md).
- **Not done here:** diagnostics are made on the thread that reads
  requests; a load is quick, but one that never returned would stop the
  service. Step 5's worker takes the long work; a check stays here.
- **Planted mistakes:** 60, all caught: 26 in the scanner and its lookups,
  14 in placing and URIs, 3 in publishing, 4 in `syntax_error` and
  `check_text`, 6 in kept flashes, 5 in planning and names, the missing
  port's message and `affected`'s dotfile.

### 3. Language features — done

Semantic tokens (D11), hover, completion (keys from the makers'
`Readings`, names, units by dimension), go to definition and references
(a stream's name to its ports), the outline for the model tree.
*Amended in step 0, approved on 2026-12-15:* the basis's queries, each the command
line's or the report's own answer: `reflux/compounds` (the data root's
compounds searched by name, synonym, formula or CAS, each with the models
it has parameters for); `reflux/model` (a model's coverage of the file's
compounds and pairs, and each pair's values and source, as the report's
`model` section); `reflux/reaction` (an equation's balance or the
balanced one offered, ΔH°, ΔG° and K at a T, from `kinetics`). Each value
carries its source for the hover (criterion 7).

- **Built** (2026-12-15):
  - `expr/tokens.v`: the parser records each token as it reads it
    (`Parser.record`), so `in` after a value is the keyword and its unit a
    reading, `[in]` and `2 in` inches, a member a component, a dotted
    name's scope a stream or unit. In free mode (`expr.tokens`) a name the
    context lacks is a variable, so a file's expressions are coloured
    without their context; a failed parse keeps the tokens before its
    error. Parsing with recording off is unchanged.
  - `flowsheet/reads.v`: every `Section` reader records what it read each
    key as (`Reads`: text, a choice with its words, a stream, species, a
    number, a quantity with its dimension, an expression, an equation, a
    chemical equation, a file's key, a table, values by component, a list);
    `Section.word` reads a choice and says its words, used by the makers'
    choices (a condenser, a reboiler, an exchanger's flow, an integrator, a
    conversion's reaction); `Section.species` a component's name. A load
    given `LoadParams.reads` fills it, a failed one with what it read before.
  - `flowsheet/keys.v`: `unit_keys` probes a unit type's maker on
    stand-ins (`Section.probe`), breadth-first over which keys are present
    and each choice's pick, up to 400 runs, for every key it reads with its
    kind, dimension and the choice it's one of; `stream_keys` a feed's.
  - `service/`: each open document's `State`, its last check and the reads
    of its last clean one, the current shown over them; `language.v`
    (semantic tokens, LSP's relative encoding, a token cut at each line
    break, an expression's runes mapped to bytes through its escapes),
    `hover.v`, `complete.v`, `navigate.v` (definitions, references, the
    outline in the model tree's sections), `requests.v`, `units.v` (the
    unit sets: SI, engineering, field; `initializationOptions.units`, an
    unknown set refused), `basis.v` (`reflux/compounds`, `reflux/model`,
    `reflux/reaction`). `initialize` declares the legend and providers.
- **Criterion 5 as built:** tokens for keys, numbers, units, `in` and its
  reading, bracketed units, dotted names' scopes, species, constants,
  definitions, functions, families, operators, streams and choices; hover
  with a quantity in SI and the session's units, a unit's dimension and
  scale, a reading's formula, a constant's value; completion of a unit
  type's keys (less those given, and the rest of a choice once one is),
  its choices' words, the streams, the components, a quantity's units by
  its dimension, and after `in` only units of the name before it.
- **Criterion 7 as built:** a compound's hover gives its CAS number and
  source; `reflux/compounds` each model's source for it, or why it has
  none (PC-SAFT's refusals, a compound with no groups); `reflux/model` each
  pair's source as the report has it; `reflux/reaction` where its values
  come from. The editors' coverage is the service's, from the same load.
- **Tests:** `expr/tokens_test.v` (7: `in` a keyword after a value and a
  unit after a number, members, scopes, constants, definitions and
  functions, a failed parse's tokens, all 272 of `m9_expressions.json`'s
  expressions coloured whole, a bracketed unit's blanks, no empty token, a
  file's name never a unit); `flowsheet/keys_test.v` (6: a load's reads,
  a failed load's, the heater's keys by the probe, the exchanger's choice,
  every unit key in the test files that `flowsheet` alone loads, each of a
  choice's words tried);
  `service/language_test.v` (28: tokens by what each key was read as, a
  bracketed unit and a reading, tokens through a failed load, every
  flowsheet's tokens inside its values, hover of quantities, units,
  readings, streams, compounds, constants and a bound, completion of keys,
  values and units after `in` for T, P and a dotted name, definitions and
  references with and without the declaration, a spec's names, the
  outline and its JSON, the methods in LSP's shapes, an unknown unit set,
  every unit key of the test files offered, the encoding decoded back to
  each token in UTF-16 and UTF-8 over CRLF lines, an escape, a signed
  number with an exponent, a spec's equation, a member a species, a new
  feed offered, completion inside and after a member's brackets, an
  estimate's header, a unit in an expression, a cursor after a name, the
  outline's ranges, a gauge reading's offset, a check once a version);
  `service/basis_test.v` (5: compounds by name, formula, CAS and part of a
  name, each once, the method, a model's pairs and sources, a reaction
  balanced with ΔG and ln K kinetics' own bits at 523.15 K and the
  balanced equation offered, a reaction over named components). Before the
  speed work below, `tools/affected.vsh` ran the 178 test files the
  change reaches (`expr` reaches nearly all), fmt, vet, the build and the
  smoke runs: all passed (101 minutes). After it, the service's nine test
  files, `expr/tokens_test.v` and `flowsheet/keys_test.v` passed, and
  `tools/python.vsh test` (258; a plain load now records nothing); bundle
  B's full tcc check runs the rest.
- **Speed** (criterion 13, `.claude/probes/bench_lang.v`, gcc `-O2`):
  on the 1,050-unit flowsheet, in process: the tokens and their
  encoding 18–52 ms (12,009 tokens), a hover 0.26–0.66 ms, a completion
  20–45 ms (a port's 1,650 streams), the outline 3–8 ms, references
  5–13 ms. The outline and references first took 100–250 ms, each a scan
  inside a scan (a stream's port against every span and unit; a unit's
  type by a scan of the spans): now maps made once. Recording the reads
  first cost 15–20 ms a check (10,210 reads): `named_of` made an array a
  call, and each keystroke copied the reads through four maps. Now a
  const, an index kept as `Reads` records, and the service's two
  pointers; a load given no `Reads` records nothing. Loads with and
  without reads now differ by their noise (71–99 ms off, 78–106 on).
  Through `reflux serve`'s pipe (`spike/m14/latency/pipe_keys.mjs`,
  kept for step 17): opening it 199–455 ms, a keystroke's diagnostics
  107–142 ms median and 215–231 worst of 22, with the reads recorded and
  with recording off alike (builds alternated). Step 3 adds nothing
  measured; but step 2 measured 74–84 and 103 the same morning, by a
  harness not kept (and opening at 268), so criterion 13's worst cases are
  over 150 and 300 ms today, by the machine or by the edits: to settle in
  step 17 (`docs/deferred.md`).
- **Found:**
  - ChemSep gives methane no UNIFAC groups, so `reflux/compounds` says it
    has none; n-hexane has UNIFAC's and Dortmund's.
  - The probe can't make a column's ports: its feeds and draws are named
    by the file. Completion adds the loaded unit's own ports.
  - A study's and an optimisation's `key` were read as text, a conversion's
    `key` and a Gibbs reactor's `inert` as plain strings: now a file's key
    and species, so references reach a unit from a spec's names and hover
    shows a compound.
  - Two scans inside scans (the outline's and references' 100–250 ms on
    1,050 units) and the reads' cost, above.
  - `service.in_unit` had its own offsets; it's `quantity.to_unit` now, one
    conversion in one place.
  - V: `defer` in a loop's body runs at the end of each pass, not at the
    function's return as Go's; a keyword can name a field (`r.as`) but not
    a variable (`docs/v-for-go.md`, both probed).
- **Not done:** semantic tokens are `full` only (no `delta` or `range`):
  a whole file's take 18–52 ms, small beside its check; an expression's
  variables are the last clean load's, so a stream added since isn't
  offered until the file loads again.
- **Planted mistakes:** 77 (`plant3.cjs`, each alone in a scratch copy, its
  tests run, the file restored and compared): 60 caught, 16 after tests
  were added (a bracketed unit's blanks and an empty token; a file's name
  as a unit, twice; each of a choice's words; a member's colour; a
  relation's length; a gauge reading's formula; a feed no unit takes; the
  brackets' completion; an estimate's header; a dotted scope's unit; the
  outline's trimmed ends; a cursor after a name; a search's duplicates; the
  check kept a version), 1 whose code went (`in_unit`'s offsets).

### 4. Edits and the layout table — done

`reflux/edit`'s operations as text edits that keep every other byte
(criterion 3): add and remove a unit or feed, connect a port, rename with
every reference, set a value with its unit, move a block or a bend. File
format 9's `[diagram]` table (D6), read and written, which the solver
reads past. *Amended in step 0, approved on 2026-12-15:* the basis's edits: a
compound added, moved or removed (and, when asked, from the feeds, pairs
and reactions that name it); the model's family and options set, with
the keys that no longer apply taken out; a named model added and given
units; a pair set by hand (`kij_overrides`, `[[model.pairs]]`,
`[[model.eos_pairs]]`); a site, reaction or definition added, changed or
removed; a reactor's `reactions` ticked, or left to its default.

- **Built** (2026-12-15):
  - `flowsheet/diagram.v`: format 9's `[diagram]` (D6), `Cell`,
    `UnitDrawing` (`at`, `flip`), `StreamDrawing` (`bends`, and `at` for a
    feed's start or a product's end), read after the units into
    `Loaded.diagram`. Each name must be the flowsheet's (the closest
    offered), each cell two whole numbers within 100,000 of 0, a free end
    only on a stream with one; a `[diagram]` in a file before format 9 is
    refused with the format it needs. The solver reads past it; `write()`
    puts it last, a table a block or line. Two tests that took format 9
    as unreadable take 10.
  - `service/edit.v`: `reflux/edit` (D5), a list of operations answered
    with LSP text edits on the document as the client has it (its
    `version`, if given, checked: `ContentModified`). Each operation reads
    the spans of the text the ones before it left, and its edits are
    folded into the request's on the original, merged where they meet,
    so they stay sorted and apart and the editor's one undo takes them
    back. The result is checked as a keystroke is (the document's flashes
    kept) and refused with the first diagnostic's line and reason if the
    file loaded and wouldn't (D5 as amended in this step).
  - `service/edit_ops.v`: `add` a table with its values, placed in
    `write()`'s order after the last of its kind (before the first of a
    later one, else at the end), a blank line between tables; `remove` a
    table with its sub-tables, or an entry or element with its comma (a
    unit's or feed's `[diagram]` tables with it, and its outlets'); `set`
    a key in place, else a new line at its table's end, else into an
    inline table, else a new table, an array's next element appended,
    `null` taking a key out, `prune` taking out the keys of its table
    the file then refuses; `rename` a unit, stream, definition or
    reaction at every occurrence (step 3's, now with `[diagram]`'s
    headers), quoted as a header, a string or an expression needs (a
    unit and a stream share their names, so a clash with either is
    refused); `connect` a port, by index for a list; `move`, `flip` and
    `bends`, a file before format 9 moved to it with a note.
  - `service/edit_basis.v`: a `compound` added at a place, moved, or
    removed (never the last), with its uses when asked: a composition's
    or a power's entry by name or as `kinetics.find` reads its key (a
    feed's or estimate's other fractions scaled to sum to 1, with a note;
    a feed of it alone refused, saying so; a site's term whose powers
    were its alone taken out whole), a pair by hand naming it, a reaction
    whose equation names it as kinetics reads it (methanol as CH3OH),
    and a reactor's `reactions` element naming that reaction. A `pair`
    set by hand: `kij_overrides` either way round (in place, appended, or
    the list made), `[[model.pairs]]`, `[[model.eos_pairs]]` and
    `[[transport.pairs]]` in the file's order (a reversed pair refused:
    its values are the other way round), a named model's by `model`;
    `null` takes it out.
  - `service/toml_text.v`: JSON values as TOML writes them (a whole
    number below 9e15 as an integer, else JSON's shortest double, a
    non-finite refused; strings with every escape, controls as `\u00XX`;
    keys bare when they can be; an expression's name quoted with the
    other quote), and `name_problem`, why a name can't be one.
  - The basis's other edits are these operations on its tables: a named
    model is an `add` of `[model.NAME]` and a `set` of a unit's `model`;
    a site, reaction or definition an `add`, `set` or `remove`; a
    reactor's `reactions` a `set` of the list, or `null` for its default.
- **Tests** (`service/edit_test.v`, 16, 2.3 minutes under tcc;
  `REFLUX_EDIT_QUICK=1` skips the golden loop, for the planted mistakes' first pass):
  - Criterion 3 on every golden flowsheet (19 files) for every kind of
    edit (17: move, flip, bends, a free end, unflip and unbend together, a
    unit's quantity set a quarter higher in SI, a unit renamed, a stream
    renamed, a unit added on a product and removed, a feed added with a
    unit to take it and both removed, a compound moved, added and
    removed, the last one removed with its uses, a kᵢⱼ set by hand): each
    edit's bytes outside it unchanged, its undo the text before byte for
    byte, each reload the model meant (the file's values flattened, the
    plan's units and streams), and each round trip the file's model
    again; 23,345 assertions in 95 s. 23 refusals are held, each the
    model's or the file's own with its reason (`kij_overrides` on CPA,
    LKP, PSRK, MHV2 and γ–φ; nitrogen where CPA's or NRTL's data have
    none; IAPWS-95 and IF97 water's alone; a feed of the compound alone;
    a reactor left with no reaction; three files with no unit quantity
    to set, three with one compound).
  - Folding against applying in turn on 400 seeded runs; values written
    as TOML reads them back; `[diagram]` read, written and refused with
    why; a set changing only its value's bytes; a unit between two
    removed with the `connect` that bridges it; a rename at every
    reference with its quoting, and 13 refusals each with its reason; a
    model's family changed with `prune`; pairs by hand; a compound with
    its uses (a feed rescaled, 1/0.95); reactions and a site's term going
    with CO and CO2 on the reformer, and methanol's (CH3OH) refused for
    leaving the reactor none; CRLF files given CRLF lines; the request
    over JSON-RPC, its version checked; the basis's other edits; where
    no golden has the place: an item into an empty inline table or array,
    an array table after its own, a table with its sub-tables, an estimate
    before the units, a feed's drawing with it, a unit renamed to two
    words, a pair table and a reactor's list going with a compound, a key
    the request set never pruned.
  - Touched tests: `flowsheet/`, `service/`, `capi/flowsheet_test.v` and
    `main_test.v`, 34 files, all passed (27 minutes under tcc, alongside
    the planted mistakes). The rest waits for bundle B's full check (D20):
    since `main`, step 3's `expr` reaches nearly every test.
- **Found:**
  - `null` as a value was read as missing (`field` drops it, for
    requests): `given` keeps it.
  - `prune` took out only keys the loader called unknown; a γ–φ fluid's
    `vapour` under PR is read and refused on its own line, so it stayed.
    Now a key in the pruned table that the file refuses goes, where the
    file loaded before, never one the request set.
  - A reaction names a compound by any formula kinetics reads (CH3OH for
    CH4O), and rate orders and site terms by formula (`CO = 1`): matched
    by `kinetics.find`, not by the file's names.
  - A feed of the compound alone was left summing to 0: refused, naming
    the feed.
  - V: an `or` block whose value is an error built with `[]` makes C tcc
    refuses, and V then builds again with gcc, minutes later
    (`docs/v-for-go.md`, probed); once, `x := f() or { stmt; value }`
    in a long test made C gcc refused too, not reproduced alone (written
    as `if … else` there).
  - `flowsheet.write` writes control characters raw but six
    (`docs/deferred.md`; nothing reaches it today).
- **Planted mistakes:** 69 (`plant4.cjs`, each alone in a scratch copy, its
  tests run quick and, for a survivor, with the golden loop, the file
  restored and compared): 52 caught, 15 after tests were added (an error's
  operation number; a control character refused; an empty inline table's
  spaces; an array table's place; a group's place in the order; setting a
  table; a table's sub-tables; a feed's drawing; a name quoted at a key;
  a pair table and a reactor's list with a compound; a compound listed
  twice; a cell's bound; `[diagram]` at format 8; a key the request set
  kept from prune), 1 whose code went (a compound's other names, which
  `kinetics.find` reads), 1 explained (an element's index below the
  count: an element there is set in place before the check).

### 5. Runs, progress and cancelling — done

The worker thread; D14's observer and cancel flag in `flowsheet` and
`study`, every golden's answer the same bits with and without them;
`--trace` printing as it happens. `reflux/solve`, `study`, `optimize`,
`fit`, `envelope`, `binary`, `water`, `kinetics`, each answering in the
session's unit set (D12).

- **Built** (2026-12-15 to 12-16):
  - `flowsheet/watch.v`: D14's observer, `Watcher` (`began`, `passed`,
    `ended`, `stop`), told as each block with tears or specs begins (its
    units, tears and specs), at each evaluation its history keeps (a row
    of tears' changes, of specs' residuals, or both when Broyden solves
    them together) and as it ends, and asked before every pass. A stop
    fails the solve `Failure.cancelled`, "cancelled, after N passes", with
    its history so far. The solver reads nothing else from it.
    `Loaded.solve_watched` and `solve_from_watched`; `solve` and
    `solve_from` pass `Unwatched`. `Stopping` is a watcher that only
    stops; `Tracing` is `--trace` (below).
  - `study/watch.v`: a study's `Watcher` (`point`, `stop`), in
    `RunParams.watch`, heard from whichever worker solved the point (one
    object shared by every thread: an interface's copies reach it, probed,
    v-for-go), asked before each point and, through `Stopping`, each pass.
    A point not solved is failed, `error = 'cancelled'`, `cancelled`, and
    `Result.cancelled` says so. An optimisation (`OptimizeParams.watch`)
    stops at its next solve, its `Optimum` failed and `cancelled`.
  - `envelope/stop.v`: `Stops`, asked by a trace's `accept` at each point;
    an envelope or a binary diagram stopped is refused as cancelled
    (`is_cancelled`). `reflux envelope` takes it through
    `EnvelopeOptions.stop`.
  - `--trace` as it happens: `main` solves with `flowsheet.tracing` on the
    console, so each pass prints as it's made, before the table; a failed
    solve's passes were printed already. A block whose tears and specs are
    solved together (Broyden) is one table with a column each, "The loop
    of …, torn at …, with the specs …:", where `Report.trace` gives two
    after the fact; every other block's lines are `Report.trace`'s, held
    by a test. For 0.11.0's CHANGELOG entry.
  - `service/run.v`: the worker thread (`spawn`, a queue of 256 jobs), the
    runs `reflux/solve`, `study`, `optimize`, `fit`, `envelope`, `binary`,
    `water` and `kinetics`. The reader takes what a run needs and queues
    it, refusing at once what can't begin (a document not open, one whose
    check isn't clean, "doesn't load: line L: …", a name the file hasn't,
    `workers` outside 1–64). A run answers `{report, tables}`, the report
    the command line's own JSON made one line (whitespace outside its
    strings dropped, `compact`), so that the lines framing holds. Its
    progress goes as `reflux/progress` (`block`, `pass`, `ended`,
    `point` with `done` and `total`). `$/cancelRequest` sets the run's
    `Flag` (a mutex: the worker reads it); a cancelled run answers LSP's
    RequestCancelled, −32800, with its report so far as `data`, and a
    queued one "cancelled before it began". A cancel for an answered or
    unknown id is ignored. Shutdown answers every run first.
  - `envelope`, `binary`, `water` and `kinetics` are `main`'s code: `main`
    gives them as `service.Tools` (`serve_command.v`'s `ServeTools`), as
    it gives the unit makers (M4's D1), and their answers are the commands'
    `--json` byte for byte (a test).
  - `service/tables.v`: each run's tables in the session's unit set
    (D12): a solve's streams and component flows, a study's points, an
    envelope's and a binary's lines, a steam table's state. A column whose
    SI unit is one of the set's eight dimensions (T, P, the three flows,
    power, molar and specific enthalpy) is converted by `quantity`; any
    other (entropy, density, a fraction) stays SI and says so.
  - `tools/check.vsh` and `affected.vsh`'s serve smoke now runs a steam
    table between `initialize` and `shutdown` and needs its answer.
- **Tests:**
  - `flowsheet/watch_test.v`: on the reference flowsheet, the saturated
    loop, the interlocking loops, a spec inside the recycle, a heater's
    spec, two specs met by Broyden together and two blocks one after
    the other, a watcher hears every block begin and end and every row of the
    history, numbered from 1, and the report is the unwatched one's JSON
    byte for byte; stopped after 0, 1 and 3 passes, a solve makes no more
    and fails cancelled, its history the rows heard and its count the
    passes made (with a Jacobian's evaluations where the specs' is found
    by differences); `Tracing` is `Report.trace` line for
    line (one failed by its pass limit included, and one stopped
    before its first pass, "(no pass finished)"), and the joint block one
    table, each row its own numbers, a group it hasn't blank (the nested
    retry's, a target out of reach).
  - `study/watch_test.v`: a watched study is the unwatched one's bits on 1
    and 3 workers, every point heard once; a warm one too (a spec's, and
    tears by direct substitution), its spec's evaluations fewer than cold
    (62 against 88); each warm point asked before its passes; stopped
    after 3 points, the rest are cancelled (3 solved on one worker, fewer
    than 11 on three) and heard; a study with no loop stops between
    points; a point that can't be made is heard; the series PFR's
    optimisation stops, and watched unstopped it's the same bits.
  - `envelope/stop_test.v`: an envelope and a binary diagram stop at their
    next point, refused as cancelled.
  - `service/run_test.v`: all 19 goldens through `reflux/solve`, each
    answer's report the file's own JSON and its passes heard the history's
    rows; the reference flowsheet's tables in SI with bar, °C and kmol/h,
    each the report's number converted; a 400-point study cancelled after
    2 points answers −32800 with at most one point more solved, the rest
    `cancelled`, and the solve queued behind it "cancelled before it
    began"; each refusal of a run that can't begin; a fit's report; a
    report as one line (`compact`, escapes and a string's spaces kept);
    the heap within 256 KiB over 4,000 runs after 1,000; progress's pass
    numbers and points done; a document that loaded once and doesn't now
    refused; shutdown answering the runs first; a column converted by its
    SI unit alone; `main`'s tools given the request's values (a reactions'
    state, IF97, a stream).
  - `service/fuzz_test.v` sends solves, studies and steam tables too, and
    every request is answered once.
  - `main_test.v`: `--trace` prints each pass before the table; the
    service's tools are `reflux envelope --json`, `reflux water --json`
    (IAPWS-95 and IF97) and `reflux kinetics check --json` byte for byte,
    and an envelope stopped is refused as cancelled.
  - The touched modules and their dependents (`flowsheet`, `study`,
    `envelope`, `service`, `reactors`, `columns`, `fit`, `main_test.v`,
    `capi/flowsheet_test.v`): 70 test files, 69 passed and `main_test.v`
    once its spec trace's header was the joint table's; 54 minutes. After
    the planted mistakes' fixes and tests, `flowsheet`, `study`,
    `envelope`, `service` and `main_test.v` again: 47 of 47, 29 minutes.
- **Measured:** a cancel answered 26–33 ms after it's sent to a 400-point
  study on the reference flowsheet (the point in hand finished, its
  report and table made) and 5–12 ms for an envelope (`lkp_gas.toml`),
  three runs each, through `reflux serve`'s pipe: criterion 1's "within a
  pass". `service/run_test.v` takes 11 s, the 19 goldens solved twice.
- **Found:** a heap test from 200 runs warm grew 0.6 MB over 2,000 more,
  and 0.1 MB over 8,000 from 300 warm, a few bytes a run, the collector's
  noise rather than a leak: each part of a run alone (the runs' map, a
  solve watched or not, `run_job`, a flag) holds 0 over 2,000. A shutdown
  that cancelled the runs before it, tried first, answered a steam table
  sent just before it "cancelled before it began": shutdown now waits,
  and a client cancels what it no longer wants. A report's pretty JSON
  over several lines broke the lines framing (`compact`).
- **Not cancellable once begun** (`docs/deferred.md`): a fit, a steam
  table, a reactions' check and an envelope's critical points; each takes
  milliseconds on the files measured. D14 asks a cancel flag of `flowsheet`
  and `study` alone, so no decision moves.
- **Found besides,** by the planted mistakes' tests: a cancel inside a
  block's Broyden on tears and specs together came back as
  non-convergence, so the block went on to its nested retry, whose first
  pass refused and whose history replaced the rows made (a stopped solve
  now fails at once); and a study point that couldn't be made, or wasn't
  reached for a stop, wasn't heard, so a run's progress fell short of its
  total (every point is heard now).
- **CI on steps 0–4's push** (`69ff6aa`, run 49628300702) failed both gcc
  jobs on one Python test, `test_build.py`'s: each table
  `flowsheet-format.md` documents has its builder method, and step 4's
  `[diagram]` had none (step 4 ran no Python tests: the C API hadn't
  changed). `Flowsheet.diagram("unit" | "stream", name, …)`, written last
  as `write()` puts it, with a test that it loads and that a name the
  flowsheet hasn't is refused; `docs/python.md`. Both tcc jobs passed.
  `tools/python.vsh test`: 259 passed.
- **Planted mistakes** 60: 39 caught, 20 after tests were added (the
  watcher's history on a cancel and its pass count; a block's count from
  1; two specs by Broyden; the trace's blank groups and "(no pass
  finished)"; points heard failed or unreached; a warm point watched;
  the envelope's stop through `main`; IF97 and a reactions' state through
  the tools; shutdown's drain; progress's numbers and count; a document
  that loaded once; a scaled SI unit; the stopped joint block, after its
  fix), 1 explained: the study's ask before each point, which the solve
  asks again before its first pass (a block with no tears makes one), so
  removing it changes no outcome; it's kept to skip the point's remake.

### 6. Service documentation and parity — done

`docs/service.md`, every method; `ui/parity.json` and its test for the
service's side (D19). The full tcc check (D20).

- **Built** (2026-12-16):
  - `docs/service.md`: running it (`--lsp`), messages (framing, order,
    positions, numbers), the nine error codes and when each comes, and
    every method with its parameters and answer: the session's
    (`initialize` with the unit sets' table, `initialized`, `shutdown`,
    `exit`), the documents' (`didOpen`, `didChange`, `didClose`,
    `publishDiagnostics`, `window/logMessage`), the editor's six, the
    basis queries, `reflux/edit` with each of its ten operations, the
    eight runs with their command-line twins, `reflux/progress` and
    `$/cancelRequest`, and a closing table of every method, its kind and
    its twin. Linked from the README.
  - `ui/parity.json`: 27 actions (14 runs, 34 with their files and the
    goldens; 13 edits, each a list of operations on a golden), 9 reads
    and 8 protocol methods, each read and protocol method with why it
    has no twin. A run's twin is its command (`{file}` the path the
    service names from the URI), an edit's its text, and four runs name
    the Python test that holds Python to the same command's bytes.
  - `parity_test.v` (module `main`, 4 tests): every method in
    `service.methods` has one row and every row's method is the
    service's; every `reflux/…` method that isn't a basis query is an
    action; every action has a command; every `reflux/edit` operation
    has an action, and every operation an action names is one; every
    method has `### ` and every operation `#### ` in `docs/service.md`.
    Each run is asked of one session and its command run in process with
    `--json`; the answer must begin `{"jsonrpc":"2.0","id":N,"result":
    {"report":` + `service.compact(J)` + `,"tables":[`, byte for byte.
    Each edit is made on a copy of its golden in a session of its own,
    its LSP edits applied (UTF-8 positions), the document changed to the
    result and the file written; the service's solve of the document must
    be `reflux solve`'s of the file, byte for byte, and solved.
  - `python/tests/test_parity.py`: each Python twin the table names is a
    test in `test_command_line.py` (solve, study, optimisation, fit).
  - `service.methods` is now the gate: a message naming a method it
    doesn't list is MethodNotFound (a request, with the nearest name) or
    dropped (a notification) before dispatch, so no method can be added
    without the list, and so without its row and its heading.
    `service.operations` and `service.compact` are public for the test.
  - `reflux kinetics check --json FILE` (and `--json=FILE`), the twin of
    `reflux/kinetics`: `kinetics_json`, the one writer both use; its
    format in `report-format.md` ("The kinetics report"). For 0.11.0's
    CHANGELOG entry.
- **Tests:** `parity_test.v`, 4, 64 s under tcc (the 34 runs 24 s, the
  13 edits 9 s); `main_test.v`'s kinetics check, its JSON line for line
  what it prints on two files with a state, `--json=` and `--json`
  without a file refused; `server_test.v`, a method not listed refused
  even before `initialize`; `run_test.v`, a fit by a name the file
  hasn't refused with the ones it has. The service's 10 test files,
  `main_test.v` and `parity_test.v` all pass, and `test_parity.py` with the
  library built.
- **Found:** CI on step 5's push (run 49669168396) failed both Ubuntu
  jobs on `run_test.v` alone: its `uri_of` made `file:////home/…` from
  an absolute Linux path, read back as `//home/…`, so a report's `file`
  differed. The service is right; the test's URI was wrong. Fixed there
  and in the four service tests that build URIs so (harmless there: Linux
  reads `//home` as `/home`, and they don't compare it), checked in WSL.
  Every run, edit and Python twin agreed at the first run of the test:
  the service keeps no state that moves an answer.
- **For later in M14:** `kinetics explain` at a state, which D17 gives
  the Reactions editor, has no method yet: step 8 adds it, with a
  `--json` for `reflux kinetics explain` as its twin, and the gate and
  this test will hold it to both. The application's own actions (open,
  save, undo, a plot from a report) join the table in bundle C, and
  step 15 runs it through the application.
- **Bundle B's full tcc check** (D20, 2026-12-16): 213 test files, all
  passed; fmt, vet, the build and the smoke runs passed. The session
  running it ended at file 196 (none failed), so the 17 it hadn't reached
  ran on their own (all passed; `eos/flash_test.v` 21 minutes of them),
  and the build and smoke steps by hand, as `check.vsh` makes them.
- **Planted mistakes** 29: 28 caught, 1 after a test was added (a fit's
  `name` dropped, invisible with one fit a file: `run_test.v` now asks
  for one the file hasn't). Three tests were written before the run for
  mistakes foreseen: the gate before `initialize`, the table's
  operations against the service's, the kinetics JSON against what's
  printed. The rest: the method and operation lists shortened, the
  kinetics JSON unwritten, cut, miscounted or mislabelled, `--json`'s
  forms, the service's kinetics run naming another file or skipping the
  state's check, a report not compacted, an envelope's stream dropped,
  the state cache ignoring a new version, a full-text change ignored, an
  edit's answer cut to one edit, and the table and `service.md` each
  missing a row, a command, a heading, or naming the wrong file or IF97.

### 7. The shell, the layout and files — done

`ui/`: Tauri 2, Svelte 5, Vite, `shell.ts` (D2), the service's lifecycle
(D3); the approved design system's components; the docked layout, menus,
the command palette, the status bar, settings (unit set, figures, theme);
open, save, recent files, a file changed outside, many windows.
*Amended in step 0, approved on 2026-12-15:* the centre's documents in tabs, split
and moved to windows of their own; the tree's three sections and states;
Go to anything; F8; the basis chip; the start page and New flowsheet.

- **Built** (2026-12-16), with no V changed (so no tcc check, D20):
  - The toolchain, pinned (D18): Node 24.22.1, pnpm 10.11.1 (`engines`,
    `engine-strict`, `save-exact`, the lockfile), Svelte 5.61.0, Vite
    8.4.3, TypeScript 6.0.3 (strict, `noUncheckedIndexedAccess`), Tauri's
    API 2.13.0 and CLI 2.13.1 with the shell, dialog and fs plugins,
    Vitest 5.1.2, ESLint 10.17.0, Playwright 1.66.0 (core: the browsers
    are the machine's), StrykerJS 10.1.1, IBM Plex from Fontsource
    (bundled, so no font is fetched); Rust 1.100.0 by
    `src-tauri/rust-toolchain.toml`.
  - `src/shell.ts` (D2), Tauri's half and a browser's; `tools/bridge.ts`,
    the browser's shell as a Vite plugin (a WebSocket at `/shell`: the
    service spawned, files read and written under the repository, for a
    page of the server's own origin alone); `src-tauri/`, Tauri's
    template and three plugins, the capability allowing the sidecar with
    `serve` alone; `tools/sidecar.mjs` builds `reflux` as the sidecar
    (tcc for development; step 16 builds it with gcc `-prod`).
  - `src/lib/`: `rpc.ts` (JSON-RPC: requests, progress by id, cancel,
    a server's request refused), `service.ts` (D3's life: start, restart
    with every document's text, the crash limit, units, stop), `uri.ts`,
    `lsp.ts` (UTF-16 positions), `tree.ts` (the model tree from the
    outline, the diagnostics, the model and the solve), `problems.ts`
    (F8), `area.ts` (tabs in groups), `documents.ts` (a file changed
    outside judged, the title, New flowsheet's text), `settings.ts`,
    `format.ts`, `fuzzy.ts`, `keys.ts`. Each a set of plain functions
    or a class with no Svelte in it, so Vitest runs it alone.
  - `src/app.svelte.ts`, the window's state and its one list of
    commands (menu, shortcut, whether it applies), which the menus, Go to
    anything's `>` and the keys all run; 16 components (`MenuBar`,
    `Toolbar` with the basis chip and the unit set, `Tree`,
    `Documents` with tabs in up to four groups, `TextDoc`, `StartPage`,
    `SettingsDoc`, `UnitsDoc`, `Inspector`, `Results` with Streams,
    Messages, Convergence and Plots, `StatusBar`, `Overlay` for Go to
    anything and the commands, `Splitter`, `Icon`, `Mark`, `App`).
    `src/tokens.css` is step 0's tokens with the layout's sizes added
    (`ui-design.md`, "Space").
  - What steps 8 and 9 own is here only as far as step 7 needs it: the
    text is a `<textarea>` with a line gutter until Monaco (step 8), and
    Solve, Stop, the stream table and the convergence history are the
    service's `reflux/solve` shown plainly, enough to show a unit's state
    in the tree; Auto-solve is a setting that nothing acts on yet (step 9).
  - CI's `ui` job on both OSes (svelte-check, ESLint, Vitest), brought
    forward from step 16, which adds the browser tests.
- **Tests:**
  - Vitest, 12 files, 184 tests (3 s): each module of `lib/`; the
    service against a fake shell (crash, restart with the texts, the
    limit and its window's edges, a hang killed, one deaf to a kill
    forgotten, a request during a restart sent to the new service, a stop
    or a unit set asked during a start); the model tree held whole to
    `test/fixtures/trees.txt`, a row a line, in eleven states (not solved,
    solved, failed with warnings, stale, a planted error and a loose
    diagnostic, reactions, an optimisation, a study, every kind of table,
    an empty text), read through; and `tokens.test.ts`, criterion 11's: every `.svelte`
    style and stylesheet but the tokens' names no hex, colour function,
    named colour, px, pt or rem; a font, type size and weight only by
    its token; no shadow, gradient, transition or animation; and every
    `var(--…)` a token that exists. And criterion 10's: `shell.ts` is the
    one importer of `@tauri-apps` (ESLint's `no-restricted-imports` too).
    The tree's fixtures, `test/fixtures/*.json`, are the real service's
    outlines and diagnostics of four goldens and one planted bad unit
    (`tools/outline.mjs`).
  - `e2e/app.test.ts`, 12 tests (35 s), the application in Edge
    (Chrome on Linux) through the bridge against `reflux serve`: the
    reference flowsheet's tree, solve, stream table and inspector; every
    tree row selected; F8 and Shift+F8 to a planted error, the caret on
    its line; Go to anything to a unit and a command; every menu by click
    and F10 and arrows; **the service killed mid-solve** (the solve fails
    with why, the window says so, a new service gets the unsaved text and
    solves it: criterion 9); another unit set (°C); open, save, the recent
    list, a file changed outside with and without unsaved text, Keep mine;
    New flowsheet and Save as; closing unsaved text (Cancel, Don't save);
    a split, and a tab moved to its own window with its unsaved text; the
    settings and a pane's width kept across a reload. Four screens (the
    main window light and dark, Go to anything, the start page) held to
    `e2e/screens/` on Windows at 0.1% of their pixels, the solve's time
    set to one value first.
  - `e2e/shell.test.ts`: the built application (`tauri build --debug
    --no-bundle`, 11 minutes the first time; a debug build's page is
    Vite's on port 1420, which the test starts if need be) driven over
    WebView2's debugging port: the shell is Tauri's, the sidecar starts, a file is
    read and solved, the sidecar killed mid-solve and replaced with the
    unsaved text (6.8 s).
  - svelte-check with warnings as errors: 0; ESLint: 0.
- **Found:**
  - A unit set chosen while the service was still starting was lost:
    the stop found no process yet and did nothing, and the restart took
    the start under way, in the old set. A stop now lets a start finish
    first (planted mistakes found it).
  - A failed solve marked every unit without a warning "The solve failed
    before it", upstream units too, and its streams and feeds "solved":
    a failed report keeps no unit's numbers, so they're "unsolved: The
    solve failed at second" (the tree's golden, read through, found it).
  - A restart said "restarting" only once the old process had gone, so
    during its shutdown the unit set could be changed again and a second
    restart begun beside it. A restart says so as it begins, and the
    unit-set controls and `setUnits` wait for "ready" (a unit test and
    the browser test hold it).
  - A request asked while the service restarted for another unit set
    went to the service being stopped, and failed as "stopped (exit 0)":
    a request now waits for a restart under way, and the state reads
    "restarting", not "stopped", meanwhile (two tests).
  - Five significant figures went to an exponent from 10⁵
    (`toPrecision`'s rule): 123 456 showed as 1.2346×10⁵. The decimal
    range is now the rounded value's exponent from −3 to 5, as the design
    says, 999 999.7 going on to 1.0000×10⁶.
  - The service's units are ASCII (`degC`, `m3/s`, `J/(mol K)`): the
    screen now writes them as the design's (°C, m³/s, J/(mol·K)), the
    report's own to be kept for the clipboard and CSV (step 9).
  - A write to a service that had just died threw in the bridge's
    process; it's now the window's to hear, as stderr.
  - Stryker finds no plugin under pnpm's strict `node_modules`: the
    Vitest runner is named in `stryker.config.mjs`.
  - A replacement string in JavaScript reads `$\`` as "the text before
    the match": an edit script pasted a test file's start into a regular
    expression. The scripts now pass replacements as functions.
- **Planted mistakes** (StrykerJS 10.1.1 on `src/lib/*.ts`, 8 minutes;
  `pnpm mutate`): the first run planted 1,409, caught 1,100 (10 by
  timeout), and 307 lived or were reached by no test. Each was given a
  test, or its code went, or is explained. The last runs planted 1,359
  (fewer, the code that went), caught 1,326 (7 by timeout); 33 explained:
  - Code that went, doing nothing a test could see: `keys.ts`'s
    `k.length > 1` (every named key has a capital); the index
    tiebreaks in `problems.sorted` and `fuzzy.rank` and `rank`'s
    empty-query guard (sort is stable); `rpc.receive`'s `typeof` test
    (a parsed number or string has no `jsonrpc` either); `settings`'
    array test (a list's settings are none, as `{}`'s); `format`'s null
    and undefined tests (one `finite` type guard); `area.close`'s
    fallbacks; the tree's label rule (always the table's name), Streams'
    and Plots' `target: null`, and the Components row's join over one
    table's rows.
  - Tests added: the service's 14 above; JSON-RPC's codes, a bad line's
    reasons, progress with no listener; keys' named keys and Shift, a
    shortcut matched whole; positions at an empty first line; URIs with a
    colon or two slashes; problems' severities and sources, a line's
    characters, equals' order, a file not listed; settings' key and
    defaults, `1e999`, a stored null; documents' fields and every
    model's name; the dash, the minus, no value, a time at each edge;
    fuzzy's exact scores and places, worked by hand (one hand-worked
    case was wrong: "sp" is a substring of "saveaspath"); area's 12 (the
    focused group found wherever it is, a tab shown where focus is, moves
    and closes at each edge); the tree's golden and `rowAt` at line 0.
  - Explained (33): initial values set again before use (service 2,
    fuzzy and tree defaults never taken 5); guards that can't be reached
    (the service's stopped guard after a start 3, a cancel before sending
    3 and notify's `?.` 1, area's 3, `m ?? ''` 1, `proc?.write` with
    no process 1, `!rpc && !proc` once a stop waits for a start 1); ties
    and edges that give the same answer (`worst`'s tie, `step`'s
    `j <= 0`, fuzzy's scan past the end, its `best <= 0` since 0 is
    always a word's start, its `last !== undefined`, `rowAt`'s
    same-line leaves and doc targets 2, an unknown state's rank, joining
    the names' lines with nothing, `SI` as the default, a primitive's
    settings, folding case up or down); and two restarts at once, which
    can't happen now (below).

### 8. The editor — done

Monaco: the Monarch grammar, semantic tokens, diagnostics, hover,
completion, definitions; the model tree from the outline. *Amended in step
0, approved on 2026-12-15:* and the basis editors on step 3's queries and step 4's
edits: Components, Models, Reactions (its rate in a small Monaco editor
with the typeset rate beside it), Units of measure.

- **Built** (2026-12-16 to 12-17). V changed (the service's reads), so
  bundle E's full check covers it (D20); here, the touched tests and
  `tools/affected.vsh`.
  - `ui/src/editor/`, the one place Monaco 0.58.0 is imported, loaded
    once the window is up: each open document one Monaco model while it's
    open (so one undo history holds the typing and every form's edits);
    the Monarch grammars, the flowsheet's and an expression's
    (`lib/code.ts`); the service's semantic tokens, diagnostics as
    markers, hover, completion, definitions and references; the theme
    from the tokens, five code colours (D8 amended below). The model tree
    is the outline's, read against the text the outline was made from.
  - The basis editors, each a form on the file's own tables whose every
    change is a `reflux/edit`, applied as one minimal replacement, one
    step of undo (`lib/edits.ts`, D5): **Components** (the catalogue
    searched, the file's list with its constants in the session's set,
    added, moved, removed with its uses if asked; New flowsheet opens it);
    **Models** (the family and its options, each with when it suits; the
    pairs as a matrix with each value's source, a pair set by hand);
    **Reactions** (sites, reactions, definitions; the law's fields, the
    rate in a small Monaco editor with the rate typeset by Temml beside
    it; `kinetics check`'s findings; the reactions × reactors matrix; at
    a state, `kinetics explain`'s factors and K(T)); **Units of
    measure** (reflux's three sets and the user's own, D12). The
    inspector shows a form's selection (`lib/inspected.ts`).
  - The service: `reflux/values` (a document's TOML as JSON in its
    keys' order, the last good values while it doesn't parse),
    `reflux/rates` (`kinetics explain` as JSON, with no state or at
    one), compounds with their structure, SMILES, constants (in SI and in
    the session's set) and file, a document's own compounds; a unit set
    of the user's at `initialize`, its choices in the answer
    (`service/units.v`); `reflux kinetics explain [STATE] --json`, the
    same report (`plain` beside `unicode` and `latex`).
  - Not here: Models' "Fit…" is a run, step 9's with the other runs; a
    plot of K(T) is step 10's.
- **Tests:**
  - V: `service/units_test.v` (new: reflux's sets as they were, each
    quantity's choices, a set of one's own, ten refused with why,
    `initialize` with one), `basis_test.v` (the values in order, keys
    escaped, a closed document's values gone; compounds' constants in SI
    and in the set), `run_test.v` (a solve's tables in a set of one's
    own), `main_test.v` (`kinetics explain --json`'s parts and state),
    `render_test.v`, `parity_test.v`. Those and every test of `service`
    and `kinetics` and `flowsheet/reactions_test.v`, 21 files, pass under
    tcc (8 minutes on 4 jobs). `affected.vsh` reaches 186 since `main`
    (step 2's `expr`): the full check, bundle E's (D20).
  - Vitest, 253 tests in 16 files: `code.test.ts` runs Monaco's own Monarch lexer in
    Node over a corpus of every rule of both grammars
    (`test/fixtures/grammar.toml`, `expressions.txt`), held whole to
    `tokens.txt`, read through, and over every golden flowsheet and
    kinetics file (each line read from the top level, a header a header
    and a key a key); `basis.test.ts` holds every menu's choices to
    `choices.txt`, read through, each value a word `flowsheet/` reads;
    `units.test.ts` holds reflux's sets to `service/units.v`'s;
    `edits.test.ts` checks the minimal replacement against a code-point
    oracle on 2,000 seeded pairs.
  - The browser tests, 16 in Edge against `reflux serve` (four new: a
    set of one's own kept and removed; the editor's colours, hover,
    completion and definitions; every basis editor's edit undone byte for
    byte; Reactions' typeset rate, reactor sets and a law written out), eight
    screens held, four new (`components`, `editor`, `models`,
    `reactions`). The three written before the grammar's fix were written
    again: keys the service's tokens don't colour (`in`, `out`, an inline
    table's) are now the key's colour, not the text's.
  - The built application: `e2e/shell.test.ts` passes (11.4 s; the debug
    build again in 2.5 minutes). A debug build's page is Vite's, so
    Tauri's CSP was checked apart: the production build served with the
    CSP read from `tauri.conf.json` (`connect-src` the bridge's), a
    flowsheet and Reactions opened, no violation, and the editor's
    worker, Plex, Noto Sans Math, Temml's font and the codicons loaded.
  - svelte-check with warnings as errors: 0; ESLint: 0.
- **Measured:** Monaco's chunk is 3.7 MB (951 kB gzipped), loaded after
  the window; the production build takes 5 s.
- **Found:**
  - The grammar never left a key's value: Monarch tries no rule once a
    line's characters are spent, so its `$` rule never matched, and after
    a file's first `key = value` every key was plain and every header an
    array (760 of the goldens' 1,301 lines). The service's tokens covered
    it once they came, so the browser test didn't see it; the planted
    mistakes' survivors led to running Monaco's lexer in the tests, which
    did. Six more from the corpus, read through: `in` matched at the end
    of a word (`main and` coloured "and" a unit), a subscript coloured a
    unit (`p[CH4]`), a name's digits numbers (`H2O`), `\u00b0`'s
    digits numbers, a quoted part of a dotted key plain, and `π` never a
    constant (`\b` needs a word's character). Then from the survivors: a
    bracketed unit took a `[` (`[ 5 p[CH4]` one unit), and the rate's
    grammar split a quoted name (`'let down'.T`).
  - `tableAt` read through the prototype: `unit.constructor.prototype`
    was a table (`Object.prototype`), and `orderKey` found `toString` in
    an empty `orders`. Each reads a table's own keys now.
  - The Components table showed constants in SI in a set of one's own:
    the window converted for reflux's three sets by name. The service now
    sends each constant in the session's set, the molar mass in g/mol by
    `quantity`'s unit, and the window converts nothing (D12).
  - The editor was made again at each keystroke, losing the focus (a
    Svelte effect read the text: `untrack`); a reveal (F8, a tree row)
    was taken as the user's own move and the tree followed it; the tree
    read its rows against the newest text, not the outline's.
  - `p°` squared typeset as `p^{\circ}^{2}`, a double superscript
    TeX refuses: a base with a superscript of its own goes in braces.
  - IBM Plex has no OpenType MATH table, so Temml's stretchy brackets and
    fractions fell back to the system's fonts: Noto Sans Math (D8
    amended).
  - V: a smart-cast sum-type parameter interpolated inside an `or` block
    makes C tcc refuses, and V falls back to gcc unasked (a 37 s test
    build past ten minutes; v-for-go). V's compiler panicked in its
    transform on an `assert` comparing two `or` blocks in a `match`
    arm of `basis_test.v`; a probe of the block alone compiles
    (deferred.md, to probe further).
  - json2 writes a map's keys sorted, so `reflux/values` writes the
    TOML's order itself; and json2 already writes NaN as null, so the
    rates report's own NaN test (a closure) went.
- **Planted mistakes:**
  - V (59, in a copy of the tree): 50 caught, 6 after tests were added
    (a key's escaping and `false` in `reflux/values`, a closed
    document's values forgotten, and three of `kinetics explain --json`'s
    fields: a part's `plain`, the state's y by compound, the rate's
    `plain`), 2 whose code went (`own_compounds`' second count check,
    the loop's own; the rates' NaN test, json2's), 1 explained
    (`path_of`'s `all_after_last('/')` does nothing to a Windows path;
    Linux CI's `components/71-36-3.toml` holds it).
  - StrykerJS on `src/lib/*.ts`: the first run planted 3,140 and 800
    survived, 451 of them in the grammar, which no test ran: that led to
    running Monaco's own lexer in the tests, and to the grammar's bugs
    above. The last run planted 3,094, caught 3,025 (10 by timeout, 2 a
    worker crashed by a string grown without end); 69 explained.
    - Tests added: the corpus's lines for every rule, each string form's
      words, escapes and stray brackets, every number's edge; the
      languages' configuration and word pattern; the styles the design
      names (`ui-design.md` now says which); the theme's ground; every
      menu's choices (`choices.txt`) and each a value `flowsheet/`
      reads; reflux's sets against `service/units.v`; the service's
      legend and unit choices from `initialize`; `minimalEdit` against a
      code-point oracle; the basis tables' edits, pairs, orders and rates
      written out.
    - Code that went, doing nothing a test could see: the grammar's
      `brackets` (no rule has an `@brackets` action); `hex`'s slice
      (`hexColour` gives #rrggbb); `basisKinds`; `applyEdits`' index
      tiebreak (sort is stable); `minimalEdit`'s three bounds guards (a
      read past the end is NaN); `parseOwnSets`' object test and
      `isBuiltIn`'s trim (each caller's); null tests that `formatNumber`
      and `typeof` already make; `withFormat`'s `set` test and its
      fallbacks (`formatNeeded` of no value is 1); `orderKey`'s
      unknown compound's list; the window's g/mol (the service's now).
    - Explained (69): step 7's 33, the same lines. New, 36: in the
      grammar 30, a class of one character where a run's (Monarch
      merges neighbouring tokens of one type), a class's complement that
      earlier rules leave nothing to (`\S`, `\W`, a word's last
      characters), `#.*$` and `#.*`, `/^#/` and `/#/`; in
      `basis.ts` 6: `notIn`'s filter (an unknown has no CAS number),
      `Math.max(1, …)` as `+1`, a label's `^` (the rates report's
      labels are names or subscripted, never dotted), and `writtenOut`'s
      changed flag (3, cost only: it stops the passes early).
- **For 0.11.0's CHANGELOG:** `reflux kinetics explain [STATE] --json`
  (the rates report, each part's `plain` beside `unicode` and
  `latex`); `kinetics explain`'s LaTeX braces a superscripted base;
  `reflux serve`'s `reflux/values` and `reflux/rates`, compounds'
  structure, SMILES, constants and file, a unit set of one's own at
  `initialize` and the answer's `reflux` block.

### The owner's notes on steps 7 and 8 — approved as drafted on 2026-12-21

The owner ran the application after step 8 and wrote eight notes
(2026-12-17, kept outside the repository with their screenshots). Each
below with what's proposed and where it goes. The notes that move the
layout amend D8 (`docs/ui-design.md`'s Layout) and step 8's basis
editors, marked so in D8's row. Approved as drafted on 2026-12-21, with
reaction types and sets in the application, not the file (3).

1. **Hide the bottom pane** (Ctrl+J, a double chevron down to hide, up to
   bring back). *Done:* the owner's commit (`812bf5f`), then its grid row
   taken out when hidden (the status bar fell into a 0 px row) and the
   double chevrons the note draws; `docs/ui-design.md`'s Layout says so.
2. **Simulation settings in one permanent tab.** Proposed: the tree loses
   its Basis section (Flowsheet and Analysis stay). One document,
   *Simulation*, pinned first among the tabs while a flowsheet is open,
   not closeable, holds Components, Models, Reactions and Units of
   measure as four sections on its left. The basis chip and Ctrl+Shift+,
   open it; Ctrl+, stays the application's settings. The four editors
   are step 8's, moved into it, so every edit is still a `reflux/edit`.
   Before step 9, whose screens it changes.
3. **Reactions.**
   - The equation typeset (Temml, as the rate is) in place of its text
     box: ⇌ when the rate law has a reverse term or an equilibrium reactor
     runs it, → otherwise. Beside it, *Edit* opens a table of the
     simulation's own components, each with its coefficient and side,
     written back as the equation's text. Before step 9.
   - The rate law's form in labelled groups, each with its units: the
     rate constant (A, Ea), the orders, equilibrium (K, the driving
     force), adsorption (site, power), the basis. The typeset rate below
     stays. Before step 9.
   - **For the owner to decide: types and sets.** reflux's file keeps a
     reaction as chemistry alone (its equation, and a rate law if it has
     one); each reactor says how it uses it: a conversion reactor lists
     `conversions` (the reaction, its base component as `key`, the
     conversion), a PFR or CSTR its `reactions`, an equilibrium reactor
     the ones it balances. So one reaction can be a PFR's kinetics and an
     equilibrium reactor's at once, which DWSIM's typed reactions can't.
     Recommended: types and sets in the application, not the file. *New
     reaction* asks Conversion, Equilibrium or Kinetic, which decides
     the form it shows; each reaction lists where it's used and as what;
     the Reaction sets table (reactor by reaction, step 8's) is the
     sets, and a conversion reactor's row there holds its base component
     and conversion. The alternative is DWSIM's: `[reaction_set.NAME]`
     tables and a type on each reaction, file format 10, with every
     reactor reading its set, a change to `flowsheet` and `reactors`.
4. **Better hover information.** Kept deferred (`docs/deferred.md`, the
   owner's word on 2026-12-21).
5. **The text and the diagram as one document's two views:** a code icon
   at the document's right shows the text, a flowsheet icon the diagram;
   switching keeps the selection (one already, by step 7) and remakes
   nothing. Split still shows both side by side. With step 12, since the
   diagram is what it switches to; until then the text opens as now.
6. **A better start page.** Proposed: with the Start tab in front, the
   tree, inspector, results and the toolbar's flowsheet controls (Solve,
   Auto-solve, the basis chip, the units) are hidden. The page lists
   recent flowsheets with their folder, when last opened, and their model
   and counts (the service's outline of each, read on showing), and New
   and Open. Discovering others' Python units waits for a place to find
   them (not in M14). Before step 9.
7. **Dark-mode text boxes.** *Done:* the owner's commit (`41f23fb`,
   `color-scheme` per theme), then the fields with no `type`, most of the
   forms', styled as text fields (they were the browser's white), and
   placeholders in `--text-3`. Its autofill rule (an inset shadow,
   refused by the tokens test: CI's failure) taken out, `color-scheme`
   tinting autofill already.
8. **Custom unit sets.** Built in step 8: Units of measure › *New unit
   set from the one shown*, kept in the application's settings so every
   flowsheet has it. Proposed besides: *New unit set…* at the end of the
   toolbar's unit list, so it's found where a set is chosen.

#### Built before step 9 — done

Notes 2, 3, 6 and 8 as approved (2026-12-21); 5 waits for step 12, 4
stays deferred. `docs/ui-design.md`'s Layout, The basis, Reactions,
Units of measure and A new flowsheet say what's built.

- **The Simulation tab (2):** `components/SimulationDoc.svelte`, the four
  step-8 editors as its sections (`data-section`, Up and Down between
  them); `lib/area.ts`'s `pin` (first in the first group, before any
  other tab) and `pinned`, which Ctrl+W and the tab's close button skip;
  `basis.simulation` on Ctrl+Shift+, (`lib/keys.ts` reads Ctrl+Shift+<
  as Ctrl+Shift+, , the key under it); the tree without Basis; the chip,
  the Basis menu, Ctrl+P and the status bar's unit set open a section.
- **Reactions (3):** `lib/reaction.ts`: an equation's terms read and
  written as `kinetics/equation.v` does (quoted names, a coefficient
  touching its species unless the whole is a compound's name),
  typeset (Temml) and in Unicode for a screen reader; the table of the
  simulation's components and back, each species kept as the equation
  named it; a reaction's uses from the reactors and its type from them;
  a conversion reactor's steps; mass action's orders. `lib/basis.ts`:
  `kUnit` (k's unit from the basis, per and orders), a kinetic
  reaction added whole (law, k, K, orders) so the file loads, and
  `basisEdits`, a basis or per changed with k's unit in one edit.
  `ReactionsDoc.svelte` reworked: New Conversion, Equilibrium, Kinetic;
  the typeset equation and Edit; the type as a radio group; "Run by …";
  the kinetic form in labelled groups; conversion reactors' rows in the
  sets and each step's base component and conversion.
- **The start page (6):** `lib/recent.ts` (a file's summary from the
  service's outline and model; its folder; when it was opened),
  `settings.opened` (when each recent file was last opened or saved,
  kept for the files still recent), `App.summarise`, which opens a file
  that isn't open to the service, asks, and closes it, one at a time;
  `StartPage.svelte`'s table; the tree, inspector, results and the
  toolbar's flowsheet controls and unit list hidden while it's in front.
- **New unit set… (8)** at the end of the toolbar's list: step 8's
  "New unit set from the one shown", then its section shown.
- **Tests:** Vitest 299 (was 253; `reaction.test.ts` 31 and
  `recent.test.ts` new; `area`, `keys` and `settings`' grown). Browser
  tests 18 (nine screens: `conversions.png` new, the rest written again
  for the tab and the tree): the Simulation tab pinned through Ctrl+W;
  each section by its tab; the typeset equation, an edit through the
  table and a new kinetic reaction, each undone; cat1's fuel cell given
  a second step, its base component and conversion; the start page's row
  for a saved file with the panes and controls gone. Each run twice
  clean. svelte-check, lint and Prettier clean.
- **Found:**
  - A kinetic reaction couldn't be added: an edit's operations are each
    placed against the original text, so a `set` after the `add` in one
    list found no table; then the file refused it unbalanced, without
    orders, and with k in a unit the rate didn't fit. Now one `add`
    with its values, from a table the user fills.
  - A basis couldn't be changed on a power law: the new basis made k's
    unit wrong, and k couldn't move first. `basisEdits` rewrites both;
    the section says the number was kept, to be fitted again.
  - A conversion step changed right after another was built on the
    file's values from before the first, undoing it. The section is now
    busy until its values are the text's version (`valuesAt`). The same
    may hold in Components and Models (`docs/deferred.md`).
  - The editor's screen was shot before the service's tokens (a table's
    name bold) and failed when run alone: it waits for them now. A
    completion answered after its document closed read a disposed model
    (seen once): it now gives none.
  - A Vitest test reading every flowsheet source failed once in the full
    run at Vitest's 5 s; given 30 s, as the grammar's.
- **Planted mistakes:** Stryker on the new and changed code of
  `src/lib` (`reaction.ts`, `recent.ts`, `basis.ts` from `kUnit` on,
  `area.ts`'s `pin`, `keys.ts`, `settings.ts`'s opened times): 1,002
  mutants, 114 survived or uncovered, `area.ts` and `keys.ts` none.
  Tests were added for most; the code of others went (`basis.ts`'s
  `measure`, which `kUnit` already did; the parser's unreachable
  checks; one `sameSpecies` for three copies of a match). 14 explained,
  each equivalent: a default never read (`known`'s `undefined` for
  `false`, a `per` or `basis` that `kUnit` takes as its default, an
  alias list for data that has one, the tree's unit set for counts), a
  regex whose input can't tell (`\d` for `\d+` before `\d*`, a
  fraction's `$`), a guard whose case can't arise (the tree always has
  Flowsheet, Feeds and Units; a unit that isn't a table has no type), an
  `at === undefined` that `!(at <= now)` already is, and a path compared
  in upper case on both sides.

### 9. Solving and results — done

Solve, progress and cancel; the stream table (streams and properties
chosen, phases, the unit set, copy, CSV); messages linked to unit and line;
the convergence history; studies', optimisations' and fits' reports;
`water` and `kinetics check` panels. *Amended in step 0, approved on 2026-12-15:*
Auto-solve, each valid edit solving again with the run before cancelled
and the time in the status bar; a stale result greyed, never hidden.

Built (2026-12-21 to 12-22). `docs/ui-design.md`'s Always solved,
Layout and Motion and feedback say what's built.

- **The service** (`service/run.v`, `tables.v`): each run answers
  `{report, tables, csv}`, `csv` the command's `--csv` for the same run
  as text (solve, study, optimize, fit), or null where it writes none (a
  failed solve, and the runs whose command has no `--csv`); a cancelled
  run's `data` carries it too. A solve's tables: `streams`, `component
  flows`, `mass flows`, `mole fractions`, `mass fractions`, and for each
  phase any stream has its share, H, S, V, viscosity, thermal
  conductivity and surface tension and its `… mole fractions`, null in a
  stream without it. An optimisation's: `inputs` (lower, upper, start,
  optimum), `objective`, `constraints` (each one's two sides),
  `iterations`. A fit's: `parameters` (start, value, standard error,
  lower, upper) and `residuals`. `docs/service.md` and `ui/parity.json`'s
  note follow.
- **The application:**
  - `lib/runs.ts`: a solve's blocks heard from `reflux/progress` (each
    block's units, tears and specs by name, each pass's residuals), a
    run's progress in words and how much is done, Auto-solve's rule, the
    stream table's groups and rows, a CSV's cells (RFC 4180) and the
    clipboard's tab-separated text, a run's words.
  - `app.svelte.ts`: runs of every kind, one at a time; Auto-solve on an
    edit's diagnostics (no error, the text's own version, changed since
    its last solve, that solve under a second; 120 ms after, so a burst
    of keys solves once; a solve of older text stopped for it and the new
    one started when it ends; never a study, optimisation or fit
    stopped); each study's, optimisation's and fit's last outcome; Copy
    and Export CSV… (the shell's save dialog with a CSV filter); a unit
    set changed drops the results in the old units and solves the shown
    flowsheet again; Run › Run the study, optimisation or fit shown
    (Ctrl+F5); Tools › Steam table; `busy`, for the screens.
  - `Results.svelte`: the stream table as a quantity a row and the
    streams across, groups by toggle (kept in the settings,
    `streamGroups`), the streams chosen, a heading a group where there's
    more than one, Copy and Export CSV…, stale greyed and said;
    Convergence a table a block that iterated.
  - `RunDoc.svelte` and `ResultGrid.svelte`: a study's, optimisation's or
    fit's document (the tree's rows lead there; `Tab.name`), Run and
    Stop, its outcome and time, its tables, a study's points with their
    status and why, a fit's constants as the file writes them, Copy,
    Export CSV…, Show in text, stale greyed and said.
  - `WaterDoc.svelte`: the steam table. `ReactionsDoc.svelte`: the check
    at the state explained (each reversible rate followed to where it
    stops). `StatusBar.svelte`: the run's words, a bar for points, Stop.
  - `App.svelte`: the window's one column no wider than the window: the
    stream table of a wide flowsheet widened the whole window (found
    when cat1's thirteen streams first showed).
- **Criterion 7:** the browser test edits the reference flowsheet twice
  at once, Auto-solve solving the second text; Copy of ten streams is
  `reflux solve --csv`'s cells for them, Export its file byte for byte;
  a study's Copy is `reflux study --csv`'s cells. `parity_test.v` holds
  every run's `csv` to its command's `--csv` byte for byte (25: nineteen
  goldens, the study, two optimisations, three fits).
- **Tests:** V: `run_test.v` (a solve's tables its report's numbers to
  the bit in SI, a phase absent as null; an optimisation's and a fit's
  tables likewise; a cancelled study's CSV a row a point; a failed
  solve no tables and no CSV), `parity_test.v`
  (each run's CSV). Vitest 336 (`runs.test.ts` new; `area`, `settings`
  and the tree's golden grown: a run's row leads to its document).
  Browser tests 22 (twelve screens: `study`, `convergence` and
  `steam_table` new; `main_window`, `components`, `reactions` and
  `conversions` written again, the stream table's toggles and the
  flowsheet solved by Auto-solve after the basis editors' edits).
  svelte-check, lint and Prettier clean.
- **Found:**
  - The window's grid had one implicit column, as wide as its widest
    content: a wide stream table widened the window.
  - Svelte 5 trims the whitespace at the start of an element's children:
    `<span> · stale</span>` lost its space (`&nbsp;` or a mustache).
  - A tree group's rows come with the outline, after the row itself: a
    test opening a group waits for its `aria-expanded`.
  - The dark screen was sometimes shot before Monaco styled the service's
    tokens again in the new theme (a unit in its string one colour with
    it): the test waits for them, as `open` does. The killed-service test
    found Auto-solve's solve ending as it was caught, so the kill came
    late: it turns Auto-solve off and solves by F5.
  - A failed solve's answer had no test: one holds it to no tables and a
    null CSV (found by a planted mistake).
- **Planted mistakes:** V 32 (the answer's CSV in each run, a cancelled
  run's data, every table's columns and rows, a phase absent, an empty
  fit), all caught, 1 after a test was added (a failed solve given a
  CSV). Stryker on `runs.ts` and `area.ts`'s `keyOf`: 410 mutants, 44
  survived first; tests were added for most, and code went (`runKinds`,
  a list nothing read; a count's and a fraction's tests written as the
  one check each needed). Then 4: 1 caught once a test was added (a
  setting that isn't an array), 3 explained, each equivalent (Auto-solve's
  `lastMs === null ||`, `null < 1000` being true; a group's missing
  table, the groups listing only the tables there; a CSV row's first
  cell `?? ''`, `csvCells` making no empty row).
- **Not built:** Models' "Fit…" (`docs/deferred.md`: a fit needs a fit
  file of its own and measured points; how the application makes one is
  the owner's to decide). The steam table's Copy has no command twin
  (`reflux water` has no `--csv`; deferred.md).

### 10. Plots — done

The chart (D13); the phase envelope, the binary diagram, a study's
outputs, a PFR's and a column's profiles; export. Each a document (D13 as
amended and approved); the bottom tab's list and preview; the
inspector's links to a unit's plots.

Built (2026-12-22). `docs/ui-design.md`'s Plots says what's built,
`docs/design.md`'s Plots how.

- **The service** (`service/tables.v`, `run.v`): a solve's answer adds a
  table a unit along its length: `profile NAME` (a PFR's volume, length,
  T, P and each compound's molar flow, a row a step), `column NAME` (a
  stage a row: T, P, V, L, each phase's H) with `column NAME x` and
  `column NAME y`, and `exchanger NAME` (duty, the hot and cold T). An
  envelope's answer adds `dew points` and `bubble points`, its points
  split into the line's two sides at each critical point it crossed
  (where `reflux envelope` places it: between two points in both T and
  P), each crossing ending one side's run and beginning the other's, a
  side's runs apart by a null row; `marks` (each critical point, the
  cricondenbar and cricondentherm, an unstable critical point) and
  `metastable points`. A binary diagram's adds `azeotropes` (x, T, P;
  minimum- or maximum-boiling). `docs/service.md` follows. No new method,
  so `ui/parity.json` is as it was: each plot's run (solve, envelope,
  binary, study) has its twin there already.
- **The application:**
  - `lib/chart.ts`: scales on d3-scale (nice limits unless zoomed, a log
    axis, a reversed one), ticks (an axis's all ×10ⁿ where its largest is
    large or small, a true minus, powers of ten on a log axis), paths on
    d3-shape with a gap at a NaN, the nearest point within 24 px, a drag's
    zoom, labels' places (a mark's at the clearest of six places about it;
    a series' beside its point whose box the curves, the marks' labels and
    earlier labels cross least, above or below it, off the frame's top and
    bottom), and a plot's CSV.
  - `lib/plots.ts`: each plot from the service's tables and nothing else
    (criterion 8), a plot's name in its tab (`profile:reactor`, a binary's
    `A|B|at`), the flowsheet's plots for the tree and the Plots tab, a
    row's own for the inspector.
  - `lib/exports.ts`: the SVG standalone (computed styles written in,
    classes taken out, the page's background behind), the PNG that SVG
    drawn at twice its size.
  - `Chart.svelte`: the chart, its crosshair's reading in its own line
    beneath it, zoom by a drag (a double-click to see it whole), stale
    greyed; compact for the preview. `PlotDoc.svelte`: a plot's
    document: its choices, Trace or Run and Stop, its outcome, Export
    SVG…, PNG…, CSV…; an envelope and a binary diagram traced when first
    shown.
  - The tree's Plots rows lead to the documents; the Plots tab lists them
    and previews the selected unit's; the inspector lists the
    selection's plots. The shell writes bytes (`writeBytes`, Tauri's
    `fs:allow-write-file`), its save dialog with SVG and PNG filters.
  - d3-scale 4.0.3 and d3-shape 3.2.1 (ISC), pinned with their types.
- **Criterion 8:** the browser tests hold each plot's exported CSV to its
  command's report, every number to the bit: lkp_gas's envelope (every one
  of `reflux envelope --json`'s 158 points on its side, the critical point
  on both, the cricondenbar), acetone–methanol's T–x–y at 1 atm on
  mhv2_nrtl (each branch's bubble and dew points, the minimum-boiling
  azeotrope), the reformer's molar flows along its length and the
  depropanizer's liquid fractions by stage (`reflux solve --json`), and
  methanol_study's output against its input (`reflux study --csv`); the
  SVG and PNG written, the PNG twice the chart's size; the crosshair's
  reading and a zoom and back.
- **Tests:** V: `run_test.v` (a solve's unit tables its report's numbers
  for a PFR, a column and an exchanger, each column with its unit and each
  row its point or stage; an envelope's sides split at its critical
  points, on reports made to cross twice, between the first two points,
  at a point's own T and where the line turns back; its marks and
  metastable points; a binary's branches and azeotropes),
  `parity_test.v`. Vitest 418 (`chart.test.ts` and `plots.test.ts` new,
  `runs.test.ts` grown, the tree's golden with the Plots rows). Browser tests 25 (fifteen screens: `envelope`, `binary`
  and `pfr_profile` new; the other eleven but the start page written
  again, the Plots tab's count and the tree's Plots group). svelte-check,
  lint and Prettier clean.
- **Found:**
  - A binary diagram traced before the file's compounds had come, named
    `||1 atm`: a run is named only once both compounds and where are
    chosen.
  - Labels at a curve's last point ran over marks' labels and other
    curves (the envelope's dew points over the cricondenbar, the
    azeotrope's label along both lines): labels are placed by what crosses
    their box, each curve filled in to 4 px so a box can't fall between
    two of its points.
  - The SVG export kept Svelte's `class` attributes on the gradient's and
    clip's elements (the browser test).
  - An axis's ticks could mix forms, `90000` beside `1.0×10⁵`, each tick
    choosing by its own size: the axis's largest chooses for all (a planted
    mistake at the boundary).
  - A critical point whose report didn't say it was stable was marked
    unstable: a mark now only for `stable: false` (a planted mistake).
  - CI's Windows ui job failed on Prettier (run 50993003418, step 9's
    push): `.gitattributes` pinned LF for V, Markdown, TOML and JSON but
    not the UI's sources, which Windows checks out CRLF. Now `ui/**`
    TypeScript, JavaScript, Svelte, CSS and HTML too (their committed
    bytes LF already; `spike/m14` keeps its own).
- **Planted mistakes:** V 39 (the unit tables in a solve's answer, each
  one's columns, units, labels and rows; the envelope's sides, its
  crossings, marks and metastable points; a binary's branches and
  azeotropes): 27 caught first, 12 survived. Tests were added for 11 (each
  unit table's columns named with their units and its rows' labels, the
  reformer made 2 m long so that its length isn't its volume's number; a
  crossing between the line's first two points, at a point's own T, and
  where the line turns back in T; a cricondentherm; a point not
  metastable; the envelope's `points` table, first run against the parity
  test alone), and 1's code changed: a critical point that didn't say
  whether it was stable was marked unstable, and now only one the report
  marks `stable: false` is. The two mutations of the new code and the 11
  were then caught. Stryker on `chart.ts`, `plots.ts` and
  `exports.ts`: 1,028 mutants, 737 caught first, 217 survived, 74 not
  reached (57 of them `exports.ts`, which draws in the page: held by the
  browser tests, and left out of Stryker as the components are). Tests
  were added for most (each of a mark's six places and its box, the
  boxes' edges, the label's score term by term, the subsampling, the
  push apart, each plot whole), and code went: guards whose work a NaN
  already does (the nearest point, a traced curve, a mark's and a
  series' candidates), a lone tick's `|| 1`, defaults for parts that are
  always there, a study's `inputs < 1` (another check implies it), a
  column's stage fallback (each row has its label), the push apart's
  two conditions (now a max), `!!zoom` and the position term's `+ 1`.
  Then 907, all caught. `runs.ts`'s new lines: 71, 6 survived; a binary
  run's name read through `plots.ts`'s `binaryParts` and tests added:
  74, all caught.
- **The owner's note on the application** (2026-12-22, during this step):
  a button beside fields looks like a field, and the green balance line
  is crammed. For later, in `docs/deferred.md`.
- **Not built:** a plot of K(T), which step 8 promised to step 10
  (`docs/deferred.md`: the service gives K at one state; a curve wants a
  run over a range of T). For the owner to decide. An exported plot's text
  is in the viewer's font, not the application's (deferred.md). A heat
  exchanger's T–Q curves are a sixth plot, not in the step's list.

### 11. Symbols — done

The 19 unit types' symbols and ports, one sheet, reviewed together.

Built (2026-12-22), with steps 12 to 14. `docs/ui-design.md`'s The
diagram says what's built, `docs/design.md`'s The diagram how.

- `lib/symbols.ts`: the 19 unit types in ISO 10628's style, line art in
  one stroke on the diagram's 8 px grid, each symbol's size and every port
  a whole cell, so a stream is routed cell by cell. A symbol grows with its
  ports: a mixer's inlets, a splitter's outlets, a drum's and a decanter's
  inlets, a column's feeds and draws, spread along their side. A flip
  mirrors the shapes and the ports, never a letter (the reactors' X, K and
  G) or a name: a letter's centre goes where the mirror takes it. A type
  it doesn't know is a plain box with its ports still placed; a feed's tag
  has its port on the right, a product's on the left, each as wide as its
  name.
- The palette's seven groups (mixing and splitting, heat transfer,
  pressure change, separation, reactors, columns, your own), each type
  once. `Symbol.svelte` draws one; `SymbolsDoc.svelte` is Help › Unit
  symbols, every symbol on one sheet by those groups, each port named
  where its streams meet it, the feeds' and products' tags: the sheet to
  review together.
- Tests: `symbols.test.ts` (every port at a whole cell on its side, apart
  and in order; flips, twice none; growth; every unit of every testdata
  flowsheet drawn with its own ports; the sheet held to
  `test/fixtures/symbols.svg`).

### 12. The diagram — done

Drawn from the model and its layout: pan, zoom, select, the grid shown or
hidden and snapping, guides, align, distribute, same-size, nudge, all by
keyboard too; state colours (unsolved, solved, warning, failed).

Built (2026-12-22), with steps 11, 13 and 14.

- **The service:** `reflux/flowsheet` (`service/diagram.v`): the
  flowsheet as the text last loaded, `stale` when it no longer loads;
  its units, each with its type and its ports in the unit's order (the
  port's name, inlet or outlet, its stream, and the key and list place
  `connect` takes), its feeds and products, and the file's `[diagram]`
  (cells, flips, bends). `docs/service.md` says it; `ui/parity.json`
  has it as a read (a change is an edit). The `flip` key is a word
  (`horizontal`, `vertical` or `both`, D6 as amended), the edit's
  `none` taking it away.
- **`lib/diagram.ts`:** the drawing from that answer, each block where
  the file puts it or where the automatic layout does (D10), a tag by its
  port's cell; the selection as a value (a click, Shift and a click, a
  box); moves, nudges, align (six ways on the selection's bounds),
  distribute (equal gaps, its ends kept) as places; a drag pulling a port
  in line with the one it's wired to; each unit's state by its id; the
  names (below).
- **`diagram.svelte.ts`:** a document's diagram, one per document, so a
  split's two diagrams share it: the service's last answer, the layout,
  the selection (one with the tree's), the view.
- **`DiagramDoc.svelte`:** the view (the wheel about the pointer,
  Shift+wheel, the middle button or Space and drag pan; 20% to 400%;
  fitted to the document until it's panned or zoomed); the grid shown or
  hidden (Ctrl+'), snapping to guides (Ctrl+Shift+', Alt while dragging
  leaves them); the selection's dashed accent box; the ports' circles on
  the unit under the pointer or selected; a failed or warned unit's mark
  at its corner, its state as the tree's, never a recoloured symbol; the
  keys (the arrows nudge a cell, Shift five, or pan with nothing
  selected; Ctrl+A, [ and ]; Esc). The toolbar's align, distribute, flip
  and lay-out buttons, each a command with its key in the menus and
  Ctrl+Shift+P. A flowsheet with a unit opens in its diagram (the owner's
  note); Ctrl+E switches, each tab keeping its view.
- **Same-size** isn't built (D9 as amended): a symbol's size is its
  ports', a whole number of cells, so two of a type with the same ports
  are already the same size.

### 13. Routing and automatic layout — done

The orthogonal router (D9) and the layered layout (D10), deterministic,
on every flowsheet in `testdata/`.

Built (2026-12-22), with steps 11, 12 and 14.

- **`lib/route.ts`:** each stream an orthogonal path on the grid's points
  by A*, around every block, leaving its port straight out of its side
  and arriving straight in; a cell costs 1, a bend 6, a cell along
  another stream 8, a crossing 2. Streams are routed one after another in
  the drawing's order, so the same drawing gives the same lines; a
  stream's bends set in the file are cells it passes through in order. A
  stream with no way clear is drawn straight across and marked blocked,
  never left out.
- **`lib/layout.ts`:** elkjs 0.12.2's layered layout (EPL-2.0, loaded only
  when a file lacks places), left to right, its ports fixed where the
  symbols put them, places rounded to cells. Probed over the 24 testdata
  flowsheets, routed (crossings, bends): depth-first cycle breaking 21 and
  95, network simplex placement 11 and 107 (the main line stepping up at
  the reference flowsheet's cooler), linear segments 9 and 165;
  Brandes–Köpf with greedy cycle breaking 13 and 93, chosen. A file that
  places some blocks keeps them; the rest go below.
- **Names:** a unit's where its symbol puts it, else the first free of
  thirteen places about it (below, above, beside its middle, its top and
  its foot, then further out); a stream's above its longest run across,
  else below, else beside a run down, at its middle, else three or seven
  tenths along it. A box (6 px a character by 11 px) is free when it crosses no
  line, block or other name; a stream with none is unnamed on the
  drawing, named on hover.
- **Every flowsheet in `testdata/`** (`tools/sheets.mjs` writes
  `test/fixtures/sheets.json`, the service's answer for the 24): laid out
  the same each time, no blocks touching, every stream routed clear and a
  wire from its maker to its taker, every name off every line, block and
  other name, every unit named; its layout written to the file and read
  back the same, cell for cell.
- **Speed** (a probe, not held): 100 units laid out in 1.9 s the first
  time (elkjs loading), their 121 streams routed in 120 to 190 ms.

### 14. Editing on the diagram — done

The palette, connecting ports, deleting, renaming, the inspector's
values, each through `reflux/edit` (D5), one undo history with the text.

Built (2026-12-22), with steps 11 to 13. Each change below is one
`reflux/edit`, applied to the text as one minimal replacement and undone
with the text's own undo; one the service refuses is said with its why,
the text untouched.

- **Moves** (a drag, a nudge, align, distribute, Lay out): each block's
  cell in `[diagram.unit.NAME]` and a tag's in `[diagram.stream.NAME]`;
  a file with no layout given every block's place in the same edit, so it
  keeps the drawing it was shown as (D6).
- **Flip** (Ctrl+Shift+H and V, the toolbar): each selected unit one way
  more from its own, `flip = "horizontal"`, `"vertical"` or `"both"`, the
  key taken away when it's neither.
- **The palette:** drag a symbol onto a stream, or click it and then the
  stream: the unit takes that stream as its inlet, its outlet goes where
  the stream went, named so nothing clashes (`heater1`, `heater1_out`), a
  mixer's inlet a list, a drum's second outlet a new product; Esc puts it
  back. A ghost follows the pointer and the stream it would take is drawn
  in the accent. Seven types load so (mixer, heater, valve, pump,
  compressor, expander, flash drum); the other twelve need a
  specification of their own to load, so they're drawn in a disabled
  button's colour, their hover and a click saying so, and are added in
  the text for now (deferred.md). Pointer events, not HTML5 drag and
  drop, which Tauri's window takes on Windows.
- **Connecting:** a drag from a port to another joins an outlet to an
  inlet, either way round: the inlet takes the outlet's stream.
- **Deleting** (Delete): units with their tables and their `[diagram]`
  entries; a unit between two removed with the connect that bridges it,
  so the file still loads; a feed with its table.
- **Renaming** (F2, in place): a unit or a feed or product, everywhere
  it's used.
- **The inspector's values:** the selected unit's or feed's own keys as
  fields (`lib/inspected.ts`), a string shown as itself where typing it
  back so gives the same string (`gas`, `230 K`), anything else as the
  file writes it; on Enter one `set`, a quantity or an expression taken
  unquoted. Esc leaves it.
- **One history:** each of these is undone and redone with the text's
  edits, in order, from the toolbar, Ctrl+Z and Ctrl+Y.
- An edit is built on the drawing, so it waits until the drawing is of
  the text as it is (the service has checked it and been asked since);
  the diagram says so meanwhile (`aria-busy`), and a note after 10 s.

**Bundle D's tests, findings and planted mistakes** (steps 11 to 14 together):

- **Tests:** V: `service/edit_test.v` (the diagram's table read, written
  and refused with why, each flip word and `none`; `reflux/flowsheet`
  naming each port where the file does, list ports by index, feeds,
  products, the layout, stale), `parity_test.v`; `tools/python.vsh test`
  (260, `test_build.py`'s flip a word). Vitest 609
  (`symbols.test.ts`, `diagram.test.ts`, `route.test.ts`,
  `inspected.test.ts` new; `area.test.ts`, `keys.test.ts`,
  `settings.test.ts` grown), with three goldens: `symbols.svg` (the
  symbols' sheet), `symbols.txt` (every symbol grown and flipped, as
  data) and `drawings.txt` (each testdata flowsheet laid out, routed and
  named). The router's lines are checked against a plain Dijkstra over
  cell × heading on 150 seeded cases of 1 to 8 streams: 638 lines,
  360 meeting earlier ones, 22 with no way, each the least cost there
  is. Browser tests
  28, the diagram's three new: a flowsheet opened in its diagram, solved
  and coloured by state, light and dark; every kind of edit made on the
  diagram (a drag, a flip by its key, a delete, a rename, the palette by
  drag and by click, the inspector's value), each one undo with the text,
  the file unchanged after; the symbols' sheet. Screens: `diagram`,
  `diagram_dark` and `symbols` new; the others written again for the
  document bar's view buttons, the tree's Diagram row and the inspector's
  fields. svelte-check, lint and Prettier clean.
- **Found:**
  - The palette didn't drag in the application (the owner): Tauri's
    window takes HTML5 drag and drop on Windows for files dropped on it,
    so the palette worked only in a browser. It's pointer events now.
  - Names over lines: butanol's column's name crossed a stream. A unit's
    name now tries thirteen places, and the layout's spacing grew (blocks
    6 cells apart, layers 10).
  - A flowsheet opened in its diagram was fitted while the panes were
    still settling: it's kept fitted until the user pans or zooms.
  - A flip just after an undo was built on the drawing before it (a file
    with no layout, so no place to write with the flip) and refused: an
    edit waits for a drawing of the text as it is.
  - A tree row the diagram doesn't draw (Units) was put back to the
    diagram's selection: the diagram now gives its choice on its own
    change alone, and clears it for such a row.
  - The inspector's fields showed TOML's quotes (`"gas"`): a string is
    shown as itself where typing it back so gives the same string.
- **Planted mistakes:**
  - V 29: 28 caught, 1 whose code went (`reflux/flowsheet`'s check for a
    port with no stream, which the sheet refuses before it). Six, in the
    diagram table's and the flip's edits, were caught only once they ran
    against `test_every_kind_of_edit_on_every_golden_flowsheet` and the
    rename test; the last of them only after "flip takes a unit" and
    "bends takes a stream" joined the rename test's refusals.
  - Stryker on `symbols.ts`, `route.ts`, `diagram.ts`, `layout.ts`,
    `inspected.ts` and the new lines of `keys.ts`, `settings.ts` and
    `area.ts`, three runs:
    - First: 2,286 mutants, 1,588 killed, 124 timed out, 496 survived,
      66 not covered, 12 errors (75%). Then the goldens `symbols.txt` and
      `drawings.txt`; tests of guides, aligning, distributing, touching,
      a partly placed file, inserts, removes, connects, `lineNear`,
      `previewLine`, stream names and the inspector's fields; and code
      that went: every `units ?? []` (`LoadedSheet` and `isLoaded`, a
      sheet of a file that loaded, the only kind drawn or edited), the
      inserter's dead add, the remover's second set, a drawing's
      `?? 'none'`, the inspector's trim (`typedValue` trims).
    - Second: 2,260 mutants, 1,908 killed, 56 timed out, 240 survived,
      28 not covered, 28 errors (88%). The golden tests killed mutants
      under Stryker too (checked by hand); these were changes the 24
      flowsheets never reach. Then `route.test.ts` (above; and the
      grid's bounds where a block reaches past its ends, at negative
      cells with a margin of 1, the fallback's exact corners, ends with
      no block, bends set by hand with legs ending each way); guides with
      ports off their blocks' middles, drags, ties and a wire to a block
      that's gone; a unit's 14 name tries each taken in turn; overlapping
      against touching; bounds; distributing by centres; `fillPlaces`
      exactly, a stale layout among them; symbols to 18 ports a side; the
      palette's groups. Code that went: the router heap's order of
      arrival (no line of the 24 flowsheets moved without it), the grid's
      guard for no bounds (no stream, no grid), the filter of bends inside
      the grid (the grid's bounds take them in), two fallbacks never
      reached, the guides' guard against −0 (a difference of equal whole
      numbers is +0) and a redundant `isFinite`, the preview line's own
      copy of `dedupe`, elkjs's port sides (FIXED_POS takes them from
      each port's place: no block moved), the unused `portOf`, the
      mirror's top and foot, the column's tray counter.
    - Third, on the four diagram modules: 2,074 mutants, 1,947 killed,
      57 timed out, 38 survived, 1 not covered, 31 errors (98%). Then
      boxes with one busy side (many in and one out, one in and many out:
      six); distributing with the blocks in either order in the file; a
      bend set by hand that a leg reaches heading up, the next turning
      right at once; a free end leaving straight; and up to 8 streams a
      random case, so a cell is crossed by three lines. Code that went:
      the router's mark of a line's first cell (its port, on its block's
      edge, which no other line can enter) and `fillPlaces`' guard for
      nothing loose.
    - Explained, 28 (with the second run's `inspected.ts`): elkjs's
      options at their defaults (seven, set so that a later elkjs can't
      change them unseen), the edges' and root's ids (elkjs reads places
      back by node), the empty drawing's guard (it saves loading elkjs),
      `out.children ?? []` and the bounds' `wires: []` (`boundsOf` reads
      blocks and lines alone); the remover's `kind !== 'unit'` (a name is
      one block's, unit or stream) and the names' `taken` starting with a
      string (it overlaps nothing); in the router, its heap starting with
      a stray item (with no cost, it relaxes nothing), sifting up at the
      root (no key is below 0), ties by `<=` (a least-cost line either
      way: the Dijkstra check holds the cost, the goldens the 24
      flowsheets' lines), the grid's three row checks (a row past the
      grid's falls outside its typed arrays, where nothing is written, so
      a state there has no cost), searches counted down (each still its
      own stamp), the estimate with `y + to.y` (it overestimates by no
      more than it does at the target, and the search reopens states, so
      its lines keep the least cost), the walk back at `t > 0` (state 0
      is the margin's corner, never a start) and `dedupe` comparing with
      the next cell (it drops the other of a pair: the same cells); the
      sheet's letters joined by anything (one letter a symbol); and the
      inspector's three quote anchors (what's typed is one TOML value).
      Errors are mutants that didn't build or run, which no test saw.

### 15. End to end and screenshots

The installed application driven end to end (D15); every screen's
screenshots, light and dark; the parity table through the application
(D19); contrast and keyboard checks; the crash test (criterion 9); the
shell lint (criterion 10).

### 16. Packaging and CI

Installers in CI (D16), the service and data root inside; installed on a
clean Windows Sandbox and an Ubuntu container, solving the reference
flowsheet; CI's `ui` job.

### 17. Speed

Criterion 13's numbers against step 0's targets; DWSIM's application
timed beside it; `docs/benchmarks.md`.

### 18. Release, docs and the review

v0.11.0 (D21): its CHANGELOG entry, file format 9 named; `docs/ui.md`
with the tests' screenshots; the README, the roadmap (M14 done; K1–K3,
I6); the exit review.

## What the owner can give

- **The design system's approval** (D8) at the end of bundle A, and his
  eye on the screenshots through C and D.
- **Screenshots of the software you'd like it to stand beside,** HYSYS or
  Aspen Plus if your university has them, so layout questions are decided
  by pointing at one. They stay out of the repository.
- **Your DWSIM files** (Tutorials 1 and 2, CAT 1) to open as reflux files
  and lay out: realistic diagrams for the layout and the screenshots, kept
  out of the repository as before.
- **D1 and D6:** one milestone or two, and the layout's place.

## Risks

| Risk | Effect | Fallback |
|---|---|---|
| Smart App Control refuses cargo's build scripts or the unsigned application | no development build, or none a user can run | found in step 0 before anything is built on it; it's the owner's setting, and signing is his decision |
| The shell plugin delivers stdout in a way that splits messages | lost or broken messages | D4's framing chosen in step 0; Rust's side reads the pipe if the plugin can't |
| The span scanner disagrees with V's TOML parser | an edit lands in the wrong place | criterion 4's test on every file and the fuzz; an edit is reloaded before it's offered (D5) |
| Diagnostics too slow on a keystroke | a laggy editor | step 0's measure; debounced; checks parsed per table, only what changed |
| The long-lived service grows its heap | memory creeping over a session | the heap test over 10,000 requests; restart is cheap (D3) |
| Screenshot tests differ between machines | flaky tests | bundled fonts, fixed window size, one OS for screenshots (Windows) |
| WebKitGTK on Linux renders unlike WebView2 | Linux looks off | screenshots on Windows only, Linux checked for function; noted in `docs/ui.md` |
| Scope: an application grows without end | M14 never ends | D17's list; anything else goes to "Not in M14" |
| Tauri or Monaco breaks between versions | rebuilds and fixes | pinned versions (D18), upgraded deliberately |

## Not in M14

- **vulpi:** later, when its maturity allows and V is upgraded (D2, D21).
- **macOS, code signing, an updater** (D16).
- **HTTP or a web version:** stdio only (D4).
- **Dynamics, CAPE-OPEN, FMI** in the application: M11 and M13 first.
- **Drawing what isn't the model:** free text, shapes and pictures on the
  diagram.
- **Several flowsheets in one window, and editing by several people.**
- **Languages other than English.**
- **The diagram as a PDF or print-ready drawing** beyond SVG export.

## Exit review

To be written at step 18, each criterion against what was built and
measured.
