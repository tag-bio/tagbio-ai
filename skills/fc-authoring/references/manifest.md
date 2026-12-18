# The manifest — one deployable instance

The **manifest** (`manifest.json`) ties a data product together: what to **build** (the data
model) and what to **serve** (the protocols), plus where the **archive** lives. A build
(`build_archive`), a serve (`run_server`), or a `compile` is pointed at a manifest.

> **The manifest is the current standard.** Every FC has a `manifest.json`, and it carries the
> product's identity (`data_product_definition`) and its build, serve and archive settings. An FC
> that is only a `main.json` (identity in `main.json`, deployed with `config:` + `main:`) is the
> **legacy** form. The engine still supports it for backward compatibility, so don't refactor an
> FC nobody is working on. But **when you work on an FC, bring it to the current standard**: add a
> manifest, move the identity into it, and switch `deployments.yml` to the manifest form below.
>
> **manifest.json and `deploy/deployments.yml`.** The manifest drives `compile` / `build_archive` /
> `run_server`, locally and in the cluster. **`deployments.yml`** is the **cluster** deployment
> descriptor (`governance.md`): one entry per served instance, adding the jar, JVM sizing, secrets
> and probes. It points at the manifest rather than repeating it:
>
> ```yaml
> fc-clinic:
>   fcCommand:
>     fcArgs:
>       command: run_server       # serve only; never try to build from the manifest's data_model
>       manifest: manifest.json   # identity, license, serve.main
>       archive: ./archive.zip    # overrides the manifest's build-time archive path
>       run_tests: "true"
> ```
>
> `archive` is overridden because the manifest's path is where the **build** writes, while the
> deployed container reads the archive its pipeline fetched (e.g. from the FC's bucket into
> `./archive.zip`).

## Shape

```jsonc
{
  // Identity. Lives here; main.json carries only protocols, tests and presentation.
  "data_product_definition": {
    "name": "fc-clinic",
    "title": "Clinic FC (example)",
    "entity_name_singular": "encounter",
    "entity_name_plural": "encounters",
    // The terms the data is used under, served by /s (see "Describing the product" below).
    "license": {
      "name": "CC0 1.0 (fictional example data)",
      "url": "https://creativecommons.org/publicdomain/zero/1.0/"
    }
  },

  // The BUILD side — inputs build_archive needs (gated OFF for run_server, which loads the archive).
  "data_model": {
    "config": "config/config.json",        // the data-model config (entities, parsers)
    "data_dir": "./",                       // base directory for CSV/TSV file paths
    "log": "build.log"                      // where the build writes its log
    // "extractors": "config/extractors.json",            // optional — fetch/prepare files first; see extractors.md
    // "transformers": "config/transformers.json",        // optional — see transformers.md
    // "sql_connection": "../connection/connection.json"  // for SQL sources (configuration-and-sources.md)
  },

  // The SERVE side — inputs run_server needs (gated OFF for build_archive).
  "serve": {
    "main": "main.json"                     // registered protocols + tests
    // "run_tests": "false"                 // defaults to true if omitted; set false to opt out
    // "hide_failed_arguments": "true"      // see below
  },

  // the script that installs this FC's packages, for the environment check (below); required when
  // plugins, extractors or transformers use R or Python packages
  "environment": "deploy/build-container.sh",

  // The immutable artifact that connects the two planes: build writes it, serve reads it.
  "archive": "archive.zip"
}
```

- **`data_model`** vs **`serve`** — the command gates which half is used: `build_archive` builds
  `data_model` and skips `serve`; `run_server` loads the `archive` and skips `data_model`;
  `compile` validates both without loading data.
- **Build-time tests: `run_tests=` on the `build_archive` command line** (off when omitted;
  `true`, `log` or `false`). When on, the build also compiles the `serve` block's `main` and,
  **after the archive is written**, runs the auto-tests and registered tests against the newly
  built data, just as a server does at startup, and only then writes the archive, with the result
  recorded in its `manifest.json` (`archive.build_tests`: `run_tests`, `passed`, the `failed` test
  names, `registered_tests`). `true` exits non-zero on a failure (the archive is still written, with
  the failure recorded); `log` reports failures and exits zero. `serve.run_tests` never applies to a build. A build
  with plugin tests needs `r_sdk=` / `python_sdk=`, like the serve script. Build tests validate the
  **data**; serve tests still cover protocol changes that don't rebuild. From engine 2.106.3.
