#import "/style.typ": *
#show: unit-page.with(
  "component_separator",
  lede: [Sends the share of each component that you choose to one outlet, and the rest to the other. It stands in for a separation you don't want to work out.],
  also: [#see("flash_drum"), #see("column")],
)

#let base = unit-report("component_separator")

Use it for a membrane, an adsorber, a dryer or an absorber whose performance you already know. It knows nothing about how the separation is done, so it will do an impossible one if you ask.

#setting-up("component_separator")[
  + Drag #palette("component_separator") onto the stream.
  + Name its two outlets.
  + Under The split, type how much of each component goes to the first outlet, from 0 to 1. What you leave empty all goes to the second.
  + Give the temperature and pressure both outlets leave at. Both are needed.
  + Press #key[F5].
]

#settings("component_separator", (
  fractions: (
    [Each component's fraction],
    [How much of each goes to the first outlet, from 0 to 1. Left empty, none of it does.],
  ),
  T: [The temperature of both outlets.],
  P: [The pressure of both outlets. It may even be above the inlet's.],
))

=== How it works

For each component, with $f_i$ the fraction you gave:

$ n_(i,1) = f_i n_i, quad n_(i,2) = (1 - f_i) n_i, quad dot(Q) = F_1 h_1 + F_2 h_2 - F h $

The heat is whatever closes the balance. It isn't the heat a real separation would take, which is often much larger.

=== What you get

#lead[The example takes #percent(stream(base, "hydrogen").molar_flow * 1 / (stream(base, "syngas").molar_flow * fraction(base, "syngas", "hydrogen"))) of the hydrogen out of a reformer's gas, as a pressure-swing adsorber might:]

#streams(
  base,
  ("syngas", "hydrogen", "tail_gas"),
  rows: ("T", "P", "flow", "hydrogen", "methane", "carbon monoxide", "carbon dioxide"),
)

#in-file("component_separator")

#problems("component_separator", (
  above: [A fraction is from 0 to 1. For 85 per cent, type 0.85 or #raw("85%").],
  state: [Both the temperature and the pressure are needed. For no change, type the inlet's.],
))
