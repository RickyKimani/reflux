#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, purer, double, full, moved) = ("base", "purer", "double", "full", "moved").map(of)
#let design(report) = unit(report, "shortcut1").shortcut
#let propane(report, digits: 1) = percent(fraction(report, "top", "propane"), digits: digits)
/// The condenser's heat out or the reboiler's in, kW.
#let heat(report, name, of: "shortcut1") = calc.abs(unit(report, of).energy.find(e => e.name == name).rate) / 1000

// The chart: the stages at each multiple of the least reflux.
#let multiples = (103, 105, 110, 120, 150, 175, 250, 300, 400, 500)
#let points = (
  (base, double, ..multiples.map(m => of("by" + str(m)))).map(r => (design(r).R, design(r).N)).sorted(key: p => p.at(0))
)

// The sums by hand. How much more easily propane boils, at the full column's
// two ends; and the first column's heat of vaporisation of propane, kJ/mol.
#let volatility(stage) = stage.K.at(0) / stage.K.at(1)
#let ends = {
  let all = unit(full, "column1").column.stages
  (all.first(), all.last()).map(s => calc.round(volatility(s), digits: 2))
}
#let mean = calc.round(calc.sqrt(ends.at(0) * ends.at(1)), digits: 2)
#let fewest = calc.ln(99 * 99) / calc.ln(mean)
#let (ratio, latent) = (1.45, 14.67)
#let out = (ratio + 1) * 50 / 3.6 * latent

// What the words say of reflux's answers, held to them.
#sure(
  "the design in the full column's form is 22 stages, the feed on 13, and a ratio of 1.45",
  (
    calc.round(design(base).N) + 1 == 22
      and design(base).feed_stage == 13
      and calc.round(design(base).R, digits: 2) == ratio
  ),
)
#sure("the full column is a little short of 99%, and reaches it with the feed moved", {
  let (first, second) = (full, moved).map(r => fraction(r, "top", "propane"))
  first > 0.98 and first < 0.99 and second >= 0.9895
})
#sure("the shortcut's reboiler is close to the full column's", close-to(
  heat(moved, "reboiler", of: "column1") / heat(base, "reboiler"),
  1,
  0.05,
))
#sure(
  "99.9% takes more stages and hardly more heat",
  (
    design(purer).N > design(base).N and close-to(heat(purer, "reboiler") / heat(base, "reboiler"), 1, 0.02)
  ),
)
#sure(
  "twice the least reflux takes fewer stages and more heat",
  (
    design(double).N < design(base).N and heat(double, "reboiler") > heat(base, "reboiler")
  ),
)
#sure("the least reflux itself is refused", json("results/least.json").error.message.contains("must be above 1"))
#sure("the hand sum takes ChemSep's heat of vaporisation", close-to(
  vaporisation("74-98-6", 300.15, 369.83),
  latent,
  0.02,
))

