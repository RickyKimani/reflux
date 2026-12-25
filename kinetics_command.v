// `reflux kinetics check` and `reflux kinetics explain` (M9, D12):
//
//     reflux kinetics check FILE [T P NAME=y ...] [--json FILE]
//     reflux kinetics explain FILE [T P NAME=y ...] [--json FILE]
module main

import cmdline
import equilibrium
import flowsheet
import json2
import kinetics
import math
import quantity

// kinetics_command runs `reflux kinetics check` or `explain`, and returns its
// exit status.
fn kinetics_command(inv cmdline.Invocation, mut c Console) !int {
	o := options(inv)!
	given := inv.arguments[1..]
	if given.len in [1, 2] {
		return inv.refuse('a state is T, P and the mole fractions')
	}
	loaded := flowsheet.load_kinetics(o.file) or {
		c.fail('reflux', kinetics_failure(o.file, err))
		return 1
	}
	k := loaded.kinetics
	mut state := ?kinetics.State(none)
	if given.len > 0 {
		state = read_state(k, given) or {
			c.fail(inv.name, err.msg())
			return 1
		}
	}
	if inv.command.last() == 'check' {
		mut findings := k.check(state)
		if s := state {
			findings << equilibrium.check(&k, none, s)
		}
		rated := '${k.rates.len} rate${if k.rates.len == 1 { '' } else { 's' }}'
		c.say('${o.file}: ${k.reactions.len} reaction${if k.reactions.len == 1 { '' } else { 's' }}, ${rated}, ${findings.len} finding${if findings.len == 1 {
			''
		} else {
			's'
		}}')
		for f in findings {
			c.say(f.str())
		}
		if o.json != '' && !write(o.json, kinetics_json(o.file, k, findings), mut c) {
			return 1
		}
		return 0
	}
	explained := if s := state {
		k.explain(s) or {
			c.fail(inv.name, err.msg())
			return 1
		}
	} else {
		k.read()
	}
	c.say(explained.map(it.str()).join('\n\n'))
	if o.json != '' && !write(o.json, rates_json(o.file, k, state, explained), mut c) {
		return 1
	}
	return 0
}

// rates_json is `reflux kinetics explain`'s rates as JSON, the rates
// report (docs/report-format.md): each rate as read, its parts and the
// definitions it uses, and at a state their values in SI, null without one
// (a value with no state is NaN, which json2 writes as null).
// The service's reflux/rates answers it (M14 step 8).
fn rates_json(file string, k kinetics.Kinetics, state ?kinetics.State, explained []kinetics.Explanation) string {
	return json2.encode(RatesJson{
		reflux: flowsheet.version()
		file:   file
		state:  if s := state {
			StateJson{
				t: s.t
				p: s.p
				y: k.species.map(SpeciesY{
					species: it.name
					y:       s.y[index_of_species(k, it.name)]
				})
			}
		} else {
			none
		}
		rates:  explained.map(RateJson{
			reaction: it.reaction
			name:     it.name
			equation: it.equation
			law:      it.law
			plain:    it.plain
			unicode:  it.unicode
			latex:    it.latex
			unit:     it.unit
			rate:     it.rate
			parts:    it.parts.map(RowJson{
				label: it.label
				text:  it.text
				plain: it.plain
				value: it.value
				unit:  it.unit
			})
			uses:     it.uses.map(RowJson{
				label: it.label
				text:  it.text
				plain: it.plain
				value: it.value
				unit:  it.unit
			})
		})
	}, prettify: true, indent_string: '  ') + '\n'
}

fn index_of_species(k kinetics.Kinetics, name string) int {
	for i, s in k.species {
		if s.name == name {
			return i
		}
	}
	return 0
}

// RatesJson is the rates report, format 1.
struct RatesJson {
	format int = 1
	reflux string
	file   string
	state  ?StateJson @[json_null]
	rates  []RateJson
}

