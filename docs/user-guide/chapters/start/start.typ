#import "/style.typ": *
#show: chapter.with(
  "start",
  "Your first flowsheet",
  lede: [Install reflux, draw two units, and solve them. It takes about ten minutes, and everything else in this guide builds on it.],
)

#let base = report("chapters/start")

=== Install it

Get reflux from #link("https://github.com/RickyKimani/reflux/releases/latest")[its latest release]:

#table(
  columns: (auto, 1fr),
  head([Your computer], [What to download]),
  [Windows 10 or 11],
  [#raw("reflux_" + app.reflux + "_x64-setup.exe"). Run it. It installs for you alone, so it needs no administrator.],
  [Ubuntu 24.04, Debian 13 or later],
  [#raw("reflux_" + app.reflux + "_amd64.deb"), then #box(raw("sudo apt install ./reflux_" + app.reflux + "_amd64.deb")).],
  table.hline(stroke: 0.4pt + rule),
)

The installer isn't signed, so Windows asks before it runs. Press #ui[More info], then #ui[Run anyway]. If Smart App Control is on, Windows may refuse it with no way past.

There is also a command line and a Python package, on #see("text", body: [their own pages]).

=== What you'll make

A natural gas is cooled until some of it turns to liquid, and a drum takes the liquid off. The heavier hydrocarbons go with the liquid, so the gas that's left won't form drops in a cold pipeline.

#drawing("/chapters/start/img/drawing.png", width: 74%)

=== 1. Say what's in it

#beside(shot("/chapters/start/img/components.png"), split: (1fr, 84mm))[
  Start reflux and press #ui[New flowsheet], or #keys[Ctrl][N]. It opens at Components.

  Type #raw("methane") in the search box and tick it. Do the same for ethane, propane and n-butane.

  Under #ui[Units of measure], choose #ui[SI, °C, bar].

  The model is Peng–Robinson unless you change it. That suits a natural gas.
]

=== 2. Put down the cooler

#beside(shot("/chapters/start/img/cooler.png"), split: (1fr, 70mm))[
  Press #keys[Ctrl][E] for the diagram. Drag #ui[Heater or cooler] from the palette to the middle of the drawing.

  Its form opens. Name its outlet's stream #raw("cold"), and type −20 for the #ui[Outlet temperature]. The hollow ring marks what's still needed: here, its inlet. Close the form.
]

=== 3. Give it a feed

#beside(shot("/chapters/start/img/feed.png"), split: (1fr, 70mm))[
  Drag #ui[Feed] from the top of the palette onto the cooler's inlet, on its left. The inlet is ringed when you reach it.

  Fill the form in as it is here. The fractions must add up to 1, and the form keeps the sum as you type. Press #ui[Add feed].
]

=== 4. Put down the drum

#beside(shot("/chapters/start/img/drum.png"), split: (1fr, 70mm))[
  Drag #ui[Flash drum] to the right of the cooler. On its form:

  + For #ui[Inlet 1], choose #ui[cold].
  + Name the vapour's stream #raw("sales_gas") and the liquid's #raw("liquid").
  + In the first row under Settings, choose #ui[Heat added], and type 0. Nothing heats the drum.

  Close the form, and press #ui[Lay out] above the drawing to tidy it.
]

=== 5. Solve it

Press #key[F5]. The dots turn green, and the table below fills:

#streams(
  base,
  ("gas", "cold", "sales_gas", "liquid"),
  rows: ("T", "P", "vapour", "flow", "methane", "ethane", "propane", "n-butane"),
)

The cooler takes out #kilowatts(-energy(base, "heater1")). About a tenth of the gas turns to liquid, and #percent(stream(base, "liquid").molar_flow * fraction(base, "liquid", "n-butane") / (stream(base, "gas").molar_flow * fraction(base, "gas", "n-butane"))) of the butane goes with it.
#sure("about a tenth is liquid", close-to(stream(base, "cold").vapour_fraction, 0.9, 0.02))

Press #keys[Ctrl][S] to save. The file is plain text, and you can #see("text", body: [read it]).

=== Where next

- *Try the examples.* #ui[Help › Examples] has twenty-five solved flowsheets, the easiest first. Click one and a copy opens, so you can change anything. Most have a #ui[Lesson] too, which builds it step by step.
- *Ask it for something.* A #see("specifications", body: [specification]) finds the temperature that leaves just 2% propane in this gas.
- *See the whole range.* A #see("studies", body: [study]) solves this flowsheet at thirteen temperatures at once.
