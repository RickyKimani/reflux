module flowsheet

import math
import quantity
import thermo

// Closed loops (M16's D5 to D7): a refrigerant, or a boiler's water, that goes round
// for ever with nothing fed and nothing taken. How much goes round is no unit's to
// say, so a [loop.NAME] says it, at one of the loop's streams. The loop itself decides
// that stream's pressure and enthalpy: they're the ones it comes back with (closed.v).

// Loop is what goes round a closed loop, as one of its streams carries it.
pub struct Loop {
pub:
	name   string
	stream string
	flows  []f64 // mol/s of each component
	// t and p are a first guess at the stream's T (K) and P (Pa), if there's one.
	t    ?f64
	p    ?f64
	line int // its table's line in the file
}

// LoopParams are a loop's first guess.
@[params]
pub struct LoopParams {
pub:
	t    ?f64
	p    ?f64
	line int
}

// add_loop says what goes round a closed loop: the flows one of its streams carries.
// Whether the stream is in one is plan's to check, since its units come in any order.
pub fn (mut f Flowsheet) add_loop(name string, stream string, flows []f64, params LoopParams) ! {
	if name == '' {
		return bad_sheet('', 'a loop has no name')
	}
	for other in f.loops {
		if other.name == name {
			return bad_sheet('', 'there are two loops named ${name}')
		}
	}
	check_round(flows) or { return bad_loop(params.line, name, err.msg()) }
	f.loops << Loop{
		name:   name
		stream: stream
		flows:  flows
		t:      params.t
		p:      params.p
		line:   params.line
	}
}

// check_round checks what goes round a loop: something, and nothing backwards.
fn check_round(flows []f64) ! {
	if !flows.all(math.is_finite(it) && it >= 0.0) || !flows.any(it > 0.0) {
		return error('something has to go round it, not ${flows.map(quantity.said(it, .molar_flow)).join(', ')}')
	}
}

fn bad_loop(line int, name string, reason string) IError {
	return FlowsheetError{
		kind:   .bad_flowsheet
		reason: reason
		line:   line
		key:    'loop.${name}'
	}
}

// total is how much goes round, mol/s.
pub fn (x Loop) total() f64 {
	mut sum := 0.0
	for n in x.flows {
		sum += n
	}
	return sum
}

// Paths is a unit that keeps some of what enters it apart from the rest, as an
// exchanger does its two sides: which outlets, by their place, each inlet's material may
// leave by. A unit without it may send anything anywhere.
pub interface Paths {
	paths() [][]int
}

// paths are an exchanger's two sides.
pub fn (x HeatExchanger) paths() [][]int {
	return [[0], [1]]
}

// Net is a closed loop: units joined in a loop that nothing is fed to or taken from.
pub struct Net {
pub:
	units   []int    // by index, on the way round from its loop's stream, or its first unit
	streams []string // those that go round it, in that order
	loop    int = -1 // which of the flowsheet's loops says what goes round it, -1 with none
	leaves  string // a product that goes out of it, which leaves nothing to go round
}

// Chamber is a part of a unit that its material can't leave but by its own outlets:
// the whole of most units, one side of an exchanger.
struct Chamber {
	unit    int
	inlets  []string
	outlets []string
}

// chambers are the units' parts, in their order.
fn (f Flowsheet) chambers() []Chamber {
	mut out := []Chamber{cap: f.units.len}
	for i, p in f.units {
		if p.unit !is Paths {
			out << Chamber{i, p.inlets, p.outlets}
			continue
		}
		u := p.unit as Paths
		// Inlets that share an outlet are in one.
		mut part := []int{len: p.inlets.len, init: index}
		paths := u.paths()
		for a in 0 .. paths.len {
			for b in 0 .. a {
				if part[a] != part[b] && paths[a].any(it in paths[b]) {
					from, to := part[a], part[b]
					part = part.map(if it == from { to } else { it })
				}
			}
		}
		for k in 0 .. p.inlets.len {
			if k !in part {
				continue
			}
			mut inlets, mut outlets := []string{}, []string{}
			mut leaves := []int{}
			for a, which in part {
				if which == k {
					inlets << p.inlets[a]
					leaves << paths[a]
				}
			}
			for o, name in p.outlets {
				if o in leaves {
					outlets << name
				}
			}
			out << Chamber{i, inlets, outlets}
		}
	}
	return out
}

// takers is which chamber takes each stream. A port left open ("") takes none.
fn takers(parts []Chamber) map[string]int {
	mut out := map[string]int{}
	for k, c in parts {
		for name in c.inlets.filter(it != '') {
			out[name] = k
		}
	}
	return out
}

