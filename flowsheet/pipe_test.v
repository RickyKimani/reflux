// The pipe (M16 step 12, criterion 6) against closed forms: a gas at one T, a gas with no
// heat (Fanno's flow), a pipe standing full of liquid, laminar and turbulent liquid, and
// heat through the wall; then real fluids, one pipe against the same pipe in two, and
// what it refuses.
import columns.idealised
import components
import flash
import flowsheet
import hydraulics
import json2
import math
import thermo
import transport

// Plain is one phase and never another: an ideal gas, or a liquid that nothing
// compresses, of 0.1 L/mol.
struct Plain {
	of     idealised.ConstK
	liquid bool
}

fn (m Plain) components() []thermo.Component {
	return m.of.comps
}

fn (m Plain) phase(t f64, p f64, n []f64, root thermo.Root) !thermo.State {
	return m.of.phase(t, p, n, root)
}

fn (m Plain) ln_phi_derivs(st thermo.State) !thermo.LnPhiDerivs {
	return m.of.ln_phi_derivs(st)
}

fn (m Plain) phase_label(st thermo.State) thermo.PhaseLabel {
	return m.of.phase_label(st)
}

fn (m Plain) phase_residual(st thermo.State) thermo.PhaseResidual {
	return if m.liquid {
		thermo.PhaseResidual{
			dp_dv: math.inf(-1)
		}
	} else {
		thermo.PhaseResidual{
			dv_dt: st.v / st.t
			dp_dv: -st.p / st.v
		}
	}
}

fn plain(liquid bool, cp f64) thermo.Fluid {
	return thermo.new_phase_fluid(Plain{
		of:     idealised.ConstK{
			comps: idealised.components(2)
			k:     if liquid { [1e-6, 1e-6] } else { [1e6, 1e6] }
		}
		liquid: liquid
	}, idealised.gases(2, cp)) or { panic(err) }
}

// Sticky is a transport of one viscosity everywhere, or of none.
struct Sticky {
	mu  f64
	why string
}

fn (s Sticky) phase(_ thermo.PhaseLabel, _ f64, _ f64, _ []f64, _ f64) transport.PhaseTransport {
	return transport.PhaseTransport{
		viscosity:       transport.Result{s.mu, s.why}
		surface_tension: transport.Result{0.02, ''}
	}
}

fn (s Sticky) methods() []transport.MethodUsed {
	return []
}

const mw = 0.05 // kg/mol, the first of idealised's components

const gas_cp = 3.5 * thermo.r_gas // so that Cp/Cv is 1.4

fn result_of(o flowsheet.Outcome) flowsheet.PipeResult {
	return o.pipe or { panic('no pipe') }
}

fn near(a f64, b f64, tol f64, what string) {
	assert math.abs(a - b) <= tol * math.abs(b), '${what}: ${a} against ${b}, ${math.abs(a / b - 1.0):.2e} off'
}

fn area(d f64) f64 {
	return 0.25 * math.pi * d * d
}

// A gas kept at one T by its wall: G²·(RT/M)·(2 ln(P₁/P₂) + fL/D) = P₁² − P₂², where f is
// one number, its viscosity being. The wall's T is reached as U grows, the gap a tenth
// for every ten times.
fn test_a_gas_at_constant_temperature() {
	fl := plain(false, gas_cp)
	t, p1, n, d, long := 300.0, 10e5, 20.0, 0.1, 500.0
	flux := n * mw / area(d)
	// At rest it's warmer than that, by what its speed has.
	fast := flux * thermo.r_gas * t / (mw * p1)
	inlet := flowsheet.feed_tp(fl, [n, 0.0], t + 0.5 * mw * fast * fast / gas_cp, p1)!
	f := hydraulics.friction_factor(flux * d / 1.5e-5, 4.5e-5 / d)
	mut gaps := []f64{}
	for u in [1e4, 1e5, 1e6] {
		o := flowsheet.new_pipe('line',
			length:    long
			diameter:  d
			transport: Sticky{
				mu: 1.5e-5
			}
			heat:      .through_wall
			u:         u
			outside:   t
		)!.calculate(fl, [inlet])!
		points := result_of(o).points
		assert points.all(math.abs(it.factor / f - 1.0) <= 1e-12)
		assert points.all(it.flow == 'gas' && it.holdup == 0.0 && it.vapour == 1.0)
		p2 := points.last().p
		assert o.outlets[0].p == p2
		left := flux * flux * thermo.r_gas * t / mw * (2.0 * math.log(p1 / p2) + f * long / d)
		gaps << math.abs(left / (p1 * p1 - p2 * p2) - 1.0)
	}
	println('a gas at one T: ${gaps} off its closed form at U = 1e4, 1e5 and 1e6 W/(m² K)')
	assert gaps[2] <= 2e-7
	assert gaps[1] / gaps[0] < 0.11 && gaps[2] / gaps[1] < 0.15
}

