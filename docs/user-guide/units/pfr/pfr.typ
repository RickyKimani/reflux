#import "/style.typ": *
#show: unit-page.with(
  "pfr",
  lede: [A pipe or a packed bed that a gas reacts in as it goes along. reflux follows it from one end to the other.],
  also: see("cstr"),
)

#let base = unit-report("pfr")
#let adiabatic = unit-report("pfr", run: "adiabatic")
#let done(r) = (
  stream(r, "product").molar_flow
    * fraction(r, "product", "ethylene")
    / (stream(r, "feed1").molar_flow * fraction(r, "feed1", "ethane"))
)

PFR stands for plug-flow reactor: the gas moves like a plug, with no mixing along the pipe. It needs a rate for each reaction.

#setting-up("pfr")[
  + Write the reaction and its rate first. Under Reactions in the Simulation tab, press #ui[Kinetic] below New reaction. #see("reactions") shows how.
  + Drag #palette("pfr") onto the stream, and tick the reactions it runs.
  + Give its #ui[Volume]. Its #ui[Length] is needed only for Ergun's pressure drop, or if you want the profile in metres.
  + Say how it's heated. A temperature holds the whole pipe at it.
  + For a packed bed, open #ui[Catalyst] and fill it in.
  + Press #key[F5].
]

#settings("pfr", (
  reactions: ([Reactions], [Those that run here, each with a rate law.]),
  volume: [The volume of the pipe or the bed, such as #raw("2 m^3").],
  length: [How long it is.],
  T: [Hold all of it at this temperature. reflux gives the heat it takes.],
  duty: [Put in this much heat, spread evenly along it. Below zero cools it.],
  adiabatic: [No heat in or out. The temperature changes along the pipe.],
  pressure_drop: [How much pressure is lost, spread evenly along it.],
  "pressure_drop=ergun": [Let reflux work out a packed bed's drop. It needs the length, the void fraction and the particle diameter. In the file it's #raw("pressure_drop = \"ergun\"").],
  "catalyst.loading": [The mass of catalyst in each cubic metre of bed. Needed if a rate is per mass of catalyst.],
  "catalyst.void_fraction": [The share of the bed that's empty space, from 0 to 1. About 0.4 for packed spheres. Only Ergun's equation uses it.],
  "catalyst.particle_diameter": [The size of the catalyst's particles. Only Ergun's equation uses it.],
  integrator: [How reflux steps along the pipe. RODAS4 copes with fast and slow reactions together.],
  rtol: [How closely each step is worked out.],
))

=== How it works

Each component's flow changes along the volume at the rate the reactions make it:

$ (d n_i) / (d V) = sum_j nu_(i j) r_j (T, P, y) $

Unless you hold the temperature, the energy balance moves it along with the flows. Ergun's equation gives a packed bed's pressure drop, with $u$ the gas's speed if the bed were empty, $epsilon$ the void fraction, $d$ the particle diameter, $rho$ the density and $mu$ the viscosity:

$ - (d P) / (d z) = 150 (mu (1 - epsilon)^2 u) / (epsilon^3 d^2) + 1.75 (rho (1 - epsilon) u^2) / (epsilon^3 d) $

=== What you get

The example cracks ethane to ethylene, thinned with steam, in #fixed(2, 0) m³ of pipe. Held at #fixed(stream(base, "product").T, 0) K, #percent(done(base), digits: 1) of the ethane becomes ethylene, and it takes *#megawatts(energy(base, "reactor1"))*. With no heat, the reaction cools the gas to #fixed(stream(adiabatic, "product").T, 0) K and stops at #percent(done(adiabatic), digits: 1).
#sure(
  "without heat it cools and does less",
  stream(adiabatic, "product").T < stream(adiabatic, "feed1").T and done(adiabatic) < done(base),
)

Its results hold the profile: the temperature, pressure and composition at every step along the pipe. #ui[Plot] draws it.

#in-file("pfr", starts: ("[reaction.", "[unit."))

#problems("pfr", (
  volume: [Give its volume.],
  ergun: [Ergun's equation needs the bed's length, void fraction and particle diameter. Give them, or give the drop itself.],
))
