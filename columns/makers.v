module columns

import flowsheet
import math
import quantity
import toml.ast

// The columns' tables in a flowsheet file (D14, format 6), each a unit type
// with a maker, which the command line gives flowsheet.load (M4's D1).
// docs/flowsheet-format.md describes the keys.

// makers is the columns' unit types.
pub fn makers() map[string]flowsheet.Maker {
	return {
		'column':          flowsheet.Maker(make_column)
		'shortcut_column': make_shortcut
		'extractor':       make_extractor
	}
}

// format_6 refuses a column in a file of an earlier format.
fn format_6(s flowsheet.Section) ! {
	if s.context.format < 6 {
		return s.fail('type', 'a column needs format 6 (M7), and this file is format ${s.context.format}',
			[])
	}
}

// members is the fluid's components' names, as a spec names them, and
// keys the file's own names for them.
fn members(s flowsheet.Section) ([]string, map[string]int) {
	mut keys := map[string]int{}
	for i, name in s.components {
		keys[name] = i
	}
	return s.context.records.map(it.name), keys
}

// component_of is a component's index by any name the file or its record
// gives it.
fn component_of(s flowsheet.Section, key string, name string) !int {
	names, keys := members(s)
	if i := keys[name] {
		return i
	}
	for i, m in names {
		if m == name || m.to_lower() == name.to_lower() {
			return i
		}
	}
	return s.fail(key, 'no component ${name}', quantity.closest(name, s.components))
}

