// Reading a run through time (M13's D18 to D22): what a vessel, a valve, a
// [controller.NAME] and a [dynamic.NAME] are read as, in SI, and each refusal at its
// line and key.
module flowsheet

import math

const run_base = 'format = 10

[components]
names = ["n-butane", "n-pentane"]

[model]
equation = "PR"

[feed.fed]
T = "300 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { n-butane = 0.4, n-pentane = 0.6 }

[feed.warm]
T = "320 K"
P = "10 bar"
flow = "10 mol/s"
mole_fractions = { n-butane = 0.4, n-pentane = 0.6 }

[unit.drum]
type = "flash_drum"
in = "fed"
vapour = "gas"
liquid = "liquid"
P = "2 bar"
duty = "1 MW"
volume = "2 m3"
level = 0.4
DRUM

[unit.letdown]
type = "valve"
in = "liquid"
out = "low"
outlet_P = "1 bar"
VALVE

[unit.warmer]
type = "heater"
in = "warm"
out = "warmed"
outlet_T = "330 K"

[spec.warm]
until = "warmer.duty = 50 kW"
vary = "unit.warmer.outlet_T"
between = ["321 K", "400 K"]
'

const level_loop = '
[controller.level]
reads = "drum.level"
set_point = 0.4
moves = "unit.letdown.opening"
action = "direct"
gain = 2
'

fn run_text(drum string, valve string, rest string) string {
	return run_base.replace('DRUM', drum).replace('VALVE', valve) + rest
}

fn ran(rest string) !Loaded {
	return load_text(run_text('', 'opening = 0.5', rest))
}

// run_refused is a file's refusal: its key and why.
fn run_refused(text string) (string, string) {
	load_text(text) or {
		if err is FlowsheetError {
			assert err.line > 0, err.msg()
			return err.key, err.reason
		}
		assert false, 'not a refusal of the file: ${err.msg()}'
	}
	return '', ''
}

fn vessel_of(drum string) !Holdup {
	l := load_text(run_text(drum, 'opening = 0.5', ''))!
	u := l.sheet.units.filter(it.unit.name == 'drum')[0].unit
	if u is Holds {
		return u.holdup() or { error('it holds nothing') }
	}
	return error('it holds nothing')
}

fn test_a_vessel_as_read() {
	plain := vessel_of('')!
	assert plain.volume == 2.0 && plain.shape == .upright && plain.ratio == 3.0
	assert plain.level == 0.4 && !plain.assumed && !plain.held && !plain.full && !plain.open
	assert plain.own == none && plain.drawn.len == 0

	lying := vessel_of('shape = "lying"\nheight_to_diameter = 4\npressure = "held"\nliquid_flow = "36 kg/h"\nvapour_flow = "3.6 kmol/h"')!
	assert lying.shape == .lying && lying.ratio == 4.0 && lying.held
	assert lying.drawn.map(it.port) == ['vapour', 'liquid']
	assert math.abs(lying.drawn[0].flow - 1.0) <= 1e-15 && !lying.drawn[0].by_mass
	assert math.abs(lying.drawn[1].flow - 0.01) <= 1e-17 && lying.drawn[1].by_mass

	own := vessel_of('start = { T = "20 degC", P = "1 atm", mole_fractions = { n-butane = 1, n-pentane = 0 } }')!.own or {
		OwnStart{}
	}
	assert own.t == 293.15 && own.p == 101325.0 && own.amount == 0.0 && own.z == [1.0, 0.0]
	amount := vessel_of('start = { T = "20 degC", amount = "2 kmol", mole_fractions = { n-butane = 0.5, n-pentane = 0.5 } }')!.own or {
		OwnStart{}
	}
	assert amount.amount == 2000.0 && amount.p == 0.0

	// With no level given it's half full, and says that the file didn't.
	l := load_text(run_text('', 'opening = 0.5', '').replace('level = 0.4\n', ''))!
	u := l.sheet.units.filter(it.unit.name == 'drum')[0].unit
	if u is Holds {
		h := u.holdup() or { panic('it holds nothing') }
		assert h.level == 0.5 && h.assumed
	}
}

