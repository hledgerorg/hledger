## register

(reg)

Show postings & running total across accounts.

```flags
Flags:
     --cumulative           accumulation mode: show running total from report
                            start date (default)
  -H --historical           accumulation mode: show historical running
                            total/balance (includes postings before report
                            start date)
  -A --average              show running average of posting amounts instead
                            of total (implies --empty)
  -m --match=DESC           fuzzy search for one recent posting with
                            description closest to DESC
  -r --related              show postings' siblings instead
     --invert               display all amounts with reversed sign
     --drop=N               omit N leading account name parts
     --sort=FIELDS          sort by: date, desc, account, amount, absamount,
                            or a comma-separated combination of these. For a
                            descending sort, prefix with -. (Default: date)
  -w --width=N              set output width (default: terminal width). -wN,M
                            sets description width as well.
     --align-all            guarantee alignment across all lines (slower)
     --base-url=URLPREFIX   in html output, generate links to hledger-web,
                            with this prefix. (Usually the base url shown by
                            hledger-web; can also be relative.)
  -O --output-format=FMT    select the output format. Supported formats:
                            txt, csv, tsv, html, fods, json, svg.
  -o --output-file=FILE     write output to FILE. A file extension matching
                            one of the above formats selects that format.
     --view                 write output to FILE, or to view.FMT in hledger's
                            cache directory, and open it in the system's
                            default viewer for its format (eg a web browser for
                            html). The default format is html.
     --chart[=net,SCALE]    show a chart: instead of the table (txt), above
                            it (html), or as data (csv, tsv, json). net: also
                            draw the net total (a line, or marks in text
                            charts). SCALE: the amount that fills the chart (eg
                            1000 or 1000 USD; one per commodity), for
                            comparable charts.
```

