#import "../lesson.typ": *

#let base = json("results/base.json")
#let half = json("results/half.json")
#let twice = json("results/twice.json")
#let motor = json("results/motor.json")
#let perfect = json("results/perfect.json")
#let pr = json("results/pr.json")
#let curve-points = json("results/efficiency.json").points
/// The pump's power, kW, and how much the water warms, °C.
#let kw(report) = unit(report, "pump1").energy.at(0).rate / 1000
#let warms(report) = stream(report, "pumped").T - stream(report, "supply").T
#let density(report) = {
  let s = stream(report, "supply")
  s.mass_flow / s.volume_flow
}

// The sums by hand, on the numbers a reader has: kg/h, kPa, kg/m3, kJ/(kg K).
// Not named rho: in an equation that would print the number for the symbol.
#let (flow, dp, dens, grav, height, eff) = (10000, 200, 998.2, 9.81, 20, 0.7)
#let cp = calc.round(json("results/water.json").per_kg.cp / 1000, digits: 2)
#let lift = dens * grav * height / 1000 // kPa
#let ideal = calc.round(flow * dp / (3600 * dens), digits: 4)
#let power = calc.round(ideal / eff, digits: 4)
#let warming = (power - ideal) * 3600 / (flow * cp)
#let most = 1 * eff * dens * 3600 / flow // the pressure 1 kW can give, kPa

// What the words say of reflux's answers, held to them.
#sure("water's density is 998.2 kg/m³ at 20 °C", calc.round(density(base), digits: 1) == dens)
#sure("Peng–Robinson makes it too light, and the pump too big", density(pr) < density(base) and kw(pr) > kw(base))
#sure(
  "squeezing water warms it even in a perfect pump, by what the sum by hand is short",
  (
    warms(perfect) > 0 and close-to(warms(base) - warming, warms(perfect), 0.001)
  ),
)
#sure("twice the height takes twice the power", close-to(kw(twice), 2 * kw(base), 0.01))
#sure("the pressure worked out for 1 kW takes 1 kW", close-to(kw(motor), 1, 0.005))

#show: lesson.with(
  name: "pumping-water",
  lede: [Work out how much power it takes to lift water to a tank, and where the rest of the pump's power
    goes.],
  version: base.reflux,
  minutes: 10,
)

= What you'll build

#grid(
  columns: (1fr, 66mm),
  column-gutter: 8mm,
  [
    An open tank stands 20~m above the ground, and a pump fills it with 10~000~kg of water an hour. That's
    about 10~m³.

    When you've finished, reflux will tell you that the pump takes #fixed(kw(base), 2)~kW, less than most
    kettles use. The water gets only #fixed(warms(base), 2)~°C warmer.
  ],
  shot(image("img/drawing.png", alt: "The finished flowsheet: supply goes into pump1, and pumped comes out.")),
)

= First, turn the height into pressure

reflux's pump works with pressures, not heights. To push water up to a height $H$, the pump has to raise its
pressure by

$ Delta P = rho g H $

$rho$ is water's density, #dens kg/m³ at 20~°C, and $g$ is gravity, #grav m/s². For 20~m,
#box[$#dens times #grav times 20$] is about #fixed(lift, 0)~000~Pa, or #fixed(lift / 100, 2)~bar. Round it up to 2~bar. The
little extra helps push the water through the pipe.

= Build it

#step(
  [Choose water, and its own model],
  [
    On the start page, click #ui[New flowsheet]. Type `water` in the search box and tick #ui[Water] in
    the list. For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar].

    Now click #ui[Models], and #ui[Water] along the top.
  ],
  see: [The box beside #ui[Auto-solve] says #ui[IAPWS-95]. The model matters here. Peng–Robinson, which reflux
    starts with, makes water #fixed(100 * (1 - density(pr) / density(base)), 0)% too light, and your pump would
    seem to need #fixed(100 * (kw(pr) / kw(base) - 1), 0)% more power.],
)

#step(
  [Put in the pump],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Pump] onto the drawing. In its form, name the
    outlet `pumped`.

    Under #ui[Settings], change #ui[Outlet pressure] to #ui[Pressure rise], and type 2 for 2~bar. For the
    efficiency, type 0.7. That's 70%.
  ],
  see: [One ring is left, for the inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/pump.png",
    alt: "The pump's form: the outlet is named pumped, the pressure rise is 2 bar and the efficiency 0.7.",
  )),
)

