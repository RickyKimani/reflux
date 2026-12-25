module cmdline

import math
import strings

// Invocation is the result of parsing one command line. It contains no
// application-specific values or side effects.
pub struct Invocation {
pub:
	command []string // its path below the root, by its canonical names
	name    string   // the command as typed, `reflux kinetics check`
	usage   string   // the command's, for refuse
pub mut:
	arguments []string
	values    map[string][]string // each flag's values, by its long name
	switches  map[string]bool
}

// argument is the i-th positional argument, or '' if there are fewer.
pub fn (i Invocation) argument(index int) string {
	return i.arguments[index] or { '' }
}

// value is a flag's only value, or its first, or '' if it wasn't given.
pub fn (i Invocation) value(flag string) string {
	return i.values[flag][0] or { '' }
}

// refuse is the error for a command line that fits the tree and still can't
// be run, such as two options that exclude each other: a wrong command, as
// one the parser refuses is.
pub fn (i Invocation) refuse(message string) IError {
	return ParseError{
		message: message
		command: i.name
		usage:   i.usage
	}
}

// parse parses a command line against the command tree: its commands first,
// then the last command's flags and positional arguments, in any order. A
// flag is --name or -alias, and its value follows it or an `=`. After `--`
// everything is positional, and so is a negative number, -1 or -.5, and a
// lone `-`. It returns data or a ParseError, and prints and opens nothing.
pub fn parse(app Command, args []string) !Invocation {
	mut command := app
	mut command_path := []string{}
	mut index := 0
	for command.commands.len > 0 {
		if index >= args.len {
			names := command.commands.map(it.name)
			return ParseError{
				message: 'it needs a command: ${listed(names, 'or')}'
				command: typed(app, command_path)
				usage:   command.usage
			}
		}
		token := args[index]
		child := command_index(command.commands, token)
		if child < 0 {
			return no_command(app, command_path, command, token)
		}
		command = command.commands[child]
		command_path << command.name
		index++
	}

	mut invocation := Invocation{
		command: command_path
		name:    typed(app, command_path)
		usage:   command.usage
	}
	mut positional := []string{}
	mut end_of_options := false
	for index < args.len {
		token := args[index]
		index++
		if end_of_options || !is_option(token) {
			positional << token
			continue
		}
		if token == '--' {
			end_of_options = true
			continue
		}
		flag := find_flag(command.flags, token) or {
			return invocation.refuse(no_flag(app, command, token))
		}
		long := '--${flag.name}'
		inline := token.contains('=')
		if flag.name in invocation.values || invocation.switches[flag.name] {
			return invocation.refuse('${long} is given twice')
		}
		if !flag.takes_value {
			if inline {
				return invocation.refuse('${long} does not take a value')
			}
			invocation.switches[flag.name] = true
			continue
		}
		if inline {
			if flag.values > 1 {
				return invocation.refuse('${long} needs ${flag.needed()}, each after a space')
			}
			invocation.values[flag.name] = [token.all_after_first('=')]
			continue
		}
		mut values := []string{}
		for _ in 0 .. flag.values {
			// A flag after a flag is a value forgotten, not a value.
			if index >= args.len || is_option(args[index]) {
				return invocation.refuse('${long} needs ${flag.needed()}')
			}
			values << args[index]
			index++
		}
		invocation.values[flag.name] = values
	}

	// An empty argument is a missing one: a script's variable that wasn't set.
	for i, argument in command.arguments {
		if argument.required && (positional[i] or { '' }) == '' {
			return invocation.refuse('it needs ${argument.needed()}')
		}
	}
	if positional.len > command.arguments.len
		&& (command.arguments.len == 0 || !command.arguments.last().variadic) {
		return invocation.refuse(too_many(command.arguments, positional))
	}
	invocation.arguments = positional
	return invocation
}

