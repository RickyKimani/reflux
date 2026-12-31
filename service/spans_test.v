module service

import flowsheet
import os
import rand
import toml
import toml.ast

// Criterion 4: the scanner's spans are V's parser's. Every scalar V's TOML
// parser knows, in every file of testdata/ and data/ and in seeded files
// made from them a byte off, is one of the scanner's spans with the same
// path and bytes; and each reads a file only if the other does.

struct VScalar {
	start int // V's token.Pos.pos is one byte past the value's start
	len   int
}

fn v_scalars(v ast.Value, path string, mut out map[string]VScalar) {
	match v {
		map[string]ast.Value {
			for k, x in v {
				v_scalars(x, join(path, k), mut out)
			}
		}
		[]ast.Value {
			for i, x in v {
				v_scalars(x, '${path}[${i}]', mut out)
			}
		}
		ast.Quoted, ast.Number, ast.Bool, ast.Date, ast.DateTime, ast.Time {
			out[path] = VScalar{v.pos.pos - 1, v.pos.len}
		}
		ast.Null {}
	}
}

struct Verdict {
	scalars  int
	same     int
	problems []string
	refused  string // who refused it: '', 'both', 'v', 'scanner', 'check_text'
	why      string // V's reason, when it refused
}

// compare scans a text and parses it with V, and says where they differ.
fn compare(text string) Verdict {
	spans := scan(text) or { []Span{} }
	scanned := if _ := scan(text) { true } else { false }
	// What check_text refuses never reaches V's parser: those texts are the
	// scanner's alone, which must only not panic.
	flowsheet.check_text(text) or {
		return Verdict{
			refused: 'check_text'
		}
	}
	doc := toml.parse_text(text) or {
		return Verdict{
			refused: if scanned { 'v' } else { 'both' }
			why:     err.msg().all_before('\n')
		}
	}
	if !scanned {
		return Verdict{
			refused: 'scanner'
		}
	}
	mut known := map[string]VScalar{}
	v_scalars(doc.ast.table, '', mut known)
	mut ours := map[string]Span{}
	for sp in spans {
		if sp.kind in [.entry, .element] && sp.value !in [.array, .inline_table] {
			ours[sp.path] = sp
		}
	}
	mut problems := []string{}
	mut same := 0
	for path, k in known {
		sp := ours[path] or {
			problems << '${path}: V has it, the scanner not'
			continue
		}
		if sp.start == k.start && sp.end - sp.start == k.len {
			same++
		} else {
			problems << '${path}: V [${k.start}, ${k.start + k.len}), the scanner [${sp.start}, ${sp.end})'
		}
	}
	for path, _ in ours {
		if path !in known {
			problems << '${path}: the scanner has it, V not'
		}
	}
	return Verdict{
		scalars:  known.len
		same:     same
		problems: problems
	}
}

fn toml_files() []string {
	mut files := []string{}
	for root in ['testdata', 'data'] {
		files << os.walk_ext(os.join_path(@VMODROOT, root), '.toml')
	}
	files.sort()
	return files
}

fn test_every_scalar_in_testdata_and_data_is_the_scanners() {
	files := toml_files()
	// Step 0 counted 717 files and 144,854 scalars; the tree only grows.
	assert files.len >= 717
	mut scalars := 0
	mut refused := []string{}
	for f in files {
		text := os.read_file(f) or { panic(err) }
		v := compare(text)
		assert v.problems.len == 0, '${f}: ${v.problems#[..5]}'
		if v.refused != '' {
			refused << '${os.base(f)}: ${v.refused}'
		}
		scalars += v.scalars
	}
	assert scalars >= 144854
	// The files neither reads are a test's own bad files; none is read by one
	// and not the other.
	assert refused.all(it.ends_with(': both') || it.ends_with(': check_text')), refused.str()
}

