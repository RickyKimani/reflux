#import "/style.typ": *
#show: chapter.with(
  "numbers",
  "Numbers and units",
  lede: [Type a number in whatever unit you have it in. reflux keeps what you typed, and shows results in the set of units you choose.],
)

=== Typing a number

Beside each number on a form is its unit. Choose another from the list, or type the unit after the number. These all work:

#table(
  columns: (39mm, 1fr),
  head([Kind], [Some of its units]),
  [Temperature], [#raw("degC"), #raw("K"), #raw("degF"), #raw("R")],
  [Pressure],
  [#raw("bar"), #raw("kPa"), #raw("MPa"), #raw("atm"), #raw("psi"), #raw("mmHg"), and above the atmosphere's, #raw("barg") and #raw("psig")],
  [Molar flow], [#raw("kmol/h"), #raw("mol/s"), #raw("lbmol/h")],
  [Mass flow], [#raw("kg/h"), #raw("t/h"), #raw("kg/s"), #raw("lb/h")],
  [Heat and power], [#raw("kW"), #raw("MW"), #raw("GJ/h"), #raw("kcal/h"), #raw("Btu/h"), #raw("hp")],
  [Volume], [#raw("m^3"), #raw("L"), #raw("ft^3")],
  [A fraction], [A plain number, #raw("0.75"), or a percentage, #raw("75%")],
  table.hline(stroke: 0.4pt + rule),
)

Units can be put together too, such as #raw("kJ/(mol*K)"). In the file a number and its unit go in quotes, #raw("\"40 bar\""), and a bare number is refused, so a pressure in bar can never be taken for one in pascals.

#note[A *difference* in temperature has no zero to shift: a rise of 10 °C is a rise of 10 K, and either can be typed.]

=== Choosing what results are shown in

#shot("/chapters/numbers/img/units.png")

Under #ui[Units of measure] in the Simulation tab, choose #ui[SI], #ui[SI, °C, bar] or #ui[Field]. To mix them, press #ui[New unit set from the one shown], name it, and change what you like. This changes only what you see. The numbers you typed stay as you typed them.
