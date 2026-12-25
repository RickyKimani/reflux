module numeric

import math

// BlockTridiagonal is a square matrix of blocks, nonzero only on the block
// diagonal and its two neighbours (M7's D6): a column's Jacobian, whose
// stage j's equations touch only stages j − 1, j and j + 1. Block j has
// sizes[j] rows and columns; the sizes may differ, as a total condenser's
// block has one more variable than a tray's.
//
// lower[j] is block row j's block in block column j − 1 (empty for j = 0),
// diag[j] its diagonal block and upper[j] its block in column j + 1 (empty
// for the last), each row-major.
pub struct BlockTridiagonal {
pub:
	sizes   []int
	offsets []int // offsets[j] is block j's first row and column
	n       int   // the whole matrix's order
pub mut:
	lower [][]f64
	diag  [][]f64
	upper [][]f64
}

// new_block_tridiagonal is the zero matrix of the given block sizes.
pub fn new_block_tridiagonal(sizes []int) !BlockTridiagonal {
	if sizes.len == 0 {
		return error('new_block_tridiagonal: no blocks')
	}
	mut offsets := []int{len: sizes.len}
	mut n := 0
	for j, s in sizes {
		if s <= 0 {
			return error('new_block_tridiagonal: block ${j} has size ${s}')
		}
		offsets[j] = n
		n += s
	}
	nb := sizes.len
	return BlockTridiagonal{
		sizes:   sizes.clone()
		offsets: offsets
		n:       n
		lower:   [][]f64{len: nb, init: if index == 0 {
			[]f64{}
		} else {
			[]f64{len: sizes[index] * sizes[index - 1]}
		}}
		diag:    [][]f64{len: nb, init: []f64{len: sizes[index] * sizes[index]}}
		upper:   [][]f64{len: nb, init: if index == nb - 1 {
			[]f64{}
		} else {
			[]f64{len: sizes[index] * sizes[index + 1]}
		}}
	}
}

// zero sets every entry to 0, keeping the storage.
pub fn (mut m BlockTridiagonal) zero() {
	for j in 0 .. m.sizes.len {
		for k in 0 .. m.lower[j].len {
			m.lower[j][k] = 0.0
		}
		for k in 0 .. m.diag[j].len {
			m.diag[j][k] = 0.0
		}
		for k in 0 .. m.upper[j].len {
			m.upper[j][k] = 0.0
		}
	}
}

// dense is the whole matrix, row-major, for tests and small systems.
pub fn (m BlockTridiagonal) dense() []f64 {
	n := m.n
	mut a := []f64{len: n * n}
	for j, s in m.sizes {
		o := m.offsets[j]
		for r in 0 .. s {
			for c in 0 .. s {
				a[(o + r) * n + o + c] = m.diag[j][r * s + c]
			}
			if j > 0 {
				sp := m.sizes[j - 1]
				op := m.offsets[j - 1]
				for c in 0 .. sp {
					a[(o + r) * n + op + c] = m.lower[j][r * sp + c]
				}
			}
			if j < m.sizes.len - 1 {
				sn := m.sizes[j + 1]
				on := m.offsets[j + 1]
				for c in 0 .. sn {
					a[(o + r) * n + on + c] = m.upper[j][r * sn + c]
				}
			}
		}
	}
	return a
}

// BlockSingularError says which diagonal block, as reduced by the blocks
// above it, has no pivot: for a column, which stage's equations don't
// determine its variables.
pub struct BlockSingularError {
	Error
pub:
	block  int // 0-based
	column int // within the block
	pivot  f64
	scale  f64 // the reduced block's largest |entry|
}

// msg says where.
pub fn (e BlockSingularError) msg() string {
	return 'block ${e.block} is singular to working precision: pivot ${e.pivot} in its column ${e.column}, against entries up to ${e.scale}'
}