fn test_a_vessel_refused() {
	for drum, want in {
		'height_to_diameter = 0':                                                                                       [
			'unit.drum.height_to_diameter',
			'a height 0',
		]
		'shape = "round"':                                                                                              [
			'unit.drum.shape',
			'',
		]
		'liquid_flow = "-1 mol/s"':                                                                                     [
			'unit.drum.liquid_flow',
			"can't be below 0",
		]
		'pressure = "loose"':                                                                                           [
			'unit.drum.pressure',
			'',
		]
		'outlet_flow = "1 mol/s"':                                                                                      [
			'unit.drum.outlet_flow',
			'',
		]
		'start = { T = "300 K", P = "1 bar", mole_fractions = { n-butane = 0.4, n-pentane = 0.5 } }':                   [
			'unit.drum.start.mole_fractions',
			'they sum to 0.9, not 1',
		]
		'start = { T = "300 K", P = "1 bar", mole_fractions = { n-butane = 0.7, n-pentane = 0.1 } }':                   [
			'unit.drum.start.mole_fractions',
			'they sum to 0.8, not 1',
		]
		'start = { T = "300 K", amount = "0 mol", mole_fractions = { n-butane = 0.4, n-pentane = 0.6 } }':              [
			'unit.drum.start.amount',
			'a vessel starts with something in it',
		]
		'start = { T = "300 K", amount = "1 mol", P = "1 bar", mole_fractions = { n-butane = 0.4, n-pentane = 0.6 } }': [
			'unit.drum.start',
			'',
		]
	} {
		key, why := run_refused(run_text(drum, 'opening = 0.5', ''))
		assert key.starts_with(want[0]) && why.contains(want[1]), '${drum}: ${key}: ${why}'
	}
	key, why := run_refused(run_text('', '', '').replace('"2 m3"', '"0 m3"'))
	assert key == 'unit.drum.volume' && why.starts_with('a volume of 0')
	level, _ := run_refused(run_text('', '', '').replace('level = 0.4', 'level = 1.2'))
	assert level == 'unit.drum.level'
	under, _ := run_refused(run_text('', '', '').replace('level = 0.4', 'level = -0.1'))
	assert under == 'unit.drum.level'
}

fn sizing_of(valve string) !Sizing {
	l := load_text(run_text('', valve, ''))!
	u := l.sheet.units.filter(it.unit.name == 'letdown')[0].unit
	if u is Valve {
		return u.sizing or { error('it has no opening') }
	}
	return error('not a valve')
}

fn test_a_valve_as_read() {
	assert sizing_of('opening = 0.5')! == Sizing{
		opening: 0.5
	}
	full := sizing_of('opening = "40 %"\nKv = "36 m3/h"\ncharacteristic = "equal percentage"\nxT = 0.6\nFL = 0.8')!
	assert full.opening == 0.4 && full.kind == .equal_percentage && full.xt == 0.6 && full.fl == 0.8
	assert math.abs(full.kv - 0.01) <= 1e-17
	assert sizing_of('opening = 0\ncharacteristic = "linear"')! == Sizing{}
	assert sizing_of('') or { Sizing{ opening: -1.0 } }.opening == -1.0

	for valve, want in {
		'opening = 1.1':                           'unit.letdown.opening'
		'opening = 0.5\nKv = "0 m3/h"':            'unit.letdown.Kv'
		'opening = 0.5\nKv = 10':                  'unit.letdown.Kv'
		'opening = 0.5\nxT = 0':                   'unit.letdown.xT'
		'opening = 0.5\nFL = 0':                   'unit.letdown.FL'
		'opening = 0.5\nFL = 1.5':                 'unit.letdown.FL'
		'opening = 0.5\ncharacteristic = "quick"': 'unit.letdown.characteristic'
		'Kv = "10 m3/h"':                          'unit.letdown.Kv'
	} {
		key, why := run_refused(run_text('', valve, ''))
		assert key == want, '${valve}: ${key}: ${why}'
	}
}

