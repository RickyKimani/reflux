#import "../lesson.typ": *

#let base = json("results/base.json")
#let perfect = json("results/perfect.json")
#let summer = json("results/summer.json")
#let eight = json("results/eight.json")
#let stages = json("results/stages.json")
#let pump = json("results/pump.json")
/// A compressor's power, kW, and the temperature its air leaves at, °C.
#let kw(report, name: "compressor1") = unit(report, name).energy.at(0).rate / 1000
#let deg(report) = stream(report, "compressed").T - 273.15
#let two-steps = kw(stages, name: "first") + kw(stages, name: "second")
#let shrunk = stream(base, "compressed").volume_flow / stream(base, "air").volume_flow
/// A study's temperatures against pressure in bar, from 1 bar, where nothing's done.
#let hotter(name) = (
  ((1, 20),)
    + json("results/" + name + ".json")
      .points
      .map(p => (
        p.inputs.at(0) / 1e5,
        p.outputs.at(0).value,
      ))
)

// The sums by hand, on the numbers a reader has: kg/h, bar, °C, kJ/(kg K).
#let (flow, start, ratio, eff, cp) = (100, 20, 4, 0.75, 1.01)
#let ideal = calc.round((start + 273.15) * calc.pow(ratio, 0.4 / 1.4) - 273.15, digits: 1)
#let leaves = calc.round(start + (ideal - start) / eff, digits: 1)
#let power = flow * cp * (leaves - start) / 3600

// What the words say of reflux's answers, held to them.
#sure(
  "a perfect compressor takes a quarter less, and the air is still hot",
  (
    close-to(1 - kw(perfect) / kw(base), 0.25, 0.005) and deg(perfect) > 100
  ),
)
#sure("counting argon as nitrogen moves the answer by less than 1 °C", close-to(
  deg(json("results/argon.json")),
  deg(base),
  1,
))
#sure("reflux's air is a little cooler than the sum by hand", deg(base) < leaves and close-to(deg(base), leaves, 5))
#sure("twice the pressure takes less than twice the power", kw(eight) < 2 * kw(base))
#sure("two steps take less", two-steps < kw(eight))

#show: lesson.with(
  name: "compressing-air",
  lede: [Work out how much power it takes to squeeze air to a higher pressure, and find out why it comes out
    hot.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    A workshop runs its tools on compressed air. Its compressor takes in 100~kg of air an hour from the room, at
    1~bar and 20~°C, and raises the pressure to 4~bar.

    When you've finished, reflux will tell you that the air comes out at #fixed(deg(base), 0)~°C, and that the
    compressor takes #fixed(kw(base), 1)~kW. If you've ever pumped up a bicycle tyre by hand, you may have felt
    the pump get warm. It's for the same reason.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: air goes into compressor1, and compressed comes out.")),
)

= Build it

#step(
  [Choose what air is made of],
  [
    On the start page, click #ui[New flowsheet]. Type `nitrogen` in the search box and tick #ui[Nitrogen] in
    the list. Then type `oxygen` and tick #ui[Oxygen]. For °C and bar, click #ui[Units of measure] at the left,
    then #ui[SI, °C, bar].
  ],
  see: [The box beside #ui[Auto-solve] says #ui[Peng–Robinson]. That model suits gases like these, so leave it.],
)

#step(
  [Put in the compressor],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Compressor] onto the drawing. In its form, name
    the outlet `compressed`. Type 4 for the outlet pressure, and 0.75 for the efficiency. That's 75%.

    reflux counts pressure from a perfect vacuum, so the air in a room is at about 1~bar. A tyre gauge counts from
    the room's pressure instead. It would read 3~bar here.
  ],
  see: [One ring is left, for the inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/compressor.png",
    alt: "The compressor's form: the outlet is named compressed, the outlet pressure is 4 bar and the efficiency 0.75.",
  )),
)

