# The developer loop — edit, compile, build, serve, test

FC config is **schema-less and typo-tolerant**: a misspelled attribute is usually ignored, not
rejected, so a mistake shows up as a *missing collection* or a *failed protocol* much later. The
antidote is a **tight edit→check loop** with the fastest check that can catch each class of error.
Learn this early and run it constantly; it is the single biggest force-multiplier when authoring
in this format.

## Prerequisites for the loop (local dev)

The commands below and the example `_shell_scripts/*.sh` reference a few things you must have set up
locally. **In a deployed cluster the container provides all of this** (out of scope here); this is
just for running the loop on your own machine:

- **Java 21** on `PATH`.
- **The FC engine jars** (`fc_csv_server.jar` for CSV/TSV, `fc_sql_server.jar` for SQL). The example
  `_shell_scripts/*.sh` default to **`example-clinic-fc/_jars/`** — populate it by running
  `tagbio-ai/setup.sh`. To point at your own build instead, set **`TAGBIO_JARS`** to a jar directory
  (an *optional* override; the default needs no environment variable).
  > **Placeholder — public jar download is arriving shortly.** `setup.sh` is already wired to fetch
  > the jars into `_jars/`; only the public download URL is being finalized. Until it lands, drop
  > `fc_csv_server.jar` + `fc_sql_server.jar` into `example-clinic-fc/_jars/` (or set `TAGBIO_JARS`)
  > by hand. This is a deliberate, tracked placeholder — not a missing or broken feature.
- **The R SDK is located by path (`r_sdk=`).** `run_server`'s **`r_sdk=`** points at the R SDK **repo**
  (`…/tagbio`; `setup.sh` clones it as a sibling of tagbio-ai) — the engine runs the R plugin from it.
  It defaults to a sister `../tagbio/`, but the **explicit path is the reliable form and the one to
  know** — pass `r_sdk=/path/to/tagbio` whenever the default doesn't line up (as in this nested example,
  where the SDKs sit at the workspace root). `TAGBIO_R_UTILS` is just the env-var name we use for this on
  the container / Notebook — a convention, optional here.
- **The Python SDK is located by path (`python_sdk=`), like R.** `run_server`'s **`python_sdk=`** points
  at the Python SDK **repo** (`…/tagbiopy`; `setup.sh` clones it as a sibling) — the engine runs the Python
  plugin with that checkout on its `PYTHONPATH`, so the plugin imports *that* SDK. It defaults to a sister
  `../tagbiopy/`; pass `python_sdk=/path/to/tagbiopy` whenever the default doesn't line up. The
  `connect_tagbio_py` console script must still be installed and on `PATH` (`setup.sh --python`, i.e.
  `pip install …/tagbiopy`) — it is the launcher the engine invokes; a Python plugin fails with
  `Cannot run program "connect_tagbio_py"` otherwise.
- **Plugins run in warm workers (`plugin_workers=`, default `true`).** On an SDK's first plugin run the
  engine starts one long-lived worker for it (`connect_tagbio_worker.R` from `r_sdk`, or
  `connect_tagbio_py --worker`), a child process of the server that loads the SDK and its common libraries
  once. Each later run is a fresh forked child of that worker, so runs stay isolated from each other: their
  own process, working directory, R `tempdir()`, random state and output. Runs fall back to a separate
  process, as before, while the worker starts, after it dies (it is restarted after a pause), and for SDK
  versions without a worker mode. Workers exit with the server. A plugin sees the same attached packages
  and imports as in a separate process; the one difference is that an SDK updated on disk while the server
  runs is picked up when the server restarts. `plugin_workers=false` runs every plugin as a separate process.
- **Downloads are gzipped on several threads (`parallel_gzip=`, default `true`).** A download is compressed
  once, as it streams, and that gzip is both sent and cached; the result is one standard gzip file that any gzip
  reader opens. `parallel_gzip=false` compresses on a single thread instead, with the same uncompressed result.

`setup.sh` provisions the jars and SDKs (see above and `r.md` / `python.md`). `compile` and
`build_archive` need only the jar; `run_server` with plugin tests also needs the R/Python SDK paths
(`r_sdk=` / `python_sdk=`) and the Python console script on `PATH`.

## Bootstrapping a new FC from scratch

The minimal skeleton — the smallest thing that builds and serves:

