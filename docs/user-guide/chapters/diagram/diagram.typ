#import "/style.typ": *
#show: chapter.with(
  "diagram",
  "Drawing a flowsheet",
  lede: [Put units down, join them, name them. Everything here is an edit of the file, and Ctrl+Z takes back any of it.],
)

#beside(shot("/chapters/diagram/img/palette.png"), split: (1fr, 42mm))[
  === Putting a unit down

  Drag it from the palette. You can also click it there, then click where it should go.

  - *Onto a stream,* and it goes in on that stream, joined at both sides.
  - *Onto empty ground,* and its connections are open, for you to join.

  Its form opens beside it. Click the unit later to open it again. Each field is written as you leave it, so there is nothing to save on the form itself.

  You don't need to know our names. The palette also finds #raw("cooler"), #raw("turbine") and #raw("throttle").

  === Joining units

  Rest the pointer on a unit to see its connections, a small ring at each.

  - *Drag from an outlet to an inlet* to join them.
  - *Drag from an outlet to nothing,* and that stream leaves the plant as a product.
  - *Or use the form.* Under Connections, choose the stream for each inlet and name each outlet's.

  === Undoing a join

  Right-click the stream and choose #ui[Disconnect]. Delete a unit with #key[Delete], and the streams each side of it are joined where they can be.
]

=== Naming

Click a unit or a stream and press #key[F2]. Everything that mentions it follows: a specification, a study, a plot. Use letters, digits and underscores, as in #raw("sales_gas"), and you never need to quote it in an expression.

=== The right button

#beside(shot("/chapters/diagram/img/menu.png"), split: (1fr, 66mm))[
  Right-click for what you can do there. On a unit: settings, rename, flip, show in the text, remove. On a stream: rename, put a unit in it, its phase envelope, disconnect. On empty ground: add a unit, lay out, fit.
]

=== Tidying up

#table(
  columns: (52mm, 1fr),
  [#ui[Lay out], #keys[Ctrl][Shift][L]], [Draws the whole flowsheet again, in the order the streams run.],
  [Flip, #keys[Ctrl][Shift][H] or #key[V]], [Turns a unit left to right, or top to bottom. Its name stays readable.],
  [Align and distribute], [Select two or more, then use the buttons above the drawing.],
  [Arrow keys], [Move what's selected by a square, or by five with #key[Shift].],
  [Snapping], [Units pull into line as you drag. Hold #key[Alt] to stop it.],
  [#key[Home]], [Fits the whole drawing in the window. The wheel zooms.],
)

=== Leaving it unfinished

A flowsheet with parts missing can be saved and opened again. Only the solve waits. The status bar counts what's left, and a click on it lists each thing, with a way straight to its field.