// fanno is fL*/D from a Mach number: how much more pipe a gas with no heat has till it's
// at the speed of sound, in diameters times f.
fn fanno(m f64) f64 {
	g := 1.4
	m2 := m * m
	return (1.0 - m2) / (g * m2) + (g + 1.0) / (2.0 * g) * math.log((g + 1.0) * m2 / (2.0 +
		(g - 1.0) * m2))
}

// A gas with no heat (Fanno's flow): its Mach number, T and P where it leaves are the
// closed form's; and a pipe longer than its fL*/D is refused, where that is.
fn test_a_gas_with_no_heat() {
	fl := plain(false, gas_cp)
	n, d := 20.0, 0.05
	inlet := flowsheet.feed_tp(fl, [n, 0.0], 400.0, 6e5)!
	flux := n * mw / area(d)
	pipe := fn [d] (long f64) !flowsheet.Pipe {
		return flowsheet.new_pipe('line',
			length:    long
			diameter:  d
			transport: Sticky{
				mu: 1.5e-5
			}
		)!
	}
	o := pipe(5.0)!.calculate(fl, [inlet])!
	points := result_of(o).points
	mach := fn (q flowsheet.PipePoint) f64 {
		return q.speed / math.sqrt(1.4 * thermo.r_gas * q.t / mw)
	}
	first, last := points[0], points.last()
	m1, m2 := mach(first), mach(last)
	// The inlet's own T is what it has at rest.
	near(first.t * (1.0 + 0.2 * m1 * m1), 400.0, 1e-12, 'T at rest where it enters')
	near(last.t * (1.0 + 0.2 * m2 * m2), 400.0, 1e-9, 'T at rest where it leaves')
	near(o.outlets[0].t, 400.0, 1e-12, "the outlet stream's T")
	f := hydraulics.friction_factor(flux * d / 1.5e-5, 4.5e-5 / d)
	near(fanno(m1) - fanno(m2), f * 5.0 / d, 1e-8, 'fL/D')
	near(last.p / first.p, m1 / m2 * math.sqrt((2.0 + 0.4 * m1 * m1) / (2.0 + 0.4 * m2 * m2)), 1e-9,
		'P')
	r := result_of(o)
	near(r.friction + r.acceleration, 6e5 - o.outlets[0].p, 1e-12, 'where P went')
	assert r.lift == 0.0 && r.acceleration > 0.0
	println('with no heat: Mach ${m1:.4f} to ${m2:.4f}, ${points.len} points')
	// To where it's at the speed of sound, and past it.
	end := fanno(m1) * d / f
	nearly := pipe(0.999 * end)!.calculate(fl, [inlet])!
	left := fanno(mach(result_of(nearly).points.last()))
	near(left, 1e-3 * fanno(m1), 1e-4, 'what is left of fL*/D')
	pipe(1.001 * end)!.calculate(fl, [inlet]) or {
		assert err is flowsheet.FlowsheetError && err.kind == .bad_specification
		assert err.msg().contains('line: the flow reaches the speed of sound'), err.msg()
		at := err.msg().all_after('speed of sound ').all_before(' m along').f64()
		near(at, end, 2e-3, 'where it chokes')
		return
	}
	assert false
}

fn liquid_pipe(p flowsheet.PipeParams) !flowsheet.Pipe {
	return flowsheet.new_pipe('line', flowsheet.PipeParams{
		...p
		transport: Sticky{
			mu: 2e-3
		}
	})
}