fn test_a_controller_as_read() {
	level := ran(level_loop)!.controllers[0]
	assert level.name == 'level' && level.reads.plain() == 'drum.level' && level.unit == ''
	assert level.set_point == 0.4 && level.moves.key == 'unit.letdown.opening' && level.direct
	assert level.lo == 0.0 && level.hi == 1.0 && level.low == 0.0 && level.high == 1.0
	assert level.gain == 2.0 && level.integral == 0.0 && level.derivative == 0.0 && level.lag == 1.0

	heat := ran('
[controller.heat]
reads = "gas.T"
set_point = "30 degC"
moves = "unit.drum.duty"
action = "reverse"
between = ["0 kW", "2 MW"]
range = ["0 degC", "100 degC"]
gain = 3
integral_time = "2 min"
derivative_time = "0.5 min"
lag = "5 s"
')!.controllers[0]
	assert !heat.direct && heat.unit == 'K' && heat.moves_unit == 'W'
	assert math.abs(heat.set_point - 303.15) <= 1e-12
	assert heat.lo == 0.0 && heat.hi == 2e6 && heat.low == 273.15 && heat.high == 373.15
	assert heat.integral == 120.0 && heat.derivative == 30.0 && heat.lag == 5.0

	// An instrument may read from no pressure at all, though no stream has that.
	pressure := ran('
[controller.pressure]
reads = "drum.P"
set_point = "2 bar"
moves = "feed.fed.flow"
action = "reverse"
between = ["50 mol/s", "150 mol/s"]
range = ["0 bar", "5 bar"]
gain = 1
')!.controllers[0]
	assert pressure.low == 0.0 && pressure.high == 5e5 && pressure.lo == 50.0

	// A difference may be nothing or less, and 5 °C of it is 5 K, wherever it's given.
	between := ran('
[controller.between]
reads = "gas.T - fed.T"
set_point = "5 degC"
moves = "unit.drum.duty"
action = "reverse"
between = ["0 kW", "2 MW"]
range = ["-20 K", "20 degC"]
gain = 3
[dynamic.x]
lasts = "10 min"
changes = [{ at = "1 min", set = "controller.between.set_point", to = "0 K" }, { at = "2 min", set = "controller.between.set_point", to = "-3 degC" }]
')!
	c := between.controllers[0]
	assert c.set_point == 5.0 && c.low == -20.0 && c.high == 20.0
	assert between.dynamics[0].changes.map(it.to) == [0.0, -3.0]
}

fn test_a_controller_refused() {
	for change, want in {
		'action = "direct"|':                            ['controller.level', 'action is missing']
		'action = "direct"|action = "up"':               ['controller.level.action', '']
		'gain = 2|gain = -2':                            ['controller.level.gain', 'a gain is above 0']
		'gain = 2|gain = 2\nintegral_time = "0 s"':      [
			'controller.level.integral_time',
			'a time above 0',
		]
		'gain = 2|gain = 2\nderivative_time = "1 m"':    [
			'controller.level.derivative_time',
			'',
		]
		'gain = 2|gain = 2\nlag = "0 s"':                ['controller.level.lag', 'a time above 0']
		'gain = 2|gain = 2\nbetween = [0.6, 0.9]':       ['controller.level.between',
			'is outside 0.6 to 0.9']
		'gain = 2|gain = 2\nbetween = [0.1, 0.4]':       ['controller.level.between',
			'is outside 0.1 to 0.4']
		'gain = 2|gain = 2\nbetween = [0.9, 0.1]':       ['controller.level.between', 'must be below']
		'gain = 2|gain = 2\nbetween = [0, 0.5, 1]':      ['controller.level.between', 'two values']
		'gain = 2|gain = 2\nbetween = [0, 1.5]':         ['controller.level.between', 'opening']
		'gain = 2|gain = 2\nbias = 0.1':                 ['controller.level.bias', '']
		'"drum.level"|"drum.depth"':                     ['controller.level.reads', '']
		'"drum.level"|"drum.P"':                         ['controller.level.set_point', '']
		'"unit.letdown.opening"|"unit.letdown.open"':    ['controller.level.moves', '']
		'"unit.letdown.opening"|"unit.drum.volume"':     ['controller.level.moves', "a run can't change"]
		'"unit.letdown.opening"|"unit.drum.level"':      ['controller.level.moves', "a run can't change"]
		'"unit.letdown.opening"|"unit.warmer.outlet_T"': ['controller.level.moves', 'spec warm varies']
		'"unit.letdown.opening"|"unit.drum.duty"':       ['controller.level.between',
			'give the least and the most']
	} {
		old, new := change.split_once('|') or { panic(change) }
		assert level_loop.contains(old)
		key, why := run_refused(run_text('', 'opening = 0.5', level_loop.replace(old, new)))
		assert key == want[0], '${change}: ${key}: ${why}'
		assert why.contains(want[1]), '${change}: ${why}'
	}
	key, why := run_refused(run_text('', 'opening = 0.5', level_loop.replace('reads = "drum.level"\nset_point = 0.4',
		'reads = "drum.P"\nset_point = "2 bar"')))
	assert key == 'controller.level.range' && why.contains('give the range')
	// Only an instrument reads from nothing, and none from below it.
	on_p := level_loop.replace('reads = "drum.level"\nset_point = 0.4', 'reads = "drum.P"\nset_point = "2 bar"')
	below, less := run_refused(run_text('', 'opening = 0.5', on_p + 'range = ["-1 bar", "5 bar"]\n'))
	assert below == 'controller.level.range' && less.contains('-100000.0 Pa'), less
	moved, none_left := run_refused(run_text('', 'opening = 0.5', on_p.replace('"unit.letdown.opening"',
		'"unit.letdown.outlet_P"') + 'range = ["0 bar", "5 bar"]\nbetween = ["0 bar", "2 bar"]\n'))
	assert moved == 'controller.level.between' && none_left.contains('0.0 Pa, not above zero'), none_left
	twice, both := run_refused(run_text('', 'opening = 0.5', level_loop + level_loop.replace('.level]',
		'.other]')))
	assert twice == 'controller.other.moves' && both.contains('two controllers')
}

fn run_of(rest string) !DynamicPlan {
	return ran(level_loop + '\n[dynamic.r]\n' + rest)!.dynamics[0]
}

fn test_a_run_as_read() {
	plain := run_of('lasts = "10 min"')!
	assert plain.name == 'r' && plain.lasts == 600.0 && plain.every == 6.0 && plain.steady
	assert plain.tol == 1e-6 && plain.changes.len == 0 && plain.record.len == 0

	r := run_of('lasts = "1 h"
every = "30 s"
from = "start"
tol = 1e-8
changes = [
	{ at = "0 s", set = "feed.fed.flow", to = "432 kmol/h" },
	{ at = "10 min", set = "controller.level.set_point", to = "50 %", over = "5 min" },
	{ at = "900.0000001 s", set = "controller.level.set_point", to = 0.3 },
	{ at = "20 min", set = "feed.fed.T", to = "36.85 degC" },
]
record = { split = "gas.F/fed.F", level = "drum.level", duty = "drum.duty" }')!
	assert r.lasts == 3600.0 && r.every == 30.0 && !r.steady && r.tol == 1e-8
	assert r.changes.len == 4
	assert r.changes[0].at == 0.0 && r.changes[0].until == 0.0 && r.changes[0].controller == -1
	assert math.abs(r.changes[0].to - 120.0) <= 1e-13
	assert r.changes[1].controller == 0 && r.changes[1].until == 900.0 && r.changes[1].to == 0.5
	// One that starts as another ends, but for its last digits, starts as it ends.
	assert r.changes[2].at == 900.0 && r.changes[2].until == 900.0
	assert math.abs(r.changes[3].to - 310.0) <= 1e-12
	assert r.record.map(it.name) == ['split', 'level', 'duty'] && r.record.map(it.unit) == ['',
		'', 'W']
}

fn test_a_run_refused() {
	for rest, want in {
		'every = "1 s"':                                                                                                                                            [
			'dynamic.r',
			'lasts is missing',
		]
		'lasts = "0 s"':                                                                                                                                            [
			'dynamic.r.lasts',
			'lasts some time',
		]
		'lasts = "10 m"':                                                                                                                                           [
			'dynamic.r.lasts',
			'',
		]
		'lasts = "1 h"\nevery = "0 s"':                                                                                                                             [
			'dynamic.r.every',
			'at most 100000 times',
		]
		'lasts = "1 h"\nevery = "10 ms"':                                                                                                                           [
			'dynamic.r.every',
			'at most 100000 times',
		]
		'lasts = "1 h"\nfrom = "rest"':                                                                                                                             [
			'dynamic.r.from',
			'',
		]
		'lasts = "1 h"\ntol = 1e-12':                                                                                                                               [
			'dynamic.r.tol',
			'from 1e-10 to 1e-2',
		]
		'lasts = "1 h"\ntol = 0.1':                                                                                                                                 [
			'dynamic.r.tol',
			'from 1e-10 to 1e-2',
		]
		'lasts = "1 h"\nstep = "1 s"':                                                                                                                              [
			'dynamic.r.step',
			'',
		]
		'lasts = "1 h"\nrecord = { x = "drum.depth" }':                                                                                                             [
			'dynamic.r.record.x',
			'column',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 h", set = "feed.fed.flow", to = "1 mol/s" }]':                                                                         [
			'dynamic.r.changes[0].at',
			'outside the run',
		]
		'lasts = "1 h"\nchanges = [{ at = "-1 s", set = "feed.fed.flow", to = "1 mol/s" }]':                                                                        [
			'dynamic.r.changes[0].at',
			'outside the run',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", over = "-1 s", set = "feed.fed.flow", to = "1 mol/s" }]':                                                          [
			'dynamic.r.changes[0].over',
			'',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "feed.fed.flow", to = "1 K" }]':                                                                             [
			'dynamic.r.changes[0].to',
			'',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "feed.fed.flow", to = "-1 mol/s" }]':                                                                        [
			'dynamic.r.changes[0].to',
			'',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "feed.fed.flw", to = "1 mol/s" }]':                                                                          [
			'dynamic.r.changes[0].set',
			'',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "unit.drum.volume", to = "1 m3" }]':                                                                         [
			'dynamic.r.changes[0].set',
			"a run can't change",
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "unit.warmer.outlet_T", to = "350 K" }]':                                                                    [
			'dynamic.r.changes[0].set',
			'spec warm varies',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "unit.letdown.opening", to = 0.6 }]':                                                                        [
			'dynamic.r.changes[0].set',
			'controller level moves',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "controller.level.gain", to = 3 }]':                                                                         [
			'dynamic.r.changes[0].set',
			'by its set_point',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "controller.levl.set_point", to = 0.3 }]':                                                                   [
			'dynamic.r.changes[0].set',
			'no controller.levl',
		]
		'lasts = "1 h"\nchanges = [{ at = "1 s", set = "feed.fed.flow", to = "1 mol/s" }, { at = "1 s", set = "feed.fed.flow", to = "2 mol/s" }]':                  [
			'dynamic.r.changes',
			'changes twice at 1 s',
		]
		'lasts = "1 h"\nchanges = [{ at = "30 s", set = "feed.fed.flow", to = "1 mol/s" }, { at = "1 s", set = "feed.fed.flow", to = "2 mol/s", over = "1 min" }]': [
			'dynamic.r.changes',
			'is still changing, from 1 s until 61 s, when it changes again at 30 s',
		]
	} {
		key, why := run_refused(run_text('', 'opening = 0.5', level_loop + '\n[dynamic.r]\n' + rest))
		assert key == want[0], '${rest}: ${key}: ${why}'
		assert why.contains(want[1]), '${rest}: ${why}'
	}
}

