module eos

import expr
import numeric
import quantity

// Param is a binary parameter that may depend on T (D9): a kᵢⱼ, a cross
// association energy or volume. It's an expression in T, as format 4's
// activity pairs are, its T-derivatives exact by Expr.jet; a number is the
// simplest expression, kept as a number so that it costs nothing.
pub struct Param {
pub:
	text string
mut:
	e    ?expr.Expr
	c    f64
	defs expr.Definitions
}

// constant is the parameter c, which doesn't move with T.
pub fn constant(c f64) Param {
	return Param{
		text: '${c}'
		c:    c
	}
}

// param reads a parameter's text with a file's definitions. It must have the
// dimension asked for (dimensionless for a kᵢⱼ, an energy over k for ε):
// what it is says what it's for, in a message.
pub fn param(text string, defs expr.Definitions, dim quantity.Dim, what string) !Param {
	ctx := expr.Context{
		variables: [expr.Variable{'T', quantity.Dimension.temperature.dim()}]
	}
	e := expr.parse(ctx, &defs, text)!
	e.must_be(dim, what)!
	return Param{
		text: text
		e:    e
		defs: defs
	}
}

// at is the parameter at t with its first two T-derivatives.
pub fn (p &Param) at(t f64) numeric.Jet {
	if e := p.e {
		return e.jet(&p.defs, [numeric.along(t)])
	}
	return numeric.constant(p.c)
}

// is_constant is whether the parameter doesn't depend on T.
pub fn (p &Param) is_constant() bool {
	return p.e == none
}
