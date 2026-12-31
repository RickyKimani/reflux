module columns

import expr
import math
import numeric
import quantity

// Specs as equations (D10, as amended in step 4): each spec an equation
// over the column's names, parsed and bound by expr, its units checked,
// and its derivatives exact, from one tape for all of them. The names:
// - reflux_ratio (L₀/D, with a condenser) and boilup_ratio (V_N/B, with a
//   reboiler);
// - condenser.duty and reboiler.duty, the border's unknowns;
// - each product's F, T, n[…] and x[…]: distillate (a total or mixed
//   condenser's liquid), vapour (a partial or mixed condenser's vapour, or
//   the top stage's without a condenser), bottoms, and each draw by its
//   name;
// - feeds.F and feeds.n[…], the feeds' flows, for a recovery;
// - stage1.T to stageN.T, each stage's T (D10's stage[5].T, spelled as
//   expr's names allow).
//
// A spec's row is lhs − rhs over its scale: the feeds' flow for a flow,
// fref·1e4 J/mol for a duty, 100 K for a temperature, 1 for a ratio or a
// fraction.

// ProductKind is how a product leaves its stage.
pub enum ProductKind {
	liquid_distillate // s·L₀ from a total or mixed condenser
	vapour_top        // the top stage's vapour
	bottoms           // the bottom stage's liquid
	liquid_draw
	vapour_draw
}

// ProductDef is a product: its name, how it leaves, and its stage.
pub struct ProductDef {
pub:
	name  string
	kind  ProductKind
	stage int // 0-based
}

// product_defs is every stream leaving the column: the top's, the draws'
// and the bottoms.
pub fn (col &Column) product_defs() []ProductDef {
	return products_of(col.config)
}

// products_of is every stream leaving a column of this config, in the
// order of its outlet ports: the top's, the draws' and the bottoms.
pub fn products_of(config Config) []ProductDef {
	mut out := []ProductDef{}
	match config.condenser {
		.total {
			out << ProductDef{'distillate', .liquid_distillate, 0}
		}
		.partial, .none {
			out << ProductDef{'vapour', .vapour_top, 0}
		}
		.partial_mixed {
			out << ProductDef{'vapour', .vapour_top, 0}
			out << ProductDef{'distillate', .liquid_distillate, 0}
		}
	}
	for d in config.draws {
		out << ProductDef{d.name, if d.phase == .liquid {
			ProductKind.liquid_draw
		} else {
			.vapour_draw
		}, d.stage - 1}
	}
	out << ProductDef{'bottoms', .bottoms, config.stages - 1}
	return out
}

// within_feeds refuses products that the feeds can't make, whatever the stages do,
// before anything is solved (M16 step 2): no search for a column that can't be says
// why there's none. It looks at what the specs fix outright and the draws' own rates.
fn (col &Column) within_feeds() ! {
	products := col.product_defs()
	fixed := col.simple_specs()
	mut flow := []f64{len: products.len} // each product's, or 0 where the stages set it
	for i, p in products {
		for d in col.config.draws {
			if d.name == p.name {
				flow[i] = d.rate
			}
		}
	}
	mut fed := []f64{len: col.nc}
	for f in col.config.feeds {
		for i, x in f.flows {
			fed[i] += x
		}
	}
	mut wanted := []f64{len: col.nc}
	for i, slot in col.specs.slots {
		v := fixed[col.specs.slot_name(i)] or { continue }
		if slot.kind == .product_f {
			flow[slot.product] = v
		} else if slot.kind == .product_n && slot.n == 1 {
			wanted[slot.comp] += v
		} else if slot.kind == .product_n && v > slot.of(fed) * (1.0 + hair) {
			return bad('${col.component_name(slot)} is asked for at ${quantity.said(v, .molar_flow)}, and its feeds bring ${quantity.said(slot.of(fed), .molar_flow)} of it')
		}
	}
	mut asked, mut unasked := []string{}, []string{}
	for i, p in products {
		if flow[i] > 0.0 {
			asked << p.name
		} else {
			unasked << p.name
		}
	}
	total := numeric.sum(flow)
	what := if asked.len == 1 {
		'${asked[0]} is asked for at ${quantity.said(total, .molar_flow)}'
	} else {
		'${asked.join(' and ')} are asked for at ${quantity.said(total, .molar_flow)} in all'
	}
	if total > col.fref * (1.0 + hair) {
		return bad('${what}, and its feeds bring ${quantity.said(col.fref, .molar_flow)}')
	}
	if unasked.len > 0 && total >= col.fref * (1.0 - hair) {
		return bad('${what}, all that its feeds bring, which leaves nothing for ${unasked.join(' or ')}')
	}
	for k, w in wanted {
		if w > fed[k] * (1.0 + hair) {
			return bad('${col.members[k]} is asked for at ${quantity.said(w, .molar_flow)}, and its feeds bring ${quantity.said(fed[k], .molar_flow)} of it')
		}
	}
	for i, slot in col.specs.slots {
		x := fixed[col.specs.slot_name(i)] or { continue }
		if slot.kind != .product_x {
			continue
		}
		name := products[slot.product].name
		if x > 1.0 {
			return bad('${name} is asked for with a mole fraction of ${quantity.figures(x, 6)} of ${col.component_name(slot)}')
		}
		f := flow[slot.product]
		if f * x > slot.of(fed) * (1.0 + hair) {
			return bad('${name} is asked for at ${quantity.said(f, .molar_flow)} with a mole fraction of ${quantity.figures(x, 6)} of ${col.component_name(slot)}, which takes ${quantity.said(f * x, .molar_flow)} of it, and its feeds bring ${quantity.said(slot.of(fed), .molar_flow)}')
		}
	}
}

