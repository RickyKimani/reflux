module reactors

import expr
import flowsheet
import kinetics
import math
import numeric
import quantity
import thermo

// Conversion is one step of a conversion reactor: a reaction, the reactant
// it's measured by, and the share of what enters the step that reacts: a
// number, or an expression in the reactor's T (D10, as amended before step
// 10), in the reactor's context and with its definitions.
pub struct Conversion {
pub:
	reaction   kinetics.Reaction
	key        int // the species, by index
	conversion f64 // 0 to 1
	expression ?expr.Expr
}

// ConversionReactor runs its reactions in order (D10), each converting its
// share of its key reactant as it reaches that step, so a later reaction
// sees what the earlier ones left. The outlet is at a temperature, or where
// the energy balance puts it.
pub struct ConversionReactor {
pub:
	name    string
	species []kinetics.Species
	steps   []Conversion
	thermal Thermal
	t       f64              // K, if isothermal: 0 for the inlet's
	duty    f64              // W, for .duty
	drop    f64              // Pa
	ctx     expr.Context     // what a step's expression is bound in, T its first slot
	defs    expr.Definitions // and the definitions it may use
}

// ConversionParams are a conversion reactor's specification. A step with an
// expression needs the context and definitions it was read in.
@[params]
pub struct ConversionParams {
pub:
	species []kinetics.Species @[required]
	steps   []Conversion       @[required]
	thermal Thermal
	t       f64
	duty    f64
	drop    f64
	ctx     expr.Context
	defs    expr.Definitions
}

// new_conversion_reactor is a conversion reactor with its specification:
// each step's key a reactant of its reaction, and its conversion from 0 to 1.
pub fn new_conversion_reactor(name string, p ConversionParams) !ConversionReactor {
	check_thermal(name, p.thermal, p.t, p.duty, p.drop)!
	if p.steps.len == 0 {
		return spec_error(name, 'no reactions')
	}
	for s in p.steps {
		r := s.reaction
		k := r.species.index(s.key)
		if k < 0 || r.nu[k] >= 0 {
			what := if s.key >= 0 && s.key < p.species.len {
				p.species[s.key].name
			} else {
				'${s.key}'
			}
			return spec_error(name, '${what} is not a reactant of ${r.name}')
		}
		if e := s.expression {
			if p.ctx.variables.len == 0 || p.ctx.variables[0].name != 'T' {
				return spec_error(name, "${r.name}'s conversion is an expression with no context to read T from")
			}
			if !e.dim.is_dimensionless() {
				return spec_error(name, "${r.name}'s conversion must be a pure number")
			}
			if what := beyond_t(e, &p.defs) {
				return spec_error(name, "${r.name}'s conversion may depend on T alone, and this uses ${what}")
			}
		} else if !(s.conversion >= 0 && s.conversion <= 1) {
			return spec_error(name, "${r.name}'s conversion is ${s.conversion}, not from 0 to 1")
		}
	}
	return ConversionReactor{
		name:    name
		species: p.species
		steps:   p.steps
		thermal: p.thermal
		t:       p.t
		duty:    p.duty
		drop:    p.drop
		ctx:     p.ctx
		defs:    p.defs
	}
}

// beyond_t is what an expression uses besides T, through its definitions
// too, if anything: P, or a member such as p[CH4].
fn beyond_t(e expr.Expr, defs &expr.Definitions) ?string {
	for n in e.nodes {
		match n.kind {
			.var {
				if n.index != 0 {
					return n.text
				}
			}
			.member {
				return n.text
			}
			.def {
				if what := beyond_t(defs.exprs[n.index], defs) {
					return what
				}
			}
			else {}
		}
	}
	return none
}

// conversion_at is a step's conversion at T: its number, or its expression's
// value there, which must be from 0 to 1.
fn (c ConversionReactor) conversion_at(s Conversion, t f64) !f64 {
	e := s.expression or { return s.conversion }
	mut x := []f64{len: c.ctx.slots()}
	x[0] = t
	v := e.eval(&c.defs, x)
	if !(v >= 0 && v <= 1) {
		return spec_error(c.name, "${s.reaction.name}'s conversion is ${kinetics.sig(v)} at ${quantity.said(t, .temperature)}, not from 0 to 1")
	}
	return v
}