- **`environment`**: the script that installs the FC's packages, usually
  `deploy/build-container.sh`. **Set it in every FC whose plugins, extractors or transformers use R or
  Python packages** (beyond the standard library); leave it out only when nothing does. Without it, a package missing from a build or notebook
  environment surfaces only as a failed test (`ModuleNotFoundError`, `there is no package called ...`). From engine 2.106.5, `compile` and `build_archive` WARN when the manifest names no `environment` but the FC registers R or Python plugins, or its extractors or transformers call `Rscript` or `python` directly. When set, `build_archive` first checks the active conda environment
  against the script's `mamba install` / `conda install` lines (names, and simple version pins such
  as `"r-dplyr<1.2"`), following nested scripts called by a literal path. If a package is missing or
  the wrong version, the engine runs the script once (its output in the log at DETAIL) and checks
  again; startup stops only if the script fails or packages are still missing, naming them. Run it in
  the environment the FC uses: the check sees whichever conda environment is active. `run_server` doesn't check unless asked, so a production pod's startup is
  unaffected. `check_environment=true|false` on the command line overrides either default; an FC served without
  a build (e.g. one converted from an older archive) passes `check_environment=true` in its dev
  `run_server` script so its test run gets the same check. pip,
  `install.packages` and downloaded binaries aren't checked, nor are nested scripts whose path
  uses a shell variable. From engine 2.106.3.
- **`requires`** (optional, rarely needed): minimum versions, e.g. `{"engine": "2.106.5", "python_sdk": "1.1.20"}`
  (keys `engine`, `r_sdk`, `python_sdk`). Startup stops if the engine, or the installed SDK the plugins load,
  is older. Most FCs leave it out. From engine 2.106.5; older engines ignore it.
- **`archive`** — the versioned, immutable output (`overview.md`).
- **`assets`** (optional) — the directory holding asset images (protocol, argument-set and data
  product thumbnails), relative to the working directory like `archive`. Defaults to `assets/`;
  set it only if the images live elsewhere. An `asset` may name its file with or without this prefix.
  From engine 2.106.0.
