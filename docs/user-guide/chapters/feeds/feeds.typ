#import "/style.typ": *
#show: chapter.with(
  "feeds",
  "Feeds",
  lede: [What comes into the plant: how hot, how much, and of what. Every flowsheet needs at least one.],
)

#beside(shot("/chapters/feeds/img/form.png"), split: (1fr, 70mm))[
  Drag #ui[Feed], at the top of the palette, onto a unit's open inlet. Dropped on empty ground it waits there until you join it.

  Fill in the form, and press #ui[Add feed]. To change one later, click it. #ui[Apply] writes what you changed.

  *Its state* takes two things. Choose which under #ui[Given by]:

  #table(
    columns: (1fr,),
    ..app.states.map(s => s.label),
  )

  A vapour fraction of 0 is a liquid about to boil, and 1 is a vapour about to condense. reflux finds the rest.
]

=== How much, and of what

Choose how you want to say it under #ui[Composition]:

#table(
  columns: (39mm, 1fr),
  head([Composition], [What to type]),
  ui[Mole fractions], [A total #ui[Flow], and each component's share of the moles. They add up to 1.],
  ui[Mass fractions], [A total flow, and each one's share of the mass.],
  ui[Molar flows], [Each component's own flow, such as 100 kmol/h. The total is their sum.],
  ui[Mass flows], [The same, by mass.],
  table.hline(stroke: 0.4pt + rule),
)

The flow can be molar, such as #raw("100 kmol/h"), or by mass, such as #raw("10 t/h"). If your numbers come rounded and don't quite add up to 1, use flows instead: they need no sum.

=== In the file

#from-file("chapters/start", starts: ("[feed.",))

=== If it's refused

- *The fractions don't sum to 1.* The form shows the sum. Correct it, or switch to flows.
- *It has no vapour fraction like that.* Above its critical point a mixture doesn't boil. Give the temperature and the pressure.
- *A pressure in bar or barg?* Both can be typed, and they differ by one atmosphere. A pressure gauge reads barg.
