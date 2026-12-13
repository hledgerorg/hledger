## stats

Show journal and performance statistics.

```flags
Flags:
  -q --oneline              show a single line of output
  -v --verbose              show more detailed output
  -o --output-file=FILE     write output to FILE.
```

The stats command shows summary information for the whole journal, or
a matched part of it. With a [reporting interval](#report-intervals),
it shows a report for each report period. 

It also shows some performance statistics:

- how long the program ran for
- the number of transactions processed per second
- the megabytes of input processed per second
  (this depends less on the data's shape, eg for a journal with many market prices)
- the most system memory the program used (when available)

By default, the output is reasonably discreet; 
it reveals the main file name, your activity level, and the speed of your machine.

With `-v/--verbose`, more details are shown:
the full paths of all files, and the names of the commodities you work with.

"Commodities" counts the commodities used in the period's transactions.
"Market prices" counts the P directives in the period, and the commodities they give prices for
(which can be many more, eg with a downloaded price feed).
Where the requested period is open-ended, prices before or after the transactions are counted too,
so with no period, all of them are.

With `-q/--oneline`, only one line of output is shown, in a machine-friendly
tab-separated format: the program version, the main journal file name,
and the performance stats,

The run time of `stats` is similar to that of a balance report.

Example:

```cli
$ hledger stats -f examples/1ktxns-1kaccts.journal 
Main file           : .../1ktxns-1kaccts.journal
Included files      : 0
Txns span           : 2000-01-01 to 2002-09-27 (1000 days)
Last txn            : 2002-09-26 (7827 days ago)
Txns                : 1000 (1.0 per day)
Txns last 30 days   : 0 (0.0 per day)
Txns last 7 days    : 0 (0.0 per day)
Payees/descriptions : 1000
Accounts            : 1000 (depth 10)
Commodities         : 26
Base currency       : B
Market prices       : 1000 (1 commodity)
Runtime stats       : 0.04 s elapsed, 28458 txns/s, 4.5 MB/s, 10 MB used
```

```cli
$ hledger stats -q -f examples/10ktxns-1kaccts.journal
2.0.99-g130a619db-20261212, mac-aarch64	10ktxns-1kaccts.journal	0.12 s elapsed	82723 txns/s	13.4 MB/s	55 MB used
```

This command supports
the [-o/--output-file](hledger.html#output-destination) option
(but not [-O/--output-format](hledger.html#output-format)).