// on_the_way is the chambers that one's material goes on to, itself first, each as it's
// come to: where it parts, the first outlet's way before the next's.
fn on_the_way(parts []Chamber, taker map[string]int, from int) []int {
	mut out := []int{}
	mut ahead := [from]
	for ahead.len > 0 {
		k := ahead.pop()
		if k in out {
			continue
		}
		out << k
		for name in parts[k].outlets.reverse() {
			ahead << taker[name] or { continue }
		}
	}
	return out
}

// near is the other streams that a stream's material goes on to, in order, and then those
// it comes from: where a closed loop may be known instead, whether or not it's closed yet.
pub fn (f Flowsheet) near(stream string) []string {
	mut out := []string{}
	for parts in [f.chambers(), f.chambers().map(Chamber{it.unit, it.outlets, it.inlets})] {
		taker := takers(parts)
		for k in on_the_way(parts, taker, taker[stream] or { continue }) {
			out << parts[k].outlets.filter(it !in ['', stream] && it !in out)
		}
	}
	return out
}

// nets finds the loops that nothing is fed to, in their first units' order, each with the
// loop that says what goes round it. A loop that says what goes round where something's
// fed is refused, and so is a second for one net.
pub fn (f Flowsheet) nets() ![]Net {
	parts := f.chambers()
	taker := takers(parts)
	// What the feeds reach.
	mut fed := []bool{len: parts.len}
	mut next := []int{}
	for feed in f.feeds {
		next << taker[feed.name] or { continue }
	}
	for next.len > 0 {
		k := next.pop()
		if fed[k] {
			continue
		}
		fed[k] = true
		for name in parts[k].outlets {
			next << taker[name] or { continue }
		}
	}
	for x in f.loops {
		if fed[taker[x.stream] or { -1 }] or { true } {
			return bad_loop(x.line, x.name, f.why_not_closed(x.stream, taker))
		}
	}
	if fed.all(it) {
		return []Net{}
	}
	// The rest is in loops, or after one.
	mut edges := []Edge{}
	for k, c in parts {
		for name in c.outlets {
			edges << Edge{
				from: k
				to:   taker[name] or { continue }
				name: name
			}
		}
	}
	g := new_graph(parts.len, edges, fed)
	mut nets := []Net{}
	for group in g.components() {
		inside := g.mask(group)
		if fed[group[0]] || !g.is_net(group) || edges.any(inside[it.to] && !inside[it.from]) {
			continue // fed, or after a loop that nothing feeds
		}
		mut streams := []string{}
		for k in group {
			streams << parts[k].outlets
		}
		mine := f.loops.filter(it.stream in streams)
		if mine.len > 1 {
			names := group.map(f.units[parts[it].unit].unit.name).join(', ')
			return bad_loop(mine[1].line, mine[1].name, 'loop ${mine[0].name} says what goes round ${names} already, at ${mine[0].stream}, and ${mine[1].stream} is the same loop')
		}
		start := if mine.len == 1 { taker[mine[0].stream] } else { group[0] }
		mut units := []int{}
		streams = []
		for k in on_the_way(parts, taker, start) {
			if !inside[k] {
				continue // what's let out of it
			}
			if parts[k].unit !in units {
				units << parts[k].unit
			}
			streams << parts[k].outlets
		}
		mut leaves := ''
		for name in streams {
			if leaves == '' && !inside[taker[name] or { -1 }] or { false } {
				leaves = name
			}
		}
		nets << Net{
			units:   units
			streams: streams
			loop:    if mine.len == 1 { f.loops.map(it.name).index(mine[0].name) } else { -1 }
			leaves:  leaves
		}
	}
	return nets
}

// why_not_closed is why a loop's stream isn't one of a closed loop's.
fn (f Flowsheet) why_not_closed(stream string, taker map[string]int) string {
	if f.feeds.any(it.name == stream) {
		return '${stream} is a feed, which says what it carries itself'
	}
	if stream !in taker {
		return if f.maker_of(stream) >= 0 {
			'${stream} goes to no unit, so nothing goes round there: join it, or name a stream of the loop'
		} else {
			'there is no stream ${stream}'
		}
	}
	return 'something is fed to ${stream}, so what it carries is found, not given: a [loop] is for a loop that nothing is fed to or taken from'
}

// unfilled are the loops that nothing is fed to and nothing says what goes round, or
// that let it out. A flowsheet whose streams don't join up yet has none to speak of.
pub fn (f Flowsheet) unfilled() []Net {
	if f.units.len == 0 || f.open_ports().len > 0 {
		return []
	}
	nets := f.nets() or { return [] }
	return nets.filter(it.empty())
}

// empty is whether nothing goes round it, as far as anything says.
fn (x Net) empty() bool {
	return x.loop < 0 || x.leaves != ''
}

// not_filled is why such a loop can't be solved.
pub fn (f Flowsheet) not_filled(x Net) string {
	what := 'nothing feeds the loop of ${x.units.map(f.units[it].unit.name).join(', ')}'
	if x.leaves != '' {
		return '${what}, and what would go round it leaves by ${x.leaves}: feed it, or let nothing out'
	}
	return '${what}, so nothing says what goes round it: a [loop] at one of its streams does'
}