fn make_column(mut s flowsheet.Section) !flowsheet.Unit {
	format_6(s)!
	stages := int(s.integer('stages')!)
	if stages < 1 {
		return s.fail('stages', 'a column needs at least one stage, not ${stages}', [])
	}
	counted := !s.lacks_key('stages')
	// Each feed's inlet port and its stage.
	mut fs := s.child('feeds')!
	mut feeds := []Feed{}
	for port in fs.table.keys() {
		stage := int(fs.integer(port)!)
		if fs.lacks_key(port) {
			feeds << Feed{
				name:  port
				stage: 1
			}
			continue
		}
		if stage < 1 || (stage > stages && counted) {
			return fs.fail(port, 'feed ${port} is on stage ${stage}, outside 1 to ${stages}',
				[])
		}
		feeds << Feed{
			name:  port
			stage: stage
		}
	}
	if feeds.len == 0 {
		if !s.lack('feeds', "a column needs a feed: give its inlet's stage") {
			return s.fail('feeds', 'a column needs a feed', [])
		}
		// Its inlets by the streams `in` lists, one at least.
		n := if s.has('in') { s.strings('in')!.len } else { 1 }
		for k in 0 .. math.max(n, 1) {
			feeds << Feed{
				name:  if k == 0 { 'feed' } else { 'feed${k + 1}' }
				stage: 1
			}
		}
	}
	condenser := match s.word('condenser', ['total', 'partial', 'partial-mixed', 'none'])! {
		'total' { Condenser.total }
		'partial' { Condenser.partial }
		'partial-mixed' { Condenser.partial_mixed }
		'none' { Condenser.none }
		else {
			return s.fail('condenser', 'a condenser is total, partial, partial-mixed or none', [])
		}
	}
	reboiler := match s.word('reboiler', ['partial', 'none'])! {
		'partial' { Reboiler.partial }
		'none' { Reboiler.none }
		else { return s.fail('reboiler', 'a reboiler is partial or none', []) }
	}
	// The pressures: the top stage's, then a drop or the bottom's, and the
	// condenser's own.
	top := s.quantity('pressure', .pressure)!
	if s.has('pressure_drop') && s.has('bottom_pressure') {
		return s.fail('bottom_pressure', 'give a pressure drop or the bottom pressure, not both',
			[])
	}
	pressure := Pressure{
		top:       top
		drop:      if s.has('pressure_drop') {
			s.quantity('pressure_drop', .pressure_difference)!
		} else {
			0.0
		}
		bottom:    if s.has('bottom_pressure') {
			s.quantity('bottom_pressure', .pressure)!
		} else {
			0.0
		}
		condenser: if s.has('condenser_pressure') {
			s.quantity('condenser_pressure', .pressure)!
		} else {
			0.0
		}
	}
	// The trays' Murphree efficiency, and any run of stages' own (M16's D12).
	for key in ['efficiency', 'efficiencies'] {
		if s.has(key) && s.context.format < 11 {
			return s.fail(key, "a tray's efficiency needs format 11 (M16), and this file is format ${s.context.format}",
				[])
		}
	}
	efficiency := if s.has('efficiency') { s.fraction('efficiency')! } else { 1.0 }
	mut efficiencies := []Efficiency{}
	if s.has('efficiencies') {
		for mut e in s.tables('efficiencies')! {
			efficiencies << Efficiency{
				from:  int(e.integer('from')!)
				to:    int(e.integer('to')!)
				value: e.fraction('efficiency')!
			}
			e.finish()!
		}
	}
	// A total condenser's subcooled reflux: to a T, or by a margin.
	if s.has('reflux_T') && s.has('subcooling') {
		return s.fail('subcooling', 'subcool the reflux to a T or by a margin, not both', [])
	}
	subcool_t := if s.has('reflux_T') { s.quantity('reflux_T', .temperature)! } else { 0.0 }
	margin := if s.has('subcooling') {
		s.quantity('subcooling', .temperature_difference)!
	} else {
		0.0
	}
	// Draws: a port, a stage, a phase, and a rate as a flow or a fraction,
	// or none, for a draw a spec fixes.
	mut draws := []Draw{}
	if s.has('draws') {
		for mut d in s.tables('draws')! {
			port := d.text('port')!
			stage := int(d.integer('stage')!)
			phase := match d.word('phase', ['liquid', 'vapour'])! {
				'liquid' { Phase.liquid }
				'vapour' { Phase.vapour }
				else { return d.fail('phase', 'a draw takes liquid or vapour', []) }
			}
			mut rate := 0.0
			mut fraction := 0.0
			if d.has('rate') {
				if (d.table['rate'] or { ast.Value(ast.Null{}) }) is ast.Number {
					fraction = d.fraction('rate')!
				} else {
					rate = d.quantity('rate', .molar_flow)!
				}
			}
			d.finish()!
			draws << Draw{
				name:     port
				stage:    stage
				phase:    phase
				rate:     rate
				fraction: fraction
			}
		}
	}
	mut heaters := []Heater{}
	if s.has('heaters') {
		for mut h in s.tables('heaters')! {
			heaters << Heater{
				name:  h.text('name')!
				stage: int(h.integer('stage')!)
				duty:  h.quantity('duty', .power)!
			}
			h.finish()!
		}
	}
	specs := if s.has('specs') { s.strings('specs')! } else { []string{} }
	mut estimates := Estimates{}
	if s.has('estimates') {
		mut e := s.child('estimates')!
		estimates = Estimates{
			t_top:        if e.has('T_top') { e.quantity('T_top', .temperature)! } else { 0.0 }
			t_bottom:     if e.has('T_bottom') {
				e.quantity('T_bottom', .temperature)!
			} else {
				0.0
			}
			distillate:   if e.has('distillate') {
				e.quantity('distillate', .molar_flow)!
			} else {
				0.0
			}
			bottoms:      if e.has('bottoms') { e.quantity('bottoms', .molar_flow)! } else { 0.0 }
			reflux_ratio: if e.has('reflux_ratio') { e.number('reflux_ratio')! } else { 0.0 }
		}
		e.finish()!
	}
	method := if s.has('method') {
		match s.word('method', ['auto', 'newton', 'inside-out'])! {
			'auto' { Method.auto }
			'newton' { Method.newton }
			'inside-out' { Method.inside_out }
			else { return s.fail('method', "a column's method is auto, newton or inside-out", []) }
		}
	} else {
		Method.auto
	}
	names, keys := members(s)
	config := Config{
		stages:         stages
		condenser:      condenser
		reboiler:       reboiler
		feeds:          feeds
		draws:          draws
		heaters:        heaters
		pressure:       pressure
		efficiency:     efficiency
		efficiencies:   efficiencies
		subcool_t:      subcool_t
		subcool_margin: margin
		specs:          specs
		keys:           keys
		groups:         s.spreads.map(Group{it.name, it.first, it.mole.len})
		estimates:      estimates
	}
	unit := ColumnUnit{
		name:   s.name
		config: config
		method: method
	}
	// Fewer specs than it takes is still to do; more is wrong. How many it
	// takes isn't known until its ends are.
	whole := !s.lacks_any()
	mut short := false
	if !s.lacks_key('condenser') && !s.lacks_key('reboiler') {
		dof := degrees_of_freedom(config)
		if specs.len < dof {
			short = s.lack('specs', 'it takes ${dof} ${if dof == 1 {
				'specification'
			} else {
				'specifications'
			}}, and has ${if specs.len == 0 {
				'none'
			} else {
				specs.len.str()
			}} yet')
		}
	}
	if !whole {
		return unit
	}
	// Laid out once with stand-in feeds, so that what needs no fluid or
	// feed is refused here, at this table: a stage out of range, a draw on
	// the condenser, the specs' count, names and units.
	mut probe := []Feed{}
	for f in feeds {
		probe << Feed{
			...f
			flows: []f64{len: names.len, init: 1.0}
		}
	}
	col := layout(Config{
		...config
		feeds: probe
		short: short
	}, names) or {
		key := if err.msg().starts_with('spec') || err.msg().contains('degrees of freedom') {
			'specs'
		} else if err.msg().contains('efficienc') {
			if err.msg().contains("the trays'") { 'efficiency' } else { 'efficiencies' }
		} else {
			''
		}
		return s.fail(key, err.msg(), [])
	}
	// Each spec whose right side is a number with its unit can be varied,
	// as unit.NAME.specs[k], by a study or a flowsheet's spec (M8's D4).
	bound := col.specs
	for k, spec in bound.specs {
		mut used := []int{}
		slots_in(spec.equation.rhs, spec.equation.rhs.root, mut used)
		if used.len == 0 && spec.equation.rhs.nodes.all(it.kind != .def) {
			s.note('specs[${k}]', spec.equation.rhs.eval(&bound.defs, []f64{len: bound.slots.len}),
				spec.equation.rhs.dim)
		}
	}
	return unit
}

