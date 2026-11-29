module numeric

import math

// A small deterministic generator (xorshift64*), as lu_test.v's, so the
// matrices are the same on every machine.
struct BtRng {
mut:
	state u64
}

fn (mut r BtRng) next() f64 {
	r.state ^= r.state >> 12
	r.state ^= r.state << 25
	r.state ^= r.state >> 27
	return f64((r.state * u64(2685821657736338717)) >> 11) / 9007199254740992.0 * 2.0 - 1.0
}

fn bt_matvec(a []f64, x []f64, n int) []f64 {
	mut y := []f64{len: n}
	for i in 0 .. n {
		for j in 0 .. n {
			y[i] += a[i * n + j] * x[j]
		}
	}
	return y
}

fn bt_norm(x []f64) f64 {
	mut m := 0.0
	for v in x {
		m = math.max(m, math.abs(v))
	}
	return m
}

// bt_backward is ‖A·x − b‖ over ‖A‖·‖x‖, in the infinity norm: what a
// backward-stable solve keeps to a small multiple of ε.
fn bt_backward(a []f64, x []f64, b []f64, n int) f64 {
	ax := bt_matvec(a, x, n)
	mut r := []f64{len: n}
	mut anorm := 0.0
	for i in 0 .. n {
		r[i] = ax[i] - b[i]
		mut s := 0.0
		for j in 0 .. n {
			s += math.abs(a[i * n + j])
		}
		anorm = math.max(anorm, s)
	}
	return bt_norm(r) / (anorm * bt_norm(x))
}

// random_bt fills a block-tridiagonal matrix with entries in [−1, 1] and
// adds boost to each diagonal entry.
fn random_bt(sizes []int, boost f64, mut rng BtRng) BlockTridiagonal {
	mut m := new_block_tridiagonal(sizes) or { panic(err) }
	for j in 0 .. sizes.len {
		for k in 0 .. m.lower[j].len {
			m.lower[j][k] = rng.next()
		}
		for k in 0 .. m.diag[j].len {
			m.diag[j][k] = rng.next()
		}
		for k in 0 .. m.upper[j].len {
			m.upper[j][k] = rng.next()
		}
		for r in 0 .. sizes[j] {
			m.diag[j][r * sizes[j] + r] += boost
		}
	}
	return m
}

// Seader, Henley and Roper, 3rd ed., Example 10.7: three 3×3 blocks, the
// answer every ΔX = 1, and B₁⁻¹C₁ as the book prints it (its first step).
fn test_seader_example_10_7() {
	rows := [
		[1.0, 2, 1, 2, 2, 1, 0, 0, 0],
		[2.0, 1, 1, 2, 1, 0, 0, 0, 0],
		[1.0, 2, 2, 1, 2, 0, 0, 0, 0],
		[0.0, 1, 3, 1, 2, 1, 1, 2, 1],
		[0.0, 0, 1, 2, 2, 0, 1, 2, 0],
		[0.0, 0, 2, 2, 1, 1, 1, 1, 0],
		[0.0, 0, 0, 0, 1, 2, 2, 1, 1],
		[0.0, 0, 0, 0, 0, 2, 1, 1, 1],
		[0.0, 0, 0, 0, 0, 1, 2, 1, 2],
	]
	f := [9.0, 7, 8, 12, 8, 8, 7, 5, 6]
	mut m := new_block_tridiagonal([3, 3, 3])!
	for j in 0 .. 3 {
		for r in 0 .. 3 {
			for c in 0 .. 3 {
				m.diag[j][r * 3 + c] = rows[3 * j + r][3 * j + c]
				if j > 0 {
					m.lower[j][r * 3 + c] = rows[3 * j + r][3 * (j - 1) + c]
				}
				if j < 2 {
					m.upper[j][r * 3 + c] = rows[3 * j + r][3 * (j + 1) + c]
				}
			}
		}
	}
	// The blocks are the matrix as printed.
	assert m.dense() == []f64{len: 81, init: rows[index / 9][index % 9]}
	mut lu := new_block_lu([3, 3, 3])!
	lu.factor(m)!
	x := lu.solve(f)!
	for v in x {
		// Small integers throughout: the rounding of a few operations.
		assert math.abs(v - 1.0) <= 1e-14
	}
	w := lu.block_w(0)
	want := [1.0, 0, 0, 1, 1, 1, -1, 0, -1]
	for k in 0 .. 9 {
		assert math.abs(w[k] - want[k]) <= 1e-15
	}
}

