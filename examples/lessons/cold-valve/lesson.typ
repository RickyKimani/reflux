#import "../lesson.typ": *

#let base = json("results/base.json")
#let one = json("results/one.json")
#let twenty = json("results/twenty.json")
#let gas = json("results/gas.json")
/// What leaves the valve: its temperature, °C, and how much of it is gas.
#let out(report) = stream(report, "cold")
#let leaves(report, digits: 1) = celsius(out(report).T, digits: digits)
#let boiled(report, digits: 0) = percent(out(report).vapour_fraction, digits: digits)
#let still(report) = percent(1 - out(report).vapour_fraction, digits: 0)
/// Where propane boils, °C, against the pressure, bar.
#let boiling = json("results/boils.json").points.map(p => (p.inputs.at(0) / 1e5, p.outputs.at(0).value))
#let boils-at(bar) = boiling.find(p => calc.abs(p.at(0) - bar) < 1e-6).at(1)

// The sums by hand, on ChemSep's numbers for propane: Antoine's constants (Pa
// and K), the liquid's mean heat capacity and the heat of vaporisation.
#let (a, b, c, cp, latent, start) = (21.04, 2072.9, 13.18, 2.50, 401, 30)
#let cold = calc.round(b / (a - calc.ln(250000)) + c - 273.15, digits: 1)
#let share = cp * (start - cold) / latent
/// The model's own mean heat capacity of the liquid, kJ/(kg K), from its enthalpies.
#let phase(report, name) = out(report).phases.find(p => p.phase == name)
#let model-cp = (stream(base, "liquid").H - phase(base, "liquid").H) / (303.15 - out(base).T) / 44.0956

// What the words say of reflux's answers, held to them.
#sure(
  "the hand sums take ChemSep's numbers for propane",
  (
    correlation("74-98-6", "antoine_vapor_pressure").coeffs == (a, b, -c)
      and close-to(liquid-cp("74-98-6", cold + 273.15, start + 273.15) / 0.0440956, cp, 0.005)
      and close-to(vaporisation("74-98-6", cold + 273.15, 369.83) / 0.0440956, latent, 0.5)
  ),
)
#sure("it cools by almost 50 °C", {
  let fall = start + 273.15 - out(base).T
  fall > 47 and fall < 50
})
#sure(
  "at 12 bar and 30 °C propane is still a liquid",
  boils-at(12) > 30 and stream(base, "liquid").vapour_fraction == 0,
)
#sure(
  "started at 20 °C it comes out as cold, and less of it boils",
  (
    close-to(out(twenty).T, out(base).T, 1e-6) and out(twenty).vapour_fraction < out(base).vapour_fraction
  ),
)
#sure(
  "at 60 °C it goes in as a gas, and nothing condenses",
  (
    stream(gas, "liquid").vapour_fraction == 1 and out(gas).vapour_fraction == 1
  ),
)
#sure("the model's heat capacity of the liquid is the higher one", model-cp > cp)

#show: lesson.with(
  name: "cold-valve",
  lede: [Let liquid propane through a valve, and see it cool itself by almost 50~°C.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    A fridge pushes a liquid through something narrow, and the liquid comes out cold. Here the narrow part is a valve,
    and the liquid is propane, which some freezers and heat pumps use. It goes in at 30~°C and 12~bar, and comes out
    at 2.5~bar.

    When you've finished, reflux will tell you that it leaves at #leaves(base), with #boiled(base) of it turned to gas.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: liquid goes into valve1, and cold comes out.")),
)

= Build it

#step(
  [Choose propane],
  [
    On the start page, click #ui[New flowsheet]. Type `propane` in the search box and tick #ui[Propane] in the
    list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar].
  ],
  see: [The box beside #ui[Auto-solve] says #ui[Peng–Robinson]. Leave it. It's a good choice for propane, as a liquid
    and as a gas.],
)

#step(
  [Put in the valve],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Valve] onto the drawing. In its form, name the
    outlet `cold`, and type 2.5 for the outlet pressure.
  ],
  see: [One ring is left, for the inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/valve.png",
    alt: "The valve's form: the outlet is named cold, and the outlet pressure is 2.5 bar.",
  )),
)

