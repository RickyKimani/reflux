// `reflux kinetics check` and `reflux kinetics explain` (M9, D12):
//
//     reflux kinetics check FILE [T P NAME=y ...] [--json FILE]
//     reflux kinetics explain FILE [T P NAME=y ...] [--json FILE]
module main

import equilibrium
import flowsheet
import json2
import kinetics
import math
import os
import quantity

const kinetics_usage = "usage:
  reflux kinetics check FILE [T P NAME=y ...] [--json FILE]
      Read a file's reactions (docs/flowsheet-format.md), which refuses an
      equation that does not balance or a rate in the wrong units, and print
      what every other check finds. Given a state, a fitted K is judged at its
      T, each typed constant says how far it moves the rates there, and each
      reversible rate is held to zero at the equilibrium the reactions reach
      from it, in the ideal gas, and to running towards it at the state.
      --json writes the findings as JSON (docs/report-format.md).
  reflux kinetics explain FILE [T P NAME=y ...] [--json FILE]
      Print each rate as reflux read it, and given a state its factor table
      there. --json writes them as JSON (docs/report-format.md).

A state is a temperature and a pressure with their units, then each
species' mole fraction by name, formula or CAS number, summing to 1:
  reflux kinetics explain plant.toml '900 K' '15 bar' CH4=0.2 H2O=0.45 H2=0.2 CO=0.1 CO2=0.05

The exit status is 0 when the file was read, 1 when it was not or the state
is wrong, and 2 when the command is wrong."

// kinetics_command runs a kinetics subcommand, and returns its exit status.
fn kinetics_command(args []string, mut c Console) int {
	sub := args[0] or { '' }
	if sub in ['help', '--help', '-h'] {
		c.say(kinetics_usage)
		return 0
	}
	if sub !in ['check', 'explain'] {
		what := if sub == '' {
			'it needs check or explain'
		} else {
			'no kinetics command ${sub}${did_you_mean(sub, ['check', 'explain'])}'
		}
		c.complain('reflux kinetics: ${what}\n\n${kinetics_usage}')
		return 2
	}
	mut rest := []string{}
	mut json_path := ''
	for i := 1; i < args.len; i++ {
		a := args[i]
		if a == '--json' || a.starts_with('--json=') {
			json_path = if a == '--json' { args[i + 1] or { '' } } else { a.all_after('=') }
			if json_path == '' || json_path.starts_with('-') {
				c.complain('reflux kinetics ${sub}: --json needs a file\n\n${kinetics_usage}')
				return 2
			}
			if a == '--json' {
				i++
			}
			continue
		}
		rest << a
	}
	if rest.len == 0 || rest[0].starts_with('-') {
		c.complain('reflux kinetics ${sub}: it needs a file\n\n${kinetics_usage}')
		return 2
	}
	file := rest[0]
	if rest.len in [2, 3] {
		c.complain('reflux kinetics ${sub}: a state is T, P and the mole fractions\n\n${kinetics_usage}')
		return 2
	}
	loaded := flowsheet.load_kinetics(file) or {
		c.complain(kinetics_failure(file, err))
		return 1
	}
	k := loaded.kinetics
	mut state := ?kinetics.State(none)
	if rest.len > 1 {
		state = read_state(k, rest[1..]) or {
			c.complain('reflux kinetics ${sub}: ${err.msg()}')
			return 1
		}
	}
	if sub == 'check' {
		mut findings := k.check(state)
		if s := state {
			findings << equilibrium.check(&k, none, s)
		}
		rated := '${k.rates.len} rate${if k.rates.len == 1 { '' } else { 's' }}'
		c.say('${file}: ${k.reactions.len} reaction${if k.reactions.len == 1 { '' } else { 's' }}, ${rated}, ${findings.len} finding${if findings.len == 1 {
			''
		} else {
			's'
		}}')
		for f in findings {
			c.say(f.str())
		}
		if json_path != '' {
			os.write_file(json_path, kinetics_json(file, k, findings)) or {
				c.complain('reflux kinetics check: ${err.msg()}')
				return 1
			}
		}
		return 0
	}
	explained := if s := state {
		k.explain(s) or {
			c.complain('reflux kinetics explain: ${err.msg()}')
			return 1
		}
	} else {
		k.read()
	}
	c.say(explained.map(it.str()).join('\n\n'))
	if json_path != '' {
		os.write_file(json_path, rates_json(file, k, state, explained)) or {
			c.complain('reflux kinetics explain: ${err.msg()}')
			return 1
		}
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