#show: lesson.with(
  name: "column-design",
  lede: [Say how pure the propane must be, and find out how big a column that takes.],
  version: base.reflux,
  before: [after the first column],
  minutes: 15,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    In "#title-of("first-column")" you were told to use 20 stages and a reflux ratio of 2. Who chose those? This time you do.

    You'll say what you want: 99% of the propane at the top, and 99% of the butane at the bottom. A *shortcut column* then
    works out the stages and the reflux from a few short formulas.

    Its answer is a good first guess. At the end you'll try it in that lesson's full column.
  ],
  shot(image(
    "img/drawing.png",
    alt: "The finished flowsheet: feed1 goes into shortcut1, drawn with dashed stages, and top and bottom come out.",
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
  [Say what you want],
  [
    Click #ui[Diagram] in the list at the far left. Type `shortcut` in #ui[Find a unit], and drag #ui[Shortcut column] onto the
    drawing. Fill in its form as in the picture.

    The *light key* is the compound you want at the top, and the *heavy key* the one you want at the bottom. Under each, type how
    much of it goes to the top: 0.99 of the propane, but only 0.01 of the butane.

    #ui[Reflux over the least] is how far to stay above the smallest reflux that could work. 1.3 means 30% more.
  ],
  see: [Only the feed still has a ring. Close the form with its #ui[×].],
  picture: shot(image(
    "img/shortcut.png",
    alt: "shortcut1's form: products top and bottom; light key propane, 0.99 of it to the distillate; heavy key n-butane, 0.01 of it to the distillate; reflux 1.3 times the least; a total condenser; 10 bar.",
  )),
)

#step(
  [Add the feed],
  [
    Drag #ui[Feed] onto the ring at the column's side. It's the first column's feed: 25~°C, 10~bar, 100~kmol/h, and 0.5 of each
    compound. Click #ui[Add feed].
  ],
  see: [`feed1` and `shortcut1` get a green dot, and the bar at the bottom says #ui[Solved].],
)

#step(
  [Read the design],
  [
    Click #ui[Lay out] to tidy the drawing, then click `shortcut1`. The design is at the right. To keep your work, press
    #key[Ctrl+S].

    #ui[Stages] counts the reboiler but not the condenser. The full column's form counts both, so there it's one more: 22.

    #ui[Feed stage] is already counted that form's way, with the condenser as stage 1.
  ],
  see: [You need #fixed(design(base).N, 0) stages, a reflux ratio of #fixed(design(base).R, 2), and the feed on stage
    #design(base).feed_stage.],
  picture: shot(image(
    "img/results.png",
    alt: "Results for shortcut1: "
      + fixed(heat(base, "condenser"), 2)
      + " kW out of the condenser and "
      + fixed(heat(base, "reboiler"), 2)
      + " kW into the reboiler. The design: "
      + fixed(design(base).N, 3)
      + " stages, at least "
      + fixed(design(base).N_min, 4)
      + "; feed stage "
      + str(design(base).feed_stage)
      + "; reflux ratio "
      + fixed(design(base).R, 4)
      + ", at least "
      + fixed(design(base).R_min, 4)
      + ".",
  )),
  split: (1fr, 68mm),
)

#step(
  [Try it in the full column],
  [
    Click #ui[Help], then #ui[Examples], and open #ui(title-of("first-column")). Click `column1`, and type 22 for #ui[Stages], 13 for
    #ui[Feed]'s stage and 1.45 for #ui[Reflux ratio]. Then click `top`. If its results
    are marked #ui[stale], press #key[F5].

    The propane is #propane(full) pure, a little short of the 99% you asked for. Now type 11 for the feed's stage.
  ],
  see: [`top` is #propane(moved) propane, and the reboiler needs #fixed(heat(moved, "reboiler", of: "column1"), 0)~kW, against the shortcut's
    #fixed(heat(base, "reboiler"), 0). The shortcut got you close, and moving the feed did the rest.],
)

= Why it's a choice

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Each point on the curve is a column that does the job. More stages make a taller column, which costs more to build. More
    reflux means more to boil, so it costs more to run.

    Neither can go below its dashed line. With a reflux ratio of #fixed(design(base).R_min, 2), you'd need endless stages. With
    #fixed(design(base).N_min, 1) stages, you'd have to send everything back and take nothing.
  ],
  chart(
    width: 79mm,
    height: 44mm,
    x: (from: 0, to: 6, ticks: (0, 1, 2, 3, 4, 5, 6), label: [Reflux ratio]),
    y: (from: 0, to: 35, ticks: (0, 10, 20, 30), label: [Stages]),
    curves: ((points: points, paint: liquid),),
    over: at => {
      let limit(a, b) = place(line(start: at(..a), end: at(..b), stroke: (
        paint: ink,
        thickness: 0.8pt,
        dash: "dashed",
      )))
      let (r, n) = (design(base).R_min, design(base).N_min)
      limit((r, 0), (r, 35))
      limit((0, n), (6, n))
      let yours = (design(base).R, design(base).N)
      spot(at(..yours), ink)
      set text(fill: ink)
      words(at(..yours), dx: 2.8mm, dy: -3.2mm)[Yours, #fixed(yours.at(1), 0) stages]
      words(at(6, n), dx: -40mm, dy: 1.4mm, box(width: 40mm, align(right)[Fewest stages, #fixed(n, 1)]))
      words(at(r, 35), dx: 1.5mm, dy: 0.4mm)[Least reflux, #fixed(r, 2)]
    },
  ),
)

= Check it by hand

Take the fewest stages first. *Relative volatility*, $alpha$, says how much more easily propane boils than butane. On one stage,
with $y$ for the vapour and $x$ for the liquid:

$ y_"propane" / y_"butane" = alpha x_"propane" / x_"butane" $

When everything is sent back, the vapour rising from a stage has the same make-up as the liquid falling onto it. So each stage
multiplies propane over butane by $alpha$, and $N$ stages by $alpha^N$. Your feed is half propane, so 99% of each compound means 99 to 1
at the top and 1 to 99 at the bottom:

$ alpha^(N_"min") = 99 times 99 #h(2.5em) N_"min" = ln(99 times 99) / (ln alpha) $

This is *Fenske's equation*. It takes $alpha$ as the same on every stage. In your full column it's #fixed(ends.at(0), 2) at the
top and #fixed(ends.at(1), 2) at the bottom, so use $sqrt(#fixed(ends.at(0), 2) times #fixed(ends.at(1), 2)) = #fixed(mean, 2)$.
The condenser's heat is the first column's sum, #box[$(R + 1) D Delta h_"vap"$].

#comparison(
  (
    [Fewest stages, $N_"min"$],
    $ln(9801) slash ln(#fixed(mean, 2))$,
    fixed(fewest, 1),
    fixed(design(base).N_min, 1),
  ),
  (
    [Condenser],
    $(1.45 + 1) times 50 slash 3.6 times #fixed(latent, 2)$,
    fixed(out, 0) + " kW",
    fixed(heat(base, "condenser"), 0) + " kW",
  ),
)

The stages agree because the shortcut uses Fenske's equation too. The heats differ a little because the hand sum uses ChemSep's heat of
vaporisation, where reflux uses Peng and Robinson's equation. And the full column works $alpha$ out again on every stage, which is
one reason its propane wasn't quite what the shortcut promised.

= Things to try

Go back to your own flowsheet's tab, and click `shortcut1` to open its form. After typing a number, press #key[Tab]. If the results
are then marked #ui[stale], press #key[F5].

+ Ask for 99.9%: type 0.999 and 0.001. What does the extra purity cost?
+ Go back to 0.99 and 0.01, and type 2 for #ui[Reflux over the least]. What do you gain, and what do you pay?
+ Type 1 instead. Why does reflux refuse?

== Answers

+ Stages: #fixed(design(purer).N, 0) instead of #fixed(design(base).N, 0). The reboiler's heat hardly changes, #fixed(heat(purer, "reboiler"), 0)~kW instead of #fixed(heat(base, "reboiler"), 0).
+ Only #fixed(design(double).N, 0) stages, but the reboiler needs #fixed(heat(double, "reboiler"), 0)~kW instead of #fixed(heat(base, "reboiler"), 0).
+ That's the least reflux itself, on the dashed line. No number of stages would be enough.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties are ChemSep's, and the model is Peng and Robinson's equation of state. The shortcut uses Fenske's equation
for the fewest stages, Underwood's for the least reflux, Gilliland's correlation for the stages and Kirkbride's for the feed.
