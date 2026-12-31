#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, again, stuck, plot) = ("base", "again", "stuck", "plot").map(of)
#let ethanol(report, name) = fraction(report, name, "ethanol")
#let azeotrope = plot.azeotropes.at(0)
#let top = azeotrope.x

// The plot's two lines, in % ethanol and °C.
#let points = plot.branches.at(0).points
#let bubble = points.map(p => (100 * p.x, p.t - 273.15))
#let dew = points.map(p => (100 * p.y, p.t - 273.15))
/// Between two points of the plot, straight: the vapour and the temperature of a liquid boiling.
#let boiling(x) = {
  let i = points.position(p => p.x >= x)
  let (a, b) = (points.at(i - 1), points.at(i))
  let part = (x - a.x) / (b.x - a.x)
  (y: a.y + part * (b.y - a.y), t: a.t + part * (b.t - a.t) - 273.15)
}
#let boil-often(x, times) = {
  let liquids = (x,)
  for _ in range(times) { liquids.push(boiling(liquids.last()).y) }
  liquids
}
#let distilled = boil-often(0.04, 8)
/// The plot read straight across at a temperature, °C, from water's side: the liquid's ethanol, and its vapour's.
#let read-at(t) = {
  let across(line) = {
    let i = range(1, line.len()).find(i => (line.at(i - 1).at(1) - t) * (line.at(i).at(1) - t) <= 0)
    let (a, b) = (line.at(i - 1), line.at(i))
    (a.at(0) + (t - a.at(1)) / (b.at(1) - a.at(1)) * (b.at(0) - a.at(0))) / 100
  }
  (across(bubble), across(dew))
}

// The sum by hand, at the drum's 94 °C and 1 bar.
#let kelvin = 367.15
#let antoine = (ethanol: (22.994, 3337.3, -60.406), water: (23.401, 3987.3, -37.161))
#let saturation(name) = {
  let (a, b, c) = antoine.at(name)
  calc.round(calc.exp(a - b / (kelvin + c)) / 1e5, digits: 3)
}
#let x-e = calc.round(ethanol(base, "left"), digits: 4)
#let x-w = 1 - x-e
#let sum-of = 1.6798 * x-e + 0.9227 * x-w
#let g-e = calc.round(calc.exp(1.6798 * calc.pow(0.9227 * x-w / sum-of, 2)), digits: 2)
#let g-w = calc.round(calc.exp(0.9227 * calc.pow(1.6798 * x-e / sum-of, 2)), digits: 3)
#let y-e = x-e * g-e * saturation("ethanol")
#let y-w = x-w * g-w * saturation("water")
#let measured = 0.891 // the azeotrope's ethanol, at 1.013 bar

// What the words say of reflux's answers, held to them.
#sure("the hand sum takes ChemSep's Antoine constants", (
  (("64-17-5", antoine.ethanol), ("7732-18-5", antoine.water)).all(((cas, abc)) => (
    correlation(cas, "antoine_vapor_pressure").coeffs == abc
  ))
))
#sure(
  "the still gives what the plot says at 94 °C",
  (
    calc.round(100 * ethanol(base, "left")) == calc.round(100 * read-at(94).at(0))
      and calc.round(100 * ethanol(base, "spirit")) == calc.round(100 * read-at(94).at(1))
  ),
)
#sure(
  "boiled again at 84 °C, it gives what the plot says there",
  (
    calc.round(100 * ethanol(again, "spirit")) == calc.round(100 * read-at(84).at(1))
  ),
)
#sure(
  "at the azeotrope, the wine, the spirit and what's left are the same",
  (
    ("wine", "spirit", "left").map(n => calc.round(100 * ethanol(stuck, n))).dedup().len() == 1
      and stream(stuck, "spirit").molar_flow > 0
      and stream(stuck, "left").molar_flow > 0
  ),
)
#sure("methanol and water have no azeotrope", of("methanol").azeotropes.len() == 0)

#show: lesson.with(
  name: "boiling-diagram",
  lede: [Draw how ethanol and water boil, and find the strength that boiling alone can’t get past.],
  version: base.reflux,
  before: [after the first flash],
  minutes: 15,
)

= What you'll build

Boil wine, and its vapour holds more ethanol, the alcohol in drinks, than the wine did. Cool that vapour to a liquid, boil it
again, and you get even more. But however often you do it, you never get pure ethanol. This plot shows why.

