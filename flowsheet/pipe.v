module flowsheet

import flash
import hydraulics
import math
import numeric
import quantity
import thermo
import transport

// The pipe (M16's D13). What flows along it loses pressure to friction and to the rise,
// and gains or loses heat, so its state is integrated from the inlet: P and the enthalpy
// h of what's there, with u its speed, G = ρu its mass flow over the section, and s the
// rise over the length:
//
//     dP/dz = −(f/D + K/L)·ρu²/2 − ρgs − G²·dv/dz
//     dh/dz = q/ṁ − gs − u·du/dz
//
// each per kilogram. In one phase f is Colebrook's or 64/Re, and v's own fall with P
// makes the last term of each the first ones over 1 − (u/w)², w the speed of sound: at
// w nothing more goes through, and the pipe is refused. Two phases take Beggs and
// Brill's gradient (hydraulics), whose own term for that is a fit, and their speed is
// left out of their enthalpy.
//
// A stream has no speed or height, in this unit as in every other: its enthalpy is what
// it has once at rest. So a gas's speed takes nothing from the pipe's balance, and what
// the rise takes, ṁ·g·(the rise), is an energy stream of its own, `lift`.

// PipeHeat is how a pipe gains or loses heat.
pub enum PipeHeat {
	none_        // it doesn't
	duty         // a given duty, spread evenly along it
	through_wall // by a U and what's outside it
}

// Pipe is a length of pipe of one diameter and slope.
pub struct Pipe {
pub:
	name      string
	length    f64  // m
	diameter  f64  // inside, m
	roughness f64  // m
	rise      f64  // how much higher its outlet is than its inlet, m
	lifts     bool // whether a rise was given, 0 even: then it has a `lift`
	fittings  f64  // the sum of their K's, in velocity heads, spread evenly along it
	heat      PipeHeat
	duty      f64 // W, into what flows
	u         f64 // W/(m²·K), over the inside of its wall
	outside   f64 // K
	transport transport.Model
	past      bool // a stand-in's (stand.v): what's in it leaves as it came
}

// new_steel is commercial steel pipe's roughness, m: Moody's.
pub const new_steel = 4.5e-5

// PipeParams are a pipe's specification.
@[params]
pub struct PipeParams {
pub:
	length    f64             @[required]
	diameter  f64             @[required]
	transport transport.Model @[required]
	roughness f64 = new_steel
	rise      ?f64
	fittings  f64
	heat      PipeHeat
	duty      f64
	u         f64
	outside   f64
}

// new_pipe is a pipe with its specification.
pub fn new_pipe(name string, p PipeParams) !Pipe {
	rise := p.rise or { 0.0 }
	if !(p.length > 0.0) || !math.is_finite(p.length) {
		return bad_spec(name, 'a length of ${quantity.figures(p.length, 6)} m')
	}
	if !(p.diameter > 0.0) || !math.is_finite(p.diameter) {
		return bad_spec(name, 'an inside diameter of ${quantity.figures(p.diameter, 6)} m')
	}
	// Colebrook's equation is for sand grains in a pipe, not for a pipe of sand grains.
	if !(p.roughness >= 0.0) || p.roughness > 0.05 * p.diameter {
		return bad_spec(name, 'a roughness of ${quantity.figures(p.roughness, 6)} m, and it goes from 0 to a twentieth of the diameter, ${quantity.figures(p.diameter, 6)} m')
	}
	if !(math.abs(rise) <= p.length) {
		return bad_spec(name, "its outlet is ${quantity.figures(rise, 6)} m higher than its inlet, and it's only ${quantity.figures(p.length, 6)} m long")
	}
	if !(p.fittings >= 0.0) || !math.is_finite(p.fittings) {
		return bad_spec(name, "its fittings' K is ${quantity.figures(p.fittings, 6)}")
	}
	match p.heat {
		.none_ {}
		.duty {
			if !math.is_finite(p.duty) {
				return bad_spec(name, 'a duty of ${quantity.said(p.duty, .power)}')
			}
		}
		.through_wall {
			if !(p.u >= 0.0) || !math.is_finite(p.u) {
				return bad_spec(name, 'a U of ${quantity.figures(p.u, 6)} W/(m² K)')
			}
			if !(p.outside > 0.0) || !math.is_finite(p.outside) {
				return bad_spec(name, 'the T outside it is ${quantity.said(p.outside, .temperature)}, not above absolute zero')
			}
		}
	}
	return Pipe{
		name:      name
		length:    p.length
		diameter:  p.diameter
		roughness: p.roughness
		rise:      rise
		lifts:     p.rise != none
		fittings:  p.fittings
		heat:      p.heat
		duty:      p.duty
		u:         p.u
		outside:   p.outside
		transport: p.transport
	}
}