// StateJson is the state the rates were valued at: T in K, P in Pa, and
// each species' mole fraction, in the file's order.
struct StateJson {
	t f64 @[json: 'T']
	p f64 @[json: 'P']
	y []SpeciesY
}

struct SpeciesY {
	species string
	y       f64
}

// RateJson is a rate: its reaction, by index and name, the law, the rate as
// plain text (which reads back), Unicode and LaTeX, its SI unit and value.
struct RateJson {
	reaction int
	name     string
	equation string
	law      string
	plain    string
	unicode  string
	latex    string
	unit     string
	rate     ?f64 @[json_null]
	parts    []RowJson
	uses     []RowJson
}

// RowJson is a part of a rate or a definition it uses, as written in
// Unicode, and its value in its SI unit.
struct RowJson {
	label string
	text  string
	plain string
	value ?f64 @[json_null]
	unit  string
}

// kinetics_json is `reflux kinetics check`'s findings as JSON: the file's
// reactions and rates counted, and each finding (docs/report-format.md).
// The service's reflux/kinetics answers it too (M14 step 5).
fn kinetics_json(file string, k kinetics.Kinetics, findings []kinetics.Finding) string {
	return json2.encode(KineticsJson{
		reflux:    flowsheet.version()
		file:      file
		reactions: k.reactions.len
		rates:     k.rates.len
		findings:  findings.map(FindingJson{
			severity: it.severity.str()
			reaction: it.reaction
			site:     it.site
			message:  it.message
		})
	}, prettify: true, indent_string: '  ') + '\n'
}

// KineticsJson is the check's report, format 1.
struct KineticsJson {
	format    int = 1
	reflux    string
	file      string
	reactions int
	rates     int
	findings  []FindingJson
}

// FindingJson is a finding: note or warning, the reaction it's about by
// its index (−1 for the set), its site, and what it says.
struct FindingJson {
	severity string
	reaction int
	site     string
	message  string
}

// kinetics_failure is a file's failure as a compiler puts one: the file and
// line first, then the key and why.
fn kinetics_failure(file string, err IError) string {
	if err is flowsheet.FlowsheetError {
		place := if err.line > 0 { '${file}:${err.line}' } else { file }
		key := if err.key != '' && err.key != file { '${err.key}: ' } else { '' }
		hint := if err.suggestions.len > 0 {
			' (did you mean ${err.suggestions.join(', ')}?)'
		} else {
			''
		}
		return '${place}: ${key}${err.reason}${hint}'
	}
	return '${file}: ${err.msg()}'
}

// read_state reads T and P with their units and each species' mole
// fraction, NAME=y, by any name the species answers to; a species left out
// is 0, and the fractions must sum to 1 within 1e-6.
fn read_state(k kinetics.Kinetics, args []string) !kinetics.State {
	t := quantity.parse(args[0], .temperature)!
	p := quantity.parse(args[1], .pressure)!
	mut y := []f64{len: k.species.len}
	mut named := []bool{len: k.species.len}
	for a in args[2..] {
		if !a.contains('=') {
			return error('${a}: a mole fraction is NAME=y, as CH4=0.2')
		}
		name := a.all_before('=').trim_space()
		i := kinetics.find(k.species, name)!
		if named[i] {
			return error('${name}: ${k.species[i].name} is given twice')
		}
		v := a.all_after('=').trim_space()
		x := v.f64()
		if v == '' || !(x >= 0 && x <= 1) || !v.contains_only('0123456789.eE+-') {
			return error('${a}: a mole fraction is a number from 0 to 1')
		}
		y[i] = x
		named[i] = true
	}
	mut total := 0.0
	for x in y {
		total += x
	}
	if math.abs(total - 1) > 1e-6 {
		return error('the mole fractions sum to ${kinetics.sig(total)}, not 1')
	}
	return kinetics.State{
		t: t
		p: p
		y: y
	}
}
