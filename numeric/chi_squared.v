module numeric

import math

// chi_squared_cdf is P(X ≤ x) for the χ² distribution with ν degrees of
// freedom, the sum of ν squares of standard normal errors: the regularized
// lower incomplete gamma function P(ν/2, x/2). By its series where x/2 is below
// ν/2 + 1, and otherwise from 1 − P's continued fraction (Numerical Recipes, §6.2,
// by Lentz's method).
pub fn chi_squared_cdf(x f64, nu f64) f64 {
	if x <= 0.0 {
		return 0.0
	}
	a, z := 0.5 * nu, 0.5 * x
	front := math.exp(a * math.log(z) - z - math.log_gamma(a))
	if z < a + 1.0 {
		mut term := 1.0 / a
		mut total := term
		for k in 1 .. 100000 {
			term *= z / (a + f64(k))
			total += term
			if term < 1e-17 * total {
				break
			}
		}
		return front * total
	}
	tiny := 1e-300
	mut b := z + 1.0 - a
	mut c := 1.0 / tiny
	mut d := 1.0 / b
	mut h := d
	for k in 1 .. 100000 {
		an := -f64(k) * (f64(k) - a)
		b += 2.0
		d = an * d + b
		if math.abs(d) < tiny {
			d = tiny
		}
		c = b + an / c
		if math.abs(c) < tiny {
			c = tiny
		}
		d = 1.0 / d
		del := d * c
		h *= del
		if math.abs(del - 1.0) < 1e-16 {
			break
		}
	}
	return 1.0 - front * h
}

// chi_squared_quantile is the x with P(X ≤ x) = p, for p in (0, 1) and ν > 0:
// what the sum of squares of a reconciliation's errors stays under by chance in p
// of all plants (M13's D13). With ν = 1 it's the square of a standard normal's own
// two-sided limit, 1.96² for p = 0.95. Bisection on the CDF, to the doubles'
// resolution of x.
pub fn chi_squared_quantile(p f64, nu f64) !f64 {
	if !(p > 0.0 && p < 1.0) || !(nu > 0.0) || !math.is_finite(nu) {
		return error('chi_squared_quantile: p must be in (0, 1) and ν positive, not ${p} and ${nu}')
	}
	mut lo := 0.0
	mut hi := 1.0
	for chi_squared_cdf(hi, nu) < p {
		hi *= 2.0
	}
	for _ in 0 .. 1100 {
		mid := 0.5 * (lo + hi)
		if mid == lo || mid == hi {
			break
		}
		if chi_squared_cdf(mid, nu) < p {
			lo = mid
		} else {
			hi = mid
		}
	}
	return 0.5 * (lo + hi)
}
