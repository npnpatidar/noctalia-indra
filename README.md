# noctalia-indra

Noctalia plugin source for **Indra OCR**, a bar widget that screenshots the
screen, runs [`indra-ocr`](https://pypi.org/project/indra-ocr/), and copies the
recognized text to the clipboard.

```
catalog.toml       # source catalog entry
indra-ocr/         # the plugin
  plugin.toml
  widget.luau
  lib/indra.luau   # testable command/text helpers
  translations/
  tests/
```

## Install

Add this repository as a local Noctalia plugin source and enable the plugin:

```sh
noctalia msg plugins source add indra-ocr path ~/Data/repository/noctalia-indra
noctalia msg plugins enable naresh/indra-ocr
```

Then add **Indra OCR** from **Settings → Bar → Add widget**.

See [`indra-ocr/README.md`](indra-ocr/README.md) for settings, IPC, and local
development instructions.

## Requirements

- Noctalia 5.4+
- `indra-ocr`
- `grim`

## Tests

```sh
cd indra-ocr
./tests/run.sh
```
