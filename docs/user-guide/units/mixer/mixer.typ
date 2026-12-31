#import "/style.typ": *
#show: unit-page.with(
  "mixer",
  lede: [Joins two or more streams into one. Nothing is heated and nothing reacts: the streams meet, and leave together.],
  also: see("splitter"),
)

#let base = unit-report("mixer")

#setting-up("mixer")[
  + Drag #palette("mixer") onto one of the streams. It goes in on that stream, which takes #ui[Inlet 1].
  + Under Connections, choose what comes in at #ui[Inlet 2]. You can also drag a feed from the palette onto the open inlet, or drag from another unit's outlet to it.
  + For a third stream, press #ui[Add another inlet]. There is no limit.
  + Name the outlet's stream, and press #key[F5].
]

#settings("mixer", (
  P: [What the outlet's pressure is. It can't be above the lowest inlet's: a mixer has nothing to raise a pressure with.],
))

=== How it works

What comes in goes out, component by component, and so does the energy:

$ n_(i,"out") = sum_j n_(i,j), quad F_"out" h_"out" = sum_j F_j h_j, quad P_"out" = min_j P_j $

with $n_(i,j)$ the flow of component $i$ in inlet $j$, $F$ a molar flow and $h$ an enthalpy per mole. reflux then finds the temperature at which the mixture has that enthalpy and pressure. Mixing can boil some of a liquid or condense some of a gas, and that is worked out too.

=== What you get

The example puts #kmolh(stream(base, "hydrogen"), digits: 0) of hydrogen into #kmolh(stream(base, "gas"), digits: 0) of natural gas:

#streams(base, ("gas", "hydrogen", "blend"), rows: ("T", "P", "flow", "methane", "ethane", "hydrogen"))

The hydrogen comes in at #bar(stream(base, "hydrogen").P) and the blend leaves at #bar(stream(base, "blend").P), the lower of the two.
#sure("the blend is at the gas's pressure", stream(base, "blend").P == stream(base, "gas").P)

#in-file("mixer")

#problems("mixer", (
  too-high: [The pressure you gave is above one of the inlets'. Leave it empty, or put a #see("compressor") or a #see("pump") on the low inlet.],
  open: [One inlet has no stream yet. Join one to it, or take the inlet off with the × beside it on the form.],
))
