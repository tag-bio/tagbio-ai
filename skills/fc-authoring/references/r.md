# R with an FC — plugins and ad-hoc queries

R is used with an FC in two ways: **authoring a plugin** (the code an `external` protocol runs)
and **querying a product ad-hoc** (pulling data into an R session for exploration). Python is the
same story in `python.md`.

> The R SDK is the **`tagbio`** package — <https://github.com/tag-bio/tagbio> — installed into the
> FC environment (used by both plugins and ad-hoc scripts).

## Installing the R SDK into your own environment

For local / ad-hoc use (outside an FC container), clone the public repo and install from source — or
let **`setup.sh --r`** at the tagbio-ai repo root clone + install it for you:

```sh
git clone https://github.com/tag-bio/tagbio.git
Rscript -e 'if (!requireNamespace("remotes", quietly=TRUE)) install.packages("remotes"); remotes::install_local("tagbio/tagbio", dependencies=TRUE)'
```

The package lives at `tagbio/tagbio` inside the repo; `dependencies=TRUE` pulls its imports (httr,
dplyr, tidyverse, …). Note that `tagbio/tagbio` subdir is **only** the `install_local` target
(installing the package into your R library) — it is **not** what `run_server`'s `r_sdk=` expects.
`r_sdk=` takes the path to the **SDK repo checkout** (the `tagbio` folder itself); it defaults to a
sister `../tagbio/`, and you can always pass it explicitly (`r_sdk=/path/to/tagbio`).

## Authoring an R plugin

An `external` protocol with `"sdk": "R"` invokes an R plugin file (`protocols/plugins/*.R`). A
plugin is a **function of `(tag_data, tag_result)`**:

```r
# protocols/plugins/plugin_bp.R
if (!require('plotly')) install.packages('plotly', repos = "https://cloud.r-project.org")
require('plotly'); require('dplyr'); require('tidyr')

function(tag_data, tag_result) {
  # The analysis frame: one row per entity; columns are the protocol's analysis_variables,
  # with the row_name collection used as the row names. Date columns (here Encounter Date)
  # arrive as POSIXct/Date.
  data <- tagbio::get_results(tag_data, row_name = "Encounter ID")
  span <- format(range(data$`Encounter Date`, na.rm = TRUE), "%Y-%m-%d")

  # A numeric variable arrives named "<Collection> = <Variable>" (e.g. "Blood Pressure =
  # Systolic"); drop the collection prefix so columns read as plain Systolic / Diastolic.
  names(data) <- sub("^Blood Pressure = ", "", names(data))

  tall <- data %>% tidyr::pivot_longer(c(Systolic, Diastolic),
                                       names_to = "measure", values_to = "mmHg")
  fig <- plot_ly(tall, x = ~Department, y = ~mmHg, color = ~measure, type = "box") %>%
    layout(title = sprintf("Encounters %s to %s", span[1], span[2]))

  htmlwidgets::saveWidget(fig, tag_result$output_path)   # write output for output_type: html
  return(tag_result)
}
```

Key points:

- **Input:** `tagbio::get_results(tag_data, row_name = "<id collection>")` returns the analysis
  frame — a data.frame with one row per entity, columns named by the protocol's
  `analysis_variables`. **The `row_name` collection must itself be one of the `analysis_variables`**
  (it is consumed as the row names) — include an id data_function in the protocol, or `get_results`
  errors with "Can't find column".
- **Dates:** every date column from a datetime parser arrives from `get_results()` as `POSIXct`
  (timestamps, UTC) or `Date` (day-level dates). Relative durations (e.g. days from start of treatment) stay numeric.
- **A multi-valued categorical arrives as one `"; "`-joined string per cell** (see below), whichever
  download format the SDK used. The parquet path carries it as `LIST<string>`, and the SDK collapses
  that to the same joined string as CSV, so the frame looks the same either way. Split on `"; "` to
  get the values; an exact match like `col == "LDL"` misses cells that hold several. Treat a yes/no
  flag from such a collection as possibly conflicting: a cell can hold both `"Yes"` and `"No"`, so
  decide explicitly what that means rather than testing for `"Yes"`.
