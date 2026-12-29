module dynamics

import flash
import flowsheet
import math
import numeric
import quantity
import reactors
import thermo

// Constant is what a vessel's outlet keeps as it was, by how much it lets out: a
// drum's pressure, by its vapour, or a full reactor's volume, by everything.
enum Constant {
	nothing
	pressure
	volume
}

// Vessel is a unit that holds something: what it holds are states of the run, and its
// T, P and phases follow (D17).
struct Vessel {
	unit     int
	name     string
	fl       thermo.Fluid
	holds    flowsheet.Holdup
	shape    Cylinder
	constant Constant
	at       int  // the first of its states: each amount, then its energy
	warm     bool // it has a duty, so its energy is a state; else it has a T
	basis    [2]flash.Held
	// base is a molar enthalpy for each component, taken off its energy so that the
	// state isn't mostly heats of formation.
	base []f64
	// making is which of the run's reactions go on in it, or -1.
	making int = -1
}

// states is how many states it has.
fn (v Vessel) states() int {
	return v.base.len + if v.warm { 1 } else { 0 }
}

// heat_of is what a vessel is kept by: a temperature, or a duty.
fn heat_of(u flowsheet.Unit) (f64, f64, bool) {
	if u is flowsheet.FlashDrum {
		return if u.mode == .outlet_t { u.value } else { 0.0 }, if u.mode == .duty {
			u.value
		} else {
			0.0
		}, u.mode == .outlet_t
	}
	if u is flowsheet.Tank {
		return heat_of(flowsheet.Unit(u.spec))
	}
	if u is reactors.Cstr {
		return u.heat()
	}
	return 0.0, 0.0, false
}

// vessels_of are a flowsheet's, and the reactions going on in them.
fn vessels_of(l flowsheet.Loaded) !([]Vessel, []reactors.Making) {
	mut out := []Vessel{}
	mut makings := []reactors.Making{}
	mut at := 0
	nc := l.names.len
	for i, p in l.sheet.units {
		u, name := p.unit, p.unit.name
		mut holds := flowsheet.Holdup{}
		if u is flowsheet.Holds {
			holds = u.holdup() or { continue }
		} else {
			continue
		}
		_, _, cold := heat_of(u)
		fl := p.fluid or { l.fluid }
		mut making := -1
		if u is reactors.Cstr {
			making = makings.len
			makings << u.making(fl)!
		}
		by_p := holds.open || (holds.full && holds.held)
		v := Vessel{
			unit:     i
			name:     name
			fl:       fl
			holds:    holds
			shape:    cylinder(holds)
			constant: constant_of(holds)
			at:       at
			warm:     !cold
			basis:    [
				if cold {
					flash.Held.t
				} else if by_p {
					.h
				} else {
					.u
				},
				if by_p { flash.Held.p } else { .v },
			]!
			base:     []f64{len: nc}
			making:   making
		}
		at += v.states()
		out << v
	}
	if out.len == 0 {
		return refuse('', 'nothing here holds anything, so nothing changes with time: give a flash drum a volume, or put in a tank')
	}
	return out, makings
}

// elements are what a reactor's reactions keep, as rows over the components.
fn elements(u flowsheet.Unit) ?[][]f64 {
	if u is reactors.Cstr {
		return u.conserved()
	}
	return none
}

fn constant_of(h flowsheet.Holdup) Constant {
	if !h.held {
		return .nothing
	}
	return if h.full { Constant.volume } else { Constant.pressure }
}

// Contents is what a vessel holds, all of it.
struct Contents {
	n      []f64
	energy f64 // U where its volume is fixed, H where its pressure is
	state  flash.FlashResult
}

// contents is a state taken so many moles.
fn (v Vessel) contents(r flash.FlashResult, total f64) Contents {
	mut h, mut vol := 0.0, 0.0
	for ph in r.phases {
		h += ph.fraction * v.fl.props(ph.state).h
		vol += ph.fraction * ph.state.v
	}
	by_u := v.basis[1] == .v
	return Contents{
		n:      r.z.map(it * total)
		energy: total * (h - if by_u { r.p * vol } else { 0.0 })
		state:  r
	}
}

