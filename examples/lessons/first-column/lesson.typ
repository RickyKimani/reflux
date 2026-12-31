#import "../lesson.typ": *

#let (base, less, more, high) = ("base", "less", "more", "high").map(n => json("results/" + n + ".json"))
#let drum = json("results/drum.json")
#let propane(report, name, digits: 1) = percent(fraction(report, name, "propane"), digits: digits)
/// The condenser's heat out and the reboiler's in, kW.
#let heat(report, name) = calc.abs(unit(report, "column1").energy.find(e => e.name == name).rate) / 1000
/// The propane in each stage's liquid, %, from the top.
#let stages(report) = unit(report, "column1").column.stages.map(s => 100 * s.x.at(0))
#let points = stages(base).enumerate(start: 1)

// The sums by hand, on ChemSep's fits for the pure compounds: propane's heat
// of vaporisation at 27 °C, kJ/mol, and liquid butane's mean heat capacity
// from 25 to 79 °C, kJ/(mol K).
#let (ratio, distillate, latent, cp) = (2, 50, 14.67, 0.152)
#let rising = (ratio + 1) * distillate
#let out = rising / 3.6 * latent
#let bottoms = calc.round(stream(base, "bottom").T - 273.15)
#let warming = 50 / 3.6 * cp * (bottoms - 25)

// What the words say of reflux's answers, held to them.
#sure("the butane is just as pure as the propane", close-to(
  fraction(base, "bottom", "propane"),
  fraction(base, "top", "n-butane"),
  5e-4,
))
#sure(
  "the hand sums take ChemSep's numbers",
  (
    close-to(vaporisation("74-98-6", 300.15, 369.83), latent, 0.02)
      and close-to(liquid-cp("106-97-8", 298.15, bottoms + 273.15), cp, 5e-4)
  ),
)
#sure("reflux's heats are 1 to 2% higher than the sums", (
  (heat(base, "condenser") / out, heat(base, "reboiler") / (out + warming)).all(r => r > 1.005 and r < 1.025)
))
#sure(
  "a reflux ratio of 1 gives less pure propane for less heat",
  (
    fraction(less, "top", "propane") < fraction(base, "top", "propane")
      and heat(less, "reboiler") < heat(base, "reboiler")
  ),
)
#sure("a reflux ratio of 4 takes over half as much heat again", {
  let more-heat = heat(more, "reboiler") / heat(base, "reboiler")
  more-heat > 1.5 and more-heat < 1.75
})
#sure("fed on stage 5, the propane is less pure", fraction(high, "top", "propane") < fraction(base, "top", "propane"))

#show: lesson.with(
  name: "first-column",
  lede: [Separate propane and butane properly, with many small drums in one tower.],
  version: base.reflux,
  before: [after the first flash drum],
  minutes: 15,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    In the first lesson, a drum split an equal mixture of propane and butane. Its gas was only #propane(drum, "gas", digits: 0)
    propane. You could put that gas through another drum, and then another. A *distillation column* does that in one tower.

    Vapour rises through it and liquid runs down. They meet on one level after another, called *stages*, and each stage
    works like a small drum.

    With the same mixture, this column gives propane that is #propane(base, "top") pure, and butane just as pure.
  ],
  shot(image(
    "img/drawing.png",
    alt: "The finished flowsheet: feed1 goes into the middle of column1, and top and bottom come out.",
  )),
)

= Build it

#step(
  [Choose what's in it],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Propane] and #ui[N-butane]. For °C and bar, click
    #ui[Units of measure] at the left, then #ui[SI, °C, bar]. Keep #ui[Peng–Robinson] as the model.
  ],
)

#step(
  [Put in the column],
  [
    Click #ui[Diagram] in the list at the far left. Type `column` in #ui[Find a unit], and drag #ui[Column] onto the drawing.
    Fill in its form as in the picture, down to the top pressure. The last two rows are the next step.

    The *condenser* at the top turns the vapour into liquid, and the *reboiler* at the bottom boils the liquid. They count as the
    first and last of the 20 stages.
  ],
  see: [Two empty rows appear under #ui[Specifications].],
  picture: shot(image(
    "img/column.png",
    alt: "column1's form: the feed on stage 10, products top and bottom, 20 stages, a total condenser, a partial reboiler and 10 bar. Its specifications are a reflux ratio of 2 and a distillate flow of 50 kmol/h.",
  )),
)

#step(
  [Say how to run it],
  [
    In the first row choose #ui[Reflux ratio], and type 2. In the second choose #ui[Distillate flow], and type 50.

    The distillate is what you take from the top. You want 50~kmol/h, because that's how much propane is in the feed. The rest of the
    liquid from the condenser runs back down the column. That's the *reflux*, the teal arrow in the logo on page 1. A
    ratio of 2 sends back 2~mol for every 1 you take.
  ],
  see: [Only the feed still has a ring. Close the form with its #ui[×].],
)

