# The lessons

A write-up for an example: `first-flash.pdf` goes with
[`first-flash.toml`](../first-flash.toml). [The examples' page](../README.md) lists
them, the easiest first.

The folder beside each PDF is what it's made from: `lesson.typ`, the text, in
[Typst](https://typst.app); `lesson.mjs`, the changes a reader is asked to try and the
steps as a program can do them; and `img/`, the pictures. `lesson.typ` here is the look
they share.

No answer of reflux's is typed. Each is read from a report that reflux writes when the
lesson is made. What a sentence claims of one, "about half the water boils" say, is held to it
too, by a `sure` near the top of `lesson.typ`, and so is each thing the lesson says reflux
refuses, by `refused` in `lesson.mjs`. If reflux's answer moves, the lesson isn't made until
its words are put right.

## Changing one

You need [Node](https://nodejs.org), [Typst](https://github.com/typst/typst/releases/tag/v0.15.1)
0.15.1 and a reflux. From the repository's folder:

```bash
(cd ui && pnpm install)
REFLUX_EXE=path/to/reflux node tools/lessons/make.mjs first-flash
```

That solves the lesson's flowsheets and writes its PDF again. Commit the PDF with the
text, since CI compares the two. With `--steps`, it also does the lesson's steps in the
application's window, and with `--pictures` it takes the pictures again. The top of
`make.mjs` says more.
