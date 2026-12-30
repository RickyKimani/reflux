module flowsheet

import thermo

// Placed is a unit in a flowsheet, with the stream on each of its ports.
pub struct Placed {
pub:
	unit    Unit
	inlets  []string // stream names, in the order of inlet_ports; '' for an open port
	outlets []string // stream names, in the order of outlet_ports; '' for an open port
	// model is the unit's model, a file's [model.NAME], and fluid its fluid;
	// '' and none for the flowsheet's own (M7's D16).
	model string
	fluid ?thermo.Fluid
	// lacks are the settings its table still leaves out (lacks.v): the unit
	// was made with stand-ins for them, for its ports, and never calculates.
	lacks []Lack
}

// Feed is a stream that enters the flowsheet from outside.
pub struct Feed {
pub:
	name   string
	stream Stream
}

// Flowsheet is units joined by named streams (D5). A stream joins one outlet
// to one inlet, a feed has no outlet behind it, and a product has no inlet
// after it. Units are added in any order, so a stream can be named before
// the unit at its other end exists. That's why the whole is only checked by
// plan. A port may be open, with no stream yet (M14, the owner's notes of
// 2026-12-23: a unit is placed, then joined): the flowsheet holds it, and
// plan and solve refuse it at its unit.
pub struct Flowsheet {
pub mut:
	units []Placed
	feeds []Feed
	// loops say what goes round the closed loops, which no feed does (M16's D5).
	loops []Loop
}

// add_feed adds a stream from outside.
pub fn (mut f Flowsheet) add_feed(name string, s Stream) ! {
	if name == '' {
		return bad_sheet('', 'a feed has no name')
	}
	if f.feeds.any(it.name == name) {
		return bad_sheet('', 'there are two feeds named ${name}')
	}
	f.feeds << Feed{name, s}
}

// taker_fluid is the fluid of the unit that takes a stream, if it has a
// model of its own (D16).
fn (f Flowsheet) taker_fluid(name string) ?thermo.Fluid {
	for p in f.units {
		if name in p.inlets {
			return p.fluid
		}
	}
	return none
}

// taker_model is the name of the model of the unit that takes a stream: ''
// for the flowsheet's own.
fn (f Flowsheet) taker_model(name string) string {
	for p in f.units {
		if name in p.inlets {
			return p.model
		}
	}
	return ''
}

// maker_fluid is the fluid of the unit that makes a stream, if it has a
// model of its own.
fn (f Flowsheet) maker_fluid(name string) ?thermo.Fluid {
	for p in f.units {
		if name in p.outlets {
			return p.fluid
		}
	}
	return none
}

// maker_model is the name of the model of the unit that makes a stream: ''
// for the flowsheet's own.
fn (f Flowsheet) maker_model(name string) string {
	for p in f.units {
		if name in p.outlets {
			return p.model
		}
	}
	return ''
}

// add_unit adds a unit, with ports mapping each of its port names to a
// stream's name. A port left out, or given '', is open; no port the unit
// hasn't may be given.
pub fn (mut f Flowsheet) add_unit(u Unit, ports map[string]string) ! {
	if u.name == '' {
		return bad_sheet('', 'a unit has no name')
	}
	if f.units.any(it.unit.name == u.name) {
		return bad_sheet(u.name, 'there are two units of this name')
	}
	inlets := u.inlet_ports()
	outlets := u.outlet_ports()
	for port, _ in ports {
		if port !in inlets && port !in outlets {
			mut all := inlets.clone()
			all << outlets
			return bad_sheet(u.name, 'it has no port ${port}, only ${all.join(', ')}')
		}
	}
	f.units << Placed{
		unit:    u
		inlets:  streams_on(inlets, ports)
		outlets: streams_on(outlets, ports)
	}
}

// streams_on is the stream on each of these ports, '' where it's open.
fn streams_on(names []string, ports map[string]string) []string {
	return names.map(ports[it] or { '' })
}

// OpenPort is a port with no stream: a unit's, by its name, and its place
// among the unit's inlets or outlets, `of` them.
pub struct OpenPort {
pub:
	unit  string
	port  string
	inlet bool
	index int
	of    int
}

// open_ports are the flowsheet's open ports, unit by unit, each unit's
// inlets then its outlets in its ports' order.
pub fn (f Flowsheet) open_ports() []OpenPort {
	mut out := []OpenPort{}
	for p in f.units {
		ins, outs := p.unit.inlet_ports(), p.unit.outlet_ports()
		for k, port in ins {
			if (p.inlets[k] or { '' }) == '' {
				out << OpenPort{p.unit.name, port, true, k, ins.len}
			}
		}
		for k, port in outs {
			if (p.outlets[k] or { '' }) == '' {
				out << OpenPort{p.unit.name, port, false, k, outs.len}
			}
		}
	}
	return out
}

