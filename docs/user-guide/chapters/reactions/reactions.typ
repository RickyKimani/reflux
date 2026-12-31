#import "/style.typ": *
#show: chapter.with(
  "reactions",
  "Reactions",
  lede: [Write a reaction once, and any reactor can use it. How much you have to say depends on which reactor that is.],
)

#table(
  columns: (32mm, 1fr, 58mm),
  head([Kind], [What it needs], [Which reactors run it]),
  ui[Conversion], [Its equation. How much of it happens is set on the reactor.], see("conversion_reactor"),
  ui[Equilibrium],
  [Its equation. reflux works out K from the compounds' Gibbs energies, or you give it.],
  see("equilibrium_reactor"),
  ui[Kinetic], [Its equation and its rate.], [#see("cstr"), and #see("pfr")],
  table.hline(stroke: 0.4pt + rule),
)

A #see("gibbs_reactor") needs none of them. It finds the most stable mixture of whatever compounds you've chosen.

=== Writing one

+ In #ui[Components], tick everything the reaction uses and makes.
+ Under #ui[Reactions] in the Simulation tab, below New reaction, press the kind you want.
+ Press #ui[Edit] beside the equation. Give each reactant a number below zero and each product one above. reflux checks that it balances, and says which element doesn't.
+ For a kinetic one, choose a rate law and fill in its constants.

#shot("/chapters/reactions/img/reactions.png")

=== The rate

The simplest is the *power law*. This one is ethane cracking, at a rate that follows ethane's concentration:

$ r = k thin c_"ethane" (1 - Q / K) quad "with" quad k = k_"ref" exp[-E_a / R (1 / T - 1 / T_"ref")] $

- *k* is given at one temperature, #ui[k_ref] at #ui[T_ref], with the activation energy #ui[Ea]. Papers often print #box[$k = A thin e^(-E_a \/ R T)$] instead, and you can type that form too.
- *The orders* say how the rate depends on each compound. They needn't match the equation's numbers.
- *The bracket* slows the reaction as it nears equilibrium. Q is the products over the reactants as they are, and K the same at equilibrium. Leave K out for a reaction that only goes forward.

#table(
  columns: (39mm, 1fr),
  head([Rate law], [What it is]),
  ..app.laws.filter(l => l.value != "").map(l => (ui(l.label), l.note)).flatten(),
  table.hline(stroke: 0.4pt + rule),
)

*Expression* takes any formula you can write, with the compounds by name and every number with its unit. reflux checks the units work out, so a pressure in the wrong unit is caught before it becomes a wrong answer.

=== The two things most often wrong

- *What it's measured by.* #ui[Activities] says whether the rate uses concentrations, partial pressures, fugacities or mole fractions. Beside it, say whether the rate is per volume of reactor or per mass of catalyst.
- *A constant's units.* k's unit depends on the orders and on both of those choices. Give it as the paper prints it and reflux converts. If it can't be right, it says which unit it expected.

=== In the file

#from-file("units/pfr", starts: ("[reaction.",))