fn molar_volume(r flash.FlashResult) f64 {
	mut v := 0.0
	for ph in r.phases {
		v += ph.fraction * ph.state.v
	}
	return v
}

// from_steady is what a vessel holds at a steady answer: its outlets' phases, at its
// level.
fn (v Vessel) from_steady(sol flowsheet.Solution, l flowsheet.Loaded) !Contents {
	names := l.sheet.units[v.unit].outlets
	mut phases := []flash.Phase{}
	mut vapour, mut liquid := 0.0, 0.0 // m³, of a mole a second of each
	outs := names.map(sol.streams[it])
	for s in outs {
		total := s.total()
		for ph in s.result.phases {
			if total > 0.0 && ph.fraction > 0.0 {
				phases << flash.Phase{
					...ph
					fraction: ph.fraction * total
				}
				if ph.label == .vapor {
					vapour += ph.fraction * total * ph.state.v
				} else {
					liquid += ph.fraction * total * ph.state.v
				}
			}
		}
	}
	if phases.len == 0 {
		return refuse(v.name, 'nothing flows through it in the steady answer, so a run has nothing to start it with: start it from its own, from = "start"')
	}
	first := outs.filter(it.total() > 0.0)[0]
	if v.holds.full {
		return v.contents(first.result, v.holds.volume / molar_volume(first.result))
	}
	level := if v.holds.assumed && liquid == 0.0 { 0.0 } else { v.holds.level }
	if v.holds.open {
		if vapour > 0.0 {
			return refuse(v.name, 'it boils in the steady answer, ${first.beta * 100:.3g}% of it vapour at ${quantity.said(first.t, .temperature)}, and a tank open to the air holds a liquid')
		}
		return v.contents(first.result, v.shape.share(level) * v.holds.volume / molar_volume(first.result))
	}
	if liquid == 0.0 && level > 0.0 {
		return refuse(v.name, 'its steady answer has no liquid, so it starts empty of it: give it level = 0')
	}
	if vapour == 0.0 && level < 1.0 {
		return refuse(v.name, 'its steady answer has no vapour, so it starts full of liquid: give it level = 1, or a feed that boils')
	}
	share := v.shape.share(level)
	mut total := 0.0
	mut amounts := []f64{cap: phases.len}
	for ph in phases {
		// Its volume's part of the space its kind has, shared as the outlets share it.
		space := v.holds.volume * if ph.label == .vapor { 1.0 - share } else { share }
		per := if ph.label == .vapor { vapour } else { liquid }
		n := if per > 0.0 { ph.fraction / per * space } else { 0.0 }
		amounts << n
		total += n
	}
	mut z := []f64{len: v.base.len}
	mut beta := 0.0
	mut held := []flash.Phase{}
	for k, ph in phases {
		if amounts[k] == 0.0 {
			continue
		}
		for i, x in ph.state.n {
			z[i] += amounts[k] / total * x
		}
		if ph.label == .vapor {
			beta = amounts[k] / total
		}
		held << flash.Phase{
			...ph
			fraction: amounts[k] / total
		}
	}
	return v.contents(flash.FlashResult{
		...first.result
		z:      z
		beta:   beta
		phases: held
	}, total)
}

// from_own is what a vessel holds by its own start.
fn (v Vessel) from_own(l flowsheet.Loaded) !Contents {
	own := v.holds.own or {
		return refuse(v.name, 'a run from each vessel\'s own start needs its start, as start = { T = "300 K", amount = "1 kmol", mole_fractions = { ... } }')
	}
	m := v.fl.model
	if v.holds.open {
		u := l.sheet.units[v.unit].unit
		mut p := own.p
		if p == 0.0 {
			if u is flowsheet.Tank {
				p = u.spec.outlet_p
			}
		}
		if p == 0.0 {
			return refuse(v.name, 'a tank that starts from its own amount needs its P')
		}
		r := flash.pt(m, own.t, p, own.z)!
		if r.beta > 0.0 {
			return refuse(v.name, 'its start boils at ${quantity.said(own.t, .temperature)} and ${quantity.said(p, .pressure)}, and a tank open to the air holds a liquid')
		}
		total := if own.amount > 0.0 {
			own.amount
		} else {
			v.shape.share(v.holds.level) * v.holds.volume / molar_volume(r)
		}
		return v.contents(r, total)
	}
	if own.p > 0.0 {
		r := flash.pt(m, own.t, own.p, own.z)!
		return v.contents(r, v.holds.volume / molar_volume(r))
	}
	// So much in a volume, at a T: from the gas it would be, from halfway through
	// boiling, and from a liquid.
	n := own.z.map(it * own.amount)
	hold := flash.Hold{n, [flash.Held.t, .v]!, own.t, v.holds.volume}
	mut why := ''
	for k in 0 .. 3 {
		near := first_try(m, k, own, v.holds.volume) or {
			why = err.msg()
			continue
		}
		r := near.holding(v.fl, hold) or {
			why = err.msg()
			continue
		}
		return v.contents(r, own.amount)
	}
	return refuse(v.name, 'its start, ${quantity.figures(own.amount, 6)} mol at ${quantity.said(own.t, .temperature)} in ${quantity.figures(v.holds.volume, 6)} m³, has no state that could be found: ${why}')
}

