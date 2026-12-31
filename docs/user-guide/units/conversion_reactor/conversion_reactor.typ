#import "/style.typ": *
#show: unit-page.with(
  "conversion_reactor",
  lede: [Runs the reactions you name as far as you say. Use it when you know how much reacts, from a plant or a paper, but not the kinetics.],
  also: [#see("equilibrium_reactor"), #see("gibbs_reactor")],
)

#let base = unit-report("conversion_reactor")
#let adiabatic = unit-report("conversion_reactor", run: "adiabatic")

#setting-up("conversion_reactor")[
  + Write the reaction first. Under Reactions in the Simulation tab, press #ui[Conversion] below New reaction. #see("reactions") shows how. #ui[Write a new reaction…] in the form's own list starts one too.
  + Drag #palette("conversion_reactor") onto the stream.
  + Under Reactions, press #ui[Add a reaction…] and choose it. Choose the reactant it #ui[Converts], and type the #ui[Conversion].
  + Under Settings, say how it's heated. Left alone, it stays at its inlet's temperature.
  + Press #key[F5].
]

#settings("conversion_reactor", (
  conversions: (
    [Reactions],
    [Each reaction to run, the reactant it's measured by (#ui[Converts]) and the #ui[Conversion]: the fraction of that reactant that reacts, from 0 to 1. They run in order, and each sees what the ones before it left.],
  ),
  T: [Hold the outlet at this temperature. reflux gives the heat it takes.],
  duty: [Put in this much heat, below zero to cool. reflux finds the temperature.],
  adiabatic: [No heat in or out. The reaction's own heat sets the temperature.],
  pressure_drop: [How much pressure is lost across it.],
))

=== A conversion that depends on temperature

The conversion can be a formula in the outlet's temperature, $T$, typed as its source prints it:

#block(fill: wash, radius: 2pt, inset: (x: 10pt, y: 8pt), width: 100%, raw("0.85 - 0.0018*(T in degC)"))

Say which scale the number is on, as #raw("(T in degC)") or #raw("(T in K)"). reflux refuses a bare #raw("T") in a sum like this one, because 25 °C and 298 K would give different answers.

=== How it works

With $X$ the conversion of the key reactant $k$, and $nu$ the coefficients in the equation, below zero for what's used up:

$ xi = (X n_(k,"in")) / abs(nu_k), quad n_(i,"out") = n_(i,"in") + nu_i xi $

$xi$ is how far the reaction runs. The heat comes from the energy balance on real enthalpies that include each compound's heat of formation, so there's no heat of reaction to type.

=== What you get

The example turns #percent(0.6) of the ethylbenzene into styrene at #celsius(stream(base, "product").T), thinned with ten parts of steam:

#streams(base, ("feed1", "product"), rows: ("T", "P", "flow", "ethylbenzene", "styrene", "hydrogen", "water"))
#sure("60% is converted", close-to(
  stream(base, "product").molar_flow
    * fraction(base, "product", "styrene")
    / (stream(base, "feed1").molar_flow * fraction(base, "feed1", "ethylbenzene")),
  0.6,
  1e-9,
))

Holding it there takes *#megawatts(energy(base, "reactor1"))*. With no heat it would leave at #celsius(stream(adiabatic, "product").T).

#note[*reflux checks your conversion against equilibrium.* Run with no heat, the example comes back with a warning: “#unit(adiabatic, "reactor1").warnings.first()”. Q/K above 1 means the reaction has gone further than it could. Lower the conversion, or change the temperature.]

#in-file("conversion_reactor", starts: ("[reaction.", "[unit."))

#problems("conversion_reactor", (
  above: [A conversion is a fraction. Type 0.6, or #raw("60%").],
  "none": [Press #ui[Add a reaction…] and choose one.],
))