// inlet_ports is in.
pub fn (c ConversionReactor) inlet_ports() []string {
	return ['in']
}

// outlet_ports is out.
pub fn (c ConversionReactor) outlet_ports() []string {
	return ['out']
}

// energy_ports names its duty, which an adiabatic reactor hasn't (M8's D3).
pub fn (c ConversionReactor) energy_ports() []string {
	return energy_names(c.thermal)
}

// flows_out runs the steps on the inlet's flows at the outlet's T: each
// step's extent is its conversion of its key as it enters the step, over the
// key's coefficient. A step that would take a reactant below zero beyond
// rounding, 1e-12 of the flow, is refused, with how far; within it, the
// reactant is zero.
fn (c ConversionReactor) flows_out(flows []f64, t f64) ![]f64 {
	total := numeric.sum(flows)
	mut n := flows.clone()
	for s in c.steps {
		r := s.reaction
		before := n[s.key]
		x := c.conversion_at(s, t)!
		extent := x * before / -r.nu[r.species.index(s.key)]
		for q, j in r.species {
			n[j] += r.nu[q] * extent
		}
		for j in r.species {
			if n[j] >= 0 {
				continue
			}
			if n[j] >= -1e-12 * total {
				n[j] = 0
				continue
			}
			return spec_error(c.name, '${r.name} needs more ${c.species[j].name} than there is: converting ${x} of its ${c.species[s.key].name} would leave ${quantity.said(n[j], .molar_flow)}')
		}
	}
	return n
}

// calculate finds the outlet at T or by the energy balance, the steps run at
// the outlet's T, and warns of any reaction it takes past equilibrium.
pub fn (c ConversionReactor) calculate(fl thermo.Fluid, inlets []flowsheet.Stream) !flowsheet.Outcome {
	return c.outcome(fl, inlets, none)
}

// calculate_from brackets the energy balance's T around the last point's
// (M8's D6).
pub fn (c ConversionReactor) calculate_from(fl thermo.Fluid, inlets []flowsheet.Stream, last flowsheet.UnitResult) !flowsheet.Outcome {
	return c.outcome(fl, inlets, last_t(last))
}

fn (c ConversionReactor) outcome(fl thermo.Fluid, inlets []flowsheet.Stream, from ?f64) !flowsheet.Outcome {
	inlet := one_inlet(c.name, fl, inlets, c.species.len)!
	at := ConversionAt{c, fl, inlet.flows, pressure_out(c.name, inlet, c.drop)!}
	o := thermal_outcome(c.name, at, inlet, c.thermal, c.t, c.duty, kinetics.element_rows(c.species),
		from)!
	return flowsheet.Outcome{
		...o
		warnings: c.past_equilibrium(o.outlets[0])
	}
}

// ConversionAt is a conversion reactor's outlet at a temperature: the steps
// run on the inlet's flows at that T, whose conversions may depend on it.
struct ConversionAt {
	c     ConversionReactor
	fl    thermo.Fluid
	flows []f64 // the inlet's
	p     f64
}

fn (a ConversionAt) outlet_at(t f64) !flowsheet.Stream {
	if !(math.is_finite(t) && t > 0) {
		return failed(a.c.name, 'no outlet at ${quantity.said(t, .temperature)}')
	}
	return at_tp(a.c.name, a.fl, a.c.flows_out(a.flows, t)!, t, a.p)
}

// equilibrium_tol is how far past equilibrium, in ln(Q/K), rounding may put
// an outlet: Q from a flash's ln φ, and K from a quadrature, each good to
// about 1e-12.
const equilibrium_tol = 1e-8

