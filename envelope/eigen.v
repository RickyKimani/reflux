module envelope

import math

// smallest_eigen is the smallest eigenvalue of the symmetric n×n matrix a
// (row-major) and its unit eigenvector, by Jacobi's rotations (Golub and
// Van Loan, §8.5): for the few components of a mixture, exact to rounding
// and with no failure to converge. The vector's largest component is
// positive, so that it is the same vector from one call to the next.
fn smallest_eigen(a []f64, n int) (f64, []f64) {
	mut m := a.clone()
	mut v := []f64{len: n * n}
	for i in 0 .. n {
		v[i * n + i] = 1.0
	}
	for _ in 0 .. 100 {
		mut off := 0.0
		for p in 0 .. n {
			for q in p + 1 .. n {
				off += m[p * n + q] * m[p * n + q]
			}
		}
		mut diag := 0.0
		for p in 0 .. n {
			diag += m[p * n + p] * m[p * n + p]
		}
		if off <= 1e-34 * diag || off == 0.0 {
			break
		}
		for p in 0 .. n {
			for q in p + 1 .. n {
				apq := m[p * n + q]
				if apq == 0.0 {
					continue
				}
				theta := (m[q * n + q] - m[p * n + p]) / (2.0 * apq)
				t := (if theta >= 0.0 { 1.0 } else { -1.0 }) / (math.abs(theta) +
					math.sqrt(theta * theta + 1.0))
				c := 1.0 / math.sqrt(t * t + 1.0)
				s := t * c
				for k in 0 .. n {
					mkp := m[k * n + p]
					mkq := m[k * n + q]
					m[k * n + p] = c * mkp - s * mkq
					m[k * n + q] = s * mkp + c * mkq
				}
				for k in 0 .. n {
					mpk := m[p * n + k]
					mqk := m[q * n + k]
					m[p * n + k] = c * mpk - s * mqk
					m[q * n + k] = s * mpk + c * mqk
				}
				for k in 0 .. n {
					vkp := v[k * n + p]
					vkq := v[k * n + q]
					v[k * n + p] = c * vkp - s * vkq
					v[k * n + q] = s * vkp + c * vkq
				}
			}
		}
	}
	mut j := 0
	for i in 1 .. n {
		if m[i * n + i] < m[j * n + j] {
			j = i
		}
	}
	mut u := []f64{len: n, init: v[index * n + j]}
	mut big := 0
	for i in 1 .. n {
		if math.abs(u[i]) > math.abs(u[big]) {
			big = i
		}
	}
	if u[big] < 0.0 {
		for i in 0 .. n {
			u[i] = -u[i]
		}
	}
	return m[j * n + j], u
}
