#import "../lesson.typ": *

#let base = json("results/base.json")
#let five = json("results/five.json")
#let pressure = json("results/pressure.json")
#let all = json("results/all.json")
#let begins = json("results/begins.json")
#let heat = json("results/heat.json")
/// What leaves the heater: its temperature, °C, and how much of it is steam.
#let out(report) = stream(report, "boiling")
#let leaves(report, digits: 1) = celsius(out(report).T, digits: digits)
#let steam(report) = percent(out(report).vapour_fraction, digits: 0)
/// The heater's heat, kW.
#let kw(report) = unit(report, "heater1").energy.at(0).rate / 1000
/// Water's enthalpy at 1 bar, kJ/kg, just before it boils and once it's all steam.
#let hl = json("results/liquid.json").per_kg.h / 1000
#let hv = json("results/steam.json").per_kg.h / 1000

// The sums by hand, on the numbers a reader has.
#let (flow, tin, tboil, cp, q) = (100, 20, 99.6, 4.19, 40)
#let latent = calc.round(hv, digits: 1) - calc.round(hl, digits: 1)
#let warming = flow * cp * (tboil - tin) / 3600
#let left = q - calc.round(warming, digits: 2)
#let share = left * 3600 / (flow * latent)

// What the words say of reflux's answers, held to them.
#sure("water boils at 99.6 °C at 1 bar", calc.round(out(base).T - 273.15, digits: 1) == tboil)
#sure(
  "4.19 kJ/(kg K) is its heat capacity up to there",
  calc.round(kw(begins) * 3600 / (flow * (tboil - tin)), digits: 2) == cp,
)
#sure("about half the water boils", close-to(out(base).vapour_fraction, 0.5, 0.05))
#sure("at 5 kW it's all still liquid", out(five).vapour_fraction == 0 and out(five).T < out(base).T)
#sure(
  "at 2 bar it boils hotter, and less of it boils",
  (
    out(pressure).T > out(base).T and out(pressure).vapour_fraction < out(base).vapour_fraction
  ),
)
#sure(
  "the chart's corners are where boiling begins and ends",
  (
    kw(begins) > 9.26 and kw(begins) < 9.27 and kw(all) > 71.97 and kw(all) < 71.98
  ),
)

#show: lesson.with(
  name: "boiling-water",
  lede: [Put heat into water, and see why its temperature stops rising when it boils, though the heat keeps
    going in.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    A kettle comes to the boil in a few minutes, but would take much longer to boil dry. Here the water flows
    through a heater instead. 100~kg/h goes in at 20~°C, and you give it 40~kW of heat.

    When you've finished, reflux will tell you that it leaves at #leaves(base), with #steam(base) of it turned
    to steam.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: cold goes into heater1, and boiling comes out.")),
)

= Build it

#step(
  [Choose water, and its own model],
  [
    On the start page, click #ui[New flowsheet]. Type `water` in the search box and tick #ui[Water] in
    the list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Now click #ui[Models], and #ui[Water] along the top.
  ],
  see: [The box beside #ui[Auto-solve] says #ui[IAPWS-95]. That's the international reference for the
    properties of water and steam.],
)

#step(
  [Put in the heater],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Heater or cooler] onto the drawing. In its
    form, name the outlet `boiling`.

    Under #ui[Settings], change #ui[Outlet temperature] to #ui[Heat added], and type 40 for 40~kW.
  ],
  see: [One ring is left, for the inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/heater.png",
    alt: "The heater's form: the outlet is named boiling, and the heat added is 40 kW.",
  )),
)

