#import "/style.typ": *
#show: chapter.with(
  "specifications",
  "Specifications",
  lede: [Units take what they're given and tell you what comes out. A specification turns that round: say what should come out, and reflux finds what to give.],
)
#let part = "chapters/specifications"
#let base = report(part)
#let dry = base.specs.first()

=== Set one up

#beside(shot("/chapters/specifications/img/form.png"), split: (1fr, 74mm))[
  This gas should leave with 2% propane. How cold must the cooler make it?

  + Press #ui[+] beside #ui[Specifications] in the tree. You can also press #ui[↔] beside any number on a unit's form, and choose to vary that.
  + *Vary* one number you've given: here, the cooler's outlet temperature.
  + *Between* a least and a most. The number in the file now must be between them, because the search starts there.
  + *Until* something is what you want. The arrow beside the field picks a stream or a unit, then what to read of it.
  + Press #key[F5].

  It found #celsius(dry.value, digits: 1). The file keeps the −20 °C you typed, as the place to start.
]
#sure("the spec is met", close-to(dry.lhs, 0.02, 1e-6))

=== What you can ask for

#table(
  columns: (46mm, 1fr),
  head([Type], [What it is]),
  raw("sales_gas.T"), [A stream's temperature. #raw(".P") is its pressure.],
  raw("sales_gas.F"), [Its flow, in moles.],
  raw("sales_gas.n[propane]"), [One compound's flow in it.],
  raw("sales_gas.y[propane]"), [One compound's mole fraction in it.],
  raw("sales_gas.vf"), [Its vapour fraction.],
  raw("sales_gas.h"), [Its enthalpy, for each mole.],
  raw("heater1.duty"), [A unit's heat. A pump's, a compressor's and a turbine's power is #raw(".work").],
  table.hline(stroke: 0.4pt + rule),
)

You can put them together, such as #raw("liquid.n[propane] / gas.n[propane] = 0.8"). A number needs its unit: #raw("sales_gas.T = 240 K").

Any number you've typed on a form can be varied, with a few exceptions that say why. A feed's mole fractions can't, because they must go on adding up to 1. Give the feed by molar flows, and each of those can.

=== Several at once

Add as many as you like, each varying something of its own. They're solved together, along with any recycle. Two that both vary the same number, or that ask for things that can't both be true, have no answer.

=== In the file

#from-file(part, starts: ("[spec.",))

#problems(part, title: [If it isn't met], (
  reach: [It tried the whole range, and says how near it came. Widen the range, vary something else, or ask for less.],
  outside: [Change the number on the unit's form to one inside the range, or widen the range.],
  units: [Give the number its unit: #raw("240 K").],
))