The register command displays matched postings, across all accounts,
in date order, with their running total or running historical balance.
(See also the [`aregister`](#aregister) command, which shows matched
transactions in a specific account.)

register normally shows line per posting, but note that
multi-commodity amounts will occupy multiple lines (one line per
commodity).

It is typically used with a [query](#queries) selecting a
particular account, to see that account's activity:

```cli
$ hledger register checking
2008/01/01 income               assets:bank:checking            $1           $1
2008/06/01 gift                 assets:bank:checking            $1           $2
2008/06/02 save                 assets:bank:checking           $-1           $1
2008/12/31 pay off              assets:bank:checking           $-1            0
```

With `--date2`, it shows and sorts by secondary date instead.

Postings with a zero amount (including amounts inferred from a balance assignment)
are not shown by default; use the `--empty`/`-E` flag to see them.

For performance reasons, column widths are chosen based on the first 1000 lines;
this means unusually wide values in later lines can cause visual discontinuities
as column widths are adjusted. If you want to ensure perfect alignment, 
at the cost of more time and memory, use the `--align-all` flag.

The `--historical`/`-H` flag adds the balance from any undisplayed
prior postings to the running total.  This is useful when you want to
see only recent activity, with a historically accurate running balance:

```cli
$ hledger register checking -b 2008/6 --historical
2008/06/01 gift                 assets:bank:checking            $1           $2
2008/06/02 save                 assets:bank:checking           $-1           $1
2008/12/31 pay off              assets:bank:checking           $-1            0
```

The `--depth` option limits the amount of sub-account detail displayed.

The `--drop` option will trim leading segments from account names.

The `--average`/`-A` flag shows the running average posting amount
instead of the running total (so, the final number displayed is the
average for the whole report period). This flag implies `--empty` (see below).
It is affected by `--historical`.
It works best when showing just one account and one commodity.

The `--related`/`-r` flag shows the *other* postings in the transactions
of the postings which would normally be shown.

The `--invert` flag negates all amounts.
For example, it can be used on an income account where amounts are normally
displayed as negative numbers.
It's also useful to show postings on the checking account together with the
related account:

The `--sort=FIELDS` flag sorts by the fields given, which can be any of 
`account`, `amount`, `absamount`, `date`, or `desc`/`description`, optionally
separated by commas.
For example, `--sort account,amount` will group all transactions in each
account, sorted by transaction amount.
Each field can be negated by a preceding `-`, so `--sort -amount` will show
transactions ordered from smallest amount to largest amount.

```cli
$ hledger register --related --invert assets:checking
```

With a [reporting interval](#report-intervals), register shows
summary postings, one per interval, aggregating the postings to each account:

```cli
$ hledger register --monthly income
2008/01                 income:salary                          $-1          $-1
2008/06                 income:gifts                           $-1          $-2
```
Here too, periods with no activity, and summary postings with a zero amount, are
not shown by default; use the `--empty`/`-E` flag to see them:

```cli
$ hledger register --monthly income -E
2008/01                 income:salary                          $-1          $-1
2008/02                                                          0          $-1
2008/03                                                          0          $-1
2008/04                                                          0          $-1
2008/05                                                          0          $-1
2008/06                 income:gifts                           $-1          $-2
2008/07                                                          0          $-2
2008/08                                                          0          $-2
2008/09                                                          0          $-2
2008/10                                                          0          $-2
2008/11                                                          0          $-2
2008/12                                                          0          $-2
```

Often, you'll want to see just one line per interval.
The `--depth` option helps with this, causing subaccounts to be aggregated:

```cli
$ hledger register --monthly assets --depth 1
2008/01                 assets                                  $1           $1
2008/06                 assets                                 $-1            0
2008/12                 assets                                 $-1          $-1
```

Note when using report intervals, if you specify start/end dates these
will be adjusted outward if necessary to contain a whole number of
intervals. This ensures that the first and last intervals are full
length and comparable to the others in the report.

If you have a deeply nested account tree some reports might benefit from trimming
leading segments from the account names using `--drop`.

```cli
$ hledger register --monthly income --drop 1
2008/01                 salary                                 $-1          $-1
2008/06                 gifts                                  $-1          $-2
```

With `-m DESC`/`--match=DESC`, register does a fuzzy search for one recent posting
whose description is most similar to DESC.
DESC should contain at least two characters.
If there is no similar-enough match, 
no posting will be shown and the program exit code will be non-zero.

### Custom register output

register normally uses the full terminal width (or 80 columns if it can't detect that).
You can override this with the `--width`/`-w` option.

The description and account columns normally share the space equally
(about half of (width - 40) each). You can adjust this by adding a
description width as part of --width's argument, comma-separated:
`--width W,D` . Here's a diagram (won't display correctly in --help):
```
<--------------------------------- width (W) ---------------------------------->
date (10)  description (D)       account (W-41-D)     amount (12)   balance (12)
DDDDDDDDDD dddddddddddddddddddd  aaaaaaaaaaaaaaaaaaa  AAAAAAAAAAAA  AAAAAAAAAAAA
```
and some examples:
```cli
$ hledger reg                     # use terminal width (or 80 on windows)
$ hledger reg -w 100              # use width 100
$ hledger reg -w 100,40           # set overall width 100, description width 40
```

This command also supports the
[output destination](hledger.html#output-destination) and
[output format](hledger.html#output-format) options
The output formats supported are
`txt`, `csv`, `tsv`, `html`, `fods`, `json`, and `svg`.

### Register charts

With `--chart`, or with `svg` output (`-o FILE.svg`), it shows a chart instead.
Without a report interval, this is the running total (or average) after each posting, as a line over time;
with postings to several accounts, each account's own running total is shown too, in its account type's colour
(starting from its balance before the report period, with `-H`), at most eight of them, the smallest combined into "other".
A text chart has a row per posting, with the accounts' running totals stacked.
With a report interval, it is each account's amount in each period, as stacked bars, with the period's total.
Charts draw the overall running total (with several accounts) or the periods' totals only with `--chart=net`.
With `--chart -O csv` (or tsv or json) it shows the chart's data.
See also [Balance charts](#balance-charts).
