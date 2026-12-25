module main

import json2
import math
import envelope
import flowsheet
import quantity

// `reflux envelope` (M12 step 13, D16): a stream's phase envelope and
// critical points on a file's [model], or a binary diagram of two of its
// compounds.
//
//     reflux envelope FILE [--stream NAME] [--json OUT]
//     reflux envelope FILE --binary A B --at "300 K" [--json OUT]

const envelope_usage = 'usage:
  reflux envelope FILE [--stream NAME] [--json OUT]
      The phase envelope of a stream on the file\'s [model]: its dew and
      bubble lines through the critical point, the cricondenbar and
      cricondentherm, and its critical points. The stream is a feed, or any
      stream of the solved flowsheet by NAME; a file with one feed needs no
      NAME. --json writes it all.
  reflux envelope FILE --binary A B --at "300 K" [--json OUT]
      The binary diagram of two of the file\'s compounds on its [model]: P–x–y
      at a temperature, T–x–y at a pressure ("1 atm"), with its azeotropes.'

struct EnvelopeOptions {
mut:
	file   string
	stream string
	json   string
	binary []string
	at     string
	// stop ends the trace, refused as cancelled: reflux serve's (M14's D14)
	stop envelope.Stops = envelope.Unstopped{}
}

fn envelope_options(args []string) !EnvelopeOptions {
	mut o := EnvelopeOptions{}
	mut i := 0
	for i < args.len {
		arg := args[i]
		i++
		match arg {
			'--stream', '--json', '--at' {
				value := args[i] or { return error('${arg} needs a value') }
				i++
				match arg {
					'--stream' { o.stream = value }
					'--json' { o.json = value }
					else { o.at = value }
				}
			}
			'--binary' {
				if i + 1 >= args.len {
					return error('--binary needs two compounds')
				}
				o.binary = [args[i], args[i + 1]]
				i += 2
			}
			else {
				if arg.starts_with('-') {
					return error('no option ${arg}${did_you_mean(arg, ['--stream', '--json', '--binary',
						'--at'])}')
				}
				if o.file != '' {
					return error('one file at a time, not ${o.file} and ${arg}')
				}
				o.file = arg
			}
		}
	}
	if o.file == '' {
		return error('no file')
	}
	if o.binary.len > 0 {
		if o.at == '' {
			return error('--binary needs --at, a temperature ("300 K") or a pressure ("1 atm")')
		}
		if o.stream != '' {
			return error("--stream is an envelope's, and --binary draws two compounds' diagram")
		}
	} else if o.at != '' {
		return error("--at is --binary's")
	}
	return o
}

fn envelope_command(args []string, mut c Console) int {
	if args.len > 0 && args[0] in ['help', '--help', '-h'] {
		c.say(envelope_usage)
		return 0
	}
	o := envelope_options(args) or {
		c.complain('reflux envelope: ${err.msg()}\n\n${envelope_usage}')
		return 2
	}
	loaded := flowsheet.load(o.file, makers: unit_makers()) or {
		e := flowsheet.load_failure(err).error or { flowsheet.ErrorReport{} }
		c.complain('reflux: ${located(o.file, e)}')
		return 1
	}
	text, json := if o.binary.len > 0 {
		binary_diagram(loaded, o) or {
			c.complain('reflux envelope: ${err.msg()}')
			return if err is UsageError { 2 } else { 1 }
		}
	} else {
		stream_envelope(loaded, o) or {
			c.complain('reflux envelope: ${err.msg()}')
			return if err is UsageError { 2 } else { 1 }
		}
	}
	c.say(text)
	if o.json != '' && !write(o.json, json, mut c) {
		return 1
	}
	return 0
}

// UsageError is a command's mistake, exit status 2, not the model's.
struct UsageError {
	Error
	reason string
}

fn (e UsageError) msg() string {
	return e.reason
}

fn usage_error(reason string) IError {
	return UsageError{
		reason: reason
	}
}

// The JSON `reflux envelope` writes (format 1, docs/report-format.md).
struct EnvelopeJson {
	format         int = 1
	reflux         string
	file           string
	stream         string
	model          string
	components     []string
	z              []f64
	points         []EnvelopePointJson
	criticals      []TpJson // where the line's K pass through 1
	cricondenbar   ?TpJson @[json_null]
	cricondentherm ?TpJson @[json_null]
	ended          string
	complete       bool
	// the composition's critical points, Heidemann and Khalil's, each with
	// whether it's stable; none for a model without F(T, V)
	critical_points []CriticalJson
	critical_note   string
}

struct EnvelopePointJson {
	t          f64
	p          f64
	liquid     []f64
	vapour     []f64
	metastable bool
}

struct TpJson {
	t f64
	p f64
}

struct CriticalJson {
	t      f64
	p      f64
	v      f64
	stable bool
}

