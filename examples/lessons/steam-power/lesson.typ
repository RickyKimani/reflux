#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, vent, hotter, perfect) = ("base", "vent", "hotter", "perfect").map(of)
/// A unit's heat or power, kW, and the share of the heat that becomes power.
#let kw(report, name) = calc.abs(unit(report, name).energy.at(0).rate) / 1000
#let efficiency(report) = (kw(report, "expander1") - kw(report, "pump1")) / kw(report, "heater1")
#let exhaust = "expander1_out1"
#let droplets(report) = 1 - stream(report, exhaust).vapour_fraction
#let filled(name) = stream(base, name).volume_flow * 3600

// The chart: entropy in kJ/(kg K), counted from liquid water at 0.01 °C.
#let mw = 18.015268
#let states = of("chart").streams
#let zero = states.find(s => s.name == "l0").S
#let place-of(s) = ((s.S - zero) / mw, s.T - 273.15)
#let run(letter, count) = range(count).map(i => place-of(states.find(s => s.name == letter + str(i))))
#let corner(name) = place-of(stream(base, name))
#let boiler = run("b", 14)
#let dome = run("l", 22) + run("g", 22).rev()

// The sums by hand, from the steam table's numbers as a reader writes them down.
#let table-of(name, digits) = {
  let v = of(name).per_kg
  (calc.round(v.h / 1000, digits: digits), calc.round(v.s / 1000, digits: 3))
}
#let ((h-in, s-in), (h-liquid, s-liquid), (h-gas, s-gas)) = (
  table-of("hot", 0),
  table-of("liquid", 1),
  table-of("vapour", 1),
)
#let dry = calc.round((s-in - s-liquid) / (s-gas - s-liquid), digits: 3)
#let h-out = calc.round(h-liquid + dry * (h-gas - h-liquid), digits: 0)
#let power = 0.85 * (h-in - h-out) * 10000 / 3600
#let whole(x) = calc.round(x, digits: 0)
#let given-up = whole(kw(base, "heater1")) + whole(kw(base, "pump1")) - whole(power)
#let (cold, hot) = (stream(base, exhaust).T, 773.15)

// What the words say of reflux's answers, held to them.
#let boils = states.find(s => s.name == "b7") // at 60 bar, the last of the water gone
#sure("back is the same as condensate", close-to(stream(base, "back").H, stream(base, "condensate").H, 1e-3))
#sure("two thirds of the heat leaves in the condenser", close-to(
  kw(base, "heater2") / kw(base, "heater1"),
  2 / 3,
  0.015,
))
#sure("letting the steam out into the air loses a quarter of the power", (
  close-to(1 - kw(vent, "expander1") / kw(base, "expander1"), 0.25, 0.025)
))
#sure(
  "hotter steam makes the loop more efficient, and the used steam drier",
  (
    efficiency(hotter) > efficiency(base) and droplets(hotter) < droplets(base)
  ),
)
#sure("a perfect turbine stays below Carnot's limit", efficiency(perfect) < 1 - cold / hot)
#sure("most of the heat goes in by the time the water has boiled", {
  let (start, end) = (stream(base, "pump1_out1").H, stream(base, "heater1_out1").H)
  (boils.H - start) / (end - start) > 0.5
})

#show: lesson.with(
  name: "steam-power",
  lede: [Boil water, let the steam push through a turbine, and see how much of the heat becomes power.],
  version: base.reflux,
  before: [after the whole fridge],
  minutes: 15,
)

= What you'll build

Many power stations work this way. A pump pushes water to a high pressure, a boiler turns it to hot steam, and the steam pushes
its way through a turbine, which drives a generator. A condenser turns the used steam back to water, and it goes round again.

#shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: condensate goes through pump1, heater1, expander1 and heater2, and comes out as back.",
))

As with the fridge, you'll build the loop as a line. It takes in #fixed(kw(base, "heater1"), 0)~kW of heat and gives
#fixed(kw(base, "expander1"), 0)~kW of power.

= Build it

#step(
  [Choose water],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Water]. For °C and bar, click #ui[Units of measure] at the left, then
    #ui[SI, °C, bar]. Then click #ui[Models], and #ui[Water] at the end of the row.
  ],
)

#step(
  [Put in the pump],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Pump] onto the left part of the drawing. Type 60 for the outlet
    pressure and 0.75 for the efficiency. Leave the outlet's name empty.
  ],
  see: [Two rings are left, one on each side. Close the form with its #ui[×].],
)

