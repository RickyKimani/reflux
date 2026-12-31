#import "../lesson.typ": *

/// Its forms a little smaller than the other lessons’, so that it keeps to three pages.
#let step = step.with(split: (1fr, 72mm))

#let base = json("results/base.json")
#let fridge = json("results/fridge.json")
#let perfect = json("results/perfect.json")
#let hot = json("results/hot.json")
#let squeezed = json("results/squeezed.json")
/// A unit's heat or power, kW; a stream's temperature in °C; how much heat is
/// moved for each kilowatt of power, from the numbers a reader sees.
#let kw(report, name) = unit(report, name).energy.at(0).rate / 1000
#let deg(report, name) = stream(report, name).T - 273.15
#let (cold-in, cold-out, squeezed-gas) = ("valve1_out1", "heater1_out1", "compressor1_out1")
#let cop(report) = calc.round(kw(report, "heater1"), digits: 2) / calc.round(kw(report, "compressor1"), digits: 2)

// The chart: enthalpy in kJ/kg, counted from liquid propane boiling at 1 bar.
#let mw = 44.0956
#let edge(name) = json("results/" + name + ".json").points
#let zero = edge("liquid").at(0).outputs.at(0).value
#let line-of(name) = edge(name).map(p => ((p.outputs.at(0).value - zero) / mw, p.inputs.at(0) / 1e5))
#let corner(name) = {
  let s = stream(base, name)
  ((s.H - zero) / mw, s.P / 1e5)
}
#let boils-at(bar) = edge("liquid").find(p => calc.abs(p.inputs.at(0) / 1e5 - bar) < 1e-6).outputs.at(1).value

// The sums by hand: the share boiled and the heat of vaporisation are cold-valve’s.
#let (flow, share, latent) = (100, 0.307, 401)
#let taken = flow * (1 - share) * latent / 3600
#let (q, w) = (calc.round(kw(base, "heater1"), digits: 2), calc.round(kw(base, "compressor1"), digits: 2))
#let coldest = calc.round(deg(base, cold-in), digits: 1)
#let best = (273.15 + coldest) / (30 - coldest)

// What the words say of reflux's answers, held to them.
#sure(
  "back is the same as liquid",
  (
    close-to(stream(base, "back").H, stream(base, "liquid").H, 1e-3) and stream(base, "back").vapour_fraction == 0
  ),
)
#sure(
  "a fridge has less far to raise the propane, and moves more heat for its power",
  (
    deg(fridge, cold-in) > deg(base, cold-in) and cop(fridge) > cop(base)
  ),
)
#sure("a perfect compressor still stays below Carnot's limit", cop(perfect) > cop(base) and cop(perfect) < best)
#sure("the cooler gives out its heat at more than 30 °C", boils-at(12) > 30)
#sure("at 40 °C back is still a gas at 12 bar", boils-at(12) < 40 and stream(hot, "back").vapour_fraction == 1)
#sure(
  "at 15 bar it's a liquid again, and the COP is lower",
  (
    stream(squeezed, "back").vapour_fraction == 0 and cop(squeezed) < cop(base)
  ),
)

#show: lesson.with(
  name: "fridge",
  lede: [Join four units into a fridge, and see how much heat it moves for its power.],
  version: base.reflux,
  minutes: 15,
)

= What you'll build

In "#title-of("cold-valve")", a valve took liquid propane down to #celsius(stream(base, cold-in).T, digits: 1). Here you'll use that cold,
then turn the propane back into the warm liquid it started as.

#shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: liquid goes through valve1, heater1, compressor1 and heater2, and comes out as back.",
))

In a real fridge the propane goes round and round. reflux needs one stream it knows to start from, so you'll build the loop
as a line. If the last stream matches the first, you could join the ends.

The fridge will take #fixed(kw(base, "heater1"), 2)~kW of heat out of the cold space, and its compressor will use only #fixed(kw(base, "compressor1"), 2)~kW.

= Build it