// stream_envelope is a stream's envelope as text and JSON.
fn stream_envelope(loaded flowsheet.Loaded, o EnvelopeOptions) !(string, string) {
	z, name := envelope_stream(loaded, o.stream)!
	fl := loaded.fluid
	m := fl.model
	mut keep := []int{}
	for i, x in z {
		if x > 0.0 {
			keep << i
		}
	}
	if keep.len < 2 {
		return usage_error("${name} has one compound: its envelope is that compound's saturation line")
	}
	// The envelope needs every mole fraction positive, so a compound the
	// stream lacks is left out of the model (envelope.subset_of).
	env := envelope.envelope(envelope.subset_of(m, keep)!, keep.map(z[it]), stop: o.stop)!
	mut crits := []CriticalJson{}
	mut note := ''
	if keep.len < z.len {
		absent := loaded.names.filter(z[loaded.names.index(it)] <= 0.0)
		note = "${name} has none of ${absent.join(', ')}: its critical points are its envelope's, where K pass through 1"
	} else if helm := fl.helmholtz() {
		for cp in envelope.critical_points(helm, z) or {
			note = err.msg()
			[]envelope.Critical{}
		} {
			crits << CriticalJson{cp.t, cp.p, cp.v, cp.stable}
		}
	} else {
		note = "${loaded.model.equation} has no F(T, V): its critical point is its envelope's, where K pass through 1"
	}
	j := EnvelopeJson{
		reflux:          flowsheet.version()
		file:            o.file
		stream:          name
		model:           loaded.model.equation
		components:      loaded.names
		z:               z
		points:          env.points.map(EnvelopePointJson{it.t, it.p, whole(it.liquid, keep, z.len), whole(it.vapour, keep, z.len), it.metastable})
		criticals:       env.criticals.map(TpJson{it.t, it.p})
		cricondenbar:    if p := env.cricondenbar { TpJson{p.t, p.p} } else { none }
		cricondentherm:  if p := env.cricondentherm { TpJson{p.t, p.p} } else { none }
		ended:           env.ended
		complete:        env.complete
		critical_points: crits
		critical_note:   note
	}
	mut lines := [
		'Envelope of ${name} on ${loaded.model.equation}: dew points, through the critical point, then bubble points',
		'',
	]
	mut rows := [['T (K)', 'P (bar)', '']]
	mut crossed := 0
	for i, p in env.points {
		for crossed < env.criticals.len && i > 0
			&& crossing_between(env.points[i - 1], p, env.criticals[crossed]) {
			cr := env.criticals[crossed]
			rows << [shown(cr.t), shown(cr.p / 1e5), 'critical point']
			crossed++
		}
		rows << [shown(p.t), shown(p.p / 1e5), if p.metastable { 'metastable' } else { '' }]
	}
	lines << right_aligned(rows)
	lines << ''
	if p := env.cricondenbar {
		lines << 'cricondenbar: ${shown(p.p / 1e5)} bar at ${shown(p.t)} K'
	}
	if p := env.cricondentherm {
		lines << 'cricondentherm: ${shown(p.t)} K at ${shown(p.p / 1e5)} bar'
	}
	for cr in env.criticals {
		lines << "the line's critical point: ${shown(cr.t)} K, ${shown(cr.p / 1e5)} bar"
	}
	for cp in crits {
		lines << 'critical point (Heidemann and Khalil): ${shown(cp.t)} K, ${shown(cp.p / 1e5)} bar${if cp.stable {
			''
		} else {
			', inside the two-phase region (unstable)'
		}}'
	}
	if note != '' {
		lines << note
	}
	lines << 'ended: ${env.ended}'
	return lines.join('\n'), json2.encode(j, prettify: true, indent_string: '  ') + '\n'
}

// crossing_between is whether a crossing lies between two of the line's
// points: between them in both T and P, as the line is near its critical
// point. (Each point's K is the incipient phase's over the feed's side, so
// its sign doesn't change there.)
fn crossing_between(a envelope.EnvelopePoint, b envelope.EnvelopePoint, c envelope.Crossing) bool {
	return (c.t - a.t) * (c.t - b.t) <= 0.0 && (c.p - a.p) * (c.p - b.p) <= 0.0
}

// whole is a subset's mole fractions as the file's, its absent compounds 0.
fn whole(x []f64, keep []int, nc int) []f64 {
	mut out := []f64{len: nc}
	for k, i in keep {
		out[i] = x[k]
	}
	return out
}