#step(
  [Add the boiler],
  [
    Drag #ui[Heater or cooler] to the right of the pump. For its inlet, choose #ui[pump1’s outlet]. Type 500 for the outlet temperature.
  ],
  see: [A line joins the two units. Close the form.],
)

#step(
  [Add the turbine],
  [
    Drag #ui[Expander, turbine] to the right of `heater1`, and choose #ui[heater1’s outlet]. Type 0.1 for the outlet pressure and
    0.85 for the efficiency.

    0.1~bar is a tenth of the air's pressure. The lower it is, the further the steam can expand.
  ],
  see: [`heater1` and `expander1` are joined. Close the form.],
  picture: shot(image(
    "img/turbine.png",
    alt: "expander1's form: the inlet is heater1_out1, from heater1, 0.1 bar and 0.85.",
  )),
  split: (1fr, 64mm),
)

#step(
  [Add the condenser],
  [
    Drag another #ui[Heater or cooler] to the right of the turbine, and choose #ui[expander1’s outlet]. Name its outlet `back`, and type
    45 for the outlet temperature.

    A river often does this cooling. The steam shrinks as it turns to water, and that's what keeps the pressure low.
  ],
  see: [Only `pump1`’s inlet still has a ring. Close the form.],
)

#step(
  [Add the water],
  [
    Drag #ui[Feed] onto that last ring, and let go when it turns blue. Fill in the form as in the picture, choosing #ui[kg/h] beside the
    flow. Then click #ui[Add feed].
  ],
  see: [All four units get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/condensate.png",
    alt: "The New feed form for condensate: 45 °C, 0.1 bar and 10000 kg/h of water.",
  )),
  split: (1fr, 72mm),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing, then click an empty part of it. The results list every unit's energy: what goes in is above
    zero, and what comes out is below. To keep your work, press #key[Ctrl+S].
  ],
  see: [In the table at the bottom, `back` is the same as `condensate`. The loop closes.],
  picture: shot(image(
    "img/energy.png",
    alt: "Energy of the flowsheet: pump1 "
      + fixed(kw(base, "pump1"), 3)
      + " kW, heater1 "
      + fixed(kw(base, "heater1"), 1)
      + " kW, expander1 −"
      + fixed(kw(base, "expander1"), 1)
      + " kW, heater2 −"
      + fixed(kw(base, "heater2"), 1)
      + " kW.",
  )),
)

The turbine gives #fixed(kw(base, "expander1"), 0)~kW, and the pump takes only #fixed(kw(base, "pump1"), 0). That's because water fills
so little space: #fixed(filled("condensate"), 0)~m³ an hour goes into the pump, and about #fixed(filled(exhaust) / 1000, 0),000~m³ of steam leaves
the turbine.

= Where the rest of the heat goes

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Two thirds of the heat leaves in the condenser. Not even a perfect turbine could avoid that, and the reason is *entropy*.

    Heat carries entropy into the water. Before the water can go round again, that entropy has to leave. Power carries none, so some
    heat must leave instead.

    The chart shows one trip round. Under the coloured curve, water and steam are mixed. A perfect turbine would go straight down the
    dashed line. A real one adds a little entropy.
  ],
  chart(
    width: 79mm,
    height: 50mm,
    x: (from: 0, to: 9, ticks: (0, 1, 2, 3, 4, 5, 6, 7, 8, 9), label: [Entropy, kJ/(kg K)]),
    y: (from: 0, to: 600, ticks: (0, 100, 200, 300, 400, 500, 600), label: [Temperature, °C]),
    curves: (
      (points: dome, paint: liquid),
      (points: (corner("pump1_out1"),) + boiler + (corner(exhaust), corner("back")), paint: ink),
    ),
    over: at => {
      let (s, t) = corner("heater1_out1")
      let floor = corner(exhaust).at(1)
      place(line(start: at(s, t), end: at(s, floor), stroke: (paint: ink, thickness: 0.8pt, dash: "dashed")))
      for name in ("back", "heater1_out1", exhaust) { spot(at(..corner(name)), ink) }
      set text(fill: ink)
      words(at(4.4, 275), dx: -10mm, dy: 1.4mm, box(width: 20mm, align(center)[Boiler]))
      words(at(7.3, 220), dx: 1.8mm, dy: 0mm)[Turbine]
      words(at(4, floor), dx: -12mm, dy: -4.6mm, box(width: 24mm, align(center)[Condenser]))
      words(at(0.64, 45), dx: -5.2mm, dy: -6.4mm)[Pump]
    },
  ),
)