fn test_spans_hold_keys_comments_and_whole_lines() {
	text := '# a flowsheet\nformat = 9 # the format\n\n[unit.cooler]\ntype = "heater"\n"outlet T" = "300 K"\nlist = [1, # one\n  2]\nin = {a = 1, b.c = "x"}\nwhen = 1979-05-27 07:32:00Z\n\n[[model.pairs]]\nk = 1\n[[model.pairs]]\nk = 2\r\n'
	spans := scan(text) or { panic(err) }
	f := find(spans, 'format') or { panic('no format') }
	assert text[f.start..f.end] == '9' && f.value == .number && f.line == 1
	assert text[f.whole_start..f.whole_end] == 'format = 9 # the format\n'
	assert f.keys.len == 1 && text[f.keys[0].start..f.keys[0].end] == 'format'
	cooler := find(spans, 'unit.cooler') or { panic('no table') }
	assert cooler.kind == .table && text[cooler.start..cooler.end] == '[unit.cooler]'
	assert cooler.keys.map(it.name) == ['unit', 'cooler']
	assert text[cooler.whole_start..cooler.whole_end].starts_with('[unit.cooler]\n')
	assert text[cooler.whole_start..cooler.whole_end].ends_with('07:32:00Z\n\n'), 'to the next header'
	quoted := find(spans, 'unit.cooler.outlet T') or { panic('no quoted key') }
	assert text[quoted.keys[0].start..quoted.keys[0].end] == '"outlet T"'
	assert text[quoted.start..quoted.end] == '"300 K"' && quoted.value == .text
	list := find(spans, 'unit.cooler.list') or { panic('no list') }
	assert list.value == .array && text[list.start..list.end] == '[1, # one\n  2]'
	assert text[list.whole_start..list.whole_end] == 'list = [1, # one\n  2]\n'
	two := find(spans, 'unit.cooler.list[1]') or { panic('no element') }
	assert two.kind == .element && two.depth == 1 && two.line == 7
	inner := find(spans, 'unit.cooler.in.b.c') or { panic('no dotted key') }
	assert inner.keys.map(it.name) == ['b', 'c'] && inner.depth == 1
	when := find(spans, 'unit.cooler.when') or { panic('no date') }
	assert text[when.start..when.end] == '1979-05-27 07:32:00Z' && when.value == .datetime
	second := find(spans, 'model.pairs[1].k') or { panic('no second pair') }
	assert text[second.whole_start..second.whole_end] == 'k = 2\r\n'
	assert (find(spans, 'model.pairs[1]') or { panic('') }).whole_end == text.len
	comments := spans.filter(it.kind == .comment).map(text[it.start..it.end])
	assert comments == ['# a flowsheet', '# the format', '# one']
	// A missing key is found at its table, a missing table nowhere.
	assert (nearest(spans, 'unit.cooler.duty') or { panic('') }).path == 'unit.cooler'
	assert (nearest(spans, 'model.pairs[1].alpha') or { panic('') }).path == 'model.pairs[1]'
	assert nearest(spans, 'solver.tolerance') == none
}

fn test_the_scanner_refuses_with_its_place() {
	cases := {
		'a = "x':                                 'a string not closed'
		'a = """x':                               'multi-line string not closed'
		'a = 1 b = 2':                            'the end of the line expected'
		'[a':                                     '] expected'
		'a 1':                                    '= expected'
		'a = [1 2]':                              ', or ] expected'
		'a = {b = 1':                             ', or } expected'
		'= 1':                                    'a key expected'
		'a =':                                    'a value expected'
		'a = "x\ny"':                             'a newline inside a string'
		'"""k""" = 1':                            'multi-line string'
		'a = ' + '['.repeat(70) + ']'.repeat(70): 'nested deeper'
	}
	for text, why in cases {
		scan(text) or {
			assert err.msg().contains(why), '${text}: ${err.msg()}'
			assert err is ScanError
			continue
		}
		assert false, '${text} was read'
	}
	scan('a = 1\nb = 2\nc = = 3') or {
		assert err is ScanError
		e := err as ScanError
		assert e.line == 2 && e.offset == 16, '${e.line} ${e.offset}'
		return
	}
	assert false
}

// values_judged says V refused a file for what a value, key or comment
// holds (step 2's 20,000 fuzzed files found only these): its checker's
// escapes, numbers and comments' UTF-8; a bare word, a lone dot or a broken
// date as a value; a key or table given twice.
fn values_judged(why string) bool {
	return why.contains('checker.Checker.check_')
		|| why.contains('value expected')
		|| why.contains('is already initialized') || why.contains('is already declared')
		|| why.contains('has already been explicitly declared')
		|| why.contains('is immutable') || why.contains('expected token "colon"')
		|| why.contains('expected token "minus"') || why.contains('expected token "number"')
		|| why.contains('array unexpected token "period"')
		|| why.contains('array unexpected token "colon"')
		|| why.contains('expected token "comma" but found "period"')
}

