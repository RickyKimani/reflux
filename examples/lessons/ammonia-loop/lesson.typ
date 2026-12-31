#import "../lesson.typ": *

#let of(name) = json("results/" + name + ".json")
#let (base, once, tenth, slow) = ("base", "once", "tenth", "slow").map(of)
#let flow(report, name) = stream(report, name).molar_flow * 3.6
#let gas(report, name, i) = stream(report, name).molar_flows.at(i) * 3.6
#let made(report) = flow(report, "product")
#let (into, returned) = ("mixer1_out1", "splitter1_out11")

// The chart: the product against the share of the gas let out, %.
#let shares = (1, 2, 3, 4, 7, 15, 20, 25, 30, 35, 45, 55, 65, 75, 85)
#let points = (
  shares.map(x => (x, made(of("out" + str(x))))) + ((5, made(base)), (10, made(tenth)), (100, made(once)))
).sorted(key: p => p.at(0))

// The sum by hand, kmol/h of nitrogen.
#let (fresh, conversion, purge) = (25, 0.25, 0.05)
#let entering = fresh / (1 - (1 - purge) * (1 - conversion))
#let reacted = gas(base, into, 0) * conversion

// What the words say of reflux's answers, held to them.
#sure("the product is all liquid", stream(base, "product").vapour_fraction == 0)
#sure("without the loop, about a fifth is left", close-to(made(once) / made(base), 0.2, 0.02))
#sure("the less is let out, the more is made", points.zip(points.slice(1)).all(((a, b)) => a.at(1) > b.at(1)))
#sure(
  "a little nitrogen leaves in the product, so reflux's numbers are a little lower",
  (
    gas(base, "product", 0) > 0 and gas(base, into, 0) < entering and gas(base, into, 0) > 0.95 * entering
  ),
)
#sure("an old catalyst makes more gas go round", flow(slow, into) > flow(base, into))

#show: lesson.with(
  name: "ammonia-loop",
  lede: [Make ammonia, and give the gas that didn't react another chance.],
  version: base.reflux,
  minutes: 20,
)

= What you'll build

Most nitrogen fertiliser starts as ammonia, which is made from nitrogen and hydrogen. Ammonia also breaks back up, so
only some of the gas reacts in one trip through the reactor. Here you'll take the ammonia out and send the rest round again.

#shot(image(
  "img/drawing.png",
  alt: "The finished flowsheet: fresh gas goes through mixer1, reactor1 and drum1. The drum's gas goes to splitter1, which lets some out as purge and sends the rest back to mixer1.",
))

One trip makes #fixed(made(once), 1)~kmol/h of product. With the loop, the same fresh gas makes #fixed(made(base), 1)~kmol/h.

= Build it

#step(
  [Choose the gases],
  [
    On the start page, click #ui[New flowsheet]. Find and tick #ui[Nitrogen], #ui[Hydrogen] and #ui[Ammonia].
    For °C and bar, click #ui[Units of measure] at the left, then #ui[SI, °C, bar]. Keep #ui[Peng–Robinson] as the model.
  ],
)

#step(
  [Write the reaction],
  [
    Click #ui[Reactions] at the left, then #ui[Conversion] under #ui[New reaction]. Type −1 for nitrogen, −3 for
    hydrogen and 2 for ammonia: one nitrogen and three hydrogens make two ammonias.
  ],
  see: [It says #ui[Balanced]. Click #ui[Add], and reflux names the reaction `r1`.],
  picture: shot(image(
    "img/reaction.png",
    alt: "The new reaction: nitrogen −1, hydrogen −3 and ammonia 2. It is balanced.",
  )),
)

#step(
  [Put in the mixer, the reactor and the drum],
  [
    Click #ui[Diagram] in the list at the far left. Drag #ui[Mixer] onto the left part of the drawing, and close its form
    with its #ui[×]. Drag #ui[Conversion reactor] to its right, then #ui[Flash drum] to the right of that, and fill
    in their forms as in the pictures. For each inlet, choose the outlet of the unit before it. Choose `r1` under #ui[Add a reaction].

    The reactor turns a quarter of the nitrogen into ammonia. The drum cools the gas until most of the ammonia is liquid.
  ],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image(
      "img/reactor.png",
      alt: "reactor1's form: the inlet comes from mixer1, r1 converts 0.25 of the nitrogen, and the outlet temperature is 450 °C.",
    )),
    shot(image(
      "img/drum.png",
      alt: "drum1's form: the inlet comes from reactor1, the liquid outlet is named product, and the temperature is 0 °C.",
    )),
  ),
  beside: false,
)

