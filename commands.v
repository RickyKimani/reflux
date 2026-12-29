// reflux's command tree: every command with its arguments, options and help
// (cmdline/milestones.md). cmdline parses a command line against it, renders
// the help from it, and gives the command's function what it parsed. A new
// command is an entry here and one in handlers.
module main

import cmdline
import flowsheet

// CommandFn runs one command, given its parsed arguments, and returns its
// exit status. Its refusal of them, Invocation.refuse, is a wrong command,
// status 2, and any other error is `reflux: ...`, status 1.
type CommandFn = fn (cmdline.Invocation, mut Console) !int

// handlers is each command's function, by its path in the tree. cmdline
// answers version and help itself.
const handlers = {
	'solve':            CommandFn(solve)
	'study':            study_command
	'optimize':         optimize_command
	'reconcile':        reconcile_command
	'dynamic':          dynamic_command
	'fit':              fit_command
	'kinetics check':   kinetics_command
	'kinetics explain': kinetics_command
	'water':            water_command
	'envelope':         envelope_command
	'serve':            serve_command
	'demo':             demo
}

// Running is a command's function with the console it writes to, as
// cmdline's Handler: a struct, since V never frees a closure.
struct Running {
	run     CommandFn @[required]
	console &Console
}

fn (r Running) execute(context cmdline.Context) !int {
	mut c := unsafe { r.console }
	return r.run(context.invocation, mut c)
}

fn reflux_app(mut c Console) cmdline.App {
	mut commands := []cmdline.RegisteredCommand{}
	for path, run in handlers {
		commands << cmdline.RegisteredCommand{
			path:    path.split(' ')
			handler: Running{
				run:     run
				console: unsafe { &c }
			}
		}
	}
	return cmdline.App{
		root:     reflux_commands()
		commands: commands
		version:  'reflux ${flowsheet.version()}'
	}
}

// help_text is the help of the command at a path, reflux's own for none,
// without its last newline, which Console adds.
fn help_text(path []string, style cmdline.Style) string {
	app := cmdline.App{
		root: reflux_commands()
	}
	text := app.help(path, style) or { err.msg() }
	return text.trim_right('\n')
}

const state_section = cmdline.Section{
	title: 'State'
	text:  "A temperature and a pressure with their units, then each species' mole
fraction by name, formula or CAS number, summing to 1."
}

// file_argument is the file a command reads.
fn file_argument(description string) cmdline.Argument {
	return cmdline.Argument{
		name:        'FILE'
		description: description
		required:    true
		needs:       'a flowsheet file'
		noun:        'flowsheet'
	}
}

// name_argument is which of a file's studies, optimisations or fits to run.
fn name_argument(noun string) cmdline.Argument {
	article := if noun == 'optimisation' { 'an' } else { 'a' }
	return cmdline.Argument{
		name:        'NAME'
		description: 'The ${noun}, if the file has more than one'
		needs:       '${article} ${noun}'
		noun:        noun
	}
}

// report_flag is --json or --csv, the file a report is written to.
fn report_flag(name string, description string) cmdline.Flag {
	return cmdline.Flag{
		name:        name
		description: description
		takes_value: true
		value_name:  'OUT'
		needs:       'a file name'
	}
}

fn workers_flag(description string) cmdline.Flag {
	return cmdline.Flag{
		name:        'workers'
		description: description
		takes_value: true
		value_name:  'N'
		needs:       'a whole number from 1 to 1024'
	}
}