// first_try is a state near a vessel's own start: the gas it would be, one halfway
// through boiling, or a liquid.
fn first_try(m thermo.PhaseModel, k int, own flowsheet.OwnStart, volume f64) !flash.FlashResult {
	return match k {
		0 { flash.pt(m, own.t, own.amount * thermo.r_gas * own.t / volume, own.z)! }
		1 { flash.tvf(m, own.t, 0.5, own.z)! }
		else { flash.pt(m, own.t, 1e7, own.z)! }
	}
}

// based is the vessel with its energy's base at T.
fn (v Vessel) based(t f64) Vessel {
	return Vessel{
		...v
		base: v.fl.ideal.map((it.dhf or { 0.0 }) + it.cp.int_cp(thermo.t_ref, t))
	}
}

// Now is a vessel at an instant, and how it moves with each of the run's m things.
struct Now {
mut:
	n      []f64
	vol    f64 // m³, of all it holds
	total  f64
	r      flash.FlashResult
	level  f64
	liquid f64 // the liquid's share of its volume
	energy f64
	held   [2]f64 // the two that are held, as they are
	// Its pressure, or its volume, as it's to be kept.
	kept f64
	// local is how the state moves with its amounts and the two that are held, and
	// the rest how it moves with everything.
	local  flash.Tangents
	dn     []f64 // nc rows of m
	dt     []f64
	dp     []f64
	dlevel []f64
	dshare []f64 // the liquid's share's
	dvol   []f64
	dheld  [][]f64 // what's held, first and second
}

// Kept is what a vessel is held at from outside, its T or its P or neither, with how
// fast each is moving and how each moves.
struct Kept {
	t     f64
	p     f64
	dt    []f64
	dp    []f64
	t_dot f64 // K/s
	p_dot f64 // Pa/s
	duty  f64 // W
	dduty []f64
}

// sloped is whether what it does follows from how its state would move: held at a P or
// a volume by what it lets out, or at a T by its duty.
fn (v Vessel) sloped() bool {
	return v.constant != .nothing || !v.warm
}

// slopes is how what's kept, and its energy, move with each of its own amounts and the
// two that are held.
fn (v Vessel) slopes(g flash.Tangents) ([]f64, []f64) {
	w := g.t.len
	mut vol := []f64{len: w}
	mut h := []f64{len: w}
	for ph in g.phases {
		for j in 0 .. w {
			vol[j] += ph.v[j]
			h[j] += ph.h[j]
		}
	}
	if v.basis[1] == .v {
		for j in 0 .. w {
			h[j] -= g.p[j] * v.holds.volume
		}
	}
	return if v.constant == .volume { vol } else { g.p.clone() }, h
}

