#import "../lesson.typ": *

#let base = json("results/base.json")
#let four = json("results/four.json")
#let forty = json("results/forty.json")
#let double = json("results/double.json")
#let one = json("results/one.json")
#let perfect = json("results/perfect.json")
#let three = json("results/three.json")
/// A unit's power or heat, kW; every compressor's together; a stream's
/// temperature in °C and its volume flow in m³/h.
#let kw(report, name) = unit(report, name).energy.at(0).rate / 1000
#let all(report) = report.units.filter(u => u.type == "compressor").map(u => kw(report, u.name)).sum()
#let deg(report, name) = stream(report, name).T - 273.15
#let room(report, name) = stream(report, name).volume_flow * 3600
#let (hot, cooled) = ("compressor1_out1", "heater1_out1")
/// How much less than one step a report's compressors take, %.
#let saves(report) = 100 * (1 - all(report) / all(one))
// At 1 and at 8 bar, one of the two compressors has nothing to do.
#let curve-points = (
  ((1, all(one)),)
    + json("results/middle.json").points.map(p => (p.inputs.at(0) / 1e5, p.outputs.at(0).value / 1000))
    + ((8, all(one)),)
)

// The sums by hand, on the numbers a reader has: kg/h, bar, °C, kJ/(kg K).
#let (flow, start, last, eff, cp) = (100, 20, 8, 0.75, 1.01)
#let mid = calc.round(calc.sqrt(1 * last), digits: 2)
#let ideal = calc.round((start + 273.15) * calc.pow(mid, 0.4 / 1.4) - 273.15, digits: 1)
#let leaves = calc.round(start + (ideal - start) / eff, digits: 1)
#let power = calc.round(flow * cp * (leaves - start) / 3600, digits: 2)

// What the words say of reflux's answers, held to them.
#sure("the least power is with the middle pressure at 2.83 bar", {
  let least = curve-points.sorted(key: p => p.at(1)).first()
  close-to(least.at(0), mid, 0.2)
})
#sure("the cooler takes out about as much heat as the first compressor put in as work", (
  close-to(-kw(base, "heater1") / kw(base, "compressor1"), 1, 0.05)
))
#sure(
  "with 4 bar in the middle they take a little more, the first over twice the second's",
  (
    all(four) > all(base) and all(four) < 1.05 * all(base) and kw(four, "compressor1") > 2 * kw(four, "compressor2")
  ),
)
#sure("cooled only to 40 °C, they still take less than one step", all(forty) < all(one))
#sure(
  "three steps save less more than two did",
  all(base) - all(three) < all(one) - all(base) and all(three) < all(base),
)
#sure(
  "reflux's air is a little cooler than the sum by hand",
  deg(base, hot) < leaves and close-to(deg(base, hot), leaves, 5),
)

#show: lesson.with(
  name: "two-steps",
  lede: [Join several units together, and save power by cooling the air.],
  version: base.reflux,
  minutes: 15,
)

= What you'll build

In "#title-of("compressing-air")", raising 100~kg of air an hour from 1 to 8~bar took #fixed(all(one), 2)~kW, and the air came out at
#fixed(deg(one, "compressor1_out"), 0)~°C. Here you'll do the same job with two smaller compressors, and a cooler
between them.

#shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: air goes into compressor1, then heater1, then compressor2, and compressed comes out.",
))

The two compressors will take #fixed(all(base), 2)~kW together, #fixed(saves(base), 0)% less, and the air never gets hotter than #fixed(calc.max(deg(base, hot), deg(base, "compressed")), 0)~°C.

= First, choose the pressure in the middle

The two steps take the least power when each one multiplies the pressure by the same amount:

$ P_"middle" = sqrt(P_"start" times P_"end") = sqrt(1 times 8) = #mid "bar" $

This pressure isn't arbitrary. It's found by writing down the total power of the two compressors and minimising it, which
means setting its derivative to zero. It holds when the air starts both steps at the same temperature, as it does
here. The second derivative proves that it's a minimum, but that's outside the scope of this lesson, and is left as
an exercise for the reader.

