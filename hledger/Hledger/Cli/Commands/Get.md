## get

Fetch new transactions and market prices for the journal,
by running `getdata` and `getprices` helper scripts.
New prices are merged into prices files automatically;
new transaction data is just saved, for later conversion & import by `import`.

```flags
Flags:
     --transactions         fetch transactions only
     --prices               fetch prices only
     --dry-run              just print the commands that would be run
```

By default, this command fetches both transactions and prices.

### Phase 1: transactions data

If there is a `data/getdata` helper script next to the main journal file,
hledger runs it in the `data/` directory,
so it can save downloaded files (CSV/TSV/JSON/OFX/etc.) there.

### Phase 2: prices

If there is a `prices/getprices` helper script next to the main journal file,
hledger first guesses the journal's base currency
(the commodity most used as the target in P price directives;
or if there are no P directives, the commodity most used in postings;
or if there are no postings, "USD").
Then for each other commodity in the journal, it fetches daily market prices in the base currency,
from that commodity's earliest transaction until today,
by running `getprices BASECUR COMM START END`.
Each commodity's prices are merged into `prices/<COMM>.prices`, preserving existing prices.
(In the file name, any `/` or leading `.` in the commodity symbol is replaced by `_`.)

To save time, up to 4 commodities' prices are downloaded at once.
Some price providers reject simultaneous requests, so any downloads which fail are tried once more, one at a time.
(With `--debug`, prices are always downloaded one at a time, and are not retried.)

For reports to use these prices, your journal must include the files, eg with `include prices/*.prices`.
Prices are fetched and saved using standard currency codes, like USD.
If your journal uses a symbol instead, like $, declare the code as its [alias](#commodity-aliases),
eg: `commodity $1000.00  ; alias:USD`.

After writing prices files, `get` tells you if the journal does not include them.

### Output and errors

Progress is shown on stderr:

- `getdata`'s output is shown as it happens. Then `get` shows which files were saved (created or rewritten) in the `data/` directory.
  This doesn't mean they contain new transactions; `import` will find that out. But empty files are pointed out.
  If no files were saved, that could be normal for your script, or a sign that something went wrong.
- For prices, there is one line for each commodity, showing the number of new prices and the date of the latest one,
  then a summary.
  `getprices`' messages are shown only if it fails or provides no prices.
  If it fails, the command is shown too, so you can run it yourself to investigate.
- With `--debug`, all commands and all of the scripts' output are shown as they happen (along with hledger's other debug output).

With `--dry-run`, you can preview the commands without running them.
You can also run these commands yourself, to test your scripts.
(`getprices` just prints prices; it's `get` which merges them into the prices files.)

If a script does not exist, that phase is skipped.
If a script fails, `get` shows that and continues with the remaining work.
Such failures are often temporary (eg a price provider is unavailable), so they don't make `get` fail; just try again later.

But if a script can't be run at all, because it is not executable or a command it needs is not installed,
`get` does the remaining work and then reports an error (with a non-zero exit code).

To check that your scripts and prices files are set up correctly, you can run [`hledger setup`](#setup).

### Merging new prices

Complete historical price data can be hard to get, so the prices phase is careful to preserve older prices.
If prices files already exist, the newly fetched prices will be merged as follows:

- Prices files will be updated only if they contain nothing but P directives (or blank lines).
- New prices for dates already seen are discarded. (So if you want to replace old prices, you must delete them before running `get`.)
- If no new prices remain to be added, the prices file is left as-is.
- Otherwise, the old prices plus the new prices are saved to the file, ordered by: date, from commodity, to commodity.
  Each price keeps the number format it was written with.

### get's helper scripts

Data downloading varies for everyone, and needs to be easily customisable, so it is done via helper scripts:

#### getdata

If you want `get` to download transaction data for you,
make your own `getdata` shell script (or executable program),
and install it in the `data` directory next to your main journal file.
Create that directory if needed, and make the script executable (eg with `chmod +x data/getdata`).

It should download zero or more transaction data files into its current directory.
Anything it prints (on stdout or stderr) is shown immediately, on stderr.
When you run `get` in a terminal, the script can also ask for input, such as a password or authentication code.
(Otherwise, its standard input is empty.)
These are typically bank/brokerage CSV/TSV/SSV files, but could be anything that your hledger rules files can read.
The hledger repo's [getdata](https://github.com/hledgerorg/hledger/blob/main/hledger/embeddedfiles/file-layouts/default/data/getdata)
is a stub you can start from, with commented examples.
For a walkthrough, see [Automating downloads](https://hledger.org/automating-downloads.html).

You can install this, and the `getprices` script below, with [`hledger init --template get DIR`](#init),
where DIR is the directory containing your main journal file.
(Or if you are starting a new journal, `hledger init` will install them.)

If something goes wrong, it should exit with a non-zero exit code, and `get` will show a warning.
`import --get` will still import whatever was downloaded.
So if you download from several places, it's best to continue after one fails, and exit with the error at the end.
Also, a failed download should not replace the previously downloaded file with an empty or partial one.
(The stub's `fetch` function takes care of these, if the download command exits with an error, or prints nothing, when it fails.
Eg with `curl`, use the `-f` flag; otherwise an error page could be saved as data.)
If it exits with 127 (the shell's code for a command not found), `get` will report an error, and `import --get` will not import.

#### getprices

If you want `get` to download historical market prices (useful for currency conversions, and value or gains reports),
install a `getprices` script in the `prices` directory next to your main journal file.

You can start with the hledger repo's [getprices](https://github.com/hledgerorg/hledger/blob/main/hledger/embeddedfiles/file-layouts/default/prices/getprices), customising it if needed.
By default, this script gets

- currencies' prices from [Frankfurter](https://frankfurter.dev), a free service providing rates from central banks. This needs `curl`.
- cryptocurrencies' prices from CoinMarketCap, and stocks' and other prices from Yahoo Finance.
  These need [pricehist](https://github.com/chrisberkhout/pricehist), a python tool which you can install with eg `uv tool install pricehist`.

If you use other providers, some of them require an API key, or limit the commodity pairs, history, or number of requests available for free.

Or, you can make your own `getprices` script. It should accept 3-4 arguments:

- ISO code for the base currency
- ISO code for the commodity to be priced
- ISO start date
- optional ISO end date (default: today)

and print P directives on stdout (or nothing, if it has no prices for that commodity).
Anything it prints on stderr is shown only if it fails or provides no prices, or with `--debug`.
So it should not ask for input; get any API keys from environment variables or a password manager.
Several copies of it can be running at once, so if it writes any temporary files, their names should be unique (eg use `mktemp`).
If something goes wrong, it should exit with a non-zero exit code;
or with 127 (the shell's code for a command not found) if a command it needs is not installed.
In that case `get` will still try the other commodities, but will report an error at the end.

#### Updating getprices

(This is about a security problem in old versions. For updating the scripts generally,
see [Updating the scripts](https://hledger.org/automating-downloads.html#updating-the-scripts).)

The `getprices` script provided with hledger 2.0 and 2.0.1 had a security problem:
it could run shell commands contained in a commodity symbol.
Upgrading hledger does not update your copy of the script.
So if you have one of these, `get` will show a warning,
and will not fetch prices for commodities whose symbol contains special characters.
To fix this:

1. Rename your old `prices/getprices` script.
2. Install the new version: `hledger init --template get DIR`, where DIR is the directory containing your main journal file.
3. Copy any customisations from your old script to the new one (but not the line containing `eval`).