```
my-fc/
  data/              # source CSV/TSV (or a SQL connection)
  config/
    config.json      # entity_table (the grain) + other_tables + parsers
    parsers/*.json
  protocols/         # one protocol + its data_functions (add as you go)
  main.json          # identity + registered protocols[] + tests[]
  manifest.json      # data_model (config, data_dir) + serve (main) + archive path
  .gitignore         # build/test artifacts -- copy example-clinic-fc/.gitignore, below
```

1. **Author the config directly — this skill is how.** Choose the **entity grain** (`entities.md`)
   first, then model outward: point tables at your sources, give collections human-readable English
   names, write real parsers (and joins), and skip columns you don't need. Copy the shapes from
   `example-clinic-fc/` — it *is* the reference skeleton — and start tiny, growing it under the loop.
   **Copy its `.gitignore` too, in the same first pass, not as an afterthought** — every one of the
   things it excludes (archive, `data_dictionary.tsv`, logs, `_test_results/`) can carry real data
   the moment this stops being the toy FC (`SKILL.md` → Guardrails has the full "why", `example-clinic-fc/.gitignore`
   is the literal, ready-to-copy list).
2. Write a **`main.json`** (identity + an empty `protocols`/`tests` to start) and a **`manifest.json`**
   pointing `data_model.config` at your config and `serve.main` at main (`manifest.md`).
3. Run the loop: **`compile` → `build_archive`** until the data model is right, then add a protocol
   and a test and `run_server`.

Everything after this is filling in that skeleton; the reading order (`SKILL.md`) walks it in the
right sequence, entity grain first.

## The loop is how you *know* you're right

More than a build procedure, the loop is your **source of truth**. This matters especially for an AI
assistant, whose priors may not match the current engine:

- **The running engine is the oracle.** When your memory, an old FC, and a fresh `compile` disagree,
  **the compile wins.** Don't reason about whether an attribute exists or a reference resolves —
  *run it and read the output.* The engine names the exact offending JSON.
- **Verifying is cheaper than being wrong.** Running a check *feels* expensive, so there's a pull to
  reason instead. Resist it: a wrong guess costs far more to unwind than the seconds a `compile`
  takes. When unsure, run the loop.
- **Green ≠ correct.** A passing test only means the protocol **didn't crash** — not that it did what
  you intended (`testing.md`). Before you run, **state an observable expectation**, then check the
  output against it. *(Worked example: a "download all variants" toggle should* add *columns —
  verified by diffing the export headers, 0 genotype columns off vs 3 on. The green alone proved
  nothing.)*
- **Isolate one change.** When something breaks, change **one** thing and re-run, so the next result
  is attributable. Read the exact exception, not the general vicinity.
- **Let the engine confirm the current form.** Run `compile … verbosity=3d` periodically — the `d`
  flag reveals deprecation warns the default hides, so if any attribute has a newer replacement the
  engine **names it for you**. Treat any such warn as a to-fix.

## The loop, fastest check first

```
edit ──▶ compile ──▶ build_archive ──▶ run_server ──▶ test
        (seconds,     (loads data,      (serves the      (exercise
         no data)      writes archive)   protocols)       the apps)
```

Each stage catches a different class of error. Run the cheapest one that covers your change, and
only move outward when it passes.

### 1. `compile` — validate config + protocols WITHOUT loading data (seconds)

```bash
java -Xmx4g -jar ${TAGBIO_JARS}/fc_csv_server.jar compile manifest=manifest.json
```

Parses the config, registers and compiles every protocol, and checks test coverage — then exits.
It does **not** read the source data, so it is fast and safe to run after every edit. It catches:

- JSON/YAML that won't parse, and unresolved file references;
- a `data_function` naming a **collection/variable that doesn't exist** (the compiler resolves
  every reference — `data-functions.md`);
- a protocol referencing a missing argument/plugin;
- a protocol with **no test** (coverage gap).

The example ships this as `_shell_scripts/compile_local.sh`. **Run it after any config, parser,
data_function, or protocol edit.**

### 2. `build_archive` — load the data and write the archive

```bash
java -Xmx4g -jar ${TAGBIO_JARS}/fc_csv_server.jar build_archive manifest=manifest.json verbosity=3
```