// A pipe standing full of liquid has ρgh between its ends, up or down, whether or not
// anything flows; laminar flow loses 32μuL/D² (Hagen and Poiseuille), and turbulent f·L/D
// velocity heads and its fittings'.
fn test_a_liquid() {
	fl := plain(true, 150.0)
	rho := mw / 1e-4
	full := flowsheet.feed_tp(fl, [10.0, 0.0], 300.0, 20e5)!
	empty := flowsheet.new_splitter('S', [0.0, 1.0])!.calculate(fl, [full])!.outlets[0]
	assert empty.total() == 0.0
	for rise in [80.0, -80.0] {
		o := liquid_pipe(length: 100.0, diameter: 0.1, rise: rise)!.calculate(fl, [empty])!
		near(20e5 - o.outlets[0].p, rho * 9.80665 * rise, 1e-12, 'ρgh')
		r := result_of(o)
		assert r.friction == 0.0
		near(r.lift, rho * 9.80665 * rise, 1e-12, 'the rise')
		assert o.energy == [flowsheet.EnergyStream{'lift', -0.0}] || o.energy[0].rate == 0.0
	}
	// Laminar: Re 1,273.
	slow := flowsheet.feed_tp(fl, [4.0, 0.0], 300.0, 20e5)!
	u := 4.0 * 1e-4 / area(0.1)
	assert rho * u * 0.1 / 2e-3 < 2040.0
	o := liquid_pipe(length: 100.0, diameter: 0.1)!.calculate(fl, [slow])!
	near(20e5 - o.outlets[0].p, 32.0 * 2e-3 * u * 100.0 / 0.01, 1e-8, 'laminar')
	assert o.energy.len == 0 && o.outlets[0].h == slow.h
	// Turbulent, up a slope, with fittings.
	fast := flowsheet.feed_tp(fl, [100.0, 0.0], 300.0, 20e5)!
	v := 100.0 * 1e-4 / area(0.1)
	q := liquid_pipe(length: 100.0, diameter: 0.1, rise: 30.0, fittings: 7.5, roughness: 1e-4)!.calculate(fl,
		[fast])!
	f := hydraulics.colebrook(rho * v * 0.1 / 2e-3, 1e-3)
	r := result_of(q)
	near(r.friction, (f * 100.0 / 0.1 + 7.5) * 0.5 * rho * v * v, 1e-12, 'friction')
	near(r.lift, rho * 9.80665 * 30.0, 1e-12, 'the rise')
	assert math.abs(r.acceleration) <= 1e-9 * r.friction
	near(20e5 - q.outlets[0].p, r.friction + r.lift, 1e-12, 'both')
	// A liquid that can't boil has no pressure left somewhere, and it says where.
	if _ := liquid_pipe(length: 3e4, diameter: 0.1, roughness: 1e-4)!.calculate(fl, [fast]) {
		assert false
	} else {
		assert err.msg().contains('line: its pressure runs out '), err.msg()
		far := err.msg().all_after('runs out ').f64()
		near(far, 20e5 / (f / 0.1 * 0.5 * rho * v * v), 2e-2, 'where')
	}
	// What the rise takes is an energy stream of its own.
	assert q.energy.map(it.name) == ['lift']
	near(q.energy[0].rate, -100.0 * mw * 9.80665 * 30.0, 1e-12, 'lift')
	near(fast.h - q.outlets[0].h, mw * 9.80665 * 30.0, 1e-8, 'h')
	for p in r.points {
		assert p.holdup == 1.0 && p.flow == 'liquid' && p.vapour == 0.0
		near(p.speed, v, 1e-12, 'speed')
	}
}

// Heat through a wall, of a liquid with a constant Cp on the level:
// T − T_o falls as exp(−UπDL/(nCp)); and a duty is spread evenly.
fn test_heat() {
	fl := plain(true, 150.0)
	inlet := flowsheet.feed_tp(fl, [10.0, 0.0], 350.0, 20e5)!
	o := liquid_pipe(
		length:   200.0
		diameter: 0.1
		heat:     .through_wall
		u:        30.0
		outside:  290.0
	)!.calculate(fl, [inlet])!
	ntu := 30.0 * math.pi * 0.1 * 200.0 / (10.0 * 150.0)
	near(o.outlets[0].t - 290.0, 60.0 * math.exp(-ntu), 3e-7, 'T out')
	assert o.energy.len == 1 && o.energy[0].name == 'duty'
	near(o.energy[0].rate, 10.0 * 150.0 * (o.outlets[0].t - 350.0), 1e-12, 'duty')
	even := liquid_pipe(length: 200.0, diameter: 0.1, heat: .duty, duty: -15e3)!.calculate(fl, [
		inlet,
	])!
	near(even.outlets[0].t, 340.0, 1e-12, 'T out')
	near(even.energy[0].rate, -15e3, 1e-10, 'the duty given')
	for p in result_of(even).points {
		near(p.t, 350.0 - 10.0 * p.length / 200.0, 1e-8, 'T along it')
	}
	// An empty stream takes no heat through a wall, and refuses a duty.
	empty := flowsheet.new_splitter('S', [0.0, 1.0])!.calculate(fl, [inlet])!.outlets[0]
	assert liquid_pipe(length: 200.0, diameter: 0.1, heat: .through_wall, u: 30.0, outside: 290.0)!.calculate(fl,
		[empty])!.energy[0].rate == 0.0
	liquid_pipe(length: 200.0, diameter: 0.1, heat: .duty, duty: 1.0)!.calculate(fl, [empty]) or {
		assert err.msg().contains('a duty on an empty stream')
		return
	}
	assert false
}