// typed is a command as it's typed, the program and its commands: `reflux
// kinetics check`.
fn typed(root Command, path []string) string {
	mut words := [root.name]
	words << path
	return words.join(' ')
}

// too_many says what a command takes, given more than that.
fn too_many(arguments []Argument, given []string) string {
	if arguments.len == 0 {
		return 'it takes no arguments, not ${given.join(' ')}'
	}
	last := arguments.last()
	if last.noun != '' {
		return 'one ${last.noun} at a time, not ${given[arguments.len - 1]} and ${given[arguments.len]}'
	}
	return 'it takes ${listed(arguments.map(it.name), 'and')}, not ${given.join(' ')}'
}

// listed is `a`, `a or b`, `a, b or c`.
fn listed(names []string, last string) string {
	if names.len < 2 {
		return names.join('')
	}
	return '${names[..names.len - 1].join(', ')} ${last} ${names.last()}'
}

// no_command is a word where a command was expected that names none.
fn no_command(root Command, path []string, group Command, token string) IError {
	mut words := path.clone()
	words << 'command'
	return ParseError{
		message: 'no ${words.join(' ')} ${token}${command_suggestion(group.commands, token)}'
		command: typed(root, path)
		usage:   group.usage
	}
}

// no_flag is a flag the command hasn't got: whose it is, if one or two other
// commands have it, `--trace is solve's`, or else the command's own near it.
fn no_flag(root Command, command Command, token string) string {
	name := token.all_before('=')
	owners := flag_owners(root, []string{}, name)
	if owners.len in [1, 2] {
		return '${name} is ${listed(owners.map("${it}'s"), 'and')}'
	}
	return 'no option ${token}${flag_suggestion(command.flags, token)}'
}

// flag_owners is the commands that have a flag, by their paths.
fn flag_owners(command Command, path []string, token string) []string {
	mut owners := []string{}
	if _ := find_flag(command.flags, token) {
		owners << path.join(' ')
	}
	for child in command.commands {
		mut below := path.clone()
		below << child.name
		owners << flag_owners(child, below, token)
	}
	return owners
}

// is_option is whether a token is a flag or `--`, rather than a value.
fn is_option(token string) bool {
	return token.len > 1 && token[0] == `-` && !is_negative_number(token)
}

// find_flag finds the flag a token names, as --name or -alias, with or
// without an `=value`.
fn find_flag(flags []Flag, token string) ?Flag {
	name := token.all_before('=')
	for flag in flags {
		if name == '--${flag.name}' || (flag.alias != '' && name == '-${flag.alias}') {
			return flag
		}
	}
	return none
}

// command_index finds the command a token names exactly, by its name or an
// alias, so that `--run` is not the command `run`.
fn command_index(commands []Command, token string) int {
	for i, child in commands {
		if child.name == token || token in child.aliases {
			return i
		}
	}
	return -1
}

fn normalize_name(name string) string {
	return name.trim_left('-')
}

fn command_suggestion(commands []Command, token string) string {
	mut names := []string{}
	for command in commands {
		names << command.name
		names << command.aliases
	}
	return did_you_mean(token, names)
}

// flag_suggestion compares a flag with the long names only: a one-letter
// flag is one edit from every other, which says nothing.
fn flag_suggestion(flags []Flag, token string) string {
	return did_you_mean(token.all_before('='), flags.map('--${it.name}'))
}

// did_you_mean suggests up to three names within two edits of a token,
// nearest first, case aside: `zzz` is three from `fit`, too far to be a
// slip of the keyboard.
fn did_you_mean(token string, names []string) string {
	mut close := []string{}
	for distance in 0 .. 3 {
		for name in names {
			if name !in close
				&& strings.levenshtein_distance(token.to_lower(), name.to_lower()) == distance {
				close << name
			}
		}
	}
	if close.len == 0 {
		return ''
	}
	return ' (did you mean ${close[..math.min(3, close.len)].join(', ')}?)'
}
