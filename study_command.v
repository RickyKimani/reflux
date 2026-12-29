module main

import cmdline
import dynamics
import flowsheet
import runtime
import study
import time

// workers is --workers, or the processors without it (M8's D8).
fn workers(inv cmdline.Invocation) !int {
	if 'workers' !in inv.values {
		return runtime.nr_cpus()
	}
	value := inv.value('workers')
	n := value.int()
	if n < 1 || n > 1024 || n.str() != value {
		return inv.refuse('--workers needs a whole number from 1 to 1024, not "${value}"')
	}
	return n
}

// runs is what a command runs, as its messages name it.
fn runs(command string) string {
	return match command {
		'study' { 'study' }
		'fit' { 'fit' }
		'reconcile' { 'reconciliation' }
		'dynamic' { 'run' }
		else { 'optimisation' }
	}
}

// pick is the section a command names among a file's, or the file's only
// one. A file with none is a failure, and a name it doesn't have, or one left
// out among several, a wrong command.
fn pick(inv cmdline.Invocation, names []string) !int {
	command, file, name := inv.command.last(), inv.argument(0), inv.argument(1)
	plural := match command {
		'study' { 'studies' }
		'fit' { 'fits' }
		'reconcile' { 'reconciliations' }
		'dynamic' { 'runs' }
		else { 'optimisations' }
	}
	if names.len == 0 {
		return error('${file} has no ${plural}: add a [${command}.NAME] (docs/flowsheet-format.md)')
	}
	if name == '' {
		if names.len > 1 {
			return inv.refuse('${file} has ${plural} ${names.join(', ')}: name one')
		}
		return 0
	}
	k := names.index(name)
	if k < 0 {
		return inv.refuse('${file} has no ${runs(command)} ${name}${did_you_mean(name, names)}')
	}
	return k
}

// took is a time in seconds as the commands print it.
fn took(seconds f64, workers int) string {
	t := if seconds < 1 {
		'${flowsheet.figures(1e3 * seconds)} ms'
	} else {
		'${flowsheet.figures(seconds)} s'
	}
	on := if workers == 1 { '1 worker' } else { '${workers} workers' }
	return 'In ${t}, on ${on}.'
}

// study_command runs `reflux study FILE [NAME] [--json OUT] [--csv OUT]
// [--workers N]` (M8's D17): a study of the file's, named or its only one,
// on N workers, the processors by default (D8), printed as a table, with
// its JSON and CSV if asked for. It exits 0 when the study ran, failed
// points and all, 1 when it couldn't run, and 2 for a wrong command.
fn study_command(inv cmdline.Invocation, mut c Console) !int {
	n := workers(inv)!
	o := options(inv)!
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		r := study.load_failure(o.file, err)
		e := r.error or { flowsheet.ErrorReport{} }
		c.fail('reflux', located(o.file, e))
		if o.json != '' {
			write(o.json, r.json(), mut c)
		}
		return 1
	}
	k := pick(inv, loaded.studies.map(it.name))!
	t0 := time.sys_mono_now()
	result := study.run(loaded, loaded.studies[k], workers: n)
	seconds := f64(time.sys_mono_now() - t0) / 1e9
	r := result.report(o.file, loaded.specs.map(it.name))
	c.say(r.table() + '\n' + took(seconds, n))
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return 0
}

// optimize_command runs `reflux optimize FILE [NAME] [--json OUT] [--csv
// OUT] [--workers N]` (D13, D17): an optimisation of the file's, named or
// its only one, its gradient's inputs on N workers, printed as a table,
// with its JSON and CSV if asked for. It exits 0 with an optimum, 1 when it
// couldn't run or found none, and 2 for a wrong command.
fn optimize_command(inv cmdline.Invocation, mut c Console) !int {
	n := workers(inv)!
	o := options(inv)!
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		r := study.optimize_load_failure(o.file, err)
		e := r.error or { flowsheet.ErrorReport{} }
		c.fail('reflux', located(o.file, e))
		if o.json != '' {
			write(o.json, r.json(), mut c)
		}
		return 1
	}
	k := pick(inv, loaded.optimizations.map(it.name))!
	t0 := time.sys_mono_now()
	optimum := study.optimize(loaded, loaded.optimizations[k], workers: n)
	seconds := f64(time.sys_mono_now() - t0) / 1e9
	r := optimum.report(o.file, loaded.specs.map(it.name))
	c.say(r.table() + '\n' + took(seconds, n))
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return if optimum.ok { 0 } else { 1 }
}

// reconcile_command runs `reflux reconcile FILE [NAME] [--json OUT] [--csv
// OUT]` (M13's D13): a reconciliation of the file's, named or its only one,
// printed as a table, with its JSON and CSV if asked for. It exits 0 with an answer,
// readings that disagree and all, 1 when it couldn't run or found none, and 2 for
// a wrong command.
fn reconcile_command(inv cmdline.Invocation, mut c Console) !int {
	o := options(inv)!
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		r := study.reconcile_load_failure(o.file, err)
		e := r.error or { flowsheet.ErrorReport{} }
		c.fail('reflux', located(o.file, e))
		if o.json != '' {
			write(o.json, r.json(), mut c)
		}
		return 1
	}
	k := pick(inv, loaded.reconciliations.map(it.name))!
	t0 := time.sys_mono_now()
	done := study.reconcile(loaded, loaded.reconciliations[k])
	seconds := f64(time.sys_mono_now() - t0) / 1e9
	r := done.report(o.file, loaded.specs.map(it.name))
	c.say(r.table() + '\n' + took(seconds, 1))
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return if done.ok { 0 } else { 1 }
}

// dynamic_command runs `reflux dynamic FILE [NAME] [--json OUT] [--csv OUT]` (M13's
// D22): a run of the file's through time, named or its only one, printed as a table,
// with its JSON and CSV if asked for. It exits 0 when the run reached its end, 1 when
// it couldn't start or stopped on the way, and 2 for a wrong command.
fn dynamic_command(inv cmdline.Invocation, mut c Console) !int {
	o := options(inv)!
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		r := dynamics.load_failure(o.file, err)
		e := r.error or { flowsheet.ErrorReport{} }
		c.fail('reflux', located(o.file, e))
		if o.json != '' {
			write(o.json, r.json(), mut c)
		}
		return 1
	}
	k := pick(inv, loaded.dynamics.map(it.name))!
	plan := loaded.dynamics[k]
	t0 := time.sys_mono_now()
	r := if done := dynamics.run(loaded, plan) {
		done.report(loaded, o.file)
	} else {
		dynamics.failure(plan, o.file, err)
	}
	seconds := f64(time.sys_mono_now() - t0) / 1e9
	c.say(r.table() + '\n' + took(seconds, 1))
	if o.json != '' && !write(o.json, r.json(), mut c) {
		return 1
	}
	if o.csv != '' && r.times.len > 0 && !write(o.csv, r.csv(), mut c) {
		return 1
	}
	return if r.status == 'finished' { 0 } else { 1 }
}