const line = 'format = 11

[components]
names = ["methane", "propane", "n-pentane", "n-decane"]

[model]
equation = "PR"

[feed.well]
T = "300 K"
P = "20 bar"
molar_flows = { methane = "40 mol/s", propane = "20 mol/s", n-pentane = "15 mol/s", n-decane = "20 mol/s" }

[unit.line]
type = "pipe"
in = "well"
out = "there"
length = "1 km"
diameter = "6 in"
rise = "40 m"
fittings = 10
U = "15 W/(m^2*K)"
outside_T = "280 K"
'

const gas_only = 'molar_flows = { methane = "80 mol/s", propane = "2 mol/s" }'

fn with(text string, changes map[string]string) string {
	mut out := text
	for a, b in changes {
		assert out.contains(a), a
		out = out.replace_once(a, b)
	}
	return out
}

fn load(text string) !flowsheet.Loaded {
	return flowsheet.load_text(text)
}

fn only(l flowsheet.Loaded, s flowsheet.Solution) flowsheet.PipeReport {
	return l.report(s).units[0].pipe or { panic('no pipe') }
}

// halves is a pipe's file with the pipe in two, end to end.
fn halves(text string, half map[string]string) string {
	first := with(text, half)
	i := first.index('[unit.line]') or { panic('no line') }
	return first + '\n' + first[i..].replace('unit.line', 'unit.rest').replace('in = "well"',
		'in = "there"').replace('out = "there"', 'out = "end"')
}

// One pipe is the same pipe in two halves: gas and liquid and both, with heat and a
// slope, to what a step of the integration is allowed.
fn test_one_pipe_is_two_halves() {
	for name, text in {
		'two phases': line
		'a gas':      with(line, {
			line.all_after('P = "20 bar"\n').all_before('\n'): gas_only
			'length = "1 km"':                                 'length = "20 km"'
		})
		'a liquid':   with(line, {
			line.all_after('P = "20 bar"\n').all_before('\n'): 'molar_flows = { n-pentane = "5 mol/s", n-decane = "80 mol/s" }'
		})
	} {
		whole := load(text)!
		a := whole.solve()!
		long := if text.contains('20 km') { '20 km' } else { '1 km' }
		half := if long == '20 km' { '10 km' } else { '0.5 km' }
		two := load(halves(text, {
			'length = "${long}"': 'length = "${half}"'
			'rise = "40 m"':      'rise = "20 m"'
			'fittings = 10':      'fittings = 5'
		}))!
		b := two.solve()!
		x, y := a.streams['there'], b.streams['end']
		fell := 20e5 - x.p
		println('${name}: ${x.t} K, ${x.p} Pa; in two, off by ${y.t - x.t:.1e} K and ${y.p - x.p:.1e} Pa of ${fell:.0f}')
		assert math.abs(x.p - y.p) <= 1e-6 * fell, name
		assert math.abs(x.t - y.t) <= 1e-6, name
	}
}

