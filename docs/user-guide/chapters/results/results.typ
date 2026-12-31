#import "/style.typ": *
#show: chapter.with(
  "results",
  "Reading the results",
  lede: [Click anything to see its own results, or read every stream side by side in the table below the drawing.],
)
#let base = report("chapters/start")

=== One unit or stream

#beside(shot("/chapters/results/img/unit.png"), split: (1fr, 74mm))[
  Click it, and the pane on the right has its streams beside each other and whatever it found out: a duty, a power, a conversion, the trays a column needs.

  Below that is *every heat and power in the flowsheet*. Above zero, it goes into the material: a heater, a pump, a reboiler. Below zero, it comes out: a cooler, a turbine, a condenser. This cooler takes out #kilowatts(-energy(base, "heater1"), digits: 1).
]

=== Every stream

#shot("/chapters/results/img/streams.png")

The words above the table add groups of rows: flows and fractions, by moles or by mass, and each phase's own composition. A phase's rows also have its viscosity, thermal conductivity and surface tension, where the compounds have the data for them.

#ui[Copy] puts the table on the clipboard for a spreadsheet, and #ui[Export CSV…] writes it to a file.

=== What the rows mean

#table(
  columns: (30mm, 1fr),
  [T, P], [Temperature and pressure. The pressure is absolute unless its unit says gauge.],
  [Vapour fraction], [The share of the *moles* that is vapour. 0 is all liquid, 1 is all vapour.],
  [H],
  [Enthalpy, for each mole. It counts from the elements at 25 °C, so it includes each compound's heat of formation, and it's usually below zero. Only differences matter.],

  [S, V], [Entropy and volume, for each mole.],
)

=== Is it right?

reflux checks its own work before it shows you anything: every unit's material and energy balance, and every split into two phases. If a check fails it says so and gives no answer. So a result is right *for the model you chose*. Whether that model suits your mixture is yours to judge. #see("basis") says how.

A triangle marks a warning, such as a reactor past equilibrium. The answer stands, but read why.
