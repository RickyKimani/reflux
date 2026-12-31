#import "/style.typ": *
#show: unit-page.with(
  "heat_exchanger",
  lede: [One stream heats another through a wall. reflux works out how much heat passes, and checks that the hot side is hotter all the way along.],
  also: see("heater"),
)

#let base = unit-report("heat_exchanger")
#let approach = unit-report("heat_exchanger", run: "approach")
#let size = unit-report("heat_exchanger", run: "size")
#let co = unit-report("heat_exchanger", run: "co")
#let ex(r) = unit(r, "exchanger1").exchanger

Use a #see("heater") instead when the other side is steam or cooling water that you don't want to follow.

#setting-up("heat_exchanger")[
  + Drag #palette("heat_exchanger") onto the hot stream. That stream takes the #ui[Hot inlet].
  + Under Connections, choose the #ui[Cold inlet]'s stream.
  + In the first row under Settings, choose the one thing you know. An outlet's temperature is the usual choice for a new design, and #ui[UA] for an exchanger that already exists.
  + Leave #ui[Flow] at Countercurrent unless the two streams run the same way.
  + Press #key[F5].
]

#settings("heat_exchanger", (
  hot_outlet_T: [The temperature the hot stream leaves at.],
  cold_outlet_T: [The temperature the cold stream leaves at.],
  duty: [The heat that passes from the hot side to the cold.],
  min_approach: [The least the two sides may differ by, anywhere along the exchanger, such as #raw("10 K").],
  UA: [Its size: the heat it passes for each kelvin between the sides, such as #raw("10 kW/K").],
  flow: [Which way the streams run past each other.],
  hot_pressure_drop: [How much pressure the hot stream loses.],
  cold_pressure_drop: [How much pressure the cold stream loses.],
))

=== How it works

The heat the hot stream gives up is the heat the cold stream takes:

$ dot(Q) = F_"hot" (h_"hot,in" - h_"hot,out") = F_"cold" (h_"cold,out" - h_"cold,in") $

reflux then follows both temperatures from one end to the other, at 24 equal steps of the heat and wherever a stream starts or stops boiling. The size comes from the pieces between those points, each with its own mean difference:

$
  U A = sum_k (Delta dot(Q)_k) / (Delta T_(m,k)), quad Delta T_m = (Delta T_1 - Delta T_2) / ln(Delta T_1 \/ Delta T_2)
$

where $Delta T_1$ and $Delta T_2$ are the differences at the two ends of a piece. This is the logarithmic mean of the textbooks. Taking it piece by piece keeps it right when a stream boils or condenses inside.

=== What you get

#unit-drawing("heat_exchanger", width: 56%)

The example cools toluene from the foot of a distillation column against the column's feed. Told that the toluene should leave at #celsius(stream(base, "cooled").T), reflux finds that #kilowatts(ex(base).duty) passes and the feed is warmed to #celsius(stream(base, "warmed").T, digits: 1). Three other ways of giving it:

#table(
  columns: (1fr, auto, auto, auto, auto, auto),
  align: (left, right, right, right, right, right),
  head([Given], [Hot out], [Cold out], [Heat], [UA], [Closest]),
  ..(
    ([Hot outlet, 50 °C], base),
    ([Least approach, 10 K], approach),
    ([UA, 10 kW/K], size),
    ([UA, 10 kW/K, cocurrent], co),
  )
    .map(((given, r)) => (
      given,
      celsius(stream(r, "cooled").T, digits: 1),
      celsius(stream(r, "warmed").T, digits: 1),
      kilowatts(ex(r).duty),
      fixed(ex(r).UA / 1000, 2) + " kW/K",
      fixed(ex(r).min_approach, 1) + " K",
    ))
    .flatten(),
  table.hline(stroke: 0.4pt + rule),
)

The same size does less when the streams run the same way.
#sure("cocurrent passes less heat", ex(co).duty < ex(size).duty)
#ui[Plot] on the exchanger's results draws both sides' temperatures against the heat passed.

#in-file("heat_exchanger")

#problems("heat_exchanger", (
  cross: [You asked the hot stream to leave colder than the cold one comes in. Ask for less heat, or give a least approach and let reflux find the most it can pass.],
  co-cross: [With both streams running the same way, the cold one can't leave hotter than the hot one. Choose Countercurrent, or ask for less.],
))