// Against the dense LU, on random systems of mixed block sizes: the same
// solution to the conditioning's bound, and each backward stable.
fn test_against_dense_lu() {
	mut rng := BtRng{
		state: 20261128
	}
	mut worst_backward := 0.0
	mut worst_gap := 0.0
	for trial in 0 .. 200 {
		nb := 1 + trial % 9
		sizes := []int{len: nb, init: 1 + int((rng.next() + 1.0) * 4.0)}
		m := random_bt(sizes, 4.0, mut rng)
		n := m.n
		b := []f64{len: n, init: rng.next()}
		mut f := new_block_lu(sizes)!
		f.factor(m)!
		x := f.solve(b)!
		a := m.dense()
		dense := lu_factor(a, n)!.solve(b)!
		worst_backward = math.max(worst_backward, bt_backward(a, x, b, n))
		mut gap := 0.0
		for i in 0 .. n {
			gap = math.max(gap, math.abs(x[i] - dense[i]))
		}
		worst_gap = math.max(worst_gap, gap / bt_norm(dense))
	}
	// Measured 3.0e-16 (1.35ε) and 8.8e-16; the bounds leave room for a
	// compiler's other rounding, and stay far below an error's size.
	assert worst_backward <= 2e-15
	assert worst_gap <= 1e-13
}

// column_shaped is a column's Jacobian's pattern, nc components and ns
// stages, a total condenser's block one larger: within a block, every
// equation in every variable; between blocks, each M row only in its
// neighbour's flow of that component, and the H row in the neighbour's
// flows and T, as Naphtali–Sandholm's are.
fn column_shaped(nc int, ns int, mut rng BtRng) BlockTridiagonal {
	m0 := 2 * nc + 1
	sizes := []int{len: ns, init: if index == 0 { m0 + 1 } else { m0 }}
	mut m := new_block_tridiagonal(sizes) or { panic(err) }
	for j in 0 .. ns {
		s := sizes[j]
		for k in 0 .. s * s {
			m.diag[j][k] = rng.next()
		}
		for r in 0 .. s {
			m.diag[j][r * s + r] += 3.0
		}
		if j > 0 {
			sp := sizes[j - 1]
			for i in 0 .. nc {
				// M row i in the liquid from above, lᵢⱼ₋₁ (its variable nc + i).
				m.lower[j][i * sp + nc + i] = -1.0
			}
			for q in nc .. sp {
				m.lower[j][2 * nc * sp + q] = rng.next()
			}
		}
		if j < ns - 1 {
			sn := sizes[j + 1]
			for i in 0 .. nc {
				m.upper[j][i * sn + i] = -1.0 // the vapour from below
			}
			for q in 0 .. nc {
				m.upper[j][2 * nc * sn + q] = rng.next()
			}
			m.upper[j][2 * nc * sn + 2 * nc] = rng.next()
		}
	}
	return m
}

fn test_column_shaped_systems() {
	mut rng := BtRng{
		state: 7
	}
	for case in [[2, 15], [4, 20], [6, 40], [10, 80]] {
		m := column_shaped(case[0], case[1], mut rng)
		n := m.n
		b := []f64{len: n, init: rng.next()}
		mut f := new_block_lu(m.sizes)!
		f.factor(m)!
		x := f.solve(b)!
		a := m.dense()
		dense := lu_factor(a, n)!.solve(b)!
		assert bt_backward(a, x, b, n) <= 1e-15, '${case}'
		for i in 0 .. n {
			assert math.abs(x[i] - dense[i]) <= 1e-12 * bt_norm(dense), '${case}'
		}
		// Diagonally weighted: the reduction grows nothing much.
		assert f.growth <= 4.0, '${case}: growth ${f.growth}'
	}
}

// A singular block is named, whether singular as given or only once the
// blocks above have reduced it.
fn test_singular_block_named() {
	mut rng := BtRng{
		state: 99
	}
	mut m := random_bt([3, 3, 3, 3], 4.0, mut rng)
	// Block 2's first two rows equal, and nothing to its sides in them.
	for c in 0 .. 3 {
		m.diag[2][3 + c] = m.diag[2][c]
		m.lower[2][c] = 0.0
		m.lower[2][3 + c] = 0.0
		m.upper[2][c] = 0.0
		m.upper[2][3 + c] = 0.0
	}
	mut f := new_block_lu(m.sizes)!
	f.factor(m) or {
		assert err is BlockSingularError
		e := err as BlockSingularError
		assert e.block == 2
		assert err.msg().contains('block 2')
		// Block 1, reduced only by block 0, is fine.
		reduced_singular(mut rng)
		return
	}
	assert false, 'a singular block was factorised'
}

// A block singular in exact arithmetic but not in rounding, its pivot a
// few ε rather than 0, is refused by the tolerance, not by luck.
fn test_rounded_singular_block() {
	r2 := math.sqrt(2.0)
	mut m := new_block_tridiagonal([2])!
	m.diag[0][0] = 1.0
	m.diag[0][1] = r2
	m.diag[0][2] = r2
	m.diag[0][3] = 2.0
	mut f := new_block_lu([2])!
	f.factor(m) or {
		e := err as BlockSingularError
		assert e.block == 0
		assert e.pivot != 0.0, 'the pivot came out exactly 0: the test proves nothing'
		return
	}
	assert false, 'a block singular to rounding was factorised'
}