// BlockLU is the block LU factorisation of a BlockTridiagonal by the matrix
// form of Thomas's algorithm (Seader, Henley and Roper, §10.4):
//
//     D₀ = B₀,  Dⱼ = Bⱼ − Aⱼ·Wⱼ₋₁,  Wⱼ = Dⱼ⁻¹·Cⱼ,
//
// each Dⱼ factorised by LU with partial pivoting within the block. There's
// no pivoting between blocks, so it's stable where each Dⱼ is well
// conditioned, as a column's are; growth reports how far the reduction grew
// the entries. Its storage is made once, by new_block_lu, and reused by
// every factor and solve after, which allocate nothing.
pub struct BlockLU {
pub:
	sizes   []int
	offsets []int
	n       int
mut:
	d     [][]f64 // each Dⱼ's LU, L's unit diagonal implied
	perm  [][]int // each Dⱼ's row permutation
	w     [][]f64 // each Wⱼ = Dⱼ⁻¹·Cⱼ, sizes[j]×sizes[j+1]
	lower [][]f64 // the Aⱼ, copied, for the solve
	y     []f64   // the solve's workspace, n long
	t     []f64   // one block's, twice the largest block long
pub mut:
	// growth is max|Dⱼ's U| over max|entry of the matrix|: 1 or a little
	// more for a well-behaved column, and large where cancellation in the
	// reduction lost digits.
	growth f64
}

// new_block_lu makes the storage for factorising matrices of these sizes.
pub fn new_block_lu(sizes []int) !BlockLU {
	m := new_block_tridiagonal(sizes)!
	nb := sizes.len
	mut largest := 0
	for s in sizes {
		largest = math.max(largest, s)
	}
	return BlockLU{
		sizes:   m.sizes
		offsets: m.offsets
		n:       m.n
		d:       [][]f64{len: nb, init: []f64{len: sizes[index] * sizes[index]}}
		perm:    [][]int{len: nb, init: []int{len: sizes[index]}}
		w:       m.upper.clone()
		lower:   m.lower.clone()
		y:       []f64{len: m.n}
		t:       []f64{len: 2 * largest}
	}
}

// factor factorises m into f's storage. It fails with a BlockSingularError
// naming the first block whose reduced Dⱼ has a pivot no larger than
// sizes[j]·ε·max|Dⱼ|.
pub fn (mut f BlockLU) factor(m BlockTridiagonal) ! {
	if m.sizes != f.sizes {
		return error('BlockLU.factor: the matrix has blocks ${m.sizes}, the factorisation ${f.sizes}')
	}
	nb := f.sizes.len
	mut scale := 0.0
	for j in 0 .. nb {
		for v in m.lower[j] {
			scale = math.max(scale, math.abs(v))
		}
		for v in m.diag[j] {
			scale = math.max(scale, math.abs(v))
		}
		for v in m.upper[j] {
			scale = math.max(scale, math.abs(v))
		}
	}
	mut umax := 0.0
	for j in 0 .. nb {
		s := f.sizes[j]
		// Dⱼ = Bⱼ − Aⱼ·Wⱼ₋₁.
		for k in 0 .. s * s {
			f.d[j][k] = m.diag[j][k]
		}
		if j > 0 {
			sp := f.sizes[j - 1]
			for k in 0 .. f.lower[j].len {
				f.lower[j][k] = m.lower[j][k]
			}
			for r in 0 .. s {
				for q in 0 .. sp {
					a := m.lower[j][r * sp + q]
					if a != 0.0 {
						for c in 0 .. s {
							f.d[j][r * s + c] -= a * f.w[j - 1][q * s + c]
						}
					}
				}
			}
		}
		umax = math.max(umax, factor_block(mut f.d[j], mut f.perm[j], s, j)!)
		// Wⱼ = Dⱼ⁻¹·Cⱼ, a column of Cⱼ at a time.
		if j < nb - 1 {
			sn := f.sizes[j + 1]
			for c in 0 .. sn {
				for r in 0 .. s {
					f.t[r] = m.upper[j][r * sn + c]
				}
				solve_block(f.d[j], f.perm[j], s, mut f.t)
				for r in 0 .. s {
					f.w[j][r * sn + c] = f.t[r]
				}
			}
		}
	}
	f.growth = if scale > 0.0 { umax / scale } else { 0.0 }
}

