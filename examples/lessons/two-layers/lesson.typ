#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, more, less, nrtl, pr) = ("base", "more", "less", "nrtl", "pr").map(of)
#let water(report, name) = fraction(report, name, "water")
#let flow(report, name) = kmolh(stream(report, name))
#let density(name) = {
  let s = stream(base, name)
  s.mass_flow / s.volume_flow
}
#let butanol-by-weight(name) = stream(base, name).mass_fractions.at(1)

// The chart: the two layers' water at each temperature, mol %.
#let warm = ((10, of("t10")), (20, of("t20")), (30, base), (40, of("t40")), (50, of("t50")))
#let layer(name) = warm.map(((t, r)) => (100 * water(r, name), t))

// Measured, mole fractions of water, by Gomis and others: at 30 °C in 2018,
// at 40 °C in 2013. In reflux's testdata/m6_published.json, from ThermoML.
#let (measured-top, measured-bottom) = (0.504, 0.983)
#let measured = ((50.4, 30), (98.3, 30), (51.6, 40), (98.1, 40))
#let feed = water(base, "feed1")
#let top = 100 * (measured-bottom - feed) / (measured-bottom - measured-top)

// What the words say of reflux's answers, held to them.
#sure("nothing boils at 30 °C", stream(base, "gas").molar_flow == 0)
#sure("the feed is about half water by weight", close-to(stream(base, "feed1").mass_fractions.at(0), 0.5, 0.02))
#sure(
  "the model is close to the measurements, with a little too much water in the top layer",
  (
    water(base, "top") > measured-top
      and close-to(water(base, "top"), measured-top, 0.05)
      and close-to(water(base, "bottom"), measured-bottom, 0.02)
      and stream(base, "top").molar_flow * 3.6 > top
  ),
)
#sure("another feed between the lines gives the same two layers", (
  ("top", "bottom").all(name => close-to(water(more, name), water(base, name), 1e-6))
))
#sure(
  "at 40% water it's one liquid, by the top",
  stream(less, "bottom").molar_flow == 0 and stream(less, "top").molar_flow > 0,
)
#sure("Peng–Robinson isn't close to the measured top layer", not close-to(water(pr, "top"), measured-top, 0.05))

#show: lesson.with(
  name: "two-layers",
  lede: [Water and butanol only partly mix. Leave them to stand, and find out what's in each layer.],
  version: base.reflux,
  before: [after the first flash drum],
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 74mm),
  column-gutter: 8mm,
  [
    Shake water with butanol, an alcohol used in paints, and the mixture goes cloudy. Let it stand, and it settles into two clear
    layers. Neither is pure: each holds some of the other.

    A *decanter* is a tank that gives liquids time to settle, then takes each layer out by its own pipe. You'll send it
    100~kmol/h and see that #flow(base, "top") leaves in the top layer and #flow(base, "bottom") in the
    bottom one.
  ],
  shot(image(
    "img/drawing.png",
    alt: "The finished flowsheet: feed1 goes into decanter1, and gas, top and bottom come out.",
  )),
)

= Build it

#step(
  [Choose what's in it],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Water] and #ui[1-Butanol]. For °C and bar, click
    #ui[Units of measure] at the left, then #ui[SI, °C, bar].
  ],
)

#step(
  [Choose the model],
  [
    Click #ui[Models] at the left, then #ui[Activity coefficients]. Under #ui[Liquid], pick #ui[UNIFAC (LLE)].

    The flash drum used Peng–Robinson, which suits oils and gases. Water and butanol need a model made for liquids that don't mix
    well. LLE is short for liquid–liquid equilibrium: two liquids settled together.
  ],
  see: [The box at the top of the window says #box(ui[UNIFAC-LLE]).],
  picture: shot(image(
    "img/model.png",
    alt: "The Models page: Activity coefficients is chosen, the liquid is UNIFAC (LLE) and the vapour an ideal gas.",
  )),
  split: (1fr, 68mm),
)