fn make_shortcut(mut s flowsheet.Section) !flowsheet.Unit {
	format_6(s)!
	lk := component_of(s, 'light_key', s.text('light_key')!)!
	hk := component_of(s, 'heavy_key', s.text('heavy_key')!)!
	rec := s.fractions('recoveries')!
	if rec.len != 2 && !s.lacks_key('recoveries') {
		return s.fail('recoveries', "it's the light key's and the heavy key's fractions in the distillate, two of them",
			[])
	}
	key := s.one_of(['reflux_factor', 'reflux_ratio'])!
	factor := if key == 'reflux_factor' { s.number(key)! } else { 0.0 }
	ratio := if key == 'reflux_ratio' { s.number(key)! } else { 0.0 }
	condenser := match s.word('condenser', ['total', 'partial'])! {
		'total' { ShortcutCondenser.total }
		'partial' { ShortcutCondenser.partial }
		else { return s.fail('condenser', "a shortcut column's condenser is total or partial", []) }
	}
	return ShortcutUnit{
		name: s.name
		spec: ShortcutSpec{
			light_key:     lk
			heavy_key:     hk
			lk_recovery:   rec[0]
			hk_recovery:   rec[1]
			reflux_factor: factor
			reflux_ratio:  ratio
			pressure:      s.quantity('pressure', .pressure)!
			condenser:     condenser
		}
	}
}