// inlet_ports is in.
pub fn (x Pipe) inlet_ports() []string {
	return ['in']
}

// outlet_ports is out.
pub fn (x Pipe) outlet_ports() []string {
	return ['out']
}

// energy_ports names its heat, if it has any, and its lift, if a rise was given.
pub fn (x Pipe) energy_ports() []string {
	mut out := []string{}
	if x.heat != .none_ {
		out << 'duty'
	}
	if x.lifts {
		out << 'lift'
	}
	return out
}

// units is how many transfer units its wall makes of what comes in: 0 where no heat passes it.
fn (x Pipe) units(fl thermo.Fluid, inlet Stream) f64 {
	if x.heat != .through_wall {
		return 0.0
	}
	mut cp := 0.0
	for ph in inlet.result.phases {
		cp += ph.fraction * fl.heat(ph.state).cp / numeric.sum(ph.state.n)
	}
	return x.u * math.pi * x.diameter * x.length / (inlet.total() * cp)
}

// PipeResult is a pipe as it was calculated: where its pressure went, and what flows at
// each place along it.
pub struct PipeResult {
pub:
	friction     f64 // Pa lost to friction, the fittings' among it
	lift         f64 // Pa lost to the rise; below 0, gained by going down
	acceleration f64 // Pa lost to speeding up
	points       []PipePoint
}

// PipePoint is a pipe at one place along it.
pub struct PipePoint {
pub:
	length f64 // m from the inlet
	t      f64 // K, of what flows as it flows
	p      f64 // Pa
	vapour f64 // the vapour's share of the moles
	speed  f64 // m/s: two phases', their volumes together
	// The share of the pipe that's full of liquid: 1 for a liquid alone.
	holdup   f64
	flow     string // liquid, gas, or two phases' pattern
	reynolds f64
	factor   f64 // Darcy's friction factor
}

// Where an integration's state is: P, h (J/mol, less what the speed has of it), the P
// lost to friction and to the rise, and the heat taken, W.
const pipe_p = 0
const pipe_h = 1
const pipe_friction = 2
const pipe_lift = 3
const pipe_duty = 4
const pipe_states = 5

// pipe_rtol is how closely it's integrated, and pipe_least the fewest steps, so that its
// profile has something to draw.
const pipe_rtol = 1e-8
const pipe_least = 10

// pipe_most is the most steps it takes. A pipe that goes somewhere takes a hundred at most.
// One that would take more has a gas whose liquid comes and goes as it nears the speed of
// sound, one phase's equations leading into two and two's back into one.
const pipe_most = 1000

// pipe_units is how many transfer units through its wall, U·π·D·L/(ṁ·Cp), make a pipe one for
// rodas4 from the start: dopri5 takes a step for every three or so, whatever the tolerance.
// A valve shutting beyond a pipe leaves it thousands.
const pipe_units = 100.0

// pipe_units_most is as many as it's given. With a billion what flows is within some 1e-9 K of
// what's outside all along it, and more, as a trickle has, are only more rounding.
const pipe_units_most = 1e9

// PipeStop is why nothing goes on along a pipe.
enum PipeStop {
	going
	sonic
	surging
	no_pressure
	other
}

// PipeOde is a pipe's equations, for the integrators.
struct PipeOde {
	x    Pipe
	fl   thermo.Fluid
	z    []f64
	mass f64 // kg/s
	mw   f64 // kg/mol of what flows
	area f64 // m²
mut:
	now  flash.Following // the state last found, which the next starts from
	stop PipeStop        // why the last place asked for has no answer
	why  string
	// Whether the fit for two phases was held at none or all of the pipe full.
	forced bool
	stiff  bool // whether it's known to be stiff before it begins
	u      f64  // its wall's U, less where that's more units than it's given
	f1     []f64
	f2     []f64
	y1     []f64
}

// Along is what flows at one place: its state, and how P, h and the losses go on.
struct Along {
	point PipePoint
	dp    f64 // Pa/m
	dh    f64 // J/(mol·m)
	fric  f64 // Pa/m
	lift  f64
	heat  f64 // W/m
}

