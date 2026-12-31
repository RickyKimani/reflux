#import "/style.typ": *
#show: unit-page.with(
  "compressor",
  lede: [Raises a gas's pressure. It takes far more power than pumping a liquid, and the gas leaves hot.],
  also: [#see("expander"), #see("pump")],
)

#let base = unit-report("compressor")
#let ideal = unit-report("compressor", run: "ideal")

#setting-up("compressor")[
  + Drag #palette("compressor") onto the gas stream.
  + Choose #ui[Outlet pressure] or #ui[Pressure rise], and type it.
  + Give its #ui[Efficiency]: the isentropic one, about 0.7 to 0.85 for a centrifugal machine.
  + Press #key[F5], and look at the outlet's temperature. Much above 150 °C, use two compressors with a #see("heater") between them to cool the gas.
]

#settings("compressor", (
  outlet_P: [The pressure after the compressor.],
  delta_P: [How much the compressor adds.],
  efficiency: [The isentropic efficiency, from 0 to 1: the least work there could be, over the work it takes.],
))

=== How it works

The least work is that of a compression that leaves the gas's entropy as it was. reflux finds the enthalpy $h_s$ the gas would have at the outlet pressure and its first entropy, then allows for the efficiency:

$ s(T_s, P_"out") = s_"in", quad h_"out" = h_"in" + (h_s - h_"in") / eta, quad dot(W) = F (h_"out" - h_"in") $

The outlet's temperature is the one that has $h_"out"$. The gas is a real one, by the model you chose: no ratio of heat capacities is asked for or assumed.

=== What you get

The example compresses a natural gas from #bar(stream(base, "gas").P) to #bar(stream(base, "compressed").P):

#table(
  columns: (1fr, auto, auto),
  align: (left, right, right),
  head([Efficiency], [Power], [Leaves at]),
  ..(([0.75, as in the example], base), ([1, the least there could be], ideal))
    .map(((what, r)) => (what, kilowatts(energy(r, "compressor1")), celsius(stream(r, "compressed").T, digits: 1)))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)

In a specification or a study its power is #variable(base, "compressor1.work").

#in-file("compressor")

#problems("compressor", (
  down: [The outlet pressure is below the inlet's. Use an #see("expander") or a #see("valve").],
  missing: [The efficiency is still to give. Until it is, the form marks it with a hollow ring.],
))

#note[A compressor takes whatever comes in, liquid too. If the inlet's vapour fraction is below 1, put a #see("flash_drum") before it: a real machine would be damaged.]
