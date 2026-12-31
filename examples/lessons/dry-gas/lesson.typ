#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, high, middle, low) = ("base", "high", "middle", "low").map(of)
#let (gas, dry, other) = ("gas", "dry", "other").map(of)
#let warmest(plot) = plot.cricondentherm.t - 273.15

// The plots' dew lines, in °C and bar, up to the critical point.
#let dew = plot => {
  let out = ()
  let k = plot.criticals.at(0)
  for p in plot.points {
    if p.p <= k.p and p.t < k.t { break }
    out.push((p.t - 273.15, p.p / 1e5))
  }
  out
}
#let (as-it-comes, chilled) = (dew(gas), dew(dry))
/// Where a dew line crosses a temperature: its pressures, from the lowest.
#let at-temperature(points, t) = {
  let out = ()
  for (a, b) in points.zip(points.slice(1)) {
    if (a.at(0) - t) * (b.at(0) - t) < 0 {
      out.push(a.at(1) + (t - a.at(0)) / (b.at(0) - a.at(0)) * (b.at(1) - a.at(1)))
    }
  }
  out
}
#let pipe = -5
#let (from, to) = at-temperature(as-it-comes, pipe)
#let ten(x) = calc.round(x / 10) * 10

// Dew points measured by Mørch and others (2006), in K and kPa as printed.
#let measured = (
  (266.0, 9440),
  (268.3, 9100),
  (270.2, 8660),
  (272.1, 8200),
  (272.4, 7700),
  (274.4, 7220),
  (274.7, 6620),
  (276.1, 6120),
  (276.8, 5660),
  (276.8, 4980),
  (276.6, 4520),
  (275.9, 4060),
  (275.1, 3540),
  (272.3, 2560),
  (269.6, 2040),
  (266.7, 1620),
  (265.9, 1540),
  (260.8, 1040),
  (257.3, 840),
  (254.6, 680),
  (251.1, 540),
  (247.6, 420),
  (243.4, 300),
).map(((t, p)) => (t - 273.15, p / 100))

// The sum by hand: pentane alone, at a temperature in °C.
#let boils(t) = calc.exp(20.95 - 2607.3 / (t + 273.15 - 32.561)) / 1e5
#let y = 0.01447
#let t-hand = -15
#let p-hand = calc.round(boils(t-hand), digits: 3)
#let by-hand = range(-40, 26, step: 5).map(t => (t, boils(t) / y))

// What the words say of reflux's answers, held to them.
#sure(
  "the hand sum takes ChemSep's Antoine constants",
  (
    correlation("109-66-0", "antoine_vapor_pressure").coeffs == (20.95, 2607.3, -32.561)
  ),
)
#sure("most of what drips is pentane", fraction(base, "drips", "n-pentane") > 0.5)
#sure("the gas as it comes would drip at 50 bar in the cold pipe", from < 50 and to > 50)
#sure("chilled, it drips only about as cold as the drum was, 15 °C below the pipe", close-to(warmest(dry), -20, 1.5))
#sure("the line turns back at about 50 bar", close-to(gas.cricondentherm.p / 1e5, 50, 5))
#sure(
  "in the cold pipe nothing drips at 95 bar, some does at 50, and none at 10",
  (
    (high, middle, low).map(r => stream(r, "drips").molar_flow > 0) == (false, true, false)
  ),
)
#sure("the measurements turn back at about 4 °C", calc.round(calc.max(..measured.map(p => p.at(0)))) == 4)

#show: lesson.with(
  name: "dry-gas",
  lede: [Natural gas can drip inside a cold pipe. Find out when, and chill it first so that it can’t.],
  version: base.reflux,
  before: [after the first flash],
  minutes: 15,
)

= What you'll build

Natural gas is mostly methane, with a little of heavier gases such as pentane. In a cold pipe the pentane can turn to liquid, collect
in the low places and damage the machines at the far end. The line on this plot, the gas's *phase envelope*, shows when that happens.