// bends is how the slopes themselves move with each of the same, by differences.
fn (v Vessel) bends(now Now) !([][]f64, [][]f64) {
	nc := now.n.len
	w := nc + 2
	kept, energy := v.slopes(now.local)
	mut by_kept := [][]f64{len: w, init: []f64{len: w}}
	mut by_energy := [][]f64{len: w, init: []f64{len: w}}
	first, second := now.held[0], now.held[1]
	scales := [1e-6 * now.total,
		if v.basis[0] == .t { 1e-6 * first } else { 1e-6 * now.total * thermo.r_gas * now.r.t },
		1e-6 * second]
	for b in 0 .. w {
		h := scales[if b < nc { 0 } else { b - nc + 1 }]
		mut n := now.n.clone()
		mut both := [first, second]!
		if b < nc {
			n[b] += h
		} else {
			both[b - nc] += h
		}
		r := now.r.holding(v.fl, flash.Hold{n, v.basis, both[0], both[1]})!
		g := own_moves(v, r, numeric.sum(n))!
		k2, e2 := v.slopes(g)
		for a in 0 .. w {
			by_kept[a][b] = (k2[a] - kept[a]) / h
			by_energy[a][b] = (e2[a] - energy[a]) / h
		}
	}
	return by_kept, by_energy
}

// own_moves is how a vessel's state moves with its amounts, one at a time, and with
// each thing held.
fn own_moves(v Vessel, r flash.FlashResult, total f64) !flash.Tangents {
	nc := r.z.len
	w := nc + 2
	mut own := []f64{len: nc * w}
	for i in 0 .. nc {
		own[i * w + i] = 1.0
	}
	return r.tangents(v.fl, total, v.basis, flash.Moves{own, unit_row(w, nc), unit_row(w, nc + 1)}) or {
		return error('${v.name}: ${err.msg()}')
	}
}

// state is a vessel's at these states of the run, started from the last. exact is with
// a column for each of them, and else they're still.
fn (v Vessel) state(y []f64, m int, exact bool, held Kept, near flash.FlashResult) !Now {
	nc := v.base.len
	mut now := Now{
		n: y[v.at..v.at + nc].clone()
	}
	for i, x in now.n {
		if x < 0.0 {
			// Rounding, or a step too long, where none is left.
			if x < -1e-9 * math.abs(numeric.sum(now.n)) {
				return error('${v.name} would hold ${quantity.figures(x, 6)} mol of component ${i + 1}')
			}
			now.n[i] = 0.0
		}
	}
	now.total = numeric.sum(now.n)
	if !(now.total > 0.0) {
		return error('${v.name} is empty')
	}
	mut first := held.t
	if v.warm {
		first = y[v.at + nc]
		for i, x in now.n {
			first += x * v.base[i]
		}
	}
	by_v := v.basis[1] == .v
	second := if by_v { v.holds.volume } else { held.p }
	now.r = near.holding(v.fl, flash.Hold{now.n, v.basis, first, second}) or {
		return error('${v.name}: ${err.msg()}')
	}
	now.held = [first, second]!
	now.energy = if v.warm { first } else { v.contents(now.r, now.total).energy }
	mut vol, mut gas := 0.0, 0.0
	for ph in now.r.phases {
		vol += ph.fraction * now.total * ph.state.v
		if ph.label == .vapor {
			gas = ph.fraction * now.total * ph.state.v
		}
	}
	if v.holds.open {
		if gas > 0.0 {
			return error('${v.name} boils, at ${quantity.said(now.r.t, .temperature)} and ${quantity.said(now.r.p, .pressure)}, and a tank open to the air holds a liquid')
		}
		if vol > v.holds.volume * (1.0 + 1e-9) {
			return error('${v.name} overflows')
		}
	}
	if v.holds.full && now.r.phases.len > 1 {
		return error('${v.name} is in ${now.r.phases.len} phases, at ${quantity.said(now.r.t, .temperature)} and ${quantity.said(now.r.p, .pressure)}, and a stirred reactor takes one')
	}
	now.vol = vol
	now.liquid = if v.holds.full { 1.0 } else { (vol - gas) / v.holds.volume }
	level, by := v.shape.level(now.liquid)
	now.level = level
	now.kept = if v.constant == .volume { vol } else { now.r.p }
	if m == 0 && !v.sloped() {
		return now
	}
	w := nc + 2
	now.local = own_moves(v, now.r, now.total)!
	if m == 0 {
		return now
	}
	now.dn = []f64{len: nc * m}
	mut rises := if v.warm { []f64{len: m} } else { held.dt.clone() }
	if exact {
		for i in 0 .. nc {
			now.dn[i * m + v.at + i] = 1.0
			if v.warm {
				rises[v.at + i] = v.base[i]
			}
		}
		if v.warm {
			rises[v.at + nc] = 1.0
		}
	}
	now.dheld = [rises, if by_v { []f64{len: m} } else { held.dp.clone() }]
	now.dt = now.through(now.local.t, m)
	now.dp = now.through(now.local.p, m)
	mut share := []f64{len: w}
	mut all := []f64{len: w}
	for k, ph in now.local.phases {
		for j, x in ph.v {
			all[j] += x
			if now.r.phases[k].label != .vapor {
				share[j] += x / v.holds.volume
			}
		}
	}
	now.dvol = now.through(all, m)
	now.dshare = if v.holds.full { []f64{len: m} } else { now.through(share, m) }
	now.dlevel = now.dshare.map(it * by)
	return now
}

