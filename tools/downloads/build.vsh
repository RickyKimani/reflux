#!/usr/bin/env -S v

// build.vsh builds what the downloads hold (M15 steps 11 and 12): the command
// line, into dist/build/, and the Python package's library, where
// tools/python.vsh puts it. pack.py then makes the downloads of them.
//
//     v run tools/downloads/build.vsh
//
// Both are gcc's -prod, with a·b + c never fused, so that a flowsheet solved by
// one and by the other has the same digits. For Linux's downloads it's run inside
// PyPA's manylinux_2_28 image (D15; ci.yml's `downloads` job names it), whose
// glibc is old enough for the distributions in use.

chdir(dir(dir(dir(real_path(@FILE)))))!
out := join_path('dist', 'build')
mkdir_all(out)!
mut line := ['v', '-cc', 'gcc', '-nocache', '-W', '-cflags', '-ffp-contract=off', '-prod']
$if windows {
	// libgcc is linked in, so the program loads nothing but Windows' own DLLs.
	line << ['-cflags', '-static-libgcc']
}
line << ['-o', join_path(out, 'reflux'), '.']
library := ['v', 'run', join_path('tools', 'python.vsh'), 'build']
// The two at once, their output going where this script's does: neither reads
// what the other writes.
v := find_abs_path_of_executable('v')!
mut builds := [new_process(v), new_process(v)]
for i, cmd in [line, library] {
	println('> ${cmd.join(' ')}')
	builds[i].set_args(cmd[1..])
	builds[i].run()
}
mut failed := false
for i, what in ['the command line', 'the library'] {
	builds[i].wait()
	if builds[i].code != 0 {
		eprintln('${what}: FAILED (exit ${builds[i].code})')
		failed = true
	}
	builds[i].close()
}
if failed {
	exit(1)
}
println('built ${out} and python/reflux/_lib')
