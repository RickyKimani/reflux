module cmdline

import os

const colored = Style{
	terminal: Terminal{
		color: true
	}
}

// sgr is text in one of reflux_theme's codes, as Style writes it.
fn sgr(code string, text string) string {
	return '\x1b[${code}m${text}\x1b[0m'
}

// kinetics_tree is a command tree with every part of help: a group, a
// command with required, optional and variadic arguments, flags with and
// without a short name, examples and a section.
fn kinetics_tree() App {
	return App{
		root: Command{
			name:     'reflux'
			usage:    'reflux <command>'
			commands: [
				Command{
					name:    'solve'
					summary: 'Solve a flowsheet.'
				},
				Command{
					name:     'kinetics'
					summary:  'Check reactions.'
					commands: [
						Command{
							name:        'check'
							usage:       'reflux kinetics check FILE [T P NAME=y ...]'
							description: 'Check reaction definitions.'
							arguments:   [
								Argument{
									name:        'FILE'
									description: 'Kinetics file.'
									required:    true
								},
								Argument{
									name:        'T'
									description: 'Temperature.'
								},
								Argument{
									name:        'NAME=y'
									description: 'Mole fractions.'
									variadic:    true
								},
							]
							flags:       [
								Flag{
									name:        'json'
									alias:       'j'
									description: 'Write JSON.'
									takes_value: true
									value_name:  'OUT'
								},
								Flag{
									name:        'strict'
									description: 'Treat warnings as errors.'
								},
							]
							examples:    [
								'# Check a file',
								'reflux kinetics check rates.toml --strict',
								'',
								"reflux kinetics check rates.toml '900 K' CH4=1",
							]
							sections:    [
								Section{
									title: 'Exit status'
									text:  '0 when it read.\n1 when not.'
								},
							]
						},
					]
				},
			]
		}
	}
}

const check_help = "Check reaction definitions.

USAGE

  reflux kinetics check FILE [T P NAME=y ...]

ARGUMENTS

  FILE         Kinetics file.
  [T]          Temperature.
  [NAME=y...]  Mole fractions.

OPTIONS

  -j, --json OUT  Write JSON.
      --strict    Treat warnings as errors.

EXAMPLES

  # Check a file
  reflux kinetics check rates.toml --strict

  reflux kinetics check rates.toml '900 K' CH4=1

EXIT STATUS

  0 when it read.
  1 when not.
"

fn test_help_is_deterministic_and_aligned() {
	command := Command{
		name:        'reflux'
		usage:       'reflux <command>'
		description: 'A simulator.'
		commands:    [
			Command{
				name:    'solve'
				summary: 'Solve a flowsheet.'
			},
			Command{
				name:    'version'
				aliases: ['--version']
				summary: 'Print the version.'
			},
		]
	}
	expected := 'A simulator.\n\nUSAGE\n\n  reflux <command>\n\nCOMMANDS\n\n  solve                Solve a flowsheet.\n  version (--version)  Print the version.\n'
	assert help(command) == expected
	assert !expected.contains('\t')
}

// A command with two forms has a usage line for each.
fn test_help_shows_each_form() {
	assert help(Command{
		name:  'x'
		usage: 'reflux x FILE\nreflux x --all'
	}) == 'USAGE\n\n  reflux x FILE\n  reflux x --all\n'
}

// Every way of asking for one command's help gives the same help, and none
// needs the command's arguments, or minds them.
fn test_nested_command_help_contains_all_sections() {
	app := kinetics_tree()
	for args in [
		['kinetics', 'check'],
		['kinetics', 'check', '--help'],
		['kinetics', 'check', '-h'],
		['kinetics', 'check', 'rates.toml', '--strict', '--help'],
		['help', 'kinetics', 'check'],
		['kinetics', 'help', 'check'],
	] {
		got := app.help(args, Style{}) or { panic('${args}: ${err}') }
		assert got == check_help, args.str()
	}
}

// The first `help` is the request, and a second is the command it is for.
fn test_help_on_a_group_and_on_help() {
	group := kinetics_tree().help(['kinetics', 'help'], Style{}) or { panic(err) }
	assert group == 'COMMANDS\n\n  check\n'
	app := App{
		root: Command{
			name:     'reflux'
			usage:    'reflux <command>'
			commands: [Command{
				name:  'help'
				usage: 'reflux help [COMMAND]'
			}]
		}
	}
	root := app.help(['help'], Style{}) or { panic(err) }
	assert root.starts_with('USAGE\n\n  reflux <command>\n')
	on_help := app.help(['help', 'help'], Style{}) or { panic(err) }
	assert on_help == 'USAGE\n\n  reflux help [COMMAND]\n'
}