// filled refuses a flowsheet with such a loop, at the first.
fn (f Flowsheet) filled() ! {
	for x in f.unfilled() {
		return bad_sheet('', f.not_filled(x))
	}
}

// Settled is what a unit gives its outlets whatever comes in, for a closed loop's first
// guess: a pressure, or else how much it adds to it, and a temperature or a vapour
// fraction.
struct Settled {
	p    ?f64
	dp   f64
	t    ?f64
	beta ?f64
}

// settled is what one of a unit's outlets is given.
fn settled(u Unit, outlet int) Settled {
	return match u {
		Valve {
			by_pressure(u.mode, u.value, -1.0)
		}
		Expander {
			by_pressure(u.mode, u.value, -1.0)
		}
		Pump {
			by_pressure(u.mode, u.value, 1.0)
		}
		Compressor {
			by_pressure(u.mode, u.value, 1.0)
		}
		Heater {
			Settled{
				dp:   -u.pressure_drop
				t:    if u.mode == .outlet_t { ?f64(u.value) } else { none }
				beta: if u.mode == .outlet_vapour_fraction { ?f64(u.value) } else { none }
			}
		}
		HeatExchanger {
			hot := outlet == 0
			own := if hot { ExchangerMode.hot_outlet_t } else { ExchangerMode.cold_outlet_t }
			Settled{
				dp: if hot { -u.hot_drop } else { -u.cold_drop }
				t:  if u.mode == own { ?f64(u.value) } else { none }
			}
		}
		Mixer {
			Settled{
				p: above_zero(u.outlet_p)
			}
		}
		FlashDrum {
			of_drum(u)
		}
		Decanter {
			of_drum(u.spec)
		}
		Tank {
			of_drum(u.spec)
		}
		ComponentSeparator {
			Settled{
				p: u.p
				t: u.t
			}
		}
		else {
			Settled{}
		}
	}
}

fn by_pressure(mode PressureMode, value f64, sign f64) Settled {
	return if mode == .outlet_p { Settled{ p: value } } else { Settled{ dp: sign * value } }
}

fn of_drum(d FlashDrum) Settled {
	return Settled{
		p: above_zero(d.outlet_p)
		t: if d.mode == .outlet_t { ?f64(d.value) } else { none }
	}
}

fn above_zero(p f64) ?f64 {
	return if p > 0.0 { ?f64(p) } else { none }
}

// Guess is where a loop's stream may start: its P, and a T or a vapour fraction.
struct Guess {
	p    f64
	t    ?f64
	beta ?f64
}

// guesses are where a loop's stream may start, the likeliest first: what the file's own
// guess says, with the units' for what it leaves out; the units' alone; and, since where
// nothing gives a T the stream may be anything, a few more at their pressure. The units'
// are found going back round the loop from the stream: the first that gives a pressure
// gives its own, with what the units since have added, and the first that gives a T or a
// vapour fraction gives that.
fn (f Flowsheet) guesses(x Loop, net Net) []Guess {
	mut p, mut t, mut beta := ?f64(none), ?f64(none), ?f64(none)
	mut rise, mut most := 0.0, 0.0 // to the stream from where it's got to, and the most it's been
	mut name := x.stream
	mut seen := []string{}
	for name !in seen {
		seen << name
		i := f.maker_of(name)
		u := f.units[i]
		at := settled(u.unit, u.outlets.index(name))
		if t == none && beta == none {
			t, beta = at.t, at.beta
		}
		if p == none {
			if given := at.p {
				p = given + rise
			}
		}
		rise += at.dp
		most = math.max(most, rise)
		name = u.inlets.filter(it in net.streams)[0] or { break }
	}
	// With every pressure a difference none is right, and one that leaves each stream a
	// pressure is enough to say so by.
	from := p or { 101325.0 + most }
	mut out := []Guess{}
	if given := x.t {
		out << Guess{x.p or { from }, given, none}
	} else if given := x.p {
		out << Guess{given, t, if t == none { beta or { 0.0 } } else { none }}
	}
	if t != none || beta != none {
		out << Guess{from, t, beta}
	}
	for b in [0.0, 1.0] {
		out << Guess{from, none, b}
	}
	for k in [300.0, 400.0, 250.0, 600.0] {
		out << Guess{from, k, none}
	}
	return out
}

// stream is a loop's stream at a guess, if it has a state there.
fn (g Guess) stream(fl thermo.Fluid, flows []f64) ?Stream {
	mut s := Stream{}
	if t := g.t {
		s = feed_tp(fl, flows, t, g.p) or { return none }
	} else {
		s = feed_pvf(fl, flows, g.p, g.beta or { 0.0 }) or { return none }
	}
	return if s.unfinite() == '' { s } else { none }
}
