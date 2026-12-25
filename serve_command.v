module main

import envelope
import equilibrium
import flowsheet
import kinetics
import os
import service

// serve_command is `reflux serve [--lsp]` (M14's D3, D4): the service on
// stdin and stdout until the client says exit or goes away.
fn serve_command(args []string, mut c Console) int {
	mut framing := service.Framing.lines
	for arg in args {
		match arg {
			'--lsp' {
				framing = .lsp
			}
			else {
				c.complain('reflux serve: no option ${arg}${did_you_mean(arg, ['--lsp'])}\n\n${usage}')
				return 2
			}
		}
	}
	return service.serve(
		framing:  framing
		diagnose: true
		makers:   unit_makers()
		tools:    ServeTools{}
	)
}

// ServeTools are the service's runs whose code is the command line's
// (M14 step 5): each answers the command's own JSON report.
struct ServeTools {}

fn (t ServeTools) envelope(loaded flowsheet.Loaded, file string, stream string, stop envelope.Stops) !string {
	_, json := stream_envelope(loaded, EnvelopeOptions{
		file:   file
		stream: stream
		stop:   stop
	})!
	return json
}

fn (t ServeTools) binary(loaded flowsheet.Loaded, file string, a string, b string, at string, stop envelope.Stops) !string {
	_, json := binary_diagram(loaded, EnvelopeOptions{
		file:   file
		binary: [a, b]
		at:     at
		stop:   stop
	})!
	return json
}

fn (t ServeTools) water(a string, b string, if97 bool) !string {
	return steam(read_spec(a)!, read_spec(b)!, if97)!.json()
}

// kinetics is `reflux kinetics check` as JSON: the file's reactions and
// rates counted, and each finding, at a state if one is given.
fn (t ServeTools) kinetics(text string, file string, state []string) !string {
	loaded := flowsheet.load_kinetics_text(text, dir: os.dir(file)) or {
		return error(kinetics_failure(file, err))
	}
	k := loaded.kinetics
	mut findings := []kinetics.Finding{}
	if state.len > 0 {
		s := read_state(k, state)!
		findings = k.check(s)
		findings << equilibrium.check(&k, none, s)
	} else {
		findings = k.check(none)
	}
	return kinetics_json(file, k, findings)
}

// rates is `reflux kinetics explain` as JSON: each rate as read, and at a
// state its factors.
fn (t ServeTools) rates(text string, file string, state []string) !string {
	loaded := flowsheet.load_kinetics_text(text, dir: os.dir(file)) or {
		return error(kinetics_failure(file, err))
	}
	k := loaded.kinetics
	if state.len == 0 {
		return rates_json(file, k, none, k.read())
	}
	s := read_state(k, state)!
	return rates_json(file, k, s, k.explain(s)!)
}