fn reflux_commands() cmdline.Command {
	return cmdline.Command{
		name:        'reflux'
		description: 'reflux, a steady-state chemical process simulator.'
		usage:       'reflux <command> [arguments] [options]'
		commands:    [
			cmdline.Command{
				name:        'solve'
				summary:     'Solve a flowsheet and print its stream table'
				description: "Solve a flowsheet file (docs/flowsheet-format.md) and print its stream
table. A failure goes to stderr with its file and line, and to the JSON if
--json names one; a CSV left from an earlier run is removed, so that nothing
on disk can be taken for this run's streams."
				usage:       'reflux solve FILE [--json OUT] [--csv OUT] [--trace]'
				arguments:   [
					file_argument('The flowsheet'),
				]
				flags:       [
					report_flag('json', 'Write the results as JSON (docs/report-format.md)'),
					report_flag('csv', 'Write the stream table as CSV'),
					cmdline.Flag{
						name:        'trace'
						description: "Print every pass of every loop as it's made, before the table"
					},
				]
				examples:    [
					'reflux solve testdata/flowsheets/reference.toml',
					'reflux solve plant.toml --json results.json --csv streams.csv',
				]
			},
			cmdline.Command{
				name:        'study'
				summary:     'Run a study: the flowsheet at many points'
				description: 'Run a study in a flowsheet file, by NAME if it has more than one, and print
its points. A study that ran exits 0, even with failed points, which its
table lists.'
				usage:       'reflux study FILE [NAME] [--json OUT] [--csv OUT] [--workers N]'
				arguments:   [
					file_argument('The flowsheet, with its studies'),
					name_argument('study'),
				]
				flags:       [
					report_flag('json', 'Write the points as JSON (docs/report-format.md)'),
					report_flag('csv', 'Write the points as CSV'),
					workers_flag('Run on N threads: the processors by default'),
				]
				examples:    [
					'reflux study plant.toml',
					'reflux study plant.toml conversion --workers 4 --csv points.csv',
				]
			},
			cmdline.Command{
				name:        'optimize'
				summary:     'Run an optimisation and print its optimum'
				description: 'Run an optimisation in a flowsheet file, by NAME if it has more than one,
and print its optimum and its iterations. It exits 0 only with an optimum.'
				usage:       'reflux optimize FILE [NAME] [--json OUT] [--csv OUT] [--workers N]'
				arguments:   [
					file_argument('The flowsheet, with its optimisations'),
					name_argument('optimisation'),
				]
				flags:       [
					report_flag('json', 'Write the optimum and its iterations as JSON'),
					report_flag('csv', 'Write the iterations as CSV'),
					workers_flag('Differentiate by N inputs at once: the processors by default'),
				]
				examples:    [
					'reflux optimize plant.toml --json optimum.json',
				]
			},
			cmdline.Command{
				name:        'reconcile'
				summary:     'Reconcile plant readings with a flowsheet'
				description: 'Run a reconciliation in a flowsheet file, by NAME if it has more than one:
move its inputs so that the flowsheet comes nearest what the instruments of a
plant read, and say what each should have read and whether one is wrong. It
exits 0 with an answer, whether or not the readings agree, which its first
lines say.'
				usage:       'reflux reconcile FILE [NAME] [--json OUT] [--csv OUT]'
				arguments:   [
					file_argument('The flowsheet, with its reconciliations'),
					name_argument('reconciliation'),
				]
				flags:       [
					report_flag('json', 'Write the reconciliation as JSON (docs/report-format.md)'),
					report_flag('csv', 'Write the readings as CSV'),
				]
				examples:    [
					'reflux reconcile plant.toml',
					'reflux reconcile plant.toml monday --json monday.json',
				]
			},
			cmdline.Command{
				name:        'dynamic'
				summary:     'Run a flowsheet through time'
				description: "Run a flowsheet through time, as a [dynamic.NAME] in its file says, by NAME if
it has more than one: from its steady answer or its vessels' own start, with
what changes when, its controllers moving what they may. It exits 0 when the
run reached its end, and 1 when it couldn't start or stopped on the way,
which it says with what it had by then."
				usage:       'reflux dynamic FILE [NAME] [--json OUT] [--csv OUT]'
				arguments:   [
					file_argument('The flowsheet, with its runs'),
					name_argument('run'),
				]
				flags:       [
					report_flag('json', 'Write the run as JSON (docs/report-format.md)'),
					report_flag('csv', 'Write a row for each time it kept as CSV'),
				]
				examples:    [
					'reflux dynamic separator.toml',
					'reflux dynamic separator.toml step --csv step.csv',
				]
			},
			cmdline.Command{
				name:        'fit'
				summary:     'Fit rate constants, kij or activity pairs to data'
				description: 'Fit constants in a file to its data, by NAME if it has more than one fit:
rate constants to rates, or kij or the pairs of an activity model to bubble
points. It prints each constant with its 95% interval, and exits 0 only with
a fit.'
				usage:       'reflux fit FILE [NAME] [--json OUT] [--csv OUT]'
				arguments:   [
					file_argument('The file with the fit and its data'),
					name_argument('fit'),
				]
				flags:       [
					report_flag('json', 'Write the fit as JSON (docs/report-format.md)'),
					report_flag('csv', 'Write the residuals as CSV'),
				]
				examples:    [
					'reflux fit rates.toml --csv residuals.csv',
				]
			},
			kinetics_commands(),
			water_commands(),
			envelope_commands(),
			cmdline.Command{
				name:        'serve'
				summary:     'Serve the application or an editor, on stdin and stdout'
				description: "The service the application talks to (docs/service.md): JSON-RPC 2.0 on
stdin and stdout, one message a line, or with LSP's Content-Length headers,
as a language server for an editor. It ends when the client says exit or
goes away."
				usage:       'reflux serve [--lsp]'
				flags:       [
					cmdline.Flag{
						name:        'lsp'
						description: 'Frame messages as LSP does, by Content-Length'
					},
				]
			},
			cmdline.Command{
				name:        'demo'
				summary:     'The thermodynamics and the flash, on n-butane'
				description: 'The thermodynamics and the flash, on compounds from the database:
n-butane at T in K and P in bar.'
				usage:       'reflux demo [T P]'
				arguments:   [
					cmdline.Argument{
						name:        'T'
						description: 'The temperature in K: 350 by default'
					},
					cmdline.Argument{
						name:        'P'
						description: 'The pressure in bar: 9.4573 by default'
					},
				]
				examples:    [
					'reflux demo',
					'reflux demo 300 2.5',
				]
			},
			cmdline.Command{
				name:    'version'
				aliases: ['--version']
				summary: 'Print the version'
				usage:   'reflux version'
			},
			cmdline.Command{
				name:      'help'
				aliases:   [
					'--help',
					'-h',
				]
				summary:   'Help for reflux, or for a command'
				usage:     'reflux help [COMMAND...]'
				arguments: [
					cmdline.Argument{
						name:        'COMMAND'
						description: 'The command, and its own: kinetics check'
						variadic:    true
					},
				]
				examples:  [
					'reflux help kinetics check',
					'reflux kinetics check --help',
				]
			},
		]
		examples:    [
			'# Solve a flowsheet, and write its results as JSON',
			'reflux solve plant.toml --json results.json',
			'',
			'# Check the reactions in a file',
			'reflux kinetics check rates.toml',
			'',
			'# Water at 450 °C and 40 bar',
			'reflux water T=450degC P=40bar',
			'',
			"# A feed's phase envelope and critical points",
			'reflux envelope plant.toml',
			'',
			'# More on one command',
			'reflux help solve',
		]
		sections:    [
			cmdline.Section{
				title: 'Exit status'
				text:  '0 when it worked, 1 when the flowsheet failed or a report could not be
written, and 2 when the command is wrong. A study that ran is 0, even with
failed points, which its table lists; an optimisation is 0 only with an
optimum, and a fit only with a fit.'
			},
		]
	}
}

