# Examples

Flowsheets to learn from, the easiest first. Each one is explained at the top of
its file, with something to look at and something to try. The application shows
them on its start page and opens a copy, so these stay as they are. From the
command line:

```bash
reflux solve examples/first-flash.toml
```

Those with a lesson have a PDF as well, of three pages: how to build it in the
application step by step, why it answers as it does, a sum by hand to check it with,
and things to try, with their answers.

## Beginner

| Example | What it shows | Lesson |
|---|---|---|
| [Your first flash drum](first-flash.toml) | Let the pressure off a liquid, and part of it boils away. | [Lesson](lessons/first-flash.pdf) |
| [Mixing hot and cold water](mixing-water.toml) | Two streams join, and their energy sets the temperature. | [Lesson](lessons/mixing-water.pdf) |
| [Heating water until it boils](boiling-water.toml) | A heater warms the water, then turns part of it to steam. | [Lesson](lessons/boiling-water.pdf) |
| [Pumping water up to a tank](pumping-water.toml) | The power it takes to lift ten tonnes an hour. | [Lesson](lessons/pumping-water.pdf) |
| [Cooling hot water with cold water](heat-exchanger.toml) | One stream warms the other, and no fuel is burnt. | [Lesson](lessons/heat-exchanger.pdf) |
| [Compressing air](compressing-air.toml) | Squeezing a gas takes a lot of work, and makes it hot. | [Lesson](lessons/compressing-air.pdf) |
| [Compressing air in two steps](two-steps.toml) | Cool the air halfway, and the same squeeze takes less work. | [Lesson](lessons/two-steps.pdf) |
| [How a fridge gets cold](cold-valve.toml) | Liquid propane goes through a valve and comes out freezing. | [Lesson](lessons/cold-valve.pdf) |
| [Building a whole fridge](fridge.toml) | A valve, a cold side, a compressor and a warm side. | [Lesson](lessons/fridge.pdf) |
| [How hot is a flame?](flame.toml) | Methane burns in air, and all of the heat stays in the gas. | [Lesson](lessons/flame.pdf) |
| [A steam power cycle](steam-power.toml) | A pump, a boiler, a turbine and a condenser. | [Lesson](lessons/steam-power.pdf) |
| [Separating a natural gas](natural-gas.toml) | A cooler and a flash drum take the heavier compounds out. | |

## Intermediate

| Example | What it shows | Lesson |
|---|---|---|
| [Sending it round again](ammonia-loop.toml) | An ammonia plant sends back the gas that hasn't reacted. | [Lesson](lessons/ammonia-loop.pdf) |
| [Your first distillation column](first-column.toml) | Boil and condense twenty times over, and two liquids come apart. | [Lesson](lessons/first-column.pdf) |
| [Design your own column](column-design.toml) | Say how pure you want it, and see how many stages it takes. | [Lesson](lessons/column-design.pdf) |
| [A depropanizer](depropanizer.toml) | A shortcut design, then the real column, stage by stage. | |
| [Why distilling gets stuck](boiling-diagram.toml) | Ethanol and water reach a mixture that boils unchanged. | [Lesson](lessons/boiling-diagram.pdf) |
| [Let two liquids settle](two-layers.toml) | Water and butanol separate on their own, like oil and water. | [Lesson](lessons/two-layers.pdf) |
| [Splitting water and butanol](water-butanol.toml) | A decanter between two columns gets past the azeotrope. | |
| [Keep a gas pipe dry](dry-gas.toml) | Cool the gas before the pipe does, and nothing drips inside. | [Lesson](lessons/dry-gas.pdf) |
| [Make hydrogen out of steam](hydrogen.toml) | Carbon monoxide takes the oxygen, and the hydrogen is left. | [Lesson](lessons/hydrogen.pdf) |
| [Washing CO₂ out of a gas](co2-wash.toml) | Cold methanol takes the carbon dioxide out of methane. | |

## Advanced

| Example | What it shows | Lesson |
|---|---|---|
| [Making methanol, then purifying it](methanol-plant.toml) | A reactor feeding a column, each on its own model. | |
| [A steam reformer](steam-reformer.toml) | A packed bed on published kinetics, with its pressure drop. | |

## Expert

| Example | What it shows | Lesson |
|---|---|---|
| [Steam reforming with a fuel cell](fuel-cell.toml) | Methane and recycled steam feed a solid oxide fuel cell. | |

`index.json` lists them in this order for the application. `service/examples_test.v`
solves every one and holds the index, this page and the drawings on the start page
to the files. [lessons/](lessons/README.md) has what the lessons are made from. After
adding or changing an example, write the drawings again:

```bash
REFLUX_UI_UPDATE=1 v -W test service/examples_test.v
```