fn (mut o PipeOde) stopped(stop PipeStop, why string) IError {
	o.stop = stop
	o.why = why
	return error(why)
}

// at is what flows where P is p and its enthalpy is h, or why nothing can.
fn (mut o PipeOde) at(length f64, p f64, h f64) !Along {
	o.stop = .going
	if !(p > 0.0) {
		return o.stopped(.no_pressure, 'no pressure is left')
	}
	r := o.now.ph(p, h) or { return o.stopped(.other, err.msg()) }
	return o.flowing(length, p, r)!
}

// flowing is what flows where its state is r.
fn (mut o PipeOde) flowing(length f64, p f64, r flash.FlashResult) !Along {
	x := o.x
	// Nothing flowing takes no heat.
	heat := match true {
		o.mass == 0.0 || x.heat == .none_ { 0.0 }
		x.heat == .duty { x.duty / x.length }
		else { o.u * math.pi * x.diameter * (x.outside - r.t) }
	}
	slope := x.rise / x.length
	// What a mole gains a metre along, but for what speeding up takes.
	warmed := (if o.mass > 0.0 { heat / o.mass } else { 0.0 } - hydraulics.gravity * slope) * o.mw
	if r.phases.len == 1 {
		return o.one_phase(length, p, r, heat, warmed, slope)!
	}
	return o.two_phases(length, p, r, heat, warmed, slope)!
}

fn (mut o PipeOde) one_phase(length f64, p f64, r flash.FlashResult, heat f64, warmed f64, slope f64) !Along {
	x := o.x
	st := r.phases[0].state
	label := r.phases[0].label
	v := st.v / numeric.sum(st.n)
	density := o.mw / v
	flux := o.mass / o.area
	speed := flux / density
	tr := x.transport.phase(label, st.t, st.p, o.z, v)
	if !tr.viscosity.ok() {
		return o.stopped(.other, 'the friction needs its viscosity: ${tr.viscosity.why}')
	}
	reynolds := flux * x.diameter / tr.viscosity.value
	// With nothing flowing nothing is lost, whatever 64/Re says.
	factor := if reynolds > 0.0 {
		hydraulics.friction_factor(reynolds, x.roughness / x.diameter)
	} else {
		0.0
	}
	fric := (factor / x.diameter + x.fittings / x.length) * 0.5 * density * speed * speed
	lift := density * hydraulics.gravity * slope
	// How the molar volume moves with P and with h. A phase of a model that can't say
	// (props.w NaN) keeps its speed.
	props := o.fl.heat(st)
	mut dv := 0.0
	if props.w > 0.0 {
		left := 1.0 - speed * speed / (props.w * props.w)
		if !(left > 0.0) {
			return o.stopped(.sonic, 'it would flow at ${quantity.figures(speed, 4)} m/s, and the speed of sound there is ${quantity.figures(props.w, 4)} m/s')
		}
		n := numeric.sum(st.n)
		cp, cv := props.cp / n, props.cv / n
		by_t := (props.mu_jt * cp + v) / st.t
		by_p := -cp / cv * v * v / (props.w * props.w * o.mw) + by_t * props.mu_jt
		dv = (by_p * -(fric + lift) + by_t / cp * warmed) / left
	}
	// G²·dv/dz by mass is G·u/v times it by moles.
	gain := flux * speed / v * dv
	return Along{
		point: PipePoint{
			length:   length
			t:        st.t
			p:        p
			vapour:   if label == .vapor { 1.0 } else { 0.0 }
			speed:    speed
			holdup:   if label == .vapor { 0.0 } else { 1.0 }
			flow:     if label == .vapor { 'gas' } else { 'liquid' }
			reynolds: reynolds
			factor:   factor
		}
		dp:    -(fric + lift) - gain
		dh:    warmed - gain * v
		fric:  fric
		lift:  lift
		heat:  heat
	}
}