#step(
  [Add the air],
  [
    Drag #ui[Feed] onto the ring on the compressor's left side, and let go when the ring turns blue. Fill in the
    form as in the picture, choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].

    Dry air is about 78% nitrogen, 21% oxygen and 1% argon. Here the argon is counted as nitrogen, which
    changes the answer by less than 1~°C.
  ],
  see: [`air` and `compressor1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/air.png",
    alt: "The New feed form for air: 20 °C, 1 bar and 100 kg/h, 0.79 nitrogen and 0.21 oxygen.",
  )),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it. Click #ui[compressor1] to see its power, then
    #ui[compressed] to see the air that leaves. To keep your work, press #key[Ctrl+S].
  ],
  see: [The compressor takes #fixed(kw(base), 2)~kW. The air leaves at 4~bar and
    #celsius(stream(base, "compressed").T, digits: 1).],
  picture: stack(
    spacing: 3mm,
    shot(image("img/power.png", alt: "Results for compressor1: power used, " + fixed(kw(base), 3) + " kW.")),
    shot(image(
      "img/compressed.png",
      alt: "Results for compressed: " + celsius(stream(base, "compressed").T, digits: 2) + " and 4 bar.",
    )),
  ),
)

= Why it comes out hot

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    The compressor has to push on the air while it shrinks to #fixed(100 * shrunk, 0)% of its volume. That push is
    work, and the work turns into energy in the air. The air passes through too quickly to lose much of it, so it
    gets hot.

    Even a perfect compressor would heat the air, as the grey line shows. A real one also wastes some power on
    friction, and that heats the air more.

    Water hardly shrinks at all. Pumping 100~kg of it an hour from 1 to 4~bar takes only
    #box[#fixed(kw(pump, name: "pump1"), 3) kW].
  ],
  chart(
    width: 79mm,
    height: 56mm,
    x: (from: 1, to: 10, ticks: (1, 2, 4, 6, 8, 10), label: [Pressure the air leaves at, bar]),
    y: (from: 0, to: 400, ticks: (0, 100, 200, 300, 400), label: [Temperature the air leaves at, °C]),
    curves: (
      (points: hotter("pressure-perfect"), paint: grey),
      (points: hotter("pressure"), paint: vapour),
    ),
    over: at => {
      let p = at(4, deg(base))
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: -24mm, dy: -6mm)[Your air, #fixed(deg(base), 0) °C]
      words(at(3.7, 362))[Yours, at other pressures]
      set text(fill: grey)
      words(at(6.6, 195))[A perfect compressor]
    },
  ),
)

#pagebreak()

= Check it by hand

At these pressures, air is very nearly an ideal gas. If its heat capacity is taken as constant too, and no heat
gets out, a perfect compressor would heat it to

$ T_"perfect" = T_1 (P_2 / P_1)^((gamma - 1) slash gamma) $

$T_1$ is the temperature the air comes in at, in kelvins, and $P_1$ and $P_2$ are the pressures before and after.
$gamma$ is the ratio of air's two heat capacities, at constant pressure and at constant volume. For air it's 1.4.

A real compressor heats the air more. Divide the perfect one's rise by the efficiency, $eta$, to get the
temperature the air really leaves at, $T_2$. The power, $W$, is what it takes to warm the air by that much:

$ T_2 = T_1 + (T_"perfect" - T_1) / eta #h(3em) W = dot(m) c_p (T_2 - T_1) $

$dot(m)$ is the mass flow and $c_p$ is air's heat capacity at constant pressure, about #box[#cp kJ/(kg K)]. Dividing
by 3600 turns #box[kg/h] into #box[kg/s], so the power comes out in kW.

#comparison(
  (
    [A perfect compressor],
    $293.15 times 4^(0.4 slash 1.4) - 273.15$,
    fixed(ideal, 1) + " °C",
    fixed(deg(perfect), 1) + " °C",
  ),
  (
    [Yours],
    $20 + (#fixed(ideal, 1) - 20) slash 0.75$,
    fixed(leaves, 1) + " °C",
    fixed(deg(base), 1) + " °C",
  ),
  (
    [Power],
    $100 times #cp times (#fixed(leaves, 1) - 20) slash 3600$,
    fixed(power, 2) + " kW",
    fixed(kw(base), 2) + " kW",
  ),
)

reflux's air is a little cooler, mostly because air's heat capacity goes up as it gets hotter. The same work then
warms it less.

= Things to try

Click #ui[compressor1] on the drawing to open its form again. After typing a number, press #key[Tab]. If the
results are then marked #ui[stale], press #key[F5].

+ Make the compressor perfect: type 1 for the efficiency. How much power does it save?
+ Go back to 0.75. What happens on a hot day? Click #ui[air], type 40 for its temperature, and click #ui[Apply].
+ Go back to 20~°C, and type 8 for the outlet pressure. Does twice the pressure take twice the power?

== Answers

+ It takes #fixed(kw(perfect), 2)~kW, a quarter less. But the air still leaves at #fixed(deg(perfect), 0)~°C.
+ It takes #fixed(kw(summer), 2)~kW, #fixed(100 * (kw(summer) / kw(base) - 1), 0)% more. Warm air takes up more
  room, so there's more to squeeze. It's one reason to let a compressor breathe in air from somewhere cool.
+ No. It takes #fixed(kw(eight), 2)~kW, #fixed(kw(eight) / kw(base), 1)~times as much. But now the air leaves at
  #fixed(deg(eight), 0)~°C, which is hard on a machine. So real compressors often do it in two or more steps, and cool
  the air in between. With two equal steps, cooled back to 20~°C between them, it would take
  #fixed(two-steps, 2)~kW, #fixed(100 * (1 - two-steps / kw(eight)), 0)% less.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of nitrogen and oxygen come from ChemSep's database, and the model is Peng and Robinson's
equation of state, both as reflux uses them.
