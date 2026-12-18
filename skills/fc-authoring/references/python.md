# Python with an FC — plugins and ad-hoc queries

Python mirrors R (`r.md`): **authoring a plugin** for an `external` protocol, and **querying a
product ad-hoc**.

> The Python SDK is the **`tagbiopy`** package — <https://github.com/tag-bio/tagbiopy> — installed
> into the FC environment (used by both plugins and ad-hoc scripts).

## Installing the Python SDK into your own environment

For local / ad-hoc use (outside an FC container), clone the public repo and `pip install` it — or let
**`setup.sh --python`** at the tagbio-ai repo root clone + install it for you:

```sh
git clone https://github.com/tag-bio/tagbiopy.git
pip install ./tagbiopy
```

`pip install` puts the SDK's **console script** (`connect_tagbio_py`, which `external` Python
protocols invoke) in your Python install's `bin`/`Scripts` dir — that dir isn't always on `PATH`
(common with `--user` or some venvs). If a Python plugin fails with "command not found," add it to
`PATH` (`python -m site --user-base` → `/bin`) or run inside the environment where it's installed.

## Authoring a Python plugin

An `external` protocol with `"sdk": "connect_tagbio_py"` invokes a Python plugin
(`protocols/plugins/*.py`). A plugin is a **function of `(tag_data, tag_result)`**, typed with
the SDK's `TagbioData` / `TagbioResult`:

> **How the entry function is found — by *signature*, not name.** The protocol names the *file*
> (`"plugin": "…/plugin_bp.py"`), not a function. The SDK loads the module and calls the function
> whose arguments are **exactly `(tag_data, tag_result)`** — so the name (`blood_pressure_report`
> here) is yours to choose. **Keep exactly one such function per file**; helper functions are fine as
> long as they don't share that signature. (The R plugin differs: the whole file evaluates to a
> single anonymous `function(tag_data, tag_result)`.)

```python
# protocols/plugins/plugin_bp.py
from tagbiopy.protocol import TagbioData, TagbioResult
import plotly.express as px


def blood_pressure_report(tag_data: TagbioData, tag_result: TagbioResult):
    # get_df() is a pandas DataFrame: one row per entity, columns = the analysis_variables.
    # Date columns (here Encounter Date) arrive as UTC datetimes. A numeric
    # variable arrives as "<Collection>: <Variable>" (see the note below); strip the prefix so
    # columns read as plain Systolic / Diastolic.
    df = tag_data.get_df().rename(columns=lambda c: c.replace("Blood Pressure: ", ""))
    first, last = df["Encounter Date"].min(), df["Encounter Date"].max()
    tall = df.melt(id_vars=["Department"],
                   value_vars=["Systolic", "Diastolic"],
                   var_name="measure", value_name="mmHg")
    fig = px.box(tall, x="Department", y="mmHg", color="measure",
                 title=f"Encounters {first:%Y-%m-%d} to {last:%Y-%m-%d}")
    fig.write_html(tag_result.path)   # write output for output_type: html
    return tag_result
```

Key points:

- **Input:** `tag_data.get_df()` (or `tag_data.df`) is a **pandas DataFrame** — one row per entity, columns named by the
  protocol's `analysis_variables`. A **categorical** collection is its own name (`Department`); a
  **numeric variable** arrives as **`"<Collection>: <Variable>"`** — e.g. `"Blood Pressure:
  Systolic"`. (The Python SDK uses a `": "` separator here; the **R SDK uses `" = "`** for the same
  thing — a known inconsistency between the two SDKs. Rename the columns if you want plain names.
  The full rules, including matrix columns and repeated names: `data-model.md` → "Column names in
  downloads".)
- **Dates:** every date column from a datetime parser arrives from `tag_data.get_df()` as a UTC
  datetime. Relative durations (e.g. days from start of treatment) stay numeric.
- **A multi-valued categorical arrives as one `"; "`-joined string per cell**, as in the R SDK and
  whichever download format the SDK used: the parquet path carries it as a list, and the SDK joins it
  into the same string as CSV. Split on `"; "` (`df[col].str.split("; ")`) to get the values; an exact
  match like `df[col] == "LDL"` misses cells that hold several.
- **`Unique ID` is always there.** The engine **automatically adds a `Unique ID` column** (the
  entity's unique-key combination) to every extract — ad-hoc queries and plugin frames alike — even
  when it isn't in `analysis_variables`. It's the **one guaranteed-unique value per entity**, so
  every row is always identifiable.
- **Output:** write to **`tag_result.path`** (or set `tag_result.df` for a tabular result) and
  `return tag_result`. (The **R** SDK spells this attribute **`tag_result$output_path`** — the two
  SDKs differ here as well as on the column separator; watch it when porting between languages.)
- **Libraries:** the plugin runs in the FC's environment; every package it imports (here `plotly`)
  must be installed in the FC's **container image** via `deploy/build-container.sh`
  (`governance.md`), or the protocol fails at load with `no package called '<X>'`.
- **Ignore the bytecode.** Running a Python plugin drops `__pycache__/*.pyc` next to it, named for the
  interpreter (e.g. `plugin_bp.cpython-312.pyc`) — regenerated cruft that a broad `git add` will happily
  commit. Add `__pycache__/` and `*.py[cod]` to the repo's `.gitignore`. (Note the interpreter tag: a
  Python-version bump under you produces a *new* filename, so a rule scoped to an old name silently
  re-commits it — ignore the directory, not a specific file.)

## Jupyter notebook flavor

A Python plugin can also **papermill-run a notebook**: a small `.py` plugin
(`sdk: "connect_tagbio_py"`) executes a companion `.ipynb` and converts it to HTML via
`ipynb_to_html`. Example: `protocols/plugins/plugin_bp_ipynb.py` + `bp_report.ipynb` (protocol
`ipynb_bp`). The `.py` plugin passes the packet-file **path** into the notebook as the `fc_packet`
parameter; the notebook loads its frame with `TagbioData(fc_packet).df` (pass the path directly —
`TagbioData` builds the packet internally). This flavor needs **`papermill`** and **`nbconvert`**,
both declared by tagbiopy (its `environment.yml`), and the SDK's console scripts on `PATH`.

`ipynb_to_html` writes the same report page as an `.Rmd` with `tagbio::tag_report`:
a header with the title, user, date, data date and app link, a numbered table of contents, and the
Tag.bio fonts and styling, in one self-contained HTML file. Code cells are hidden. Author the notebook
for that page:

- **Title:** the notebook's first heading (`# Blood Pressure Report`) moves into the header; or pass
  `ipynb_to_html(executed, tag_result.path, title="...")`.
- **Sections:** the remaining headings become the numbered sections and the table of contents. The
  top level used (`##` or `###`) is the section level, the next one down the sub-section level.
- **Outputs:** plotly figures stay interactive (plotly.js is embedded once), matplotlib figures are
  images, and DataFrames are tables.
- **Header details** come from the running plugin's request; a local test run has no user or app
  link, so only the title and date appear.
- **Notices:** to add a warning at the top of a finished report, use
  `tagbiopy.report.insert_banner(tag_result.path, "<div>...</div>")`. Inserting after `<body>` would
  put it above the header.

`ipynb_to_html(..., plain=True)` keeps the plain nbconvert page. A `.py` plugin that builds its own HTML
(no notebook) gets the same page with
`tagbiopy.report.tag_report(body_html, "Title", output_file=tag_result.path)`; `<h2>`/`<h3>` headings in
`body_html` become the table of contents.

### Choosing a flavor: what each run spends time on

Both flavors run in the engine's warm Python worker (`dev-loop.md`), which keeps Python, the SDK and its
common libraries (pandas, numpy, pyarrow, plotly) imported, so a run starts without importing them. What a
run still spends time on:

- **Plain `.py` function:** fetching the data, then your code, including writing the HTML (e.g.
  `tag_report`). Other libraries it imports are imported on every run.
- **Notebook:** papermill starts a **separate Jupyter kernel** for every run, a new Python process that
  imports the notebook's libraries again before the first cell; then `ipynb_to_html` converts the executed
  notebook. The worker cannot preload that kernel, so a notebook carries this startup on every run.

Use a notebook when the analysis is easiest to author and review as a notebook; use a plain function
(with `tag_report` for the report page) when the app should respond quickly or runs often. Write the
executed notebook to a temp file per run (as `plugin_bp_ipynb.py` does), not a fixed path: runs for
different users can execute at the same time. The same goes for **every** working file, including a copy of a
template notebook that the plugin edits before running it: a fixed name in the shared temp directory
(`/tmp/report.ipynb`) is truncated by one run while another reads it, which shows up as an occasional
`JSONDecodeError: Expecting value: line 1 column 1` on an empty file. Overlapping runs happen whenever two
users run the app on one server, and whenever builds on one machine run their tests at the same time. Give each
working file its own name (`tagbiopy.utils.create_temp_file`, or `tempfile.mkstemp`).

## Sharing code between plugins

Keep shared helpers next to the plugins (e.g. `protocols/plugins/lib_<topic>.py`). The SDK loads a
`.py` plugin by file path, so its folder is **not** on `sys.path` and the working directory is the
folder the server was started from, the FC root. A plain `import lib_<topic>` fails with
`ModuleNotFoundError`; add the plugin's folder first:

```python
import os, sys
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lib_<topic>
```

A papermill-run notebook also starts in the FC root, so it imports the same way, with the folder
given as a path from the FC root (`sys.path.insert(0, "protocols/plugins")`).

## Querying a product ad-hoc

(For analysis work, including listing data products and collection sets, `head(n)` samples and
opt-in categories, see the companion `tagbio-analysis` skill's `discover.md`.)

The Python SDK connects to a running product and returns a pandas DataFrame. A runnable
**localhost** example is in `example-clinic-fc/_python/query_clinic.py`:

```python
import tagbiopy.fc
from tagbiopy.fundamentals import Numeric, Categorical

# LOCALHOST run_server FC — host is exactly the localhost URL (the SDK treats it as localhost, no
# auth); fc_name selects the product.
fc = tagbiopy.fc.FC(fc_name="fc-clinic", host="http://localhost:8000")

df = fc.df.select(
        "Department",                              # a categorical collection: just its name
        Numeric("Blood Pressure", "Systolic"),     # a numeric variable: Numeric(collection, variable)
        Numeric("Blood Pressure", "Diastolic"),
     ).run()                                        # .run() returns a pandas DataFrame
```

- **Select with objects, not raw names:** a categorical collection is its **name**; a numeric
  variable is **`Numeric(collection, variable)`** (there is a matching `Categorical(...)`). `.run()`
  executes the query. The returned columns still carry the `": "` naming
  (`"Blood Pressure: Systolic"`) — rename if you want plain names.
- **Three connection targets** (mirroring `r.md`): a **localhost** `run_server` FC — pass
  `host="http://localhost:8000"` **exactly**, no auth; a **deployed** cluster FC — an `https://…`
  host with **auth** (`api_key`/`token`, never hardcoded); and the **local build in progress** inside
  a **Python transformer** — the build's own server on localhost with **no `fc_name`** (a single-FC
  server needs no name, the analog of R's `tbl(con)`). Transformers can be R or Python; the R
  self-query idiom is shown in `transformers.md`.
- **Cross-SDK difference:** on localhost Python's `FC()` accepts `fc_name` **or** omits it, whereas
  **R's `tbl(con, "name")` errors on localhost** — it takes no name there. Don't carry the R rule
  over to Python (or vice versa); it's the same class of asymmetry as `: ` vs `= ` and
  `.path` vs `$output_path`.
- **Localhost port:** Python's `FC()` treats **any** localhost host as no-auth http, matching R —
  `http://localhost:7999` works, not only `:8000`.
- **Deployed credentials** come from a **`~/.tagbio.json`** (host + key), the same file R uses:
  ```json
  { "TAGBIO_HOST_URL": "https://your-host", "TAGBIO_API_KEY": "<your-key>" }
  ```
  A bare **`FC(fc_name="fc-x")`** resolves host + key from this file correctly
  (appends the `/fc-svc/<name>/` path and tolerates a trailing slash on the host):
  ```python
  fc = tagbiopy.fc.FC(fc_name="fc-x")     # host + key from ~/.tagbio.json
  ```
  Keep the **host without a
  trailing slash** as hygiene, and **never hardcode the key.** Prefer the **file over environment
  variables**: it's per-machine and unambiguous, and the two SDKs currently read env-vs-file in
  **opposite order** (R env-first, Python file-first), so a stray env var can send R and Python to
  different hosts. (Ask your Tag.bio admin for a key; localhost needs none.)
- **In a plugin, connection/auth come ONLY from the engine packet — never `~/.tagbio.json`.** The plugin
  runner (`connect_tagbio_py` / `connect_tagbio.R`) sets a `TAGBIO_PLUGIN_CONTEXT` sentinel, so the SDK
  refuses the config file inside a plugin (a developer's key must not ride along — that would be a
  privilege escalation). A plugin's own-FC callback uses localhost (no auth); a call to **another**
  deployed FC carries the **invoking user's token** (`parameters$token` in R). To locally test a plugin
  that pulls from a remote FC, set **`TAGBIO_PLUGIN_ALLOW_CONFIG=1`** to opt back into your
  `~/.tagbio.json` for that run (both SDKs).
- **A call to another FC must handle "unreachable", and the plugin decides what that means.** Wrap the
  pull in `try` / `except` and write a note or a partial report when it fails. Startup tests have no
  user: the SDK reaches the other FC directly at the address the server's **`test_fc_url`** argument
  gives (deployment config, e.g. `test_fc_url=http://{fc}.<namespace>:8000`); with none set it raises
  `tagbiopy.request.RemoteFCUnavailable` (or a connection error if the FC is down).
- **Never connect to another FC by its own address**, only by name through the user's session: that
  route goes through the gateway, which checks the user's access. Never hard-code an FC address in a
  plugin.
- **Discover before you select:** `fc.data_dictionary()` lists every collection with
  the column names it arrives as, its type and kind (text, number, date, logical), entity counts, small
  categoricals' values and its collection sets (`tagbio-analysis` → `discover.md`). `fc.summary` (a
  **property** — no parentheses) returns a DataFrame
  describing every collection (name, type, size); `fc.list_collections("categorical")` / `("numeric")`
  list names by type. Use them to choose columns instead of guessing. (R spells the describe call
  `summary(fc)` — a method; another small cross-SDK asymmetry.)
- **Select only what you need on a large deployed product.** Every selected collection streams all
  entity rows, and selecting *all* collections can exceed the server's ~2-minute gateway timeout and
  fail. Discover, select a subset, `.run()`. For a **full-data download, use the product's front-end
  download protocols** — server-side export, faster than any SDK `.run()`.
- **Filter server-side with `.where(...)`** chained before `.run()` — a cohort/background the engine
  applies, so you pull only the matching entities. Each condition is a tuple; combine multiple with
  `'AND'`/`'OR'` between them:
  - **Categorical:** `.where(("Department", "Cardiology"))`
  - **Numeric compare:** `.where(("Blood Pressure", "Systolic", ">", 120))` — a 4-tuple
    `(collection, variable, operator, value)`; operators `= != < <= > >=`.
  - **Not-null:** `.where(("Metabolic", "HbA1c", "not null"))` — a 3-tuple; keeps entities that
    *have* a value. `'is null'` is **not** offered (the engine can't do a numeric null match yet).
  (R writes these as dplyr `filter(!is.na(...))`, etc. — see `r.md`.)

> **Guardrail:** before running an ad-hoc query against any product or source, obtain the user's
> **informed consent** — they must know Claude is about to access potentially sensitive or
> regulated data (see `SKILL.md` → Guardrails).

## Recipe: write a Python plugin

1. Create `protocols/plugins/plugin_<name>.py` with a `def fn(tag_data: TagbioData, tag_result:
   TagbioResult): …`.
2. Read the frame with `tag_data.get_df()` (pandas).
3. Produce output, write to `tag_result.path` (or set `tag_result.df`); `return
   tag_result`.
4. Ensure every imported package is installed in the environment.
5. Reference the plugin from an `external` / `"sdk": "connect_tagbio_py"` protocol
   (`protocols.md`).
6. **Check plot text size in the rendered output.** Look at every plot at the size the page shows
   it: axis titles, tick labels, legends and annotations should all read without zooming. See
   "Small plot text" below.

## Common mistakes

- **Importing a package not in the environment** — the protocol fails to load.
- **Expecting columns that aren't in `analysis_variables`** — `tag_data.df` only has what the
  protocol requested.
- **Not writing to `tag_result.path`** (or setting `tag_result.df`) before returning.
- **Small plot text.** First-pass plots almost always come out with small labels, ticks and
  legends. Set one size for the whole figure (`sns.set_theme(font_scale=1.4)` or
  `plt.rcParams["font.size"] = 14`, plotly `font=dict(size=14)`), size annotations explicitly, and
  wrap long titles. A larger `figsize` alone makes text *smaller* once the page scales the image
  down to fit, so grow the fonts with the figure. Check the rendered output, not just the code.
- **Vertical, page-wide plots.** Lay bar charts, box plots and violins out **horizontally** (values
  on x, categories on y; `barh` / `orient="h"`) — categories and long labels read and compare more
  easily, and a vertical layout is easy to produce when someone asks for it. Histograms are the
  exception: value on x, proportion on y. Size each plot to its content (height grows with the number
  of categories) instead of one fixed page-wide size, which turns two bars into slabs. Show
  percentages on a full 0–100% axis, and order groups naturally (age bands in numeric order,
  "Not recorded" last).
- **Development notes in report text.** The report's prose is read by the people using the product:
  describe what a section shows and how to read it. Leave out change history, dates of decisions,
  ticket references and the names of other internal products — those belong in code comments or
  commit messages.

Next: `transformers.md` — computing new collections after load, and enriching from other
products.
