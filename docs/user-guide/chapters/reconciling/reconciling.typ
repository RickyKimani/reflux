#import "/style.typ": *
#show: chapter.with(
  "reconciling",
  "A plant’s readings",
  lede: [Instruments never quite agree. A reconciliation finds the flowsheet nearest to all of them, and tells you if one can't be right.],
)
#let part = "chapters/reconciling"
#let morning = report(part, run: "morning")
#let afternoon = report(part, run: "afternoon")
#let reading(r, of) = r.readings.find(x => x.of == of)
/// A flow in mol/s as kmol/h, and a reading's change in its own standard errors.
#let hourly(x, digits: 0) = fixed(x * 3.6, digits) + " kmol/h"

=== Set one up

On #see("start", body: [the first flowsheet]), three meters read the gas, the sales gas and the liquid, and a thermometer reads what leaves the cooler. In the morning the two products add up to #hourly(reading(morning, "sales_gas.F").read + reading(morning, "liquid.F").read), but the feed's meter says #hourly(reading(morning, "gas.F").read). Which is it?

Press #ui[+] beside #ui[Reconciliations] in the tree.

+ *Readings:* what each instrument reads, the number it gave, and its error. The error is one standard deviation: how far off it usually is. Write what it reads as a #see("specifications", body: [specification]) does.
+ *Free to move:* the numbers in the flowsheet that the readings are to settle. Here they are the feed's flow and the cooler's temperature.
+ Press #ui[Run], or #keys[Ctrl][F5].

#ui[Paste a table…] brings the readings in from a spreadsheet. You need at least as many readings as numbers that move, and more if they are to check each other. Four readings and two numbers leave two to spare.

=== What it tells you

The morning's readings agree. They make the feed #hourly(morning.inputs.first().value), give or take #hourly((morning.inputs.first().upper - morning.inputs.first().lower) / 2), and the cooler's outlet #celsius(morning.inputs.at(1).value, digits: 1). #ui[Use these values] puts both in the flowsheet, as one change you can undo.
#sure("the morning agrees", morning.status == "agree")

In the afternoon the liquid's meter says #hourly(reading(afternoon, "liquid.F").read), and the rest are as they were:

#shot("/chapters/reconciling/img/afternoon.png", width: 88%)

No flowsheet comes near all four, and the liquid's meter is furthest out. Press #ui[Leave it out], and run it again.
#sure(
  "the liquid's meter is the suspect",
  afternoon.status == "disagree"
    and reading(afternoon, "liquid.F").suspect
    and not reading(afternoon, "cold.T").suspect,
)

#note[*One bad reading pulls the others with it.* The thermometer looks wrong here too, and there's nothing the matter with it. So leave out one reading at a time, the worst first, and run it again before you judge the next.]

=== How it works

It moves the free numbers until the sum of the squares is least, each reading's change counted in its own errors:

$ min sum_i ((m_i - f_i) / sigma_i)^2 $

with $m_i$ what an instrument read, $f_i$ what the flowsheet has there and $sigma_i$ its error. If the readings are only as far out as their errors say, chance keeps that sum under a limit, #fixed(afternoon.limit, 1) here, 95 times in 100. The afternoon's is #fixed(afternoon.sum_of_squares, 0).

=== In the file

#from-file(part, starts: ("[reconcile.morning",))