// extent_tol is how far, in extent over the outlet's flow, an outlet may
// be past its equilibrium and not be warned of (M7's D18, as amended in
// step 11): a millionth, a few tenths of a ppm in a mole fraction, which
// no report shows. CAT 1's afterburner burns its carbon monoxide and
// hydrogen completely, with stoichiometric oxygen at 800 °C, 1.4e-7 and
// 4.2e-7 of its flow past equilibrium (K 1.7e18), its methane 3e-14; the
// flows' rounding, 1e-12, would have warned of the first two.
const extent_tol = 1e-6

// past_equilibrium warns of each step's reaction that the outlet is past
// equilibrium for (D10, as amended before step 10): its Q, from the outlet's
// fugacities in bar, above its K at 1 bar from the Gibbs energies (D7), and
// (M7's D18) by an extent more than a millionth of the flow. Complete
// combustion leaves a reactant at exactly 0, so Q is infinite, but its
// equilibrium is a few tenths of a ppm short of it. A reaction whose
// species lack formation data is noted as unchecked.
fn (c ConversionReactor) past_equilibrium(outlet flowsheet.Stream) []string {
	mut out := []string{}
	st := outlet.result.phases[0].state
	total := numeric.sum(st.n)
	ln_p := math.log(st.p / 1e5)
	mut seen := []string{}
	for s in c.steps {
		r := s.reaction
		if r.name in seen {
			continue
		}
		seen << r.name
		std := r.standard(c.species, st.t) or {
			out << "${r.name}'s equilibrium wasn't checked: ${err.msg()}"
			continue
		}
		mut ln_q := 0.0
		for q, j in r.species {
			ln_q += r.nu[q] * (math.log(st.n[j] / total) + st.ln_phi[j] + ln_p)
		}
		gap := ln_q - std.ln_k
		if gap > equilibrium_tol && extent_past(st, r, total, ln_p, std.ln_k) > extent_tol * total {
			ratio := if gap < 700 { kinetics.sig(math.exp(gap)) } else { 'beyond 1e304' }
			out << '${r.name} is past equilibrium at the outlet: Q/K = ${ratio} at ${quantity.said(st.t, .temperature)} and ${kinetics.sig(st.p / 1e5)} bar, so no reactor could convert this much'
		}
	}
	return out
}

// ln_q_back is ln Q, on fugacities in bar, with the outlet taken back along
// its reaction by an extent δ, n − δν, its ln φ held.
fn ln_q_back(st thermo.State, r kinetics.Reaction, total f64, ln_p f64, delta f64) f64 {
	mut nt := total
	for q, _ in r.species {
		nt -= delta * r.nu[q]
	}
	mut ln_q := 0.0
	for q, j in r.species {
		ln_q += r.nu[q] * (math.log((st.n[j] - delta * r.nu[q]) / nt) + st.ln_phi[j] + ln_p)
	}
	return ln_q
}

// extent_past is how far back along its reaction an outlet past its
// equilibrium must go to reach it, mol/s of extent (D18): the δ at which
// n − δν has ln Q = ln K, by bisection in ln δ, from 1e-300 of the flow to
// the most its products allow. Going back lowers ln Q, products leaving and
// reactants coming back.
fn extent_past(st thermo.State, r kinetics.Reaction, total f64, ln_p f64, ln_k f64) f64 {
	mut hi := math.inf(1)
	for q, j in r.species {
		if r.nu[q] > 0.0 {
			hi = math.min(hi, st.n[j] / r.nu[q])
		}
	}
	if !math.is_finite(hi) || ln_q_back(st, r, total, ln_p, hi * (1.0 - 1e-12)) - ln_k > 0.0 {
		return hi
	}
	mut lo := 1e-300 * total
	if ln_q_back(st, r, total, ln_p, lo) - ln_k <= 0.0 {
		return lo
	}
	mut a := math.log(lo)
	mut b := math.log(hi * (1.0 - 1e-12))
	for _ in 0 .. 200 {
		m := 0.5 * (a + b)
		if ln_q_back(st, r, total, ln_p, math.exp(m)) - ln_k > 0.0 {
			a = m
		} else {
			b = m
		}
		if b - a <= 1e-12 {
			break
		}
	}
	return math.exp(b)
}