fn (mut o PipeOde) two_phases(length f64, p f64, r flash.FlashResult, heat f64, warmed f64, slope f64) !Along {
	x := o.x
	if r.phases.len > 2 || r.phases.any(it.label == .liquid2) {
		return o.stopped(.other, "what flows there is two liquids at ${quantity.said(r.t, .temperature)} and ${quantity.said(r.p, .pressure)}, and Beggs and Brill's method is for a gas and one liquid")
	}
	gas := r.phases.filter(it.label == .vapor)[0] or {
		return o.stopped(.other, 'neither of its two phases is a gas')
	}
	liquid := r.phases.filter(it.label != .vapor)[0] or {
		return o.stopped(.other, 'both of its phases are gases')
	}
	comps := o.fl.model.components()
	moles := o.mass / o.mw
	mut density, mut viscosity, mut speed := [0.0, 0.0]!, [0.0, 0.0]!, [0.0, 0.0]!
	mut tension := 0.0
	for k, ph in [liquid, gas] {
		n := numeric.sum(ph.state.n)
		v := ph.state.v / n
		mut mw := 0.0
		for i, a in ph.state.n {
			mw += a / n * comps[i].mw
		}
		density[k] = mw / v
		speed[k] = moles * ph.fraction * v / o.area
		tr := x.transport.phase(ph.label, ph.state.t, ph.state.p, ph.state.n.map(it / n), v)
		if !tr.viscosity.ok() {
			return o.stopped(.other, "the friction needs the ${if k == 0 { 'liquid' } else { 'gas' }}'s viscosity: ${tr.viscosity.why}")
		}
		viscosity[k] = tr.viscosity.value
		if k == 0 {
			if !tr.surface_tension.ok() {
				return o.stopped(.other, "the liquid's share of the pipe needs its surface tension: ${tr.surface_tension.why}")
			}
			tension = tr.surface_tension.value
		}
	}
	if o.mass == 0.0 {
		return o.stopped(.other, "nothing flows, so how much of the pipe its liquid fills can't be told")
	}
	b := hydraulics.TwoPhase{
		liquid_speed:     speed[0]
		gas_speed:        speed[1]
		liquid_density:   density[0]
		gas_density:      density[1]
		liquid_viscosity: viscosity[0]
		gas_viscosity:    viscosity[1]
		surface_tension:  tension
		pressure:         r.p
		diameter:         x.diameter
		rough:            x.roughness / x.diameter
		rise:             slope
	}.flow()
	both := speed[0] + speed[1]
	if !(b.surge < 1.0) {
		return o.stopped(.surging, "its two phases would flow at ${quantity.figures(both, 4)} m/s, and by Beggs and Brill's method no pressure drives them that fast")
	}
	o.forced = o.forced || b.forced
	// The fittings lose their velocity heads of the two as one.
	mixed := (density[0] * speed[0] + density[1] * speed[1]) / both
	fric := b.friction + x.fittings / x.length * 0.5 * mixed * both * both
	return Along{
		point: PipePoint{
			length:   length
			t:        r.t
			p:        p
			vapour:   gas.fraction
			speed:    both
			holdup:   b.holdup
			flow:     b.pattern.str()
			reynolds: b.reynolds
			factor:   b.factor
		}
		dp:    -(fric + b.weight) / (1.0 - b.surge)
		dh:    warmed
		fric:  fric
		lift:  b.weight
		heat:  heat
	}
}

// eval is the pipe's right-hand side.
fn (mut o PipeOde) eval(length f64, y []f64, mut f []f64) ! {
	a := o.at(length, y[pipe_p], y[pipe_h])!
	f[pipe_p] = a.dp
	f[pipe_h] = a.dh
	f[pipe_friction] = a.fric
	f[pipe_lift] = a.lift
	f[pipe_duty] = a.heat
}

// jacobian is by central differences in P and h, which are all that anything hangs on:
// for a pipe whose wall lets heat through so fast that dopri5 finds it stiff.
fn (mut o PipeOde) jacobian(length f64, y []f64, mut jac []f64, mut dfdt []f64) ! {
	for k in 0 .. pipe_states {
		for i in 0 .. pipe_states {
			jac[i * pipe_states + k] = 0.0
		}
		dfdt[k] = 0.0
	}
	for k in [pipe_p, pipe_h] {
		step := 6e-6 * if k == pipe_p { y[pipe_p] } else { thermo.r_gas * o.now.last.t }
		for i, v in y {
			o.y1[i] = v
		}
		o.y1[k] = y[k] + step
		o.eval(length, o.y1, mut o.f1)!
		o.y1[k] = y[k] - step
		o.eval(length, o.y1, mut o.f2)!
		for i in 0 .. pipe_states {
			jac[i * pipe_states + k] = (o.f1[i] - o.f2[i]) / (2.0 * step)
		}
	}
}

