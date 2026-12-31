#import "/style.typ": *
#show: unit-page.with(
  "tank",
  lede: [Holds liquid, open above its surface. When you solve, it only mixes what comes in. In a run through time its level rises and falls.],
  also: [#see("flash_drum"), #see("mixer")],
)

#let base = unit-report("tank")
#let more = unit-report("tank", run: "more")
#let levels = more.vessels.first().level

#setting-up("tank")[
  + Drag #palette("tank") onto the stream.
  + Give its #ui[Volume].
  + Choose #ui[Heat added] and type 0, unless something heats or cools it.
  + Name its outlet's stream, and press #key[F5].

  To run it through time, something must also set the flow out: a #see("valve") with an opening, or an #ui[Outlet flow].
]

#settings("tank", (
  volume: [How big the tank is.],
  shape: [Which way the cylinder stands.],
  height_to_diameter: [How tall it is for its width, or how long if it's lying.],
  level: [How high the liquid stands, as a share of the tank's height: 0.5 is half full.],
  T: [Hold it at this temperature. reflux gives the heat it takes.],
  duty: [The heat put in: 0 for a plain tank, below zero to cool it.],
  P: [The pressure above the liquid. It stays the same whatever the level does.],
  outlet_flow: [The flow out, if no valve sets it.],
  "start.T": [The temperature of what's in it.],
  "start.amount": [How much is in it, in moles.],
  "start.P": [Its pressure, and the tank is full.],
  "start.mole_fractions": ([Mole fractions], [What's in it. They add up to 1.]),
))

=== How it works

When you solve, what goes in comes out, as in a #see("mixer"). In a run, what doesn't leave stays. For each component,

$ (dif N_i) / (dif t) = sum_j n_(i,j) - n_(i,"out") $

with $N_i$ the moles of it in the tank and $n_(i,j)$ its flow in inlet $j$. The energy is kept count of in the same way, and the level follows from the liquid's volume and the tank's shape.

=== What you get

#unit-drawing("tank", width: 60%)

Solved, the example is steady: #kmolh(stream(base, "feed1"), digits: 0) of water goes in, and the same comes out. Its run turns the feed up to 1200 kmol/h after five minutes. The valve stays as it was, so the tank fills, from half full to #percent(levels.last()) an hour after the start. It would go on until it overflowed, and the run would stop there and say so. A controller on the valve would hold it: #see("dynamics") adds one.
#sure("it fills", levels.last() > levels.first() + 0.1 and close-to(levels.first(), 0.5, 1e-6))

#in-file("tank", starts: ("[unit.tank", "[dynamic."))

#problems("tank", (
  volume: [Give its volume.],
  neither: [It needs a temperature, or the heat put in. Type 0 for none.],
))