fn unit_row(n int, at int) []f64 {
	mut out := []f64{len: n}
	out[at] = 1.0
	return out
}

// through is a row over a vessel's own amounts and what's held, as one over
// everything.
fn (now Now) through(row []f64, m int) []f64 {
	nc := now.n.len
	mut out := []f64{len: m}
	for i in 0 .. nc {
		if row[i] == 0.0 {
			continue
		}
		for j in 0 .. m {
			out[j] += row[i] * now.dn[i * m + j]
		}
	}
	for q in 0 .. 2 {
		if row[nc + q] == 0.0 {
			continue
		}
		for j, x in now.dheld[q] {
			out[j] += row[nc + q] * x
		}
	}
	return out
}

// Source is a mole a second of what would leave by an outlet or enter by a feed, and
// how that mole moves.
struct Source {
	stream flowsheet.Stream
	x      []f64
	dx     []f64 // nc rows of m
	dh     []f64 // J/mol
	dp     []f64
	mw     f64 // kg/mol
	dmw    []f64
	// share is how much of the vessel is there to draw on, 1 but near its end, and how
	// that moves.
	share  f64 = 1.0
	dshare []f64
	// head is the weight of the liquid over the outlet, Pa, which drives a valve.
	head  f64
	dhead []f64
	entry Entry // as a valve on the outlet would take it
}

// gravity is the standard one, m/s².
const gravity = 9.80665

// last is how full of a phase a vessel is, as a share of its volume, when it starts to
// run out: its outlet closes over the last ten-thousandth.
const last = 1e-4

// closing is how open an outlet is with this share left, and its slope.
fn closing(share f64) (f64, f64) {
	u := math.max(0.0, share / last)
	if u >= 1.0 {
		return 1.0, 0.0
	}
	return u * u * (3.0 - 2.0 * u), 6.0 * u * (1.0 - u) / last
}

// leaving is what leaves a vessel by an outlet.
fn (v Vessel) leaving(now Now, port string, m int) Source {
	nc := now.n.len
	mut take := []int{}
	for k, ph in now.r.phases {
		if v.holds.full || v.holds.open || (ph.label == .vapor) == (port == 'vapour') {
			take << k
		}
	}
	s := flowsheet.leaving(v.fl, now.r, take, 1.0)
	mws := v.fl.model.components().map(it.mw)
	mut out := Source{
		stream: s
		x:      s.flows
		mw:     dot(s.flows, mws)
	}
	mut open, mut slope, mut way := 1.0, 0.0, 0.0
	if !v.holds.full {
		way = if port == 'vapour' { -1.0 } else { 1.0 }
		open, slope = closing(if port == 'vapour' { 1.0 - now.liquid } else { now.liquid })
	}
	into := v.entry(now, take, port, m)
	mut head, mut dhead := 0.0, []f64{len: m}
	if port != 'vapour' && !v.holds.full {
		if p := into.liquid {
			rho := p.mass / p.vol
			head = rho * gravity * now.level * v.shape.height
			for j in 0 .. m {
				dhead[j] = gravity * v.shape.height * (rho * now.dlevel[j] - rho * now.level * p.dvol[j] / p.vol)
			}
			for q, d in p.dn {
				dhead[q % m] += gravity * v.shape.height * now.level * d * mws[q / m] / p.vol
			}
		}
	}
	out = Source{
		...out
		share: open
		head:  head
		entry: into
	}
	if m == 0 {
		return out
	}
	mut dx := []f64{len: nc * m}
	mut dh := []f64{len: m}
	if take.len > 0 {
		// The phases' amounts and enthalpies added up, over the amount.
		w := nc + 2
		mut held := 0.0
		mut n := []f64{len: nc * w}
		mut h := []f64{len: w}
		for k in take {
			held += now.r.phases[k].fraction * now.total
			for q, x in now.local.phases[k].n {
				n[q] += x
			}
			for j, x in now.local.phases[k].h {
				h[j] += x
			}
		}
		mut all := []f64{len: w}
		for q, x in n {
			all[q % w] += x
		}
		for i in 0 .. nc {
			row := now.through([]f64{len: w, init: (n[i * w + index] - s.flows[i] * all[index]) / held}, m)
			for j, x in row {
				dx[i * m + j] = x
			}
		}
		dh = now.through([]f64{len: w, init: (h[index] - s.h * all[index]) / held}, m)
	}
	return Source{
		...out
		dx:     dx
		dh:     dh
		dp:     now.dp
		dmw:    weighed(dx, mws, m)
		dshare: now.dshare.map(it * slope * way)
		dhead:  dhead
	}
}