// factor_block is LU with partial pivoting of the s×s block a, in place,
// returning its U's largest |entry|. The rows' order goes into perm.
fn factor_block(mut a []f64, mut perm []int, s int, block int) !f64 {
	mut scale := 0.0
	for v in a {
		scale = math.max(scale, math.abs(v))
	}
	tol := f64(s) * f64_epsilon * scale
	for i in 0 .. s {
		perm[i] = i
	}
	mut umax := 0.0
	for k in 0 .. s {
		mut p := k
		for i in k + 1 .. s {
			if math.abs(a[i * s + k]) > math.abs(a[p * s + k]) {
				p = i
			}
		}
		pivot := a[p * s + k]
		if !(math.abs(pivot) > tol) {
			return BlockSingularError{
				block:  block
				column: k
				pivot:  pivot
				scale:  scale
			}
		}
		if p != k {
			for c in 0 .. s {
				a[k * s + c], a[p * s + c] = a[p * s + c], a[k * s + c]
			}
			perm[k], perm[p] = perm[p], perm[k]
		}
		for c in k .. s {
			umax = math.max(umax, math.abs(a[k * s + c]))
		}
		for i in k + 1 .. s {
			l := a[i * s + k] / pivot
			a[i * s + k] = l
			if l != 0.0 {
				for c in k + 1 .. s {
					a[i * s + c] -= l * a[k * s + c]
				}
			}
		}
	}
	return umax
}

// solve_block overwrites x's first s entries with the solution of D·z = x,
// D's LU in a and its row order in perm. x must have room for 2s entries:
// the second s hold the permuted right-hand side.
fn solve_block(a []f64, perm []int, s int, mut x []f64) {
	for i in 0 .. s {
		x[s + i] = x[perm[i]]
	}
	for i in 0 .. s {
		mut v := x[s + i]
		for c in 0 .. i {
			v -= a[i * s + c] * x[c]
		}
		x[i] = v
	}
	for i := s - 1; i >= 0; i-- {
		mut v := x[i]
		for c in i + 1 .. s {
			v -= a[i * s + c] * x[c]
		}
		x[i] = v / a[i * s + i]
	}
}

// solve_into writes the solution of M·x = b into x, allocating nothing.
// b and x have length n and aren't the same slice.
pub fn (mut f BlockLU) solve_into(b []f64, mut x []f64) ! {
	n := f.n
	if b.len != n || x.len != n {
		return error('BlockLU.solve_into: expected vectors of length ${n}, got b ${b.len} and x ${x.len}')
	}
	nb := f.sizes.len
	// Forward: yⱼ = Dⱼ⁻¹(bⱼ − Aⱼ·yⱼ₋₁).
	for j in 0 .. nb {
		s := f.sizes[j]
		o := f.offsets[j]
		for r in 0 .. s {
			mut v := b[o + r]
			if j > 0 {
				sp := f.sizes[j - 1]
				op := f.offsets[j - 1]
				for q in 0 .. sp {
					v -= f.lower[j][r * sp + q] * f.y[op + q]
				}
			}
			f.t[r] = v
		}
		solve_block(f.d[j], f.perm[j], s, mut f.t)
		for r in 0 .. s {
			f.y[o + r] = f.t[r]
		}
	}
	// Backward: xⱼ = yⱼ − Wⱼ·xⱼ₊₁.
	for j := nb - 1; j >= 0; j-- {
		s := f.sizes[j]
		o := f.offsets[j]
		for r in 0 .. s {
			mut v := f.y[o + r]
			if j < nb - 1 {
				sn := f.sizes[j + 1]
				on := f.offsets[j + 1]
				for c in 0 .. sn {
					v -= f.w[j][r * sn + c] * x[on + c]
				}
			}
			x[o + r] = v
		}
	}
}

// solve returns x with M·x = b.
pub fn (mut f BlockLU) solve(b []f64) ![]f64 {
	mut x := []f64{len: f.n}
	f.solve_into(b, mut x)!
	return x
}

// block_w is Wⱼ = Dⱼ⁻¹·Cⱼ, as factor left it: for tests against a book's
// worked example.
pub fn (f BlockLU) block_w(j int) []f64 {
	return f.w[j].clone()
}