// What the report says of two phases is Beggs and Brill's at each point: the flows and
// densities there, by a flash made afresh. And P falls between points as they say it does,
// the fittings' loss and what speeds the two up in it.
fn test_two_phases_along_a_pipe() {
	l := load(line)!
	s := l.solve()!
	r := only(l, s)
	assert r.points.len >= 11 && r.points[0].length == 0.0 && r.points.last().length == 1000.0
	along := l.transport or { panic('no transport') }
	inlet := s.streams['well']
	mut last := -1.0
	mut slopes := []f64{}
	for p in r.points {
		assert p.length > last
		last = p.length
		at := flowsheet.feed_tp(l.fluid, inlet.flows, p.t, p.p)!
		mut density, mut speed, mut mu := []f64{len: 2}, []f64{len: 2}, []f64{len: 2}
		mut sigma := 0.0
		for ph in at.result.phases {
			k := if ph.label == .vapor { 1 } else { 0 }
			mut mass := 0.0
			for i, c in l.fluid.model.components() {
				mass += ph.state.n[i] * c.mw
			}
			density[k] = mass / ph.state.v
			speed[k] = inlet.total() * ph.fraction * ph.state.v / area(6.0 * 0.0254)
			tr := along.phase(ph.label, p.t, p.p, ph.state.n, ph.state.v)
			mu[k] = tr.viscosity.value
			if k == 0 {
				sigma = tr.surface_tension.value
			}
		}
		b := hydraulics.TwoPhase{
			liquid_speed:     speed[0]
			gas_speed:        speed[1]
			liquid_density:   density[0]
			gas_density:      density[1]
			liquid_viscosity: mu[0]
			gas_viscosity:    mu[1]
			surface_tension:  sigma
			pressure:         p.p
			diameter:         6.0 * 0.0254
			rough:            4.5e-5 / (6.0 * 0.0254)
			rise:             0.04
		}.flow()
		assert p.flow == b.pattern.str()
		near(p.liquid_holdup, b.holdup, 1e-7, 'holdup at ${p.length} m')
		near(p.speed, speed[0] + speed[1], 1e-7, 'speed at ${p.length} m')
		near(p.friction_factor, b.factor, 1e-7, 'friction factor at ${p.length} m')
		near(p.reynolds, b.reynolds, 1e-7, 'Reynolds number at ${p.length} m')
		near(p.vapour_fraction, at.beta, 1e-7, 'vapour fraction at ${p.length} m')
		both := speed[0] + speed[1]
		mixed := (density[0] * speed[0] + density[1] * speed[1]) / both
		slopes << (b.friction + 10.0 / 1000.0 * 0.5 * mixed * both * both + b.weight) / (1.0 - b.surge)
	}
	mut fell := 0.0
	for k in 1 .. r.points.len {
		fell += 0.5 * (slopes[k - 1] + slopes[k]) * (r.points[k].length - r.points[k - 1].length)
	}
	drop := 20e5 - s.streams['there'].p
	println('P falls by ${drop} Pa, ${r.acceleration / drop:.2e} of it to speed up, and ${fell / drop - 1.0:.1e} off its slopes')
	assert r.acceleration > 0.0
	near(fell, drop, 0.1 * r.acceleration / drop, 'the fall in P by its slopes')
	near(r.friction + r.rise + r.acceleration, 20e5 - s.streams['there'].p, 1e-12, 'where P went')
	e := l.report(s).units[0].energy
	assert e.map(it.name) == ['duty', 'lift']
	assert e[0].rate < 0.0 && e[1].rate < 0.0
	// The keys a report's reader has.
	raw := (json2.decode[json2.Any](l.report(s).json())!).as_map()
	unit := (raw['units'] or { panic('no units') }).as_array()[0].as_map()
	pipe := (unit['pipe'] or { panic('no pipe') }).as_map()
	assert pipe.keys().sorted() == ['acceleration', 'friction', 'points', 'rise']
	point := (pipe['points'] or { panic('no points') }).as_array()[0].as_map()
	assert point.keys().sorted() == ['P', 'T', 'flow', 'friction_factor', 'length', 'liquid_holdup',
		'reynolds', 'speed', 'vapour_fraction']
}

// What comes out of a gas on its way isn't always what it's nearest to at the inlet: a wet
// one with a little decane, nearest to its oil, drops water first. Each place's phases are
// a flash's there all the same.
fn test_what_comes_out_of_a_gas() {
	l := load(with(line, {
		'"propane", "n-pentane", "n-decane"]':             '"n-decane", "water"]'
		'T = "300 K"\nP = "20 bar"':                       'T = "400 K"\nP = "40 bar"'
		line.all_after('P = "20 bar"\n').all_before('\n'): 'molar_flows = { methane = "95.35 mol/s", n-decane = "0.65 mol/s", water = "4 mol/s" }'
		'U = "15 W/(m^2*K)"\noutside_T = "280 K"':         'U = "60 W/(m^2*K)"\noutside_T = "383.4 K"'
		'rise = "40 m"\n':                                 ''
	}))!
	points := only(l, l.solve()!).points
	mut first := 0.0
	for p in points {
		r := flash.pt(l.fluid.model, p.t, p.p, [0.9535, 0.0065, 0.04])!
		near(p.vapour_fraction, r.beta, 1e-7, '${p.length} m')
		if p.vapour_fraction < 1.0 && first == 0.0 {
			first = p.length
		}
	}
	assert points[0].vapour_fraction == 1.0 && first > 0.0 && points.last().vapour_fraction < 0.9999
}

// A gas falling slowly with a little liquid in it is outside what Beggs and Brill's fit was made
// for, and it says so.
fn test_outside_the_fit() {
	falling := with(line, {
		line.all_after('P = "20 bar"\n').all_before('\n'): 'molar_flows = { methane = "95 mol/s", n-decane = "0.5 mol/s" }'
		'length = "1 km"':                                 'length = "100 m"'
		'diameter = "6 in"':                               'diameter = "24 in"'
		'rise = "40 m"':                                   'rise = "-100 m"'
	})
	l := load(falling)!
	s := l.solve()!
	assert only(l, s).points.any(it.liquid_holdup == 0.0 && it.vapour_fraction < 1.0)
	assert s.units[0].warnings.len == 1 && s.units[0].warnings[0].contains('outside what the fit was made for')
	assert load(line)!.solve()!.units[0].warnings == []
}

