module cmdline

pub enum DiagnosticKind {
	error
	warning
	info
}

pub struct Diagnostic {
pub:
	kind    DiagnosticKind
	source  string // whose it is, `reflux solve`, before the message
	message string
	hint    string
	usage   string // a line for each form
}

// render is the diagnostic as text, and writes it nowhere. Its kind is a
// word as well as a colour, so it reads the same copied into an editor; an
// error with a source needs none without colour, `reflux solve: ...`, as
// every Unix program's.
pub fn (d Diagnostic) render(style Style) string {
	mut output := '${d.head(style)} ${d.message}\n'
	if d.hint != '' {
		output += '${style.muted('Hint:')} ${d.hint}\n'
	}
	for i, form in d.usage.split('\n') {
		if form != '' {
			label := if i == 0 { style.muted('Usage:') } else { ' '.repeat('Usage:'.len) }
			output += '${label} ${highlight(form, true, style)}\n'
		}
	}
	return output
}

fn (d Diagnostic) head(style Style) string {
	if d.source == '' {
		return style.label(d.kind)
	}
	if style.terminal.color {
		return '${style.label(d.kind)} ${d.source}:'
	}
	return if d.kind == .error { '${d.source}:' } else { '${d.source}: ${d.kind}:' }
}