- **`Unique ID` is always there.** The engine **automatically adds a `Unique ID` column** (the
  entity's unique-key combination) to every extract — ad-hoc queries and plugin frames alike — even
  when it isn't in `analysis_variables`. It's the **one guaranteed-unique value per entity**, so
  every row is always identifiable.
- **Column naming:** a categorical collection is its own name (`Department`); a **numeric variable**
  is `"<Collection> = <Variable>"` — the R SDK's `" = "` separator (the **Python SDK uses `": "`**;
  `python.md`). Rename if you want plain columns. **Do not copy a Python plugin's `": "` column names
  into R** — R receives `" = "`; the columns will silently read as "missing." Remap once after load:
  `colnames(df) <- gsub(" = ", ": ", colnames(df), fixed = TRUE)`. The full rules, including matrix
  columns and repeated names: `data-model.md` → "Column names in downloads".
- **A categorical *variable* behaves differently from a numeric one.** It does **not** become a
  per-variable column. The packet delivers **one** column named for the collection, and each variable
  is a **tag among that column's `"; "`-joined values** (categorical = a tag set, not a vector). So
  three `{collection: "Conditions", variable: "Hypertension"|"Asthma"|…}` data-functions yield a
  single `Conditions` column whose values are `Hypertension; Type 2 Diabetes; …`. Gate on it by **tag
  membership** (does the value set contain `"Hypertension"`), never by a `"Collection = Variable"`
  column — that column does not exist for categoricals.
- **Output:** write to **`tag_result$output_path`** (for `output_type: "html"`, a download, etc.)
  and `return(tag_result)`. (The **Python** SDK spells this attribute **`tag_result.path`** — the two
  SDKs differ here as well as on the column separator; watch it when porting between languages.)
- **Libraries:** a plugin runs in the FC's environment; any package it uses (here `plotly`) must be
  in the FC's **container image** via `deploy/build-container.sh` (`governance.md`), or the protocol
  fails at load with "no package called '<X>'". Locally, `if (!require(x)) install.packages(x)`
  works as a convenience.

## R Markdown flavor

An R plugin can also be an **`.Rmd`** file with a `tagbio::tag_report` output block — the engine
knits it to HTML. Same `sdk: "R"` and `output_type: "html"`; `tag_data` is available to a chunk
via `tagbio::get_results()`. Example: `protocols/plugins/plugin_bp.Rmd` (protocol `rmd_bp`).

### Choosing a flavor: what each run spends time on

Both flavors run in the engine's warm R worker (`dev-loop.md`), which keeps R and the SDK's libraries
(the tidyverse, `tagbio`, `rmarkdown`, `knitr`) loaded, so a run starts without loading them. What a run
still spends time on:

- **Plain `.R` function:** fetching the data, then your code, including writing the HTML (e.g. an
  `htmlwidgets::saveWidget`). Nothing else.
- **`.Rmd`:** the same, plus knitting the document and a pandoc conversion to one self-contained HTML
  page. Pandoc's time grows with the size of the raw HTML it is given: a large table rendered with many
  per-cell styles (`gt` does this) can dominate a report, while `knitr::kable(format = "html")` emits
  plain markup.

Use `.Rmd` for a narrative report (headed sections, text around the figures, the report page); use a
plain function when the app is one figure or table, or when it must respond quickly. Packages a plugin
loads itself (`require('plotly')`) are loaded on every run.

## Sharing code between plugins

Keep shared helpers next to the plugins (e.g. `protocols/plugins/lib_<topic>.R`) and `source()`
them. The working directory differs by flavor, so the path does too:

- **`.Rmd`:** the plugin's own folder (`protocols/plugins/`); the SDK knits a temporary copy
  saved beside the original. `source("lib_<topic>.R")` works.
- **`.R`:** the folder the server was started from, the FC root; the SDK loads the function with
  `dget()` and does not change directory. Use `source("protocols/plugins/lib_<topic>.R")`.

A wrong path fails with "cannot open file 'lib_<topic>.R': No such file or directory". Paths to
anything else the plugin reads (data files, images) follow the same rule.

## Querying a product ad-hoc

