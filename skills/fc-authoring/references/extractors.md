# Extractors — fetching and preparing the source files

An **extractor** is a command the build runs **before it loads data**: a script that fetches a
delivery and prepares the files the config reads. It is the declared form of the preprocessing
step (`preprocessing-and-rebuilds.md`). Instead of scripts someone must remember to run before
`build_archive`, the manifest lists them and the build runs them.

Together with transformers they give the build three stages, **ETLT**: extractors fetch and
prepare (**ET**), the config loads (**L**), transformers compute new collections after the load
(**T**, `transformers.md`). Both are optional; an FC that reads files already in place needs
neither. A SQL-backed table needs no extractor: its query already is the extraction.

Extractors, `extractors=` and `transformers=false` need engine 2.106.0 or later.

## Declaring extractors

The manifest's `data_model.extractors` names a JSON list, the same shape as `transformers.json`:

```json
// config/extractors.json
[
  // fetch the newest delivery into a staging folder
  { "name": "assay_fetch", "command": "bash _preprocess/fetch_assay.sh" },
  // normalize it into the files the config reads
  { "name": "assay_prep",  "command": "Rscript _preprocess/prep_assay.R",
    "outputs": ["assay_by_subject.csv", "assay_by_visit.csv"] }
]
```

- **`name`**, **`command`** — required. The command runs from the repo root and is split on spaces
  (no shell features; put pipes and redirects inside the script).
- **`outputs`** — optional: the files this step writes **that tables read**, relative to
  `data_dir` exactly like a table's `"table"` path. Staging files stay undeclared.
- Extractors run **in list order**, so a fetch step comes before the step that prepares its files.
- `mute_stdout` / `mute_stderr` work as for transformers.
- **Logging:** each extractor's start and finish are INFO (shown on the console); the finish line,
  with its time and how many declared outputs are present and were rewritten this run, is repeated in
  the HALF and POST summaries. The command and everything the script prints (stdout and stderr) are
  DETAIL, in the build log file at `verbosity=3`; a non-zero exit code, not stderr, is a failure, and
  the error carries the script's output. A declared output the run left unchanged is a WARN.

## What the script receives

The engine appends one argument: the **absolute path of `data_dir`**. Write the outputs under it
instead of hard-coding where the data lives, so the same script works in any checkout layout:

```bash
#!/bin/bash
set -euo pipefail
DATA_DIR="$1"
mkdir -p "$DATA_DIR"
cp staging/assay.csv "$DATA_DIR/assay_by_visit.csv"
```

Fail loudly (`set -euo pipefail`, `stop()` in R): a non-zero exit fails the build with the
extractor's name.

## When they run

- **`build_archive`** runs every extractor, in order, then loads the config. `run_server` (which
  loads an archive) and `compile` never run them.
- After each extractor, every declared output must exist. If one is missing, the build stops with
  `Extractor '<name>' finished without writing '<file>'`, before anything reads it.
- **`extractors=false`** on the command line skips them and reuses the files already in `data_dir`,
  for a rebuild after a config, parser or transformer change. Declared outputs are still checked: a
  missing one fails with the extractor that produces it, instead of a bare file-not-found.
- **`extractors=<file>`** replaces the manifest's list for one build, as `transformers=<file>` does.
- The build log records each run (command, `data_dir`, duration), or that extractors were skipped.

## Example (clinic — shipped and runnable)

The example FC ships a working extractor. Lab results arrive as dated deliveries in
`deliveries/` (`labs_2026-10-31.csv`, `labs_2026-11-30.csv`). `_preprocess/fetch_labs.sh`
picks the newest by the date in its name and copies it to `data/labs.csv` under the `data_dir`
it is given, the stable name `config.json`'s labs table reads. It is registered in
`config/extractors.json` with `"outputs": ["data/labs.csv"]` and wired via
`data_model.extractors` in `manifest.json`; `data/labs.csv` itself is gitignored, so a fresh
checkout gets it from the build. A new delivery is a new file in `deliveries/`, and the next
build picks it up with no change to the config.

## Rules that still apply

Everything in `preprocessing-and-rebuilds.md` holds: select inputs by rule, normalize to **stable
file names**, record provenance as data (a `Source File` column), and never edit JSON or touch git
during a build. Extractors change who runs the scripts, not what they should do.
