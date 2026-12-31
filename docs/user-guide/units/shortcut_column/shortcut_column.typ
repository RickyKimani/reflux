#import "/style.typ": *
#show: unit-page.with(
  "shortcut_column",
  lede: [Designs a distillation column. You say how well two components should part, and it says how many stages and how much reflux that takes.],
  also: see("column"),
)

#let base = unit-report("shortcut_column")
#let more = unit-report("shortcut_column", run: "more")
#let design(r) = unit(r, "shortcut1").shortcut

#setting-up("shortcut_column")[
  + Drag #palette("shortcut_column") onto the feed.
  + Choose the #ui[Light key], the lightest component you want little of at the bottom, and the #ui[Heavy key], the heaviest you want little of at the top.
  + Type how much of each goes to the distillate: 0.98 of the light one and 0.02 of the heavy one, say.
  + Give #ui[Reflux over the least]. 1.2 to 1.5 is usual.
  + Choose the condenser, give the pressure, and press #key[F5].
]

#settings("shortcut_column", (
  light_key: [The lighter of the two components you're parting.],
  "recoveries[0]": ([Of it, to the distillate], [The fraction of the light key that leaves at the top, near 1.]),
  heavy_key: [The heavier of the two.],
  "recoveries[1]": ([Of it, to the distillate], [The fraction of the heavy key that leaves at the top, near 0.]),
  reflux_factor: [How many times the least reflux to use. Always above 1.],
  reflux_ratio: [The reflux ratio itself, instead.],
  condenser: [What the top does.],
  pressure: [The pressure, the same all through.],
))

=== How it works

#lead[It uses three textbook methods, named after the people who found them. *Fenske's* equation gives the fewest stages, those a column with no product would need:]

$ N_"min" = ln[(d_"LK" / b_"LK") (b_"HK" / d_"HK")] / (ln alpha_("LK,HK")) $

with $d$ and $b$ each key's flow at the top and the bottom, and $alpha$ their relative volatility. *Underwood's* gives the least reflux, which would take endless stages:

$ sum_i (alpha_i z_i) / (alpha_i - theta) = 1 - q, quad R_"min" + 1 = 1/D sum_i (alpha_i d_i) / (alpha_i - theta) $

with $z_i$ the feed's composition and $q$ its liquid fraction. *Gilliland's* chart, as Molokanov and others put it in an equation, gives the stages at your reflux from those two limits. Kirkbride's gives the feed's stage. All of them take $alpha$ as the same on every stage, so treat the answer as a first design.

=== What you get

The example wants #percent(0.98) of the benzene at the top, with #percent(0.02) of the toluene:

#table(
  columns: (1fr, auto, auto),
  align: (left, right, right),
  head([], [1.3 times the least reflux], [2 times]),
  ..(
    ([Fewest stages there could be], r => fixed(design(r).N_min, 1)),
    ([Least reflux ratio], r => fixed(design(r).R_min, 2)),
    ([Reflux ratio], r => fixed(design(r).R, 2)),
    ([Stages], r => fixed(design(r).N, 1)),
    ([Feed on stage], r => str(design(r).feed_stage)),
    ([Reboiler heat], r => kilowatts(energy(r, "shortcut1", what: "reboiler"))),
  )
    .map(((what, get)) => (what, get(base), get(more)))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)

More reflux means fewer stages but more heat, every hour the column runs.
#sure(
  "more reflux, fewer stages, more heat",
  design(more).N < design(base).N
    and energy(more, "shortcut1", what: "reboiler") > energy(base, "shortcut1", what: "reboiler"),
)

#note[*To carry the design to a #see("column"):* round the stages up and add one for a total condenser, which this count leaves out. The reboiler is already in it. The feed's stage is numbered as the column numbers it, with the condenser as stage 1.]

#in-file("shortcut_column")

#problems("shortcut_column", (
  factor: [The reflux must be more than the least there can be. Give 1.2 or so.],
  order: [The two keys are the wrong way round. The light key is the one that boils first.],
))
