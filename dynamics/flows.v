module dynamics

import flowsheet

// What sets each flow, as a list (M13 step 17): a run is refused at the first path it
// can't take, and the application's form shows them all, before Run is pressed.

// Flow is what leaves a feed or a vessel, and what sets how much.
pub struct Flow {
pub:
	stream  string // the stream it begins with
	from    string // the feed's or the vessel's name
	is_feed bool
	// along are the streams from there on, the first among them, as far as the next
	// vessel, into, or out of the flowsheet, where into is ''.
	along []string
	into  string
	// setter is 'feed', 'given', 'valve' or 'pressure', and '' where nothing does, or more
	// than one, why saying so.
	setter string
	// key is the input that says how much, '' for a vessel held at its pressure.
	key string
	why string
	// gives are the keys of the vessel's own that would set it.
	gives []string
}

// Flows are a flowsheet's, and why it couldn't be run at all, whatever set them.
pub struct Flows {
pub:
	flows []Flow
	why   string
	unit  string // the unit that's of, or ''
}

// flows is what sets each flow of a flowsheet in a run.
pub fn flows(l flowsheet.Loaded) Flows {
	no_closed_loop(l) or { return flows_refused([], err) }
	vessels, _ := vessels_of(l) or { return flows_refused([], err) }
	units := l.sheet.units
	mut takers := map[string]int{}
	for i, p in units {
		for name in p.inlets {
			takers[name] = i
		}
	}
	mut from := []Path{}
	for i, f in l.sheet.feeds {
		from << Path{
			name: f.name
			feed: i
		}
	}
	for v, x in vessels {
		for k, name in units[x.unit].outlets {
			from << Path{
				name:   name
				vessel: v
				port:   k
			}
		}
	}
	mut out := []Flow{}
	for p in from {
		out << flow_of(l, vessels, takers, p)
	}
	if !out.any(it.why != '') {
		settled(l, vessels) or { return flows_refused(out, err) }
		network(l, vessels) or { return flows_refused(out, err) }
	}
	return Flows{
		flows: out
	}
}

fn flows_refused(out []Flow, err IError) Flows {
	if err is flowsheet.FlowsheetError {
		return Flows{out, err.reason, err.unit}
	}
	return Flows{out, err.msg(), ''}
}

// flow_of is one path, with what sets it or why nothing does.
fn flow_of(l flowsheet.Loaded, vessels []Vessel, takers map[string]int, from Path) Flow {
	units := l.sheet.units
	mut along := [from.name]
	mut into := ''
	for along.len <= units.len {
		i := takers[along.last()] or { break }
		if vessels.any(it.unit == i) {
			into = units[i].unit.name
			break
		}
		if units[i].outlets.len != 1 {
			break
		}
		along << units[i].outlets[0]
	}
	mut out := Flow{
		stream:  from.name
		from:    from.name
		is_feed: from.feed >= 0
		along:   along
		into:    into
	}
	mut port := ''
	if from.vessel >= 0 {
		v := vessels[from.vessel]
		port = units[v.unit].unit.outlet_ports()[from.port]
		key := if port == 'out' { 'outlet_flow' } else { '${port}_flow' }
		out = Flow{
			...out
			from:  v.name
			gives: if port == 'vapour' { [key, 'pressure'] } else { [key] }
		}
	}
	p := set_by(l, vessels, takers, from) or {
		return Flow{
			...out
			why: if err is flowsheet.FlowsheetError { err.reason } else { err.msg() }
		}
	}
	setter, key := match p.setter {
		.feed { 'feed', 'feed.${from.name}.flow' }
		.drawn { 'given', 'unit.${out.from}.${out.gives[0]}' }
		.valve { 'valve', 'unit.${units[p.valve].unit.name}.opening' }
		.holds { 'pressure', '' }
	}
	return Flow{
		...out
		setter: setter
		key:    key
	}
}
