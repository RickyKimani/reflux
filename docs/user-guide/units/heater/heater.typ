#import "/style.typ": *
#show: unit-page.with(
  "heater",
  lede: [Warms, cools, boils or condenses one stream. You say how it should leave, and reflux works out the heat that takes, or the other way round.],
  also: see("heat_exchanger"),
)

#let base = unit-report("heater")
#let duty = unit-report("heater", run: "duty")
#let boiling = unit-report("heater", run: "boiling")
#let cooling = unit-report("heater", run: "cooling")

Use it where the heat comes from steam, a flame or cooling water that you don't want to draw. Where one of your streams heats another, use a #see("heat_exchanger") instead: it checks that the hot side stays hotter.

#setting-up("heater")[
  + Drag #palette("heater") onto the stream you want to heat or cool. It goes in on that stream, and its form opens.
  + Choose what you know in the first row under Settings, such as #ui[Outlet temperature], and type its number.
  + Give a #ui[Pressure drop] if there is one. Left empty, the pressure stays as it was.
  + Press #key[F5]. The heat is in the pane on the right.

  A cooler is the same unit. Give it a lower outlet temperature, or a heat below zero.
]

#settings("heater", (
  outlet_T: [The temperature it leaves at.],
  delta_T: [How much hotter it leaves than it came. Below zero to cool.],
  duty: [The heat put in, such as #raw("500 kW"). Below zero takes heat out.],
  outlet_vapour_fraction: [How much of it leaves as vapour: 0 is a liquid about to boil, 1 a vapour about to condense, 0.5 half and half. reflux finds the temperature.],
  pressure_drop: [How much lower the outlet's pressure is than the inlet's.],
))

#note[For a pure compound at its boiling point, temperature isn't enough: water at 100 °C and 1 atm may be liquid, steam or both. Give the vapour fraction or the heat.]

=== How it works

The outlet's pressure is the inlet's less the drop. What you give then fixes the outlet's state, and the heat is the difference in enthalpy between the two:

$ dot(Q) = F (h_"out" - h_"in") $

with $F$ the molar flow and $h$ the enthalpy per mole. If you give the heat, the same equation gives $h_"out"$, and reflux finds the temperature that has it, boiling part of the stream if that is where it ends up.

=== What you get

#unit-drawing("heater")

The example warms #kmolh(stream(base, "feed1"), digits: 0) of toluene from #celsius(stream(base, "feed1").T) to #celsius(stream(base, "warm").T) at #bar(stream(base, "warm").P), which takes *#kilowatts(energy(base, "heater1"))*. The same stream told three other things:

#table(
  columns: (1fr, auto, auto, auto),
  align: (left, right, right, right),
  head([Given], [Leaves at], [Vapour], [Heat added]),
  ..(
    ([Outlet temperature, 100 °C], base),
    ([Heat added, 500 kW], duty),
    ([Outlet vapour fraction, 0.5], boiling),
    ([Heat added, −50 kW], cooling),
  )
    .map(((given, r)) => (
      given,
      celsius(stream(r, "warm").T, digits: 1),
      percent(stream(r, "warm").vapour_fraction),
      kilowatts(energy(r, "heater1")),
    ))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)
#sure("500 kW doesn't boil it", stream(duty, "warm").vapour_fraction == 0)

In a specification or a study its heat is #variable(base, "heater1.duty"), above zero when heat goes in.

#in-file("heater")

#problems("heater", (
  drop: [The drop is more than the pressure it comes in at. Check the drop's unit, or raise the pressure before it.],
))