#step(
  [Add the decanter],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Decanter] onto the drawing. Name its three outlets `gas`, `top` and
    `bottom`, and type 30 for its temperature.

    The *light* liquid is the one that floats, and the *heavy* one sinks.
  ],
  see: [Only the inlet still has a ring. Close the form with its #ui[×].],
  picture: shot(image(
    "img/decanter.png",
    alt: "decanter1's form: inlet 1 not joined yet; the vapour outlet is gas, the light liquid outlet top and the heavy liquid outlet bottom; the temperature is 30 °C and the pressure is left empty.",
  )),
  split: (1fr, 66mm),
)

#step(
  [Add the feed],
  [
    Drag #ui[Feed] onto the ring at the decanter's left. Fill in its form as in the picture, and click #ui[Add feed].

    Four molecules in five are water. By weight it's about half and half, because a butanol molecule is four times as heavy.
  ],
  see: [`feed1` and `decanter1` get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/feed.png",
    alt: "The new feed's form: 30 °C, 1 bar, 100 kmol/h, 0.8 water and 0.2 1-butanol.",
  )),
  split: (1fr, 79mm),
)

#step(
  [Read the two layers],
  [
    Click #ui[Lay out] to tidy the drawing, then click `top`, and then `bottom`. To keep your work, press #key[Ctrl+S].

    `gas` is empty, because nothing boils at 30~°C.
  ],
  see: [`top` is #percent(water(base, "top"), digits: 0) water and #percent(1 - water(base, "top"), digits: 0) butanol. `bottom` is
    #percent(water(base, "bottom"), digits: 0) water.],
  picture: shot(image(
    "img/top.png",
    alt: "Results for top: 30 °C, 1 bar, "
      + kmolh(stream(base, "top"), digits: 3)
      + " kmol/h, "
      + fixed(stream(base, "top").mass_flow * 3600, 1)
      + " kg/h, mole fractions "
      + fixed(water(base, "top"), 4)
      + " water and "
      + fixed(1 - water(base, "top"), 4)
      + " 1-butanol.",
  )),
  split: (1fr, 74mm),
)

So butanol takes in a lot of water, but water takes in very little butanol. By weight, the top layer is
#percent(butanol-by-weight("top"), digits: 0) butanol. Butanol is lighter than water, so this layer floats:
#fixed(density("top"), 0)~kg/m³, against #fixed(density("bottom"), 0) for the bottom layer.

