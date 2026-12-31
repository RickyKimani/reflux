module dynamics

import flowsheet

// What sets each flow in a run (D20). A vessel cuts the flowsheet: what leaves one
// follows from what it holds, so from every vessel's outlet and every feed a path runs
// to the next vessel or out, and one thing on it sets its flow. The rest is calculated
// along the way, each unit after what goes into it.

// Setter is what sets a path's flow.
enum Setter {
	feed  // the feed's own
	drawn // a flow the vessel's outlet is given
	valve // a valve, by its opening and the pressures
	holds // whatever keeps the vessel's pressure
}

// Path is what leaves a feed or a vessel's outlet, as far as what sets its flow.
struct Path {
	name   string // the stream it begins with
	feed   int = -1 // the feed, or
	vessel int = -1 // the vessel it leaves,
	port   int // and by which outlet
	setter Setter
	before []int // the units between it and its valve
	valve  int = -1
	// The vessel the valve lets into, and how far above its pressure the valve's
	// outlet is, Pa. With none, the valve's outlet pressure is the file's.
	into int = -1
	over f64
}

// Task is one thing to calculate at an instant: a path, a unit, or what a vessel does.
struct Task {
	path   int = -1
	unit   int = -1
	vessel int = -1
}

// Network is a flowsheet as a run takes it.
struct Network {
	paths []Path
	tasks []Task
}

// settled names the units a run takes as settled at once (D19), or refuses.
fn settled(l flowsheet.Loaded, vessels []Vessel) ![]string {
	mut out := []string{}
	for i, p in l.sheet.units {
		if vessels.any(it.unit == i) {
			continue
		}
		if l.types[i] == 'column' {
			return refuse(p.unit.name, "a column's trays hold minutes of liquid, so a run can't take it as settled at once, and doesn't take their holdup yet")
		}
		if l.types[i] == 'extractor' {
			return refuse(p.unit.name, "an extractor's stages hold minutes of liquid, so a run can't take it as settled at once, and doesn't take their holdup yet")
		}
		out << p.unit.name
	}
	return out
}

// no_closed_loop refuses a flowsheet with a closed loop (M16's D18): what goes round one
// is given for a steady state, and in a run its pressures would have to drive it.
fn no_closed_loop(l flowsheet.Loaded) ! {
	for x in l.sheet.loops {
		return refuse('', "a run through time doesn't take a closed loop, loop ${x.name}: what goes round it is given, and in a run its pressures would have to drive it")
	}
}

fn refuse(unit string, why string) IError {
	return flowsheet.FlowsheetError{
		kind:   .bad_specification
		unit:   unit
		reason: why
	}
}

// opened is a unit's sizing, if it's a valve with an opening.
fn opened(u flowsheet.Unit) ?flowsheet.Sizing {
	if u is flowsheet.Valve {
		return u.sizing
	}
	return none
}

// network finds each path's setter, and the order things are calculated in.
fn network(l flowsheet.Loaded, vessels []Vessel) !Network {
	units := l.sheet.units
	mut takers := map[string]int{}
	for i, p in units {
		for name in p.inlets {
			takers[name] = i
		}
	}
	mut paths := []Path{}
	for i, f in l.sheet.feeds {
		paths << set_by(l, vessels, takers, Path{ name: f.name, feed: i })!
	}
	for v, x in vessels {
		for k, name in units[x.unit].outlets {
			paths << set_by(l, vessels, takers, Path{ name: name, vessel: v, port: k })!
		}
	}
	for i, p in units {
		if opened(p.unit) != none && !paths.any(it.valve == i) {
			return refuse(p.unit.name, "its opening can't set a flow here: that takes a feed's or a vessel's outlet of its own, with nothing joining or leaving on the way to it")
		}
	}
	return Network{paths, ordered(l, vessels, paths)!}
}

// set_by finds what sets a path's flow: exactly one thing.
fn set_by(l flowsheet.Loaded, vessels []Vessel, takers map[string]int, from Path) !Path {
	mut by := []string{}
	mut path := from
	whose := if from.vessel >= 0 { vessels[from.vessel].name } else { from.name }
	if from.vessel >= 0 {
		v := vessels[from.vessel]
		port := l.sheet.units[v.unit].unit.outlet_ports()[from.port]
		if v.holds.drawn.any(it.port == port) {
			by << 'the flow it is given'
			path = Path{
				...path
				setter: .drawn
			}
		}
		if v.constant != .nothing && (port == 'vapour' || v.holds.full) {
			by << 'its steady pressure'
			path = Path{
				...path
				setter: .holds
			}
		}
	}
	mut before := []int{}
	mut name := from.name
	for _ in 0 .. l.sheet.units.len {
		i := takers[name] or { break }
		p := l.sheet.units[i]
		if vessels.any(it.unit == i) || p.inlets.len != 1 || p.outlets.len != 1 {
			break
		}
		if _ := opened(p.unit) {
			by << 'valve ${p.unit.name}'
			if path.valve < 0 {
				into, over := lets_into(l, vessels, takers, i)
				path = Path{
					...path
					setter: .valve
					before: before.clone()
					valve:  i
					into:   into
					over:   over
				}
			}
		}
		before << i
		name = p.outlets[0]
	}
	if from.feed >= 0 && by.len == 0 {
		return path
	}
	if by.len == 0 {
		return refuse(whose, 'nothing sets the flow of ${from.name}, out of it: give a valve on it an opening, or give it ${given_as(l, vessels, from)}')
	}
	if by.len > 1 {
		return refuse(whose, '${by.join(' and ')} would both set the flow of ${from.name}')
	}
	return path
}

