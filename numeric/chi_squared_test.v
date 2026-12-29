module numeric

import json2
import math
import os

struct Quantile {
	p  f64
	nu f64
	x  f64
}

struct QuantileFixture {
	quantiles []Quantile
}

// χ²'s quantiles against mpmath's at 50 digits (tools/gen_m13_reconcile.py), from
// ν = 1 to 200 and p from 1e-6 to 0.95^(1/1000). An error of ε in the CDF moves
// x by ε over its density, which near p = 1 is many times ε·x: each is held to
// 1e-14 of x and to that. Measured: 0.50 of it at worst.
fn test_quantiles_against_mpmath() {
	path := os.join_path(@VMODROOT, 'testdata', 'm13_reconcile.json')
	f := json2.decode[QuantileFixture](os.read_file(path)!)!
	assert f.quantiles.len == 63
	mut worst := 0.0
	for q in f.quantiles {
		x := chi_squared_quantile(q.p, q.nu)!
		density := math.exp((0.5 * q.nu - 1.0) * math.log(q.x) - 0.5 * q.x - 0.5 * q.nu * math.ln2 - math.log_gamma(0.5 * q.nu))
		allowed := 1e-14 * q.x + 1e-15 / density
		worst = math.max(worst, math.abs(x - q.x) / allowed)
		assert math.abs(x - q.x) <= allowed, 'ν = ${q.nu}, p = ${q.p}: ${x} against ${q.x}, ${allowed} allowed'
	}
	println('chi-squared: ${worst:.2f} of what is allowed at worst')
}

// The normal limits everyone knows: 1.96 for one at 95%, and a χ² of 2 degrees of
// freedom, −2 ln(1 − p) exactly.
fn test_what_has_a_closed_form() {
	assert math.abs(math.sqrt(chi_squared_quantile(0.95, 1.0)!) - 1.959963984540054) <= 1e-14
	for p in [0.01, 0.5, 0.95, 0.999999] {
		want := -2.0 * math.log1p(-p)
		allowed := 1e-14 * want + 1e-15 / (0.5 * (1.0 - p))
		assert math.abs(chi_squared_quantile(p, 2.0)! - want) <= allowed, '${p}'
	}
	assert chi_squared_cdf(0.0, 3.0) == 0.0 && chi_squared_cdf(-1.0, 3.0) == 0.0
	assert chi_squared_cdf(1e6, 3.0) == 1.0
}

fn test_what_it_refuses() {
	for bad in [[0.0, 1.0], [1.0, 1.0], [math.nan(), 1.0], [0.5, 0.0], [0.5, math.inf(1)],
		[0.5, math.nan()]] {
		if x := chi_squared_quantile(bad[0], bad[1]) {
			assert false, '${bad} gave ${x}'
		} else {
			assert err.msg().contains('p must be in (0, 1) and ν positive'), err.msg()
		}
	}
}