// closed refuses a flowsheet with no unit, with an open port or with a unit
// that lacks a setting, at the first: nothing can be planned or solved until
// it has a unit, and every port its stream and every unit its settings.
fn (f Flowsheet) closed() ! {
	if f.units.len == 0 {
		return bad_sheet('', 'a flowsheet needs a unit')
	}
	open := f.open_ports()
	if open.len > 0 {
		o := open[0]
		return bad_sheet(o.unit, 'port ${o.port} is open: join it to a stream to solve')
	}
	for p in f.units {
		for l in p.lacks {
			return bad_sheet(p.unit.name, l.reason)
		}
	}
}

// unfinished is whether a unit still lacks a setting.
pub fn (f Flowsheet) unfinished() bool {
	return f.units.any(it.lacks.len > 0)
}

// fed refuses a feed no unit takes, at the first: in format 9 one loads
// (after M14 step 18), and nothing is planned or solved until it goes
// somewhere. After graph's checks, which say what's worse first (a stream a
// feed and a unit both make).
fn (f Flowsheet) fed() ! {
	for name in f.untaken_feeds() {
		return bad_sheet('', 'feed ${name} goes to no inlet: join it to a unit to solve')
	}
}

// untaken_feeds are the feeds no unit's inlet names, in the file's order: in
// format 9 a feed put on the diagram before it's joined (M14, after step 18).
pub fn (f Flowsheet) untaken_feeds() []string {
	mut taken := map[string]bool{}
	for p in f.units {
		for name in p.inlets {
			taken[name] = true
		}
	}
	return f.feeds.filter(it.name !in taken).map(it.name)
}

// graph checks that the streams join up, and returns the units as a graph.
fn (f Flowsheet) graph() !Graph {
	if f.units.len == 0 {
		return bad_sheet('', 'a flowsheet needs a unit')
	}
	mut source := map[string]int{}
	for feed in f.feeds {
		source[feed.name] = -1
	}
	for i, p in f.units {
		for name in p.outlets {
			if name == '' {
				continue
			}
			if name in source {
				from := source[name]
				other := if from < 0 { 'a feed' } else { f.units[from].unit.name }
				return bad_sheet(p.unit.name, 'stream ${name} has two sources, this and ${other}')
			}
			source[name] = i
		}
	}
	mut target := map[string]int{}
	mut edges := []Edge{}
	mut fed := []bool{len: f.units.len}
	for i, p in f.units {
		for name in p.inlets {
			if name == '' {
				continue
			}
			if name in target {
				other := f.units[target[name]].unit.name
				return bad_sheet(p.unit.name, 'stream ${name} goes to two inlets, here and ${other}')
			}
			target[name] = i
			from := source[name] or {
				return bad_sheet(p.unit.name, 'stream ${name} comes from no feed or outlet')
			}
			if from < 0 {
				fed[i] = true
			} else {
				edges << Edge{
					from: from
					to:   i
					name: name
				}
			}
		}
	}
	// In the order the streams leave their units, so that tears don't depend
	// on the order of the inlets.
	edges.sort_with_compare(fn (a &Edge, b &Edge) int {
		return if a.from != b.from { a.from - b.from } else { compare_strings(a.name, b.name) }
	})
	return new_graph(f.units.len, edges, fed)
}

// Block is a part of a flowsheet to solve in one go: one unit, or a net of
// units joined in loops, whose tears must be converged together, with the
// specs whose links put them there (M8's D5).
pub struct Block {
pub:
	units  []int    // indices into Flowsheet.units, in calculation order
	tears  []string // the streams torn, whose first values the block starts from
	cycles int      // elementary cycles of streams in the block, listed up to 50,000
	specs  []int    // the specs converged with it, by index
	loops  []int    // the closed loops in it, by their place in Flowsheet.loops
}

// Link is a spec's dependence (M8's D5): the unit it varies, or that the
// feed it varies enters, on the unit that makes what it measures, as if a
// stream joined them. Planning puts the two in one block, whose unknowns
// are its tears and its specs' values.
pub struct Link {
pub:
	from int    // the unit that makes what the spec measures
	to   int    // the unit the spec varies
	spec int    // the spec's index
	name string // the spec's name, for a message
	line int    // its table's line in the file
}

// Plan is how to solve a flowsheet: blocks in order, each needing only
// feeds, the blocks before it, and its own tears.
pub struct Plan {
pub:
	blocks []Block
	notes  []string // anything the report should say about the choices
	nets   []Net    // the closed loops
}

// PlanParams are plan's options.
@[params]
pub struct PlanParams {
pub:
	tears []string // streams to tear, whatever the search would choose
	// work is how long to search for the best tears, roughly in cycles looked
	// at. It's a count and not a time, so that a plan is reproducible. At this
	// default, a graph like the classical test problems takes a moment.
	work i64 = 200_000_000
	// links are specs' dependences (M8's D5).
	links []Link
}

