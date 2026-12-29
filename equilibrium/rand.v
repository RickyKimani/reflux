module equilibrium

import math
import numeric

// The RAND method (White, Johnson and Dantzig, 1958; D9) in the form NASA's
// CEA uses (Gordon and McBride, NASA RP-1311, 1994, §2.5 and §3.3): Newton
// on the constraints' potentials π and on ln n, the total amount as a
// variable of its own, with every species' amount in log space, so that
// one that vanishes is a large negative ln nⱼ and never a negative nⱼ.
//
// It minimises
//
//     G/RT = Σⱼ nⱼ μⱼ/RT,   μⱼ/RT = gⱼ + ln(P/p°) + ln(nⱼ/n) + ln φⱼ,
//
// subject to C·n = b, at fixed φ: the caller updates φ between calls for a
// non-ideal gas (D9). C's rows are the elements, or for an equilibrium over
// chosen reactions, what those reactions conserve. Each step solves, for π
// and Δln n,
//
//     Σᵢ (Σⱼ cₖⱼcᵢⱼnⱼ) πᵢ + (Σⱼ cₖⱼnⱼ) Δln n = bₖ − Σⱼ cₖⱼnⱼ + Σⱼ cₖⱼnⱼ μⱼ/RT
//     Σᵢ (Σⱼ cᵢⱼnⱼ) πᵢ + (Σⱼ nⱼ − n) Δln n = n − Σⱼ nⱼ + Σⱼ nⱼ μⱼ/RT
//
// then Δln nⱼ = −μⱼ/RT + Σᵢ cᵢⱼπᵢ + Δln n, damped by CEA's control factor.

// max_steps bounds the RAND steps of one minimisation.
const max_steps = 500

// rand_tol is how far a full step may move every species' ln n for the
// minimisation to have converged: Newton's error after it is of the order of
// its square, rounding's. The answer is the species' amounts, so ln n, the
// total as a variable, needs no test of its own.
const rand_tol = 1e-10

// Problem is a minimisation: the constraints' rows over the species, their
// right-hand sides, and each species' standard potential μ°/RT, or the
// stand-in an equilibrium over chosen reactions uses.
struct Problem {
	c    [][]f64
	b    []f64
	g    []f64
	ln_p f64 // ln(P/p°)
	// majors, if any, is the feed over the species, and says to write the rows by the
	// species there's most of at each step (in_majors), for a feed the rows as they
	// are lose to rounding.
	majors []f64
}

// Point is where a minimisation is: each species' ln n, ln n itself, the
// constraints' potentials, and how many steps it has taken.
struct Point {
mut:
	ln_n     []f64
	ln_total f64
	pi       []f64
	steps    int
}

