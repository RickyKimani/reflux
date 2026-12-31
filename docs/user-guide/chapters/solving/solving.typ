#import "/style.typ": *
#show: chapter.with(
  "solving",
  "Solving",
  lede: [Press F5. reflux works out the order, goes round any loops until they agree, and gives an answer only once it has checked it.],
)
#let base = report("chapters/solving")
#let loop = base.blocks.first()

=== Solve, and Auto-solve

#ui[Solve], or #key[F5], solves the whole flowsheet. #keys[Shift][F5] stops it. With #ui[Auto-solve] on, it solves again just after each change, as long as a solve takes under a second.

The status bar says how it went:

#table(
  columns: (52mm, 1fr),
  [Solved in 206 ms], [Every unit solved, and the plant's material and energy balances close.],
  [2 things to do before it solves], [Something is missing. Click it for the list. Each line takes you to its field.],
  [An error, with a red square], [A unit couldn't do what it was asked. Click it to read why.],
)

=== When it won't solve

Open #ui[Messages], and start with the first line: the rest often follow from it. Each unit's own page in this guide lists what it can refuse and what to do. Then:

+ *Look at what goes in.* The unit that failed may be right about a stream that's wrong. Check its feed's temperature, pressure and phase.
+ *Ask for less.* Give the unit something it can surely do, solve, then move toward what you want.
+ *Check the model.* A property that looks absurd is often the wrong model for those compounds. #see("basis") helps you choose.

=== Recycles

#drawing("/chapters/solving/img/drawing.png", width: 88%)

When a stream goes back to an earlier unit, the plant is a loop, and no unit in it can be solved first. reflux picks a stream to guess, goes round the loop, and compares what comes back with the guess. It guesses again until the two agree. You don't have to mark the stream or add a block for it. Just join the units.

This is an ammonia loop: a quarter of the nitrogen reacts on each pass, the ammonia is condensed out, and the rest goes round again. reflux guessed #ui(loop.tears.first()), and #loop.residuals.len() passes settled it. #ui[Convergence] has one line for each pass, with how far the guess was out. The numbers should shrink. A slow loop goes on shrinking by a little, and a loop that can't settle jumps about.
#sure("wegstein settles it", base.status == "converged" or base.status == "solved")

#shot("/chapters/solving/img/convergence.png", width: 56%)

=== If a loop won't settle

- *Give everything a way out.* The argon in this feed doesn't react and hardly condenses. Without the purge it would build up for ever, and no answer exists. This is the usual cause.
- *Break it.* Join the recycle to nothing for a moment, and solve. If the plant without its recycle fails, the loop was never the trouble.
- *Start it closer.* An #raw("[estimate.recycle]") table in the text gives a first guess for a stream, written just like a feed.
- *Choose another method.* Press #ui[How it's solved…] on the Convergence tab, or open #ui[Solver] in the Simulation tab. It's kept in the file's #raw("[solver]") table:

#table(
  columns: (44mm, 1fr),
  head([In the file], [What it does]),
  raw("method = \"wegstein\""),
  [What it is unless you choose. Good for most loops. If it's slow, it hands over to Newton by itself.],
  raw("method = \"newton\""),
  [Solves the whole loop together. A few steps, each longer than a pass: best for a loop that's slow.],
  raw("method = \"broyden\""), [Like Newton, but it learns how the streams pull on each other as it goes.],
  raw("method = \"direct\""),
  [Takes what comes back as the next guess. Steady, but slow: this loop needs more than its #report("chapters/solving", run: "slow").solver.max_iterations passes.],
  raw("max_iterations = 300"), [How many passes it may make. It's 100 unless you say.],
  raw("tol = 1e-9"), [How closely the guess must agree, as a share of the stream.],
  table.hline(stroke: 0.4pt + rule),
)

#problems("chapters/solving", title: [What it says when something isn't joined], (
  open: [Join that inlet to a stream, or give it a feed.],
  feed: [Drag the feed's line to a unit's inlet, or delete the feed.],
))