// hair is how near two flows are the same, as a fraction of them.
const hair = 1e-9

// Dep is one term of a name's derivative: in z = [x, u], index i, d.
struct Dep {
	i int
	d f64
}

enum NameKind {
	reflux_ratio
	boilup_ratio
	duty_c
	duty_r
	product_f
	product_t
	feeds_f
	stage_t
	product_n
	product_x
	feeds_n
}

// NameSlot is where one of the tape's inputs comes from.
struct NameSlot {
	kind    NameKind
	product int // into product_defs
	stage   int
	comp    int // the fluid's component, or the first of a group's
	n       int = 1 // how many it is, a group's together
}

// of is a slot's part of what's given for each of the fluid's components.
fn (s NameSlot) of(each []f64) f64 {
	mut out := each[s.comp]
	for i in 1 .. s.n {
		out += each[s.comp + i]
	}
	return out
}

// places are where a slot's components are among the column's active ones: none where
// no feed has any of them.
fn (col &Column) places(s NameSlot) []int {
	mut out := []int{cap: s.n}
	for i in 0 .. s.n {
		k := col.active.index(s.comp + i)
		if k >= 0 {
			out << k
		}
	}
	return out
}

// component_name is what a slot's component is called, or its group.
fn (col &Column) component_name(s NameSlot) string {
	if s.n > 1 {
		for g in col.config.groups {
			if g.first == s.comp && g.n == s.n {
				return g.name
			}
		}
	}
	return col.members[s.comp]
}

// component_slots are a family's: each of the fluid's components, then each group.
fn (col &Column) component_slots(kind NameKind, product int) []NameSlot {
	mut out := []NameSlot{cap: col.nc + col.config.groups.len}
	for i in 0 .. col.nc {
		out << NameSlot{
			kind:    kind
			product: product
			comp:    i
		}
	}
	for g in col.config.groups {
		out << NameSlot{
			kind:    kind
			product: product
			comp:    g.first
			n:       g.n
		}
	}
	return out
}

// ColumnSpec is one spec, bound.
pub struct ColumnSpec {
pub:
	text     string
	equation expr.Equation
	scale    f64
}

// Specs is a column's specs, bound in its names and compiled.
pub struct Specs {
pub:
	context expr.Context
	specs   []ColumnSpec
	defs    expr.Definitions
mut:
	slots []NameSlot
	names []string // each slot's name, as a spec writes it
	tape  expr.Tape
	// shift is what each spec's left side is over its right on the way to one it's
	// hard to begin from (continuation.v), and empty for the column itself.
	shift []f64
}

// shifted is spec k's shift, SI.
fn (s &Specs) shifted(k int) f64 {
	return s.shift[k] or { 0.0 }
}

// slot_name is slot i's name, as a spec writes it: reflux_ratio,
// distillate.F, bottoms.x[N-butane].
fn (s &Specs) slot_name(i int) string {
	return s.names[i] or { '' }
}