#shot(image(
  "img/plot.png",
  alt: "The phase envelope of the gas: pressure against temperature. The dew points rise to the right, turn back at "
    + fixed(warmest(gas), 0)
    + " °C and close over the top at "
    + fixed(gas.cricondenbar.p / 1e5, 0)
    + " bar.",
))

To the right of the line, and above it, it's all gas. Inside it, some of the gas has turned to liquid. The left side, the bubble points, is far
colder than any pipe.

= Build it

#step(
  [Choose the gases and the model],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Methane], #ui[Ethane] and #ui[N-pentane]. For °C and bar, click
    #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Then click #ui[Models], and for the equation choose #ui[Lee–Kesler–Plöcker]. It's made for light gases like these.
  ],
)

#step(
  [Put in a cold drum],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Flash drum] onto the middle of the drawing. Name its vapour outlet `dry`
    and its liquid outlet `drips`. Type −20 for the temperature and 50 for the pressure.
  ],
  see: [One ring is left, at the drum's inlet. Close the form with its #ui[×].],
)

#step(
  [Add the gas],
  [
    Drag #ui[Feed] onto that ring, and let go when it turns blue. Fill in the form as in the picture, and click #ui[Add feed].

    Only 1.4% of this gas is pentane.
  ],
  see: [The bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/gas.png",
    alt: "The New feed form for gas: 10 °C, 100 bar, 1000 kmol/h, 0.94085 methane, 0.04468 ethane and 0.01447 n-pentane.",
  )),
  split: (1fr, 62mm),
)

#step(
  [See what drips out],
  [
    Click #ui[Lay out] above the drawing, then click `drips`. To keep your work, press #key[Ctrl+S].
  ],
  see: [#kmolh(stream(base, "drips"), digits: 0)~kmol/h of the 1,000 has turned to liquid, and most of it is pentane.],
  picture: shot(image(
    "img/drips.png",
    alt: "Results for drips, with its mole fractions of methane, ethane and n-pentane.",
  )),
  split: (1fr, 58mm),
)

#step(
  [Draw the gas's envelope],
  [
    At the bottom of the window, click #ui[Plots] and #ui[New plot…]. Leave it on #ui[Phase envelope], choose `gas`, and click
    #ui[Add plot].
  ],
  see: [It's the plot on the first page. Its warmest point, marked #ui[cricondentherm], is at #fixed(warmest(gas), 0)~°C.],
)

#step(
  [Draw the dry gas's],
  [
    Above the plot, change #ui[Stream] from `gas` to `dry`.
  ],
  see: [The warmest point is now at #fixed(warmest(dry), 0)~°C.],
)

= Why chilling it first works

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    On a winter night, the pipe cools to #fixed(pipe, 0)~°C. Follow the dashed line up. The gas as it comes would drip from about
    #fixed(from, 0) to #fixed(to, 0)~bar, and a pipe often runs at 50.

    Your drum made the gas drip early, in a place where the liquid can be drained off. What's left holds only
    #percent(fraction(base, "dry", "n-pentane"), digits: 1) pentane, and it won't drip again until it's about as cold as the drum was.

    So the pipe can be 15~°C warmer than the drum, with room to spare for a colder night.
  ],
  chart(
    width: 79mm,
    height: 56mm,
    x: (from: -60, to: 20, ticks: (-60, -40, -20, 0, 20), label: [Temperature, °C]),
    y: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Pressure, bar]),
    curves: (
      (points: as-it-comes.filter(p => p.at(0) >= -60), paint: vapour),
      (points: chilled.filter(p => p.at(0) >= -60), paint: liquid),
    ),
    over: at => {
      place(line(start: at(pipe, 0), end: at(pipe, 100), stroke: (paint: ink, thickness: 0.8pt, dash: "dashed")))
      set text(fill: ink)
      words(at(pipe, 9), dx: 1.5mm, dy: -1mm)[Cold pipe]
      set text(fill: vapour)
      words(at(5, 60), dx: 1.5mm, dy: 0mm, box(width: 13mm)[As it comes])
      set text(fill: liquid)
      words(at(-20, 40), dx: -15mm, dy: 0mm, box(width: 13mm, align(right)[Chilled first]))
    },
  ),
)

= Check it by hand