#step(
  [Add the cold water],
  [
    Drag #ui[Feed] onto the ring on the heater's left side, and let go when the ring turns blue. Fill in the
    form as in the picture, choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].
  ],
  see: [`cold` and `heater1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image("img/cold.png", alt: "The New feed form for cold: 20 °C, 1 bar and 100 kg/h of water.")),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click #ui[boiling] on the drawing. To keep your
    work, press #key[Ctrl+S].
  ],
  see: [The stream leaves at #leaves(base). Its vapour fraction is
    #fixed(out(base).vapour_fraction, 2), so #steam(base) of it is steam and the rest is still water.],
  picture: shot(image(
    "img/boiling.png",
    alt: "Results for boiling: " + leaves(base) + ", with " + steam(base) + " of it steam.",
  )),
)

= Why it stops at #leaves(base)

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    At first, heat makes the water warmer. At #leaves(base) it starts to boil. From then on the heat turns
    water into steam, and the temperature stays the same until the last of the water has gone.

    Your heater is about halfway along the flat part, so about half the water has boiled.

    Water boils at 100~°C at normal sea-level air pressure, which is 1.013~bar. Yours is at 1~bar, a
    little less, so it boils just below 100~°C.
  ],
  chart(
    width: 79mm,
    height: 52mm,
    x: (from: 0, to: 80, ticks: (0, 20, 40, 60, 80), label: [Heat added, kW]),
    y: (from: 0, to: 250, ticks: (0, 50, 100, 150, 200, 250), label: [Temperature leaving, °C]),
    curves: (
      (points: heat.points.map(p => (p.inputs.at(0) / 1000, p.outputs.at(0).value)), paint: liquid),
    ),
    over: at => {
      let p = at(q, out(base).T - 273.15)
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: -14mm, dy: 3mm, box(width: 28mm, align(center)[Your heater]))
      set text(fill: grey)
      words(at(8, 45), dx: 1.5mm, dy: -1mm)[Water warms]
      words(at(q, 100), dx: -14mm, dy: -6.5mm, box(width: 28mm, align(center)[Water boils]))
      words(at(76, 175), dx: -31mm, dy: -1mm, box(width: 28mm, align(right)[Steam warms]))
    },
  ),
)

#pagebreak()

= Check it by hand

The heat you add does two jobs. It warms the water to its boiling point, then it boils some of it. At a steady
flow and constant pressure, the *energy balance* of the heater is

$ Q = dot(m) c_p (T_"boil" - T_"in") + x dot(m) Delta h_"vap" $

$Q$ is the heat added and $dot(m)$ the mass flow. $c_p$ is the heat capacity of liquid water, taken here as
constant at #cp kJ/(kg K). $x$ is the share that boils, and $Delta h_"vap"$ the *heat of vaporisation*: what it
takes to turn a kilogram of boiling water into steam.

You can look that last one up in reflux. Click #ui[Tools], then #ui[Steam table]. Choose #ui[Pressure, P] and
type #box[`1 bar`], choose #ui[Vapour fraction, x] and type `0`, and click #ui[Calculate]. Then do the same with
`1`.

#block(above: 1.2em, below: 1.2em, grid(
  columns: (1fr, 1fr),
  column-gutter: 6mm,
  shot(image(
    "img/steam0.png",
    alt: "The steam table at 1 bar and a vapour fraction of 0: the enthalpy is " + fixed(hl, 1) + " kJ/kg.",
  )),
  shot(image(
    "img/steam1.png",
    alt: "The steam table at 1 bar and a vapour fraction of 1: the enthalpy is " + fixed(hv, 1) + " kJ/kg.",
  )),
))

The two enthalpies differ by $#fixed(hv, 1) - #fixed(hl, 1) = #fixed(latent, 1)$ kJ/kg, which is
$Delta h_"vap"$. Dividing by 3600 turns kJ per hour into kW.

#comparison(
  (
    [Heat to reach the boil],
    $100 times #cp times (#tboil - 20) slash 3600$,
    fixed(warming, 2) + " kW",
    fixed(kw(begins), 2) + " kW",
  ),
  ([Heat left for boiling], $40 - #fixed(warming, 2)$, fixed(left, 2) + " kW", fixed(q - kw(begins), 2) + " kW"),
  (
    [Share that boils, $x$],
    $#fixed(left, 2) times 3600 slash (100 times #fixed(latent, 1))$,
    fixed(100 * share, 1) + "%",
    percent(out(base).vapour_fraction, digits: 1),
  ),
)

= Things to try

Click #ui[Diagram] in the list to go back to the drawing, then #ui[heater1] to open its form again.

+ Lower the heat from 40~kW to 5~kW. Does the water still boil?
+ Go back to 40~kW. Then click #ui[cold], raise its pressure to 2~bar, and click #ui[Apply]. What happens to the
  boiling point?
+ Put the pressure back to 1~bar. How much heat boils all the water? In the heater's form, change #ui[Heat added]
  to #ui[Outlet vapour fraction] and type 1. The heat is then in the results at the right. Try 0 as well.

== Answers

+ No. It leaves at #leaves(five), all of it still liquid. It would need #fixed(kw(begins), 2)~kW to reach the boil.
+ It rises to #leaves(pressure). Water boils hotter under pressure, which is why a pressure cooker cooks faster.
  Only #steam(pressure) boils now, because more of the heat goes into warming the water.
+ #fixed(kw(all), 1)~kW boils all of it. With 0, the water has only just reached the boil, and that takes
  #fixed(kw(begins), 2)~kW. So boiling the water away takes nearly
  #(
    ("one", "two", "three", "four", "five", "six", "seven", "eight").at(
      calc.ceil((kw(all) - kw(begins)) / kw(begins)) - 1,
    )
  )
  times as much heat as bringing it to the boil.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of water and steam are IAPWS-95’s, as the International Association for the
Properties of Water and Steam publishes it (IAPWS R6-95(2018)), worked out by reflux.
