#import "/style.typ": *
#show: unit-page.with(
  "flash_drum",
  lede: [A vessel where a mixture settles into gas and liquid, and each leaves by its own pipe. The simplest separation there is.],
  also: [#see("decanter"), #see("column")],
)

#let base = unit-report("flash_drum")
#let adiabatic = unit-report("flash_drum", run: "adiabatic")

#setting-up("flash_drum")[
  + Drag #palette("flash_drum") onto the stream to separate.
  + Choose #ui[Temperature] or #ui[Heat added]. If the drum is only a vessel, with nothing heating it, choose Heat added and type 0.
  + Give its #ui[Pressure], or leave it empty to keep the inlet's.
  + Name the vapour's stream and the liquid's, and press #key[F5].
]

#settings("flash_drum", (
  T: [The temperature inside. reflux tells you the heat it takes to hold it there.],
  duty: [The heat put in: 0 for a plain vessel, below zero to cool it. reflux finds the temperature.],
  P: [The pressure inside. It can't be above the lowest inlet's.],
  volume: [How big the vessel is. With it, the drum holds what's in it in a run, and its level and pressure move.],
  shape: [Which way the cylinder stands.],
  height_to_diameter: [How tall it is for its width, or how long if it's lying.],
  pressure: [What its pressure does in a run. Held steady, it lets out whatever vapour that takes.],
  level: [How high the liquid stands, as a share of the vessel's height: 0.5 is half full.],
  vapour_flow: [The vapour's flow, if no valve sets it.],
  liquid_flow: [The liquid's flow, if no valve sets it.],
  "start.T": [The temperature of what's in it.],
  "start.amount": [How much is in it, in moles.],
  "start.P": [Its pressure, and reflux finds how much that is.],
  "start.mole_fractions": ([Mole fractions], [What's in it. They add up to 1.]),
))

Everything from the volume down is for a run through time, and changes nothing when you press Solve. #see("dynamics") shows how to use it.

A drum takes more than one inlet. Press #ui[Add another inlet], and they mix as they enter.

=== How it works

The two phases leave in equilibrium: every component has the same fugacity in both, which is what the model you chose works out. For each component,

$ y_i phi_i^V = x_i phi_i^L, quad n_i = V y_i + L x_i $

with $x_i$ and $y_i$ its fractions in the liquid and the vapour, $phi$ its fugacity coefficients, and $V$ and $L$ the two flows. Before it splits a mixture, reflux tests whether it would split at all. If it wouldn't, everything leaves by one outlet and the other is empty.

=== What you get

#unit-drawing("flash_drum", width: 46%)

#lead[The example lets a mixture of light hydrocarbons down to #bar(stream(base, "gas").P), at #celsius(stream(base, "gas").T):]

#streams(base, ("feed1", "gas", "liquid"), rows: ("T", "P", "vapour", "flow", "methane", "propane", "n-pentane"))

Most of the methane goes with the gas, and most of the pentane stays in the liquid. Holding the drum at #celsius(stream(base, "gas").T) takes #kilowatts(energy(base, "drum1")). With no heat it would settle at #celsius(stream(adiabatic, "gas").T, digits: 1).
#sure(
  "most of the methane is in the gas, most of the pentane in the liquid",
  stream(base, "gas").molar_flow * fraction(base, "gas", "methane") > 0.9 * stream(base, "feed1").molar_flow * 0.4
    and stream(base, "liquid").molar_flow * fraction(base, "liquid", "n-pentane")
      > 0.8 * stream(base, "feed1").molar_flow * 0.3,
)

#in-file("flash_drum")

#problems("flash_drum", (
  too-high: [The drum's pressure is above its inlet's. Leave it empty, or lower it.],
  neither: [It needs one more thing: a temperature, or the heat put in.],
))

#note[If a drum's results warn that its liquid has two phases, two liquids are leaving by one outlet. Use a #see("decanter") to part them.]
