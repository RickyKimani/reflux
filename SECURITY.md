# Security

## Reporting a problem

Please don't open a public issue. Use
[a private report](https://github.com/RickyKimani/reflux/security/advisories/new):
only the maintainers see it until there's a fix. Say what you did, what happened, and
which version it was. A file that shows it helps most.

reflux is looked after in spare time, so an answer may take a few days.

## Which versions are fixed

The [latest release](https://github.com/RickyKimani/reflux/releases/latest). There
are no fixes for older ones.

## What counts

- A flowsheet, or any other file reflux opens, that makes it run a program, or read or
  write a file it shouldn't.
- The application, its installers or the Python package doing something on your
  computer that they don't say they do.

A crash or a wrong answer is an ordinary bug:
[open an issue](https://github.com/RickyKimani/reflux/issues/new/choose).

## What to know

- **The downloads aren't signed,** so Windows warns before it runs them. Take them only
  from [the releases page](https://github.com/RickyKimani/reflux/releases) or PyPI, where
  the package is `reflux-sim`.
- **A Python unit is a program.** Its class runs with your own permissions, so read one
  before you use it.