#pagebreak()

= Check it by hand

A turbine turns enthalpy, $h$, into power. With $dot(m)$ for the mass flow and $eta$ for the efficiency:

$ W = eta dot(m) (h_"in" - h_"perfect") $

$h_"perfect"$ is the enthalpy after a perfect turbine, which leaves the entropy, $s$, as it was. At 0.1~bar the steam is partly
water, and the share still steam, $x$, is the one that gives the right entropy:

$ x = (s_"in" - s_"liquid") / (s_"steam" - s_"liquid") #h(2.5em) h_"perfect" = h_"liquid" + x (h_"steam" - h_"liquid") $

All you need is a steam table. reflux has one: click #ui[Tools], then #ui[Steam table]. Pick #ui[IF97], the formulas industry uses, and look
up `500 degC` with `60 bar`, then `0.1 bar` with a vapour fraction of 0 and of 1.

#table(
  columns: (1fr, auto, auto),
  align: (left, right, right),
  table.header([], [Enthalpy, kJ/kg], [Entropy, kJ/(kg K)]),
  table.hline(stroke: 0.6pt + ink),
  [Into the turbine, 500~°C and 60~bar], fixed(h-in, 0), fixed(s-in, 3),
  [Boiling water at 0.1~bar], fixed(h-liquid, 1), fixed(s-liquid, 3),
  [Dry steam at 0.1~bar], fixed(h-gas, 1), fixed(s-gas, 3),
  table.hline(stroke: 0.4pt + rule),
)

So $h_"perfect" = #fixed(h-liquid, 1) + #fixed(dry, 3) times (#fixed(h-gas, 1) - #fixed(h-liquid, 1)) = #fixed(h-out, 0)$~kJ/kg. What goes
into the loop must come out, which gives the condenser.

#comparison(
  (
    [Still steam, $x$],
    $(#fixed(s-in, 3) - #fixed(s-liquid, 3)) slash (#fixed(s-gas, 3) - #fixed(s-liquid, 3))$,
    fixed(dry, 3),
    fixed(stream(perfect, exhaust).vapour_fraction, 3),
  ),
  (
    [Turbine, $W$],
    $0.85 times (#fixed(h-in, 0) - #fixed(h-out, 0)) times 10000 slash 3600$,
    fixed(power, 0) + " kW",
    fixed(kw(base, "expander1"), 0) + " kW",
  ),
  (
    [Condenser],
    $#fixed(kw(base, "heater1"), 0) + #fixed(kw(base, "pump1"), 0) - #fixed(power, 0)$,
    fixed(given-up, 0) + " kW",
    fixed(kw(base, "heater2"), 0) + " kW",
  ),
)

The *efficiency* of the whole loop is the power you keep over the heat you pay for. The second law of thermodynamics limits it to
*Carnot's* value, with both temperatures in kelvins:

$
  (#fixed(kw(base, "expander1"), 0) - #fixed(kw(base, "pump1"), 0)) / #fixed(kw(base, "heater1"), 0) = #percent(efficiency(base), digits: 1) #h(3em) 1 - T_"cold" / T_"hot" = 1 - #fixed(cold, 1) / #fixed(hot, 1) = #percent(1 - cold / hot, digits: 1)
$

= Things to try

Click a unit on the drawing to open its form again. After typing a number, press #key[Tab]. If the results are then marked #ui[stale],
press #key[F5].

+ Most steam trains let their used steam out into the air. Type 1~bar for `expander1`. How much power is lost?
+ Go back to 0.1~bar, and make the steam 600~°C in `heater1`. What happens to the efficiency, and to the droplets in the used steam?
+ Go back to 500~°C, and give `expander1` an efficiency of 1. Does the loop reach Carnot's limit?

== Answers

+ A quarter of it: #fixed(kw(vent, "expander1"), 0)~kW is left. That's why power stations have condensers.
+ It rises to #percent(efficiency(hotter), digits: 1). Only #percent(droplets(hotter), digits: 0) of the used steam is droplets, instead of
  #percent(droplets(base), digits: 0). That's good for the turbine, because droplets wear its blades.
+ No, only #percent(efficiency(perfect), digits: 1). Most of the heat goes in at #fixed(boils.T - 273.15, 0)~°C or below, while the water warms up and boils, and
  not at 500~°C.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of water in the flowsheet are IAPWS-95’s, the international reference. The steam table’s are IAPWS-IF97’s.
