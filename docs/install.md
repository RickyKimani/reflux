# Installing reflux

There are three ways to use reflux, and each is a download of its own from
[the latest release](https://github.com/RickyKimani/reflux/releases/latest). You
need only the one you want: each has reflux and its component data inside.

| You want | Windows 10 and 11 | Linux |
|---|---|---|
| The application: draw a flowsheet and solve it | `reflux_VERSION_x64-setup.exe` | `reflux_VERSION_amd64.deb` or the `.AppImage` |
| The command line: solve files in a terminal or a script | `reflux-VERSION-windows-x64.zip` | `reflux-VERSION-linux-x64.tar.gz` |
| Python: reflux from your own programs and notebooks | `pip install reflux-sim` | `pip install reflux-sim` |

All are for 64-bit processors. [ui.md](ui.md#installing) has the application's
installers, and [python.md](python.md#installing) the Python package.

## The command line

There's nothing to install. Unpack the folder where you like and run the program in
it. On Windows, from a terminal in the unpacked folder:

```powershell
.\reflux.exe solve examples\first-flash.toml
```

On Linux:

```bash
./reflux solve examples/first-flash.toml
```

`README.txt` in the folder has more to try. The examples begin with an explanation
each, and most have [a lesson](../examples/README.md) as well.

- **Keep the folder together.** The program reads its component data from the
  `data` folder beside it, and says so if that's missing.
- **To run it from any folder** on Windows, add the unpacked folder to your PATH. On
  Linux, link the program into a folder on it:

  ```bash
  ln -s "$PWD/reflux" ~/.local/bin/reflux
  ```

- **Windows asks before the first run.** The program isn't signed, so SmartScreen
  may stop it: **More info**, then **Run anyway**.
- **With Smart App Control on, Windows may refuse it,** and offers no way past. That's a
  setting of newer Windows 11 installations, which blocks unsigned programs it doesn't
  know. The application and the Python package's library aren't signed either.
- **On Linux it needs glibc 2.28 or later** and nothing else. It's tried on
  Debian 12 and Ubuntu 22.04.
- **To update,** unpack the new version and delete the old folder. Nothing is kept
  anywhere else.

## Using other data

reflux looks for its component data in three places, and takes the first it finds:

1. the folder the `REFLUX_DATA` variable names;
2. the `data` folder beside the program, or inside the Python package;
3. the source tree it was built from.

To add compounds of your own there's no need for any of that: a flowsheet can name
a folder of them ([data-format.md](data-format.md#your-own-components)).

## From the source

[Development](../README.md#development) in the README has what building needs.
