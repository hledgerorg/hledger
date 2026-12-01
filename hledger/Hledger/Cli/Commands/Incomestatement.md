## incomestatement

(is)

Show revenue inflows and expense outflows during the report period.
Amounts are shown with normal positive sign, as in conventional financial statements.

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
                               reports) (default)
     --cumulative              accumulation mode: accumulate amounts from
                               report start (specified by e.g. -b/--begin) to
                               column end
  -H --historical              accumulation mode: accumulate amounts from
                               journal start to column end (includes postings
                               before report start date)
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

This command displays an [income statement](http://en.wikipedia.org/wiki/Income_statement), 
showing revenues and expenses during one or more periods. 

It shows accounts declared with the `Revenue` or `Expense` type
(see [account types](https://hledger.org/hledger.html#account-types)).
Or if no such accounts are declared, it shows top-level accounts named
`revenue` or `income` or `expense` (case insensitive, plurals allowed) and their subaccounts.

Example:
```cli
$ hledger incomestatement
Income Statement 2008

                   || 2008 
===================++======
 Revenues          ||      
-------------------++------
 income:gifts      ||   $1 
 income:salary     ||   $1 
-------------------++------
                   ||   $2 
===================++======
 Expenses          ||      
-------------------++------
 expenses:food     ||   $1 
 expenses:supplies ||   $1 
-------------------++------
                   ||   $2 
===================++======
 Net:              ||    0 
```

This command is a higher-level variant of the [`balance`](#balance) command,
and supports many of that command's features, such as multi-period reports.
It is similar to `hledger balance '(revenues|income)' expenses`,
but with smarter account detection, and revenues/income displayed with
their sign flipped.

This command also supports the
[output destination](hledger.html#output-destination) and
[output format](hledger.html#output-format) options
The output formats supported are
`txt`, `csv`, `tsv`, `html`, `json`, and `svg` (a chart; see [Balance charts](#balance-charts)).