// moving is the enthalpy of what has h at rest, once it flows at p, J/mol: a gas's own
// speed there is part of it. Two phases' is left out.
fn (mut o PipeOde) moving(p f64, h f64) !f64 {
	mut now := h
	for _ in 0 .. 50 {
		a := o.at(0.0, p, now)!
		if a.point.flow !in ['gas', 'liquid'] {
			return h
		}
		next := h - 0.5 * a.point.speed * a.point.speed * o.mw
		if math.abs(next - now) <= 1e-13 * thermo.r_gas * a.point.t {
			return next
		}
		now = next
	}
	return o.stopped(.sonic, 'it would flow near the speed of sound')
}

// along is the pipe from end to end from its inlet's state, and what's at each place it
// stepped to, whose phases are proved, and are those it went by.
fn (mut o PipeOde) along(from flash.Following, y0 []f64, length f64, params numeric.OdeParams) !(numeric.OdeSolution, []PipePoint) {
	o.now = from
	sol := o.followed(y0, length, params)!
	o.now = from
	mut points := []PipePoint{cap: sol.ts.len}
	for k, at in sol.ts {
		p := sol.ys[k][pipe_p]
		r := o.now.kept(p, sol.ys[k][pipe_h])!
		points << o.flowing(at, p, r)!.point
	}
	return sol, points
}

// followed is the pipe from end to end, by rodas4 where it's stiff, or dopri5 finds it so.
fn (mut o PipeOde) followed(y0 []f64, length f64, params numeric.OdeParams) !numeric.OdeSolution {
	if o.stiff {
		return numeric.rodas4(mut o, 0.0, y0, length, params)
	}
	return numeric.dopri5(mut o, 0.0, y0, length, params) or {
		if !is_stiff(err) {
			return err
		}
		return numeric.rodas4(mut o, 0.0, y0, length, params)
	}
}

fn is_stiff(err IError) bool {
	return err is numeric.OdeError && err.kind == .stiff
}

// place_of is how far an integration got.
fn place_of(err IError) f64 {
	return if err is numeric.OdeError { err.t } else { 0.0 }
}

// calculate integrates the pipe from its inlet. The outlet is at the P reached, with the
// inlet's enthalpy, the heat taken, and less what the rise took.
pub fn (x Pipe) calculate(fl thermo.Fluid, inlets []Stream) !Outcome {
	check_inlets(x.name, fl, inlets, 1)!
	inlet := inlets[0]
	if x.past {
		return Outcome{
			outlets: [inlet]
			energy:  x.energy_ports().map(EnergyStream{it, 0.0})
		}
	}
	total := inlet.total()
	if total == 0.0 && x.heat == .duty && x.duty != 0.0 {
		return bad_spec(x.name, 'a duty on an empty stream')
	}
	mut mw := 0.0
	for i, c in fl.model.components() {
		mw += inlet.result.z[i] * c.mw
	}
	mut o := PipeOde{
		x:    x
		fl:   thermo.Fluid{
			...fl
			model: thermo.for_one_thread(fl.model)
		}
		z:    inlet.result.z
		mass: total * mw
		mw:   mw
		area: 0.25 * math.pi * x.diameter * x.diameter
		now:  flash.follow(fl, inlet.result)
		f1:   []f64{len: pipe_states}
		f2:   []f64{len: pipe_states}
		y1:   []f64{len: pipe_states}
	}
	h0 := o.moving(inlet.p, inlet.h) or { return x.stopped(o, 0.0, err) }
	units := x.units(o.fl, inlet)
	o.stiff = units > pipe_units
	o.u = if units > pipe_units_most { x.u * pipe_units_most / units } else { x.u }
	rt := thermo.r_gas * inlet.t
	params := numeric.OdeParams{
		rtol:      pipe_rtol
		max_steps: pipe_most
		atols:     [pipe_rtol * inlet.p, pipe_rtol * rt, pipe_rtol * inlet.p, pipe_rtol * inlet.p,
			pipe_rtol * math.max(total, 1e-6) * rt]
		hmax:      x.length / f64(pipe_least)
		record:    true
	}
	y0 := [inlet.p, h0, 0.0, 0.0, 0.0]
	from := o.now
	sol, points := o.along(from, y0, x.length, params) or {
		// Nothing goes on, or a phase came or went that nobody on the way was looking for:
		// again, with every place proved.
		if err is numeric.OdeError && err.kind == .too_many_steps {
			return x.stopped(o, place_of(err), err)
		}
		o.forced = false
		o.along(flash.Following{
			...from
			every: true
		}, y0, x.length, params) or { return x.stopped(o, place_of(err), err) }
	}
	lift := -o.mass * hydraulics.gravity * x.rise
	taken := match x.heat {
		.none_ { 0.0 }
		.duty { x.duty }
		.through_wall { sol.y[pipe_duty] }
	}
	h := inlet.h - mw * hydraulics.gravity * x.rise + if total > 0.0 { taken / total } else { 0.0 }
	p := sol.y[pipe_p]
	r := o.now.ended(p, h) or { return flash_failed(x.name, err) }
	outlet := of_flash(fl, inlet.flows, r)
	mut energy := []EnergyStream{}
	if x.heat != .none_ {
		// What the flash reached, as a heater's is.
		energy << EnergyStream{'duty', total * (outlet.h - inlet.h) - lift}
	}
	if x.lifts {
		energy << EnergyStream{'lift', lift}
	}
	mut warnings := []string{}
	if o.forced {
		warnings << "Beggs and Brill's fit gives the liquid less than none of the pipe somewhere along it, or more than all of it, and was held there: it's outside what the fit was made for"
	}
	return Outcome{
		outlets:  [outlet]
		energy:   energy
		warnings: warnings
		pipe:     PipeResult{
			friction:     sol.y[pipe_friction]
			lift:         sol.y[pipe_lift]
			acceleration: inlet.p - p - sol.y[pipe_friction] - sol.y[pipe_lift]
			points:       points
		}
	}
}