#step(
  [Close the loop],
  [
    Drag #ui[Splitter] above the drum and to its right. For its inlet, choose #ui[drum1’s vapour outlet]. Name
    outlet 2 `purge`, and type 0.05 for it. That lets 5% of the gas out, and leaves 95% to go back.

    Close the form, and click `mixer1` on the drawing. For inlet 1, choose #ui[splitter1’s outlet 1].
  ],
  see: [A line runs from the splitter back to the mixer. Only the mixer's other inlet still has a ring.],
  picture: grid(
    columns: (1fr, 1fr),
    column-gutter: 6mm,
    shot(image(
      "img/splitter.png",
      alt: "splitter1's form: the inlet comes from drum1, outlet 2 is purge, and the split is 0.95 and 0.05.",
    )),
    shot(image("img/mixer.png", alt: "mixer1's form: inlet 1 comes from splitter1, and inlet 2 is not joined yet.")),
  ),
  beside: false,
)

#step(
  [Add the gas],
  [
    Drag #ui[Feed] onto the last ring. Name it `fresh`, and type 25~°C, 200~bar and 100~kmol/h, with 0.25 nitrogen and
    0.75 hydrogen. The gas comes in already squeezed. Click #ui[Add feed].
  ],
  see: [`fresh` and all four units get a green dot, and the bar at the bottom says #ui[Solved].],
)

#step(
  [Read the answer],
  [
    Drag `purge` next to the splitter, and `product` next to the drum. If the results are marked #ui[stale], press #key[F5].
    Then click `product`. To keep your work, press #key[Ctrl+S].
  ],
  see: [There's #fixed(made(base), 1)~kmol/h of product, #percent(gas(base, "product", 2) / made(base)) of it ammonia. The bar at the bottom says #ui[#base.blocks.at(0).residuals.len() passes]:
    reflux went round the loop until its numbers stopped changing.],
  picture: shot(image(
    "img/product.png",
    alt: "Results for product: 0 °C, 200 bar, all liquid, " + fixed(made(base), 3) + " kmol/h.",
  )),
)

= Why the loop makes so much more

#grid(
  columns: (1fr, 92mm),
  column-gutter: 7mm,
  [
    One trip uses a quarter of the nitrogen. Without the loop, the rest is lost. With it, the rest gets another chance, and
    then another.

    The less you let out, the more you make. But a real plant has to let some out. Its fresh gas brings in a little that can't react,
    such as argon from the air, and with no way out that would build up.
  ],
  chart(
    width: 79mm,
    height: 36mm,
    x: (from: 0, to: 100, ticks: (0, 20, 40, 60, 80, 100), label: [Share of the gas let out, %]),
    y: (from: 0, to: 50, ticks: (0, 10, 20, 30, 40, 50), label: [Product, kmol/h]),
    curves: ((points: points, paint: liquid),),
    over: at => {
      spot(at(5, made(base)), ink)
      spot(at(100, made(once)), ink)
      set text(fill: ink)
      words(at(5, made(base)), dx: 3mm, dy: -2mm)[Yours, #fixed(made(base), 1)]
      words(at(100, made(once)), dx: -25mm, dy: -6mm, box(width: 25mm, align(right)[No loop, #fixed(made(once), 1)]))
    },
  ),
)

= Check it by hand

The nitrogen that goes into the reactor, $N$, is the fresh nitrogen, $F$, and what comes back. Of $N$, a share $X$
reacts and the rest leaves the drum as gas. A share $p$ of that is let out:

$ N = F + (1 - p) (1 - X) N #h(2.5em) "so" #h(2.5em) N = F / (1 - (1 - p) (1 - X)) $

#comparison(
  (
    [Nitrogen into the reactor, $N$],
    $25 slash (1 - 0.95 times 0.75)$,
    fixed(entering, 1) + " kmol/h",
    fixed(gas(base, into, 0), 1) + " kmol/h",
  ),
  (
    [Ammonia made, $2 X N$],
    $2 times 0.25 times #fixed(entering, 1)$,
    fixed(2 * conversion * entering, 1) + " kmol/h",
    fixed(2 * reacted, 1) + " kmol/h",
  ),
)

reflux's numbers are a little lower, because a little nitrogen leaves dissolved in the liquid ammonia.

= Things to try

Click a unit on the drawing to open its form again. After typing a number, press #key[Tab], then #key[F5].

+ Switch the loop off: in `splitter1`, type 1 for `purge`. How much product is left?
+ Type 0.1 for `purge`. How much product does the extra 5% cost you?
+ Go back to 0.05. Say the catalyst is old, and the conversion only 0.15. How much product do you lose?

== Answers

+ #fixed(made(once), 1)~kmol/h, about a fifth of what the loop makes.
+ #fixed(made(base) - made(tenth), 1)~kmol/h. Letting out only 1% would make #fixed(made(of("out1")), 1), if real gas were as clean as yours.
+ Only #fixed(made(base) - made(slow), 1)~kmol/h, because the gas goes round more. But the reactor now takes #fixed(flow(slow, into), 0)~kmol/h of gas instead of
  #fixed(flow(base, into), 0), so everything in the loop has to be bigger.

#v(0.6em)
#line(length: 100%, stroke: 0.6pt + rule)
#v(-0.3em)
#set text(size: 8pt, fill: grey)
*Source.* The properties of the gases are ChemSep's, and the model is Peng and Robinson's equation of state.