// plan checks a flowsheet and decides the order to solve it in (D5).
//
// Tarjan's strongly connected components give the blocks, in an order where
// each needs only the ones before it. Within a block of more than one unit,
// Johnson's algorithm lists the elementary cycles, and tear_set picks the
// fewest streams that break them all. A tear in params is honoured, and
// more are chosen if the loops need them. A closed loop is torn at the stream
// whose flow it's given.
pub fn (f Flowsheet) plan(params PlanParams) !Plan {
	f.closed()!
	streams := f.graph()!
	f.fed()!
	nets := f.nets()!
	for x in nets {
		if x.empty() {
			return bad_sheet('', f.not_filled(x))
		}
	}
	mut torn := f.loops.map(it.stream)
	torn << params.tears
	named := f.named_tears(streams, torn)!
	g := streams.with_links(params.links)
	groups := g.components()
	check_links(g, groups, params.links)!
	mut blocks := []Block{}
	mut notes := []string{}
	// The group's nodes, marked and numbered for its own graph (Local), and
	// unmarked after.
	mut inside := []bool{len: g.n}
	mut at := []int{len: g.n}
	for group in groups {
		if !g.is_net(group) {
			// One unit in no loop: its block is itself, with nothing to tear,
			// no cycles and no specs (a spec's link inside it would be a loop),
			// as the general path below gives, without its work in the whole
			// graph's size, which made planning quadratic in the units (M14
			// step 2).
			blocks << Block{
				units: group.clone()
			}
			continue
		}
		for u in group {
			inside[u] = true
		}
		// Searched in its own graph: l's nodes are the group's places.
		l := g.local(group, inside, mut at)
		all := []int{len: group.len, init: index}
		// A spec's link is torn already: its value is the block's unknown. A
		// named tear is in a loop (named_tears), so in the group, both ends.
		mut given := named.filter(inside[g.edges[it].from]).map(l.edges.index(it))
		mut links := []int{}
		mut cut := []bool{len: l.g.edges.len}
		for i, e in l.g.edges {
			if e.link >= 0 {
				given << i
				links << i
				cut[i] = true
			}
		}
		chosen := l.g.tear_set(all, given, params.work)
		notes << chosen.notes
		mut specs := []int{}
		for e in links {
			if l.g.edges[e].link !in specs {
				specs << l.g.edges[e].link
			}
		}
		specs.sort()
		tears := chosen.tears.filter(l.g.edges[it].link < 0).map(l.g.edges[it].name)
		blocks << Block{
			units:  l.g.order(all, chosen.tears).map(group[it])
			tears:  tears
			cycles: if links.len == 0 {
				chosen.cycles
			} else {
				l.g.cycles(all, cut, cycle_limit).len
			}
			specs:  specs
			loops:  []int{len: f.loops.len, init: index}.filter(f.loops[it].stream in tears)
		}
		for u in group {
			inside[u] = false
		}
	}
	return Plan{
		blocks: blocks
		notes:  notes
		nets:   nets
	}
}

// with_links is the graph with specs' links as edges too, after its
// streams, so that every stream keeps its index.
fn (g Graph) with_links(links []Link) Graph {
	if links.len == 0 {
		return g
	}
	mut edges := g.edges.clone()
	for l in links {
		edges << Edge{
			from: l.from
			to:   l.to
			name: l.name
			link: l.spec
		}
	}
	return new_graph(g.n, edges, g.fed)
}

// check_links refuses a spec none of whose links closes a loop: nothing it
// measures depends on what it varies.
fn check_links(g Graph, groups [][]int, links []Link) ! {
	mut group_of := []int{len: g.n}
	for i, group in groups {
		for u in group {
			group_of[u] = i
		}
	}
	mut seen := []int{}
	for l in links {
		if l.spec in seen {
			continue
		}
		seen << l.spec
		mine := links.filter(it.spec == l.spec)
		if !mine.any(group_of[it.from] == group_of[it.to]) {
			return FlowsheetError{
				kind:   .bad_file
				reason: "nothing it measures depends on what it varies, so varying it can't meet the target"
				line:   l.line
				key:    'spec.${l.name}'
			}
		}
	}
}

// named_tears finds the edges of the tears asked for. A tear has to be in a
// loop: tearing anything else would do nothing but cost an iteration.
fn (f Flowsheet) named_tears(g Graph, names []string) ![]int {
	mut out := []int{cap: names.len}
	mut group_of := []int{len: g.n}
	for i, group in g.components() {
		for u in group {
			group_of[u] = i
		}
	}
	for name in names {
		e := g.edges.filter(it.name == name)
		if e.len == 0 {
			return bad_sheet('', 'tear ${name} is not a stream between two units')
		}
		if group_of[e[0].from] != group_of[e[0].to] {
			return bad_sheet('', 'tear ${name} is in no loop')
		}
		i := g.edges.index(e[0])
		if i !in out {
			out << i
		}
	}
	return out
}