fn test_help_reports_an_unknown_command_with_suggestions() {
	app := kinetics_tree()
	app.help(['solv', '--help'], Style{}) or {
		assert err is ParseError
		assert err.msg() == 'no command solv (did you mean solve?)'
		return
	}
	assert false
}

fn test_wants_help() {
	root := kinetics_tree().root
	for args in [['help'], ['--help'], ['-h'], ['solve', 'a.toml', '--help'], ['kinetics', 'help'],
		['solv', '--help'], ['kinetics', 'check', 'f', '-h']] {
		assert wants_help(root, args), args.str()
	}
	// `solve help` is a file called help; after `--` --help is a value.
	for args in [[]string{}, ['solve', 'help'], ['solve', 'a.toml', '--', '--help'],
		['kinetics', 'check', 'help'], ['--version']] {
		assert !wants_help(root, args), args.str()
	}
}

// The colours land on the parts they are for: the label of a heading, the
// program, commands, flags and placeholders in a usage line, and in an
// example a comment, while a file name, a quoted value and CH4=1 keep the
// terminal's colour.
fn test_colored_help_highlights_each_part() {
	got := kinetics_tree().help(['kinetics', 'check'], colored) or { panic(err) }
	t := reflux_theme
	usage := '${sgr(t.program, 'reflux')} ${sgr(t.command, 'kinetics')} ${sgr(t.command, 'check')} ${sgr(t.placeholder, 'FILE')} ${sgr(t.muted, '[')}${sgr(t.placeholder, 'T')} ${sgr(t.placeholder, 'P')} ${sgr(t.placeholder, 'NAME=y')} ${sgr(t.muted, '...')}${sgr(t.muted, ']')}'
	assert got.starts_with('Check reaction definitions.\n\n${sgr(t.heading, ' USAGE ')}\n\n  ${usage}\n'), got
	for title in ['ARGUMENTS', 'OPTIONS', 'EXAMPLES', 'EXIT STATUS'] {
		assert got.contains('\n${sgr(t.heading, ' ${title} ')}\n\n'), title
	}
	// Alignment is the plain text's: the escapes take no columns.
	assert got.contains('  ${sgr(t.muted, '[')}${sgr(t.placeholder, 'T')}${sgr(t.muted, ']')}          Temperature.\n')
	assert got.contains('  ${sgr(t.flag, '-j')}${sgr(t.muted, ',')} ${sgr(t.flag, '--json')} ${sgr(t.placeholder, 'OUT')}  Write JSON.\n')
	assert got.contains('      ${sgr(t.flag, '--strict')}    Treat warnings as errors.\n')
	assert got.contains('  ${sgr(t.comment, '# Check a file')}\n')
	program := '${sgr(t.program, 'reflux')} ${sgr(t.command, 'kinetics')} ${sgr(t.command, 'check')}'
	assert got.contains('  ${program} rates.toml ${sgr(t.flag, '--strict')}\n')
	assert got.contains("  ${program} rates.toml '900 K' CH4=1\n")
	// The plain help is the coloured one without its escapes and labels' spaces.
	assert strip_escapes(got).replace(' USAGE ', 'USAGE').replace(' ARGUMENTS ', 'ARGUMENTS').replace(' OPTIONS ',
		'OPTIONS').replace(' EXAMPLES ', 'EXAMPLES').replace(' EXIT STATUS ', 'EXIT STATUS') == check_help
}

// strip_escapes removes every `ESC [ ... m`.
fn strip_escapes(s string) string {
	mut out := []u8{}
	mut i := 0
	for i < s.len {
		if s[i] == 0x1b {
			for i < s.len && s[i] != `m` {
				i++
			}
		} else {
			out << s[i]
		}
		i++
	}
	return out.bytestr()
}

fn test_plain_styles_write_no_escapes() {
	app := kinetics_tree()
	for style in [Style{}, Style{
		terminal: Terminal{
			interactive: true
		}
	}] {
		for args in [['help'], ['kinetics'], ['kinetics', 'check']] {
			text := app.help(args, style) or { panic(err) }
			assert !text.contains('\x1b'), args.str()
		}
		assert !Diagnostic{
			kind:    .error
			message: 'm'
			hint:    'h'
			usage:   'reflux solve FILE'
		}.render(style).contains('\x1b')
	}
}

// A label's width is what it shows, so T₁ (two characters in four bytes)
// lines up with FILE.
fn test_rows_align_by_visible_width() {
	text := help(Command{
		name:      'x'
		arguments: [
			Argument{
				name:        'FILE'
				required:    true
				description: 'a'
			},
			Argument{
				name:        'T₁'
				required:    true
				description: 'b'
			},
		]
	})
	assert text == 'ARGUMENTS\n\n  FILE  a\n  T₁    b\n'
}

fn test_terminal_honours_no_color_and_clicolor_force() {
	old_no_color := os.getenv_opt('NO_COLOR')
	old_force := os.getenv_opt('CLICOLOR_FORCE')
	defer {
		restore_env('NO_COLOR', old_no_color)
		restore_env('CLICOLOR_FORCE', old_force)
	}
	os.unsetenv('NO_COLOR')
	os.setenv('CLICOLOR_FORCE', '1', true)
	assert terminal().color && stderr_terminal().color
	os.setenv('NO_COLOR', '1', true)
	assert !terminal().color && !stderr_terminal().color
}

fn restore_env(name string, value ?string) {
	if v := value {
		os.setenv(name, v, true)
	} else {
		os.unsetenv(name)
	}
}

fn solve_tree() Command {
	return Command{
		name:     'reflux'
		commands: [
			Command{
				name:      'solve'
				aliases:   ['run']
				usage:     'reflux solve FILE [--json OUT] [--trace]'
				arguments: [Argument{
					name:     'FILE'
					required: true
				}]
				flags:     [
					Flag{
						name:        'json'
						alias:       'j'
						takes_value: true
					},
					Flag{
						name:        'csv'
						takes_value: true
					},
					Flag{
						name: 'trace'
					},
				]
			},
			Command{
				name:      'demo'
				arguments: [Argument{
					name: 'T'
				}, Argument{
					name: 'P'
				}]
			},
			Command{
				name:    'version'
				aliases: ['--version']
			},
		]
	}
}

fn test_parser_routes_and_normalizes_flags() {
	invocation := parse(solve_tree(), ['solve', 'plant.toml', '-j', 'result.json', '--trace']) or {
		panic(err)
	}
	assert invocation.command == ['solve']
	assert invocation.arguments == ['plant.toml']
	assert invocation.value('json') == 'result.json'
	assert invocation.switches['trace']
	inline := parse(solve_tree(), ['run', 'input.toml', '-j=output.json', '--csv=']) or {
		panic(err)
	}
	assert inline.command == ['solve']
	assert inline.value('json') == 'output.json'
	// An empty value is a value, which the application can refuse.
	assert inline.values['csv'] == [''] && inline.value('csv') == ''
	assert 'csv' !in invocation.values && invocation.value('csv') == ''
	version := parse(solve_tree(), ['--version']) or { panic(err) }
	assert version.command == ['version']
	// Only the first `=` ends the flag's name.
	equals := parse(solve_tree(), ['solve', 'a.toml', '--json=x=1=y']) or { panic(err) }
	assert equals.value('json') == 'x=1=y'
}

// A negative number and a lone dash are values, positional or a flag's; a
// flag where a value should be is a value forgotten.
fn test_parser_takes_negative_numbers_and_dashes_as_values() {
	demo := parse(solve_tree(), ['demo', '300', '-1']) or { panic(err) }
	assert demo.arguments == ['300', '-1']
	half := parse(solve_tree(), ['demo', '-.5', '-']) or { panic(err) }
	assert half.arguments == ['-.5', '-']
	value := parse(solve_tree(), ['solve', 'a.toml', '--json', '-2']) or { panic(err) }
	assert value.value('json') == '-2'
	assert_parse_error(solve_tree(), ['solve', 'a.toml', '--csv', '--trace'], '--csv needs a value')
	assert_parse_error(solve_tree(), ['solve', 'a.toml', '--csv', '--'], '--csv needs a value')
	assert_parse_error(solve_tree(), ['demo', '-x'], 'no option -x')
}

fn test_parser_rejects_invalid_forms() {
	tree := solve_tree()
	assert_parse_error(tree, ['solve', '--json'], '--json needs a value')
	assert_parse_error(tree, ['solve', 'input.toml', '--trace', '--trace'], '--trace is given twice')
	assert_parse_error(tree, ['solve', 'input.toml', '--json=', '--json=next.json'],
		'--json is given twice')
	assert_parse_error(tree, ['solve', 'input.toml', '--trac'], 'no option --trac (did you mean --trace?)')
	assert_parse_error(tree, ['solve', 'input.toml', '--jsn'], 'no option --jsn (did you mean --json, --csv?)')
	assert_parse_error(tree, ['solve', 'input.toml', '--trace='], '--trace does not take a value')
	assert_parse_error(tree, ['solve', 'input.toml', '--trace=yes'], '--trace does not take a value')
	// A long name is --name and a short one -alias, not the other way round.
	assert_parse_error(tree, ['solve', 'input.toml', '-trace'], 'no option -trace (did you mean --trace?)')
	assert_parse_error(tree, ['solve', 'input.toml', '--j', 'x'], 'no option --j')
	assert_parse_error(tree, ['solve'], 'it needs FILE')
	assert_parse_error(tree, ['solve', 'a', 'b'], 'it takes FILE, not a b')
	assert_parse_error(tree, ['demo', '1', '2', '3'], 'it takes T and P, not 1 2 3')
	assert_parse_error(tree, ['version', 'x'], 'it takes no arguments, not x')
	// An empty argument is a variable that wasn't set, not a file.
	assert_parse_error(tree, ['solve', ''], 'it needs FILE')
}

// Every failure is a ParseError, an unknown option too, and carries its
// command's usage for a diagnostic to show.
fn test_parse_errors_are_typed_and_carry_the_usage() {
	parse(solve_tree(), ['solve', 'a.toml', '--zzz']) or {
		assert err is ParseError
		e := err as ParseError
		assert e.command == 'reflux solve'
		assert e.usage == 'reflux solve FILE [--json OUT] [--trace]'
		assert e.diagnostic().render(Style{}) == 'reflux solve: no option --zzz\nHint: reflux solve --help says more\nUsage: reflux solve FILE [--json OUT] [--trace]\n'
		return
	}
	assert false
}

// A word that names no command in a group is the group's error, whether it
// was to run or for help.
fn test_an_unknown_command_in_a_group_shows_the_group() {
	app := App{
		root: Command{
			name:     'reflux'
			usage:    'reflux <command>'
			commands: [
				Command{
					name:     'kinetics'
					usage:    'reflux kinetics check FILE'
					commands: [Command{
						name: 'check'
					}]
				},
			]
		}
	}
	for args in [['kinetics', 'chek'], ['kinetics', 'chek', '--help'], ['help', 'kinetics', 'chek']] {
		app.run(args, Style{}) or {
			assert err is ParseError, args.str()
			assert (err as ParseError).diagnostic().render(Style{}) == 'reflux kinetics: no kinetics command chek (did you mean check?)\nHint: reflux kinetics --help says more\nUsage: reflux kinetics check FILE\n'
			continue
		}
		assert false, args.str()
	}
	// A slip in a flag before --help still gets help, the root's.
	assert app.help(['--jsn', '--help'], Style{}) or { err.msg() } == app.help([]string{}, Style{}) or {
		panic(err)
	}
}

fn test_parser_needs_a_command_in_a_group() {
	tree := kinetics_tree().root
	assert_parse_error(tree, ['kinetics'], 'it needs a command: check')
	assert_parse_error(tree, []string{}, 'it needs a command: solve or kinetics')
	assert_parse_error(tree, ['--', 'solve'], 'no command --')
	assert_parse_error(tree, ['solv'], 'no command solv (did you mean solve?)')
	assert_parse_error(tree, ['kinetics', 'chek'], 'no kinetics command chek (did you mean check?)')
	// zzz is three edits from every command: too far to guess at.
	assert_parse_error(tree, ['zzz'], 'no command zzz')
}

// A command is named exactly: `--run` is not the alias `run`.
fn test_parser_matches_aliases_exactly() {
	assert_parse_error(solve_tree(), ['--run', 'a.toml'], 'no command --run (did you mean run?)')
	assert_parse_error(solve_tree(), ['-version'], 'no command -version (did you mean version, --version?)')
}

fn test_parser_takes_the_rest_for_a_variadic_argument() {
	tree := Command{
		name:     'kinetics'
		commands: [
			Command{
				name:      'explain'
				arguments: [
					Argument{
						name:     'FILE'
						required: true
					},
					Argument{
						name:     'T'
						required: true
					},
					Argument{
						name:     'NAME=y'
						required: true
						variadic: true
					},
				]
			},
		]
	}
	got := parse(tree, ['explain', 'f.toml', '900 K', 'CH4=0.5', 'H2O=0.5']) or { panic(err) }
	assert got.arguments == ['f.toml', '900 K', 'CH4=0.5', 'H2O=0.5']
	assert_parse_error(tree, ['explain', 'f.toml', '900 K'], 'it needs NAME=y')
}

fn assert_parse_error(command Command, args []string, expected string) {
	parse(command, args) or {
		assert err is ParseError, args.str()
		assert err.msg() == expected, args.str()
		return
	}
	panic('expected parser error: ${args.join(' ')}')
}

fn test_suggestions_are_near_and_few() {
	assert did_you_mean('zzz', ['solve', 'fit']) == ''
	assert did_you_mean('-q', ['--json', '--csv', '--trace']) == ''
	assert did_you_mean('--jsn', ['--json', '--csv', '--trace']) == ' (did you mean --json, --csv?)'
	assert did_you_mean('Solve', ['solve']) == ' (did you mean solve?)'
	assert did_you_mean('ab', ['a', 'b', 'abc', 'xb']) == ' (did you mean a, b, abc?)'
}

fn assert_invalid(app App, expected string) {
	app.validate() or {
		assert err.msg() == expected
		return
	}
	panic('expected invalid metadata: ${expected}')
}

fn test_validation_rejects_ambiguous_metadata() {
	assert_invalid(App{
		root: Command{
			name:  'reflux'
			flags: [Flag{
				name: 'json'
			}, Flag{
				name:  'output'
				alias: 'json'
			}]
		}
	}, 'reflux: duplicate flag json')
	assert_invalid(App{
		root: Command{
			name:     'reflux'
			commands: [Command{
				name:    'solve'
				aliases: ['run', '--run']
			}]
		}
	}, 'reflux solve: duplicate command name --run')
	assert_invalid(App{
		root: Command{
			name:     'reflux'
			commands: [Command{
				name: '--solve'
			}]
		}
	}, 'reflux --solve: command name --solve starts with a dash')
	assert_invalid(App{
		root: Command{
			name:     'reflux'
			commands: [
				Command{
					name:      'x'
					arguments: [Argument{
						name:     'A'
						variadic: true
					}, Argument{
						name: 'B'
					}]
				},
			]
		}
	}, 'reflux x: variadic argument A is not the last')
	// An error names the command by its path.
	assert_invalid(App{
		root: Command{
			name:     'reflux'
			commands: [
				Command{
					name:     'kinetics'
					commands: [
						Command{
							name:      'check'
							arguments: [Argument{
								name: 'FILE'
							}, Argument{
								name: 'FILE'
							}]
						},
					]
				},
			]
		}
	}, 'reflux kinetics check: duplicate argument FILE')
}

// A command's own name with dashes is an alias wherever it comes in the list.
fn test_validation_takes_a_dashed_name_anywhere() {
	App{
		root: Command{
			name:     'reflux'
			commands: [Command{
				name:    'version'
				aliases: ['v', '--version']
			}]
		}
	}.validate() or { panic(err) }
}

fn test_diagnostic_respects_style() {
	plain := Diagnostic{
		kind:    .error
		message: 'bad input'
		hint:    'check the file'
		usage:   'reflux solve FILE'
	}.render(Style{})
	assert plain == 'Error: bad input\nHint: check the file\nUsage: reflux solve FILE\n'

	t := reflux_theme
	warning := Diagnostic{
		kind:    .warning
		message: 'using a default'
	}.render(colored)
	assert warning == '${sgr(t.warning, ' WARNING ')} using a default\n'
	failure := Diagnostic{
		kind:    .error
		message: 'bad input'
		usage:   'reflux solve FILE'
	}.render(colored)
	assert failure == '${sgr(t.error, ' ERROR ')} bad input\n${sgr(t.muted, 'Usage:')} ${sgr(t.program, 'reflux')} ${sgr(t.command, 'solve')} ${sgr(t.placeholder, 'FILE')}\n'
}

// An error can say whose it is, `reflux solve: ...`, as every Unix program's
// does; a warning with a source says it is one. Each form of a usage has its
// line.
fn test_a_diagnostic_with_a_source() {
	failure := Diagnostic{
		kind:    .error
		source:  'reflux envelope'
		message: 'no file'
		usage:   'reflux envelope FILE\nreflux envelope FILE --binary A B'
	}
	assert failure.render(Style{}) == 'reflux envelope: no file\nUsage: reflux envelope FILE\n       reflux envelope FILE --binary A B\n'
	t := reflux_theme
	shown := failure.render(colored)
	assert shown.starts_with('${sgr(t.error, ' ERROR ')} reflux envelope: no file\n'), shown
	assert strip_escapes(shown).ends_with('\n       reflux envelope FILE --binary A B\n'), shown
	warning := Diagnostic{
		kind:    .warning
		source:  'reflux solve'
		message: 'an old format'
	}
	assert warning.render(Style{}) == 'reflux solve: warning: an old format\n'
	assert warning.render(colored) == '${sgr(t.warning, ' WARNING ')} reflux solve: an old format\n'
}

struct TestHandler {}

fn (_ TestHandler) execute(context Context) !int {
	invocation := context.invocation
	if invocation.arguments.len == 0 {
		return 3
	}
	return 0
}

fn test_app_builtin_outcomes_and_dispatch() {
	app := App{
		root:     Command{
			name:     'reflux'
			commands: [
				Command{
					name:      'run'
					arguments: [Argument{
						name:     'FILE'
						required: true
					}]
				},
				Command{
					name:    'version'
					aliases: ['--version']
				},
			]
		}
		version:  'reflux 0.3.0'
		commands: [
			RegisteredCommand{
				path:    ['run']
				handler: TestHandler{}
			},
		]
	}
	// One with an argument is a wrong command, not the version.
	app.run(['version', 'x'], Style{}) or { assert err.msg() == 'it takes no arguments, not x' }
	for args in [[]string{}, ['run', 'input.toml', '--help']] {
		outcome := app.run(args, Style{}) or { panic(err) }
		assert outcome.kind == .help && outcome.code == 0, args.str()
	}
	version := app.run(['--version'], Style{}) or { panic(err) }
	assert version.kind == .version
	assert version.text == 'reflux 0.3.0'
	executed := app.run(['run', 'input.toml'], Style{}) or { panic(err) }
	assert executed.kind == .executed
	assert executed.code == 0
	// A command's own exit status is the outcome's.
	failing := App{
		root:     Command{
			name:     'reflux'
			commands: [Command{
				name: 'run'
			}]
		}
		commands: app.commands
	}
	failed := failing.run(['run'], Style{}) or { panic(err) }
	assert failed.kind == .executed && failed.code == 3
	// A tree that isn't valid runs nothing, not even its good commands.
	twice := App{
		root:     failing.root
		commands: [app.commands[0], app.commands[0]]
	}
	twice.run(['run'], Style{}) or {
		assert err.msg() == 'duplicate handler for run'
		return
	}
	assert false
}

fn test_app_rejects_unregistered_command() {
	app := App{
		root: Command{
			name:     'reflux'
			commands: [Command{
				name: 'run'
			}]
		}
	}
	app.run(['run'], Style{}) or {
		assert err.msg() == 'no handler for run'
		return
	}
	assert false
}

fn test_a_handler_cannot_be_for_a_group() {
	tree := kinetics_tree()
	assert_invalid(App{
		root:     tree.root
		commands: [RegisteredCommand{
			path:    ['kinetics']
			handler: TestHandler{}
		}]
	}, 'handler path kinetics names a group of commands, which parse never returns')
	tree.run(['kinetics'], Style{}) or {
		assert err.msg() == 'it needs a command: check'
		return
	}
	assert false
}

// words_tree has what a message can be told: what a missing argument or
// value is, what one too many is, a flag of two values, and a command whose
// help is asked for by a word.
fn words_tree() Command {
	return Command{
		name:     'reflux'
		commands: [
			Command{
				name:      'solve'
				usage:     'reflux solve FILE'
				arguments: [
					Argument{
						name:     'FILE'
						required: true
						needs:    'a flowsheet file'
						noun:     'flowsheet'
					},
				]
				flags:     [
					Flag{
						name:        'json'
						takes_value: true
						needs:       'a file name'
					},
					Flag{
						name: 'trace'
					},
				]
			},
			Command{
				name:      'study'
				arguments: [
					Argument{
						name:     'FILE'
						required: true
					},
					Argument{
						name: 'NAME'
						noun: 'study'
					},
				]
				flags:     [
					Flag{
						name:        'json'
						takes_value: true
					},
					Flag{
						name:        'workers'
						takes_value: true
					},
				]
			},
			Command{
				name:     'phase'
				commands: [
					Command{
						name:      'envelope'
						help_word: true
						arguments: [Argument{
							name: 'FILE'
						}]
						flags:     [
							Flag{
								name:        'binary'
								takes_value: true
								values:      2
								needs:       'two compounds'
							},
							Flag{
								name:        'json'
								takes_value: true
							},
						]
					},
				]
			},
		]
	}
}

fn test_messages_say_what_is_missing_or_too_many() {
	tree := words_tree()
	assert_parse_error(tree, ['solve'], 'it needs a flowsheet file')
	assert_parse_error(tree, ['solve', 'a', 'b'], 'one flowsheet at a time, not a and b')
	assert_parse_error(tree, ['solve', 'a', '--json'], '--json needs a file name')
	assert_parse_error(tree, ['study', 'f', 'a', 'b', 'c'], 'one study at a time, not a and b')
}

fn test_a_flag_can_take_two_values() {
	tree := words_tree()
	got := parse(tree, ['phase', 'envelope', '--binary', 'acetone', 'water', 'f.toml']) or {
		panic(err)
	}
	assert got.values['binary'] == ['acetone', 'water'] && got.value('binary') == 'acetone'
	assert got.arguments == ['f.toml'] && got.argument(0) == 'f.toml' && got.argument(1) == ''
	assert_parse_error(tree, ['phase', 'envelope', '--binary', 'acetone'], '--binary needs two compounds')
	assert_parse_error(tree, ['phase', 'envelope', '--binary', 'acetone', '--json', 'x'],
		'--binary needs two compounds')
	assert_parse_error(tree, ['phase', 'envelope', '--binary=acetone', 'water'],
		'--binary needs two compounds, each after a space')
	assert_invalid(App{
		root: Command{
			name:  'x'
			flags: [Flag{
				name:        'n'
				takes_value: true
				values:      0
			}]
		}
	}, 'x: flag n takes 0 values')
}

// A flag that is another command's says whose; one that most commands have
// says nothing by its owners, and gets its own command's nearest instead.
fn test_a_flag_of_another_command_says_whose() {
	tree := words_tree()
	assert_parse_error(tree, ['study', 'f', '--trace'], "--trace is solve's")
	assert_parse_error(tree, ['solve', 'f', '--workers=2'], "--workers is study's")
	assert_parse_error(tree, ['study', 'f', '--binary', 'a', 'b'], "--binary is phase envelope's")
	mut three := words_tree()
	assert flag_owners(three, []string{}, '--json') == ['solve', 'study', 'phase envelope']
	two := Command{
		...three
		commands: [three.commands[0], three.commands[1], Command{
			name: 'demo'
		}]
	}
	assert_parse_error(two, ['demo', '--json', 'x'], "--json is solve's and study's")
	bare := Command{
		...three
		commands: [...three.commands, Command{
			name:  'demo'
			flags: [Flag{
				name: 'jsn'
			}]
		}]
	}
	assert_parse_error(bare, ['demo', '--json'], 'no option --json (did you mean --jsn?)')
}

// A command's own refusal is a wrong command's, with its usage, as the
// parser's is.
fn test_a_command_refuses_as_the_parser_does() {
	got := parse(words_tree(), ['solve', 'a.toml']) or { panic(err) }
	refused := got.refuse('--json a.toml would overwrite the flowsheet')
	assert refused is ParseError
	assert (refused as ParseError).diagnostic().render(Style{}) == 'reflux solve: --json a.toml would overwrite the flowsheet\nHint: reflux solve --help says more\nUsage: reflux solve FILE\n'
	nested := parse(words_tree(), ['phase', 'envelope']) or { panic(err) }
	assert nested.name == 'reflux phase envelope'
}

// `help` straight after a command with a help_word asks for its help;
// later, or after another command, it is an argument.
fn test_a_help_word() {
	tree := words_tree()
	assert wants_help(tree, ['phase', 'envelope', 'help'])
	assert wants_help(tree, ['phase', 'envelope', 'help', 'x'])
	assert !wants_help(tree, ['phase', 'envelope', 'f', 'help'])
	assert !wants_help(tree, ['phase', 'envelope', '--json', 'help'])
	assert !wants_help(tree, ['solve', 'help'])
	app := App{
		root: tree
	}
	asked := app.help(['phase', 'envelope', 'help'], Style{}) or { panic(err) }
	flagged := app.help(['phase', 'envelope', '--help'], Style{}) or { panic(err) }
	assert asked == flagged && asked.contains('--binary VALUE')
}

fn at_width(command Command, width int) string {
	return render_help(command, Style{
		terminal: Terminal{
			width: width
		}
	})
}

// Help is as written where it fits. In a narrower terminal its prose is
// wrapped, a list's text under itself or, with no room beside its label,
// below it; laid-out lines, usage and examples stay as they are.
fn test_help_fits_the_terminal() {
	command := Command{
		name:        'x'
		description: 'One line of prose here, and\nanother after it.\n\nA second paragraph.'
		usage:       'reflux x FILE [--json OUT] [--csv OUT] [--trace]'
		flags:       [
			Flag{
				name:        'json'
				description: 'Write the results as JSON, for a program'
			},
		]
		examples:    ['reflux x plant.toml --json results.json --trace']
		sections:    [
			Section{
				title: 'Spec'
				text:  'A name and a number, with its unit:\n  T=450degC  P=40bar  h=3000kJ/kg  x=0.9\nand no more.'
			},
		]
	}
	as_written := help(command)
	assert at_width(command, 80) == as_written
	assert at_width(command, 40) == 'One line of prose here, and
another after it.

A second paragraph.

USAGE

  reflux x FILE [--json OUT] [--csv OUT] [--trace]

OPTIONS

  --json  Write the results as JSON, for
          a program

EXAMPLES

  reflux x plant.toml --json results.json --trace

SPEC

  A name and a number, with its unit:
    T=450degC  P=40bar  h=3000kJ/kg  x=0.9
  and no more.
'
	assert at_width(command, 24) == 'One line of prose here,
and another after it.

A second paragraph.

USAGE

  reflux x FILE [--json OUT] [--csv OUT] [--trace]

OPTIONS

  --json
      Write the results
      as JSON, for a
      program

EXAMPLES

  reflux x plant.toml --json results.json --trace

SPEC

  A name and a number,
  with its unit:
    T=450degC  P=40bar  h=3000kJ/kg  x=0.9
  and no more.
'
	// One column has no room for anything: a word a line, and no word lost.
	for width in [1, 2] {
		narrow := at_width(command, width)
		assert narrow.starts_with('One\nline\nof\n'), narrow
		assert narrow.contains('\nsecond\nparagraph.\n')
		assert narrow.contains('\n  and\n  a\n  number,\n')
	}
}

// Text as wide as the terminal fits it, counted in characters as shown, and
// one column more is wrapped.
fn test_wrapping_counts_columns() {
	assert fitted('x₁ + x₂\n= 1', 7) == ['x₁ + x₂', '= 1']
	assert fitted('x₁ + x₂\n= 1', 6) == ['x₁ +', 'x₂ = 1']
	// Lines that all fit stay as written, not run together.
	assert fitted('a\nx₁ + x₂', 7) == ['a', 'x₁ + x₂']
	assert fitted('a\nx₁ + x₂', 6) == ['a x₁ +', 'x₂']
	assert fitted('ab cd ef', 5) == ['ab cd', 'ef']
	assert fitted('ab cd ef', 4) == ['ab', 'cd', 'ef']
	// A word too wide alone has its line, with none empty before it, and a
	// text that ends in a laid-out line has none after it.
	assert fitted('abcdef gh', 3) == ['abcdef', 'gh']
	assert fitted('as in\n  T=450degC', 4) == ['as', 'in', '  T=450degC']
}

// A command listed below its label and without a summary leaves no blank
// line, and one row's label is the widest in visible characters.
fn test_rows_below_their_labels() {
	list := [Row{
		label:  'solve'
		styled: 'solve'
	}, Row{
		label:  'study'
		styled: 'study'
		text:   'Run it'
	}]
	assert rows(list, 20) == ['  solve', '  study', '      Run it']
	// Beside its label a text has 24 columns at least.
	assert rows(list, 5 + 4 + narrowest) == ['  solve', '  study  Run it']
	assert rows(list, 5 + 4 + narrowest - 1) == ['  solve', '  study', '      Run it']
	assert rows(list, 0) == ['  solve', '  study  Run it']
}
