#import "/style.typ": *
#show: chapter.with(
  "window",
  "The window",
  lede: [Everything is in one window: what the plant is made of, its drawing, its text and its results.],
)

#numbered(
  "/chapters/window/img/window.png",
  (0.62, 0.026),
  (0.105, 0.55),
  (0.5, 0.062),
  (0.285, 0.18),
  (0.87, 0.48),
  (0.62, 0.8),
  (0.55, 0.95),
)

#table(
  columns: (auto, 34mm, 1fr),
  ..(
    (
      [Menus and toolbar],
      [Open, save, undo, #ui[Solve] and #ui[Auto-solve]. The box beside them shows the model and components, and opens the Simulation tab.],
    ),
    (
      [The tree],
      [Everything in the file: feeds, units, streams, specifications, controllers, studies, runs and plots. The mark beside each says how it is.],
    ),
    (
      [The documents],
      [The #ui[Simulation] tab, the flowsheet, and any studies and plots you open. #keys[Ctrl][E] switches a flowsheet between its diagram and its text.],
    ),
    ([The palette], [The units to drag onto the drawing. Type in #ui[Find a unit] to narrow it.]),
    ([The results pane], [The results of whatever is selected, and every heat and power in the flowsheet.]),
    ([The tables], [#ui[Streams], #ui[Messages], #ui[Convergence] and #ui[Plots]. #keys[Ctrl][J] hides them.]),
    (
      [The status bar],
      [How the last solve went. If something is still missing, it counts what's left, and a click lists it.],
    ),
  )
    .enumerate()
    .map(((i, (what, words))) => (text(fill: liquid, weight: 600, str(i + 1)), ui(what), words))
    .flatten(),
)

There is one selection. Click a unit on the drawing, in the tree, in the text or in a message, and the others follow.

=== The marks

#table(
  columns: (auto, 1fr),
  [A green dot], [Solved.],
  [A hollow ring], [Not solved yet, or not finished.],
  [A triangle], [Solved, with a warning worth reading.],
  [A square], [An error in the file, or a unit that failed.],
)

Rest the pointer on a mark to see why. #key[F8] goes to the next problem.

=== Finding things

#keys[Ctrl][P] finds anything by name: a unit, a stream, a compound, a plot, a recent file. #keys[Ctrl][Shift][P] lists every command with its key. #see("keys") has them all.

=== Making it suit you

- *Bigger or smaller.* #keys[Ctrl][+] and #keys[Ctrl][−] resize the whole window's contents, and #keys[Ctrl][0] puts them back.
- *Light or dark.* #ui[File › Settings] has seven themes. One follows your system.
- *Side by side.* #keys[Ctrl][\\] splits the documents in two. #ui[View › Move to new window] puts one on a second screen.