// entry is some of what it holds as a valve would take it.
fn (v Vessel) entry(now Now, take []int, port string, m int) Entry {
	mws := v.fl.model.components().map(it.mw)
	mut kinds := [][]flash.Phase{len: 2}
	mut moves := [][]flash.PhaseTangent{len: 2}
	for k in take {
		ph := now.r.phases[k]
		q := if ph.label == .vapor { 0 } else { 1 }
		kinds[q] << ph
		if m > 0 {
			own, w := now.local.phases[k], now.n.len + 2
			mut n := []f64{cap: now.n.len * m}
			for i in 0 .. now.n.len {
				n << now.through(own.n[i * w..(i + 1) * w], m)
			}
			moves[q] << flash.PhaseTangent{
				n: n
				v: now.through(own.v, m)
			}
		}
	}
	return Entry{
		t:      now.r.t
		p:      now.r.p
		dt:     now.dt
		dp:     now.dp
		gas:    part(kinds[0], moves[0], now.total, mws, m)
		liquid: part(kinds[1], moves[1], now.total, mws, m)
		boils:  port == 'liquid' && now.r.phases.any(it.label == .vapor)
	}
}

fn dot(a []f64, b []f64) f64 {
	mut out := 0.0
	for i, x in a {
		out += x * b[i]
	}
	return out
}

// weighed is nc rows of m added up by a weight for each.
fn weighed(rows []f64, w []f64, m int) []f64 {
	mut out := []f64{len: m}
	for q, x in rows {
		out[q % m] += x * w[q / m]
	}
	return out
}

// entering is a feed as a source.
fn entering(s flowsheet.Stream, g flowsheet.Tangent, fl thermo.Fluid, m int) Source {
	total := s.total()
	mws := fl.model.components().map(it.mw)
	x := s.flows.map(it / total)
	one := flowsheet.Stream{
		...s
		flows: x
	}
	if m == 0 {
		return Source{
			stream: one
			x:      x
			mw:     dot(x, mws)
		}
	}
	df := g.flow()
	dx := []f64{len: g.n.len, init: (g.n[index] - x[index / m] * df[index % m]) / total}
	return Source{
		stream: one
		x:      x
		mw:     dot(x, mws)
		dx:     dx
		dh:     []f64{len: m, init: (g.h[index] - s.h * df[index]) / total}
		dp:     g.p
		dmw:    weighed(dx, mws, m)
		dshare: []f64{len: m}
		dhead:  []f64{len: m}
	}
}

// flowing is a source flowing at w mol/s, which moves by dw.
fn (s Source) flowing(w f64, dw []f64) (flowsheet.Stream, flowsheet.Tangent) {
	stream := flowsheet.Stream{
		...s.stream
		flows: s.x.map(it * w)
	}
	m := dw.len
	if m == 0 {
		return stream, flowsheet.Tangent{}
	}
	return stream, flowsheet.Tangent{
		n: []f64{len: s.dx.len, init: w * s.dx[index] + s.x[index / m] * dw[index % m]}
		p: s.dp.clone()
		h: []f64{len: m, init: w * s.dh[index] + s.stream.h * dw[index]}
	}
}