// Two controllers' set points, and two inputs, may change at once.
fn test_two_things_may_change_at_once() {
	r := run_of('lasts = "1 h"
changes = [
	{ at = "1 s", set = "feed.fed.flow", to = "90 mol/s", over = "1 min" },
	{ at = "1 s", set = "feed.fed.T", to = "310 K", over = "1 min" },
	{ at = "1 s", set = "controller.level.set_point", to = 0.5 },
]')!
	assert r.changes.len == 3
}

fn test_an_earlier_format_has_none_of_it() {
	old := run_text('', '', '').replace('format = 10', 'format = 9')
	key, _ := run_refused(old)
	assert key == 'unit.drum.volume'
	bare := old.replace('volume = "2 m3"\nlevel = 0.4\n', '')
	load_text(bare)!
	for rest, want in {
		level_loop:                       'controller'
		'\n[dynamic.r]\nlasts = "1 h"\n': 'dynamic'
	} {
		at, why := run_refused(bare + rest)
		assert at == want && why.contains('format 10'), '${at}: ${why}'
	}
	valve, _ := run_refused(bare.replace('outlet_P = "1 bar"\n', 'outlet_P = "1 bar"\nopening = 0.5\n'))
	assert valve == 'unit.letdown.opening'
	tank, why := run_refused(bare + '\n[unit.tank]\ntype = "tank"\nin = "gas"\nout = "held"\nvolume = "1 m3"\nT = "300 K"\nP = "1 bar"\n')
	assert tank == 'unit.tank.type' && why.contains('format 10')
}

// What means nothing without a drum's volume, or a valve's opening, is refused where it
// is, saying what it needs.
fn test_a_vessels_keys_need_its_volume() {
	bare := run_text('', '', '').replace('volume = "2 m3"\nlevel = 0.4\n', '')
	load_text(bare)!
	for line in ['level = 0.5', 'shape = "lying"', 'height_to_diameter = 2', 'pressure = "held"',
		'vapour_flow = "1 mol/s"', 'liquid_flow = "1 mol/s"', 'start = { T = "300 K" }'] {
		key, why := run_refused(bare.replace('duty = "1 MW"\n', 'duty = "1 MW"\n${line}\n'))
		assert key == 'unit.drum.' + line.all_before(' ')
		assert why.ends_with('without its volume: give volume too'), why
	}
	for line in ['Kv = "36 m3/h"', 'characteristic = "linear"', 'xT = 0.7', 'FL = 0.9'] {
		key, why := run_refused(run_text('', line, ''))
		assert key == 'unit.letdown.' + line.all_before(' ')
		assert why.ends_with('its opening: give opening too'), why
	}
}

// A tank left without `in` has no inlet, and one given "" has one to join.
fn test_a_tanks_open_inlet() {
	tank := '\n[unit.tank]\ntype = "tank"\nIN\nout = ""\nvolume = "1 m3"\nT = "300 K"\nP = "1 bar"\n'
	for line, ports in {
		'':                []string{}
		'in = []':         []string{}
		'in = ""':         ['in1']
		'in = [""]':       ['in1']
		'in = ["gas"]':    ['in1']
		'in = ["gas",""]': ['in1', 'in2']
	} {
		l := load_text(run_text('', '', '') + tank.replace('IN', line))!
		u := l.sheet.units.filter(it.unit.name == 'tank')[0].unit
		assert u.inlet_ports() == ports, line
		l.solve() or {
			assert err.msg().contains('is open'), err.msg()
			continue
		}
		assert false, line
	}
}

// What a file has, written back and read again, is the same runs.
fn test_written_and_read_again() {
	text := run_text('shape = "lying"\npressure = "held"\nliquid_flow = "1 mol/s"', 'opening = 0.5\nKv = "36 m3/h"',
		level_loop + '\n[dynamic.r]\nlasts = "1 h"\nchanges = [{ at = "1 s", set = "feed.fed.flow", to = "90 mol/s", over = "1 min" }]\nrecord = { x = "drum.level" }\n')
	a := load_text(text)!
	b := load_text(a.write())!
	assert a.dynamics[0].changes.map([it.at, it.until, it.to]) == b.dynamics[0].changes.map([
		it.at,
		it.until,
		it.to,
	])
	assert a.dynamics[0].record.map(it.expr.plain()) == b.dynamics[0].record.map(it.expr.plain())
	assert a.controllers.map([it.set_point, it.lo, it.hi, it.gain]) == b.controllers.map([
		it.set_point,
		it.lo,
		it.hi,
		it.gain,
	])
}

// A vessel's T and P are its own names, unless a stream has its name: then they're the
// stream's, as they are for any other unit.
fn test_a_vessel_named_as_a_stream() {
	text := run_text('', 'opening = 0.5', '').replace('"liquid"', '"drum"')
	for file, own in {
		run_text('', 'opening = 0.5', ''): 'a vessel'
		text:                              'a stream'
	} {
		l := load_text(file) or { panic('${own}: ${err.msg()}') }
		names := l.variables.context.variables.map(it.name)
		for name in ['drum.T', 'drum.P', 'drum.level', 'drum.amount'] {
			assert names.filter(it == name).len == 1, '${own}: ${name}'
		}
	}
}