(For analysis work, including listing data products and collection sets, `head(n)` samples and
opt-in factors, see the companion `tagbio-analysis` skill's `discover.md`.)

To pull data into an R session — for exploration, QC, or a transformer — connect with the SDK
and use a dplyr-style `tbl` → `select` → `collect`:

```r
library(tagbio); library(dplyr)

# LOCALHOST run_server FC (you started it): host_url is localhost, NO auth. A localhost server
# serves ONE product, so tbl(con) takes NO name.
con <- tagConnect(host_url = "http://localhost:8000")
df  <- tbl(con) %>%
         select(Department, `Blood Pressure = Systolic`) %>%
         collect()          # a bare collect() with no select pulls nothing — always select first

# Deployed product (Tag.bio cluster): host_url + credentials, and NAME the product.
con2 <- tagConnect(host_url = Sys.getenv("TAGBIO_BASE_URL"))   # auth via ~/.tagbio.json
df2  <- tbl(con2, "fc-clinic") %>% select(`Encounter ID`, Department) %>% collect()

# The LOCAL build currently being built (inside a transformer): the callback URL the engine passes
# as the third argument, and no name. Never a bare tagConnect() -- an ambient host would win.
args  <- commandArgs(trailingOnly = TRUE)
local <- tagConnect(host_url = if (length(args) >= 3) args[3] else "http://localhost:8000")
df_local <- tbl(local) %>% select(`Encounter ID`, `Blood Pressure = Systolic`) %>% collect()
```

- **`tbl(con)` with NO name** targets the **single product a localhost `run_server` serves** — and
  the **local build in progress** in a transformer, reached at its callback URL (`transformers.md`).
  **`tbl(con, "name")`** is only for a **deployed** cluster that hosts many named products. (Passing
  a name to a localhost server errors.)
- **Cross-SDK difference:** this no-name rule is **R-specific**. The **Python** SDK's `FC()` accepts
  an `fc_name` on localhost too (or omits it) — so don't assume the R form when porting (`python.md`).
  It's the same class of asymmetry as `= ` vs `: ` and `output_path` vs `.path`.
- **Credentials for a deployed FC.** Both SDKs resolve the **host** and **API key** the same way
  (harmonized): explicit argument → **`~/.tagbio.json`** → environment variable — **file beats env,
  per key**; the host is read from **`TAGBIO_HOST_URL` or `TAGBIO_BASE_URL`**. Put them in the file:

  ```json
  { "TAGBIO_HOST_URL": "https://your-cluster-host", "TAGBIO_API_KEY": "<your-api-key>" }
  ```

  then a bare `con <- tagConnect()` resolves both, and `tbl(con, "fc-name")` selects a deployed product.
  **In the Tag.bio notebook** the host is preset as the `TAGBIO_BASE_URL` env var (an internal cluster
  host), so you only need the **key** in the file. **On your own machine** put the external HTTPS host in the file (the internal
  `*.svc.cluster.local` host won't resolve off-cluster). Give the **host no trailing slash**; **`chmod
  600 ~/.tagbio.json`** (it holds a live key), keep it **out of the repo**, rotate/revoke if it leaks;
  never commit or hardcode the key; localhost needs none.
- **In a plugin, the connection comes ONLY from the engine packet.** The plugin runner
  (`connect_tagbio.R`) sets a `TAGBIO_PLUGIN_CONTEXT` sentinel, so the SDK ignores `~/.tagbio.json`
  **and ambient env** for host/key (a developer's key/host must never leak into a plugin — privilege
  escalation, or dialing the wrong server). A plugin's own-FC callback uses localhost; a call to another
  deployed FC carries the invoking user's token (`parameters$token`). Set **`TAGBIO_PLUGIN_ALLOW_CONFIG=1`**
  only to locally test a plugin that pulls from a remote FC. Same rule in the Python SDK.
- **A call to another FC must handle "unreachable", and the plugin decides what that means.** Wrap the
  pull (`tbl(tagConnect(token = parameters$token, host_url = parameters$host_url), "fc-x") %>%
  select(...) %>% collect()`) in `tryCatch` and show a note or a partial report when it fails. Startup
  tests have no user: the SDK reaches the other FC directly at the address the server's **`test_fc_url`**
  argument gives (deployment config, e.g. `test_fc_url=http://{fc}.<namespace>:8000`); with none set,
  the call fails with a `tagbio_remote_unavailable` error. That error comes from `tbl()` itself, so the
  connection belongs **inside** the `tryCatch` with the pull; guarding only `collect()` still fails the test.
- **Each run's working files get their own names.** An Rmd plugin that copies or edits a template, or writes
  intermediate files, uses `tempfile()` for each one, never a fixed path in a shared directory: two runs at once
  (two users, or builds testing in parallel on one machine) would overwrite each other's files.
- **Never connect to another FC by its own address.** Only by name, through the user's session, as
  above: that route goes through the gateway, which checks the user's access. A direct address skips
  that check, so the SDK refuses it in a plugin outside a server-run test (an unnamed `tagConnect()`
  to a remote host stops with an error). Never hard-code an FC address in a plugin. In an Rmd, **end the chunk right after
  `knitr::knit_exit()`** -- it stops only after the current chunk, so code after it in the same chunk
  still runs.
- Always `select(...)` the columns you want **before** `collect()`; a bare `collect()` returns
  nothing. `select(everything())` pulls all columns — but **only reach for it on a small product**: on
  a large deployed product it streams every entity row for every collection and can blow past the
  server's ~2-minute gateway timeout (surfacing in R as the cryptic `No method asJSON S3 class:
  request` — a masked 504). **Discover, then select the subset you need**; for a full-data download use
  the product's **front-end download protocols** (server-side, faster than any SDK `collect()`).
- **The SDK's dplyr/dbplyr layer is a PARTIAL shim** (it grew around specific use cases), so don't
  assume the full framework is wired. In particular, on **any localhost FC** — both a `run_server`
  dev serve *and* the build-in-progress self-query — **`colnames(fc)` comes back empty**, so
  `all_of(colnames(fc))`, tidy-eval injection (`!!sym(x)`), and broader verbs are **not** reliable.
  **Select columns by literal name** (backticks for spaces/pipes, e.g.
  `` select(`Encounter ID`) ``) or `everything()`. **Discover names first:** `tagDataDictionary(fc)`
  lists every collection with the column names it arrives as, its type and kind, entity counts, small
  categoricals' values and its collection sets, on localhost too (`tagbio-analysis` → `discover.md`). On a
  deployed product,
  `summary(fc)` returns a table describing every collection (name, type, size — a method in R, vs the
  `fc.summary` *property* in Python); `colnames(fc)` returns just the names. (Both come back empty on
  localhost — enumerate there via the front-end or the config.) Keep to `tbl()` →
  `select(<literal names>)` → `collect()`.
- **Column naming:** a **categorical** collection is selected by its own name (`` `Department` ``);
  a **numeric variable** is exposed as **`` `Collection = Variable` ``** — e.g.
  `` `Blood Pressure = Systolic` `` — using the SDK's `qdelim` (` = ` by default). Selecting the
  bare variable name (`` `Systolic` ``) will not resolve.
- **Filter server-side with `filter()`** — a cohort/background pushed to the engine, so you pull
  only the matching entities: `` tbl(con) %>% filter(...) %>% select(...) %>% collect() ``. Forms:
  - **Categorical:** `` filter(`Department` == "Cardiology") ``
  - **Numeric compare:** `` filter(`Blood Pressure = Systolic` > 120) `` — operators
    `` > >= < <= == != ``.
  - **Not-null:** `` filter(!is.na(`Metabolic = HbA1c`)) `` — keeps entities that *have* a value
    (drops nulls). A bare `` is.na(`col`) `` (is-**null**) isn't supported by the engine yet and
    errors clearly; use `` !is.na() `` for not-null.
  Multiple `filter()`s are AND-combined. (Python writes the same as
  `` .where((collection, variable, "not null")) `` tuples — dplyr NSE vs a tuple DSL; see `python.md`.)

**Three connection targets:** a **localhost** FC you started with `run_server` —
`tagConnect(host_url = "http://localhost:8000")`, **no auth**; a **deployed** FC in the Tag.bio
cluster — `host_url` + **auth** (a named connection / `~/.tagbio.json`); and the **local build in
progress** inside a transformer — `tagConnect()` with no host and `tbl(con)` with no table name.
A runnable localhost example is in `example-clinic-fc/_r/query_clinic.R`.

**Localhost ports aren't limited to 8000.** `run_server … port=7999` serves on any port, and
`tagConnect(host_url = "http://localhost:7999")` connects to it **no-auth** — so you can serve and
query **several localhost FCs at once**: a second FC as a *dependency* (a transformer pulling
another product served locally, `transformers.md`), or two FCs side-by-side for plugin
development. **This is R-only: the Python SDK hardcodes `:8000` for the localhost no-auth path
(confirmed — any other host requires auth and is forced to https), see `python.md`.**

> **Guardrail:** before running an ad-hoc query against any product or source, obtain the user's
> **informed consent** — they must know Claude is about to access potentially sensitive or
> regulated data (see `SKILL.md` → Guardrails).

## Recipe: write an R plugin

1. Create `protocols/plugins/plugin_<name>.R` as `function(tag_data, tag_result) { … }`.
2. Pull the frame with `tagbio::get_results(tag_data, row_name = "<id collection>")`.
3. Produce the output and write it to `tag_result$output_path`; `return(tag_result)`.
4. Ensure every library used is installed in the environment.
5. Reference the plugin from an `external` / `"sdk": "R"` protocol (`protocols.md`).
6. **Check plot text size in the rendered report.** Open the output HTML and look at every plot at
   the size the page shows it: axis titles, tick labels, legends, facet strips and annotations
   should all read without zooming. See "Small plot text" below.

## Common mistakes

- **A bare `collect()`** with no `select` — pulls no columns.
- **Using a library not in the environment** — the protocol fails to load.
- **Omitting the `row_name` id collection from `analysis_variables`.** The single most common plugin
  error: `get_results(row_name = "Encounter ID")` needs "Encounter ID" among the protocol's
  `analysis_variables`, or it fails with "Can't find column". (The Python `.df` doesn't use a
  `row_name`, so the two languages' `analysis_variables` legitimately differ here.)
- **Wrong `row_name`** — name an id collection that actually exists in the analysis frame.
- **Testing a multi-valued categorical with `==`.** Its cells are `"; "`-joined strings (see Key
  points); split them first, or the plugin quietly finds nothing.
- **Small plot text.** First-pass plots almost always come out with small labels, ticks and
  legends, and long labels collide with axes and controls. Set one base size for every plot
  (`theme_minimal(base_size = 16)` or more, plotly `font = list(size = 14)`, and the equivalent for
  non-ggplot packages such as `forestplot`'s `txt_gp`). Size the other text layers explicitly too:
  `geom_text`, `stat_compare_means`, facet strips, captions. Wrap long titles, and use repelling
  labels (`ggrepel`) on scatter or volcano plots. **Text size is relative to the figure:** the page
  scales each plot to fit its column (840 px in `default-color`, 1260 px in
  `default-color-expanded`), so a wider `fig.width` *shrinks* the text unless the base size grows
  with it. Prefer the expanded theme for plot-heavy reports, and check the rendered HTML, not just
  the code.
- **Vertical, page-wide plots.** Lay bar charts, box plots and violins out **horizontally** (values
  on x, categories on y; `coord_flip()` or `y = category` in ggplot2) — categories and long labels read and compare more easily, and
  a vertical layout is easy to produce when someone asks for it. Histograms are the exception: value
  on x, proportion on y. Size each plot to its content (height grows with the number of categories)
  instead of one fixed page-wide size, which turns two bars into slabs. Show percentages on a full
  0–100% axis, and order groups naturally (age bands in numeric order, "Not recorded" last).
- **Development notes in report text.** The report's prose is read by the people using the product:
  describe what a section shows and how to read it. Leave out change history, dates of decisions,
  ticket references and the names of other internal products — those belong in code comments or
  commit messages.
- **A table made inside a loop never appears.** R Markdown only prints a chunk's last visible value, so
  a `gt` table built in a `for` loop (one table per arm or dose, say) is created and dropped, and only
  the loop's `cat()` headings show. In a `results='asis'` chunk, write each table out explicitly:
  `cat("\n\n", gt::as_raw_html(tbl), "\n\n", sep = "")`.
- **Shapes sized in data units change with the plot.** A `geom_tile` height is in y-axis units and its
  width in x units, so a "square" annotation row comes out as tall or flat rectangles depending on the
  figure size, the y range and the number of bars. To keep squares, put the row in its own panel with a
  fixed height in inches (patchwork `plot_layout(heights = unit(c(1, h), c("null", "in")))`, with `h`
  the width of one bar) or measure the drawn panel (`ggplotGrob`) and size the tile from it.
- **Styling a `gt` table with CSS.** The app viewer drops a report's `<style>` blocks, so
  `opt_css()`, column classes and the theme's alignment rules don't survive. Set styling inline
  instead, e.g. `tab_style(cell_text(align = "center"), cells_body(...))` and the same for
  `cells_column_labels(...)`. Check the rendered report in the app, not just the knitted HTML.
- **Debugging a plugin with `print()` or `message()`.** Neither one reliably shows you anything.
  `print()` output goes into the document being knitted, and that document is thrown away if a
  later chunk fails. `message()` and `warning()` are swallowed when the Rmd sets
  `opts_chunk$set(message = FALSE, warning = FALSE)`. `cat(file = stderr())` doesn't reliably
  reach the log either. Write intermediate values to a file instead (`writeLines(...)` or
  `saveRDS(...)` to a fixed path like `/tmp/<plugin>_diag.txt`), run the protocol, then read the
  file on the box. Write counts, column names and `class()` values, not data rows. Remove the
  chunk once you're done.

Next: `python.md` — the same in Python.