#shot(image(
  "img/plot.png",
  alt: "The plot of ethanol and water at 1 bar: a bubble line below, a dew line above, and a dot where they meet, marked minimum-boiling azeotrope.",
))

The two lines meet at #percent(top, digits: 0) ethanol, or #percent(top * 46.069 / (top * 46.069 + (1 - top) * 18.015), digits: 0) by weight. That point is called the *azeotrope*. There, the vapour has the
same make-up as the liquid, so boiling no longer separates them.

= Build it

#step(
  [Choose the compounds and the model],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Ethanol] and #ui[Water]. For °C and bar, click
    #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Then click #ui[Models], and #ui[Activity coefficients]. Leave the liquid on #ui[NRTL]. It's fitted to measurements on each pair of
    compounds, and that matters here, because ethanol and water don't mix like two similar liquids do.
  ],
)

#step(
  [Draw the plot],
  [
    At the bottom of the window, click #ui[Plots] and #ui[New plot…], and pick #ui[Binary diagram]. Type #box[`1 bar`] and click #ui[Add plot].
  ],
  see: [The plot opens on a page of its own.],
  picture: shot(image(
    "img/new-plot.png",
    alt: "The New plot form: Binary diagram is chosen, for ethanol and water, at 1 bar.",
  )),
  split: (1fr, 60mm),
)

#step(
  [Read it],
  [
    Pick a temperature and go straight across. Where you meet the #ui[bubble] line, you read the ethanol in the boiling liquid. Where you
    meet the #ui[dew] line, you read the ethanol in its vapour.
  ],
  see: [At 94~°C that's about #percent(read-at(94).at(0)) in the liquid and #percent(read-at(94).at(1)) in the vapour.],
)

#step(
  [Put in a still],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Flash drum] onto the middle of the drawing. Name its vapour outlet
    `spirit` and its liquid outlet `left`. Type 94 for the temperature and 1 for the pressure.
  ],
  see: [One ring is left, at the drum's inlet. Close the form with its #ui[×].],
)

#step(
  [Add the wine],
  [
    Drag #ui[Feed] onto that ring, and let go when it turns blue. Fill in the form as in the picture, and click #ui[Add feed].

    Of every 100 molecules in an ordinary wine, about 4 are ethanol. On the bottle that's 12% by volume.
  ],
  see: [The bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/wine.png",
    alt: "The New feed form for wine: 25 °C, 1 bar, 100 kmol/h, 0.04 ethanol and 0.96 water.",
  )),
  split: (1fr, 62mm),
)

#step(
  [Compare it with the plot],
  [
    Click #ui[Lay out] above the drawing, then click `spirit`, and then `left`. To keep your work, press #key[Ctrl+S].
  ],
  see: [The spirit is #percent(ethanol(base, "spirit"), digits: 0) ethanol and what's left is #percent(ethanol(base, "left"), digits: 0), as you read on the plot.],
  picture: shot(image("img/spirit.png", alt: "Results for spirit, with its mole fractions of ethanol and water.")),
  split: (1fr, 58mm),
)

= Why it gets stuck

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Each dashed step across is one boiling, and each step down cools the vapour back to a liquid. The first takes wine from 4% to
    #percent(distilled.at(1), digits: 0), and the second to #percent(distilled.at(2), digits: 0). Then the steps shrink, and never pass #percent(top, digits: 0).

    An ethanol molecule among many waters is easily pushed out, so it boils off first. Among many ethanols, it's the odd water that is
    pushed out. At the azeotrope, both leave equally easily.

    To go further, factories take out the last water another way, such as with a solid that soaks it up.
  ],
  chart(
    width: 79mm,
    height: 54mm,
    x: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Ethanol, mol %]),
    y: (from: 75, to: 100, ticks: (75, 80, 85, 90, 95, 100), label: [Temperature, °C]),
    curves: ((points: bubble, paint: liquid), (points: dew, paint: vapour)),
    over: at => {
      let dashed = (paint: ink, thickness: 0.8pt, dash: "dashed")
      for i in range(distilled.len() - 1) {
        let (x, y) = (distilled.at(i), distilled.at(i + 1))
        let (a, b) = (boiling(x).t, boiling(y).t)
        place(line(start: at(100 * x, a), end: at(100 * y, a), stroke: dashed))
        place(line(start: at(100 * y, a), end: at(100 * y, b), stroke: dashed))
      }
      spot(at(4, boiling(0.04).t), ink)
      spot(at(100 * top, azeotrope.t - 273.15), ink)
      set text(fill: ink)
      words(at(4, boiling(0.04).t), dx: 2.2mm, dy: -4.4mm)[Wine]
      words(at(100 * top, azeotrope.t - 273.15), dx: -10mm, dy: -6mm, box(width: 20mm, align(center)[Azeotrope]))
      set text(fill: vapour)
      words(at(52, 84), dx: 1mm, dy: -5mm)[Vapour]
      set text(fill: liquid)
      words(at(22, 80), dx: 0mm, dy: 0mm)[Liquid]
    },
  ),
)