#step(
  [Choose propane],
  [
    On the start page, click #ui[New flowsheet]. Type `propane` in the search box and tick #ui[Propane] in the
    list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar]. Keep #ui[Peng–Robinson] as the model.
  ],
)

#step(
  [Put in the valve],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Valve] onto the left part of the drawing. Type 2.5
    for the outlet pressure, and leave the outlet's name empty.
  ],
  see: [Two rings are left, one on each side. Close the form with its #ui[×].],
  picture: shot(image(
    "img/valve.png",
    alt: "valve1's form: the outlet has no name, and the outlet pressure is 2.5 bar.",
  )),
)

#step(
  [Add the cold space],
  [
    Drag #ui[Heater or cooler] to the right of the valve. For its inlet, choose #ui[valve1’s outlet]. Change
    #ui[Outlet temperature] to #ui[Outlet vapour fraction], and type~1.

    This is the inside of the fridge. The propane takes heat from the food until the last of its liquid has boiled.
  ],
  see: [A line joins the two units. Close the form.],
  picture: shot(image(
    "img/cold.png",
    alt: "heater1's form: the inlet is valve1_out1, from valve1, and the outlet vapour fraction is 1.",
  )),
)

#step(
  [Add the compressor],
  [
    Drag #ui[Compressor] to the right of `heater1`, and choose #ui[heater1’s outlet] for its inlet. Type 12 for the
    outlet pressure and 0.75 for the efficiency.
  ],
  see: [The gas will be back at the pressure it started from. Close the form.],
  picture: shot(image(
    "img/compressor.png",
    alt: "compressor1's form: the inlet is heater1_out1, from heater1, 12 bar and 0.75.",
  )),
)

#step(
  [Add the cooler],
  [
    Drag another #ui[Heater or cooler] to the right of the compressor, and choose #ui[compressor1’s outlet] for its
    inlet. Name its outlet `back`, and type 30 for the outlet temperature.

    This is the warm part at the back of a fridge, which heats the kitchen.
  ],
  see: [Only `valve1`’s inlet still has a ring. Close the form.],
  picture: shot(image(
    "img/cooler.png",
    alt: "heater2's form: the inlet is compressor1_out1, from compressor1, the outlet is back, at 30 °C.",
  )),
)

#step(
  [Add the propane],
  [
    Drag #ui[Feed] onto that last ring, and let go when it turns blue. Fill in the form as in the picture,
    choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].
  ],
  see: [All four units get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image("img/liquid.png", alt: "The New feed form for liquid: 30 °C, 12 bar and 100 kg/h of propane.")),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing, then click an empty part of it. The results at the right list the energy of
    every unit that has some. To keep your work, press #key[Ctrl+S].
  ],
  see: [In the table at the bottom of the window, `back` is the same as `liquid`. The loop closes.],
  picture: shot(image(
    "img/energy.png",
    alt: "Energy of the flowsheet: heater1 "
      + fixed(kw(base, "heater1"), 4)
      + " kW, compressor1 "
      + fixed(kw(base, "compressor1"), 4)
      + " kW, heater2 "
      + fixed(kw(base, "heater2"), 3)
      + " kW.",
  )),
)

#shot(image("img/streams.png", alt: "The stream table: liquid and back are both at 30 °C and 12 bar, all liquid."))