// names is the column's context for specs, where each slot comes from, and
// each slot's name.
fn (col &Column) names() (expr.Context, []NameSlot, []string) {
	temperature := quantity.Dimension.temperature.dim()
	flow := quantity.Dimension.molar_flow.dim()
	power := quantity.Dimension.power.dim()
	none_ := quantity.Dim{}
	mut variables := []expr.Variable{}
	mut families := []expr.Family{}
	mut scopes := []expr.Scope{}
	// A group's name is one more member of each family.
	mut called, mut keys := col.members.clone(), col.keys.clone()
	for g in col.config.groups {
		keys[g.name] = called.len
		called << g.name
	}
	mut scalar := []NameSlot{}
	mut member := []NameSlot{}
	if col.config.condenser != .none {
		variables << expr.Variable{'reflux_ratio', none_}
		scalar << NameSlot{
			kind: .reflux_ratio
		}
		variables << expr.Variable{'condenser.duty', power}
		scalar << NameSlot{
			kind: .duty_c
		}
		scopes << expr.Scope{'condenser', 'end'}
	}
	if col.config.reboiler != .none {
		variables << expr.Variable{'boilup_ratio', none_}
		scalar << NameSlot{
			kind: .boilup_ratio
		}
		variables << expr.Variable{'reboiler.duty', power}
		scalar << NameSlot{
			kind: .duty_r
		}
		scopes << expr.Scope{'reboiler', 'end'}
	}
	for p, d in col.product_defs() {
		scopes << expr.Scope{d.name, 'product'}
		variables << expr.Variable{'${d.name}.F', flow}
		scalar << NameSlot{
			kind:    .product_f
			product: p
		}
		variables << expr.Variable{'${d.name}.T', temperature}
		scalar << NameSlot{
			kind:    .product_t
			product: p
		}
		families << expr.Family{'${d.name}.n', flow, called, keys}
		families << expr.Family{'${d.name}.x', none_, called, keys}
		member << col.component_slots(.product_n, p)
		member << col.component_slots(.product_x, p)
	}
	scopes << expr.Scope{'feeds', 'set of feeds'}
	variables << expr.Variable{'feeds.F', flow}
	scalar << NameSlot{
		kind: .feeds_f
	}
	families << expr.Family{'feeds.n', flow, called, keys}
	member << col.component_slots(.feeds_n, 0)
	for j in 0 .. col.n {
		scopes << expr.Scope{'stage${j + 1}', 'stage'}
		variables << expr.Variable{'stage${j + 1}.T', temperature}
		scalar << NameSlot{
			kind:  .stage_t
			stage: j
		}
	}
	mut slots := scalar.clone()
	slots << member
	mut names := variables.map(it.name)
	for f in families {
		for m in f.members {
			names << '${f.name}[${m}]'
		}
	}
	return expr.Context{
		variables: variables
		families:  families
		scopes:    scopes
	}, slots, names
}

// spec_scale is a spec's scale by its units.
fn (col &Column) spec_scale(d quantity.Dim) f64 {
	if d.eq(quantity.Dimension.molar_flow.dim()) {
		return col.fref
	}
	if d.eq(quantity.Dimension.power.dim()) {
		return col.href
	}
	if d.eq(quantity.Dimension.temperature.dim()) {
		return 100.0
	}
	return 1.0
}

// bind_specs parses each spec in the column's names and compiles them. A
// spec that doesn't parse, names what the column hasn't, has sides of
// different units or isn't an equation is refused, with where.
fn (col &Column) bind_specs(texts []string) !Specs {
	ctx, slots, names := col.names()
	defs := expr.Definitions{}
	mut specs := []ColumnSpec{}
	mut exprs := []expr.Expr{}
	for k, text in texts {
		q := expr.equation(ctx, &defs, text) or {
			return bad('spec ${k + 1}, "${text}": ${err.msg()}')
		}
		if q.relation != .eq {
			return bad('spec ${k + 1}, "${text}": a column\'s spec is an equation, with =, not a bound')
		}
		specs << ColumnSpec{
			text:     text
			equation: q
			scale:    col.spec_scale(q.lhs.dim)
		}
		exprs << q.lhs
		exprs << q.rhs
	}
	return Specs{
		context: ctx
		specs:   specs
		defs:    defs
		slots:   slots
		names:   names
		tape:    expr.compile(ctx, &defs, exprs)
	}
}

