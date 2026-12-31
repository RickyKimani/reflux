#import "../lesson.typ": *

#let base = json("results/base.json")
#let high = json("results/high.json")
#let low = json("results/low.json")
#let cold = json("results/adiabatic.json")
#let pxy = json("results/pxy.json")
#let propane(report, name) = fraction(report, name, "propane")
#let duty(report) = unit(report, "drum1").energy.first().rate

#let results-of(name) = (
  "Results for " + name + ": " + kmolh(stream(base, name)) + " kmol/h, " + percent(propane(base, name)) + " propane."
)

// What the words say of reflux's answers, held to them.
#sure("nothing boils at 7 bar", stream(high, "gas").molar_flow == 0)
#sure("all of it boils at 3 bar", stream(low, "liquid").molar_flow == 0)
#sure(
  "with no heating, less boils and it's colder",
  (
    stream(cold, "gas").molar_flow < stream(base, "gas").molar_flow and stream(cold, "gas").T < 298.15
  ),
)
#sure("the chart ends where pure propane and butane boil, near 9.5 and 2.4 bar", {
  let ends = pxy.branches.first().points.map(p => p.p / 1e5)
  close-to(calc.max(..ends), 9.5, 0.1) and close-to(calc.min(..ends), 2.4, 0.1)
})

#show: lesson.with(
  name: "first-flash",
  lede: [Split a mixture of propane and butane into a gas and a liquid, and see why the two come out
    different.],
  version: base.reflux,
  before: [no simulator used before],
  minutes: 15,
)

= What you'll build

#grid(
  columns: (1fr, 62mm),
  column-gutter: 8mm,
  [
    Bottled gas is mostly propane and butane. Here an equal mixture of the two arrives as a liquid,
    at 25 °C and 10 bar. You'll let it into a drum held at 5 bar.

    At the lower pressure some of it boils. The gas leaves from the top of the drum and the liquid
    from the bottom. That's called a *flash*, and it's the simplest way there is to separate a
    mixture.

    When you've finished, reflux will tell you that #kmolh(stream(base, "gas"), digits: 0) of every
    100 kmol boil, and that the gas is #percent(propane(base, "gas")) propane.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: feed1 goes into drum1, and gas and liquid come out.")),
)

= Build it

#step(
  [Choose what's in it],
  [
    On the start page, click #ui[New flowsheet]. Type `propane` in the search box and tick
    #ui[Propane] in the list. Then type `n-butane` and tick #ui[N-butane].

    For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar]. Then go back to
    #ui[Components].
  ],
  see: [Your two compounds are listed. reflux has also chosen Peng–Robinson, a method for working out
    how a mixture behaves. It suits gases like these, so leave it.],
  picture: shot(image("img/components.png", alt: "The Components page, with propane and n-butane ticked and listed.")),
  beside: false,
)

#step(
  [Put in the drum],
  [
    Click #ui[Diagram] in the list at the far left. Type `flash` in #ui[Find a unit] and drag
    #ui[Flash drum] onto the drawing.

    A form opens beside it. Name the vapour outlet `gas` and the liquid outlet `liquid`. Then type a
    temperature of `25` and a pressure of `5`.
  ],
  see: [Each small ring marks something reflux still needs. Only the inlet's is left. Close the form with its #ui[×].],
  picture: shot(image(
    "img/drum.png",
    alt: "The drum's form: outlets gas and liquid, 25 °C and 5 bar. Inlet 1 is not joined yet.",
  )),
)

#step(
  [Give it something to separate],
  [
    Empty the #ui[Find a unit] box. Drag #ui[Feed] onto the ring on the drum's left side, and let
    go when the ring turns blue.

    Fill in the form as it's shown here, then click #ui[Add feed].
  ],
  see: [The rings become green dots, and the bar at the bottom says #ui[Solved]. reflux solves as
    soon as it has all it needs.],
  picture: shot(image(
    "img/feed.png",
    alt: "The New feed form: feed1, 25 °C, 10 bar, 100 kmol/h, and 0.5 of each compound.",
  )),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it. Then click #ui[gas] on the drawing. Its results
    are at the right of the window: how much there is, and what it's made of. Click #ui[liquid] to
    compare. To keep your work, press #key[Ctrl+S].
  ],
  see: [Of 100 kmol/h, #kmolh(stream(base, "gas")) leave as gas and #kmolh(stream(base, "liquid"))
    as liquid. The gas is #percent(propane(base, "gas")) propane, the liquid only
    #percent(propane(base, "liquid")). Click the drum too: boiling takes heat, so it needs
    #kilowatts(duty(base)) to stay at 25 °C.],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image("img/gas.png", alt: results-of("gas"))), shot(image("img/liquid.png", alt: results-of("liquid"))),
  ),
  beside: false,
)

= Why it splits

