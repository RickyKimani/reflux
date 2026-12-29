module study

import expr
import flowsheet
import math

// Derivatives of a solved flowsheet asked for from outside a study (M13 step 16): any
// expressions by any inputs, exact where a study's are, in one table.

// SlopesReport is that table: by output, its derivative by each input, so a Jacobian
// row by row.
pub struct SlopesReport {
pub:
	inputs      []InputReport
	outputs     []OutputReport
	derivatives [][]DerivativeReport
}

// slopes_at are the derivatives of expressions by inputs at a solution of a file, as a
// study's are at a point. It fails for an expression or an input the file refuses.
pub fn slopes_at(l flowsheet.Loaded, sol flowsheet.Solution, outputs []string, keys []string, workers int) !SlopesReport {
	mut exprs := []expr.Expr{}
	for text in outputs {
		exprs << l.expression(text) or { return error('output ${text}: ${err.msg()}') }
	}
	varied := l.specs.map(it.input.key)
	mut steps := []Step{}
	for key in keys {
		input := l.input(key)!
		k := varied.index(input.key)
		if k >= 0 {
			return error('spec ${l.specs[k].name} varies ${key}, to meet its target, so nothing has a derivative by it')
		}
		steps << Step{
			input: input
			h:     sensitivity_step * math.abs(input.value)
		}
	}
	names := exprs.map(it.plain())
	by := derivatives_by(l, sol, exprs, names, steps, workers).by
	mut rows := [][]DerivativeReport{}
	for i in 0 .. exprs.len {
		rows << by.map(derivative_report(it[i]))
	}
	return SlopesReport{
		inputs:      steps.map(InputReport{it.input.key, unit_text(it.input.dim)})
		outputs:     exprs.map(OutputReport{it.plain(), it.plain(), unit_text(it.dim)})
		derivatives: rows
	}
}