// reduced_singular: B₁ is regular, but B₁ − A₁·B₀⁻¹·C₀ is zero.
fn reduced_singular(mut rng BtRng) {
	mut m := new_block_tridiagonal([2, 2]) or { panic(err) }
	b0 := [2.0, 1, 1, 3]
	c0 := [1.0, 0.5, -1, 2]
	a1 := [0.5, 1, 2, -1]
	for k in 0 .. 4 {
		m.diag[0][k] = b0[k]
		m.upper[0][k] = c0[k]
		m.lower[1][k] = a1[k]
	}
	// B₁ = A₁·B₀⁻¹·C₀, made in exact binary fractions: B₀⁻¹ = [3 −1; −1 2]/5.
	w := [(3.0 * c0[0] - c0[2]) / 5.0, (3.0 * c0[1] - c0[3]) / 5.0, (-c0[0] + 2.0 * c0[2]) / 5.0,
		(-c0[1] + 2.0 * c0[3]) / 5.0]
	for r in 0 .. 2 {
		for c in 0 .. 2 {
			m.diag[1][r * 2 + c] = a1[r * 2] * w[c] + a1[r * 2 + 1] * w[2 + c]
		}
	}
	// B₁ itself is regular.
	det := m.diag[1][0] * m.diag[1][3] - m.diag[1][1] * m.diag[1][2]
	assert math.abs(det) > 0.1
	mut f := new_block_lu([2, 2]) or { panic(err) }
	f.factor(m) or {
		assert err is BlockSingularError
		assert (err as BlockSingularError).block == 1
		_ = rng.next()
		return
	}
	assert false, 'a block singular once reduced was factorised'
}

// Near a singular block: a block 1e-9 from singular still solves to its
// conditioning, backward stable, as the dense LU does.
fn test_near_singular_block() {
	mut rng := BtRng{
		state: 4242
	}
	mut m := random_bt([3, 3, 3], 4.0, mut rng)
	for c in 0 .. 3 {
		m.diag[1][3 + c] = m.diag[1][c]
		m.lower[1][3 + c] = m.lower[1][c]
		m.upper[1][3 + c] = m.upper[1][c]
	}
	m.diag[1][3 + 2] += 1e-9
	n := m.n
	b := []f64{len: n, init: rng.next()}
	mut f := new_block_lu(m.sizes)!
	f.factor(m)!
	x := f.solve(b)!
	a := m.dense()
	dense := lu_factor(a, n)!.solve(b)!
	// The solution is huge (1/δ); the backward error stays at rounding's.
	assert bt_norm(x) > 1e6
	assert bt_backward(a, x, b, n) <= 1e-14
	for i in 0 .. n {
		// Both carry the conditioning's error, κ·ε ≈ 1e9·2e-16.
		assert math.abs(x[i] - dense[i]) <= 1e-5 * bt_norm(dense)
	}
}

// Growth: 1 or so on a diagonally weighted system, large where the
// reduction cancels.
fn test_growth_reported() {
	mut rng := BtRng{
		state: 5
	}
	m := random_bt([4, 4, 4], 8.0, mut rng)
	mut f := new_block_lu(m.sizes)!
	f.factor(m)!
	assert f.growth >= 1.0 && f.growth <= 2.0
	// B₁ − A₁·W₀ with W₀ large: a tiny B₀ against ordinary C₀ and A₁.
	mut g := new_block_tridiagonal([1, 1])!
	g.diag[0][0] = 1e-6
	g.upper[0][0] = 1.0
	g.lower[1][0] = 1.0
	g.diag[1][0] = 1.0
	mut h := new_block_lu([1, 1])!
	h.factor(g)!
	// D₁ = 1 − 1/1e-6: grown a million times.
	assert h.growth >= 1e5
}

// A solve after the first allocates nothing, as Cubic.work()'s doesn't.
fn test_no_allocation_after_first() {
	mut rng := BtRng{
		state: 11
	}
	m := column_shaped(5, 30, mut rng)
	b := []f64{len: m.n, init: rng.next()}
	mut x := []f64{len: m.n}
	mut f := new_block_lu(m.sizes)!
	f.factor(m)!
	f.solve_into(b, mut x)!
	before := u64(gc_heap_usage().total_bytes)
	for _ in 0 .. 200 {
		f.factor(m)!
		f.solve_into(b, mut x)!
	}
	// A string or two of the collector's own, not a byte a call.
	assert u64(gc_heap_usage().total_bytes) - before < 1000
}

fn test_refusals() {
	if _ := new_block_tridiagonal([]int{}) {
		assert false
	}
	if _ := new_block_tridiagonal([3, 0, 2]) {
		assert false
	}
	m := new_block_tridiagonal([2, 2])!
	mut f := new_block_lu([2, 3])!
	f.factor(m) or {
		assert err.msg().contains('blocks')
		return
	}
	assert false
}
