#import "/style.typ": *
#show: unit-page.with(
  "column",
  lede: [Distils a mixture over many stages, one above another. Also absorbs and strips: leave out the condenser, the reboiler or both.],
  also: see("shortcut_column"),
)

#let base = unit-report("column")
#let pure = unit-report("column", run: "pure")
#let col(r) = unit(r, "column1").column

If you don't yet know how many stages you need, start with a #see("shortcut_column"). It suggests the stages, the feed's stage and the reflux, and you type them here.

#setting-up("column", width: 72mm)[
  + Drag #palette("column") onto the feed.
  + Type how many #ui[Stages] it has, and the feed's stage. Count from the top. A condenser is stage 1, and a reboiler is the last.
  + Choose its #ui[Condenser] and #ui[Reboiler].
  + Give its #ui[Top pressure]. Pressure drops down the column are folded away below.
  + Fill in the #ui[Specifications]. The heading counts them: “2 of 2” means it has all it needs.
  + Press #key[F5]. #ui[Plot] on its results draws the temperature, flows and composition by stage.
]

=== How many specifications

#table(
  columns: (1fr, auto),
  align: (left, right),
  head([The column has], [Each adds]),
  [A condenser, total or partial], [1],
  [A condenser that gives both a liquid and a vapour product], [2],
  [A reboiler], [1],
  [A side draw whose flow you leave to a specification], [1],
  table.hline(stroke: 0.4pt + rule),
)

An ordinary column, with a condenser and a reboiler, takes two. An absorber, with neither, takes none.

=== What to specify

#table(
  columns: (44mm, 1fr),
  head([On the form], [What it holds]),
  [#ui[Reflux ratio]], [The liquid sent back down over the product taken off the top.],
  [#ui[Boil-up ratio]], [The vapour the reboiler sends up over the bottoms product.],
  [A product's #ui[flow]], [How much leaves by it.],
  [A component's #ui[fraction]], [How pure a product is, such as 0.99 benzene in the distillate.],
  [A component's #ui[recovery]], [How much of what came in leaves by that product.],
  [#ui[Condenser duty], #ui[Reboiler duty]], [The heat at either end.],
  [#ui[Temperature of stage]], [One stage's temperature.],
  [#ui[An equation]], [Anything else, in the column's own names: #raw("stage5.T = 350 K").],
  table.hline(stroke: 0.4pt + rule),
)

#note[*Start with the reflux ratio and a product's flow.* They almost always solve. Once they do, change one for a purity. Two purities at once can ask for more than the stages can do.]

#settings("column", (
  stages: [How many equilibrium stages there are, with the condenser and the reboiler counted. For a real column, multiply its trays by their efficiency first.],
  condenser: (
    [Condenser],
    [#ui[Total] turns all the vapour to liquid. #ui[Partial, vapour product] takes the product off as a vapour. #ui[Partial, both products] gives a liquid and a vapour. #ui[None] leaves it out.],
  ),
  reboiler: ([Reboiler], [#ui[Partial], or #ui[None] to leave it out.]),
  pressure: [The pressure at the top stage.],
  specs: ([Specifications], [As many as the heading says. See above.]),
  pressure_drop: [How much higher the pressure is on each stage than on the one above.],
  bottom_pressure: [The pressure at the bottom. The stages between are spread evenly.],
  condenser_pressure: [If the condenser runs below the top stage's pressure.],
  reflux_T: [For a total condenser that cools the liquid below its boiling point: the temperature it's cooled to.],
  subcooling: [The same, as how far below its boiling point.],
  draws: (
    [Side draws],
    [A product taken from the middle: its stage, its phase, and its flow, a share of what's on the stage, or left to a specification. #ui[Add a side draw] adds one.],
  ),
  heaters: ([Side heaters], [Heat put into a stage, or taken out if it's below zero. #ui[Add a side heater] adds one.]),
  "estimates.T_top": [A first guess, only if the column won't solve.],
  "estimates.T_bottom": [A first guess, only if the column won't solve.],
  "estimates.distillate": [A first guess, only if the column won't solve.],
  "estimates.bottoms": [A first guess, only if the column won't solve.],
  "estimates.reflux_ratio": [A first guess, only if the column won't solve.],
  method: [How it's solved. Automatic tries both.],
))

=== How it works

Every stage's vapour and liquid leave in equilibrium, and every stage's material and heat balance. For component $i$ on stage $j$, with $L$ and $V$ the liquid and vapour flows, $f$ what's fed there and $l$, $v$ each component's own flow:

$ l_(i,j-1) + v_(i,j+1) + f_(i,j) = l_(i,j) + v_(i,j), quad y_(i,j) = K_(i,j) x_(i,j) $
$ L_(j-1) h^L_(j-1) + V_(j+1) h^V_(j+1) + F_j h^F_j + dot(Q)_j = L_j h^L_j + V_j h^V_j $

A side draw's flows leave its stage too. All the stages are solved together, by the inside-out method and then by Naphtali and Sandholm's. Every stage is checked again before you see an answer.

=== What you get

#unit-drawing("column", width: 50%)

The example parts benzene and toluene over #col(base).stages.len() stages, at a reflux ratio of 2:

#streams(base, ("feed1", "benzene_product", "toluene_product"), rows: ("T", "P", "flow", "benzene", "toluene"), heads: (
  benzene_product: [Distillate],
  toluene_product: [Bottoms],
  feed1: [Feed],
))

The condenser takes out *#kilowatts(-energy(base, "column1", what: "condenser"))* and the reboiler puts in *#kilowatts(energy(base, "column1", what: "reboiler"))*. The same column asked for 99% pure products instead finds the reflux that gives them, and needs #kilowatts(energy(pure, "column1", what: "reboiler")).
#sure(
  "99% pure takes less heat, being less pure",
  energy(pure, "column1", what: "reboiler") < energy(base, "column1", what: "reboiler"),
)

#in-file("column")

#problems("column", (
  few: [A specification is still to give.],
  many: [One specification too many. Take one out with its ×.],
  stage: [The feed's stage isn't in the column.],
))

If it says *no step along Newton's direction lowers the residual*, or that a stage's balances won't close, the column as asked probably can't be built. Check these in turn:

+ Is a product's flow possible? The example's distillate can't be more than its feed.
+ Go back to a reflux ratio and a flow, and solve. Then move towards what you want, a little at a time.
+ Is the reflux enough? A #see("shortcut_column") gives the least there can be.
+ Does the mixture have an azeotrope? No number of stages gets past one.
