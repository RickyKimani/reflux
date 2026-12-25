module cmdline

// ParseError is a command line that doesn't fit the command tree, or that
// the command itself refuses (Invocation.refuse): the adapter's exit status
// 2. Its message is what was wrong; the command and its usage are kept apart,
// so that a diagnostic can show each as what it is.
pub struct ParseError {
	Error
pub:
	message string
	command string // the command as typed, `reflux kinetics check`
	usage   string
}

// msg is what was wrong, without whose it is.
pub fn (e ParseError) msg() string {
	return e.message
}

// diagnostic is the error as a diagnostic to render: whose it is, what was
// wrong, the command's usage and where its help is.
pub fn (e ParseError) diagnostic() Diagnostic {
	return Diagnostic{
		kind:    .error
		source:  e.command
		message: e.message
		hint:    '${e.command} --help says more'
		usage:   e.usage
	}
}
