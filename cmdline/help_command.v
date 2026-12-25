module cmdline

// wants_help is whether args ask for help: --help or -h anywhere before
// `--`, or the word help where a command is expected, as in `reflux help
// solve` or `reflux kinetics help`. Past a command that takes arguments,
// help is an argument like any other, but straight after one with a
// help_word, `reflux water help`.
pub fn wants_help(root Command, args []string) bool {
	mut command := root
	mut in_group := root.commands.len > 0
	mut help_next := false
	for token in args {
		if token == '--' {
			return false
		}
		if token == '--help' || token == '-h' {
			return true
		}
		if token == 'help' && (in_group || help_next) {
			return true
		}
		help_next = false
		if !in_group {
			continue
		}
		index := command_index(command.commands, token)
		if index < 0 {
			// Not a command: App.help says so, if a --help follows.
			in_group = false
			continue
		}
		command = command.commands[index]
		in_group = command.commands.len > 0
		help_next = command.help_word
	}
	return false
}

// help renders the help a help request asks for. It doesn't call parse,
// because help must work without a command's required arguments: it follows
// the commands the request names, and stops at the first word that isn't
// one, where a command takes arguments. Where it expects a command, a word
// that isn't one is an error, with the commands it is near.
pub fn (app App) help(args []string, style Style) !string {
	app.validate()!
	mut command := app.root
	mut path := []string{}
	mut skipped_help := false
	for token in args {
		if token.starts_with('-') || command.commands.len == 0 {
			break
		}
		// The first help is the request; a second is the command, for help on
		// help.
		if token == 'help' && !skipped_help {
			skipped_help = true
			continue
		}
		index := command_index(command.commands, token)
		if index < 0 {
			return no_command(app.root, path, command, token)
		}
		command = command.commands[index]
		path << command.name
	}
	return render_help(command, style)
}
