## import

Import new transactions from one or more data files to the main journal.
Or with no arguments, import from the rules files in `rules/`.

```flags
Flags:
  -g --get                  fetch new data first by running the get command
     --catchup              just mark all transactions as already imported
     --dry-run              just show the transactions to be imported
     --to=FILE              append to this journal file, not the main one
     --layout=hledger1|COL  how should posting amounts be aligned ?
                            hledger1 - right-align amounts, as in hledger 1
                            COL      - align decimal marks at column COL
                            (default: 53)
```

This command detects new transactions in one or more data files specified as arguments,
and appends them to the main journal. <!-- Existing entries will not be changed. -->

You can import from any input file format hledger supports,
but CSV/SSV/TSV files, downloaded from financial institutions, are the most common import source.

The import destination is the default journal file, or another specified
in the usual way with `$LEDGER_FILE` or `-f/--file`. It should be in journal format.
The new transactions are appended to its main file, or with `--to`, to another of its files
(see [Importing to an included file](#importing-to-an-included-file)).

Before writing anything, `import` checks that the journal will still be readable
with the new transactions added, as the next read with the same options will check it
(eg balance assertions must pass, lots must be valid, and with `--strict`, the strict checks must pass).
If not, it shows the error and imports nothing (and updates no `.latest` files).
A dry run does this check too.

Examples:

```cli
$ hledger import bank1-checking.csv bank1-savings.csv
```
```cli
$ hledger import *.csv
```

A file argument can be a [glob pattern](#include-directive), which hledger expands itself.
So `import *.csv` works on Windows too, where CMD and PowerShell leave wildcards to the program.
On unix the shell usually expands them first; you can quote a pattern to let hledger do it instead.
A pattern which matches no files is an error.

### Default import sources

If `import` is run with no file arguments, it looks in the journal's
`rules/` directory (next to the main journal file) and imports from every
`.rules` file found there, in alphabetical order.
Files whose name begins with `.` or `_` are skipped:
the `_` prefix is for rules files that are either disabled,
or shared/common rules `include`d by other rules files and not meant to be read directly.

So a typical setup might be:

```
~/finance/2026.journal
~/finance/rules/bank1-checking.rules
~/finance/rules/bank1-savings.rules
~/finance/rules/_common.rules       # included by others, not read directly
~/finance/rules/_brokerage.rules    # disabled
```

and `hledger import` reads `bank1-checking.rules` then `bank1-savings.rules`.

If the `rules/` directory does not exist or contains no usable `.rules` files,
import reports an error.

### Fetching new data first

With `-g/--get`, `import` runs the [`get`](#get) command first,
which runs your `data/getdata` and `prices/getprices` scripts (if any) 
to download new transaction and price data.
The import then proceeds normally, with the new transaction data (if any)
readable by your rules files' `source` rules.
If a script fails, there's a warning, and `import` continues with whatever was downloaded.
But if `getdata` can't be run at all (it's not executable, or a command it needs is not installed),
`import` stops with an error, importing nothing.

### Import dry run

It's useful to preview the import by running first with `--dry-run`,
to sanity check the range of dates being imported,
and to check the effect of your conversion rules if converting from CSV.
Eg:

```cli
$ hledger import bank.csv --dry-run
```

A dry run archives no data files and updates no `.latest` or `.seen` files.
With `-g`, the `get` command does a dry run too.
But [`source`](#source) rules' data cleaning and data generating commands do run,
since their output is needed for the preview; so these should be safe to repeat.

The dry run output is valid journal format, so hledger can re-parse it.
If the output is large, you could show just the uncategorised transactions like so:

```cli
$ hledger import --dry-run bank.csv | hledger -f- -I print unknown
```

You could also run this repeatedly to see the effect of edits to your conversion rules:

```cli
$ watchexec -- "hledger import --dry-run bank.csv | hledger -f- -I print unknown"
```

Once the conversion and dates look good enough to import to your journal, 
perhaps with some manual fixups to follow, you would do the actual import:

```cli
$ hledger import bank.csv
```

### Overlap detection

Reading CSV files is built in to hledger, and not specific to `import`;
so you could also import by doing `hledger -f bank.csv print >>$LEDGER_FILE`.

But `import` is easier and provides some advantages. 
The main one is that it avoids re-importing transactions it has seen on previous runs. 
This means you don't have to worry about overlapping data in successive downloads of your bank CSV;
just download and `import` as often as you like, and only the new transactions will be imported each time.

There is a choice of methods for this, selected by the rules file's [`dedup`](#dedup) rule:

1. date-based overlap detection, which saves the latest date (and its count) in a `.latest` file (the default method)
2. uid-based [deduplication](#deduplication), which saves all uids seen (and their counts) in a `.seen` file
3. none, if you select the new records yourself (eg in a [`source`](#source) rule's data cleaning command)

They each have strengths, and which is best depends on how your bank's data updates behave.
A downside of 2 is that you have to preserve the full history of uids,
otherwise you risk importing duplicates if you reimport old downloads.
(Unlike 1, where reimporting old data is always harmless.)

We don't call overlap detection "deduplication", as it doesn't recognise individual records
(that's often not possible with bank CSV, but see [Deduplication](#deduplication) below).
Instead, `import` remembers the latest date processed previously in each CSV file (saving it in a hidden file), and skips any records prior to that date.
This works well for most real-world CSV, where:

1. the data file name is stable (does not change) across imports
2. the item dates are stable across imports
3. the order of same-date items is stable across imports
4. the newest items have the newest dates

(Occasional violations of 2-3 are often harmless; you can reduce the chance of disruption by downloading and importing more often.
But if your bank adds items late, with dates older than items it has already shown, violating 4,
importing more often makes it more likely that those late items will be skipped.
With such a bank, import less often, and check for missed items when reconciling (see below);
or if its CSV has unique ids, use [deduplication](#deduplication) instead.)

Overlap detection is automatic, and shouldn't require much attention from you, except perhaps at first import (see below).
But here's how it works:

- For each `FILE` being imported from:

  1. hledger reads a file named `.latest.FILE` file in the same directory, if any.
     This file contains the latest record date previously imported from FILE, in YYYY-MM-DD format.
     If multiple records with that date were imported, the date is repeated on N lines.

  2. hledger reads records from FILE.
     If a latest date was found in step 1, any records before that date,
     and the first N records on that date, are skipped.

- After a successful import from all FILEs, without error and without `--dry-run`,
  hledger updates each FILE's `.latest.FILE` for next time.

If this goes wrong, it's relatively easy to repair:

- You'll notice it before import when you preview with `import --dry-run`.
- Or after import when you try to reconcile your hledger account balances with your bank.
- `hledger print -f FILE.csv` will show all recently downloaded transactions. Compare these with your journal. Copy/paste if needed.
- Update your conversion rules and print again, if needed.
- You can manually update or remove the .latest file, or use `import --catchup FILE`.
- Download and import more often, eg twice a week, at least while you are learning.
  It's easier to review and troubleshoot when there are fewer transactions.
  (But not if your bank adds items late; see above.)

<!--
Related: 
[CSV > Working with CSV > Deduplicating, importing](#deduplicating-importing)
-->

### Deduplication

If your bank's CSV has a unique id for each record
(or some other combination of fields which identifies a record, and stays the same between downloads),
you can use deduplication instead of overlap detection, by adding a [`dedup uid`](#dedup) rule to the rules file. Eg:

```rules
dedup uid %id
```

Then `import` recognises the records it has seen before by their key (the rule's value, calculated for each record),
not by their date.
So it does not need conditions 2-4 above: it works even when the bank adds items late, or changes their order.
(The data file name must still be stable.)

Here's how it works:

- For each `FILE` being imported from:

  1. hledger reads a file named `.seen.FILE` in the same directory, if any.
     This has one line for each record previously imported from FILE (or skipped by `--catchup`):
     its date, a space, and its key.

  2. hledger reads records from FILE, and calculates each one's key.
     Records whose key was seen before are skipped.
     Keys are counted: if a key appears N times in `.seen.FILE`, the first N records with that key are skipped,
     and any more are new. So duplicate records, like a retried card payment,
     are imported once for each occurrence, whether they arrive together or in later downloads.

- After a successful import from all FILEs, without error and without `--dry-run`,
  hledger adds the new records to each FILE's `.seen.FILE`.

To see each record's key, you can run `hledger -f FILE tags _uid --values`.

Switching between overlap detection and deduplication is automatic, in both directions.
On the first import after adding a `dedup uid` or `dedup record` rule,
the `.latest` file is used one last time, then replaced by a `.seen` file listing all the records in the data.
So, that first import, or a dry run, shows the same new records as overlap detection would.
(If you suspect overlap detection was missing some, eg records that were inserted into the data late,
compare the data (`hledger -f FILE print`) with your journal before switching, and add any missing items by hand.)
On the first import after removing it (or changing it to `dedup date`),
the latest date in the `.seen` file, and its number of records, are used,
then the `.seen` file is replaced by a `.latest` file.

But changing the key (eg the `dedup uid` rule's fields, or switching between `uid` and `record`)
changes all the keys, so all the records will look new.
After such a change, run `import --catchup` (after checking with a dry run that nothing new is in the data).

Some things to be aware of:

- `.seen.FILE` must stay complete. Records whose lines are missing (deleted, or lost by restoring an older copy)
  will be imported again if they reappear in the data, eg if you import an old or longer download.
  (Overlap detection does not have this weakness: it skips everything before the latest date, whatever data it is given.)
  You can delete old lines, eg those older than a year, if no later download will include records from those dates.
  A dry run shows any re-import before it happens.

- `.seen.FILE` is more sensitive than `.latest.FILE`: it shows the dates and ids of all the records imported,
  so treat it like your data files.
  (Whole-record keys are saved as a hash, but a hash can still confirm a guessed record.)

- If the bank changes an item's id between downloads (or with whole-record keys, any of its fields),
  it will be imported twice.

- If the bank reuses ids over time, include the date in the key: `dedup uid %date %id`.

- If you remove a `dedup uid` or `dedup record` rule, and then run an hledger version which doesn't support `dedup`
  (before running a newer one), it will find no `.latest` file and will import everything.
  A dry run shows this.

If you select the new records yourself, eg with a data cleaning command, use `dedup none`.
Then `import` imports all records each time, and saves no state file.

### First import

The first time you import from a file, when no corresponding .latest (or .seen) file has been created yet,
all of the records will be imported.

But perhaps you have been entering the data manually, so you know that all of these transactions are already recorded in the journal.
In this case you can run `hledger import --catchup` once.
This will create a .latest file containing the latest CSV record date, so that none of those records will be re-imported.
(With [deduplication](#deduplication), it creates a .seen file listing all the records.)

Or, if you know that some but not all of the transactions are in the journal, you can create the .latest file yourself.
Eg, let's say you previously recorded foobank transactions up to 2024-10-31 in the journal.
Then in the directory where you'll be saving `foobank.csv`, you would create a `.latest.foobank.csv` file containing
```
2024-10-31
```

Or if you had three foobank transactions recorded with that date, you would repeat the date that many times:
```
2024-10-31
2024-10-31
2024-10-31
```

Then `hledger import foobank.csv [--dry-run]` will import only the newer records.

### Imported amounts

Journal entries added by import have the amounts that the rules (or the imported file) gave them.
A posting given no amount is written without one, and its amount is inferred when the journal is read, using the whole journal.
Eg a sale whose rules set `account3 revenues:gains` with no `amount3` gets its gain calculated from the [lots](https://hledger.org/hledger.html#lots-and-capital-gains) it sells.
Likewise, inferred costs are not added, amounts in a [commodity alias](#commodity-aliases) are not converted,
and lot postings get no lot subaccounts: the journal does those things when it is read.

### Importing balance assignments

Journal entries added by import have balance assignments' amounts made explicit.

This means that any [balance assignments](https://hledger.org/hledger.html#balance-assignments) in the imported entries would need to be evaluated.
But this generally isn't possible, as the main file's account balances are not visible during import.
So try to avoid generating balance assignments with your CSV rules, or importing from a journal that contains balance assignments.
(Balance assignments are best avoided anyway.)

But if you must use them, eg because your CSV includes only balances:
you can import with [`print`](#print), which leaves implicit amounts implicit.
(`print` can also do overlap detection like import, with the `--new` flag):

```cli
$ hledger print --new -f bank.csv >> $LEDGER_FILE
```

(If you think `import` should preserve implicit balances, please test that and send a pull request.)

### Import and commodity styles

Amounts in entries added by import will be formatted according to the journal's canonical [commodity styles](#commodity-display-style),
as declared by [`commodity` directives](#commodity-directive) or inferred from the journal's amounts.
But their decimal mark is always the one the receiving file will read them with,
as declared by a [`decimal-mark`](#decimal-mark-directive), `commodity` or [`D`](#d-directive) directive,
so that they are read back unchanged.
(And `import` checks this: if an amount would be read back differently, it stops with an error.)

Related: [CSV > Amount decimal places](#amount-decimal-places).

### Import and declarations

The new entries are read with some of the main journal's declarations in effect, as if the data file was included by the main journal:

- [Account types](#account-types). So eg an entry with [equity conversion postings](#equity-conversion-postings)
  to an account which the main journal declares as type `V` is recognised as such, and balances,
  even when the account name isn't one that hledger recognises by itself.
- [Lot tracking](#lots-and-capital-gains) (`lots:` tags on commodities and accounts). So eg a sale of a lot-tracked commodity is recognised as a disposal,
  and a gain amount written by the rules is checked against the lots, not counted when balancing the entry.
  (The new entries' lots are calculated when the whole journal is checked, after reading them, since their earlier lots are in the journal.)
- [Commodity aliases](#commodity-aliases). So eg a purchase priced in GBX and paid in GBP (`10 VOD @ 150 GBX`, `-15 GBP`) balances,
  when the main journal declares GBX as an alias of GBP.

[Account aliases](#account-aliases) are not applied when reading the new entries
(as with an included file, which gets them only after it has been read).
So they won't help an entry balance, eg by renaming an account to a conversion account; use the right account names in your CSV rules.

### Importing to an included file

If your journal is split into several files, eg a main file which includes one file per year,
you can append the new entries to one of those files with `--to`:

```cli
$ hledger -f main.journal import --to transactions/2026.journal bank.csv
```

The whole journal is still read, and checked with the new entries added,
so the entries can rely on declarations and history in the other files (eg commodity aliases, or lots bought in earlier years).
Only the place they are written to changes.
The `rules/`, `data/` and `data/archive/` directories are still the ones next to the main file.

The file must be one of the journal's files, so that the next read of the journal sees the new entries.
If it is included by a glob pattern (eg `include transactions/*.journal`), create it before the first import to it.
A relative path is relative to the current directory.

This is different from importing with `-f transactions/2026.journal`, which reads and checks that file (and any files it includes) on its own.
That works only if the file is a complete journal by itself.

You could put `--to` in an `[import]` section of your [config file](#config-files), and update it at the start of each year.

### Import archiving

When importing from a CSV rules file (`hledger import bank.rules`),
you can use the [archive rule](#archive) to enable automatic archiving of the data file.

After a successful import, the data file specified by `source` will be moved
(or data generated by a command will be saved) to an archive directory.
This can be useful for troubleshooting, detecting variations in your banks' CSV data,
regenerating entries with improved rules, etc.

The archive directory is `data/archive/`, next to the main journal file, auto-created.
The archive file name will be similar to the rules file, with a date added:
the original data file's modification date, or today's date if the data was command-generated.

The `archive` rule also causes `import` to handle `source` glob patterns differently:
when there are multiple matched files, it will pick the oldest, not the newest.

### Import special cases

#### Multiple journals in the same directory

You might want to keep each journal you are importing to in its own directory.
That way, each will have its own `rules/`, `data/`, and `data/archive/` directories (if those are used).

Otherwise, imports to the same-directory journals will potentially use
the same `rules/`, `data/` and `data/archive/` directories (depending
on commands and rules configuration).
This is not necessarily a problem; it might even be desirable in some cases.
But see below:

#### Import configurations to avoid

A few unusual workflows which you should generally avoid:

- Don't import from one input file to different journals.
  The imports' overlap detection or deduplication would overwrite the same `.latest.FILE` or `.seen.FILE` state file.
  (In effect, the journals would compete for the new records.)

- Don't import from multiple data files on the same day, reusing the same rules file for all, with `archive` enabled.
  The archived file names in `data/archive/` would clash, causing some archives to be overwritten.

- Don't do argument-less `hledger import` to more than one journal in the same directory.
  That would read from the same files in `rules/`, potentially disrupting both overlap detection and archiving.

#### Identical records

Here are two kinds of "deduplication" which `import` does not do
(and should not, because these can happen legitimately in financial data):

- Two or more of the new CSV records are identical, and generate identical new journal entries.
  (They are all imported. [Deduplication](#deduplication) counts identical records, rather than discarding them.)
- A new CSV record generates a journal entry identical to one(s) already in the journal.

#### Varying file name

If you have a download whose file name varies, you could rename it to a fixed name after each download.
Or you could use a [CSV `source` rule](#source) with a suitable glob pattern,
and import [from the .rules file](#finding-the-data).

#### Multiple versions

Say you download `bank.csv`, import it, but forget to delete it from your downloads folder.
The next time you download it, your web browser will save it as (eg) `bank (2).csv`.
The [source rule](#source)'s glob patterns are for just this situation:
instead of specifying `source bank.csv`, specify `source bank*.csv`.
Then `hledger -f bank.rules CMD` or `hledger import bank.rules` 
will automatically pick the newest matched file (`bank (2).csv`).

Alternately, what if you download, but forget to import or delete, then download again ?
Now each of `bank.csv` and `bank (2).csv` might contain data that's not in the other, and not in your journal.
In this case, it's best to import each of them in turn, oldest first
(otherwise, overlap detection could cause new records to be skipped).
Enabling [import archiving](#import-archiving) ensures this.
Then `hledger import bank.rules; hledger import bank.rules` will import and archive first `bank.csv`, then `bank (2).csv`.
