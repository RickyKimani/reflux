#import "../lesson.typ": *

#let base = json("results/base.json")
#let near = json("results/near.json")
#let same = json("results/same.json")
/// The heat exchanged, kW, the exchanger's UA, W/K, and a stream's
/// temperature in °C as a number.
#let kw(report) = unit(report, "exchanger1").exchanger.duty / 1000
#let ua(report) = unit(report, "exchanger1").exchanger.UA
#let deg(report, name) = stream(report, name).T - 273.15
#let curves = unit(base, "exchanger1").exchanger.curves

// The sums by hand, on the numbers a reader has: kg/h, °C, kJ/(kg K).
#let (hot, cold, hot-in, hot-out, cold-in) = (1000, 2000, 90, 40, 20)
#let cp = calc.round(json("results/water.json").per_kg.cp / 1000, digits: 2)
#let heat = calc.round(hot * cp * (hot-in - hot-out) / 3600, digits: 2)
#let cold-out = cold-in + heat * 3600 / (cold * cp)
#let both = (hot * hot-in + cold * cold-in) / (hot + cold)

// What the words say of reflux's answers, held to them.
#sure("asked for 15 °C, it says the temperatures cross, at 288.15 K and 293.15 K", {
  let said = json("results/colder.json").error.message
  said.contains("temperatures cross") and said.contains("288.15 K") and said.contains("293.15 K")
})
#sure("cocurrent, 40 °C crosses again", json("results/cocurrent.json").error.message.contains("temperatures cross"))
#sure(
  "cocurrent, 44 °C works, just above what mixing them gives",
  (
    same.status == "solved" and both < 44 and deg(same, "warmed") < 44 and close-to(both, 44, 1)
  ),
)
#sure("the fresh water ends up warmer than the waste water that leaves", deg(base, "warmed") > deg(base, "cooled"))

#show: lesson.with(
  name: "heat-exchanger",
  lede: [Use hot water you're throwing away to warm the fresh water you need, and find out how cool the hot
    water can get.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    A factory throws away 1000~kg of water an hour at 90~°C. It also needs 2000~kg of warm water an hour, and
    its fresh water arrives at 20~°C. In a heat exchanger, the two flow on either side of a metal wall. Heat
    goes through the wall, but the water doesn't mix.

    When you've finished, reflux will tell you that cooling the waste water to 40~°C warms the fresh water to
    #celsius(stream(base, "warmed").T, digits: 1). That saves #fixed(kw(base), 0)~kW of heating.
  ],
  shot(image(
    "img/drawing.png",
    alt: "The finished flowsheet: waste and fresh go into exchanger1, and cooled and warmed come out.",
  )),
)

= Build it

#step(
  [Choose water, and its own model],
  [
    On the start page, click #ui[New flowsheet]. Type `water` in the search box and tick #ui[Water] in
    the list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Now click #ui[Models], and #ui[Water] along the top.
  ],
  see: [The box beside #ui[Auto-solve] says #ui[IAPWS-95]. That's a very accurate model made for water alone.],
)

#step(
  [Put in the heat exchanger],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Heat exchanger] onto the drawing. In its form,
    name the hot outlet `cooled` and the cold outlet `warmed`.

    Under #ui[Settings], type 40 for the hot outlet temperature. Leave #ui[Flow] at #ui[Countercurrent], which
    means that the two streams run in opposite directions.
  ],
  see: [Two rings are left, for the inlets. Close the form with its #ui[×].],
  picture: shot(image(
    "img/exchanger.png",
    alt: "The heat exchanger's form: the outlets are named cooled and warmed, the hot outlet temperature is 40 °C and the flow is countercurrent.",
  )),
)