// product_flow is a product's flow of active component k at (x, u), and
// its derivative's terms in z = [x, u].
fn (col &Column) product_flow(x []f64, u []f64, d ProductDef, k int) (f64, []Dep) {
	j := d.stage
	match d.kind {
		.liquid_distillate {
			s := col.s(x, u)
			lk := x[col.l_at(0, k)]
			return s * lk, [Dep{col.l_at(0, k), s}, Dep{col.nvar + col.sb, lk}]
		}
		.vapour_top {
			return x[col.v_at(0, k)], [Dep{col.v_at(0, k), 1.0}]
		}
		.bottoms {
			return x[col.l_at(j, k)], [Dep{col.l_at(j, k), 1.0}]
		}
		.liquid_draw, .vapour_draw {
			liquid := d.kind == .liquid_draw
			at := if liquid { col.l_at(j, 0) } else { col.v_at(j, 0) }
			rate := if liquid { col.liq_rate[j] } else { col.vap_rate[j] }
			ratio := if liquid { col.liq_s[j] } else { col.vap_s[j] }
			unfixed := if liquid { col.liq_free[j] } else { col.vap_free[j] }
			fk := x[at + k]
			if unfixed >= 0 {
				r := u[unfixed]
				return r * fk, [Dep{at + k, r}, Dep{col.nvar + unfixed, fk}]
			}
			if rate > 0.0 {
				mut tot := 0.0
				for m in 0 .. col.c {
					tot += x[at + m]
				}
				mut deps := []Dep{cap: col.c}
				for m in 0 .. col.c {
					dd := if m == k { rate / tot } else { 0.0 }
					deps << Dep{at + m, dd - rate * fk / (tot * tot)}
				}
				return rate * fk / tot, deps
			}
			return ratio * fk, [Dep{at + k, ratio}]
		}
	}
}

// name_values is each slot's value at (x, u), and its derivative's terms.
fn (col &Column) name_values(x []f64, u []f64, slots []NameSlot) ([]f64, [][]Dep) {
	defs := col.product_defs()
	// Each product's flows, total and terms, once.
	mut flows := [][]f64{len: defs.len, init: []f64{len: col.c}}
	mut fdeps := [][][]Dep{len: defs.len, init: [][]Dep{len: col.c}}
	mut totals := []f64{len: defs.len}
	for p, d in defs {
		for k in 0 .. col.c {
			v, deps := col.product_flow(x, u, d, k)
			flows[p][k] = v
			fdeps[p][k] = deps
			totals[p] += v
		}
	}
	mut values := []f64{len: slots.len}
	mut deps := [][]Dep{len: slots.len}
	for q, sl in slots {
		match sl.kind {
			.reflux_ratio {
				// L₀/D, D every top product.
				mut l0 := 0.0
				for k in 0 .. col.c {
					l0 += x[col.l_at(0, k)]
				}
				mut dt := 0.0
				mut dd := []Dep{}
				for p, d in defs {
					if d.kind in [.liquid_distillate, .vapour_top] {
						dt += totals[p]
						for k in 0 .. col.c {
							dd << fdeps[p][k]
						}
					}
				}
				values[q] = l0 / dt
				mut out := []Dep{}
				for k in 0 .. col.c {
					out << Dep{col.l_at(0, k), 1.0 / dt}
				}
				for e in dd {
					out << Dep{e.i, -l0 / (dt * dt) * e.d}
				}
				deps[q] = out
			}
			.boilup_ratio {
				mut v := 0.0
				mut l := 0.0
				j := col.n - 1
				for k in 0 .. col.c {
					v += x[col.v_at(j, k)]
					l += x[col.l_at(j, k)]
				}
				values[q] = v / l
				mut out := []Dep{}
				for k in 0 .. col.c {
					out << Dep{col.v_at(j, k), 1.0 / l}
					out << Dep{col.l_at(j, k), -v / (l * l)}
				}
				deps[q] = out
			}
			.duty_c {
				values[q] = u[col.qc]
				deps[q] = [Dep{col.nvar + col.qc, 1.0}]
			}
			.duty_r {
				values[q] = u[col.qr]
				deps[q] = [Dep{col.nvar + col.qr, 1.0}]
			}
			.product_f {
				values[q] = totals[sl.product]
				mut out := []Dep{}
				for k in 0 .. col.c {
					out << fdeps[sl.product][k]
				}
				deps[q] = out
			}
			.product_t {
				d := defs[sl.product]
				if d.kind == .liquid_distillate && col.config.condenser == .total
					&& col.config.subcool_t != 0.0 {
					values[q] = col.config.subcool_t
				} else {
					values[q] = x[col.t_at(d.stage)]
					if d.kind == .liquid_distillate && col.config.condenser == .total {
						values[q] -= col.config.subcool_margin
					}
					deps[q] = [Dep{col.t_at(d.stage), 1.0}]
				}
			}
			.feeds_f {
				values[q] = col.fref
			}
			.stage_t {
				values[q] = x[col.t_at(sl.stage)]
				deps[q] = [Dep{col.t_at(sl.stage), 1.0}]
			}
			.product_n, .product_x {
				ks := col.places(sl)
				if ks.len == 0 {
					continue
				}
				p := sl.product
				if sl.kind == .product_n {
					mut out := []Dep{}
					for k in ks {
						values[q] += flows[p][k]
						out << fdeps[p][k]
					}
					deps[q] = out
				} else {
					// A product's composition is its stage's phase's, so no
					// ratio or rate enters it, and its derivative in one is
					// exactly 0, not ε of the terms that cancel.
					d := defs[p]
					at := if d.kind in [.liquid_distillate, .bottoms, .liquid_draw] {
						col.l_at(d.stage, 0)
					} else {
						col.v_at(d.stage, 0)
					}
					mut t := 0.0
					for m in 0 .. col.c {
						t += x[at + m]
					}
					mut wanted := 0.0
					for k in ks {
						wanted += x[at + k]
					}
					xk := wanted / t
					values[q] = xk
					mut out := []Dep{cap: col.c}
					for m in 0 .. col.c {
						out << Dep{at + m, (if m in ks { 1.0 } else { 0.0 }) / t - xk / t}
					}
					deps[q] = out
				}
			}
			.feeds_n {
				mut s := 0.0
				for k in col.places(sl) {
					for j in 0 .. col.n {
						s += col.feed[j][k]
					}
				}
				values[q] = s
			}
		}
	}
	return values, deps
}

