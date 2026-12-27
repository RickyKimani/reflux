reflux @VERSION@, the command line
@RULE@

A steady-state chemical process simulator. There is nothing to install: unpack
this folder where you like, and keep it together, since the program reads its
component data from the data folder beside it.

Open a terminal in this folder, and solve an example:

    @PROGRAM@ solve examples@SEP@first-flash.toml

Each example is explained at the top of its file, and examples@SEP@README.md
lists them, the easiest first. Most have a lesson to read as well, a PDF at
@LESSONS@

Some other things to try:

    @PROGRAM@ --help
    @PROGRAM@ water T=450degC P=40bar
    @PROGRAM@ solve examples@SEP@depropanizer.toml --json results.json
    @PROGRAM@ envelope examples@SEP@dry-gas.toml

@PATH@
Your own component files can go in a folder of their own, which a flowsheet
names, or you can point REFLUX_DATA at another copy of the data folder.

The documents, the application and the Python package:
https://github.com/RickyKimani/reflux

LICENSE is reflux's licence. The component data have their own, in
data@SEP@vendor@SEP@chemsep and data@SEP@parameters, and NOTICES.txt has those of what
is built into the program.