Reads the sources, applies the parsers, runs transformers, and writes the immutable archive. This
is where **data-dependent** problems surface: a parser that produced nothing, a join key that
didn't match, a transformer error, a duplicate unique key. Read `build.log` and the per-table
report lines; confirm the collections you expect appear in the generated `data_dictionary.tsv`
(`configuration-and-sources.md`), then QC the whole data model against it ("QC the data model with
`data_dictionary.tsv`" below). Keep `verbosity=3` in committed scripts; see "Handy flags".

**Heap (`-Xmx`).** Size it from the data, not a large default: the "Heap used" on the build's "All tables
parsed" line is the model's peak, and about twice that is plenty. A JVM's `-Xmx` is what a machine or pod
limit gets measured against, so an oversized one crowds out everything else on a shared machine. Extractors
run before the data loads, while the heap is still small; transformers and plugin tests run after it, beside
the peak heap, so leave room for their R or Python processes too.

### 3. `run_server` — serve the protocols locally

```bash
java -Xmx4g -jar ${TAGBIO_JARS}/fc_csv_server.jar run_server manifest=manifest.json \
    r_sdk=${TAGBIO_R_UTILS} python_sdk=${TAGBIO_PY}
```

Loads the archive and serves the API + UI on `localhost:8000` (default). Use it to actually click
through the cohort builder and the plugin apps, and to point an ad-hoc R/Python query at
`http://localhost:8000` (`r.md`, `python.md`). Plugin protocols need the R/Python SDKs on the
paths shown. **`run_server` is unauthenticated — never bind it beyond localhost with real data**
(`governance.md`).

Startup runs in order: **load the archive → run transformers → run the auto-tests and your explicit
tests (below) → go live.** Until every test passes the API answers only localhost callers (plugins and
transformers); the UI and any other client get a "not ready" response (a bare `b` body, even from `/s`) until the log says
**`Server is live`**. On a large FC (many arguments and `data_function`s produce many autogenerated
tests) that window can run to minutes, so a query fired the instant the process starts won't be
served yet — wait for `Server is live`.

### 4. `test` — auto-run the protocol tests

The engine **auto-tests every protocol that takes no arguments** (including the many autogenerated
`argument_protocol`s), and runs any **explicit** `tests/*.json` you wrote for protocols with a
mandatory argument. A test today just checks the protocol **runs without crashing** — a failure
**takes the whole server process down** (a delayed kill, not a soft failure — see `testing.md` for
the full behavior and why that's the intended production safeguard); a pass writes its `output`
(gitignored) to eyeball. Tests run by default (the manifest's `serve.run_tests` defaults to `true`
if omitted); add `die=true` to run everything then exit (handy in CI). Full detail and the test
JSON schema are in `testing.md`.

## QC the data model with `data_dictionary.tsv` (iterate after every build)

A clean build, a clean compile and green tests do **not** mean the data model is right. A parser that
reads the wrong type, a map that lets unmapped values through, or attributes that lost their pairing
all build without error, and the apps on top often still render. Each build writes
`data_dictionary.tsv`: one row per collection × variable, with its data type and entity counts. It is
the whole data model on one page. Review **all of it** after every data-model change, not just the
collection you touched:

1. Build, then summarize the dictionary per collection: data type, number of variables, entities
   covered. **Treat the dictionary itself as sensitive data** (PII, PHI, confidential business
   values). It holds no entity-level linkage across collections, but every categorical variable name
   *is* a source value: an ID, a date, a free-text field or a site name lands in it verbatim. On customer data, only the
   collection-level summary below should reach an AI or a ticket:

   ```bash
   python3 - data_dictionary.tsv <<'PY'
   import csv, sys, collections
   by = collections.defaultdict(list)
   for r in csv.DictReader(open(sys.argv[1]), delimiter="\t"): by[r["collection"]].append(r)
   for c, rs in by.items():
       print(f"{rs[0]['data_type'][:11]:11} vars={len(rs):<5} entities={rs[0]['collection_entity_count']:<6} {c}")
   PY
   ```

2. Read it against what you **expect**, and fix and rebuild for each anomaly. Signals that depend on
   values (an extra value in a flag, values missing their key prefix) are checked locally by whoever
   holds the data; only the count or shape ("3 of 41 values lack a `Gene: ` prefix") is shared:

   | Signal in the summary | What it usually means |
   |---|---|
   | A collection covers far fewer entities than its source (`Age` on 18 of 578 patients) | The values don't parse as that type: e.g. a numeric parser on a column that is mostly binned text (`"<50"`, `"50-54"`). Model it as categorical. |
   | A yes/no flag has values other than its one value (`Has Labs` holding `Yes`, `Week 2`, `Week 4`) | A `categorical-map` passed unmapped values through. Add a `where` so only the rows you mean reach the map. |
   | Multi-valued attribute collections whose values carry no key (`Lab Flag` = `High`, `Low`) | Unpaired tuples: nothing says *which* analyte was High. Compound them key-first (`entities.md`). |
   | A status collection with no way to tell its source apart (`Quality Status` = `PASS`, `FAIL`, on entities with several slides) | The same pairing problem: compound with the source (`H&E: FAIL`). |
   | Two collections that should cover the same entities don't (`Has Labs` 171 vs a lab collection at 140) | A filter or join difference. Decide whether it's intended. |
   | A collection you parsed is missing | It produced nothing: wrong column name, a `where` that matches no rows, or a case mismatch. |

3. Repeat until the summary matches your expectations, **then** look at the apps.

**Caveat:** the dictionary lists at most `data_dictionary.variable_limit` variables per collection
(set in `main.json`, often 10), so `vars=10` can mean "many". Raise the limit for a QC build, or count
over the listed rows rather than assuming they're the full set.

## Handy flags

| flag | does |
|---|---|
| `verbosity=0..4` | log detail: 0 ERROR, 1 +WARN, 2 +INFO (default for run_server and build_archive), 3 +DETAIL (default for compile), 4 +DEBUG. Use 4 only while debugging a known problem — it is slow — and never commit it. Append `d` to see deprecation notices |
| `die=true` | run all processes, then stop the server (one-shot builds/tests) |
| `run_tests=false` | opt out of the registered tests (on by default via the manifest) |
| `log=build.log` | send output to a file; the console still shows a short startup/shutdown summary |

## Housekeeping: detecting cruft

As an FC grows, parsers, data_functions, and protocols get orphaned — referenced by nothing. Run the
engine with **`cruft=true`** to get a **report** of unused collateral without changing anything:

```bash
java -Xmx4g -jar ${TAGBIO_JARS}/fc_csv_server.jar manifest=manifest.json cruft=true
```

The example ships this as `_shell_scripts/cruft_detector.sh`. `cruft=purge` will **delete** what it
finds — useful for cleanup, but review the `cruft=true` report first and commit beforehand, since it
removes files. Good to run before a release so the repo carries only what it uses.

## Borrowing a pattern from an existing FC: verify it's used, not just present

Copying a shape from another FC you have access to (a protocol, an `argument_set`, a handler) is a
normal and encouraged way to move fast — but a file that **exists** there is not the same as a file
**anything actually uses**. Dead, orphaned config accumulates in real FCs same as anywhere else, and
copying an unused pattern reproduces its problems — or its untested absence of problems — into your
own FC.

Before adopting another FC's file as a template:

- **Run (or ask for) `cruft=true` against it** — the same detector above tells you whether the file
  you're about to copy is orphaned there too.
- **Grep for its consumers directly** if a cruft report isn't handy: which protocols/argument_sets
  actually reference this file by name? Zero hits is a red flag, not a proof of concept.
- **Prefer the most-consumed analog over the most-similar-looking one.** A file used by several live
  apps of the same shape as your need is a stronger precedent than one that merely resembles it
  structurally.

This is the same "verify, don't assume" discipline as the loop above (`compile` wins over memory) —
aimed at a different failure mode: assuming a copied pattern is validated by its presence in a
working FC, when it may just be inert alongside the parts that are. The same caution extends to an
existing FC's *operational* conventions, not just its config — a repo doing something (committing
data, skipping a guardrail) proves the practice is real, not that the reason it's safe there travels
with it (`SKILL.md` Guardrails are never conditional on what you observe elsewhere).

## Recipe: after any change

1. `compile` — did every reference still resolve and every protocol keep a test?
2. If the change touched **data** (parser, source, transformer): `build_archive` and check the
   collection appears in `data_dictionary.tsv`.
3. If it touched a **protocol/plugin**: `run_server` and exercise it, or `run_tests=true`.
4. When stuck, read `build.log` and see `troubleshooting.md`.

Keep this loop open the whole time you author — everything else in the skill assumes you are
validating as you go.
