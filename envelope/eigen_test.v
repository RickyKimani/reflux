module envelope

import math

// smallest_eigen against matrices with known eigenvalues: Q diag(λ) Qᵀ
// with Q a product of rotations, and a 2×2 in closed form.
fn rotated(lambda []f64) []f64 {
	n := lambda.len
	mut q := []f64{len: n * n}
	for i in 0 .. n {
		q[i * n + i] = 1.0
	}
	// rotations in every plane by angles 0.3 + 0.17(p + 2q)
	for p in 0 .. n {
		for r in p + 1 .. n {
			th := 0.3 + 0.17 * f64(p + 2 * r)
			c, s := math.cos(th), math.sin(th)
			for k in 0 .. n {
				a, b := q[k * n + p], q[k * n + r]
				q[k * n + p] = c * a - s * b
				q[k * n + r] = s * a + c * b
			}
		}
	}
	mut m := []f64{len: n * n}
	for i in 0 .. n {
		for j in 0 .. n {
			mut sum := 0.0
			for k in 0 .. n {
				sum += q[i * n + k] * lambda[k] * q[j * n + k]
			}
			m[i * n + j] = sum
		}
	}
	return m
}

fn test_smallest_eigenvalues_known() {
	for lambda in [[3.0, -1.0, 2.0, 0.5], [1e-6, 4.0, 2.5, 7.0, 1.0], [2.0, 1.0, 1.0 + 1e-9]] {
		n := lambda.len
		m := rotated(lambda)
		l, u := smallest_eigen(m, n)
		mut want := lambda[0]
		for x in lambda {
			want = math.min(want, x)
		}
		// the eigenvalue to rounding of the matrix's size, and the vector:
		// unit, M u = λ u, its largest component positive
		assert math.abs(l - want) <= 1e-14 * 8.0, '${lambda}: ${l}'
		mut norm, mut big := 0.0, 0
		for i in 0 .. n {
			norm += u[i] * u[i]
			if math.abs(u[i]) > math.abs(u[big]) {
				big = i
			}
			mut mu := 0.0
			for j in 0 .. n {
				mu += m[i * n + j] * u[j]
			}
			assert math.abs(mu - l * u[i]) <= 1e-13, '${lambda}: row ${i}'
		}
		assert math.abs(norm - 1.0) <= 1e-14
		assert u[big] > 0.0
	}
	// 2×2: λ = (a + c)/2 − √(((a − c)/2)² + b²)
	a, b, c := 2.0, 0.7, -1.0
	l, _ := smallest_eigen([a, b, b, c], 2)
	assert math.abs(l - ((a + c) / 2.0 - math.sqrt((a - c) * (a - c) / 4.0 + b * b))) <= 1e-15
}
