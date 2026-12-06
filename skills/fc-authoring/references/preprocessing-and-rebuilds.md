# Preprocessing and rebuilds — put the mess in preprocessing

Real source data is messy. Files arrive with dates, vendor names and sample counts in their names.
New deliveries replace old ones, columns drift, and sometimes two vendors deliver the same kind of
data. This file covers **where that variability belongs**: in the preprocessing step that runs
**before** `build_archive`. It must never reach the config, the protocols or the deployment
descriptors.

## The rule

> **The FC definition is static. Preprocessing absorbs the variability.**

The **FC definition** is the config, the parsers, the protocols, `main.json`, `manifest.json` and
`deploy/deployments.yml`. It is versioned in git, and it describes a **stable** set of inputs: fixed
file names, fixed column names and fixed paths. A new data delivery changes the **data**. It does
not change the definition.

That gives three hard constraints:

1. **A build never edits JSON or YAML.** No script rewrites a parser's `file`, a manifest's
   `data_dir`, or a deployment's archive path to point at this week's delivery.
2. **A build never touches git.** Building or rebuilding an archive must leave the working tree
   clean. If a rebuild needs a commit, the variability is in the wrong place.
3. **Config changes are deliberate.** Change the config when the **data model** changes (a new
   collection, a new source table, a new grain). Don't change it because a file got renamed.

## What preprocessing does

Preprocessing is the scripts that fetch and prepare the source files before the build. By
convention they live in `_preprocess/` and are chained by one entry-point script. They:

- **Select the input.** Pick the file to use by a **rule** where you can (the newest by the date in
  its name, the one matching a pattern). A static path or URL in a preprocessing script is
  acceptable when no rule fits. When a vendor delivers a new file, editing a preprocessing script
  is expected; editing the config is not.
- **Normalize to stable names.** Copy or rename each selected file to the fixed name the config
  reads (`ihc.xlsx`, `guardant_response.csv`, `genes.tsv`), and normalize its columns and values
  if needed (dedup, reshape, recode). Whatever the source looked like, the build sees the same
  shape every time.
- **Record provenance as data.** Write down **what was selected** (the original file name, the
  release or data-cut date) somewhere the build reads, so it becomes a collection. Users then see
  where a number came from **in the product**, and nobody has to dig through a commit history for
  it. A simple pattern is a `<stable_name>.source.txt` sidecar per file. Preprocessing then adds a
  `Source File` column, and a parser turns it into a collection that apps can show.
- **Keep superseded inputs listed.** When a delivery is replaced, leave the old file name in a
  comment in the download script. That keeps the history readable without making it part of the
  build.

## Declare it as extractors

List the preprocessing scripts as **extractors** in the manifest (`extractors.md`), and
`build_archive` runs them before it loads data: one command rebuilds from the source, and a
forgotten download can no longer turn into a build from stale files. Each script gets `data_dir`
as its argument, so it never hard-codes where the data lives. Pass `extractors=false` to rebuild
from the files already in place.

## Why it pays off

- **Rebuilds are cheap and safe.** A rebuild is `download → prepare → build_archive`, with no
  decisions and no diff. Anyone (or a scheduled job) can run it.
- **The schema becomes portable.** Because the config describes stable, normalized inputs, the same
  FC can be pointed at a **different source** (a new site, a new vendor, a public vs a private copy
  of the same schema) by writing a new preprocessing step. The config, protocols and apps are
  reused unchanged (`manifest.md` → "One repo, many instances"). The mess of each source stays in
  that source's preprocessing.
- **Review stays honest.** A diff to the config or protocols always means a real change to the data
  model or the apps, never a data refresh.

## Layout

```
fc-example/
  _preprocess/
    download_data.sh        # fetch the sources (static URLs/paths, or selection by rule)
    prepare_data.sh         # sets up the environment (e.g. a venv keyed on requirements.txt), runs prepare_data.py
    prepare_data.py         # normalize: stable names, cleaned/reshaped tables, provenance columns
    requirements.txt        # pinned deps for prepare_data.py
  _shell_scripts/
    download_and_prepare_data.sh   # the single entry point: download, then prepare
    build_archive.sh               # build_archive manifest=manifest.json
    run_server.sh                  # run_server manifest=manifest.json
    transfer_archive.sh            # deliberate push of a QC'd archive to its bucket
```

- Prepared data goes **outside the repo** (or into a gitignored folder), at the paths the manifest's
  `data_dir` and the config already name (`SKILL.md` → Guardrails: data is never committed).
- Code preprocesses **data**, never collateral. Don't write scripts that generate `config/`,
  protocol, `main.json` or manifest JSON: author that JSON directly so it's visible and
  versioned. A generator is a second copy of the same decisions, and re-running it
  overwrites later hand edits.
- Keep a heavy step in the language it's written in. A Python or R prep script is fine; give it a
  thin bash wrapper so the whole chain still has one shell entry point. Don't port it to bash.
- Preprocessing runs **once per data refresh**, not on every build. It is not part of the
  `compile → build → serve` loop (`dev-loop.md`).

## Archives: a stable name, with history on the side

