module expr

import json2
import os

// The editor's tokens (M14 step 3, D11) come from the parser itself: in
// after a value is a reading's keyword and its unit is read on a scale,
// [in] after a number is inches, a member's key a component, a dotted
// name's scope a stream or unit.

fn coloured(text string, defs []string) []string {
	r := text.runes()
	return tokens(text, defs, ['T', 'P']).map('${it.kind}:${r[it.start..it.end].string()}')
}

fn test_in_is_a_keyword_after_a_value_and_a_unit_after_a_number() {
	assert coloured('0.85 - 0.0018*(T in degC)', []) == ['number:0.85', 'operator:-', 'number:0.0018',
		'operator:*', 'operator:(', 'variable:T', 'keyword:in', 'reading:degC', 'operator:)']
	// Inches, bracketed and spaced.
	assert coloured('5 [in] + 2 in', []) == ['number:5', 'operator:[', 'unit:in', 'operator:]',
		'operator:+', 'number:2', 'unit:in']
	// A reading's unit bracketed, and a group's unit.
	assert coloured('2*T in [degF] + 3 [K]', []) == ['number:2', 'operator:*', 'variable:T',
		'keyword:in', 'operator:[', 'reading:degF', 'operator:]', 'operator:+', 'number:3', 'operator:[',
		'unit:K', 'operator:]']
	assert coloured('(85 - 0.18*(T in degC)) [%]', [])#[-3..] == ['operator:[', 'unit:%', 'operator:]']
}

fn test_members_scopes_constants_definitions_and_functions() {
	assert coloured("k1*p[CH4]*p['n-butane']^0.5/den^2", ['den']) == ['variable:k1', 'operator:*',
		'family:p', 'operator:[', 'member:CH4', 'operator:]', 'operator:*', 'family:p', 'operator:[',
		"member:'n-butane'", 'operator:]', 'operator:^', 'number:0.5', 'operator:/', 'definition:den',
		'operator:^', 'number:2']
	assert coloured("product.T - 'let down'.P/R", []) == ['scope:product', 'variable:T', 'operator:-',
		"scope:'let down'", 'variable:P', 'operator:/', 'constant:R']
	assert coloured('exp(-240.1 kJ/mol / (R*T))', []) == ['function:exp', 'operator:(', 'operator:-',
		'number:240.1', 'unit:kJ/mol', 'operator:/', 'operator:(', 'constant:R', 'operator:*',
		'variable:T', 'operator:)', 'operator:)']
}

fn test_a_failed_parse_keeps_the_tokens_before_its_error() {
	// While a user types, the text so far is still coloured.
	assert coloured('k*(T in degC', []) == ['variable:k', 'operator:*', 'operator:(', 'variable:T',
		'keyword:in', 'reading:degC']
	assert coloured('3 + * 4', []) == ['number:3', 'operator:+']
	assert coloured('', []) == []
}

// Every expression of M9's fixture is coloured whole: its tokens are in
// order, don't overlap, and cover every rune but blanks, so the colours
// are the parser's reading of all of it.
fn test_every_fixture_expression_is_coloured_whole() {
	path := os.join_path(@VMODROOT, 'testdata', 'm9_expressions.json')
	j := (json2.decode[json2.Any](os.read_file(path)!)!).as_map()
	mut texts := []string{}
	for key in ['cases', 'readings'] {
		for c in (j[key] or { json2.Any([]json2.Any{}) }).as_array() {
			texts << (c.as_map()['text'] or { json2.Any('') }).str()
		}
	}
	assert texts.len > 250
	mut whole := 0
	for text in texts {
		r := text.runes()
		toks := tokens(text, [], ['T', 'P'])
		mut covered := []bool{len: r.len}
		for k, t in toks {
			assert 0 <= t.start && t.start < t.end && t.end <= r.len, '${text}: ${t}'
			if k > 0 {
				assert toks[k - 1].end <= t.start, '${text}: ${toks[k - 1]} ${t}'
			}
			for i in t.start .. t.end {
				covered[i] = true
			}
		}
		mut gaps := []string{}
		for i, c in r {
			if !covered[i] && c !in [` `, `\t`, `\n`, `\r`] {
				gaps << c.str()
			}
		}
		assert gaps.len == 0, '${text}: ${gaps} not coloured'
		whole++
	}
	assert whole == texts.len
}

// A bracketed unit's token is the unit, without the blanks around it.
fn test_a_bracketed_units_blanks_are_not_its_token() {
	assert coloured('300 [ degC ]', []) == ['number:300', 'operator:[', 'unit:degC', 'operator:]']
}

// No token is empty, whatever the text so far.
fn test_no_token_is_empty() {
	for text in ['300 [ ]', '300 []', 'p[]', 'p[ ]', "''.T", 'T in []', 'T in [ ]', 'f(', '2 [',
		"'", 'k*(T in '] {
		for t in tokens(text, [], ['T']) {
			assert t.end > t.start, '${text}: ${t}'
		}
	}
}

// A name the file gives is no unit: 2 bar with a stream called bar is
// refused as a number beside a name, so bar isn't coloured as a unit.
fn test_a_files_name_is_not_a_unit() {
	assert coloured('2 bar', []) == ['number:2', 'unit:bar']
	r := '2 bar'.runes()
	got := tokens('2 bar', [], ['bar']).map('${it.kind}:${r[it.start..it.end].string()}')
	assert 'unit:bar' !in got, '${got}'
}
