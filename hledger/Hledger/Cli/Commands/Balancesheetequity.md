## balancesheetequity

(bse)

Show a [balance sheet](https://en.wikipedia.org/wiki/Balance_sheet), 
with historical ending balances of asset, liability and equity accounts.
Amounts are shown with normal positive sign, as in conventional
financial statements.

```flags
Flags:
     --sum                     calculation mode: show sum of posting amounts
                               (default)
     --valuechange             calculation mode: show total change of value
                               of period-end historical balances (caused by
                               deposits, withdrawals, market price
                               fluctuations)
     --gain                    calculation mode: show unrealised capital
                               gain/loss (historical balance value minus cost
                               basis)
     --count                   calculation mode: show the count of postings
     --change                  accumulation mode: accumulate amounts from
                               column start to column end (in multicolumn
                               reports)
     --cumulative              accumulation mode: accumulate amounts from
                               report start (specified by e.g. -b/--begin) to
                               column end
  -H --historical              accumulation mode: accumulate amounts from
                               journal start to column end (includes postings
                               before report start date) (default)
  -l --flat                    list/tree mode: show accounts as a flat list
                               (default). Amounts exclude subaccount amounts,
                               except where the account is depth-clipped.
  -t --tree                    list/tree mode: show accounts as a tree.
                               Amounts include subaccount amounts.
     --drop=N                  in list mode, omit N leading account name
                               parts
     --declared                include non-parent declared accounts (best
                               used with -E)
  -A --average                 show a row average column (in multicolumn
                               reports)
  -T --row-total               show a row total column (in multicolumn
                               reports)
     --summary-only            display only row summaries (e.g. row total,
                               average) (in multicolumn reports)
  -N --no-total                omit the final total row
     --no-elide                in tree mode, don't squash boring parent
                               accounts; in list mode, also show parent
                               accounts (usually zero, hidden without -E)
     --full-names              in tree mode, show full account names instead
                               of indented leaf names
     --format=FORMATSTR        use this custom line format (in simple
                               reports)
  -S --sort-amount             sort by amount instead of account code/name
  -% --percent                 express values in percentage of each column's
                               total
     --layout=ARG              how to show multi-commodity amounts:
                               'wide[,WIDTH]': all commodities on one line
                               'tall'        : each commodity on a new line
                               'bare'        : bare numbers, symbols in a
                               column
     --base-url=URLPREFIX      in html output, generate hyperlinks to
                               hledger-web, with this prefix. (Usually the base
                               url shown by hledger-web; can also be relative.)
  -O --output-format=FMT       select the output format. Supported formats:
                               txt, html, csv, tsv, json, svg.
  -o --output-file=FILE        write output to FILE. A file extension
                               matching one of the above formats selects that
                               format.
     --view                    write output to FILE, or to view.FMT in
                               hledger's cache directory, and open it in the
                               system's default viewer for its format (eg a web
                               browser for html). The default format is html.
     --chart[=KIND,net,SCALE]  show a chart: instead of the table (txt),
                               above it (html), or as data (csv, tsv, json).
                               KIND: diverging (sections above and below zero;
                               the default) or grouped (sections side by side).
                               net: also draw the net total (a line, or marks
                               in text charts). SCALE: the amount that fills
                               the chart (eg 1000 or 1000 USD; one per
                               commodity), for comparable charts.
  -w --width=N                 with --chart: draw the chart N characters wide
                               (default: the terminal width)
```

This report shows accounts declared with the `Asset`, `Cash`, `Liability` or `Equity` type
(see [account types](https://hledger.org/hledger.html#account-types)).
Or if no such accounts are declared, it shows top-level accounts named
`asset`, `liability` or `equity` (case insensitive, plurals allowed) and their subaccounts.

Example:
```cli
$ hledger balancesheetequity
Balance Sheet With Equity 2008-12-31

                    || 2008-12-31 
====================++============
 Assets             ||            
--------------------++------------
 assets:bank:saving ||         $1 
 assets:cash        ||        $-2 
--------------------++------------
                    ||        $-1 
====================++============
 Liabilities        ||            
--------------------++------------
 liabilities:debts  ||        $-1 
--------------------++------------
                    ||        $-1 
====================++============
 Equity             ||            
--------------------++------------
--------------------++------------
                    ||          0 
====================++============
 Net:               ||          0 
```

This command is a higher-level variant of the [`balance`](#balance) command,
and supports many of that command's features, such as multi-period reports.
It is similar to `hledger balance -H assets liabilities equity`,
but with smarter account detection, and liabilities/equity displayed with
their sign flipped.

This report is the easiest way to see if the [accounting equation] (A+L+E = 0) is satisfied.
To help with this, it shows two calculated rows in Equity:

- **Retained earnings:** revenues and expenses not yet moved to equity by a [`close --retain`](#close---retain),
  as if they had been. This is shown in `equity:retained earnings`, together with anything already retained there.
  (If you retain to a different account, with `--close-acct`, the not yet retained part still appears in `equity:retained earnings`.)

- **Unrealised gain:** when showing market value (`-V`, `-X`, or `--value=end`, `now` or a date),
  the market value of amounts with a cost, minus that cost, which is the difference valuation makes.
  So a valued report balances as it would at cost, and shows how much of the net worth is unrealised gain (or loss).
  This is shown in your declared [UnrealisedGain](#account-types) (`U`) account, or `equity:unrealised gain`.
  (It's not shown with `--value=then`, which values each posting on its own date.)
  Costs represented by [equity conversion postings](#equity-conversion-postings) (written, or added by `--infer-equity`) need no offset:
  there, the conversion accounts show the unrealised gain.

In hledger-web, and in HTML output with `--base-url`, figures link to the register of the postings they sum.
So retained earnings figures link to the revenues and expenses (and anything already retained),
and the Equity total and Net link to registers including those too.
Unrealised gain figures come from valuation, not postings, so they have no register, and nor do the totals including them.

If the total is still not zero:

- Without valuation, transactions balanced by a [cost](#costs) (eg a purchase of shares) leave their commodities unbalanced.
  Show cost with `-B`, or market value with `-V`, or add [equity conversion postings](#inferring-equity-conversion-postings) with `--infer-equity`.
- A small amount left over, with `-B` or `-V`, can be the accumulated rounding of costs that don't quite match the amounts paid
  (see [Accumulated imbalances](#accumulated-imbalances)).
- Or you may have postings to accounts with no account type (see [`accounts --types`](#accounts)).

If you track multiple entities in the journal - eg account names like `revenues:business:*` and `revenues:personal:*` -
the calculated rows combine all entities, and don't have the entity in their account names,
so an account query like `hledger bse business` would leave them out.
Instead, tag each entity's level 2 accounts
(eg `account revenues:business  ; entity:business`; subaccounts inherit the tag),
and filter by that tag, eg `hledger bse -V tag:entity=business`.
(The postings used to calculate retained earnings and unrealised gain inherit the tags of
the postings they were derived from, even though the account name is different.)

This command also supports the
[output destination](hledger.html#output-destination) and
[output format](hledger.html#output-format) options
The output formats supported are
`txt`, `csv`, `tsv`, `html`, `json`, and `svg` (a chart; see [Balance charts](#balance-charts)).

[accounting equation]: https://plaintextaccounting.org/FAQ#what-is-the-accounting-equation
