#import "/style.typ": *
#show: unit-page.with(
  "python",
  lede: [A unit you write yourself, as a class in Python. reflux gives it what comes in, and it gives back what goes out.],
  also: see("text"),
)

#let base = unit-report("python")

Use it when none of the other units will do: a membrane, a crystalliser, a fuel cell, or a correlation from your own plant.

#setting-up("python")[
  + Drag #palette("python") onto the stream, and join it as you would any unit.
  + Type the class's #ui[Name], just as it is in your Python.
  + Tick #ui[Changes the components] if anything reacts in it.
  + Under Parameters, add the numbers your class takes, each with its unit. A study can vary them.
  + Save the file, and solve it from Python. The window and the command line can draw the unit, but they have no Python to run it with.
]

#settings("python", (
  class: [The class's name.],
  reacts: [Tick it if the unit makes or uses up components. reflux then checks that the elements balance, instead of each component.],
  parameters: (
    [Parameters],
    [Numbers for your class, by name. Each reaches it in SI: #raw("2 bar") arrives as 200000.],
  ),
))

=== The class

#lead[Write a class that extends #raw("reflux.Unit"), with one method, #raw("calculate"). It's given the inlets, then the parameters by name. It returns an #raw("Outlet") for each outlet, in order, with its flows in mol/s and either $T$ and $P$ or $P$ and $H$. This is the whole of the example's:]

#code(read("membrane.py").replace("\r", "").trim(), lang: "python")

It works out how much of each gas goes through when both sides are well mixed: $t_i = Pi_i A (x_i P - y_i p)$, with $Pi_i$ how easily the gas passes, $A$ the area, and $P$ and $p$ the pressures on the two sides. The numbers for $Pi$ are only of the usual size, not those of a real membrane.

#lead[Then load the flowsheet with the class, and solve:]

#code(
  "import reflux
from membrane import Membrane

with reflux.read(\"python.toml\", units=[Membrane]) as flowsheet:
    solution = flowsheet.solve()
    print(solution.streams.molar_flows)",
  lang: "python",
)

The package is #raw("reflux-sim") on PyPI: #raw("pip install reflux-sim"). You still write #raw("import reflux").

=== What you get

#unit-drawing("python", width: 56%)

#let through(c) = (
  stream(base, "permeate").molar_flow
    * fraction(base, "permeate", c)
    / (stream(base, "syngas").molar_flow * fraction(base, "syngas", c))
)
#lead[This membrane passes #percent(through("hydrogen")) of the hydrogen and #percent(through("methane")) of the methane:]

#streams(base, ("syngas", "permeate", "retentate"), rows: ("T", "P", "flow", "hydrogen", "methane", "carbon dioxide"))

=== What reflux does for you

- It finds each outlet's phases, enthalpy and the rest from what you return.
- It works out the heat that closes the energy balance. To give the heat yourself, return #raw("reflux.Outcome(outlets, duty=…)"), and reflux checks it.
- It checks that the material balances. An outlet with a flow below zero, or more out than in, is refused with the reason.
- If your class raises an error, the solve stops at that unit and shows the error's text.

#note[A solve may call your class many times, in a recycle or a study. Give the same outlets for the same inlets, and keep nothing between calls.]

#in-file("python")
