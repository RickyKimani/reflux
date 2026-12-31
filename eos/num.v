module eos

import math
import numeric

// F's gradient is written once, generic over N (M16's D3): on f64 it's the first
// derivatives, and on numeric.Jet each one's own derivative along a direction, so one sweep
// a variable gives F's second derivatives. A jet's second derivative isn't used here.

@[inline]
fn lift[N](c f64) N {
	$if N is f64 {
		return c
	} $else {
		return numeric.constant(c)
	}
}

// times is c·a.
@[inline]
fn times[N](a N, c f64) N {
	$if N is f64 {
		return a * c
	} $else {
		return numeric.Jet{a.v * c, a.d * c, a.dd * c}
	}
}

// plus is a + c.
@[inline]
fn plus[N](a N, c f64) N {
	$if N is f64 {
		return a + c
	} $else {
		return numeric.Jet{a.v + c, a.d, a.dd}
	}
}

@[inline]
fn nlog[N](a N) N {
	$if N is f64 {
		return math.log(a)
	} $else {
		return a.log()
	}
}

@[inline]
fn nexp[N](a N) N {
	$if N is f64 {
		return math.exp(a)
	} $else {
		return a.exp()
	}
}

@[inline]
fn nsqrt[N](a N) N {
	$if N is f64 {
		return math.sqrt(a)
	} $else {
		return a.sqrt()
	}
}

// param_at is a parameter and its T-derivative at t.
fn param_at[N](p &Param, t N) (N, N) {
	if p.is_constant() {
		return lift[N](p.c), lift[N](0.0)
	}
	$if N is f64 {
		j := p.at(t)
		return j.v, j.d
	} $else {
		j := p.at(t.v)
		return numeric.Jet{
			v: j.v
			d: j.d * t.d
		}, numeric.Jet{
			v: j.d
			d: j.dd * t.d
		}
	}
}

// over is 1/a.
@[inline]
fn over(a numeric.Jet) numeric.Jet {
	r := 1.0 / a.v
	r2 := r * r
	return numeric.Jet{r, -r2 * a.d, 2.0 * r2 * r * a.d * a.d - r2 * a.dd}
}

// nan_jet is a model's answer where it has none, NaN in every part, so that no derivative
// of it looks finite.
fn nan_jet() numeric.Jet {
	nan := math.nan()
	return numeric.Jet{nan, nan, nan}
}
