#import "../lesson.typ": *

#let base = json("results/base.json")
#let double = json("results/double.json")
#let hot = json("results/hot.json")
#let split = json("results/equilibrium.json")
#let flame(report) = stream(report, "flame").T - 273.15

// The chart: the flame's temperature against the air, both as the study has them.
#let points = json("results/air.json").points.map(p => (p.inputs.at(0) * 3.6, p.outputs.at(0).value))

// The sum by hand, from each gas alone at a few temperatures and next to no pressure. The heat
// of burning is the one the Reactions page shows, kJ/mol; the heat capacities, J/(mol K), are
// averages from 25 to 2,000 °C, and at 25 °C, from 24 to 26.
#let gases = json("results/gases.json")
#let enthalpy(gas, t) = stream(gases, gas + " at " + str(t)).H
#let burning = calc.round(
  (enthalpy("methane", 25) + 2 * enthalpy("oxygen", 25) - enthalpy("carbon dioxide", 25) - 2 * enthalpy("water", 25))
    / 1000,
  digits: 2,
)
#let mean(gas, digits) = calc.round((enthalpy(gas, 2000) - enthalpy(gas, 25)) / 1975, digits: digits)
#let (cp-co2, cp-steam, cp-o2, cp-n2) = (
  mean("carbon dioxide", 0),
  mean("water", 0),
  mean("oxygen", 0),
  mean("nitrogen", 1),
)
#let each = cp-co2 + 2 * cp-steam + 0.1 * cp-o2 + 7.9 * cp-n2
#let by-hand = 25 + burning * 1000 / each
// The same with each gas's heat capacity at 25 °C.
#let cold(gas) = (enthalpy(gas, 26) - enthalpy(gas, 24)) / 2
#let cold-each = cold("carbon dioxide") + 2 * cold("water") + 0.1 * cold("oxygen") + 7.9 * cold("nitrogen")
#let thousands(x) = {
  let n = str(calc.round(x))
  if n.len() > 3 { n.slice(0, -3) + "," + n.slice(-3) } else { n }
}

// What the words say of reflux's answers, held to them.
#sure(
  "all the methane burns, and the oxygen left is what the sum says",
  (
    stream(base, "flame").molar_flows.at(0) == 0 and close-to(stream(base, "flame").molar_flows.at(1) * 3.6, 0.1, 1e-9)
  ),
)
#sure(
  "at equilibrium the flame is cooler",
  flame(split) < flame(base) and close-to(unit(split, "reactor1").energy.at(0).rate, 0, 0.01),
)
#sure("more air, a cooler flame", points.slice(1).zip(points.slice(2)).all(((a, b)) => a.at(1) > b.at(1)))
#sure("twice the air is nearly twice the gas to warm", {
  let ratio = stream(double, "flame").molar_flow / stream(base, "flame").molar_flow
  ratio > 1.8 and ratio < 2
})
#sure(
  "with 9 kmol/h of air it's refused, for want of oxygen",
  (
    json("results/short.json").error.message.contains("needs more Oxygen")
  ),
)

#show: lesson.with(
  name: "flame",
  lede: [Burn natural gas in air, and see how hot it can get.],
  version: base.reflux,
  minutes: 15,
)

= What you'll build

Natural gas is mostly methane. Here you'll mix methane with air and burn it, in the first of these lessons where one
substance turns into another.

#shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: fuel and air go into mixer1, then reactor1, and leave as flame.",
))

If all the heat stays in the gas, the flame reaches #box[#thousands(flame(base)) °C].

= Build it

#step(
  [Choose the gases],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Methane], #ui[Oxygen], #ui[Nitrogen], #ui[Carbon dioxide] and
    #ui[Water]: what burns, the air it burns in, and what it turns into. For °C and bar, click #ui[Units of measure]
    at the left, then #ui[SI, °C, bar]. Keep #ui[Peng–Robinson] as the model.
  ],
)

#step(
  [Write the reaction],
  [
    Click #ui[Reactions] at the left, then #ui[Conversion] under #ui[New reaction]. Type the numbers in the picture.
    What gets used up is below zero, and what gets made is above. Leave nitrogen empty, because it doesn't burn.

    Each methane needs two oxygens, and makes one carbon dioxide and two waters.
  ],
  see: [It says #ui[Balanced]: every atom that goes in comes out. Click #ui[Add], and reflux names the reaction `r1`.],
  picture: shot(image(
    "img/reaction.png",
    alt: "The new reaction: methane −1, oxygen −2, carbon dioxide 1 and water 2. It is balanced, and its heat at 25 °C is −"
      + fixed(burning, 2)
      + " kJ/mol.",
  )),
)

#step(
  [Put in a mixer and a burner],
  [
    Click #ui[Diagram] in the list at the far left. Drag #ui[Mixer] onto the left part of the drawing, and close its form with
    its #ui[×].

    Then drag #ui[Conversion reactor] to its right. It's further down the list. In its form:
    - for the inlet, choose #ui[mixer1’s outlet]
    - name the outlet `flame`
    - in #ui[Add a reaction…], choose #ui[r1]
    - type 1 for the conversion, so that all the methane burns
    - under #ui[Settings], choose #ui[Adiabatic], which means that no heat gets out.
  ],
  see: [Two rings are left, on the left of `mixer1`. Close the form.],
  picture: shot(image(
    "img/reactor.png",
    alt: "reactor1's form: the inlet is mixer1_out1, the outlet is flame, r1 converts all of the methane, and the reactor is adiabatic.",
  )),
)

