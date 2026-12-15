# holdings command

Specification / design notes for the `holdings` command, which shows a standard
report of investment holdings (lotful assets).

See also
- SPEC-lots.md
- hledger manual: Lots and capital gains

Status: implemented; see Phases below.

## Goal

A standard, convenient report answering "what investments do I hold right now,
what did they cost, what are they worth, how are they doing ?".

Functionally it is like a balancesheet report that is always single-period,
showing one row per holding and several useful attribute columns.
It should reuse the standard balance report machinery, supporting the usual
row-display modes: `--list` (default), `--tree`, `--depth`, `--drop`,
`--alias`, sorting, and the standard output formats (txt, csv, tsv, html,
json...).

## Rows

- Rows are the accounts holding lotful commodities (ie accounts with lot
  subaccounts), plus any query arguments to narrow them further.
  Cash and other non-lotful accounts don't appear.
- Each account gets one row per commodity held at or under it, with all
  attribute columns computed per commodity; an account holding several
  commodities gets several rows, repeating its name (#2693).
  (Lots of different commodities can even share one lot subaccount name -
  same date and cost - and still get separate rows.)
- Fully disposed commodities and accounts are hidden by default; with
  `-E/--empty` they are shown as zero-units rows, keeping their realised
  gain (and realised XIRR) visible (#2693).
  Since the totals' RGain and XIRR include them anyway (see below), when
  some are hidden a note below the table (text and html output) says how
  many: "RGain and XIRR totals include N closed position(s), not shown
  (see -E)". It counts the closed positions (an account's commodity)
  that -E would add as rows, whether or not `--lots` is used; ones merged
  into a shown row (eg by a depth limit) are not counted. Like the
  unpriced holdings note, it is shown only when there are totals.
  hledger-web's holdings page shows the same note, with a link showing
  them; there the z key and the Closed positions option toggle them.
- Lot subaccounts follow the standard `--lots` display toggle:
  hidden (aggregated into their base account) by default,
  shown as rows with `--lots`.
- A totals row is shown at the bottom (disable with `-N/--no-total`).
- The text output's title, "Holdings on DATE", can be customised with
  `--title=TEXT` or suppressed with `--title=""`.

## Columns

| Column      | Meaning                                                      | CSV/JSON field |
|-------------|--------------------------------------------------------------|----------------|
| Date        | the lot's acquisition date                                   | date           |
| Age         | how long the lot has been held, as of the report date        | age            |
| Units       | number of units held                                         | units          |
| Unit cost   | cost basis per unit ("Avg cost" on rows aggregating lots)    | unitcost       |
| Unit price  | current market price per unit                                | unitprice      |
| Total cost  | total cost basis                                             | totalcost      |
| Total value | current market value (Units x Unit price)                    | totalvalue     |
| Weight      | percentage of the portfolio's total value                    | weight         |
| UGain       | unrealised gain: Total value - Total cost                    | ugain          |
| UGain%      | unrealised gain as a percentage of Total cost                | ugainpct       |
| RGain       | realised gain from disposals so far                          | rgain          |
| XIRR        | annualised internal rate of return, like roi's IRR           | xirr           |

The cost and value columns are headed "Unit cost" (or "Avg cost"), "Unit
price", "Total cost" and "Total value", and the machine-readable fields are
prefixed unit/total likewise, so that the per-unit and total amounts can't
be confused (2026-10; they were "Price", "Cost", "Value" and
price/cost/value before). "Total value" rather than "Total price", since a
price is per unit throughout hledger (P directives, market prices), and
market value is the usual name for units x price.

Notes:
- On rows aggregating multiple lots, Date and Age are blank,
  and Unit cost shows the average cost. The column's title matches the
  rows displayed (`unitCostHeading`): "Unit cost" when they are all lots
  showing their own cost; "Avg cost" when none are (position rows,
  including depth-clipped ones, and lots of AVERAGE/AVERAGEALL pools,
  whose per-lot rows show the pool average); "Unit/Avg cost" when both
  kinds are displayed, eg in tree mode with `--lots`, which shows
  position rows above their lots. Account heading rows and the totals
  row, averages in every mode, don't affect it (#2789).
  The pool average is computed from all of the pool's lot postings up to
  the report date, whatever the query (`journalAveragePoolTotals`, shared
  with close): so an AVERAGEALL pool's average is the same when the query
  shows only some of its accounts.
  (Alternatives considered for aggregated Date/Age: oldest lot's date/age,
  a date range, quantity-weighted average age.)
- A lot's cost basis is parsed from its subaccount name. When the name has
  no cost part (AVERAGE/AVERAGEALL lots' names omit it, staying stable
  across re-averaging), the pool's running average as of the report end
  date is used instead: sum of quantity x unit cost basis over the pool's
  lot postings (acquisitions carry their acquisition cost,
  disposals/transfers the then-current average), divided by total units.
  This sum is only valid over a whole pool - the base account's lots for
  AVERAGE, all accounts' for AVERAGEALL - so with `--lots`, each pool
  lot's row shows the pool average (as in the lot state, where every pool
  lot carries the current average), not its original acquisition cost.
- Age is shown in days, or from one year in years with one decimal digit,
  eg `44d`, `1.1y`, approximating years as 365 days. (A long/short-term
  capital gains indicator could be added later.) The csv/json outputs
  keep age as a number of days.
- Weight is each row's value as a percentage of the portfolio's total
  value. That total counts the priced holdings only: an unpriced holding
  has a blank Weight and doesn't blank the others' (the totals row then
  shows the priced lines' Weight, though no Total value). All weights are
  blank if the priced holdings are valued in more than one commodity.
  Lines hidden by `balance:` or `change:` terms still count in the portfolio's total value here.
- RGain sums each dispose posting's cost basis minus its transacted cost
  (for a sale, the proceeds minus the basis of the units sold; for a short
  cover, the short-sale basis minus the buying cost), for the row's
  commodity's lots in the row's own scope
  (see below). Fully disposed lots, commodities and accounts have no row
  of their own by default (`-E` shows them as zero-units rows), but
  their realised gains and cashflows are always included in the totals
  row, whose RGain and XIRR cover all lots within the query and end date,
  whatever rows are displayed - so the totals are the same in list or
  tree mode, with or without `--lots` or `-E` (#2769). (Until 2026-10,
  the totals covered only the displayed rows' base accounts, so a fully
  disposed account's gains were included only with `-E`, or in tree mode
  when a parent row covered it.) The totals row's RGain can therefore
  exceed the sum of the RGain cells shown.
- XIRR solves for the annualised rate of return implied by the holding's
  dated cashflows (acquisitions at transacted or basis cost, disposals at
  proceeds) plus its current value, like roi's IRR (using ridders,
  rate**(days/365.25)); it thus includes realised gains. A cashflow with
  no transacted cost (a transfer between accounts, an opening balance) is
  dated on the lot's acquisition date (no earlier than the report start
  date), not the posting's, so a receiving account measures from
  acquisition like its UGain and Age; a transfer's two flows still cancel
  in the totals. Blank when
  unpriced, when cashflow commodities differ from the value commodity
  (eg under -X), or when unsolvable; and when the cashflows (from the
  earliest, which with a start date may be the opening value) span less
  than a year to the report date, since annualising a shorter period's
  return extrapolates it, often to a huge rate (as GIPS also forbids).
  (Until 2026-12, short periods were annualised: eg 1865% for a 44% gain
  in 75 days.) Periodic reports omit the XIRR column from their tables
  (not csv/tsv/json) when no period has one.
  The final cashflow is the displayed Total value, treated as received at the
  report date (even if `--value` priced it at a different date) -
  consistent with the Total value and UGain columns.
  Also blank for a short position (negative final value, or when closed,
  money received in the earliest flow): its flows are a long position's
  with the signs reversed, which the rate equation can't distinguish, so
  it would show a winning short as a loss.