// minimise takes RAND steps from pt at fixed ln φ until a full step moves
// no species' ln n by more than rand_tol, or refuses after max_steps. A step
// that small is never damped, the control factor being 1 for it.
fn (pr Problem) minimise(ln_phi []f64, mut pt Point) ! {
	s := pr.g.len
	m := pr.c.len
	w := m + 1
	mut n := []f64{len: s}
	mut mu := []f64{len: s}
	mut a := []f64{len: w * w}
	mut rhs := []f64{len: w}
	mut dln := []f64{len: s}
	mut c, mut b := pr.c.clone(), pr.b.clone()
	mut back := [][]f64{}
	mut scale := []f64{len: w, init: 1.0}
	for pt.steps < max_steps {
		pt.steps++
		total := math.exp(pt.ln_total)
		mut sum := 0.0
		for j in 0 .. s {
			n[j] = math.exp(pt.ln_n[j])
			mu[j] = pr.g[j] + pr.ln_p + pt.ln_n[j] - pt.ln_total + ln_phi[j]
			sum += n[j]
		}
		mut nmu := 0.0
		for j in 0 .. s {
			nmu += n[j] * mu[j]
		}
		if pr.majors.len > 0 {
			c, back = in_majors(pr.c, n)
			b = c.map(dot(it, pr.majors))
		}
		for k in 0 .. m {
			mut bk := 0.0
			mut cmu := 0.0
			for j in 0 .. s {
				bk += c[k][j] * n[j]
				cmu += c[k][j] * n[j] * mu[j]
			}
			for i in 0 .. m {
				mut x := 0.0
				for j in 0 .. s {
					x += c[k][j] * c[i][j] * n[j]
				}
				a[k * w + i] = x
			}
			a[k * w + m] = bk
			a[m * w + k] = bk
			rhs[k] = b[k] - bk + cmu
		}
		a[m * w + m] = sum - total
		rhs[m] = total - sum + nmu
		if pr.majors.len > 0 {
			// Each row over its own size: a trace's is as good as any other's.
			for k in 0 .. m {
				scale[k] = 1.0 / math.sqrt(a[k * w + k])
			}
			for k in 0 .. w {
				for i in 0 .. w {
					a[k * w + i] *= scale[k] * scale[i]
				}
				rhs[k] *= scale[k]
			}
		}
		lu := numeric.lu_factor(a, w) or {
			return fail(.not_converged, 'the constraints are singular where the species are: ${err.msg()}')
		}
		mut x := lu.solve(rhs) or { return fail(.not_converged, err.msg()) }
		if pr.majors.len > 0 {
			for k in 0 .. m {
				x[k] *= scale[k]
			}
		}
		dln_total := x[m]
		for j in 0 .. s {
			mut cpi := 0.0
			for i in 0 .. m {
				cpi += c[i][j] * x[i]
			}
			dln[j] = -mu[j] + cpi + dln_total
		}
		pt.pi = []f64{len: m}
		for k in 0 .. m {
			if back.len == 0 {
				pt.pi[k] = x[k]
				continue
			}
			for i in 0 .. m {
				pt.pi[k] += back[i][k] * x[i]
			}
		}
		// CEA's control factor: no major species' ln n moves by more than 2,
		// nor ln n by more than 0.4, and no trace species (below 1e-8 of the
		// total) rises past 1e-4 of it in one step.
		mut big := 5 * math.abs(dln_total)
		mut lambda2 := 1.0
		for j in 0 .. s {
			share := pt.ln_n[j] - pt.ln_total
			if share > trace_share {
				big = math.max(big, math.abs(dln[j]))
			} else if dln[j] >= 0 && dln[j] - dln_total != 0 {
				lambda2 = math.min(lambda2, math.abs((-share - 9.2103404) / (dln[j] - dln_total)))
			}
		}
		lambda := math.min(1.0, math.min(if big > 0 { 2 / big } else { 1.0 }, lambda2))
		for j in 0 .. s {
			pt.ln_n[j] += lambda * dln[j]
		}
		pt.ln_total += lambda * dln_total
		if dln.all(math.abs(it) <= rand_tol) {
			return
		}
	}
	return fail(.not_converged, 'the minimisation took ${max_steps} steps without converging')
}

// trace_share is ln 1e-8: a species below that share of the total is a
// trace one, for the control factor.
const trace_share = -18.420681

// numeric_lu factors a small matrix, or the identity where it's singular,
// for a stand-in that a later check would then refuse.
fn numeric_lu(a []f64, n int) numeric.LU {
	return numeric.lu_factor(a, n) or {
		mut id := []f64{len: n * n}
		for i in 0 .. n {
			id[i * n + i] = 1
		}
		numeric.lu_factor(id, n) or { panic(err) }
	}
}

fn dot(a []f64, b []f64) f64 {
	mut out := 0.0
	for k, x in a {
		out += x * b[k]
	}
	return out
}

// in_majors is rows c rewritten so that each has one of the species there's most of,
// n, which no other row has: the largest amounts whose columns are independent. The
// second value is what of the old rows makes each new one. The elements of a feed
// that hardly changes, water alone, are nearly one row twice, and what little sets
// them apart, its hydrogen and oxygen, is lost to rounding. Here it has a row of its
// own.
fn in_majors(c [][]f64, n []f64) ([][]f64, [][]f64) {
	m := c.len
	mut rows := [][]f64{len: m, init: c[index].clone()}
	mut made := [][]f64{len: m, init: []f64{len: m}}
	for k in 0 .. m {
		made[k][k] = 1.0
	}
	mut looked := []bool{len: n.len}
	mut done := 0
	for _ in 0 .. n.len {
		mut j := -1
		for i, x in n {
			if !looked[i] && (j < 0 || x > n[j]) {
				j = i
			}
		}
		looked[j] = true
		mut best := -1
		for k in done .. m {
			if best < 0 && math.abs(rows[k][j]) > 1e-9 {
				best = k
			}
		}
		if best < 0 {
			continue
		}
		rows[done], rows[best] = rows[best], rows[done]
		made[done], made[best] = made[best], made[done]
		by := rows[done][j]
		rows[done] = rows[done].map(it / by)
		made[done] = made[done].map(it / by)
		for k in 0 .. m {
			f := rows[k][j]
			if k == done || f == 0.0 {
				continue
			}
			for i in 0 .. n.len {
				rows[k][i] -= f * rows[done][i]
			}
			for i in 0 .. m {
				made[k][i] -= f * made[done][i]
			}
			rows[k][j] = 0.0
		}
		done++
		if done == m {
			break
		}
	}
	return rows, made
}