// Cooled in ten strides from far hotter, a wet gas is past where water comes out before
// anything on the way has looked for water: at 398 K, where the last stride begins, it's
// nearest to its oil. Proving where the stride ends finds that, and the pipe is followed
// again with every place proved.
fn test_a_phase_passed_over() {
	gas := with(line, {
		'"propane", "n-pentane", "n-decane"]':             '"n-decane", "water"]'
		'T = "300 K"\nP = "20 bar"':                       'T = "620 K"\nP = "40 bar"'
		line.all_after('P = "20 bar"\n').all_before('\n'): 'molar_flows = { methane = "95.35 mol/s", n-decane = "0.65 mol/s", water = "4 mol/s" }'
		'diameter = "6 in"':                               'diameter = "20 in"'
		'rise = "40 m"\nfittings = 10':                    ''
	})
	z := [0.9535, 0.0065, 0.04]
	fl := load(gas)!.fluid
	hot, wet := flowsheet.feed_tp(fl, z.map(it * 100.0), 620.0, 40e5)!, flowsheet.feed_tp(fl, z.map(it * 100.0),
		383.2, 40e5)!
	assert wet.result.phases.len == 2 && wet.result.phases[1].state.n[2] > 0.99
	l := load(with(gas, {
		'U = "15 W/(m^2*K)"\noutside_T = "280 K"': 'duty = "${100.0 * (wet.h - hot.h)} W"'
	}))!
	s := l.solve()!
	r := only(l, s)
	for p in r.points {
		near(p.vapour_fraction, flash.pt(fl.model, p.t, p.p, z)!.beta, 1e-7, '${p.length} m')
	}
	at := r.points.map(it.vapour_fraction)
	assert at.last() < 1.0 && at[..at.len - 1].all(it == 1.0), at.str()
	begins := r.points[r.points.len - 2].t
	near(begins, 398.0, 2e-3, 'the last stride')
	mut f := flash.follow(fl, flash.pt(fl.model, begins, 40e5, z)!)
	assert f.ph(40e5, flowsheet.feed_tp(fl, z, begins, 40e5)!.h)!.phases.len == 1
	assert f.ph(40e5, wet.h)!.phases.len == 1
	assert s.units[0].warnings == []
}

// A line of gas to a vessel, warmed through its wall by what's outside.
fn warmed(flow string) string {
	return 'format = 11
[components]
names = ["methane", "n-butane", "n-hexane"]
[model]
equation = "PR"
[feed.well]
T = "301.6 K"
P = "10 bar"
flow = "${flow} mol/s"
mole_fractions = { methane = 0.83, n-butane = 0.15, n-hexane = 0.02 }
[unit.line]
type = "pipe"
in = "well"
out = "there"
length = "400 m"
diameter = "60 mm"
rise = "20 m"
U = "10 W/(m^2*K)"
outside_T = "320 K"
'
}

// The less flows, the sooner it's at what's outside: with next to nothing, as while a valve
// beyond it shuts, all along it. Its wall makes a stiff pipe of it then, and it's known for
// one before it begins, from some 0.17 mol/s here.
fn test_next_to_nothing_flows() {
	mut at := map[string]flowsheet.Stream{}
	for flow in ['0.18', '0.17', '0.16', '1e-2', '1e-5', '1e-9', '1e-20'] {
		l := load(warmed(flow))!
		s := l.solve()!
		r := only(l, s)
		assert r.points.len < 120, '${flow}: ${r.points.len}'
		at[flow] = s.streams['there']
		// The gas stands on what's below it, and friction takes what's left.
		assert r.friction > 0.0 && r.rise > 1700.0 && r.rise < 1900.0, '${flow}: ${r.rise}'
	}
	near(at['1e-2'].t, 320.0, 1e-6, 'a little')
	near(at['1e-9'].t, 320.0, 1e-11, 'next to nothing')
	near(at['1e-20'].t, 320.0, 1e-11, 'nothing but for its name')
	near(at['1e-9'].p, at['1e-5'].p, 1e-7, 'its weight alone')
	// Evenly from one side of where it changes to the other, to how closely it's integrated:
	// 0.2 Pa of 10 bar.
	step := at['0.17'].p - at['0.18'].p
	assert step > 0.0
	near(at['0.16'].p, at['0.17'].p + step * math.pow(16.5 / 17.5, 0.8), 5e-7, 'by its friction')
}

