module main

import service

// serve_command is `reflux serve [--lsp]` (M14's D3, D4): the service on
// stdin and stdout until the client says exit or goes away.
fn serve_command(args []string, mut c Console) int {
	mut framing := service.Framing.lines
	for arg in args {
		match arg {
			'--lsp' {
				framing = .lsp
			}
			else {
				c.complain('reflux serve: no option ${arg}${did_you_mean(arg, ['--lsp'])}\n\n${usage}')
				return 2
			}
		}
	}
	return service.serve(
		framing:  framing
		diagnose: true
		makers:   unit_makers()
	)
}
