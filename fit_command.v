module main

import cmdline
import fit
import flowsheet
import time

// fit_command runs `reflux fit FILE [NAME] [--json OUT] [--csv OUT]` (M8's
// D14, D15, D17): a fit of the file's, named or its only one, printed as a
// table, with its JSON and CSV if asked for. It exits 0 with a fit, 1 when
// it couldn't run or found none, and 2 for a wrong command.
fn fit_command(inv cmdline.Invocation, mut c Console) !int {
	o := options(inv)!
	fits := flowsheet.load_fits(o.file) or {
		r := fit.load_failure(o.file, err)
		e := r.error or { flowsheet.ErrorReport{} }
		c.fail('reflux', located(o.file, e))
		if o.json != '' {
			write(o.json, r.json(), mut c)
		}
		return 1
	}
	k := pick(inv, fits.fits.map(it.name))!
	t0 := time.sys_mono_now()
	fitted := fit.run(fits, fits.fits[k])
	seconds := f64(time.sys_mono_now() - t0) / 1e9
	r := fitted.report(o.file, fits)
	taken := if seconds < 1 {
		'${flowsheet.figures(1e3 * seconds)} ms'
	} else {
		'${flowsheet.figures(seconds)} s'
	}
	c.say(r.table() + '\nIn ${taken}.')
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return if fitted.ok { 0 } else { 1 }
}