#step(
  [Add the waste water and the fresh water],
  [
    Drag #ui[Feed] onto the ring on the exchanger's left side, and let go when the ring turns blue. The form's
    title should say #ui[to exchanger1’s hot inlet]. Fill it in for `waste`, choosing #ui[kg/h] beside the flow,
    and click #ui[Add feed]. Then do the same for `fresh` on the ring at the bottom, which is the cold inlet.
  ],
  see: [`waste`, `fresh` and `exchanger1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image(
      "img/waste.png",
      alt: "The New feed form for waste: 90 °C, 1 bar and 1000 kg/h of water, to the hot inlet.",
    )),
    shot(image(
      "img/fresh.png",
      alt: "The New feed form for fresh: 20 °C, 1 bar and 2000 kg/h of water, to the cold inlet.",
    )),
  ),
  beside: false,
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click #ui[exchanger1]. To keep your work, press
    #key[Ctrl+S].
  ],
  see: [#fixed(kw(base), 2)~kW goes from the waste water to the fresh, which leaves at
    #celsius(stream(base, "warmed").T, digits: 2).],
  picture: shot(image(
    "img/answer.png",
    alt: "Results for exchanger1: heat exchanged "
      + fixed(kw(base), 3)
      + " kW, with the temperature and pressure of all four streams.",
  )),
)

= Why the hot water can't get colder than 20 °C

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Heat only flows from hot to cold. So everywhere along the wall, the waste water has to be hotter than the
    fresh water on the other side.

    The waste water leaves where the fresh water comes in, at 20~°C. However big the exchanger is, that's as
    cool as the waste water could ever get.

    The fresh water leaves where the waste water is hottest. That's how it ends up warmer than the waste
    water that leaves.

    To see this chart in reflux, click #ui[Plot: exchanger1 profile] in the results.
  ],
  chart(
    width: 79mm,
    height: 56mm,
    x: (from: 0, to: 60, ticks: (0, 20, 40, 60), label: [Heat the waste water has given up, kW]),
    y: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Temperature, °C]),
    curves: (
      (points: curves.map(p => (p.duty / 1000, p.T_hot - 273.15)), paint: vapour),
      (points: curves.map(p => (p.duty / 1000, p.T_cold - 273.15)), paint: liquid),
    ),
    over: at => {
      let q = kw(base)
      spot(at(0, deg(base, "waste")), vapour)
      spot(at(q, deg(base, "cooled")), vapour)
      spot(at(q, deg(base, "fresh")), liquid)
      spot(at(0, deg(base, "warmed")), liquid)
      set text(fill: ink)
      words(at(24, 78), dy: -3mm)[Waste water, cooling #sym.arrow.r]
      words(at(12, 27), dy: -1mm)[#sym.arrow.l Fresh water, warming]
    },
  ),
)

#pagebreak()

= Check it by hand

If no heat escapes to the room, the heat the waste water loses is the heat the fresh water gains. When a
liquid's heat capacity is taken as constant, that heat is

$ Q = dot(m)_"hot" c_p (T_"hot, in" - T_"hot, out") = dot(m)_"cold" c_p (T_"cold, out" - T_"cold, in") $

$Q$ is the heat exchanged, $dot(m)$ each stream's mass flow, $T$ its temperature coming in or going out, and
$c_p$ water's heat capacity, about #box[#cp kJ/(kg K)]. Dividing by 3600 turns #box[kg/h] into #box[kg/s], so the
heat comes out in kW.

The left side gives the heat. Put that into the right side, and you get the temperature the fresh water leaves
at.

#comparison(
  (
    [Heat exchanged],
    $1000 times #cp times (90 - 40) slash 3600$,
    fixed(heat, 2) + " kW",
    fixed(kw(base), 2) + " kW",
  ),
  (
    [Fresh water leaves at],
    $20 + #fixed(heat, 2) times 3600 slash (2000 times #cp)$,
    fixed(cold-out, 2) + " °C",
    fixed(deg(base, "warmed"), 2) + " °C",
  ),
)

The small gap is there because $c_p$ isn't quite constant. It's a little higher for the hot water than for the
cold.

= Things to try

Click #ui[exchanger1] on the drawing to open its form again. After typing a number, press #key[Tab]. If the
results are then marked #ui[stale], press #key[F5].

+ Get more out of the waste water: type 22 for the hot outlet temperature. How much more heat do you get? Look
  at #ui[UA] in the results too. It tells you how big the exchanger has to be.
+ Now ask for 15~°C, colder than the fresh water. What does reflux say?
+ Go back to 40~°C, and change #ui[Flow] to #ui[Cocurrent], so that both streams run in the same direction. Why
  doesn't that work? What's the lowest temperature that could?

== Answers

+ The heat goes up to #fixed(kw(near), 1)~kW, which is #fixed(100 * (kw(near) / kw(base) - 1), 0)% more. But UA goes
  from #fixed(ua(base), 0) to #fixed(ua(near), 0)~W/K. UA is the wall's area times how easily heat gets through each
  square metre of it. If that stays the same, you'd need about #fixed(ua(near) / ua(base), 1)~times the area. The
  closer the two temperatures get, the slower the heat flows.
+ The exchanger's dot turns red, and reflux says that the temperatures cross. That means the
  waste water would have to be colder than the fresh water beside it. The message is in kelvins: 288.15~K is the 15~°C you asked for, and 293.15~K is the fresh water's 20~°C.
+ Now both streams leave at the same end. The waste water would leave at 40~°C beside fresh water at
  #fixed(deg(base, "warmed"), 0)~°C, so the temperatures cross again. The best the two could do is to leave at the same
  temperature, just as if you'd mixed them:
  $(1000 times 90 + 2000 times 20) slash 3000 = #fixed(both, 1)$~°C. Type 44 and it works, with the fresh water
  leaving at #celsius(stream(same, "warmed").T, digits: 1).

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of water are IAPWS-95’s, as the International Association for the Properties of Water and
Steam publishes it (IAPWS R6-95(2018)), worked out by reflux.