- **`data_product_definition`** — the product's **identity**: `name` (the id used in URLs/API and to
  address it, e.g. `tbl(con, "fc-clinic")`) and `title` plus the **`entity_name_singular` /
  `entity_name_plural`** — the noun the **UI** uses when it labels and counts entities ("8
  **encounters**", "this **encounter**"). Set them to your grain's real-world noun; they are
  cosmetic but user-facing.
- **Describing the product:** `description` (shown in the UI), `links` (a list of URLs, e.g. the data
  sources), `owner`, and **`license`**, the terms the data is used under. All are served by `/s`,
  so the UI, SDKs and AI clients can read them. `license` is an object of string fields (a plain
  string is shorthand for `{"name": ...}`); declare whatever the source's terms need, e.g.
  `{"name": "...", "url": "...", "attribution": "...", "commercial_use": "not allowed",
  "redistribution": "not allowed"}`. Set it whenever the data comes with terms or required
  attribution.
- **`prompts`** (optional): starter questions the product answers well, offered by AI clients over
  the FC's MCP endpoint (`mcp.md`). A list of strings, or objects with `text` plus optional `name`,
  `title`, `description`.
- **Identity lives in the manifest, not `main.json`.** A legacy FC may still carry
  `data_product_definition` in `main.json`. The engine accepts it there, and when both are set the
  **manifest wins**. Don't keep two copies: when you bring an FC to the standard, move the block
  into the manifest and delete it from `main.json`. A second instance that needs a different title
  gets its own manifest (below).
- **`run_tests` and `hide_failed_arguments` live only in the manifest's `serve` block** —
  unlike identity, `main.json` does not carry either (a leftover key there is ignored, with a
  one-time startup warning). `hide_failed_arguments` marks any argument whose auto-test fails as
  invalid and hides it from the front end, instead of failing the whole protocol — useful when one
  FC serves several similar-but-not-identical schemas (e.g. several data products built from one
  codebase) and an argument valid for one instance doesn't exist in another, as long as it's
  optional.
- **`main.json` also controls front-end presentation.** Beyond `overview_protocol`, `protocols`
  (registered) and `tests`, it has two grouping maps the UI renders:
  - **`categories` = the groups of app tiles** the user sees. Organize by **app *type*** (e.g.
    *Instant Reports*, *Summaries*, *Downloads*, *Customizable Reports*). A protocol belongs to
    **exactly one** category.
  - **`tags` = the right-hand filter checkboxes:** any criteria users or clients filter apps by. Data
    type is a common start (e.g. *Response*, *Mutations*, *IHC*, *Clinical*, *Adverse Events*); technology
    (*R*, *Python*, `ml`), algorithm or user role work just as well (`protocols.md`). A protocol may carry
    **multiple** tags.
  When you register a new protocol, add it to **one category and its appropriate tag(s)** — an
  unplaced protocol still runs but is hard for users to find.
- **Cloud-served products** add storage coordinates at the **top level** (bucket + auth) so the
  archive can be fetched from S3 / GCS / Azure; pick the matching server jar
  (`configuration-and-sources.md`).

## One repo, many instances

A single repo can define **several deployable instances**, each its own **manifest** (and its own
deployment entry, `governance.md`). What varies between instances lives in the **manifest**, not
necessarily in the config — and this is deliberately flexible:

- **Same config + same main, different source.** For an FC built around a common **schema**, one
  instance can source from a **public** dataset and another from a **private** one — identical
  `config` and `main.json`, different manifests (different source/connection, archive, deployment).
  The data model and the apps are the same; only where the data comes from differs.
- **Different config, same grain.** A **fixed-date snapshot** vs a live build, or a differently
  filtered source, is a second manifest pointing at a **different config** at the *same* grain.
- **Different config, different grain = a genuinely different FC.** A different entity grain means
  different `unique_keys`, hence a different config (`entities.md`: one FC has one grain). It is
  still just another manifest in the same repo.

So "another FC" is really "another manifest/deployment"; whether it reuses the config and main or
swaps them is up to you. (When several instances share one `main`, every collection that `main`'s
protocols reference must exist in **every** instance's build.)

## Finding your way around an FC

The manifests are the map of a repo. Every file that is built or served is reached by following
references from them, the same way the engine does:

```
deploy/deployments.yml   which manifest each deployed instance runs (manifest:, archive:)
manifest*.json           one per instance
  data_model.config        config.json -> its tables -> their parsers (and SQL query files)
  data_model.data_dir / sql_connection / transformers
  archive                  where the build writes the archive
  serve.main               main.json -> protocols/*.json
                             -> argument sets, arguments, data functions, plugin scripts (R/Python)
```

- **Follow the references; don't grep for them.** A repo can hold old copies, diagnostics and files
  for other instances. Searching the whole tree for a name finds those too, and can't tell which
  instance a hit belongs to.
- **Not reached means not live.** A config file, parser or protocol that no manifest reaches isn't
  part of any build or app. That is how to tell a live file from a leftover.
- **With several manifests,** answer every question per instance: which config, which main, which
  archive.
- **Search inside what you reached.** Once the chain gives you the live files, searching within them
  is fine.

## Versioning

The archive is **immutable once written**. Deployments read a **stable** archive name
(`archive.zip`, or `archive.ser` before an FC moves to Parquet), so a new build is served without
editing any config. History is kept beside it:
`legacy_archive=true` on the production build also writes a permanent `archive.zip.<uuid>.<version>`
copy, and the transfer script uploads both. To serve or roll back to a specific past build, point an
instance's `archive` at that UUID copy. See `preprocessing-and-rebuilds.md` for the full pattern
and why archive names, like file names, stay stable.

## Where it's used

- `_shell_scripts/build_archive.sh` → `build_archive manifest=manifest.json`
- `_shell_scripts/run_server.sh` → `run_server manifest=manifest.json`
- `_shell_scripts/compile_local.sh` → `compile manifest=manifest.json` (fast, no data load)

Next: `preprocessing-and-rebuilds.md` — keeping the definition static while the data changes.
