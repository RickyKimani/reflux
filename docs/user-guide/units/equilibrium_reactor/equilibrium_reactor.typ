#import "/style.typ": *
#show: unit-page.with(
  "equilibrium_reactor",
  lede: [Runs the reactions you choose to equilibrium, and no others. Use it for a fast reaction on a good catalyst, such as the water–\u{2060}gas shift.],
  also: [#see("gibbs_reactor"), #see("conversion_reactor")],
)

#let base = unit-report("equilibrium_reactor")
#let cooler = unit-report("equilibrium_reactor", run: "cooler")
#let hotter = unit-report("equilibrium_reactor", run: "hotter")
#let adiabatic = unit-report("equilibrium_reactor", run: "adiabatic")

#setting-up("equilibrium_reactor")[
  + Write the reaction first. Under Reactions in the Simulation tab, press #ui[Equilibrium] below New reaction. Its equation is all it needs. #see("reactions") shows how.
  + Drag #palette("equilibrium_reactor") onto the stream.
  + Tick the reactions it runs.
  + Say how it's heated, and press #key[F5].
]

#settings("equilibrium_reactor", (
  reactions: ([Reactions], [Tick those that reach equilibrium here. The rest of the file's don't run.]),
  T: [Hold the outlet at this temperature. reflux gives the heat it takes.],
  duty: [Put in this much heat, below zero to cool. reflux finds the temperature.],
  adiabatic: [No heat in or out. The reactions' own heat sets the temperature.],
  pressure_drop: [How much pressure is lost across it.],
))

=== How it works

Each reaction stops where its quotient of fugacities $Q$ equals its equilibrium constant $K$:

$ K = exp(-(Delta G degree(T)) / (R T)) = product_i (f_i / (1 "bar"))^(nu_i), quad f_i = y_i phi_i P $

$Delta G degree$ comes from the component data, so there is no constant to look up. $nu_i$ are the coefficients in the equation, and $phi_i$ the fugacity coefficients from your model: at 150 bar they matter.

=== What you get

#lead[The example makes ammonia at #bar(stream(base, "product").P). The cooler it is, the more it could make, but the slower the catalyst gets there:]

#table(
  columns: (1fr, auto, auto),
  align: (left, right, right),
  head([Outlet], [Ammonia in the product], [Heat added]),
  ..(
    ([400 °C], cooler),
    ([450 °C, as in the example], base),
    ([500 °C], hotter),
    ([Adiabatic, which ends at #celsius(stream(adiabatic, "product").T)], adiabatic),
  )
    .map(((what, r)) => (
      what,
      percent(fraction(r, "product", "ammonia"), digits: 1),
      if unit(r, "reactor1").energy.len() == 0 [none] else { megawatts(energy(r, "reactor1"), digits: 2) },
    ))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)
#sure(
  "cooler makes more",
  fraction(cooler, "product", "ammonia") > fraction(base, "product", "ammonia")
    and fraction(base, "product", "ammonia") > fraction(hotter, "product", "ammonia"),
)

#in-file("equilibrium_reactor", starts: ("[reaction.", "[unit."))

#problems("equilibrium_reactor", (
  unbalanced: [The equation doesn't balance. reflux gives one that does.],
  unknown: [The unit names a reaction the file doesn't have. Tick one that it does, or write it.],
))

#note[The reactor works in one phase, by an equation of state. If its outlet would condense, it refuses and says so. Raise its temperature, and condense the product in the next unit.]
