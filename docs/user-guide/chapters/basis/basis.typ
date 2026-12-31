#import "/style.typ": *
#show: chapter.with(
  "basis",
  "Components and models",
  lede: [What's in the plant, and the equations that say how it behaves. Both are in the Simulation tab, and both come before any unit.],
)

=== Components

#shot("/chapters/basis/img/components.png")

Press #keys[Ctrl][Shift][,] for the Simulation tab. Under #ui[Components], type a name, a formula or a CAS number, and tick what you want. The compounds you've chosen stay at the top.

- Tick everything that could be there, including what a reactor makes.
- Leave out what you don't need. Each one makes every solve a little slower.
- If you untick one that a feed or a reaction uses, reflux says where before it takes it out.

=== Choosing a model

The model works out how each mixture boils, condenses and takes up heat. No one model suits everything, and the wrong one gives confident wrong answers, so this is the choice to spend time on.

#table(
  columns: (1fr, 1fr),
  head([What you have], [Start with]),
  [Hydrocarbons, natural gas, refinery streams], [Peng–Robinson],
  [Hydrogen, nitrogen, carbon oxides at high pressure], [Peng–Robinson or Soave–Redlich–Kwong],
  [Alcohols, water, solvents, near atmospheric pressure], [NRTL or UNIQUAC, with an ideal vapour],
  [The same, with no constants for a pair], [UNIFAC, which works from the molecules' groups],
  [Two liquids that don't mix], [NRTL or UNIQUAC fitted to that pair, or UNIFAC-LLE],
  [Alcohols or water with hydrocarbons, under pressure], [CPA or PC-SAFT],
  [Water and steam alone], [IAPWS-95, or IF97, which is faster],
  table.hline(stroke: 0.4pt + rule),
)

#shot("/chapters/basis/img/models.png")

Under #ui[Models], choose the family at the top, then the model in it. The form says which of your compounds and pairs it has no constants for. Rest the pointer on a constant to see where it came from, and click it to type your own.

#note[*Check it against something you know* before you trust it: a boiling point, a published measurement, a plant's own figures. An azeotrope or a second liquid that should be there and isn't is the usual sign of the wrong model.]

=== The models there are

#let listed(title, all) = {
  heading(level: 4, title)
  table(
    columns: (44mm, 1fr),
    ..all.map(m => (ui(m.label), m.note)).flatten(),
  )
}
#listed([Equations of state], app.models.equations)
#listed([Activity coefficients, for a liquid], app.models.liquids)
#listed([An equation of state with a liquid model's mixing], app.models.mixings)
#listed([Water alone], app.models.waters)

=== More than one model

One flowsheet can use several. A column may need NRTL while the gas loop round it needs Peng–Robinson. Press #ui[Add a model for some units…], and choose the units it's for.