fn pick_byte(pool string) u8 {
	return pool[rand.intn(pool.len) or { 0 }]
}

// fuzzed is a file a few bytes off a real one.
fn fuzzed(text string) string {
	mut b := text.bytes()
	for _ in 0 .. 1 + (rand.intn(3) or { 0 }) {
		if b.len == 0 {
			break
		}
		i := rand.intn(b.len) or { 0 }
		match rand.intn(4) or { 0 } {
			0 { b.delete(i) }
			1 { b[i] = pick_byte('[]{}"\'=,.#\n \\-:x1') }
			2 { b.insert(i, pick_byte('[]{}"\'=,.#\n \\')) }
			else { b = b[..i].clone() }
		}
	}
	return b.bytestr()
}

fn test_the_scanner_agrees_with_v_on_fuzzed_files() {
	seed := os.getenv_opt('REFLUX_FUZZ_SEED') or { '20261215' }.u32()
	n := os.getenv_opt('REFLUX_FUZZ_FILES') or { '3000' }.int()
	rand.seed([seed, 2])
	mut sources := []string{}
	for f in toml_files() {
		if f.contains('flowsheets') || f.contains('kinetics') {
			sources << os.read_file(f) or { panic(err) }
		}
	}
	assert sources.len > 20
	mut counts := map[string]int{}
	mut disagree := []string{}
	for _ in 0 .. n {
		text := fuzzed(sources[rand.intn(sources.len) or { 0 }])
		v := compare(text)
		counts[if v.refused == '' { 'read' } else { v.refused }]++
		// The scanner reads every file V reads, with V's spans. It reads some
		// V refuses: V judges what a value, key or comment holds, and the
		// scanner only where each begins and ends, so that a file with a bad
		// escape still has the spans its diagnostic points with.
		if v.problems.len > 0 || v.refused == 'scanner'
			|| (v.refused == 'v' && !values_judged(v.why)) {
			disagree << '${v.refused} ${v.why} ${v.problems#[..3]}: ${text#[..300]}'
		}
	}
	println('fuzzed files: ${counts}')
	assert disagree.len == 0, '${disagree.len} disagreements, the first: ${disagree#[..3]}'
	assert counts['read'] > n / 3, 'most fuzzed files still read'
}

fn test_the_scanner_reads_vs_leading_commas() {
	// V reads these, which TOML doesn't; a file that loads must have
	// its spans (step 2's fuzz found them).
	for text in ['x = [,1]', 'x = [ , ]', 'x = [1,\n,2]', 'x = [1,\n\n,2]', 'x = [1, # c\n,2]',
		'x = [1,\n,\n,2]', 'x = [1,\n,]', 'x = [\n,1]', 'x = {,a = 1}'] {
		v := compare(text)
		assert v.refused == '' && v.problems.len == 0, '${text}: ${v}'
	}
	// And refuses what V refuses of the kind.
	for text in ['x = [1,,2]', 'x = { , }', 'x = {a = 1,\n,b = 2}'] {
		assert compare(text).refused == 'both', text
	}
}

fn test_a_names_escapes_by_number_are_the_characters_vs() {
	// Until M15 no file with one loaded; now its unit has to be found.
	text := r'"\u00e9" = 1' + '\n' + r'[unit."a\U0001F600b"]' + '\n' + r'"x\u0001\u0041" = "\u00e9"' + '\n'
	v := compare(text)
	assert v.refused == '' && v.problems.len == 0 && v.same == 2, '${v}'
	spans := scan(text) or { panic(err) }
	assert (find(spans, 'unit.a😀b.x\x01A') or { panic('not found') }).kind == .entry
	// One that names no character is kept as written, for V to refuse.
	for bad in [r'\u12zz', r'\u00', r'\u00e', r'\ud800', r'\U00110000', r'\u'] {
		assert unquote('"a${bad}"') == 'a${bad}', bad
		assert compare('"a${bad}" = 1\n').refused == 'v', bad
	}
	assert unquote(r'"\u00E9\U0010ffff"') == 'é\U0010ffff'
}