= How it splits

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Left of the first line, butanol can hold all the water, and you get one liquid. Between the lines it can't, so the mixture
    splits in two. The layers are the two ends of the dashed line, and your feed is the dot between them.

    The rings are measurements, and your model comes close.

    Settling helps where a column gets stuck. At about 75% water, water and butanol boil to a vapour with the same make-up as the liquid,
    so boiling no longer separates them. Cool that mixture, and it settles into two layers that a column can work on again.
  ],
  chart(
    width: 79mm,
    height: 50mm,
    x: (from: 0, to: 100, ticks: (0, 25, 50, 75, 100), label: [Water in the mixture, mol %]),
    y: (from: 10, to: 50, ticks: (10, 20, 30, 40, 50), label: [Temperature, °C]),
    curves: ((points: layer("top"), paint: liquid), (points: layer("bottom"), paint: liquid)),
    over: at => {
      let (l, r) = (100 * water(base, "top"), 100 * water(base, "bottom"))
      place(line(start: at(l, 30), end: at(r, 30), stroke: (paint: ink, thickness: 0.8pt, dash: "dashed")))
      for p in measured {
        let (a, b) = at(..p)
        place(dx: a - 1.1mm, dy: b - 1.1mm, circle(radius: 1.1mm, stroke: 0.9pt + ink))
      }
      spot(at(l, 30), liquid)
      spot(at(r, 30), liquid)
      spot(at(100 * feed, 30), ink)
      set text(fill: ink)
      words(at(l, 30), dx: -26.5mm, dy: 1.6mm, box(width: 23mm, align(right)[Top, #percent(l / 100, digits: 0)]))
      words(at(r, 30), dx: -23.2mm, dy: 1.6mm, box(width: 21mm, align(right)[Bottom, #percent(r / 100, digits: 0)]))
      words(at(100 * feed, 30), dx: -3.6mm, dy: -4.8mm)[Feed]
      set text(fill: grey)
      words(at(17, 45), [One liquid])
      words(at(66, 45), [Two layers])
    },
  ),
)

#pagebreak()

= Check it by hand

Molecules keep crossing between the layers. The layers are *in equilibrium* when as much of each compound crosses one way as the
other. For each compound $i$:

$ x_i^"top" gamma_i^"top" = x_i^"bottom" gamma_i^"bottom" $

Here $x$ is its mole fraction, and $gamma$ its *activity coefficient*: how much more readily it leaves than its share alone would
suggest. In an ideal mixture $gamma$ is 1. This comes from Raoult's law with $gamma$ put in, #box[$y_i P = x_i gamma_i P_i^"sat"$].
Both layers would give off the same vapour, so the left side is the same for both, and $P_i^"sat"$ cancels.

UNIFAC works out $gamma$ from the parts each molecule is made of. That's too long to do by hand, so take the water in each layer from
an experiment instead. Then the water that goes in must come out. With $F$ for the feed and $z$ for its water:

$ F z = F_"top" x_"top" + (F - F_"top") x_"bottom" #h(2.5em) F_"top" = F (x_"bottom" - z) / (x_"bottom" - x_"top") $

This is the *lever rule*. It holds for any mixture that splits in two.

#comparison(
  ([Water in the top layer], [Measured at 30~°C], fixed(measured-top, 3), fixed(water(base, "top"), 3)),
  ([Water in the bottom layer], [Measured at 30~°C], fixed(measured-bottom, 3), fixed(water(base, "bottom"), 3)),
  (
    [Top layer],
    $100 times (#fixed(measured-bottom, 3) - 0.8) slash (#fixed(measured-bottom, 3) - #fixed(measured-top, 3))$,
    fixed(top, 1) + " kmol/h",
    flow(base, "top") + " kmol/h",
  ),
  ([Bottom layer], $100 - #fixed(top, 1)$, fixed(100 - top, 1) + " kmol/h", flow(base, "bottom") + " kmol/h"),
)

They differ because UNIFAC estimates from the molecules' parts, and not from this pair alone. It puts a little too much water in the
top layer, so the layer comes out a little too big.

= Things to try

Click `feed1` to open its form again. After typing the numbers, click #ui[Apply]. If the results are then marked
#ui[stale], press #key[F5].

+ Type 0.9 for the water and 0.1 for the butanol. What changes in the layers, and what doesn't?
+ Now type 0.4 and 0.6. Why is `bottom` empty?
+ Go back to 0.8 and 0.2. Click the #ui[Simulation] tab, then #ui[Models], and pick #ui[Equation of state] to get
  Peng–Robinson. Back in the drawing, is `top` still close to the measured 50% water?

== Answers

+ Only the amounts change: #flow(more, "top") kmol/h at the top and #flow(more, "bottom") at the bottom. What's
  in each layer stays the same, because the dashed line's ends haven't moved.
+ At 40% water you're left of the first line. The butanol holds all the water, and one liquid leaves by `top`.
+ No, it says #percent(water(pr, "top"), digits: 0). NRTL, in the same list as UNIFAC, says #percent(water(nrtl, "top"), digits: 0). All three solve without a
  complaint, so choosing the right model is up to you.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The model is UNIFAC with its liquid–liquid parameters, and the properties are ChemSep's. The measurements are by Gomis and
others: _J. Chem. Thermodyn._ 2018, 123, 38 (30~°C) and 2014, 79, 242 (boiling), and _J. Chem. Eng. Data_ 2013, 58, 3320 (40~°C).
