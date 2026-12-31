#import "/style.typ": *
#show: chapter.with(
  "plots",
  "Plots and the steam table",
  lede: [Ask for a plot and it stays with the flowsheet's window, drawn again after each solve.],
)

=== Draw one

#beside(shot("/chapters/plots/img/new.png"), split: (1fr, 74mm))[
  Open the #ui[Plots] tab below the drawing, and press #ui[New plot…] there. A kind that needs something you don't have yet says what.

  For a stream's phase envelope, you can also right-click the stream.
]

#table(
  columns: (39mm, 1fr),
  head([Plot], [What it shows]),
  ui[Phase envelope], [Where a stream begins to boil and to condense, at every pressure, with its critical point.],
  ui[Binary diagram],
  [How two compounds boil together. At a pressure it's T–x–y, and at a temperature, P–x–y. Any azeotrope is marked.],
  ui[Heat curves],
  [A heat exchanger's two sides, as heat passes between them. The gap between the curves is what drives it.],
  ui[Reactor profile], [Temperature, pressure and composition along a PFR.],
  ui[Column profile], [Temperature, flows and composition, tray by tray.],
  ui[Study], [A study's results against what you varied.],
  table.hline(stroke: 0.4pt + rule),
)

=== Read it

#shot("/chapters/plots/img/envelope.png", width: 86%)

This is the natural gas from #see("start"). Inside the curve it's part liquid and part vapour. To its right it's all gas, so this gas won't form drops at any pressure once it's warmer than the #emph[cricondentherm], the curve's right-hand end.

Move the pointer for values. Drag across part of the plot to zoom in on it, or use the wheel.

#ui[Export SVG…] and #ui[Export PNG…] save the picture, in light colours for white paper unless #ui[Settings] says otherwise. #ui[Export CSV…] saves the numbers.

=== The steam table

#ui[Tools › Steam table] looks up water and steam on their own, with no flowsheet. Type two things you know: temperature, pressure, enthalpy, entropy, vapour fraction or density. It gives the rest, by IAPWS-95 or by IF97.
