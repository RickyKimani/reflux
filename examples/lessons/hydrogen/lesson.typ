#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, cool, steam, alone) = ("base", "cool", "steam", "alone").map(of)
#let index(report, name) = report.components.position(c => c.name == name)
/// A gas in a stream, kmol/h.
#let much(report, name, gas) = stream(report, name).molar_flows.at(index(report, gas)) * 3.6
/// The part of the carbon monoxide that's used up.
#let used(report) = 1 - much(report, "shifted", "carbon monoxide") / much(report, "gas", "carbon monoxide")

// The chart: the same part at each temperature, in °C and %.
#let points = (
  json("results/heat.json").points.map(p => (p.inputs.at(0) - 273.15, 100 * (1 - p.outputs.at(0).value * 3.6 / 50)))
)

// The sum by hand. The heat of the reaction and its K at 25 °C are the ones the Reactions page shows,
// worked out here from each gas alone at 25 °C: as many are made as used, so the pressure doesn't count.
#let kelvin = 623.15
#let r = 8.3145
#let changes(of) = {
  let gas(name) = of(stream(json("results/gases.json"), name + " at 25"))
  gas("carbon dioxide") + gas("hydrogen") - gas("carbon monoxide") - gas("water")
}
#let heat = calc.round(-changes(s => s.H))
#let k-cold = calc.round(calc.exp(-changes(s => s.H - 298.15 * s.S) / 8.31446261815324 / 298.15) / 100) * 100
#let thousands(x) = {
  let n = str(calc.round(x))
  n.slice(0, -3) + "," + n.slice(-3)
}
#let ln-k = calc.ln(k-cold) - heat / r * (1 / 298.15 - 1 / kelvin)
#let k-hand = calc.round(calc.exp(ln-k), digits: 1)
#let root = calc.round(calc.sqrt(k-hand), digits: 2)
#let x-hand = calc.round(root / (1 + root), digits: 3)
#let k-reflux = {
  let y = gas => fraction(base, "shifted", gas)
  y("carbon dioxide") * y("hydrogen") / (y("carbon monoxide") * y("water"))
}
#let k-moe = calc.exp(4577.8 / kelvin - 4.33)

// What the words say of reflux's answers, held to them.
#sure("a cooler reactor makes more hydrogen", points.zip(points.slice(1)).all(((a, b)) => a.at(1) > b.at(1)))
#sure("reflux's K is a little higher than the sum's", k-reflux > k-hand and k-reflux < 1.2 * k-hand)
#sure("extra steam uses more of the carbon monoxide", used(steam) > used(base))
#sure(
  "uncooled, the reactor gets hot and stops sooner",
  stream(alone, "shifted").T > 623.15 and used(alone) < used(base),
)

#show: lesson.with(
  name: "hydrogen",
  lede: [Let carbon monoxide take the oxygen from steam, and find out why the reaction stops part-way.],
  version: base.reflux,
  before: [after the flame],
  minutes: 15,
)

= What you'll build

Factories that make hydrogen from natural gas or coal end up with carbon monoxide as well. They mix it with steam and send it through
one more reactor. There the carbon monoxide takes the oxygen from the steam, and hydrogen is left:

$ "CO" + "H"_2"O" arrows.rl "CO"_2 + "H"_2 $

#align(center, box(width: 58%, shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: gas goes into reactor1 and leaves as shifted.",
))))

It's called the *water–gas shift*. The two arrows mean that it runs both ways, so some carbon monoxide is always left. At 350~°C,
#percent(used(base), digits: 0) of it is used up.

= Build it

#step(
  [Choose the gases],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Carbon monoxide], #ui[Water], #ui[Carbon dioxide] and #ui[Hydrogen].
    For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar]. Keep #ui[Peng–Robinson] as the model.
  ],
)

#step(
  [Write the reaction],
  [
    Click #ui[Reactions] at the left, then #ui[Equilibrium] under #ui[New reaction]. Type the numbers in the picture: −1 for the two
    gases that get used up, and 1 for the two that get made.
  ],
  see: [It says #ui[Balanced]. Note $Delta H$ and $K$ for the sum later, and click #ui[Add]. reflux names the reaction `r1`.],
  picture: shot(image(
    "img/reaction.png",
    alt: "The new reaction: carbon monoxide −1, water −1, carbon dioxide 1 and hydrogen 1. It is balanced; its heat at 25 °C is −"
      + fixed(heat / 1000, 3)
      + " kJ/mol and its K "
      + str(k-cold)
      + ".",
  )),
)

#step(
  [Put in the reactor],
  [
    Click #ui[Diagram] in the list at the far left, and drag #ui[Equilibrium reactor] onto the middle of the drawing. It's further
    down the list. In its form:
    - name the outlet `shifted`
    - leave `r1` ticked
    - under #ui[Settings], choose #ui[Outlet temperature] and type 350.
  ],
  see: [One ring is left, at the reactor's inlet. Close the form with its #ui[×].],
  picture: shot(image(
    "img/reactor.png",
    alt: "reactor1's form: the outlet is shifted, r1 is ticked, and the outlet temperature is 350 °C.",
  )),
  split: (1fr, 66mm),
)

#step(
  [Add the gas],
  [
    Drag #ui[Feed] onto that ring, and let go when it turns blue. Fill in the form as in the picture, and click #ui[Add feed]. It's half
    carbon monoxide and half steam, so there's just enough steam for all of it.
  ],
  see: [The bar at the bottom says #ui[Solved].],
  picture: shot(image(
    "img/gas.png",
    alt: "The New feed form for gas: 350 °C, 1 bar, 100 kmol/h, 0.5 carbon monoxide and 0.5 water.",
  )),
  split: (1fr, 52mm),
)

