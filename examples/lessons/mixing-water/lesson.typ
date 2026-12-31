#import "../lesson.typ": *

#let base = json("results/base.json")
#let equal = json("results/equal.json")
#let forty = json("results/forty.json")
#let steam = json("results/steam.json")
#let share = json("results/share.json")
/// Water's enthalpy, kJ/kg, and heat capacity, kJ/(kg K), at 1 bar.
#let water(t) = json("results/water" + str(t) + ".json").per_kg
#let h(t) = water(t).h / 1000
#let cp(t) = fixed(water(t).cp / 1000, 2)
#let warm(report, digits: 1) = celsius(stream(report, "warm").T, digits: digits)
#let kgh(report, name) = fixed(stream(report, name).mass_flow * 3600, 0) + " kg/h"

// The two feeds, as the lesson gives them.
#let (mh, th, mc, tc) = (100, 80, 200, 15)
#let mix = (mh * th + mc * tc) / (mh + mc)

// What the words say of reflux's answers, held to them.
#sure("the sum by hand agrees to about a hundredth of a degree", {
  let gap = calc.abs(stream(base, "warm").T - 273.15 - mix)
  gap > 0.005 and gap < 0.015
})
#sure("equal flows leave halfway between the two", close-to(stream(equal, "warm").T - 273.15, (th + tc) / 2, 0.1))
#sure(
  "a tenth of the flow, as steam, makes a warmer mix, at 45 °C",
  (
    stream(steam, "hot").vapour_fraction == 1
      and stream(steam, "warm").T > stream(base, "warm").T
      and calc.round(stream(steam, "warm").T - 273.15) == 45
  ),
)

#show: lesson.with(
  name: "mixing-water",
  lede: [Join two streams of water, work out how warm the mix will be, and see why steam heats so much
    better than hot water.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    A mixer tap joins hot and cold water into one warm stream. Here 100~kg/h of hot water at 80~°C meets
    200~kg/h of cold water at 15~°C. Together that's about 5~litres a minute.

    When you've finished, reflux will tell you that the mix leaves at #warm(base). That's well below
    halfway, because there's twice as much cold water as hot.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: hot and cold go into mixer1, and warm comes out.")),
)

= Build it

#step(
  [Choose water, and a model made for it],
  [
    On the start page, click #ui[New flowsheet]. Type `water` in the search box and tick #ui[Water] in
    the list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Now click #ui[Models], and #ui[Water] along the top.
  ],
  see: [The formulation is IAPWS-95, the international reference for the properties of water and steam. It's
    much more accurate for water than Peng–Robinson, which reflux starts with.],
  picture: shot(image("img/model.png", alt: "The Models page, with Water chosen and the formulation IAPWS-95.")),
  beside: false,
)

#step(
  [Put in the mixer],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Mixer] onto the drawing. In its form, name
    the outlet `warm`.

    Leave the pressure empty. The mix then takes the lowest pressure of what comes in.
  ],
  see: [Two rings are left, one for each inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/mixer.png",
    alt: "The mixer's form: the outlet is named warm, and neither inlet is joined yet.",
  )),
)

#step(
  [Add the hot and cold water],
  [
    Drag #ui[Feed] onto the upper ring on the mixer's left side, and let go when the ring turns blue. Fill in
    the form for `hot`, choosing #ui[kg/h] beside the flow, and click #ui[Add feed]. Then do the same for
    `cold` on the ring that's left.
  ],
  see: [`hot`, `cold` and `mixer1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image("img/hot.png", alt: "The New feed form for hot: 80 °C, 1 bar and 100 kg/h of water.")),
    shot(image("img/cold.png", alt: "The New feed form for cold: 15 °C, 1 bar and 200 kg/h of water.")),
  ),
  beside: false,
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click #ui[warm] on the drawing. To keep your work,
    press #key[Ctrl+S].
  ],
  see: [#kgh(base, "warm") of water leaves at #warm(base).],
  picture: shot(image("img/warm.png", alt: "Results for warm: " + kgh(base, "warm") + " at " + warm(base) + ".")),
)

= Why it's #warm(base)

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    The hot water cools down and the cold water warms up, until both are at the same temperature. The heat
    that one loses, the other gains.

    A third of the mix is hot water. So the mix ends up a third of the way from 15~°C to 80~°C.

    The line in the chart shows every other mix of the two. More hot water moves you to the right, and up.
  ],
  chart(
    width: 79mm,
    height: 46mm,
    x: (from: 0, to: 100, ticks: (0, 25, 50, 75, 100), label: [Hot water in the mix, % by mass]),
    y: (from: 0, to: 80, ticks: (0, 20, 40, 60, 80), label: [Temperature of the mix, °C]),
    curves: (
      (points: share.points.map(p => (100 * p.outputs.at(0).value, p.outputs.at(1).value)), paint: liquid),
    ),
    over: at => {
      let p = at(100 * mh / (mh + mc), stream(base, "warm").T - 273.15)
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: 2.4mm, dy: 0.8mm)[Your mix, #warm(base)]
    },
  ),
)

#pagebreak()

= Check it by hand

Nothing heats or cools the mixer from outside, so the energy that goes in must come out. This is the
*energy balance* of a steady mixer with no heat loss:

$ dot(m)_"hot" h_"hot" + dot(m)_"cold" h_"cold" = (dot(m)_"hot" + dot(m)_"cold") h_"warm" $

$dot(m)$ is a stream's mass flow, and $h$ its enthalpy, the energy each kilogram carries. If water's heat
capacity $c_p$ is taken as constant, $h$ rises by $c_p$ for every degree. Then $c_p$ cancels, and the
temperature $T$ of the mix is an average, weighted by the flows:

$ T_"warm" = (dot(m)_"hot" T_"hot" + dot(m)_"cold" T_"cold") / (dot(m)_"hot" + dot(m)_"cold") $

#comparison(
  ([Flow of the mix], $100 + 200$, fixed(mh + mc, 0) + " kg/h", kgh(base, "warm")),
  (
    [Temperature of the mix],
    $(100 times 80 + 200 times 15) slash 300$,
    fixed(mix, 2) + " °C",
    warm(base, digits: 2),
  ),
)

They agree to about a hundredth of a degree. The small gap is there because $c_p$ isn't quite constant:
it's #cp(15) kJ/(kg K) at 15 °C, #cp(40) at 40 °C and #cp(80) at 80 °C. IAPWS-95 allows for that.

= Things to try

Click #ui[hot] on the drawing to open its form, make the change, and click #ui[Apply].

+ Use as much hot water as cold, 200 kg/h.
+ How much hot water do you need for a mix at 40 °C? Work it out from the last equation, then try it.
+ Change the hot water to steam at 110 °C, but only 10 kg/h of it. Will the mix be warmer or colder than
  before?

== Answers

#let flow = mc * (40 - tc) / (th - 40)
#let gives(t) = calc.round(h(t) - h(45))
+ It leaves at #warm(equal), halfway between the two.
+ $dot(m)_"hot" = 200 times (40 - 15) slash (80 - 40) = #fixed(flow, 0)$~kg/h. With that, reflux gives #warm(forty).
+ Warmer: #warm(steam), with a tenth of the flow. Steam gives up a great deal of heat as it condenses. Here
  each kilogram gives #gives(110) kJ on its way to 45 °C, but a kilogram of water at 80 °C only
  #gives(80) kJ. That's one reason factories heat with steam.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of water and steam are IAPWS-95’s, as the International Association for the
Properties of Water and Steam publishes it (IAPWS R6-95(2018)), worked out by reflux.
