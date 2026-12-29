// Every unit of flowsheet's exact derivatives (M13 steps 2 and 4), by each
// inlet's flows, pressure and enthalpy and by each of its inputs, against
// differences of the unit alone and against what the unit conserves.
// tangents_parts_test.v has what needs the module's own.
import components
import flowsheet
import flowsheet.tangentcheck
import os

fn sheet_text(name string) string {
	return os.read_file(os.join_path(@VMODROOT, 'testdata', 'flowsheets', name)) or { panic(err) }
}

const test_db = components.load_default() or { panic(err) }

fn of_text(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text, db: test_db)!
}

// Each limit is what the differences are good to: a PH flash's own tolerance,
// 1e-10 of RT, over a step of 1e-4.
fn test_the_reference_flowsheets() {
	for name, limit in {
		'every_unit.toml':   1e-6
		'reference.toml':    1e-6
		'decanter.toml':     1e-5
		'rankine_if97.toml': 1e-6
	} {
		mut limits := {
			'': tangentcheck.Limits{
				off: limit
			}
		}
		// An enthalpy that shouldn't move at all moves in these by the flash
		// of a small two-phase stream, on its way in or out.
		for unit in ['join', 'ease', 'share'] {
			limits[unit] = tangentcheck.Limits{
				off: 2e-4
			}
		}
		tangentcheck.hold(of_text(sheet_text(name))!, name, limits)!
	}
}

const two_feeds = 'format = 9

[components]
names = ["methane", "propane", "n-pentane"]

[model]
equation = "PR"

[feed.wet]
T = "250 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }

[feed.warm]
T = "360 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }
'

const three_feeds = two_feeds + '
[feed.oil]
T = "250 K"
P = "10 bar"
molar_flows = { propane = "3 mol/s", n-pentane = "2 mol/s" }
'

// The ways of specifying each unit that the reference flowsheets don't have:
// a heater by its rise and by its outlet's vapour fraction, at its bubble and
// dew points too; a splitter by an outlet's flow; a drum at a duty and its
// own pressure; machines by either end's pressure, on a component that isn't
// there.
fn test_the_other_modes() {
	l := of_text(three_feeds + '
[feed.two]
T = "250 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }

[feed.three]
T = "250 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }

[feed.four]
T = "250 K"
P = "20 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s", n-pentane = "2 mol/s" }

[feed.five]
T = "320 K"
P = "5 bar"
molar_flows = { methane = "5 mol/s", propane = "3 mol/s" }

[unit.rise]
type = "heater"
in = "wet"
out = "risen"
delta_T = "20 K"
pressure_drop = "1 bar"

[unit.half]
type = "heater"
in = "two"
out = "halved"
outlet_vapour_fraction = 0.5

[unit.bubble]
type = "heater"
in = "three"
out = "bubbling"
outlet_vapour_fraction = 0.0

[unit.dew]
type = "heater"
in = "four"
out = "dewy"
outlet_vapour_fraction = 1.0

[unit.share]
type = "splitter"
in = "halved"
out = ["a", "b"]
flows = { b = "3 mol/s" }

[unit.drum]
type = "flash_drum"
in = ["a", "warm"]
vapour = "top"
liquid = "bottom"
duty = "20 kW"
P = "15 bar"

[unit.up]
type = "compressor"
in = "five"
out = "pressed"
delta_P = "10 bar"
efficiency = 0.7

[unit.down]
type = "expander"
in = "pressed"
out = "let"
outlet_P = "2 bar"
efficiency = 0.8

[unit.lift]
type = "pump"
in = "oil"
out = "lifted"
outlet_P = "50 bar"
efficiency = 0.6
')!
	tangentcheck.hold(l, 'modes', {
		'': tangentcheck.Limits{
			off: 1e-5
		}
	})!
}

// exchanger is a hot stream against a cold one, with pressure drops, by a
// spec.
fn exchanger(feeds string, spec string) !flowsheet.Loaded {
	return of_text(feeds + '
[unit.x]
type = "heat_exchanger"
hot_in = "warm"
cold_in = "wet"
hot_out = "cooled"
cold_out = "heated"
hot_pressure_drop = "0.4 bar"
cold_pressure_drop = "0.3 bar"
${spec}
')!
}

const steam = 'format = 9

[components]
names = ["water"]

[model]
equation = "IF97"

[feed.wet]
T = "300 K"
P = "20 bar"
molar_flows = { water = "10 mol/s" }

[feed.warm]
T = "500 K"
P = "10 bar"
molar_flows = { water = "5 mol/s" }
'

// An exchanger by its specs on water, a flash of which is quick: its steam
// condenses, so the curves have a bend that moves with everything.
fn test_an_exchanger_of_water() {
	for mode, spec in {
		'hot T':    'hot_outlet_T = "460 K"'
		'cold T':   'cold_outlet_T = "400 K"\nflow = "co"'
		'duty':     'duty = "40 kW"'
		'approach': 'min_approach = "30 K"'
		'UA':       'UA = "2000 W/K"'
	} {
		tangentcheck.hold(exchanger(steam, spec)!, mode, {
			'': tangentcheck.Limits{
				off: 1e-4
			}
		})!
	}
}

// A γ–φ liquid without Poynting's term has a volume its enthalpy doesn't
// feel, which an expander's identity must know of.
fn test_a_liquid_without_poyntings_term() {
	l := of_text('format = 9

[components]
names = ["ethanol", "water"]

[model]
liquid = "NRTL"
poynting = false

[feed.a]
T = "350 K"
P = "3 bar"
molar_flows = { ethanol = "3 mol/s", water = "7 mol/s" }

[unit.down]
type = "expander"
in = "a"
out = "b"
outlet_P = "0.5 bar"
efficiency = 0.8

[unit.heat]
type = "heater"
in = "b"
out = "c"
outlet_T = "300 K"

[unit.lift]
type = "pump"
in = "c"
out = "d"
outlet_P = "50 bar"
efficiency = 0.6
')!
	tangentcheck.hold(l, 'no Poynting', {
		'': tangentcheck.Limits{
			off: 1e-5
		}
	})!
}
