#import "/style.typ": *
#show: unit-page.with(
  "decanter",
  lede: [A flash drum for liquids that don't mix. The lighter liquid leaves by one pipe, the heavier by another, and any vapour by a third.],
  also: see("flash_drum"),
)

#let base = unit-report("decanter")
#let nrtl = unit-report("decanter", run: "nrtl")
#let one = unit-report("decanter", run: "one")

#setting-up("decanter")[
  + Choose a model that can tell two liquids apart. Under Models in the Simulation tab, set #ui[Liquid] to NRTL, UNIQUAC or a UNIFAC. #see("basis") says how to choose.
  + Drag #palette("decanter") onto the stream.
  + Give the #ui[Temperature], or the #ui[Heat added].
  + Name its three outlets, and press #key[F5].
]

#settings("decanter", (
  T: [The temperature inside.],
  duty: [The heat put in: 0 for a plain vessel. reflux finds the temperature.],
  P: [The pressure inside. It can't be above the lowest inlet's.],
))

=== How it works

It is a flash with up to three phases, and every component has the same fugacity in all of them. For the two liquids, whose pure-component terms are the same, that leaves

$ x_i^"light" gamma_i^"light" = x_i^"heavy" gamma_i^"heavy" $

with $gamma_i$ the activity coefficient of component $i$ in each. The liquid that is less dense, by mass, leaves by the light outlet. If only one liquid forms, it leaves by that outlet too, and the heavy one is empty.

=== What you get

#unit-drawing("decanter", width: 56%)

The example lets water and ethyl acetate settle at #celsius(stream(base, "organic").T), by #raw("UNIFAC-LLE"):

#streams(base, ("feed1", "organic", "aqueous"), rows: ("T", "flow", "mass", "water", "ethyl acetate"))

Neither layer is pure: each liquid dissolves a little of the other.

#note[*The model decides how far two liquids mix.* The same example by NRTL, on the constants reflux has for this pair, puts #percent(fraction(nrtl, "organic", "water")) water in the organic layer instead of #percent(fraction(base, "organic", "water")). Constants fitted to boiling data are often poor for two liquids. Check the layers against a measurement before you trust them.]
#sure(
  "NRTL puts far more water in the organic layer",
  fraction(nrtl, "organic", "water") > 2 * fraction(base, "organic", "water"),
)

#in-file("decanter")

#problems("decanter", (
  too-high: [Its pressure is above its inlet's. Leave it empty, or lower it.],
  neither: [It needs a temperature, or the heat put in.],
))

If it solves and the heavy outlet is empty, the model found one liquid. With #percent(fraction(one, "feed1", "water")) water in the feed the example gives just that: all of the water dissolves.
#sure("one liquid only", stream(one, "aqueous").molar_flow == 0)