#step(
  [Add the water],
  [
    Drag #ui[Feed] onto the ring on the pump's left side, and let go when the ring turns blue. Fill in the form
    as in the picture, choosing #ui[kg/h] beside the flow. Then click #ui[Add feed].
  ],
  see: [`supply` and `pump1` each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: shot(image("img/supply.png", alt: "The New feed form for supply: 20 °C, 1 bar and 10000 kg/h of water.")),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it. Click #ui[pump1] to see its power, then #ui[pumped] to
    see the water that leaves. To keep your work, press #key[Ctrl+S].
  ],
  see: [The pump takes #fixed(kw(base), 2)~kW. The water leaves at 3~bar and
    #celsius(stream(base, "pumped").T, digits: 2).],
  picture: stack(
    spacing: 3mm,
    shot(image("img/power.png", alt: "Results for pump1: power used, " + fixed(kw(base), 3) + " kW.")),
    shot(image(
      "img/pumped.png",
      alt: "Results for pumped: " + celsius(stream(base, "pumped").T, digits: 3) + " and 3 bar.",
    )),
  ),
)

= Why it takes #fixed(kw(base), 2) kW

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    Raising the water's pressure takes #fixed(kw(perfect), 2)~kW, however good the pump is. That's the grey line
    in the chart.

    A real pump needs more, because friction and stirring inside it use some of its
    power. The less efficient the pump, the
    more it wastes.

    The wasted power ends up as heat in the water. But there's so much water to share it that you'd hardly
    notice.
  ],
  chart(
    width: 79mm,
    height: 50mm,
    x: (from: 30, to: 100, ticks: (40, 60, 80, 100), label: [Efficiency of the pump, %]),
    y: (from: 0, to: 2, ticks: (0, 0.5, 1, 1.5, 2), label: [Power, kW]),
    curves: (
      (points: ((30, kw(perfect)), (100, kw(perfect))), paint: grey),
      (points: curve-points.map(p => (100 * p.inputs.at(0), p.outputs.at(0).value / 1000)), paint: liquid),
    ),
    over: at => {
      let p = at(100 * eff, kw(base))
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: 1mm, dy: -5.5mm)[Your pump, #fixed(kw(base), 2) kW]
      set text(fill: grey)
      words(at(33, 0.85), dy: -1.5mm)[Wasted as heat]
      words(at(33, 0.3), dy: -1.5mm)[What the water needs]
    },
  ),
)

#pagebreak()

= Check it by hand

A liquid's density hardly changes in a pump, so you can take it as constant. The power is then

$ W = (dot(m) Delta P) / (rho eta) $

$W$ is the pump's power, $dot(m)$ the mass flow, $Delta P$ the rise in pressure, $rho$ the density and $eta$ the
efficiency. With the flow in kg/s and the pressure in kPa, the power comes out in kW. Dividing by 3600 turns
kg/h into #box[kg/s], and 2~bar is 200~kPa.

What the pump wastes warms the water. Divide it by the flow and by water's heat capacity, #box[$c_p = #cp$ kJ/(kg K)],
to get how much.

#comparison(
  (
    [Power the water needs],
    $10 thin 000 times 200 slash (3600 times #dens)$,
    fixed(ideal, 4) + " kW",
    fixed(kw(perfect), 4) + " kW",
  ),
  ([Power the pump takes], $#fixed(ideal, 4) slash 0.7$, fixed(power, 4) + " kW", fixed(kw(base), 4) + " kW"),
  (
    [Rise in temperature],
    $(#fixed(power, 4) - #fixed(ideal, 4)) times 3600 slash (10 thin 000 times #cp)$,
    fixed(warming, 4) + " °C",
    fixed(warms(base), 4) + " °C",
  ),
)

reflux's rise is #fixed(warms(base) - warming, 3)~°C more. That's because squeezing water warms it very slightly
too, even in a perfect pump.

= Things to try

Click #ui[pump1] on the drawing to open its form again.

+ An old, worn pump might manage only 50%. Type 0.5 for the efficiency. What happens to the power?
+ Go back to 0.7. What if the tank were twice as high, at 40~m? Type 4 for the
  pressure rise.
+ Suppose the motor can give the pump only 1~kW. How high could it lift this much water at 70%? Work out the
  pressure rise first, then try it.

== Answers

+ It goes up to #fixed(kw(half), 2)~kW. Now half the power is wasted.
+ It takes #fixed(kw(twice), 2)~kW. Twice the height needs twice the power.
+ $Delta P = 1 times 0.7 times #dens times 3600 slash 10 thin 000 = #fixed(most, 0)$~kPa, or
  #fixed(most / 100, 2)~bar. With that, reflux gives #fixed(kw(motor), 2)~kW. The height is
  $H = Delta P slash (rho g) = #fixed(most * 1000 / (dens * grav), 1)$~m, a little less in practice, because of
  friction in the pipe.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of water are IAPWS-95’s, as the International Association for the Properties of Water and
Steam publishes it (IAPWS R6-95(2018)), worked out by reflux.