= Check it by hand

Work out the vapour in your drum from the liquid under it. Raoult's law says how much of each compound a liquid gives off, and
$gamma$, the *activity coefficient*, corrects it for a mix of unlike molecules:

$ y_i P = x_i gamma_i P_i^"sat" $

Here $y$ is the mole fraction in the vapour and $x$ in the liquid. $P^"sat"$ is the pressure at which the pure compound boils at 94~°C.
*Antoine's equation* gives it. *Van Laar's equations* give $gamma$, here for the ethanol. Both are curves fitted to measurements:

$ ln P^"sat" = A - B / (T + C) #h(2.5em) ln gamma_"e" = 1.6798 ((0.9227 x_"w") / (1.6798 x_"e" + 0.9227 x_"w"))^2 $

For water's $gamma$, swap the two numbers, and swap $x_"e"$ and $x_"w"$. $T$ is in kelvins, #fixed(kelvin, 2), and $P^"sat"$ comes out in pascals.

#table(
  columns: (1fr, auto, auto, auto, auto, auto, auto),
  align: (left, right, right, right, right, right, right),
  table.header([], $A$, $B$, $C$, [$P^"sat"$, bar], $x$, $gamma$),
  table.hline(stroke: 0.6pt + ink),
  [Ethanol], [22.994], [3337.3], [−60.406], fixed(saturation("ethanol"), 3), fixed(x-e, 4), fixed(g-e, 2),
  [Water], [23.401], [3987.3], [−37.161], fixed(saturation("water"), 3), fixed(x-w, 4), fixed(g-w, 3),
  table.hline(stroke: 0.4pt + rule),
)

#comparison(
  (
    [Ethanol in the vapour],
    $#fixed(x-e, 4) times #fixed(g-e, 2) times #fixed(saturation("ethanol"), 3) slash 1$,
    fixed(y-e, 3),
    fixed(ethanol(base, "spirit"), 3),
  ),
  (
    [Water in the vapour],
    $#fixed(x-w, 4) times #fixed(g-w, 3) times #fixed(saturation("water"), 3) slash 1$,
    fixed(y-w, 3),
    fixed(1 - ethanol(base, "spirit"), 3),
  ),
  ([Ethanol at the azeotrope], [Measured at 1.013~bar], fixed(measured, 3), fixed(top, 3)),
)

By hand the two add up to #fixed(y-e + y-w, 3), and not quite 1, because $x$ comes from NRTL, and van Laar's equations are another fit.

= Things to try

After typing a feed's numbers, click #ui[Apply]. After typing a unit's, press #key[Tab] and close its form. If the results are then
marked #ui[stale], press #key[F5].

+ Boil the spirit again. Give `wine` 0.21 ethanol and 0.79 water, and `drum1` 84~°C. How strong is it now?
+ Start at the azeotrope, with 0.87 and 0.13. In `drum1`, change #ui[Temperature] to #ui[Heat added] and type 800~kW. Is the spirit any stronger?
+ Draw the same plot for methanol and water, in a new flowsheet. Do they get stuck too?

== Answers

+ #percent(ethanol(again, "spirit"), digits: 0). That's what the plot says at 84~°C.
+ No. The wine, the spirit and what's left are all #percent(ethanol(stuck, "spirit"), digits: 0) ethanol.
+ No. Their lines meet only at the ends, so boiling often enough gives methanol as pure as you like.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* NRTL's numbers and Antoine's constants are ChemSep's. Van Laar's are from _Perry's Chemical Engineers' Handbook_, 7th ed., p.~13-20. The
azeotrope was measured by Lai and others, _J. Chem. Thermodyn._ 2014, 68, 13.
