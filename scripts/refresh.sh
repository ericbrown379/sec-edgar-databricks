#!/usr/bin/env bash
# Refresh: SEC -> Unity Catalog volume -> bundle job -> local Parquet export.
#
# Needs: the Databricks CLI, authenticated (`databricks auth login`), the bundle deployed
# (`databricks bundle deploy`), and:
#   SEC_USER_AGENT  "Your Name you@example.com"  (SEC fair-access rule: declare who you are)
# Optional: SEC_CATALOG (default workspace), SEC_SCHEMA (default sec), TARGET (default prod),
#           DATABRICKS_CONFIG_PROFILE to pick a CLI profile.
set -euo pipefail

: "${SEC_USER_AGENT:?set SEC_USER_AGENT to 'Your Name your@email' (SEC requires it)}"
CATALOG="${SEC_CATALOG:-workspace}"
SCHEMA="${SEC_SCHEMA:-sec}"
TARGET="${TARGET:-prod}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VOL="dbfs:/Volumes/$CATALOG/$SCHEMA"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "1/4 download from SEC"
curl -fsSL --retry 3 -A "$SEC_USER_AGENT" -o "$TMP/companyfacts.zip" \
  https://www.sec.gov/Archives/edgar/daily-index/xbrl/companyfacts.zip
curl -fsSL --retry 3 -A "$SEC_USER_AGENT" -o "$TMP/company_tickers.json" \
  https://www.sec.gov/files/company_tickers.json

echo "2/4 upload to $VOL/raw"
# First run only: the volume must exist before the upload. Both fail harmlessly if it does.
databricks schemas create "$SCHEMA" "$CATALOG" >/dev/null 2>&1 || true
databricks volumes create "$CATALOG" "$SCHEMA" raw MANAGED >/dev/null 2>&1 || true
databricks fs cp --overwrite "$TMP/companyfacts.zip" "$VOL/raw/companyfacts.zip"
databricks fs cp --overwrite "$TMP/company_tickers.json" "$VOL/raw/company_tickers.json"

echo "3/4 run the bundle job (waits for it to finish)"
cd "$ROOT"
databricks bundle run sec_edgar_fundamentals -t "$TARGET" \
  --params "catalog=$CATALOG,schema=$SCHEMA"

echo "4/4 pull the export"
rm -rf "$ROOT/data/fundamentals_quarterly"
mkdir -p "$ROOT/data"
databricks fs cp --recursive --overwrite \
  "$VOL/export/fundamentals_quarterly" "$ROOT/data/fundamentals_quarterly"
echo "Parquet export in data/fundamentals_quarterly/"
