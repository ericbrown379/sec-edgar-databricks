# SEC EDGAR fundamentals on Databricks

Quarterly fundamentals for every US SEC filer, built with PySpark on Databricks from SEC's free
XBRL bulk file (`companyfacts.zip`). One row per ticker per fiscal quarter: trailing twelve month
flows, period-end balance sheet, ratios, and per-share values, stamped with the date the market
could first have known them.

The job is defined as code with a Databricks Declarative Automation Bundle and runs on serverless
jobs compute (it was built on Databricks Free Edition).

```
SEC companyfacts.zip ──curl──> UC volume raw/ ──01──> bronze_facts   (1 row per XBRL fact)
                                              │       dim_ticker
                                              └─02──> gold_fundamentals_quarterly
                                                      └─> export/ Parquet ──> any downstream warehouse
```

## Results

| | |
|---|---|
| Output | about 250,000 rows, about 4,900 tickers, 10+ years per company |
| Run time | about 4 minutes end to end (01 about 3 min, 02 under 1 min) |
| First version | 42 minutes, almost all of it extracting the zip into about 18,000 small files (one object-storage write each). 01 now streams the filers into a few large newline-delimited gzip shards with parallel threads, and Spark reads one task per shard: about 10x faster |

Figures are from the run on 2026-12-09.

## Repository layout

| Path | Does |
|---|---|
| `databricks.yml` | Bundle definition: variables (`catalog`, `schema`) and `dev` / `prod` targets |
| `resources/sec_edgar_fundamentals.job.yml` | The two-task job, `ingest_companyfacts` then `fundamentals_quarterly` |
| `src/01_ingest_companyfacts.py` | Unzip, parse each filer's JSON with an explicit MAP schema, explode to one row per fact, keep only mapped concepts |
| `src/02_fundamentals_quarterly.py` | Point-in-time dedupe, discrete quarters from year-to-date cash flow, derived Q4, rolling TTM, ratios, per-share values, Parquet export |
| `src/concept_map.py` | Which XBRL tags feed which metric, with priority |
| `scripts/refresh.sh` | Download from SEC, upload to the volume, run the job, pull the export |
| `tests/` | Unit tests on the concept map (pure Python, no Spark) |
| `.github/workflows/ci.yml` | Lint and tests on every push; `bundle validate` when workspace secrets are set |

## Engineering notes

- **Point in time.** `available_date` is the filing date of the newest filing a row uses.
  Backtests join on it, not on `period_end`, so there is no look-ahead. Values are as first
  reported; later restatements are ignored on purpose.
- **Tag priority.** Companies tag the same idea differently (revenue alone has four common tags).
  Each metric lists candidates by priority in `concept_map.py`; priority 1 wins when a company
  reports more than one for the same period.
- **Cash flow in 10-Qs is year to date.** Discrete quarters are derived from the differences
  (Q2 = H1 - Q1, Q3 = 9M - H1, Q4 = FY - 9M). This took free cash flow coverage from 49 to
  about 2,950 tickers.
- **Debt from overlapping tags.** `DebtCurrent` includes commercial paper, so it wins over
  `LongTermDebtCurrent`. `total_debt` is NULL, not 0, when long-term debt is unknown.
- **Price-based multiples are left to the consumer.** The gold table carries per-share values
  (`eps_ttm`, `book_per_share`, `sales_per_share`, `fcf_per_share`, `ebitda_per_share`,
  `net_debt_per_share`); multiply by a current price to get P/E, P/B, P/S, P/FCF, EV/EBITDA.

## Output columns

One row per `(ticker, period_end)`.

- TTM flows: `revenue`, `gross_profit`, `operating_income`, `net_income`, `operating_cash_flow`,
  `capex`, `free_cash_flow`, `ebitda`
- Balance sheet at quarter end: `assets`, `equity`, `cash`, `total_debt`, ...
- Ratios: `gross_margin`, `operating_margin`, `net_margin`, `return_on_equity`, `return_on_assets`,
  `current_ratio`, `quick_ratio`, `cash_ratio`, `debt_to_equity`, `interest_coverage`,
  `ocf_to_sales`, `revenue_growth_yoy`
- Per share: listed above

## Run it

1. Install and log in to the Databricks CLI:
   `brew tap databricks/tap && brew install databricks`, then
   `databricks auth login --host <your-workspace-url>`.
2. Deploy the bundle: `databricks bundle deploy -t prod` (or `-t dev` for a personal copy whose
   job name is prefixed with your user). In the author's workspace, the prod job is bound to the
   job that ran this pipeline before it became a bundle (`databricks bundle deployment bind`),
   so deploys update that job in place and keep its run history.
3. Set `SEC_USER_AGENT="Your Name you@example.com"`. SEC's fair-access policy requires a
   declared user agent.
4. Run `scripts/refresh.sh`. It downloads the bulk file, uploads it to
   `/Volumes/<catalog>/<schema>/raw/`, runs the job and pulls the Parquet export to `data/`.
   Weekly is plenty, since filers report quarterly.

Override the catalog or schema with `SEC_CATALOG` / `SEC_SCHEMA`, or at deploy time with
`--var catalog=... --var schema=...`.

## Known gaps

- Banks and insurers report no gross profit or current assets, so those ratios come out NULL.
- IFRS filers (`ifrs-full` taxonomy) are skipped; add their tags to `concept_map.py` to include them.
- EPS is net income divided by cover-page shares, not the reported diluted EPS.
- Return on equity uses ending equity, not average, so it differs slightly from some vendors.
- Debt to equity leaves out lease liabilities, which some vendors include.
- EV/EBITDA is the weakest figure: EBITDA needs a D&A tag (about half of filers) and EV leaves out
  leases. Treat it as rough.
- Gross profit falls back to revenue minus cost of revenue when `GrossProfit` is not tagged.
- Spot-checked against a commercial data vendor for AMZN, CSCO and GE (margins, current ratio,
  P/S matched). Not yet reconciled against a 10-K.

## Data

SEC EDGAR data is public. This repository contains no data; `data/` is git-ignored.
