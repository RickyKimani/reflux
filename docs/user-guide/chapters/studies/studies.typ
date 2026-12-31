#import "/style.typ": *
#show: chapter.with(
  "studies",
  "Studies and optimisations",
  lede: [A study solves the flowsheet at many values and lays the answers out. An optimisation goes looking for the best one.],
)
#let part = "chapters/studies"
#let points = report(part, run: "study").points
#let best = report(part, run: "best")
#let at(t) = points.find(p => close-to(p.inputs.first(), t + 273.15, 0.01)).outputs

=== A study

How much propane comes out, and at what cost in cooling? Press #ui[+] beside #ui[Studies] in the tree.

#shot("/chapters/studies/img/study.png")

+ *Vary* one number, or two for a grid. Give it evenly spaced points, or a list of your own.
+ *Report* as many things as you like, each with a name. They're written as a specification's are: #see("specifications") has the list.
+ Press #ui[Run], or #keys[Ctrl][F5].

At −20 °C, #percent(at(-20).at(0).value) of the propane is recovered for #kilowatts(at(-20).at(1).value) of cooling. At −50 °C it's #percent(at(-50).at(0).value), for #kilowatts(at(-50).at(1).value).

#ui[Plot] draws it. A point that can't be solved keeps its row with the reason, and the rest go on. Under #ui[Sensitivities] you can ask for slopes too: how fast each result moves with each input. The results say if any had to be estimated.

#note[*A result with no value* is usually a division by nothing. The conversion of something that isn't in the feed has none. Rest the pointer on it to see why.]

=== An optimisation

Suppose there's only 1200 kW of cooling. What temperature recovers the most propane? Press #ui[+] beside #ui[Optimisations].

#shot("/chapters/studies/img/best.png")

+ *Vary* as many numbers as you like, each between a least and a most.
+ *Goal:* minimise or maximise one thing. It can be a cost, written as a formula.
+ *Subject to* any limits. Heat taken out is below zero, so "no more than 1200 kW of cooling" is #raw("heater1.duty >= -1200 kW").
+ Press #ui[Run].

The answer is #celsius(best.inputs.first().value, digits: 1), which uses all 1200 kW. #ui[Use these values] puts it in the flowsheet, as one change you can undo.
#sure("the limit is what stops it", best.constraints.first().active)

It climbs from where it starts, so it finds *a* best, which isn't always the only one. If you suspect another, start it somewhere else.

=== Fitting constants to data

A fit finds the rate constants or the model's pair constants that best match your measurements, each with how sure it is. For now you begin one in the text, with a #raw("[fit.NAME]") table that names a CSV file of your data. It then runs like a study, from its row in the tree.

=== In the file

#from-file(part, starts: ("[study.", "[optimize."))
