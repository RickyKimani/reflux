#import "/style.typ": *
#show: unit-page.with(
  "expander",
  lede: [Lets a gas down through a machine that takes work out of it: a turbine. The gas leaves much colder than it would from a valve.],
  also: [#see("valve"), #see("compressor")],
)

#let base = unit-report("expander")
#let ideal = unit-report("expander", run: "ideal")

#setting-up("expander")[
  + Drag #palette("expander") onto the gas or steam. Searching the palette for “turbine” finds it.
  + Choose #ui[Outlet pressure] or #ui[Pressure drop], and type it.
  + Give its #ui[Efficiency]: the isentropic one, about 0.75 to 0.9.
  + Press #key[F5]. Its results call the work #ui[Power produced].
]

#settings("expander", (
  outlet_P: [The pressure after the expander.],
  delta_P: [How much pressure the gas gives up, above zero.],
  efficiency: [The isentropic efficiency, from 0 to 1: the work it gives, over the most it could.],
))

=== How it works

The most work comes from an expansion that leaves the entropy as it was. The efficiency is the share of it the machine gets:

$ s(T_s, P_"out") = s_"in", quad h_"out" = h_"in" + eta (h_s - h_"in"), quad dot(W) = F (h_"out" - h_"in") $

Here $dot(W)$ is below zero, because the work leaves the gas. If some of the gas condenses on the way, the outlet has both phases, and reflux gives each.

=== What you get

The example lets nitrogen down from #bar(stream(base, "gas").P) to #bar(stream(base, "expanded").P). It gives *#kilowatts(-energy(base, "expander1"))*, and leaves at #celsius(stream(base, "expanded").T). A perfect machine would give #kilowatts(-energy(ideal, "expander1")) and leave at #celsius(stream(ideal, "expanded").T).

In a specification or a study its power is #variable(base, "expander1.work"), below zero while it gives work. The shaft can't drive a compressor on the diagram yet. To match the two, use a specification: #raw("expander1.work + compressor1.work = 0 W").

#in-file("expander")

#problems("expander", (
  up: [The outlet pressure is above the inlet's. Use a #see("compressor").],
  missing: [The efficiency is still to give. reflux doesn't guess one.],
))