fn kinetics_commands() cmdline.Command {
	file_and_state := [
		cmdline.Argument{
			name:        'FILE'
			description: 'The file with the reactions'
			required:    true
			needs:       'a file'
		},
		cmdline.Argument{
			name:        'T'
			description: "The temperature, with its unit: '900 K'"
		},
		cmdline.Argument{
			name:        'P'
			description: "The pressure, with its unit: '15 bar'"
		},
		cmdline.Argument{
			name:        'NAME=y'
			description: "Each species' mole fraction"
			variadic:    true
		},
	]
	return cmdline.Command{
		name:        'kinetics'
		summary:     "Check a file's reactions, or explain their rates"
		description: 'Check the reactions in a file, or explain their rates at a state.'
		usage:       'reflux kinetics <command> FILE [T P NAME=y ...] [--json OUT]'
		commands:    [
			cmdline.Command{
				name:        'check'
				summary:     "Check a file's reactions, at a state if given"
				description: "Read a file's reactions (docs/flowsheet-format.md), which refuses an
equation that does not balance or a rate in the wrong units, and print what
every other check finds. Given a state, a fitted K is judged at its T, each
typed constant says how far it moves the rates there, and each reversible
rate is held to zero at the equilibrium the reactions reach from it, in the
ideal gas, and to running towards it at the state."
				usage:       'reflux kinetics check FILE [T P NAME=y ...] [--json OUT]'
				arguments:   file_and_state
				flags:       [report_flag('json', 'Write the findings as JSON (docs/report-format.md)')]
				examples:    [
					'reflux kinetics check rates.toml',
					"reflux kinetics check rates.toml '900 K' '15 bar' CH4=0.25 H2O=0.75",
				]
				sections:    [state_section]
			},
			cmdline.Command{
				name:        'explain'
				summary:     "Explain a file's rates, at a state if given"
				description: 'Print each rate as reflux read it, and given a state its factor table there.'
				usage:       'reflux kinetics explain FILE [T P NAME=y ...] [--json OUT]'
				arguments:   file_and_state
				flags:       [report_flag('json', 'Write the rates as JSON (docs/report-format.md)')]
				examples:    [
					'reflux kinetics explain plant.toml',
					"reflux kinetics explain plant.toml '900 K' '15 bar' CH4=0.2 H2O=0.45 H2=0.2 CO=0.1 CO2=0.05",
				]
				sections:    [state_section]
			},
		]
		examples:    [
			'reflux kinetics check rates.toml',
			"reflux kinetics explain plant.toml '900 K' '15 bar' CH4=0.2 H2O=0.45 H2=0.2 CO=0.1 CO2=0.05",
		]
		sections:    [
			state_section,
			cmdline.Section{
				title: 'Exit status'
				text:  '0 when the file was read, 1 when it was not, the state is wrong or the JSON
could not be written, and 2 when the command is wrong.'
			},
		]
	}
}