// given_as is the keys that would set an outlet's flow.
fn given_as(l flowsheet.Loaded, vessels []Vessel, path Path) string {
	v := vessels[path.vessel]
	port := l.sheet.units[v.unit].unit.outlet_ports()[path.port]
	key := if port == 'out' { 'outlet_flow' } else { '${port}_flow' }
	return if port == 'vapour' { '${key}, or pressure = "held"' } else { key }
}

// lets_into is the vessel after a valve, and how far above its pressure the valve's
// outlet is: through units of one pressure or a fixed drop. Past any other the valve's
// outlet pressure is its own.
fn lets_into(l flowsheet.Loaded, vessels []Vessel, takers map[string]int, valve int) (int, f64) {
	mut over := 0.0
	mut name := l.sheet.units[valve].outlets[0]
	for _ in 0 .. l.sheet.units.len {
		i := takers[name] or { return -1, 0.0 }
		for v, x in vessels {
			if x.unit == i {
				return v, over
			}
		}
		p := l.sheet.units[i]
		if p.outlets.len != 1 {
			return -1, 0.0
		}
		over += falls(p.unit) or { return -1, 0.0 }
		name = p.outlets[0]
	}
	return -1, 0.0
}

// falls is how far a unit's outlet is below its inlet, Pa, where that's fixed.
fn falls(u flowsheet.Unit) ?f64 {
	if u is flowsheet.Mixer {
		return if u.outlet_p == 0.0 { ?f64(0.0) } else { none }
	}
	if u is flowsheet.Heater {
		return u.pressure_drop
	}
	if u is flowsheet.Pump {
		return if u.mode == .delta_p { ?f64(-u.value) } else { none }
	}
	if u is flowsheet.Compressor {
		return if u.mode == .delta_p { ?f64(-u.value) } else { none }
	}
	if u is flowsheet.Expander {
		return if u.mode == .delta_p { ?f64(u.value) } else { none }
	}
	if u is flowsheet.Valve {
		return if u.mode == .delta_p { ?f64(u.value) } else { none }
	}
	return none
}

// ordered is everything to calculate, each after what it needs. What's left goes round
// with no vessel on the way.
fn ordered(l flowsheet.Loaded, vessels []Vessel, paths []Path) ![]Task {
	units := l.sheet.units
	mut left := []Task{}
	mut taken := []int{}
	for k, p in paths {
		left << Task{
			path: k
		}
		if p.valve >= 0 {
			taken << p.before
			taken << p.valve
		}
	}
	for v, x in vessels {
		left << Task{
			vessel: v
		}
		taken << x.unit
	}
	for i in 0 .. units.len {
		if i !in taken {
			left << Task{
				unit: i
			}
		}
	}
	mut made := map[string]bool{}
	mut out := []Task{}
	for left.len > 0 {
		mut next := -1
		for q, task in left {
			mut needs := []string{}
			if task.path >= 0 && paths[task.path].setter == .holds {
				// It lets out what everything else in and out leaves over.
				p := units[vessels[paths[task.path].vessel].unit]
				needs << p.inlets
				needs << p.outlets.filter(it != paths[task.path].name)
			}
			if task.unit >= 0 {
				needs << units[task.unit].inlets
			}
			if task.vessel >= 0 {
				needs << units[vessels[task.vessel].unit].inlets
				needs << units[vessels[task.vessel].unit].outlets
			}
			if needs.all(made[it]) {
				next = q
				break
			}
		}
		if next < 0 {
			mut names := []string{}
			for task in left {
				if task.unit >= 0 {
					names << units[task.unit].unit.name
				}
				if task.vessel >= 0 {
					names << vessels[task.vessel].name
				}
			}
			return refuse('', '${names.join(', ')} go round with nothing on the way that holds anything: give one a volume, or let a flow into a vessel held at its pressure be set elsewhere')
		}
		task := left[next]
		left.delete(next)
		if task.path >= 0 {
			p := paths[task.path]
			made[p.name] = true
			if p.valve >= 0 {
				for i in p.before {
					made[units[i].outlets[0]] = true
				}
				made[units[p.valve].outlets[0]] = true
			}
		}
		if task.unit >= 0 {
			for name in units[task.unit].outlets {
				made[name] = true
			}
		}
		out << task
	}
	return out
}