= Build it

#step(
  [Choose what air is made of],
  [
    On the start page, click #ui[New flowsheet]. Type `nitrogen` in the search box and tick #ui[Nitrogen] in
    the list. Then type `oxygen` and tick #ui[Oxygen]. For °C and bar, click #ui[Units of measure] at the left,
    then #ui[SI, °C, bar].
  ],
  see: [The box beside #ui[Auto-solve] says #ui[Peng–Robinson]. Leave it, as before.],
)

#step(
  [Put in the first compressor],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Compressor] onto the left part of the drawing.
    Type #mid for the outlet pressure and 0.75 for the efficiency.

    Leave the outlet's name empty this time. reflux will name that stream for you.
  ],
  see: [Two rings are left, one on each side. Close the form with its #ui[×].],
  picture: shot(image(
    "img/first.png",
    alt: "compressor1's form: the outlet has no name, the outlet pressure is 2.83 bar and the efficiency 0.75.",
  )),
)

#step(
  [Join a cooler to it],
  [
    Drag #ui[Heater or cooler] to the right of the compressor. In its form, click the box beside #ui[Inlet] and
    choose #ui[compressor1’s outlet]. Then type 20 for the outlet temperature.

    reflux calls it `heater1`, because the same unit does both jobs. It works out for itself that this one has to
    cool.
  ],
  see: [A line joins the two units. Leave the outlet's name empty again, and close the form.],
  picture: shot(image(
    "img/cooler.png",
    alt: "heater1's form: the inlet is compressor1_out1, from compressor1, and the outlet temperature is 20 °C.",
  )),
)

#step(
  [Join the second compressor],
  [
    Drag another #ui[Compressor] to the right of the cooler. For its inlet, choose #ui[heater1’s outlet]. Name its
    outlet `compressed`, then type 8 for the outlet pressure and 0.75 for the efficiency.
  ],
  see: [Only one ring is left on the drawing, on the left of `compressor1`. Close the form.],
  picture: shot(image(
    "img/second.png",
    alt: "compressor2's form: the inlet is heater1_out1, from heater1, the outlet is compressed, 8 bar and 0.75.",
  )),
)

#step(
  [Add the air],
  [
    Drag #ui[Feed] onto that last ring, and let go when it turns blue. Fill in the form as in the picture,
    choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].
  ],
  see: [All three units get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/air.png",
    alt: "The New feed form for air: 20 °C, 1 bar and 100 kg/h, 0.79 nitrogen and 0.21 oxygen.",
  )),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click an empty part of the drawing. The results at the right
    now list the energy of every unit. The table at the bottom of the window shows the air after each one.
    To keep your work, press #key[Ctrl+S].
  ],
  see: [Each compressor takes about #fixed(kw(base, "compressor1"), 1)~kW. The cooler's number is below zero, because
    it takes heat out.],
  picture: shot(image(
    "img/energy.png",
    alt: "Energy of the flowsheet: compressor1 "
      + fixed(kw(base, "compressor1"), 4)
      + " kW, heater1 "
      + fixed(kw(base, "heater1"), 4)
      + " kW, compressor2 "
      + fixed(kw(base, "compressor2"), 4)
      + " kW.",
  )),
)

#shot(image(
  "img/streams.png",
  alt: "The stream table: the air is at 20, "
    + fixed(deg(base, hot), 2)
    + ", 20 and "
    + fixed(deg(base, "compressed"), 2)
    + " °C, and at 1, 2.83, 2.83 and 8 bar.",
))

