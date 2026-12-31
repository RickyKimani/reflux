#import "/style.typ": *
#show: unit-page.with(
  "pump",
  lede: [Raises a liquid's pressure, and tells you the power that takes.],
  also: see("compressor"),
)

#let base = unit-report("pump")
#let pumped = unit(base, "pump1")

#setting-up("pump")[
  + Drag #palette("pump") onto the liquid stream.
  + Choose #ui[Outlet pressure] or #ui[Pressure rise], and type it.
  + Give its #ui[Efficiency]. reflux won't guess one. A large centrifugal pump manages about 0.7 to 0.85, a small one less.
  + Press #key[F5].
]

#settings("pump", (
  outlet_P: [The pressure after the pump.],
  delta_P: [How much the pump adds.],
  efficiency: [How much of the power reaches the liquid as pressure, from 0 to 1. You can type a percentage, #raw("75%").],
))

=== How it works

A liquid hardly shrinks when it's squeezed, so the least work is its volume times the rise in pressure. The real work is that over the efficiency:

$ dot(W) = F (v_"in" (P_"out" - P_"in")) / eta, quad h_"out" = h_"in" + dot(W) / F $

with $v_"in"$ the liquid's volume per mole as it comes in, and $eta$ the efficiency. The work it takes over the least there could be ends up as heat, so the liquid leaves slightly warmer.

=== What you get

The example pumps #fixed(stream(base, "feed1").mass_flow * 3.6, 0) t/h of methanol from #bar(stream(base, "feed1").P) to #bar(stream(base, "pumped").P). It takes *#kilowatts(energy(base, "pump1"), digits: 1)*, and the methanol leaves at #celsius(stream(base, "pumped").T, digits: 1), having come in at #celsius(stream(base, "feed1").T, digits: 1).

In a specification or a study its power is #variable(base, "pump1.work").

#in-file("pump")

#problems("pump", (
  vapour: [The stream is a vapour (β is the fraction that's vapour), or partly one. Cool it before the pump until it's all liquid, or use a #see("compressor").],
  down: [The outlet pressure is below the inlet's. Use a #see("valve") to lower one.],
  percent: [An efficiency is a fraction. Type 0.75, or #raw("75%").],
))
