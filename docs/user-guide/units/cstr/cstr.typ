#import "/style.typ": *
#show: unit-page.with(
  "cstr",
  lede: [A stirred tank with a steady flow through it. Its contents are mixed so well that everything reacts at the outlet's conditions.],
  also: see("pfr"),
)

#let base = unit-report("cstr")
#let larger = unit-report("cstr", run: "larger")
#let pipe = unit-report("pfr")
/// How much of the ethane has become ethylene.
#let done(r) = (
  stream(r, "product").molar_flow
    * fraction(r, "product", "ethylene")
    / (stream(r, "feed1").molar_flow * fraction(r, "feed1", "ethane"))
)

CSTR stands for continuous stirred-tank reactor. It needs a rate for each reaction. Without one, use a #see("conversion_reactor") or an #see("equilibrium_reactor").

#setting-up("cstr")[
  + Write the reaction and its rate first. Under Reactions in the Simulation tab, press #ui[Kinetic] below New reaction. #see("reactions") shows how.
  + Drag #palette("cstr") onto the stream.
  + Tick the reactions it runs. Only those with a rate can be ticked.
  + Give its #ui[Volume], say how it's heated, and press #key[F5].
]

#settings("cstr", (
  reactions: ([Reactions], [Those that run here, each with a rate law.]),
  volume: [The volume of what's inside, such as #raw("2 m^3").],
  T: [Hold it at this temperature. reflux gives the heat it takes.],
  duty: [Put in this much heat, below zero to cool. reflux finds the temperature.],
  adiabatic: [No heat in or out.],
  pressure_drop: [How much pressure is lost across it.],
  catalyst_loading: [The mass of catalyst in each cubic metre. Needed if a rate is per mass of catalyst.],
  pressure: [What its pressure does in a run. Held steady, it lets out whatever that takes.],
  outlet_flow: [The flow out, if its pressure isn't held and no valve sets it.],
  "start.T": [The temperature of what's in it.],
  "start.P": [Its pressure.],
  "start.mole_fractions": ([Mole fractions], [What's in it. They add up to 1.]),
))

The last two groups are for a run through time, and change nothing when you press Solve. #see("dynamics") shows how to use them.

=== How it works

For each component, what comes in less what goes out is what the reactions use up in the volume $V$, at the outlet's temperature, pressure and composition:

$ n_(i,"in") - n_(i,"out") + V sum_j nu_(i j) r_j (T, P, y_"out") = 0 $

=== What you get

The example cracks ethane to ethylene, thinned with steam, at #fixed(stream(base, "product").T, 0) K. The #see("pfr", body: [PFR]) page's example is the same feed in the same volume of pipe:

#table(
  columns: (1fr, auto, auto),
  align: (left, right, right),
  head([Reactor], [Ethane turned to ethylene], [Heat added]),
  ..(([CSTR, 2 m³, as in the example], base), ([CSTR, 8 m³], larger), ([PFR, 2 m³], pipe))
    .map(((what, r)) => (what, percent(done(r), digits: 1), megawatts(energy(r, "reactor1"), digits: 2)))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)

The tank does less than the pipe because all of it runs at the outlet's composition, where the least ethane is left to react.
#sure("the pipe does more than the same volume of tank", done(pipe) > done(base))

#in-file("cstr", starts: ("[reaction.", "[unit."))

#problems("cstr", (
  volume: [Give its volume.],
  rate: [The reaction has an equation but no rate. Give it a law under Reactions, or use a reactor that needs none.],
))