The same rule applies to the archive. Deployments read a **stable** archive key
(`<bucket>/<fc>-data/archive.zip`, or `archive.ser` before an FC moves to Parquet), so serving a new build
never needs a config or deployment edit.
History is kept **next to** the stable archive, not by renaming it:

- `legacy_archive=true` on the **production** `build_archive.sh` makes the engine also write a
  permanent copy named `archive.zip.<uuid>.<server-version>`. The canonical `archive.zip` is still
  written as usual.
- `transfer_archive.sh` uploads both: the canonical `archive.zip`, which replaces the served one,
  and the UUID copy, which is retained. Any past build can then be retrieved by its UUID.
- Every build that may be transferred writes the UUID copy. Leave `legacy_archive` off only for throwaway
  local builds that are never transferred.
- Keep the **build → QC → transfer** split. Running `transfer_archive.sh` is the developer's
  explicit "this archive is good enough to serve". Don't fold it into the build script. A test
  build must never overwrite what production serves.

### Engine upgrades and archive compatibility

- A newer engine reads archives built by older engines. Upgrading the jar never requires a rebuild.
- An older engine can't always read an archive built by a newer one: a release can add storage
  classes the older jar doesn't have. To serve an FC on an older jar, serve an archive
  built by that jar: rebuild with it, or point at a UUID copy built under that version (the
  `<server-version>` in the copy's name says which).
- Upgrade in this order: deploy the new jar to every instance that serves the FC, then build and
  transfer archives with it. An archive built by the new jar and transferred first breaks instances
  still on the old jar.

## Archive formats: `.ser` and Parquet

The **Parquet archive** (`archive.zip`) is the format to use: build new FCs with it and convert existing
ones (below). The engine also loads `archive.ser` (Java serialization), so an archive that isn't rebuilt
keeps working.

A Parquet archive is one zip: the data model as plain Parquet tables, plus a `manifest.json` that
describes them. It holds the same data model as the `.ser`, lossless.

- **Build one** by naming the archive with a `.zip` extension: `build_archive archive=<path>.zip`
  writes a Parquet archive, and any other name writes `.ser`. Moving an FC to Parquet is just a change
  of extension in its scripts and deployment (`archive.ser` → `archive.zip`). `legacy_archive=true`
  keeps its UUID copies the same way (`archive.zip.<uuid>.<server-version>`).
- **Serve or load one** with `archive=<path>.zip`. The engine recognizes a Parquet archive (a zip
  with `manifest.json` at its root) and otherwise reads `.ser`. `entity_archives` and
  `collection_archives` accept either format.
- **Read it outside the engine.** The tables are ordinary Parquet, so pyarrow, R `arrow` or DuckDB
  open them directly. No Flux engine is needed.

### Converting an FC to Parquet

- **Change every archive path, in every place it appears:** the production and dev build scripts, the
  run scripts, `transfer_archive.sh` and `deploy/deployments.yml`. In `transfer_archive.sh` that
  includes the glob that finds the UUID copy (`archive.ser.*` → `archive.zip.*`); a missed glob doesn't
  fail, the UUID copies just stop being uploaded.
- **Check every `archive:` line in `deployments.yml`.** One repo can deploy more than one archive (a
  second product built from its own config, with its own build, run and transfer scripts). Convert
  each live one. A deployment that serves a frozen archive, one that is never rebuilt, can stay on
  `.ser`.
- **Transfer before you deploy.** Build, QC and transfer the `.zip` first: a deployment pointed at
  `archive.zip` before that key exists in the bucket has nothing to load. The old `archive.ser` stays
  in the bucket, so rolling back is reverting the `deployments.yml` change.
- **Converting without a rebuild.** Nothing has to be converted: old `.ser` archives keep loading, and
  the next build writes `.zip`. When an FC can't be rebuilt soon (slow builds, source data not at
  hand), convert its current archive instead. Load it with an empty transformer list and write the
  result as `.zip`; the data and the archive's UUID are unchanged:

  ```bash
  echo '[]' > "$HOME/no_transformers.json"
  java -Xmx<heap> -jar fc_csv_server.jar archive=<path>/archive.ser \
       transformers="$HOME/no_transformers.json" transformed_archive=<path>/archive.zip die=true
  ```

  Pass no `manifest=` here: with one, the engine builds from the config instead of converting. QC the
  `.zip` like any new build (`run_server` with its tests) before transferring it.

## Anti-patterns

| Smell | Fix |
|---|---|
| A script `sed`s a file name or date into a parser or the manifest before each build | Rename the file to a stable name in preprocessing |
| A new data delivery needs a commit to the config | Move the selection into `_preprocess/` |
| The source file name or data date only exists in a commit message | Record it as a collection (a `.source.txt` sidecar → `Source File` column) |
| One parser per delivery (`..._v1`, `..._v2`) | Normalize every delivery to one stable file; keep the history in preprocessing comments |
| A dated archive file name in `deployments.yml` | Stable `archive.zip`; history through `legacy_archive` UUID copies |
| Build and upload to the served key in one step | Build, QC (`run_server` + tests), then `transfer_archive.sh` |

That completes the build path. Return to `SKILL.md` for the reading order and golden rules.