// envelope_stream is the composition of the stream asked for: a feed's
// from the file, any other's from the solved flowsheet.
fn envelope_stream(loaded flowsheet.Loaded, name string) !([]f64, string) {
	feeds := loaded.sheet.feeds
	if name == '' {
		if feeds.len != 1 {
			return usage_error('the file has ${feeds.len} feeds: --stream names one (${feeds.map(it.name).join(', ')}) or any stream')
		}
		return composition(feeds[0].stream.flows), feeds[0].name
	}
	for f in feeds {
		if f.name == name {
			return composition(f.stream.flows), name
		}
	}
	sol := loaded.solve() or { return error("the flowsheet doesn't solve, so ${name} has no composition: ${err.msg()}") }
	s := sol.streams[name] or {
		return usage_error('no stream ${name}${did_you_mean(name, sol.streams.keys())}')
	}
	return composition(s.flows), name
}

fn composition(flows []f64) []f64 {
	mut total := 0.0
	for f in flows {
		total += f
	}
	return flows.map(if total > 0.0 { it / total } else { 0.0 })
}

// The JSON of a binary diagram (format 1).
struct BinaryJson {
	format     int = 1
	reflux     string
	file       string
	model      string
	components []string
	kind       string // "pxy" or "txy"
	at         f64    // its T (K) or P (Pa)
	branches   []BranchJson
	azeotropes []AzeotropeJson
	notes      []string
}

struct BranchJson {
	from   string
	points []BinaryPointJson
	end    string
	ended  string
}

struct BinaryPointJson {
	x f64 // the first component's, liquid
	y f64 // vapour
	t f64
	p f64
}

struct AzeotropeJson {
	x               f64
	t               f64
	p               f64
	minimum_boiling bool
}

fn binary_diagram(loaded flowsheet.Loaded, o EnvelopeOptions) !(string, string) {
	mut idx := []int{}
	for name in o.binary {
		i := loaded.names.index(name)
		if i < 0 {
			return usage_error('${name} is not one of the components${did_you_mean(name, loaded.names)}')
		}
		idx << i
	}
	if idx[0] == idx[1] {
		return usage_error('a binary is two compounds, not ${o.binary[0]} twice')
	}
	kind, at := if t := quantity.parse(o.at, .temperature) {
		envelope.Diagram.pxy, t
	} else if p := quantity.parse(o.at, .pressure) {
		envelope.Diagram.txy, p
	} else {
		return usage_error('--at is a temperature or a pressure, not "${o.at}"')
	}
	m := envelope.binary_of(loaded.fluid.model, idx[0], idx[1])!
	d := if kind == .pxy {
		envelope.pxy(m, at, stop: o.stop)!
	} else {
		envelope.txy(m, at, stop: o.stop)!
	}
	a, b := o.binary[0], o.binary[1]
	j := BinaryJson{
		reflux:     flowsheet.version()
		file:       o.file
		model:      loaded.model.equation
		components: o.binary
		kind:       kind.str()
		at:         at
		branches:   d.branches.map(BranchJson{
			from:   o.binary[it.from]
			points: it.points.map(BinaryPointJson{it.x[0], it.y[0], it.t, it.p})
			end:    it.end.str()
			ended:  it.ended
		})
		azeotropes: d.azeotropes.map(AzeotropeJson{it.x, it.t, it.p, it.minimum_boiling})
		notes:      d.notes
	}
	what := if kind == .pxy {
		'P–x–y at ${shown(at)} K'
	} else {
		'T–x–y at ${shown(at / 1e5)} bar'
	}
	mut lines := ['${a}–${b} on ${loaded.model.equation}: ${what}', '']
	for br in d.branches {
		lines << 'From pure ${o.binary[br.from]}:'
		mut rows := [['x ${a}', 'y ${a}', if kind == .pxy { 'P (bar)' } else { 'T (K)' }]]
		for p in br.points {
			rows << [shown(p.x[0]), shown(p.y[0]), if kind == .pxy {
				shown(p.p / 1e5)
			} else {
				shown(p.t)
			}]
		}
		lines << right_aligned(rows)
		lines << 'ended: ${br.ended}'
		lines << ''
	}
	for az in d.azeotropes {
		lines << '${if az.minimum_boiling { 'minimum' } else { 'maximum' }}-boiling azeotrope: x ${a} ${shown(az.x)} at ${shown(az.t)} K, ${shown(az.p / 1e5)} bar'
	}
	for n in d.notes {
		lines << n
	}
	return lines.join('\n').trim_right('\n'), json2.encode(j, prettify: true, indent_string: '  ') + '\n'
}

// right_aligned lays rows out right-aligned, a column's width its widest cell.
fn right_aligned(rows [][]string) string {
	mut widths := []int{len: rows[0].len}
	for r in rows {
		for i, c in r {
			widths[i] = math.max(widths[i], c.runes().len)
		}
	}
	mut out := []string{}
	for r in rows {
		mut cells := []string{}
		for i, c in r {
			cells << ' '.repeat(widths[i] - c.runes().len) + c
		}
		out << cells.join('   ').trim_right(' ')
	}
	return out.join('\n')
}