- Short positions (lots in liability accounts, see SPEC-lots) show
  negative Units, Total cost and Total value; UGain is positive when the price has
  fallen, and UGain% is relative to the cost's magnitude so it keeps that
  sign; Weight is negative (a short is negative exposure).
- Rows with no known market price show blank Unit price, Total value and gain columns,
  rather than pretending the gain is zero.
- Amounts are displayed normalised to their commodity's display precision
  by default (unlike lot names, which can show more precision);
  `--round` can select another rounding strategy (default: hard).
- The percent columns (Weight, UGain%, XIRR) are shown with 1 decimal
  digit, or with the display style of the "%" commodity if any
  (eg by a commodity directive or `-c '0.00 %'`), so their precision and
  symbol placement can be customised. The csv/tsv/json outputs keep
  bare percent numbers.
- With colour, the text tables (single and multi-period) show the gain
  columns (UGain, UGain%, RGain, XIRR) green when positive and red when
  negative, in the body and totals rows. Cells are built as WideBuilders
  coloured with colorB, which keeps their width, so columns stay aligned;
  the html and fods tables are built uncoloured. Other columns are not
  coloured (not even negative amounts, eg a short position's).
- The totals row (shown unless -N) shows the commodity-independent
  columns: Total cost, Total value, Weight (100%), UGain, UGain%, RGain, XIRR;
  and, when the holdings are all in one commodity, the total Units
  (a multi-commodity total would widen the column for everyone)
  and the overall average cost per unit (which additionally requires a
  single cost commodity; a multi-commodity average is not meaningful).
  The totals Unit price cell stays blank: within one commodity it would just
  repeat the market price shown on every row.
- Possible future columns: a long/short-term capital gains indicator
  (see PLAN-gain-terms.md).

## Valuation
- Prices are market prices at the report date, from P directives, and from
  transaction costs with `--infer-market-prices`, looked up with the standard
  price oracle. Each lot is valued in its cost commodity when known
  (so UGain = Total value - Total cost is meaningful); otherwise in the default valuation
  commodity. A row's Unit price and Total value aggregate its lots' prices and values,
  showing multiple amounts when the lots' value commodities differ (like Total cost).
  Because lots are valued individually, values and value totals do not depend
  on how lots are grouped into rows (by --depth, --pivot, tree mode etc).
- A row's Unit price and Total value are blank if any of its lots has no market price.
- UGain is value minus cost per commodity, shown when the value and cost
  amounts cover the same commodities; UGain% additionally requires a
  single common commodity.
- `-V`/`-X COMM`/`--value=end|now|DATE[,COMM]` select the valuation
  commodity and/or valuation date. The cost columns (Total cost, Unit/Avg cost,
  and the cost side of UGain) are then also converted to the valuation
  commodity at the valuation date, so percent gain is unaffected by
  currency conversion. Costs with no market price to the valuation
  commodity are left unconverted (making UGain blank).
  Cashflows are not converted (that would need historical rates at each
  flow date), so XIRR is blank for holdings whose cashflows are in a
  different commodity than their value.
- `--value=then` is not supported (holdings is a snapshot report).

## Period gains

With a report start date (and no report interval), the gain columns cover
the report period instead of each holding's life; the position columns
(units, costs, price, value, Weight) are unchanged, and the title becomes
"Holdings on DATE, gains in PERIOD" (the report period, START to DATE, shown like other reports' periods). With S = the day before the start date:

- UGain = UGain at the end date - UGain at S.
- UGain% = that / (value at S + total cost at the end - total cost at S).
  With nothing held at S this is the usual UGain / cost.
- RGain = realised gains from disposals dated within the period.
- XIRR = the XIRR of: the value at S as an investment dated S, the
  period's cashflows, and the value at the end date.
- A figure is blank if a value it needs is unknown (no market price at S
  or at the end) or amounts are in several commodities.
- The same applies to lots (`--lots`), tree mode's account headings, and
  the totals row.
- The baseline is S, not the start date: the start date's own price
  change and postings belong to the period, as in other reports. So
  consecutive periods' gains add up, `-p today` shows today's gains, and
  `-b yesterday` shows two days' gains. (Measuring from the start date's
  prices instead was tried, 2026-11-14: `-b yesterday` then read naturally
  as "since yesterday's prices", but `-p today` showed nothing and each
  calendar period dropped its first day's price change.)

Implementation: `flatHoldingsReport` computes the report as of the end date
and, for the same lots, as of S (`flatHoldingsReportAt`), and
`holdingsPeriodGains` combines them, matching holdings by account and
commodity. The inner report limits realised gains and cashflows to the
period itself. With `change:`/`balance:` terms, the lots of the lines shown
at the end are the ones counted at S (`hrKeepLot`).
With a report interval, each period end's report has no start date, so the
per-period totals keep showing gains since acquisition.
Accumulation flags select the gain columns' period. In the single-date
report: `--change` (or `--cumulative`, the same there) is the default with
a start date; `-H/--historical` ignores the start date (gains since
acquisition). With a report interval, each period end's report gets:
`-H` (default) no start date; `--change` the period's start date;
`--cumulative` the first period's start date. The periodic table also has
Units, Avg cost and Unit price columns (from the totals, `htPrice` for the
price), shown only when some period has a single commodity.

With a report interval and no end date, the periods extend to today
(not just to the last posting, as in other reports), and the period
containing today ends today, so its row equals the single-date report.
Later periods, from future-dated postings, are kept.
- `-B/--cost` doesn't change the report; units always stay units. Its only
  effect: `balance:`/`change:` terms with a commodity symbol test cost (as
  displayed in Total cost) instead of market value.

## Layout examples

Scenario: two AAPL buys in assets:broker:stocks, one MSFT buy in
assets:broker:funds, a FIFO sale of 5 AAPL at $70, and P directives
(AAPL $72, MSFT $410) on the report date 2026-03-31.

Default (list mode, lot subaccounts hidden):

```
$ hledger holdings
Holdings on 2026-03-31

                      ||       Date  Age    Units  Avg cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR
======================++===============================================================================================================
 assets:broker:funds  || 2026-02-15  44d   5 MSFT      $400        $410       $2000        $2050   65.5%    $50    2.5%          22.7%
 assets:broker:stocks ||                  15 AAPL    $56.67         $72        $850        $1080   34.5%   $230   27.1%   $100  419.4%
----------------------++---------------------------------------------------------------------------------------------------------------
                      ||                                                      $2850        $3130  100.0%   $280    9.8%   $100  137.8%
```

(assets:broker:funds holds a single lot, so its Date/Age are shown even though
lots are hidden; assets:broker:stocks aggregates two lots, so they are blank.
funds has no RGain because nothing was disposed from it; stocks' $100 realised
gain appears on its row and in the totals.)

With `--lots` (lot subaccounts become rows; Avg cost becomes exact Unit cost):

```
$ hledger holdings --lots
Holdings on 2026-03-31

                                        ||       Date  Age    Units  Unit cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR
========================================++================================================================================================================
 assets:broker:funds:{2026-02-15, $400} || 2026-02-15  44d   5 MSFT       $400        $410       $2000        $2050   65.5%    $50    2.5%          22.7%
 assets:broker:stocks:{2026-01-15, $50} || 2026-01-15  75d   5 AAPL        $50         $72        $250         $360   11.5%   $110   44.0%   $100  759.2%
 assets:broker:stocks:{2026-02-01, $60} || 2026-02-01  58d  10 AAPL        $60         $72        $600         $720   23.0%   $120   20.0%         215.2%
----------------------------------------++----------------------------------------------------------------------------------------------------------------
                                        ||                                                       $2850        $3130  100.0%   $280    9.8%   $100  137.8%
```

With `--lots --tree`, positions are grouped into account sections: an
account with subaccounts or several commodities is a heading row showing
its subtree's totals (computed like the totals row), an account holding
one commodity with no subaccounts is a single combined row, and each
position's lots appear beneath it. Boring parents (no positions of their
own, a single child with holdings) are squashed as usual:

```
$ hledger holdings --lots --tree
Holdings on 2026-03-31

                        ||       Date  Age    Units  Unit cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR
========================++================================================================================================================
 assets:broker          ||                                                       $2850        $3130  100.0%   $280    9.8%   $100  137.8%
   funds                || 2026-02-15  44d   5 MSFT       $400        $410       $2000        $2050   65.5%    $50    2.5%          22.7%
     {2026-02-15, $400} || 2026-02-15  44d   5 MSFT       $400        $410       $2000        $2050   65.5%    $50    2.5%          22.7%
   stocks               ||                  15 AAPL     $56.67         $72        $850        $1080   34.5%   $230   27.1%   $100  419.4%
     {2026-01-15, $50}  || 2026-01-15  75d   5 AAPL        $50         $72        $250         $360   11.5%   $110   44.0%   $100  759.2%
     {2026-02-01, $60}  || 2026-02-01  58d  10 AAPL        $60         $72        $600         $720   23.0%   $120   20.0%         215.2%
------------------------++----------------------------------------------------------------------------------------------------------------
                        ||                                                       $2850        $3130  100.0%   $280    9.8%   $100  137.8%
```

With `--depth 2` (aggregation up the tree):

```
$ hledger holdings --depth 2
Holdings on 2026-03-31

               ||       Date  Age    Units  Avg cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR
===============++===============================================================================================================
 assets:broker ||                  15 AAPL    $56.67         $72        $850        $1080   34.5%   $230   27.1%   $100  419.4%
 assets:broker || 2026-02-15  44d   5 MSFT      $400        $410       $2000        $2050   65.5%    $50    2.5%          22.7%
---------------++---------------------------------------------------------------------------------------------------------------
               ||                                                      $2850        $3130  100.0%   $280    9.8%   $100  137.8%
```

## Implementation notes

- The holdings command receives the journal with lot detail uncollapsed,
  regardless of --lots (see maybePrepareLotDetail in Hledger.Cli.Utils);
  it aggregates lots itself.
- Rows come from a single-period, end-balances (Historical) multiBalanceReport:
  run on the lot-detailed journal with --lots (rows are lot subaccounts),
  or on the collapsed journal otherwise (rows are the base accounts).
  Rows without lots beneath them are filtered out.
  (balanceReport was considered but it is just a thin projection of
  multiBalanceReport; MBR keeps the row structure, totals and valuation
  machinery we need.)
- Per-lot units are summed from the lot subaccounts' postings
  (amount arithmetic discards cost basis, so balances alone don't suffice).
- Every column in a row is derived from the lots in the row's own scope:
  the lots at or beneath the row's account, excluding - in list mode -
  those at or beneath a deeper displayed row, which shows them itself
  (so when lots are held in both an account and its subaccount, each row
  shows just its own, and nothing is dropped or double-counted; in tree
  mode parent rows aggregate as usual). In particular Units is the sum
  of those lots, not the row's report balance, which (in a depth-clipped,
  pivoted, or tree-mode row)
  can also include a non-lot-tracked account's units - those are not
  holdings, and would disagree with the other columns.
  Each lot's cost basis is parsed back from the lot subaccount name, which by
  construction contains the acquisition date and unit cost.
- Each report row expands to one Holding record per commodity (rowHoldings
  in Holdings.hs); with -E, also zero-units records for commodities with
  realised gains but no units. All output formats (text table, csv/tsv,
  html, fods, json) render these same records, so they always agree (#2693).
- Rendering via Text.Tabular.AsciiWide as in Balance.hs.

## Phases

1. Layout mockup: skeleton `holdings` command printing the sample layout above. (done)
2. Real report in list mode: rows from the journal's lotful accounts, with
   Date, Age, Units, Unit/Avg cost and Cost columns; --lots; totals row;
   functional tests (hledger/test/holdings.test). --tree errors out. (done)
3. Valuation columns: Unit price, Total value, Gain, with market prices from the
   standard price oracle; blank when no market price is known. (done)
4. `--tree`/`--depth` behavior: parent rows aggregate the lots beneath
   them, showing only lot-tracked commodities; totals sum only the topmost
   displayed rows, avoiding double counting. (done)
5. Sorting: `-S/--sort-amount` sorts the lines (one per account and
   commodity) by Total value, largest first, independently of their
   accounts, then the unpriced lines by Total cost; with `-B`, all by
   Total cost. Tree mode sorts sibling accounts likewise by their
   subtree totals (unpriced only if none of their holdings is priced),
   keeping subtrees together, and each account's holdings as in list
   mode. Amounts in different commodities are compared by quantity
   alone. (done)
6. CSV/TSV output: one record per row and commodity, with full account
   names, age in days, bare units and gain percent numbers, Gain and
   Gain% as separate fields, and no totals records. (done)
   HTML output: like the text table, but with single-line cells, via the
   spreadsheet-cell machinery. Amount cells are right-aligned; each cell
   has a css class naming its column (plus coltotal on the totals row),
   and each commodity amount is in a span with class "amount". (done)
   FODS output: the same single-line cells, via printFods. (done)
   JSON output: an array of holding objects with the CSV fields;
   units and gain percents use hledger's usual JSON number
   encoding, missing values are null. (done)
7. Extra columns: Weight (portfolio %), humanised Age (eg 1.1y),
   Rgain (realised gain), XIRR; also added to the csv/tsv/json outputs
   (with age still numeric there). (done)
8. Docs integration: mention holdings in the manual's lot reporting
   sections (First lots example, Lot subaccounts, Lot reports).
   (done)

## Open questions

### Future-dated postings

Without an explicit report end date (eg set by -e), 
holdings includes future-dated postings in its units
(like other hledger reports), but prices are computed as of the
valuation date, and ages as of the report end date (both are today by default).
This means future positions are typically valued/aged as of today, 
future-dated lots will show a negative age, and future P directives are invisible.

An alternative was tried (2026-08-04) and rolled back: defaulting the
report end date to today (treating a missing end date as today+1 in the
lot posting query, the internal multiBalanceReport query, and the report
date), like hledger-ui's hiding of future transactions. It was judged
not worth the inconsistency with other reports, for now; the motivating
example (examples/lots/lots.journal needing -e to show prices)
was fixed instead by moving its story dates into the past. Could be
revisited if future-dated journals prove troublesome in practice.