#step(
  [Add the propane],
  [
    Drag #ui[Feed] onto the ring on the valve's left side, and let go when the ring turns blue. Fill in the form
    as in the picture, choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].
  ],
  see: [`liquid` and `valve1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image("img/liquid.png", alt: "The New feed form for liquid: 30 °C, 12 bar and 100 kg/h of propane.")),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click #ui[cold] on the drawing. To keep your work, press
    #key[Ctrl+S].
  ],
  see: [The propane leaves at #leaves(base). Its vapour fraction is #fixed(out(base).vapour_fraction, 2), so
    #boiled(base) of it is gas and the rest is still liquid.],
  picture: shot(image(
    "img/cold.png",
    alt: "Results for cold: " + leaves(base) + ", with " + boiled(base) + " of it gas.",
  )),
)

= Why it gets cold

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    The lower the pressure, the colder the temperature at which propane boils. At 12~bar it boils at #fixed(boils-at(12), 0)~°C, so at
    30~°C yours is still a liquid. At 2.5~bar it boils at #box(leaves(base, digits: 0)), so 30~°C is much too hot for a liquid.

    Some of it boils at once. Boiling takes heat, and the only place to get it is the propane itself. So the propane
    cools until it reaches its new boiling point.

    In a fridge, the cold liquid that's left then boils in pipes inside the fridge, and takes its heat
    from the food.
  ],
  chart(
    width: 79mm,
    height: 58mm,
    x: (from: 0, to: 14, ticks: (0, 2, 4, 6, 8, 10, 12, 14), label: [Pressure, bar]),
    y: (from: -60, to: 60, ticks: (-60, -40, -20, 0, 20, 40, 60), label: [Temperature, °C]),
    curves: ((points: boiling, paint: liquid),),
    over: at => {
      let (before, after) = (at(12, 30), at(2.5, out(base).T - 273.15))
      spot(before, ink)
      spot(after, ink)
      set text(fill: ink)
      words(before, dx: -14mm, dy: 2.5mm, box(width: 28mm, align(center)[Before the valve]))
      words(after, dx: 2.5mm, dy: 0.5mm)[After the valve]
      set text(fill: grey)
      words(at(3, 40))[All gas]
      words(at(8, -30))[All liquid]
      words(at(7.5, 27), dx: -21mm, dy: -1mm, box(width: 20mm, align(right)[It boils here]))
    },
  ),
)

#pagebreak()

= Check it by hand

First, find the temperature at which propane boils at 2.5~bar. *Antoine's equation* gives it. It isn't a law of nature,
but a formula fitted to measurements:

$ ln P = A - B / (T + C) quad "or, turned around," quad T = B / (A - ln P) - C $

$P$ is the pressure in pascals, and $T$ the boiling temperature in kelvins. $A$, $B$ and $C$ are numbers fitted for each
substance. For propane they're #a, #b and −#c.

Then find how much boils. A valve does no work, and it's too small to take in much heat, so the propane's energy
(its *enthalpy*) is the same before and after. What the liquid loses by cooling is what boiling takes:

$ c_p (T_1 - T_2) = x Delta h_"vap" $

$T_1$ and $T_2$ are the temperatures before and after the valve, and $x$ is the share that boils. $c_p$ is the heat
capacity of liquid propane, taken here as constant at #box[#fixed(cp, 2) kJ/(kg K)]. $Delta h_"vap"$ is its heat of vaporisation:
#box[#latent kJ] to turn a kilogram of it to gas, at the colder temperature.

#comparison(
  (
    [Where it boils, $T_2$],
    $#b slash (#a - ln 250000) + #c - 273.15$,
    [#sym.minus#fixed(calc.abs(cold), 1) °C],
    leaves(base),
  ),
  (
    [Share that boils, $x$],
    $#fixed(cp, 2) times (30 + #fixed(calc.abs(cold), 1)) slash #latent$,
    fixed(100 * share, 1) + "%",
    boiled(base, digits: 1),
  ),
)

The shares differ mostly because the model in reflux gives liquid propane a slightly higher heat capacity, about
#box[#fixed(model-cp, 1) kJ/(kg K)]. Cooling it then gives up more heat, and more of it boils.

= Things to try

Click #ui[valve1] on the drawing to open its form again. After typing a number, press #key[Tab]. If the results are then
marked #ui[stale], press #key[F5]. To change what goes in, click #ui[liquid], type the number, and click #ui[Apply].

+ Lower the outlet pressure to 1~bar. How cold does it get?
+ Go back to 2.5~bar, and cool the propane that goes in to 20~°C. Does it come out any colder?
+ Now make it go in at 60~°C, which is hot enough for it to be a gas. Does the valve still cool it?

== Answers

+ It leaves at #leaves(one). But #boiled(one) of it has boiled, so there's less liquid left to do the cooling, and the
  fridge's compressor would have to raise the pressure further to use the gas again.
+ No. It still leaves at #leaves(twenty), because that's where propane boils at 2.5~bar. But only #boiled(twenty) of it
  boils, so more liquid is left to do the cooling.
+ Only a little. It leaves at #leaves(gas, digits: 0), just #fixed(60 - calc.round(out(gas).T - 273.15), 0)~°C cooler. There's no liquid
  to boil, and it's the boiling that makes a fridge cold.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of propane, Antoine's constants among them, are ChemSep's, and the model is Peng and Robinson's
equation of state.