The first drop is nearly all pentane, so follow the pentane alone. *Raoult's law* says when it starts to condense, here for a drop of
pure pentane from an ideal gas:

$ y P = P^"sat" #h(2.5em) "so" #h(2.5em) P = P^"sat" / y $

$y$ is the mole fraction of pentane in the gas, #fixed(y, 5), and $P$ the pressure at which it starts to drip. $P^"sat"$ is the pressure
at which pure pentane boils at the same temperature. *Antoine's equation*, a curve fitted to measurements, gives it:

$ ln P^"sat" = 20.95 - 2607.3 / (T - 32.561) $

$T$ is in kelvins, and $P^"sat"$ comes out in pascals. At #fixed(t-hand, 0)~°C, $T$ is #fixed(t-hand + 273.15, 2).

#comparison(
  (
    [Pentane boils at],
    $e^(20.95 - 2607.3 slash #fixed(t-hand + 273.15 - 32.561, 3)) slash 10^5$,
    [#fixed(p-hand, 3) bar],
    [],
  ),
  (
    [The gas starts to drip at],
    $#fixed(p-hand, 3) slash #fixed(y, 5)$,
    [#fixed(p-hand / y, 1) bar],
    [#fixed(at-temperature(as-it-comes, t-hand).at(0), 1) bar],
  ),
)

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    That's close. But by hand, the gas drips more easily the harder you squeeze it, for ever. The real line turns back, and the
    measurements do the same.

    Above about 50~bar, the gas is packed so tightly that it starts to dissolve pentane, as a liquid would. Raoult's law
    knows nothing of that.
  ],
  chart(
    width: 79mm,
    height: 56mm,
    x: (from: -40, to: 30, ticks: (-40, -20, 0, 20), label: [Temperature, °C]),
    y: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Pressure, bar]),
    curves: ((points: as-it-comes.filter(p => p.at(0) >= -40), paint: vapour),),
    over: at => {
      let (first, ..rest) = by-hand.map(((t, p)) => at(t, p))
      place(curve(stroke: (paint: ink, thickness: 0.8pt, dash: "dashed"), curve.move(first), ..rest.map(p => curve.line(
        p,
      ))))
      for (t, p) in measured {
        let c = at(t, p)
        place(dx: c.at(0) - 0.8mm, dy: c.at(1) - 0.8mm, circle(radius: 0.8mm, fill: white, stroke: 0.7pt + ink))
      }
      set text(fill: ink)
      words(at(12, 28), dx: 2.5mm, dy: 0.5mm)[By hand]
      words(at(-1, 77), dx: -15.5mm, dy: -1.5mm)[Measured]
      set text(fill: vapour)
      words(at(5, 60), dx: 1.5mm, dy: 0mm)[reflux]
    },
  ),
)

= Things to try

Click `drum1` on the drawing, type the new numbers, press #key[Tab] after each and close the form. If the results are then marked
#ui[stale], press #key[F5].

+ Make the drum a piece of the cold pipe: #fixed(pipe, 0)~°C and 95~bar. Is there anything in `drips`?
+ Let the pressure down to 50~bar, and then to 10. What happens?
+ Go back to −20~°C and 50~bar. On the #ui[Simulation] tab, change the equation to #ui[Peng–Robinson], and draw the envelope of `gas` again. Where's its warmest point now?

== Answers

+ No, its flow is 0. The point is above the line.
+ At 50~bar, #kmolh(stream(middle, "drips"), digits: 1)~kmol/h drips out, so letting the pressure down made liquid. At 10~bar it's
  gone again.
+ At #fixed(warmest(other), 0)~°C, where Lee–Kesler–Plöcker has #fixed(warmest(gas), 0) and the measurements about 4. No model is exact, so
  engineers chill the gas a few degrees more than the plot asks for.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The gas and its measured dew points are from Mørch and others, _Fluid Phase Equilib._ 2006, 239, 138. The model is Plöcker, Knapp and
Prausnitz's, with their numbers for each pair of gases. Antoine's constants are ChemSep's, fitted from 10~°C up, so below that they're extrapolated.
