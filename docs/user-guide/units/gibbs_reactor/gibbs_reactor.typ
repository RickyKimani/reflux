#import "/style.typ": *
#show: unit-page.with(
  "gibbs_reactor",
  lede: [Finds the mixture that everything would end up as, given time. It needs no reactions at all, only the list of what might be there.],
  also: [#see("equilibrium_reactor"), #see("conversion_reactor")],
)

#let base = unit-report("gibbs_reactor")
#let cooler = unit-report("gibbs_reactor", run: "cooler")

Use it for reformers, burners and gasifiers, where several reactions run at once and all are fast.

#setting-up("gibbs_reactor")[
  + Under Components in the Simulation tab, add everything that could be made, not just what goes in. The reactor can only make what's on that list.
  + Drag #palette("gibbs_reactor") onto the stream.
  + Say how it's heated, and press #key[F5].
]

#settings("gibbs_reactor", (
  T: [Hold the outlet at this temperature. reflux gives the heat it takes.],
  duty: [Put in this much heat, below zero to cool. reflux finds the temperature.],
  adiabatic: [No heat in or out. A flame is one of these.],
  pressure_drop: [How much pressure is lost across it.],
  inert: [Components that go through unchanged, though they could react. Tick those that are too slow to.],
))

=== How it works

It finds the amounts $n_i$ that make the Gibbs energy least, while every element that goes in comes out:

$ min_n sum_i n_i (G_i degree(T) + R T ln (y_i phi_i P) / (1 "bar")), quad sum_i a_(e,i) n_i = b_e $

with $a_(e,i)$ the atoms of element $e$ in component $i$, and $b_e$ the amount of that element in the feed.

=== What you get

#lead[The example reforms methane with three parts of steam at #bar(stream(base, "syngas").P). The two outlets are at #celsius(stream(base, "syngas").T) and #celsius(stream(cooler, "syngas").T):]

#table(
  columns: (1fr, auto, auto, auto),
  align: (left, right, right, right),
  head([], [Feed], [Out at #celsius(stream(base, "syngas").T)], [Out at #celsius(stream(cooler, "syngas").T)]),
  ..("methane", "water", "carbon monoxide", "carbon dioxide", "hydrogen")
    .map(c => (
      upper(c.first()) + c.slice(1),
      percent(fraction(base, "feed1", c), digits: 1),
      percent(fraction(base, "syngas", c), digits: 1),
      percent(fraction(cooler, "syngas", c), digits: 1),
    ))
    .flatten(),
  [Heat added], [], megawatts(energy(base, "reactor1")), megawatts(energy(cooler, "reactor1")),
  table.hline(stroke: 0.4pt + rule),
)

The hotter it runs, the less methane is left.
#sure("the hotter, the less methane", fraction(base, "syngas", "methane") < fraction(cooler, "syngas", "methane"))

#in-file("gibbs_reactor")

#problems("gibbs_reactor", (
  two: [Give one of the three: a temperature, the heat, or adiabatic. The form offers only one at a time; this comes from the text.],
))

#note[*If it makes something you don't expect,* look at the component list. A Gibbs reactor goes all the way to equilibrium, whatever is slow in life. Given methane, nitrogen and hydrogen it will make ammonia, unless you leave ammonia off the list or tick nitrogen under Inert components.]
