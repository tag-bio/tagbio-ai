#!/usr/bin/env bash
# Extractor (config/extractors.json): copy the newest lab delivery to the stable name config reads.
# The build passes data_dir as the last argument; run from the example-clinic-fc/ directory.
set -euo pipefail
data_dir="$1"

# Deliveries are named labs_<YYYY-MM-DD>.csv; the newest by that date wins, not by file time.
newest="$(ls deliveries/labs_*.csv | sort | tail -n 1)"

mkdir -p "$data_dir/data"
cp "$newest" "$data_dir/data/labs.csv"
echo "labs: using $(basename "$newest") -> data/labs.csv"