// spec_rows is each spec's row at (x, u), lhs − rhs over its scale, and,
// if asked, its exact derivatives: in x into c, in u into d, spec k's in
// row first + k of each (after a total condenser's energy balance).
fn (col &Column) spec_rows(x []f64, u []f64, want bool, mut c [][]f64, mut d [][]f64, first int) []f64 {
	sp := col.specs
	m := sp.specs.len
	values, deps := col.name_values(x, u, sp.slots)
	mut buf := sp.tape.buffer()
	sp.tape.eval(values, mut buf)
	mut g := []f64{len: m}
	for k in 0 .. m {
		g[k] = (sp.tape.output(&buf, 2 * k) - sp.tape.output(&buf, 2 * k + 1) - sp.shifted(k)) / sp.specs[k].scale
	}
	if !want {
		return g
	}
	inputs := values.len
	mut grad := []f64{len: 2 * m * inputs}
	sp.tape.gradient(mut buf, mut grad)
	for k in 0 .. m {
		row := first + k
		for q in 0 .. col.nvar {
			c[row][q] = 0.0
		}
		for q in 0 .. col.nb {
			d[row][q] = 0.0
		}
		for s in 0 .. inputs {
			w := (grad[2 * k * inputs + s] - grad[(2 * k + 1) * inputs + s]) / sp.specs[k].scale
			if w == 0.0 {
				continue
			}
			for e in deps[s] {
				if e.i < col.nvar {
					c[row][e.i] += w * e.d
				} else {
					d[row][e.i - col.nvar] += w * e.d
				}
			}
		}
	}
	return g
}

// spec_sizes is each spec's larger side at (x, u) over its scale, 1 at
// least: what its row's rounding is in proportion to (reflux_ratio = 1e5's
// row rounds at 1e-11).
fn (col &Column) spec_sizes(x []f64, u []f64) []f64 {
	sp := col.specs
	values, _ := col.name_values(x, u, sp.slots)
	mut buf := sp.tape.buffer()
	sp.tape.eval(values, mut buf)
	mut out := []f64{len: sp.specs.len}
	for k in 0 .. sp.specs.len {
		big := math.max(math.abs(sp.tape.output(&buf, 2 * k)), math.abs(sp.tape.output(&buf, 2 * k + 1)))
		out[k] = math.max(1.0, big / sp.specs[k].scale)
	}
	return out
}

// spec_values is each spec's two sides at (x, u), each by its tree, not
// the tape: the check's own evaluation.
fn (col &Column) spec_values(x []f64, u []f64) ![][]f64 {
	sp := col.specs
	values, _ := col.name_values(x, u, sp.slots)
	why := []string{len: values.len}
	mut out := [][]f64{}
	for k, s in sp.specs {
		l := s.equation.lhs.value(&sp.defs, values, why)!
		r := s.equation.rhs.value(&sp.defs, values, why)!
		out << [l, r + sp.shifted(k)]
	}
	return out
}