// stand_in is a pipe that loses nothing and takes nothing, for the passes of a recycle
// with nothing in it yet, or more than goes through (stand.v).
pub fn (x Pipe) stand_in(inlets []Stream) ?Unit {
	return Unit(Pipe{
		...x
		past: true
	})
}

// stopped is the pipe refused where nothing goes on along it, with why.
fn (x Pipe) stopped(o PipeOde, length f64, err IError) IError {
	at := '${quantity.figures(length, 4)} m along it'
	reason := match o.stop {
		.sonic {
			'the flow reaches the speed of sound ${at}, and no more than that goes through: ${o.why}'
		}
		.surging { 'the flow is as fast as it can go ${at}: ${o.why}' }
		.no_pressure { 'its pressure runs out ${at}' }
		.other { '${at}, ${o.why}' }
		.going {
			if err is numeric.OdeError && err.kind == .too_many_steps {
				"it can't be followed past ${at} in ${pipe_most} steps, as happens where a gas starts to condense near the speed of sound"
			} else {
				"it can't be followed past ${at}: ${err.msg()}"
			}
		}
	}
	return FlowsheetError{
		kind:   .bad_specification
		unit:   x.name
		reason: reason
	}
}

fn make_pipe(mut s Section) !Unit {
	if s.context.format < 11 {
		return s.fail('type', 'a pipe needs format 11 (M16), and this file is format ${s.context.format}',
			[])
	}
	metres := quantity.dim(0, 1, 0, 0, 0, 0)
	long := s.measure('length', metres, "a pipe's length")!
	diameter := s.measure('diameter', metres, "a pipe's diameter")!
	roughness := if s.has('roughness') {
		s.measure('roughness', metres, "a pipe's roughness")!
	} else {
		new_steel
	}
	rise := if s.has('rise') { ?f64(s.measure('rise', metres, "a pipe's rise")!) } else { none }
	fittings := if s.has('fittings') { s.number('fittings')! } else { 0.0 }
	mut heat := PipeHeat.none_
	mut duty, mut u, mut outside := 0.0, 0.0, 0.0
	if s.has('duty') {
		for key in ['U', 'outside_T'] {
			if s.has(key) {
				return s.fail(key, "give a pipe's duty, or its U and the T outside it, not both", [])
			}
		}
		heat = .duty
		duty = s.quantity('duty', .power)!
	} else if s.has('U') || s.has('outside_T') {
		heat = .through_wall
		u = s.measure('U', quantity.dim(1, 0, -3, -1, 0, 0), 'a U')!
		outside = s.quantity('outside_T', .temperature)!
	}
	model := s.context.transport or {
		return s.fail('type', "a pipe needs the fluid's viscosity, and there's no fluid here", [])
	}
	return new_pipe(s.name,
		// Not given yet, it's long enough for whatever rise is.
		length:    if s.lacks_key('length') {
			math.max(long, math.abs(rise or { 0.0 }))
		} else {
			long
		}
		diameter:  diameter
		transport: model
		roughness: roughness
		rise:      rise
		fittings:  fittings
		heat:      heat
		duty:      duty
		u:         u
		outside:   outside
	)!
}
