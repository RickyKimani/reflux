#import "/style.typ": *
#show: unit-page.with(
  "splitter",
  lede: [Divides one stream into two or more. Each part is the same mixture at the same temperature and pressure; only the flows differ.],
  also: see("component_separator"),
)

#let base = unit-report("splitter")
#let flow = unit-report("splitter", run: "flow")

Use it for a purge, a bypass, or a stream that goes to two places. It doesn't separate anything. To send one component one way and the rest another, use a #see("component_separator"), a #see("flash_drum") or a #see("column").

#setting-up("splitter")[
  + Drag #palette("splitter") onto the stream to divide.
  + Name its outlets. For a third, press #ui[Add another outlet].
  + Under The split, choose how it's given: #ui[Each outlet's fraction], or one outlet's flow.
  + Type the fractions, which must add up to 1, or the one flow. Then press #key[F5].
]

#settings("splitter", (
  fractions: ([Each outlet's fraction], [How much of the inlet each outlet takes, from 0 to 1. They add up to 1.]),
  flows: (
    [An outlet's flow],
    [With two outlets, the flow one of them takes, such as #raw("50 kmol/h"). The other takes the rest.],
  ),
))

=== How it works

Outlet $k$ takes a fraction $f_k$ of every component, and keeps the inlet's temperature, pressure and phases:

$ n_(i,k) = f_k thin n_i, quad sum_k f_k = 1 $

If you give a flow $F_1$ instead, the first fraction is $f_1 = F_1 \/ F$ and the second is what's left.

=== What you get

#lead[The example takes a purge of #percent(stream(base, "purge").molar_flow / stream(base, "loop").molar_flow) off the gas going round an ammonia plant's loop, so that argon, which nothing uses, doesn't build up:]

#streams(base, ("loop", "recycle", "purge"), rows: ("T", "P", "flow", "nitrogen", "hydrogen", "argon"))

Asked for a purge of #kmolh(stream(flow, "purge"), digits: 0) instead, it sends #kmolh(stream(flow, "recycle"), digits: 0) back.

#in-file("splitter")

#problems("splitter", (
  sum: [The fractions don't add up to 1. Correct one of them.],
  more: [The flow you asked for is more than there is. In a loop, the flow round it may still be small in the first passes: a fraction is safer there.],
))