#step(
  [Add the fuel and the air],
  [
    Drag #ui[Feed] onto one of the rings, and let go when it turns blue. Fill in the form for `fuel` and click
    #ui[Add feed]. Then do the same for `air` on the other ring. Air is about 21% oxygen and 79% nitrogen.
  ],
  see: [`fuel`, `air` and both units each get a green dot, and the bar at the bottom says #ui[Solved].],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image("img/fuel.png", alt: "The New feed form for fuel: 25 °C, 1 bar and 1 kmol/h of methane.")),
    shot(image(
      "img/air.png",
      alt: "The New feed form for air: 25 °C, 1 bar and 10 kmol/h, 0.21 oxygen and 0.79 nitrogen.",
    )),
  ),
  beside: false,
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing to tidy it, then click #ui[flame] on the drawing. To keep your work, press
    #key[Ctrl+S].
  ],
  see: [The flame is at #box[#thousands(flame(base)) °C].],
  picture: shot(image("img/flame.png", alt: "Results for flame: " + fixed(flame(base), 1) + " °C at 1 bar.")),
)

= Why more air makes a cooler flame

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    The methane gives out the same heat however much air there is. That heat has to warm everything that leaves, and
    most of that is nitrogen, which doesn't burn.

    More air is more gas to warm, so each part of it gets less.

    A real flame is cooler than this. When it's this hot, some of the carbon dioxide and steam splits up again. Allowing for that,
    reflux gives #box[#thousands(flame(split)) °C]. A real flame also gives out heat as light.
  ],
  chart(
    width: 79mm,
    height: 45mm,
    x: (from: 8, to: 40, ticks: (10, 15, 20, 25, 30, 35, 40), label: [Air for 1 kmol/h of methane, kmol/h]),
    y: (from: 0, to: 2500, ticks: (0, 500, 1000, 1500, 2000, 2500), label: [Temperature of the flame, °C]),
    curves: ((points: points, paint: vapour),),
    over: at => {
      let p = at(10, flame(base))
      spot(p, ink)
      set text(fill: ink)
      words(p, dx: 3mm, dy: -2.5mm)[Yours, #thousands(flame(base)) °C]
    },
  ),
)

= Check it by hand

No heat gets out, so all the heat of burning goes into warming the gases that leave. Written out for one mole of methane:

$
  -Delta H = (T_"flame" - T_"in") sum_i n_i c_(p,i) #h(2.5em) "so" #h(2.5em) T_"flame" = T_"in" + (-Delta H) / (sum_i n_i c_(p,i))
$

$Delta H$ is the heat of the reaction at 25~°C, #box[−#burning kJ/mol], which you saw in step 2. $T_"in"$ is the 25~°C that both feeds
come in at, $n_i$ the moles of each gas that leaves, and $c_(p,i)$ its heat capacity, the heat that warms one mole by
one degree. A gas's heat capacity grows as it gets hotter, so these are averages from 25 to #box[2,000 °C]:

#comparison(
  (
    [Oxygen left over],
    $10 times 0.21 - 2$,
    "0.10 mol",
    fixed(stream(base, "flame").molar_flows.at(1) * 3.6, 2) + " mol",
  ),
  (
    [Heat for each degree],
    $1 times #cp-co2 + 2 times #cp-steam + 0.1 times #cp-o2 + 7.9 times #cp-n2$,
    fixed(each, 0) + " J",
    [],
  ),
  (
    [The flame, $T_"flame"$],
    $25 + #fixed(burning * 1000, 0) slash #fixed(each, 0)$,
    thousands(by-hand) + " °C",
    thousands(flame(base)) + " °C",
  ),
)

The four gases are carbon dioxide, steam, oxygen and nitrogen, in that order. With their heat capacities at 25~°C instead, the
sum gives about #box[#thousands(calc.round((25 + burning * 1000 / cold-each) / 100) * 100) °C], far too hot.

= Things to try

Click `air` on the drawing to open its form again. After changing a number, click #ui[Apply]. If the results are then marked
#ui[stale], press #key[F5].

+ Double the air, to 20~kmol/h. How hot is the flame now?
+ Go back to 10~kmol/h, and warm the air to 300~°C before it burns. How much hotter is the flame?
+ Go back to 25~°C, and give it only 9~kmol/h of air. What does reflux say?

== Answers

+ #box[#thousands(flame(double)) °C]. There's nearly twice as much gas to warm with the same heat.
+ #box[#thousands(flame(hot)) °C], or #fixed(flame(hot) - flame(base), 0)~°C hotter. Furnaces often warm their air with their own waste gas, to save fuel.
+ It refuses. 9~kmol/h of air brings 1.89~kmol/h of oxygen, and the methane needs 2. In real life some of the fuel can
  end up half burned, as carbon monoxide, which is poisonous.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of the gases are ChemSep's, and the model is Peng and Robinson's equation of state. ChemSep's heat
capacities for oxygen and nitrogen are fitted up to 1,227~°C, so above that they're extrapolated.