#let curves = pxy.branches.first().points
#let feed = 0.5
#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Propane boils more easily than butane. At 25 °C, pure propane boils at any pressure below
    9.5 bar, but pure butane only below 2.4 bar.

    A mixture boils bit by bit in between. Above the top line in the chart it's all liquid, and
    below the bottom line it's all gas. Between them it's some of each.

    Your drum is on the dashed line, at 5 bar. Its liquid is where that meets the top line, and its
    gas where it meets the bottom one.
  ],
  chart(
    width: 79mm,
    height: 48mm,
    x: (from: 0, to: 100, ticks: (0, 25, 50, 75, 100), label: [Propane in the mixture, mol %]),
    y: (from: 2, to: 10, ticks: (2, 4, 6, 8, 10), label: [Pressure, bar, at 25 °C]),
    curves: (
      (points: curves.map(p => (100 * p.x, p.p / 1e5)), paint: liquid),
      (points: curves.map(p => (100 * p.y, p.p / 1e5)), paint: vapour),
    ),
    over: at => {
      let (l, g) = (100 * propane(base, "liquid"), 100 * propane(base, "gas"))
      let (a, b) = (at(l, 5), at(g, 5))
      place(line(start: a, end: b, stroke: (paint: ink, thickness: 0.8pt, dash: "dashed")))
      spot(a, liquid)
      spot(b, vapour)
      spot(at(100 * feed, 5), ink)
      set text(fill: ink)
      words(at(l, 5), dx: -27mm, dy: -4.5mm, box(width: 25.5mm, align(right)[Liquid, #percent(l / 100)]))
      words(at(g, 5), dx: 2.6mm, dy: 0.6mm)[Gas, #percent(g / 100)]
      words(at(100 * feed, 5), dx: -3.6mm, dy: 2mm)[Feed]
      set text(fill: grey)
      words(at(22, 8), [All liquid])
      words(at(76, 3.2), [All gas])
    },
  ),
)

More of the propane boils than of the butane, so the gas is richer in it. Some butane always goes too,
so one drum can't give you pure propane. A distillation column comes close.

= Check it by hand

// Where pure propane and butane boil at 25 °C, bar, and the drum's pressure.
#let (pp, pb, p) = (9.52, 2.43, 5.0)
#let x = (p - pb) / (pp - pb)
#let y = x * pp / p
#let boiled = (feed - x) / (y - x)

You can get close with *Raoult's law*. In its ideal form, for each compound $i$:

$ y_i P = x_i P_i^"sat" $

$P$ is the drum's pressure, 5 bar. $x_i$ is the compound's mole fraction in the liquid and $y_i$ in the gas.
$P_i^"sat"$ is the pressure at which it boils on its own: at 25 °C, 9.52 bar for propane and 2.43 bar for
butane.

Add propane's equation to butane's. The two $y_i$ add up to 1, which leaves only $x$, propane's $x_i$, to find.

#comparison(
  ([Propane in the liquid, $x$], $5 = 9.52 x + 2.43 (1 - x)$, percent(x), percent(propane(base, "liquid"))),
  ([Propane in the gas, $y$], $5 y = 9.52 x$, percent(y), percent(propane(base, "gas"))),
  (
    [Share that boils],
    $(0.5 - x) slash (y - x)$,
    percent(boiled),
    percent(stream(base, "gas").molar_flow / stream(base, "feed1").molar_flow),
  ),
)

The last sum is how far along the dashed line the feed is, starting from the liquid.

The ideal form takes the gas as ideal, and the two compounds as behaving alike in the liquid. That's
nearly right for this liquid, but less so for the gas at 5 bar. Peng–Robinson allows for both.

= Things to try

Click the drum to open its form again. Guess what each change will do before you make it.

+ Raise the drum's pressure to 7 bar.
+ Lower it to 3 bar.
+ Go back to 5 bar. Change #ui[Temperature] to #ui[Heat added], and type `0`. Now nothing warms the
  drum.

== Answers

+ Nothing boils: the gas stream has a flow of #kmolh(stream(high, "gas"), digits: 0). In the chart,
  half propane at 7 bar is above the top line.
+ All of it boils, and the liquid stream has a flow of #kmolh(stream(low, "liquid"), digits: 0). Now
  you're below the bottom line.
+ The drum cools to #celsius(stream(cold, "gas").T, digits: 1), and only
  #kmolh(stream(cold, "gas")) kmol/h boil. With no heating, the heat for boiling has to come from the
  liquid itself. A gas bottle gets cold in use for the same reason.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Sources.* The boiling pressures of pure propane and butane are from the equations of Lemmon, McLinden
and Wagner (_J. Chem. Eng. Data_ 54, 2009, 3141) and Bücker and Wagner (_J. Phys. Chem. Ref. Data_ 35,
2006, 929), worked out with CoolProp 8.0.0.