// water_commands is `reflux water` (M5a), whose SPECs are two: the
// argument takes the rest, and read_specs counts them.
fn water_commands() cmdline.Command {
	return cmdline.Command{
		name:        'water'
		summary:     "Water's properties at a state, by IAPWS-95 or IF97"
		description: "Water's properties at the state two SPECs fix, by IAPWS-95, or by
IAPWS-IF97 with --if97, per kg and per mole, on IAPWS's reference (u = s = 0
for the liquid at the triple point)."
		usage:       'reflux water SPEC SPEC [--if97] [--json OUT]'
		help_word:   true
		arguments:   [
			cmdline.Argument{
				name:        'SPEC'
				description: 'Two of T, P, h, s, x and rho: T=450degC P=40bar'
				required:    true
				variadic:    true
				needs:       'two SPECs, as T=450degC P=40bar'
			},
		]
		flags:       [
			cmdline.Flag{
				name:        'if97'
				description: 'By IAPWS-IF97, the industrial formulation, not IAPWS-95'
			},
			report_flag('json', 'Write the state as JSON (docs/report-format.md)'),
		]
		examples:    [
			'reflux water T=450degC P=40bar',
			"reflux water 'P = 10 kPa' x=0.9 --if97 --json wet.json",
		]
		sections:    [
			cmdline.Section{
				title: 'Spec'
				text:  'A name, = and a number with its unit, with or without a space between them:
  T=450degC  P=40bar  h=3000kJ/kg  s=6.5kJ/(kg*K)  x=0.9  rho=500kg/m3
h, s and rho may be molar: h=54kJ/mol. The pairs that fix one state are T
and P, T and rho, T and x, P and x, P and h, and P and s; IF97 takes each
but T and rho.'
			},
			cmdline.Section{
				title: 'Exit status'
				text:  "0 when it worked, 1 when water has no state there (or the formulation
none) or the report could not be written, and 2 when the command is wrong,
a pair that doesn't fix one state among them."
			},
		]
	}
}

// envelope_commands is `reflux envelope` (M12): a stream's phase envelope, or
// with --binary a diagram of two compounds.
fn envelope_commands() cmdline.Command {
	return cmdline.Command{
		name:        'envelope'
		summary:     "A stream's phase envelope, or a binary diagram"
		description: "The phase envelope of a stream on the file's [model]: its dew and bubble
lines through the critical point, the cricondenbar and cricondentherm, and
its critical points. The stream is a feed, or any stream of the solved
flowsheet by NAME; a file with one feed needs no NAME.

With --binary, the diagram of two of the file's compounds on its [model]:
P-x-y at a temperature or T-x-y at a pressure, with its azeotropes."
		usage:       'reflux envelope FILE [--stream NAME] [--json OUT]
reflux envelope FILE --binary A B --at AT [--json OUT]'
		help_word:   true
		arguments:   [file_argument('The flowsheet, with its model')]
		flags:       [
			cmdline.Flag{
				name:        'stream'
				description: "The stream, if not the file's one feed"
				takes_value: true
				value_name:  'NAME'
			},
			cmdline.Flag{
				name:        'binary'
				description: "Two of the file's compounds, by name"
				takes_value: true
				value_name:  'A B'
				values:      2
				needs:       'two compounds'
			},
			cmdline.Flag{
				name:        'at'
				description: "The diagram's temperature, '300 K', or pressure, '1 atm'"
				takes_value: true
				value_name:  'AT'
			},
			report_flag('json', 'Write its points as JSON (docs/report-format.md)'),
		]
		examples:    [
			'reflux envelope plant.toml',
			'reflux envelope plant.toml --stream product --json envelope.json',
			"reflux envelope plant.toml --binary acetone water --at '1 atm'",
		]
		sections:    [
			cmdline.Section{
				title: 'Exit status'
				text:  "0 when it was drawn, 1 when the file or the model failed or the JSON could
not be written, and 2 when the command is wrong, a stream or a compound the
file doesn't have among them."
			},
		]
	}
}
