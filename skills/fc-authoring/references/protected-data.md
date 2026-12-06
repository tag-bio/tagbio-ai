# Working with protected data — diagnosing without seeing values

The rules in `SKILL.md` (consent first, never echo data values, treat build artifacts as
sensitive) say what not to do. This file is the practical side: how to build, debug and verify an
FC on customer data when the AI must never see a data value. Nearly every question about real
data can be answered with **counts, column names and pass/fail checks**. The techniques below
were worked out on real clinical deliveries and cover the common cases.

## The working pattern

1. **The AI writes a small diagnostic script; the user runs it where the data lives** and pastes
   the output back. The script, not the AI, touches the data.
2. **The script prints only facts that carry no data values:** row and column counts, column
   names, match counts, pass/fail lines, file names and sizes. Key facts go last, so the end of the
   output is the answer.
3. **Study-design labels are not data values.** Visit names (`C1D1`), assay names, dose-group
   labels and arm names describe the protocol, not a patient, and are fine to print. Identifiers,
   dates, results and free text are not. When unsure, print a count instead.
4. **Keep scripts out of the FC repo.** A one-off diagnostic lives in the user's home directory or
   a scratch folder, not in `_shell_scripts/`.
5. **Delete extracts when done:** plot images, header dumps and anything else pulled out for a
   check.

## Techniques

### Check a file's layout: header rows only

Vendor workbooks often put title rows above the header, or use a two-row header (group names
over field names). To see the layout, print **only the header rows**, by explicit row number,
never "the first N rows": the first rows after a header are data.

```r
# rows 1-12 by absolute row number: a range keeps blank rows, so numbering matches the sheet
top <- suppressMessages(readxl::read_excel(path, col_names = FALSE, col_types = "text",
                                           range = readxl::cell_rows(1:12)))
print(rowSums(!is.na(top)))     # pass 1: how many cells are filled in each row
print(unlist(top[9, ]))         # pass 2, once the header rows are known: print only those rows
```

Then reproduce the layout in a **toy file with fictional values**, and test the converter on the
toy before it runs on the delivery.

### Check that the parsers' columns exist

The most common break after a new delivery is a renamed or missing column. Compare the columns
every parser reads with the file's header, and print only the difference:

```python
import csv, json, re, sys

def load(path):                     # config files allow // comments and trailing commas
    text = re.sub(r"^\s*//.*$", "", open(path).read(), flags=re.M)
    return json.loads(re.sub(r",(\s*[}\]])", r"\1", text))

def wanted(node, out):
    if isinstance(node, dict):
        for k, v in node.items():
            if k == "column" and isinstance(v, str): out.add(v)
            elif k == "columns" and isinstance(v, list): out.update(x for x in v if isinstance(x, str))
            wanted(v, out)
    elif isinstance(node, list):
        for x in node: wanted(x, out)
    return out

source, parser_files = sys.argv[1], sys.argv[2:]   # the prepared source file, then its parser file(s)
need = set()
for p in parser_files:
    wanted(load(p), need)
delim = "\t" if source.endswith((".tsv", ".txt")) else ","
header = next(csv.reader(open(source, newline=""), delimiter=delim))
print(len(header), "columns;", len(need), "read by parsers; missing:", sorted(need - set(header)) or "none")
```

Run it from the FC root, e.g. `python3 check_columns.py data/patients.csv config/parsers/patients.json`.
Columns pulled in by a join appear as `<alias>.<column>`; check those against the join table
instead. Add the table's own key columns (`id_columns`, `unique_keys`) by hand. Missing
**column names** are safe to print: they come from the config.

### Verify a computed value: recompute it independently

When a reviewer questions a derived number (a baseline, a % change), don't eyeball rows. Write a
script that recomputes the value from the source with the intended rule, compares it with what the
FC stored, and prints **only the match count** ("recomputed matches stored: 208 of 208"). Add a
second check that replays the *old* rule: it should match everywhere except the cases the fix
changed. That proves the check can tell the two rules apart.

### Read a rendered report: plots, headings and column names

A protocol's HTML output carries data in its tables, its text and its embedded downloads. To
review a report:

- **Plots:** extract the embedded PNGs and look at those. Plots can still show identifiers (axis
  labels), so never repeat them in text.
- **Text:** headings, and prose with every digit masked, are enough to check that a methods
  paragraph is present and says the right thing.
- **Downloads:** reports often embed downloads (e.g. base64 XLSX). Decode them and print only the
  column names and the row count. That's enough to confirm a requested column was added.

### Debug a plugin: write names to a file

When an R plugin fails on a missing column, write `names(df)` to a file and read that, rather
than printing rows. `print()` and `message()` output is often lost when a later chunk fails the
render. A file write survives. Column names come from the data model and are safe.

### Check a data refresh: listings and counts

- **New deliveries:** list the source folder (file names, sizes, dates) and compare it with the
  file names the download scripts expect. A script that names one exact delivery file won't notice
  a newer one.
- **Data dictionary:** summarize it per collection (type, number of variables, entities covered).
  See `dev-loop.md`.
- **Logs:** count WARN lines by message type instead of reading them; messages can quote source
  values.

## Watch for values hiding in other text

- **Error messages and stack traces** can quote a value ("Variable was not found: ...
  '<value>'"). Read them for the collection name and the error type.
- **Pasted text** (ticket descriptions, chat threads, screenshots) often contains identifiers.
  Mask identifier patterns before quoting or reusing any of it, including the user's own pastes.
- **Category names** in the data dictionary or a categorical download can be source values (an
  ID or a free-text field becomes a variable name).
