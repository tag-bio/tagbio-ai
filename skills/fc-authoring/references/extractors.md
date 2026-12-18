# Extractors — fetching and preparing the source files

An **extractor** is a command the build runs **before it loads data**: a script that fetches a
delivery and prepares the files the config reads. It is the declared form of the preprocessing
step (`preprocessing-and-rebuilds.md`).

## What extractors are for

Use an extractor for any step that has to happen to the source files before the config can read them:

- **Getting data:** pulling a delivery from a bucket, an SFTP drop, an API or a shared folder, or
  pulling from another deployed data product. A step that only fetches is a **puller**: the way a
  flat-file input reaches the build instead of a file someone placed by hand.
- **Formatting data:** unpacking an archive, converting a spreadsheet or a vendor format to CSV,
  subsetting a large file to what the product needs, normalizing names, or running an analysis
  pipeline whose result is a table the product serves.
- **Declaring the outputs the config reads:** each extractor lists the files it writes for the
  tables (`outputs`, below), named exactly as the config's tables name them. The build checks they
  exist, so the contract between preprocessing and config is written down, not remembered.

What they're usually **not** for:

- **SQL queries.** A SQL-backed table already is the extraction: its query loads straight into the
  data model, so the archive holds the only copy of the database's data. An extractor that exports
  query results to files also works, but adds a step and leaves a copy that can be sensitive or go
  stale. Use one when the joins and transforms are easier in R or Python than in SQL: select the raw
  tables, then shape them in the script.
- **Computing from the loaded data.** A new collection derived from what the product already holds is
  a **transformer** (`transformers.md`), which runs after the load.

Together with transformers they give the build three stages, **ETLT**: extractors fetch and prepare
(**ET**), the config loads (**L**), transformers compute new collections after the load (**T**). Both
are optional; an FC that reads files already in place needs neither.

## Why declare them

Extractors are the scripts you would write anyway. Listing them in the manifest is what changes
things:

- **Nothing to discover or remember.** The build runs them, in order, every time. A new developer,
  a pipeline or an AI agent doesn't need to know which ad-hoc scripts to run, in what order, or when.
- **One command builds the product.** `build_archive` fetches, prepares, loads and transforms (and
  tests, with `run_tests=`). A CI pipeline needs no product-specific steps.
- **Standard behaviour.** Every extractor gets `data_dir` the same way, logs the same way and fails
  the build the same way, with its name.
- **Testable.** Declared outputs are checked after each step, and a build that runs tests runs them on
  the data the extractors produced, so a broken delivery or a changed format stops the build instead
  of reaching the served product.
- **Reproducible.** The scripts live in the repo beside the config they feed, and the archive is
  built from what they produced.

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
  the HALF summary (not the exit summary). The command and everything the script prints (stdout and stderr) are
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

A few habits keep extractors honest:

- **Fresh timestamps.** `tar -x`, `cp -p` and `rsync -a` keep each file's original modification time, so a
  declared output written this run looks unchanged and gets the WARN. Use `tar -xm`, plain `cp`, or `touch`
  the outputs.
- **Skip an expensive step only when nothing it reads changed.** Keep a fingerprint (a checksum) of
  everything the step reads (its code, its inputs, the definitions it uses) next to its outputs, and skip
  when it matches. When anything changed, redo the whole step rather than part of it, so outputs made from
  new data never mix with outputs made from old data.
- **Write data, plus any QC report people review.** An extractor's outputs are the files tables read. A
  report someone checks (row and subject counts against the previous delivery, attrition, per-layer
  coverage) goes to a file next to the data. The script's printed output is DETAIL, so it isn't in a build
  log below `verbosity=3`; don't rely on it.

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
