#import "/style.typ": *
#show: unit-page.with(
  "valve",
  lede: [Lets a stream down to a lower pressure. No heat goes in and no work comes out, but the temperature usually changes.],
  also: see("expander"),
)

#let base = unit-report("valve")

#setting-up("valve")[
  + Drag #palette("valve") onto the stream.
  + Choose #ui[Outlet pressure] or #ui[Pressure drop], and type it.
  + Press #key[F5].

  Drops along a pipe or through a filter can be a valve too.
]

#settings("valve", (
  outlet_P: [The pressure after the valve.],
  delta_P: [How much pressure is lost across it, above zero.],
  opening: [How far open it is: 0 is shut, 1 is wide open. Give this, and the valve sets its own flow in a run.],
  Kv: [Its size: the water it passes in an hour, wide open, for a drop of 1 bar.],
  characteristic: [How its flow follows its opening.],
  xT: [Its maker's figure for when a gas chokes.],
  FL: [Its maker's figure for when a liquid chokes.],
))

The settings for a run change nothing when you press Solve. #see("dynamics") shows what they're for.

=== How it works

The enthalpy is the same after as before, and reflux finds the temperature that gives it at the lower pressure:

$ h(T_"out", P_"out") = h(T_"in", P_"in") $

This is the Joule–Thomson effect. Most gases cool, and a liquid near its boiling point partly boils, which cools it much more: that's how a fridge gets cold. Hydrogen and helium warm slightly at room temperature.

=== What you get

The example lets a natural gas down from #bar(stream(base, "gas").P) to #bar(stream(base, "let_down").P). It goes in at #celsius(stream(base, "gas").T) and comes out at *#celsius(stream(base, "let_down").T, digits: 1)*, though nothing cooled it:

#streams(base, ("gas", "let_down"), rows: ("T", "P", "vapour", "flow"))
#sure("the gas stays a gas", stream(base, "let_down").vapour_fraction == 1)

To get work out of the same drop, use an #see("expander"). The gas then leaves colder still.

#in-file("valve")

#problems("valve", (
  up: [A valve can't raise a pressure. Check which stream it's on, or use a #see("pump") for a liquid or a #see("compressor") for a gas.],
))