#step(
  [Read the answer],
  [
    Click #ui[Lay out] above the drawing, then click `shifted`. To keep your work, press #key[Ctrl+S].
  ],
  see: [The gas is #percent(fraction(base, "shifted", "hydrogen"), digits: 0) hydrogen, and #percent(fraction(base, "shifted", "carbon monoxide"), digits: 0) of it is still carbon monoxide.],
  picture: shot(image(
    "img/shifted.png",
    alt: "Results for shifted, with its mole fractions of carbon monoxide, water, carbon dioxide and hydrogen.",
  )),
  split: (1fr, 48mm),
)

= Why it stops part-way

#grid(
  columns: (1fr, 84mm),
  column-gutter: 7mm,
  [
    At first there's only carbon monoxide and steam, and hydrogen is made fast. As it builds up, more and more of it turns back. When
    both go equally fast, nothing changes any more. That's *equilibrium*.

    The reaction gives out heat. The hotter the gas already is, the more it runs backwards, so a cool reactor makes more hydrogen.

    But a cool reaction is slow. reflux's equilibrium reactor doesn't say how long it takes, only where it ends.
  ],
  chart(
    width: 71mm,
    height: 44mm,
    x: (from: 100, to: 900, ticks: (100, 300, 500, 700, 900), label: [Temperature in the reactor, °C]),
    y: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Carbon monoxide used up, %]),
    curves: ((points: points, paint: liquid),),
    over: at => {
      let p = at(350, 100 * used(base))
      let q = at(stream(alone, "shifted").T - 273.15, 100 * used(alone))
      spot(p, ink)
      spot(q, ink)
      set text(fill: ink)
      words(p, dx: 2.5mm, dy: -4mm)[Yours, #percent(used(base), digits: 0)]
      words(q, dx: 2.5mm, dy: -4mm)[Not cooled]
    },
  ),
)

= Check it by hand

At equilibrium, the gases settle at a fixed ratio, the *equilibrium constant* $K$. For this reaction, in an ideal gas:

$
  K = (y_("CO"_2) y_("H"_2)) / (y_"CO" y_("H"_2"O")) = (x / (1 - x))^2 #h(2.5em) "so" #h(2.5em) x = sqrt(K) / (1 + sqrt(K))
$

Each $y$ is a mole fraction in the gas that leaves, and $x$ is the part of the carbon monoxide that's used up. The second form holds
because you put in as much steam as carbon monoxide.

$K$ changes with temperature. *Van ’t Hoff's equation* takes it from 25~°C, where you saw it in step 2, to the reactor's 350:

$ ln K = ln K_298 - (Delta H) / R (1 / T - 1 / 298.15) $

$Delta H$ is the heat of the reaction, #box[−#thousands(heat) J/mol], $R$ the gas constant, #box[8.3145 J/(mol K)], and $T$ the temperature in kelvins, #fixed(kelvin, 2).
The equation follows from the laws of thermodynamics, as long as $Delta H$ stays the same at every temperature. It nearly does.

#comparison(
  (
    [$ln K$],
    $ln #k-cold + #heat / 8.3145 (1 / #fixed(kelvin, 2) - 1 / 298.15)$,
    fixed(ln-k, 2),
    fixed(calc.ln(k-reflux), 2),
  ),
  ([$K$], $e^#fixed(ln-k, 2)$, fixed(k-hand, 1), fixed(k-reflux, 1)),
  (
    [Used up, $x$],
    $#fixed(root, 2) slash (1 + #fixed(root, 2))$,
    percent(x-hand, digits: 0),
    percent(used(base), digits: 0),
  ),
  (
    [Hydrogen made],
    $50 times #fixed(x-hand, 3)$,
    fixed(50 * x-hand, 1) + " kmol/h",
    fixed(much(base, "shifted", "hydrogen"), 1) + " kmol/h",
  ),
)

reflux lets $Delta H$ change with temperature, so its $K$ is a little higher. A formula that engineers use for these reactors,
Moe's, gives #fixed(k-moe, 1).

= Things to try

Click `reactor1` or `gas` on the drawing to open its form. After typing a feed's numbers, click #ui[Apply]. After typing a unit's, press
#key[Tab] and close its form. If the results are then marked #ui[stale], press #key[F5].

+ Cool the reactor to 200~°C. How much hydrogen do you get now?
+ Go back to 350~°C, and give `gas` 0.25 carbon monoxide and 0.75 steam. How much of the carbon monoxide is used up?
+ Go back to half and half, and change #ui[Outlet temperature] to #ui[Adiabatic], so that no heat gets out. How hot does it get?

== Answers

+ #fixed(much(cool, "shifted", "hydrogen"), 0)~kmol/h, out of the 50 that you could get at most.
+ #percent(used(steam), digits: 0). Extra steam pushes the reaction forwards, so factories always use more than they need.
+ #box[#fixed(stream(alone, "shifted").T - 273.15, 0) °C], and only #percent(used(alone), digits: 0) is used up. The reaction heats itself until it stops. So factories often use two reactors with a
  cooler in between: a hot, fast one that does most of the work, and a cool one that finishes it.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of the gases are ChemSep's, and the model is Peng and Robinson's equation of state. Moe's formula,
#box[#show math.equation: set text(size: 8pt)
  $K = e^(4577.8 slash T - 4.33)$], is from _Chem. Eng. Prog._ 1962, 58, 33.
