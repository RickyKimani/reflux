// A fluid's binary of two of its compounds (M12 step 13, `reflux envelope
// --binary`): the model with the others absent is the binary fluid itself,
// built from the same data, to rounding, and its diagram is the binary's.
import components
import envelope
import math
import thermo

fn test_binary_of_a_ternary_is_the_binary() {
	db := components.open(components.data_root(), [])!
	three := db.setup(.pr, ['methane', 'ethane', 'propane'])!.fluid.model
	two := db.setup(.pr, ['methane', 'propane'])!.fluid.model
	sub := envelope.binary_of(three, 0, 2)!
	assert sub.components().map(it.name) == two.components().map(it.name)
	mut worst := 0.0
	for t in [200.0, 250.0, 300.0] {
		for p in [1e5, 2e6, 5e6] {
			for x in [0.1, 0.5, 0.9] {
				n := [x, 1.0 - x]
				for root in [thermo.Root.liquid, .vapor] {
					a := sub.phase(t, p, n, root)!
					b := two.phase(t, p, n, root)!
					assert sub.phase_label(a) == two.phase_label(b)
					for i in 0 .. 2 {
						worst = math.max(worst, math.abs(a.ln_phi[i] - b.ln_phi[i]))
					}
					worst = math.max(worst, math.abs(a.v / b.v - 1.0))
					da := sub.ln_phi_derivs(a)!
					db_ := two.ln_phi_derivs(b)!
					for k in 0 .. 4 {
						worst = math.max(worst, math.abs(da.dn[k] - db_.dn[k]))
					}
					for i in 0 .. 2 {
						worst = math.max(worst, math.abs(da.dt[i] - db_.dt[i]) * t)
						worst = math.max(worst, math.abs(da.dp[i] - db_.dp[i]) * p)
					}
					ra, rb := sub.phase_residual(a), two.phase_residual(b)
					worst = math.max(worst, math.abs(ra.h - rb.h) / (thermo.r_gas * t))
				}
			}
		}
	}
	// A sum over three compounds with one zero against one over two: the
	// same terms, in another order.
	assert worst <= 1e-12, 'worst ${worst}'
	d3 := envelope.pxy(sub, 250.0)!
	d2 := envelope.pxy(two, 250.0)!
	assert d3.branches.len == d2.branches.len
	for k, b in d3.branches {
		assert b.end == d2.branches[k].end && b.points.len == d2.branches[k].points.len
		for i, pt in b.points {
			assert math.abs(pt.p / d2.branches[k].points[i].p - 1.0) <= 1e-10
		}
	}
}

fn test_binary_of_refusals() {
	db := components.open(components.data_root(), [])!
	m := db.setup(.pr, ['methane', 'ethane', 'propane'])!.fluid.model
	for ij in [[0, 0], [-1, 1], [0, 3]] {
		envelope.binary_of(m, ij[0], ij[1]) or { continue }
		assert false, '${ij} taken'
	}
	two := db.setup(.pr, ['methane', 'ethane'])!.fluid.model
	b := envelope.binary_of(two, 0, 1)!
	assert b.components().map(it.name) == two.components().map(it.name)
	swapped := envelope.binary_of(two, 1, 0)!
	assert swapped.components()[0].name == two.components()[1].name
}
