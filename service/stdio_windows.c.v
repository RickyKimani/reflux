module service

#include <fcntl.h>
#include <io.h>

fn C._setmode(fd int, mode int) int

// binary_stdio stops Windows' C runtime turning CRLF into LF on stdin, which
// would break LSP's Content-Length framing (step 1, probed: "x\r\ny\n" read
// as 4 bytes in text mode, 5 in binary). stdout is set too, so nothing
// written is ever changed either.
fn binary_stdio() {
	C._setmode(0, C._O_BINARY)
	C._setmode(1, C._O_BINARY)
}