#step(
  [Add the feed],
  [
    Drag #ui[Feed] onto the ring at the column's side. Fill in its form as in the picture, and click #ui[Add feed].
  ],
  see: [`feed1` and `column1` get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/feed.png",
    alt: "The New feed form for feed1: 25 °C, 10 bar and 100 kmol/h, 0.5 propane and 0.5 n-butane.",
  )),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] to tidy the drawing, then click `top`. Its #ui[Mole fractions] are at the right. Click `bottom`, and
    then `column1`. To keep your work, press #key[Ctrl+S].
  ],
  see: [`top` is #propane(base, "top") propane, and `bottom` only #propane(base, "bottom"). The column needs
    #fixed(heat(base, "reboiler"), 0)~kW of heat at the bottom, and gives out #fixed(heat(base, "condenser"), 0)~kW at the top.],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image(
      "img/top.png",
      alt: "Results for top: "
        + celsius(stream(base, "top").T, digits: 3)
        + ", "
        + kmolh(stream(base, "top"), digits: 0)
        + " kmol/h, mole fractions "
        + fixed(fraction(base, "top", "propane"), 4)
        + " propane and "
        + fixed(fraction(base, "top", "n-butane"), 4)
        + " n-butane.",
    )),
    shot(image(
      "img/unit.png",
      alt: "Results for column1: condenser heat removed "
        + fixed(heat(base, "condenser"), 2)
        + " kW, reboiler heat added "
        + fixed(heat(base, "reboiler"), 2)
        + " kW.",
    )),
  ),
  beside: false,
)

= How it gets so pure

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    On each stage, the vapour from below meets the liquid from above. Some butane condenses out of the vapour, and
    the heat that gives out boils some propane out of the liquid.

    So the vapour gets richer in propane on the way up, and the liquid richer in butane on the way down. Without the
    reflux, the vapour above the feed would have no liquid to meet.
  ],
  chart(
    width: 79mm,
    height: 42mm,
    x: (from: 1, to: 20, ticks: (1, 5, 10, 15, 20), label: [Stage, counted from the top]),
    y: (from: 0, to: 100, ticks: (0, 25, 50, 75, 100), label: [Propane in the stage's liquid, mol %]),
    curves: ((points: points, paint: liquid),),
    over: at => {
      for i in (0, 9, 19) { spot(at(..points.at(i)), ink) }
      set text(fill: ink)
      words(at(..points.at(0)), dx: -0.5mm, dy: 3.6mm)[Top, #fixed(points.at(0).at(1), 1)]
      words(at(..points.at(9)), dx: 2.5mm, dy: -4mm)[Feed's stage, #fixed(points.at(9).at(1), 0)]
      words(at(..points.at(19)), dx: -26mm, dy: -5.5mm, box(width: 26mm, align(
        right,
      )[Bottom, #fixed(points.at(19).at(1), 1)]))
    },
  ),
)

= Check it by hand

All the vapour that reaches the condenser, $V$, turns to liquid. Part is taken as the distillate, $D$, and part goes back as the
reflux, $L$. The reflux ratio is $R = L slash D$, so:

$ V = L + D = (R + 1) D #h(2.5em) Q_"top" = V Delta h_"vap" $

$Delta h_"vap"$ is the heat that a mole of propane gives out as it condenses, #box[#fixed(latent, 2) kJ/mol] at 27~°C. The
reboiler has to supply all of that, and also warm the butane, $B$, from 25~°C to #bottoms~°C. Its heat capacity,
$c_p$, is #box[#fixed(cp, 3) kJ/(mol K)]:

$ Q_"bottom" = Q_"top" + B c_p (T_"bottom" - T_"feed") $

#comparison(
  (
    [Condenser, $Q_"top"$],
    $3 times 50 slash 3.6 times #fixed(latent, 2)$,
    fixed(out, 0) + " kW",
    fixed(heat(base, "condenser"), 0) + " kW",
  ),
  (
    [Reboiler, $Q_"bottom"$],
    $#fixed(out, 0) + 50 slash 3.6 times #fixed(cp, 3) times #(bottoms - 25)$,
    fixed(out + warming, 0) + " kW",
    fixed(heat(base, "reboiler"), 0) + " kW",
  ),
)

Dividing by 3.6 turns kmol/h into mol/s. reflux's numbers are 1 to 2% higher, because it works the
heats out from Peng and Robinson's equation, where the sum uses ChemSep's fits to each pure compound's data.

= Things to try

Click the column to open its form again. After typing a number, press #key[Tab]. If the results are then marked #ui[stale],
press #key[F5].

+ Type 1 for the reflux ratio. What happens to the propane, and to the heat?
+ Type 4. Is it worth it?
+ Go back to 2, and put the feed on stage 5. Why is the propane less pure?

== Answers

+ The propane falls to #propane(less, "top"). The reboiler needs #fixed(heat(less, "reboiler"), 0)~kW instead of #fixed(heat(base, "reboiler"), 0).
+ It's #propane(more, "top") pure, but the reboiler needs #fixed(heat(more, "reboiler"), 0)~kW, over half as much again. It depends on what purer propane is worth.
+ It falls to #propane(high, "top"). Your feed is half propane, and stage 5’s liquid was #fixed(points.at(4).at(1), 0)%. A feed belongs where the liquid is most like it.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties are ChemSep's, the heat of vaporisation and heat capacity in the hand sum among them. The model is Peng and Robinson's equation of state.