// A gas that starts to condense as it nears the speed of sound goes back and forth between
// one phase and two, and is given up.
fn test_a_gas_condensing_as_it_chokes() {
	why := refused(warmed('80'))
	assert why.contains("line: it can't be followed past 35.5"), why
	assert why.ends_with(' m along it in 1000 steps, as happens where a gas starts to condense near the speed of sound'), why
}

// refused is why a file isn't loaded, or solved.
fn refused(text string) string {
	l := load(text) or { return err.msg() }
	l.solve() or { return err.msg() }
	return 'solved'
}

fn test_refused() {
	composition := line.all_after('P = "20 bar"\n').all_before('\n')
	for c in [
		['format = 11', 'format = 10',
			'unit.line.type: a pipe needs format 11 (M16), and this file is format 10'],
		['length = "1 km"', '', 'line: length is missing'],
		['length = "1 km"', 'length = "0 m"', 'a length of 0 m'],
		['length = "1 km"', 'length = "1 kg"', 'unit.line.length'],
		['diameter = "6 in"', 'diameter = "-6 in"', 'an inside diameter of -0.1524 m'],
		['diameter = "6 in"', 'diameter = "6 in"\nroughness = "10 mm"',
			'a roughness of 0.01 m, and it goes from 0 to a twentieth of the diameter, 0.1524 m'],
		['rise = "40 m"', 'rise = "1001 m"',
			"its outlet is 1001 m higher than its inlet, and it's only 1000 m long"],
		['fittings = 10', 'fittings = -1', "its fittings' K is -1"],
		['U = "15 W/(m^2*K)"', 'U = "-15 W/(m^2*K)"', 'a U of -15 W/(m² K)'],
		['outside_T = "280 K"', 'outside_T = "0 K"',
			'unit.line.outside_T: that is 0.0 K, not above absolute zero'],
		['outside_T = "280 K"', '', 'line: outside_T is missing'],
		['U = "15 W/(m^2*K)"', '', 'line: U is missing'],
		['outside_T = "280 K"', 'duty = "1 kW"',
			"unit.line.U: give a pipe's duty, or its U and the T outside it, not both"],
		['length = "1 km"', 'length = "1 km"\nK = 3', 'no key K here'],
		// Too much for the pipe, by what stops it.
		['diameter = "6 in"', 'diameter = "2 in"', 'line: the flow is as fast as it can go'],
		[composition, 'molar_flows = { n-decane = "1500 mol/s" }',
			'line: the flow is as fast as it can go'],
		[composition, 'molar_flows = { methane = "2000 mol/s" }',
			'line: the flow reaches the speed of sound'],
		// A liquid with a gas of nearly all of what's dissolved in it past its Tc.
		[composition, 'molar_flows = { methane = "40 mol/s", n-decane = "20 mol/s" }', 'solved'],
	] {
		got := refused(with(line, {
			c[0]: c[1]
		}))
		assert got.contains(c[2]), '${c[1]}: ${got}'
	}
	// What a file's own reading would have refused first.
	if _ := liquid_pipe(length: 1.0, diameter: 0.1, heat: .through_wall, u: 1.0, outside: 0.0) {
		assert false
	} else {
		assert err.msg().contains('the T outside it is 0 K, not above absolute zero'), err.msg()
	}
	// Two liquids.
	two := with(line, {
		'"n-decane"]':                  '"water"]'
		composition:                    'molar_flows = { n-pentane = "20 mol/s", water = "20 mol/s" }'
		'rise = "40 m"\nfittings = 10': ''
	})
	got := refused(two)
	assert got.contains('two liquids') && got.contains("Beggs and Brill's method is for a gas and one liquid"), got
}

// How much of a pipe its liquid fills where nothing flows can't be told, so two phases that
// don't flow are refused. What stands in for the pipe on a recycle takes them, and gives back
// whatever comes as it came.
fn test_nothing_flowing_in_two_phases() {
	l := load(line)!
	u := l.sheet.units[0].unit
	inlet := l.solve()!.streams['well']
	still := flowsheet.new_splitter('S', [0.0, 1.0])!.calculate(l.fluid, [inlet])!.outlets[0]
	assert still.total() == 0.0 && inlet.result.phases.len == 2
	if _ := u.calculate(l.fluid, [still]) {
		assert false
	} else {
		assert err.msg().contains("nothing flows, so how much of the pipe its liquid fills can't be told"), err.msg()
	}
	pipe := if u is flowsheet.Pipe { u } else { panic('not a pipe') }
	other := pipe.stand_in([still]) or { panic('nothing stands in') }
	for x in [still, inlet] {
		o := other.calculate(l.fluid, [x])!
		assert o.outlets[0].p == x.p && o.outlets[0].h == x.h && o.outlets[0].flows == x.flows
		assert o.energy == [flowsheet.EnergyStream{'duty', 0.0}, flowsheet.EnergyStream{'lift', 0.0}]
	}
}