= Why cooling it saves power

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Hot air takes up more room, and the more room it takes up, the more work it is to squeeze. The cooler shrinks the
    air from #fixed(room(base, hot), 0) to #fixed(room(base, cooled), 0)~m³ an hour, so the second compressor has less
    to do.

    The cooler takes out about as much heat as the first compressor put in as work, but the pressure
    stays.

    The chart shows why the middle pressure matters. Near either end, one compressor does almost all the work.
  ],
  chart(
    width: 79mm,
    height: 41mm,
    x: (from: 1, to: 8, ticks: (1, 2, 3, 4, 5, 6, 7, 8), label: [Pressure in the middle, bar]),
    y: (from: 7, to: 9, ticks: (7, 7.5, 8, 8.5, 9), label: [Power of both compressors, kW]),
    curves: (
      (points: ((1, all(one)), (8, all(one))), paint: grey),
      (points: curve-points, paint: liquid),
    ),
    over: at => {
      let p = at(mid, all(base))
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: -8mm, dy: 3mm)[Yours, #fixed(all(base), 2) kW]
      set text(fill: grey)
      words(at(3.4, all(one)), dy: 1.5mm)[One step, #fixed(all(one), 2) kW]
    },
  ),
)

= Check it by hand

Each step is a compressor like the one in "#title-of("compressing-air")", so the same equations work. They treat air as an ideal gas
with a constant heat capacity, and assume that no heat gets out of the compressors:

$
  T_"perfect" = T_1 (P_2 / P_1)^((gamma - 1) slash gamma) #h(2.2em) T_2 = T_1 + (T_"perfect" - T_1) / eta #h(2.2em) W = dot(m) c_p (T_2 - T_1)
$

$T_1$ and $T_2$ are the temperatures before and after the compressor, $P_1$ and $P_2$ the pressures.
$T_"perfect"$ is what a perfect compressor would reach, $eta$ the efficiency, $W$ the power and $dot(m)$ the mass flow. The
first equation needs kelvins. For air, $gamma$ is 1.4 and $c_p$ about #box[#cp kJ/(kg K)]. Dividing by 3600 turns #box[kg/h] into #box[kg/s].

Both steps start at 20~°C and multiply the pressure by #mid, so you only have to work out one of them.

#comparison(
  (
    [A perfect first step],
    $293.15 times #mid^(0.4 slash 1.4) - 273.15$,
    fixed(ideal, 1) + " °C",
    fixed(deg(perfect, "compressor1_out"), 1) + " °C",
  ),
  (
    [Yours],
    $20 + (#fixed(ideal, 1) - 20) slash 0.75$,
    fixed(leaves, 1) + " °C",
    fixed(deg(base, hot), 1) + " °C",
  ),
  (
    [Its power],
    $100 times #cp times (#fixed(leaves, 1) - 20) slash 3600$,
    fixed(power, 2) + " kW",
    fixed(kw(base, "compressor1"), 2) + " kW",
  ),
  ([Both compressors], $2 times #fixed(power, 2)$, fixed(2 * power, 2) + " kW", fixed(all(base), 2) + " kW"),
)

As before, reflux's air is a little cooler, mostly because air's heat capacity goes up as it gets hotter.

= Things to try

Click a unit on the drawing to open its form again. After typing a number, press #key[Tab]. If the results are then
marked #ui[stale], press #key[F5].

+ What if you'd picked 4~bar for the middle? Type 4 for `compressor1`, and add up the two powers.
+ Go back to #mid~bar. On a hot day, the cooler may only reach 40~°C. Type that. Is it still worth having?
+ Go back to 20~°C. What would three steps take, going from 1 to 2, 4 and 8~bar, with a cooler after each of the first
  two? Each doubles the pressure, so type 2 for `compressor1`, and multiply its power by 3.

== Answers

+ They take #fixed(all(four), 2)~kW, a little more. The first compressor now does more than twice the second's work.
+ Yes. They take #fixed(all(forty), 2)~kW, which is still #fixed(saves(forty), 0)% less than one step.
+ `compressor1` takes #fixed(kw(double, "compressor1"), 2)~kW, so three steps would take about
  #fixed(3 * calc.round(kw(double, "compressor1"), digits: 2), 1)~kW. The second step saved you #fixed(all(one) - all(base), 1)~kW, but the third saves
  only #fixed(all(base) - all(three), 1)~kW more, and it needs another compressor and another cooler.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of nitrogen and oxygen are ChemSep's, and the model is Peng and Robinson's equation of state.
