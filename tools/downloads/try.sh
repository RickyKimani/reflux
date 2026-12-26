#!/bin/sh
# try.sh DOWNLOADS FLOWSHEETS: the Linux downloads on a machine with nothing else
# (M15's criteria 8 and 9): no V, no compiler, no repository. DOWNLOADS holds the
# .tar.gz and the wheel, FLOWSHEETS is testdata/flowsheets, and try.py is beside
# this script. $PYTHON is the Python to make an environment with (python3 unless
# set; reflux needs 3.11). It writes only into a new temporary folder, and pip
# fetches NumPy, as anyone's install does.
set -eu
downloads=$(cd "$1" && pwd); flowsheets=$(cd "$2" && pwd); here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
. /etc/os-release
echo "$PRETTY_NAME, glibc $(ldd --version | sed -n '1s/.* //p')"
for tool in v gcc cc clang tcc; do
  if command -v $tool > /dev/null; then echo "this machine has $tool, so it shows nothing"; exit 1; fi
done
unset REFLUX_DATA REFLUX_LIB PYTHONPATH

# The command line: unpacked, and run with no variable set.
cd "$work"
tar -xzf "$downloads"/reflux-*-linux-x64.tar.gz
cd reflux-*-linux-x64
cp "$flowsheets/reference.toml" .
./reflux solve reference.toml --json "$work/reference.json" > "$work/out.txt"
head -n 3 "$work/out.txt"
n=0
for f in examples/*.toml; do
  ./reflux solve "$f" > "$work/out.txt" 2>&1 || { cat "$work/out.txt"; echo "$f isn't solved"; exit 1; }
  n=$((n + 1))
done
echo "the command line solved the reference flowsheet and all $n examples"
# From another folder, through a link, as README.txt says to.
mkdir "$work/bin"
ln -s "$PWD/reflux" "$work/bin/reflux"
cd /
PATH="$work/bin:$PATH" reflux water T=450degC P=40bar > /dev/null
echo "and runs by a link from another folder"
# Without its folder it says what it's missing.
cp "$work"/reflux-*-linux-x64/reflux "$work/alone"
if "$work/alone" solve "$flowsheets/reference.toml" 2> "$work/why.txt" > /dev/null; then
  echo "it solved with no data: the source tree is here, so this shows nothing"; exit 1
fi
grep -q "data isn't beside it" "$work/why.txt" || { cat "$work/why.txt"; exit 1; }

# The wheel, in an environment of its own.
"${PYTHON:-python3}" -m venv "$work/venv"
"$work/venv/bin/pip" install --quiet --disable-pip-version-check --only-binary :all: "$downloads"/reflux_sim-*manylinux*.whl
cd "$work"
cp "$flowsheets/reference.toml" .
"$work/venv/bin/python" "$here/try.py" reference.toml reference.json
cd /
rm -r "$work"