// A pipe on a recycle that begins empty, a stand-in's until there's something in it; and
// a unit's own model gives the pipe its viscosity.
fn test_on_a_recycle_and_on_its_own_model() {
	db := components.load_default()!
	round := 'format = 11

[components]
names = ["methane", "propane", "n-decane"]

[model]
equation = "PR"

[feed.fresh]
T = "300 K"
P = "20 bar"
molar_flows = { methane = "40 mol/s", propane = "20 mol/s", n-decane = "20 mol/s" }

[unit.mix]
type = "mixer"
in = ["fresh", "back"]
out = "all"
P = "20 bar"

[unit.drum]
type = "flash_drum"
in = "all"
vapour = "gas"
liquid = "oil"
T = "300 K"
P = "20 bar"

[unit.split]
type = "splitter"
in = "oil"
out = ["product", "some"]
fractions = [0.7, 0.3]

[unit.pump]
type = "pump"
in = "some"
out = "up"
outlet_P = "30 bar"
efficiency = 0.75

[unit.line]
type = "pipe"
in = "up"
out = "back"
length = "200 m"
diameter = "3 in"
rise = "30 m"
'
	l := flowsheet.load_text(round, db: db)!
	s := l.solve()!
	back := s.streams['back']
	println('round a pipe: ${back.total()} mol/s at ${back.p} Pa')
	assert back.total() > 5.0 && back.p < 29e5
	assert s.units.last().pipe or { panic('no pipe') }.friction > 0.0
	own := flowsheet.load_text(round.replace('[feed.fresh]', '[model.water]\nequation = "SRK"\n\n[feed.fresh]').replace('type = "pipe"',
		'type = "pipe"\nmodel = "water"'), db: db)!
	other := own.solve()!
	assert other.streams['back'].p != back.p
	near(other.streams['back'].p, back.p, 1e-2, 'on SRK')
}

// A pipe on a model of its own takes that model's viscosity too: water's on IF97, where the
// file's is ChemSep's.
fn test_its_own_models_viscosity() {
	water := 'format = 11

[components]
names = ["water"]

[model]
equation = "PR"

[model.steam]
equation = "IF97"

[feed.cold]
T = "300 K"
P = "10 bar"
flow = "100 mol/s"
mole_fractions = { water = 1 }

[unit.line]
type = "pipe"
model = "steam"
in = "cold"
out = "there"
length = "100 m"
diameter = "3 in"
'
	db := components.load_default()!
	l := flowsheet.load_text(water, db: db)!
	near(l.context.transports['steam'] or { panic('no transport') }.phase(.liquid, 300.0, 10e5, [
		1.0,
	], 1.8e-5).viscosity.value, 8.5e-4, 1e-2, 'IF97')
	own := l.solve()!.units[0].pipe or { panic('no pipe') }
	whole := flowsheet.load_text(water.replace('model = "steam"\n', '').replace('"PR"', '"IF97"').replace('\n[model.steam]\nequation = "IF97"\n',
		''), db: db)!.solve()!.units[0].pipe or { panic('no pipe') }
	near(own.friction, whole.friction, 1e-12, 'on IF97 whole')
	file := flowsheet.load_text(water.replace('model = "steam"\n', ''), db: db)!.solve()!.units[0].pipe or {
		panic('no pipe')
	}
	assert math.abs(file.points[0].reynolds / own.points[0].reynolds - 1.0) > 1e-4
}

// Every number of it can be varied, and its derivatives are its own differences.
fn test_its_numbers_vary() {
	l := load(line)!
	base := l.solve()!
	for key, more in {
		'length':    1.0
		'rise':      1.0
		'fittings':  1.0
		'U':         0.0
		'outside_T': 0.0
		'diameter':  -1.0
	} {
		input := l.input('unit.line.${key}')!
		again := l.with([input], [input.value])!.solve()!
		assert again.streams['there'].p == base.streams['there'].p, key
		up := l.with([input], [input.value * 1.01])!.solve()!
		fell := base.streams['there'].p - up.streams['there'].p
		assert math.abs(fell) > 0.1, key
		if more != 0.0 {
			assert fell * more > 0.0, key
		}
	}
	rough := load(with(line, {
		'length = "1 km"': 'length = "1 km"\nroughness = "0.2 mm"'
	}))!
	assert rough.solve()!.streams['there'].p < base.streams['there'].p
}