= How it moves heat from cold to warm

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Heat doesn't flow from a cold place to a warm one by itself. The fridge gets round that by changing the pressure.

    At 2.5~bar propane boils at #box(celsius(stream(base, cold-in).T, digits: 0)), so it can take in heat from a freezer. At 12~bar it turns
    back to liquid at #fixed(boils-at(12), 0)~°C, so it can give that heat to a kitchen.

    The chart shows one trip round. *Enthalpy* is the energy the propane carries. Between the two coloured
    lines it's part liquid and part gas.
  ],
  chart(
    width: 79mm,
    height: 45mm,
    x: (from: 0, to: 600, ticks: (0, 100, 200, 300, 400, 500, 600), label: [Enthalpy, kJ/kg]),
    y: (from: 0, to: 14, ticks: (0, 2, 4, 6, 8, 10, 12, 14), label: [Pressure, bar]),
    curves: (
      (points: line-of("liquid"), paint: liquid),
      (points: line-of("vapour"), paint: vapour),
      (points: ("liquid", cold-in, cold-out, squeezed-gas, "back").map(corner), paint: ink),
    ),
    over: at => {
      for name in ("liquid", cold-in, cold-out, squeezed-gas) { spot(at(..corner(name)), ink) }
      set text(fill: ink)
      words(at(corner("liquid").at(0), 7), dx: 1.5mm, dy: -1.5mm)[Valve]
      words(at(316, 2.5), dx: -14mm, dy: 1.5mm, box(width: 28mm, align(center)[Cold space]))
      words(at(474, 4.6), dx: 2.5mm, dy: 0mm)[Compressor]
      words(at(365, 12), dx: -14mm, dy: 1.5mm, box(width: 28mm, align(center)[Cooler]))
      set text(fill: liquid)
      words(at(60, 7), dx: -6mm, dy: -1.5mm)[Liquid]
      set text(fill: vapour)
      words(at(485, 6), dx: -9mm, dy: -1.5mm)[Gas]
    },
  ),
)

= Check it by hand

The cold space boils the liquid that the valve left, and the cooler gives out all the energy that went in:

$ Q_"cold" = dot(m) (1 - x) Delta h_"vap" #h(3em) Q_"warm" = Q_"cold" + W $

$Q_"cold"$ is the heat from the cold space, $Q_"warm"$ the heat to the kitchen, and $W$ the compressor's power. $dot(m)$ is the mass
flow, and $x$ the share that boiled in the valve. By hand, that was #fixed(100 * share, 1)% in the last lesson. $Delta h_"vap"$ is the heat of vaporisation,
#box[#latent kJ/kg].

#comparison(
  (
    [From the cold space, $Q_"cold"$],
    $100 times (1 - #share) times #latent slash 3600$,
    fixed(taken, 2) + " kW",
    fixed(kw(base, "heater1"), 2) + " kW",
  ),
  (
    [To the kitchen, $Q_"warm"$],
    [$#fixed(q, 2) + #fixed(w, 2)$, both from reflux],
    fixed(q + w, 2) + " kW",
    fixed(-kw(base, "heater2"), 2) + " kW",
  ),
)

A fridge's *coefficient of performance*, or COP, is the heat it moves for each kilowatt of power. The second law
of thermodynamics limits it to *Carnot's* value, with both temperatures in kelvins:

$
  "COP" = Q_"cold" / W = #fixed(q, 2) / #fixed(w, 2) = #fixed(cop(base), 1) #h(3em) "COP"_"best" = T_"cold" / (T_"warm" - T_"cold") = #fixed(273.15 + coldest, 1) / (303.2 - #fixed(273.15 + coldest, 1)) = #fixed(best, 1)
$

= Things to try

Click a unit on the drawing to open its form again. After typing a number, press #key[Tab]. If the results are then
marked #ui[stale], press #key[F5].

+ This one is cold enough for a freezer. For a fridge, type 4.5~bar for `valve1`. What is the COP now?
+ Go back to 2.5~bar, and give the compressor an efficiency of 1. Does the fridge reach Carnot's limit?
+ Go back to 0.75. In a hot kitchen, `heater2` may only reach 40~°C. Does the loop still close?

== Answers

+ #fixed(cop(fridge), 1). The propane is now at #celsius(stream(fridge, cold-in).T, digits: 1), so the compressor has less far to raise it. For the
  same heat, a freezer costs more to run than a fridge.
+ No. The COP is #fixed(cop(perfect), 1), still below #fixed(best, 1). The valve wastes some of the work too, and the cooler
  gives out its heat at more than 30~°C.
+ No. At 12~bar propane turns to liquid at #fixed(boils-at(12), 0)~°C, so at 40~°C `back` is still a gas. The compressor would have to
  squeeze it further. At 15~bar it works again, but the COP drops to #fixed(cop(squeezed), 1).

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of propane are ChemSep's, and the model is Peng and Robinson's equation of state.
