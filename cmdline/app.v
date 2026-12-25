module cmdline

// App combines a command tree with handlers. It is the framework boundary
// used by an application's main function; it does not terminate the process.
pub struct App {
pub:
	root     Command
	commands []RegisteredCommand
	version  string
}

// run parses a command line and runs its command. Help and the version it
// returns as text, without writing to a stream: the application prints them.
// A command line that doesn't fit the tree, or that its command refuses, is
// a ParseError; any other error is the command's failure.
pub fn (app App) run(args []string, style Style) !Outcome {
	app.validate()!
	if args.len == 0 || wants_help(app.root, args) {
		return Outcome{
			kind: .help
			text: app.help(args, style)!
		}
	}
	invocation := parse(app.root, args)!
	if invocation.command == ['version'] {
		return Outcome{
			kind: .version
			text: app.version
		}
	}
	return Outcome{
		kind: .executed
		code: dispatch(invocation, app.commands)!
	}
}
