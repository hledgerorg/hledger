% hledger(1)
% _author_
% _monthyear_

m4_dnl  Lines beginning with m4_dnl are comments. See help at end of file.
m4_dnl  The macro below includes the content only in the web format:
_notinfo_({{
# NAME
}})

hledger - a robust, friendly plain text accounting app (command line version).

_notinfo_({{
# SYNOPSIS
}})

`hledger`\
or\
`hledger COMMAND [OPTS] [ARGS]`

_notinfo_({{
# DESCRIPTION
}})

_hledgerdescription_

This manual is for hledger's command line interface, version _version_.
It also describes the common options, file formats and concepts used by all hledger programs. 
It might accidentally teach you some bookkeeping/accounting as well!
You don't need to know everything in here to use hledger productively,
but when you have a question about functionality, this doc should answer it.
It is detailed, so do skip ahead or skim when needed.
You can read it on hledger.org, or as an info manual or man page on your system.
You can also open a built-in copy, at a point of interest, by running\
`hledger help [TOPIC]`.

The main function of the hledger CLI is
to read plain text files describing financial transactions,
crunch the numbers,
and print a useful report or chart on the terminal (or save it as HTML, CSV, JSON, SQL or SVG).
Many reports are available, as subcommands.
hledger will also detect other `hledger-*` executables as extra subcommands.

hledger usually _inputfiles_

Here is a small journal file, describing some starting balances and two transactions:

```journal
2025-01-01 * opening balances
  assets:bank:checking             $1000 = $1000
  assets:cash                       $100 = $100
  liabilities:creditcard            $-50 = $-50
  equity:opening/closing balances

2025-01-10 * gift received
  income:gifts                      $-20
  assets:cash                        $20

2025-01-12 farmers market
  assets:cash                       $-13
  expenses:food                      $13
```

Transactions are dated movements of money (etc.) between two or more *accounts*:
bank accounts, your wallet, revenue/expense categories, people, etc.
You can choose any account names you wish, using `:` to indicate subaccounts.
There must be at least two spaces between account name and amount.
Positive amounts are inflow to that account (*debit*), negatives are outflow from it (*credit*).
(Some reports show revenue, liability and equity account balances as negative numbers
as a result; this is normal.)

Some details from this example:
the first entry records your real-world balances on a starting date,
with the equity account absorbing the difference (its amount is inferred);
the `= AMOUNT` parts are optional [balance assertions](#balance-assertions), for extra error checking;
the `*` after a date is an optional [status](#status) mark, meaning "cleared";
and the currency symbols are optional, but a good habit.

hledger’s add command can help you add transactions,
or you can install other data entry UIs like hledger-web or hledger-iadd.
For more extensive/efficient changes, use a text editor:
Emacs + ledger-mode, VIM + vim-ledger, or VS Code + hledger-vscode
are some good choices (see <https://hledger.org/editors.html>).

To get started, run `hledger add` and follow the prompts,
or save some entries like the above in `$HOME/.hledger.journal`,
then try commands like:
```cli
$ hledger print -x
$ hledger aregister assets
$ hledger balance
$ hledger balancesheet
$ hledger incomestatement
$ hledger incomestatement -M --chart
```
Run `hledger` to list the commands.

In this manual, we'll cover all of hledger's functionality in detail.
For a more gentle step by step introduction, see [hledger by example](https://hledger.org/hbe.html),
or for a faster intro, the [5 minute quick start](https://hledger.org/5-minute-quick-start.html).

For tips on configuring a default journal file, reconciling with your bank, closing a file at end of year,
or migrating between hledger 1 and 2, see [PART 6: COMMON TASKS](#part-6-common-tasks).

# PART 1: USER INTERFACE

# Input

hledger reads one or more data files, each time you run it. 
You can specify a file with `-f`, like so
```cli
$ hledger -f FILE [-f FILE2 ...] print
```

Files are most often in hledger's [journal format](#journal), with the `.journal` file extension (`.hledger` or `.j` also work);
these files describe transactions, like an accounting general journal.

When no file is specified, hledger looks for `.hledger.journal` in your home directory.

But most people prefer to keep financial files in a dedicated folder, perhaps with version control.
Also, starting a new journal file each year is common (it's not required, but helps keep things fast and organised).
So we usually configure a different journal file, by setting the `LEDGER_FILE` environment variable,
to something like `~/finance/2023.journal`.
For more about how to do that on your system, see [Common tasks > Setting LEDGER_FILE](#setting-ledger_file).

## Text encoding

hledger expects non-ascii input to be decodable with the system locale's text encoding.
(For CSV/SSV/TSV files, this can be overridden by the [`encoding`](#encoding) CSV rule.)

So, trying to read non-ascii files which have the wrong text encoding,
or when no system locale is configured, will fail.
To fix this, configure your system locale appropriately,
and/or convert the files to your system's text encoding (using `iconv` on unix, or powershell or notepad on Windows).
See [Install: Text encoding](/install.md#text-encoding) for more tips.

hledger's output will use the system locale's encoding.

hledger's docs and example files mostly use UTF-8 encoding.

## Data formats

Usually the data file is in hledger's journal format, but it can be in any of the supported file formats, which currently are:

| Reader:                   | Reads:                                                           | Automatically used for files with extensions: |
|---------------------------|------------------------------------------------------------------|-----------------------------------------------|
| [`journal`](#journal)     | hledger journal files and some Ledger journals, for transactions | `.journal` `.j` `.hledger` `.ledger`          |
| [`timeclock`](#timeclock) | timeclock files, for precise time logging                        | `.timeclock`                                  |
| [`timedot`](#timedot)     | timedot files, for approximate time logging                      | `.timedot`                                    |
| [`csv`](#csv)             | Comma- or other delimiter-separated values, for data import      | `.csv`                                        |
| [`ssv`](#csv)             | Semicolon separated values                                       | `.ssv`                                        |
| [`tsv`](#csv)             | Tab separated values                                             | `.tsv`                                        |
| [`rules`](#csv)           | CSV/SSV/TSV/other separated values, alternate way                | `.rules`                                      |

These formats are described in more detail below.

hledger detects the format automatically based on the file extensions shown above.
If it can't recognise the file extension, it assumes `journal` format.
So for non-journal files, it's important to use a recognised file extension,
so as to either read successfully or to show relevant error messages.

You can also force a specific reader/format by prefixing the file path with the format and a colon.
Eg, to read a .dat file containing tab separated values:

```cli
$ hledger -f tsv:/some/file.dat stats
```

## Standard input

The file name `-` means standard input:

```cli
$ cat FILE | hledger -f- print
```

If reading non-journal data in this way, you'll need to write the format as a prefix,
like `timeclock:` here:

```cli
$ echo 'i 2009/13/1 08:00:00' | hledger print -f timeclock:-
```

## Multiple files

You can specify multiple `-f` options, to read multiple files as one big journal. When doing this, note that certain features (described below) will be affected:

- [Balance assertions](#balance-assertions) will not see the effect of transactions in previous files. (Usually this doesn't matter as each file will set the corresponding opening balances.)
- Some [directives](#directives) will not affect previous or subsequent files.

If needed, you can work around these by using a single parent file which [includes](#include-directive) the others (this works with CSV files too), or concatenating the files into one, eg: `cat a.journal b.journal | hledger -f- CMD`.

## Strict mode

hledger checks input files for valid data.
By default, the most important errors are detected, while still accepting
easy journal files without a lot of declarations:

- Are the input files parseable, with valid syntax ?
- Are all transactions balanced ?
- Do all balance assertions pass ?

With the `-s`/`--strict` flag, additional checks are performed:

- Are all accounts posted to, declared with an `account` directive ?
  ([Account error checking](#account-error-checking))
- Are all commodities declared with a `commodity` directive ?
  ([Commodity error checking](#commodity-error-checking))
- Are all commodity conversions declared explicitly ?

You can use the [check](#check) command to run individual checks - the ones listed above and some more.

# Commands

hledger provides various subcommands for getting things done.
Most of these commands do not change the journal file; they just read it and output a report.
A few commands assist with adding data and file management.
Some commands to start with:

- `hledger add` - add transactions, with interactive prompts
- `hledger print` - show journal entries
- `hledger aregister assets:checking` (`areg`) - show one account's transactions and running balance
- `hledger balancesheet` (`bs`) - show assets, liabilities and net worth
- `hledger incomestatement` (`is`) - show revenues and expenses

To show a summary of commands, run `hledger` with no arguments.
See also [PART 2: COMMANDS](#part-2-commands) below.

To use a particular command, run `hledger CMD [CMDOPTS] [CMDARGS]`,

- CMD is the full command name,
or its standard abbreviation shown in the commands list,
or any unambiguous prefix of the name.

- CMDOPTS are command-specific options, if any.
Command-specific options must be written after the command name.
Eg: `hledger print -x`.

- CMDARGS are additional arguments to the command, if any.
Most hledger commands accept arguments representing a [query](#queries), to limit the data in some way.
Eg: `hledger reg assets:checking`.

To list a command's options, arguments, and documentation in the terminal, run `hledger CMD -h`.
Eg: `hledger bal -h`.

## Add-on commands

In addition to the built-in commands, you can install *add-on commands*, which will also appear in hledger's commands list.
Some of these can be installed as separate packages;
others can be found in hledger's bin/ directory, documented at <https://hledger.org/scripts.html>.

Add-on commands are programs or scripts in your shell's PATH,
whose name starts with "hledger-"
and ends with no extension or a recognised extension
(".bat", ".com", ".exe", ".hs", ".js", ".lhs", ".lua", ".php", ".pl", ".py", ".rb", ".rkt", or ".sh"),
and (on unix and mac) which has executable permission for the current user.

m4_dnl Add-ons can be written in any language, but Haskell scripts or programs can
m4_dnl call hledger's code directly, which means they can do anything built-in commands can.
m4_dnl Scripts/programs in other languages can't do this, but they can use hledger's
m4_dnl command-line interface, or output formats like CSV or JSON.

You can run add-on commands directly: `hledger-ui --watch`.

Or you can run them with hledger, like built-in commands: `hledger ui --watch`. 
In this case hledger's config file will be used, so you can set custom options for the addon there.
(Before hledger 1.50, an `--` argument was needed before addon options, but not any more.)

Arguments written after the command name are passed on to the add-on unchanged,
except for the options specific to the `hledger` CLI (`--conf`, `--no-conf`, `-n`), which hledger consumes.
To send one of those to the add-on instead, write it after a `--` argument: `hledger ui -- -n`.
hledger consumes only that first `--`; later ones are passed on like any other argument.

# Options

Run `hledger -h` to see general command line help.
Options can be written either before or after the command name.
These options are specific to the `hledger` CLI:

```
Flags:
     --conf=CONFFILE        Use extra options defined in this config file. If
                            not specified, searches upward and in XDG config
                            dir for hledger.conf (or .hledger.conf in $HOME).
  -n --no-conf              ignore any config file
```

And the following general options are common to most hledger commands:

_generaloptions_

Usually hledger accepts any unambiguous flag prefix,
eg you can write `--dry` instead of `--dry-run`.

You can combine short flags which don't take arguments, eg you can write `-MAST` instead of `-M -A -S -T`.
Flags requiring an argument can't be combined in this way (`-If FILE` won't work).

If the same option appears more than once in a command line, usually the last (right-most) wins.
Similarly, if mutually exclusive flags are used together, the right-most wins.
(When flags are mutually exclusive, they'll usually have a group prefix in --help.)

With most commands, arguments are interpreted as a hledger [query](#queries) which filters the data.
Some queries can be expressed either with options or with arguments.

## Config files

You can configure default command line options and arguments conveniently in a hledger config file.
Config file options will be inserted near the start of your command line,
so you can override them with command line options.

You can specify a config file with the `--conf` option.
Otherwise, hledger will search for a default config file, in this order:

- `hledger.conf` in the current directory or above
- `.hledger.conf` in your home directory
- `hledger.conf` in your XDG config (`~/.config/hledger/hledger.conf`).

Only one config file is used. Here's a small example:

```conf
# General options, used with all hledger commands that support them.
--pretty

# Command-specific options.
[print]
--explicit --infer-costs
```

And here is a commented starter config file:
<https://github.com/hledgerorg/hledger/blob/main/hledger.conf.sample>

You can put not only options, but also arguments in a config file.

You can ignore all config files by adding the `-n`/`--no-conf` flag to the command line.
This is recommended when using hledger in scripts.
When both `--conf` and `--no-conf` options are used, the right-most wins.

Note, hledger 1 also reads config files, but some things written for hledger 2 make it stop with an error:
indented lines (including the continuation lines of a multi-line [command alias](#command-aliases)),
a `#` inside quotes, quotes around only part of an argument,
and options in a `[COMMAND]` section which that command doesn't have in hledger 1.
(hledger 1 ignores single-line command aliases, and unknown options in the general section.)
In this situation, you can run hledger 1 with `-n`, or give it a separate config file with `--conf`.

## Command aliases

In a config file you can also define command aliases: your own custom commands,
which expand to a longer command line (similar to git's aliases). (Since 2.0.)
Eg:

```conf
[alias]
p     = print
p1    = transactions
rev10 = balance type:R -2 -X$ -p 'every 10 years from 2000'
```

With this in your config file, you'll see a `rev10` command in the `hledger help commands` list,
and `hledger rev10` will run the balance command above.
Options or arguments written at the command line will be added at the end, usually overriding those in the alias;
eg `hledger rev10 -X €` will convert to `€` instead of `$`.
Command aliases can also be used in `run` command scripts and at the `repl` prompt.

Each line in an `[alias]` section should look like `NAME = COMMAND [ARGS..]`.
A command line can be continued on following lines by indenting them more than the `NAME`;
the indented lines are joined to the command line. Blank lines and comment lines within it are
ignored, so you can space it out or comment out individual lines. Eg:

```conf
[alias]
rev10 = balance
    type:R
    -2
    -X$
    -p 'every 10 years from 2000'
    # --drop 1
```

(hledger 1 can't read these continuation lines; see [Config files](#config-files).)

Command aliases override addon commands with the same name,
but they can't override builtin command names or abbreviations like `balance` or `bal`.
If the same alias name is defined more than once, the last definition wins.

An alias's command can be a hledger builtin command, addon command, or another alias.
If there's a `[COMMAND]` options section for an alias's resolved builtin command, that will also be applied.

Or if an alias's command line begins with `!`, the rest is run as a shell command
(with any extra command line arguments appended). Eg:

```conf
[alias]
git-commit = ! git commit -p
jj-commit  = ! jj commit -i
```

For safety, shell command aliases run only if defined in a trusted config file:
one you gave explicitly with `--conf`, or your user config file (`~/.hledger.conf`
or the XDG `hledger.conf`). Shell commands in a nearby automatically-found `hledger.conf`,
in the current directory or a parent directory, will not run - this prevents a config file
from an untrusted downloaded or shared directory from running arbitrary shell commands.

## Config file troubleshooting

A default config file (one which hledger finds and uses automatically, without a `--conf` option) is convenient,
but it can surprise you, eg by quietly changing report output, or breaking scripts which use hledger.
Some tips:

1. Be mindful about what you put in your config file; consider the effect on all your reports.
2. If a hledger command isn't doing what you expect, try it again with `-n`, to see if a config file is to blame.
3. Run `hledger setup` to list the currently active config file. (`setup` is not affected by config files.)
4. Add `--debug` or `--debug=8` to any command to see config/command line debug output.
5. In scripts, and in examples you share with others, add `-n` so that a config file can't change the result.
6. When you download hledger data from elsewhere, watch out for directories containing a `hledger.conf` file.
7. If hledger reports an error in a config file which should be fine, you might be running an older hledger version.
   (Since 2.0, config file errors show the hledger version; with older versions, check which hledger executables are in your PATH.)
8. A config file with errors doesn't stop help flags like `--help` or `--version` from working,
   unless they're used with a command alias defined in that file, in which case the error is reported.

# Environment

These environment variables affect hledger:

**HLEDGER_FASTPATH**
hledger parses simple journal entries with a special fast-path parser, when possible.
Setting this to `off` disables the fast path, so that all entries are parsed by the general parser,
which could be useful to rule out a parser bug.
Setting it to `check` parses each entry with both parsers, and reports an error if they disagree.
([`--debug=1`](#debug-output) shows how much of a journal was parsed by the fast path.)

**HLEDGER_LESS**
If `less` is your [pager](#paging), this variable specifies the `less` options hledger should use.
(Otherwise, `LESS` + custom options are used.)

**LEDGER_FILE**
The default journal file, to be used when no `-f/--file` option is provided.
For example, it could be `~/finance/main.journal`.
This can also be a glob pattern, eg `./2???.journal`.
(If the glob matches multiple files, only the alphanumerically first one is used.)
If LEDGER_FILE points to a non-existent file, an error will be raised.
If the value is the empty string, it is ignored.

If LEDGER_FILE is not set and `-f` is not provided, the default journal file is `$HOME/.hledger.journal`
(or if a home directory can't be detected, `./.hledger.journal`).

See also [Common tasks > Setting LEDGER_FILE](#setting-ledger_file).

**NO_COLOR**
If this environment variable exists (with any value, including empty),
hledger will not use ANSI color codes in terminal output,
unless overridden by an explicit `--color=y` or `--colour=y` option.

**LANGUAGE**, **LC_ALL**, **LC_MESSAGES**, **LANG**
When the `--lang=auto` option is used, these select the language of report titles and headings,
following the usual gettext rules: the effective locale is `LC_ALL`, else `LC_MESSAGES`, else `LANG`;
if that is `C`, `POSIX` or unset, English is used; otherwise the languages listed in `LANGUAGE`
(colon-separated) are tried first, then the effective locale.
See [Languages](#languages).

# PART 2: COMMANDS


<a name="commands-overview"></a>

Here are hledger's standard [commands](#commands).
You can list these by running `hledger help commands`, or as a more compact list by running `hledger`.
If you have installed more [add-on commands](../scripts.md), they also will be listed.

In the following command docs, each command's specific options are shown.
Most commands also support the [general options](#options) described above, though some of them might have no effect.
(Usually if there's a sensible way for a general option to affect a command, it will.)
You can list all of a command's options by running `hledger CMD -h`.

<!-- keep commands & descriptions synced with Hledger.Cli.Commands.commandsListSections, commands.m4 -->

**[User interface commands](#user-interface-commands)**

- [help](#help) (h)                                - show documentation and examples
- [repl](#repl)                                    - run multiple commands from an interactive prompt
- [run](#run)                                      - run multiple commands from a file or command line
- [ui](hledger-ui.md)                              - (if installed) run a terminal UI
- [web](hledger-web.md)                            - (if installed) run a web UI

**[Data entry commands](#data-entry-commands)**

- [add](#add)                                      - add transactions using terminal prompts
- [get](#get)                                      - fetch transaction and price data for import
- [import](#import)                                - add new transactions from other files, eg CSV files

**[Report commands](#report-commands)**

- [accounts](#accounts) (acc)                      - account names
- [activity](#activity)                            - transaction or posting counts, as a bar chart
- [aregister](#aregister) (areg)                   - an account's transactions & running balance
- [balance](#balance) (bal)                        - balance changes, end balances, gains, budgets & more
- [balancesheet](#balancesheet) (bs)               - assets, liabilities and net worth
- [balancesheetequity](#balancesheetequity) (bse)  - assets, liabilities and equity
- [cashflow](#cashflow) (cf)                       - changes in liquid assets
- [codes](#codes)                                  - transaction codes
- [commodities](#commodities) (comm)               - commodity/currency symbols
- [descriptions](#descriptions) (desc)             - transaction descriptions
- [files](#files)                                  - input files used
- [holdings](#holdings)                            - investment holdings and performance
- [incomestatement](#incomestatement) (is)         - revenues and expenses
- [notes](#notes)                                  - the note part of transaction descriptions
- [payees](#payees)                                - the payee part of transaction descriptions
- [prices](#prices)                                - market prices
- [print](#print)                                  - transaction entries, or a whole exported journal
- [register](#register) (reg)                      - matched postings & running total, across accounts
- [roi](#roi)                                      - return on investments
- [stats](#stats)                                  - journal statistics
- [tags](#tags)                                  - tag names
- [transactions](#transactions) (tx)               - transactions, in compact one-line format

**[Maintenance commands](#maintenance-commands)**

- [setup](#setup)                                  - check your hledger installation
- [init](#init)                                    - create starter journal files
- [check](#check)                                  - check that your journal is valid
- [diff](#diff)                                    - compare an account's transactions in two journals

**[Data generation commands](#data-generation-commands)**

- [close](#close)                                  - generate transactions to zero/restore/assert balances
- [rewrite](#rewrite)                              - generate postings by rule, like print --auto


m4_dnl XXX maybe later
m4_dnl _man_({{
m4_dnl For detailed command docs please see the appropriate man page (eg `man hledger-print`), 
m4_dnl or the info or web format of this manual.
m4_dnl }})
m4_dnl _notman_({{

Next, these commands are described in detail.

m4_dnl Include the command docs. Each starts with a level 2 heading.
m4_dnl (To change that, see Hledger/Cli/Commands/{*.md,commands.m4})
_commands_

<a name="common-tasks"></a>

# PART 3: DATA FORMATS

<a name="journal-format"></a>

# Journal

hledger's usual data source is a plain text file containing journal entries in hledger `journal` format.
If you're looking for a quick reference, jump ahead to the
[journal cheatsheet](#journal-cheatsheet).

This file represents an accounting [General Journal](http://en.wikipedia.org/wiki/General_journal).
The `.journal` file extension is most often used, though not strictly required.
The journal file contains a number of transaction entries,
each describing a transfer of money (or any commodity) between two or more named accounts,
in a simple format readable by both hledger and humans.

hledger's journal format is compatible with most of 
[Ledger's journal format](http://ledger-cli.org/3.0/doc/ledger3.html#Journal-Format), but not all of it.
The differences and interoperation tips are described at [hledger and Ledger](/ledger.html).
With some care, and by avoiding incompatible features, you can keep your hledger journal
readable by Ledger and vice versa. This can useful eg for comparing the behaviour of one app
against the other.

You can use hledger without learning any more about this file; just
use the [add](#add) or [web](#web) or [import](#import) commands to
create and update it.

Many users, though, edit the journal file with a text editor,
and track changes with a version control system such as git.
Editor add-ons such as
ledger-mode or hledger-mode for Emacs,
vim-ledger for Vim,
and hledger-vscode for Visual Studio Code,
make this easier, adding colour, formatting, tab completion, and useful commands.
See [Editors](/editors.html) at hledger.org for the full list.

<!--
Here's an example:

```journal
; A sample journal file. This is a comment.

2008/01/01 income             ; <- transaction's first line starts in column 0, contains date and description
    assets:bank:checking  $1  ; <- posting lines start with whitespace, each contains an account name
    income:salary        $-1  ;    followed by at least two spaces and an amount

2008/06/01 gift
    assets:bank:checking  $1  ; <- at least two postings in a transaction
    income:gifts         $-1  ; <- their amounts must balance to 0

2008/06/02 save
    assets:bank:saving    $1
    assets:bank:checking      ; <- one amount may be omitted; here $-1 is inferred

2008/06/03 eat & shop         ; <- description can be anything
    expenses:food         $1
    expenses:supplies     $1  ; <- this transaction debits two expense accounts
    assets:cash               ; <- $-2 inferred

2008/10/01 take a loan
    assets:bank:checking  $1
    liabilities:debts    $-1

2008/12/31 * pay off          ; <- an optional * or ! after the date means "cleared" (or anything you want)
    liabilities:debts     $1
    assets:bank:checking
```
-->

A hledger journal file can contain three kinds of thing:
comment lines, transactions, and/or directives (including periodic transaction rules and auto posting rules).
Understanding the journal file format will also give you a good understanding of hledger's data model.
Here's a quick cheatsheet/overview, followed by detailed descriptions of each part.

## Journal cheatsheet

<!-- keep synced with hledger/test/ledger-compat/syntax/supported.test -->
```journal
# Here is the main syntax of hledger's journal format
# (omitting extra Ledger compatibility syntax).

###############################################################################

# 1. These are comment lines, for notes or temporarily disabling things.
; They begin with # or ;

comment
Or, lines can be enclosed within "comment" / "end comment".
This is a block of 
commented lines.
end comment

# Some journal entries can have semicolon comments at end of line  ; like this
# Some of them require 2 or more spaces before the semicolon.

###############################################################################

# 2. Directives customise processing or output in some way.
# You don't need any directives to get started.
# But they can add more error checking, or change how things are displayed.
# They begin with a word, letter, or symbol. 
# They are most often placed at the top, before transactions.

account assets             ; Declare valid account names and display order.
account assets:savings     ; A subaccount. This one represents a bank account.
account assets:checking    ; Another. Note, 2+ spaces after the account name.
account assets:receivable  ; Accounting type is inferred from english names,
account passifs            ; or declared with a "type" tag, type:L
account expenses           ; type:X
                           ; A follow-on comment line, indented.
account expenses:rent      ; Expense and revenue categories are also accounts.
                           ; Subaccounts inherit their parent's type.

commodity $0.00         ; Declare valid commodities and their display styles.
commodity 1.000,00 EUR

decimal-mark .          ; The decimal mark used in this file (if ambiguous).

payee Whole Foods       ; Declare a valid payee name.

tag trip                ; Declare a valid tag name.

P 2024-03-01 AAPL $179  ; Declare a market price for AAPL in $ on this date.

include other.journal   ; Include another journal file here.

# Declare a recurring "periodic transaction", for budget/forecast reports
~ monthly  set budget goals  ; <- Note, 2+ spaces before the description.
    (expenses:rent)      $1000
    (expenses:food)       $500

# Declare an auto posting rule, to modify existing transactions in reports
= revenues:consulting
    liabilities:tax:2024:us          *0.25  ; Add a tax liability & expense
    expenses:tax:2024:us            *-0.25  ; for 25% of the revenue.

###############################################################################

# 3. Transactions are what it's all about.
# They are dated events, usually movements of money between 2 or more accounts.
# They begin with a numeric date.
# Here is their basic shape:
#
# DATE DESCRIPTION    ; The transaction's date and optional description.
#   ACCOUNT1  AMOUNT  ; A posting of an amount to/from this account, indented.
#   ACCOUNT2  AMOUNT  ; A second posting, balancing the first.
#   ...               ; More if needed. Amounts must sum to zero.
#                     ; Note, 2+ spaces between account names and amounts.

2024-01-01 opening balances         ; At the start, declare pre-existing balances this way.
    assets:savings          $10000  ; Account names can be anything. lower case is easy to type.
    assets:checking          $1000  ; assets, liabilities, equity, revenues, expenses are common.
    liabilities:credit card  $-500  ; liabilities, equity, revenues balances are usually negative.
    equity:start                    ; One amount can be left blank. $-10500 is inferred here.
                                    ; Some of these accounts we didn't declare above,
                                    ; so -s/--strict would complain.

2024-01-03 ! (12345) pay rent
    ; Additional transaction comment lines, indented.
    ; There can be a ! or * after the date meaning "pending" or "cleared".
    ; There can be a parenthesised (code) after the date/status.
                                    ; Amounts' sign shows direction of flow.
    assets:checking          $-500  ; Minus means removed from this account (credit).
    expenses:rent             $500  ; Plus means added to this account (debit).

; Keeping transactions in date order is optional (but helps error checking).

2024-01-02 Gringott's Bank | withdrawal  ; Description can be PAYEE | NOTE
    assets:bank:gold       -10 gold
    assets:pouch            10 gold

2024-01-02 shopping
    expenses:clothing        1 gold
    expenses:wands           5 gold
    assets:pouch            -6 gold

2024-01-02 receive gift
    revenues:gifts          -3 "Chocolate Frogs"  ; Complex commodity symbols
    assets:pouch             3 "Chocolate Frogs"  ; must be in double quotes.

2024-01-15 buy some shares, in two lots                 ; Cost can be noted.
    assets:investments:2024-01-15     2.0 AAAA @ $1.50  ; @  means per-unit cost
    assets:investments:2024-01-15-02  3.0 AAAA @@ $4    ; @@ means total cost
                      ; ^ Per-lot subaccounts are sometimes useful.
    assets:checking                 $-7

2024-01-15 assert some account balances on this date
    ; Balances can be asserted in any transaction, with =, for extra error checking.
    ; Assertion txns like this one can be made with hledger close --assert --show-costs
    ;
    assets:savings                    $0                   = $10000
    assets:checking                   $0                   =   $493
    assets:bank:gold                   0 gold              =    -10 gold
    assets:pouch                       0 gold              =      4 gold
    assets:pouch                       0 "Chocolate Frogs" =      3 "Chocolate Frogs"
    assets:investments:2024-01-15      0.0 AAAA            =      2.0 AAAA @  $1.50
    assets:investments:2024-01-15-02   0.0 AAAA            =      3.0 AAAA @@ $4
    liabilities:credit card           $0                   =  $-500

2024-02-01 note some event, or a transaction not yet fully entered, on this date
    ; Postings are not required.

# Consistent YYYY-MM-DD date format is recommended,
# but you can use . or / and omit leading zeros if you prefer.
2024.01.01
2024/1/1
```

## Comments

Lines in the journal will be ignored if they begin with a hash (`#`) or a semicolon (`;`). (See also [Other syntax](#other-syntax).)
hledger will also ignore regions beginning with a [`comment` line](#comment-directive),
and ending with an [`end comment` line](#end-comment-directive) or file end.
Here's a suggestion for choosing between them:

- `#` for top-level notes
- `;` for commenting out things temporarily
- `comment` for quickly commenting large regions (remember it's there, or you might get confused)

Eg:
```journal
# a comment line
; another commentline
comment
A multi-line comment block,
continuing until "end comment" directive
or the end of the current file.
end comment
```

Some hledger entries can have same-line comments attached to them, from ; (semicolon) to end of line.
See Transaction comments, Posting comments, and Account comments below.

Comment lines immediately preceding a transaction (with no blank line in between)
are attached to that transaction, and are shown before it, as written, in `print` output.

## Transactions

<!-- Note: same section name as Commands > transactions, which comes first; so this section has anchor #transactions-1 and that one #transactions. If reordering these, update all #transactions[-1] links. -->

Transactions are the main unit of information in a journal file.
They represent events, typically a movement of some quantity of commodities between two or more named accounts.

Each transaction is recorded as a journal entry, beginning with a
[simple date](#simple-dates) in column 0. This can be followed by any
of the following optional fields, separated by spaces:

- a [status](#status) character (empty, `!`, or `*`)
- a code (any short number or text, enclosed in parentheses)
- a description (any remaining text until end of line or a semicolon)
- a comment (any remaining text following a semicolon until end of line,
             and any following indented lines beginning with a semicolon)
- 0 or more indented [*posting* lines](#postings), describing what was transferred and the accounts involved
  (indented comment lines are also allowed, but not blank lines or non-indented lines).

Here's a simple journal file containing one transaction:
```journal
2008/01/01 income
  assets:bank:checking   $1
  income:salary         $-1
```

## Dates

### Simple dates

Dates in the journal file use *simple dates* format:
`YYYY-MM-DD` or `YYYY/MM/DD` or `YYYY.MM.DD`, with leading zeros optional.
The year may be omitted, in which case it will be inferred from the context:
the current transaction, the default year set with a [`Y` directive](#y-directive),
or the current date when the command is run.
Some examples: `2010-01-31`, `2010/01/31`, `2010.1.31`, `1/31`.

(On the command line and in the UIs, you can also use the more flexible [smart dates](#smart-dates).)

### Posting dates

You can give individual postings a different date from their parent
transaction, by adding a [posting comment](#posting-comments) containing a
[tag](#tags-1) (see 
below) like `; date:DATE`.
(There's also a [Ledger-compatible syntax](#bracketed-posting-dates), `; [DATE]`, which can be convenient.)

This is probably the best
way to control posting dates precisely. Eg in this example the expense
should appear in May reports, and the deduction from checking should
be reported on 6/1 for easy bank reconciliation:

```journal
2015/5/30
    expenses:food     $10  ; food purchased on saturday 5/30
    assets:checking        ; bank cleared it on monday, date:6/1
```

```cli
$ hledger -f t.j register food
2015-05-30                      expenses:food                  $10           $10
```

```cli
$ hledger -f t.j register checking
2015-06-01                      assets:checking               $-10          $-10
```

DATE should be a [simple date](#simple-dates); if the year is not
specified it will use the year of the transaction's date.  
A non-empty `date:` tag value must begin with a valid simple date.
A `date:` tag with an empty value is allowed, and sets no date.
(To disable a date tag temporarily, without removing the date, insert a comma before the date.)

## Status

Transactions (or individual postings within a transaction)
can have a status mark, which is a single character before
the transaction description (or posting account name),
separated from it by a space, indicating one of three statuses:

| mark   | status   |
|--------|----------|
|        | unmarked |
| `!`    | pending  |
| `*`    | cleared  |

When reporting, you can filter by status with
the `-U/--unmarked`, `-P/--pending`, and `-C/--cleared` flags
(and you can combine these, eg `-UP` to match all except cleared things).
Or you can use the `status:`, `status:!`, and `status:*` [queries](#queries),
or the U, P, C keys in hledger-ui.

(Note: in Ledger the "unmarked" state is called "uncleared";
in hledger we renamed it to "unmarked" for semantic clarity.)

Status marks are optional, but can be helpful eg for reconciling with real-world accounts.
Some editor modes provide highlighting and shortcuts for working with status.
Eg in Emacs ledger-mode, you can toggle transaction status with C-c C-e, or posting status with C-c C-c.

What "uncleared", "pending", and "cleared" actually mean is up to you.
Here's one suggestion:

| status    | meaning                                                            |
|-----------|--------------------------------------------------------------------|
| uncleared | recorded but not yet reconciled; needs review                      |
| pending   | tentatively reconciled (if needed, eg during a big reconciliation) |
| cleared   | complete, reconciled as far as possible, and considered correct    |

With this scheme, you would use
`-PC` to see the current balance at your bank,
`-U` to see things which will probably hit your bank soon (like uncashed checks),
and no flags to see the most up-to-date state of your finances.

## Code

After the status mark, but before the description,
you can optionally write a transaction "code", such as a check number or transaction id, enclosed in parentheses.

This has a few limitations:
The code must not contain a closing parenthesis (or it will be truncated).
Codes tend to disrupt alignment of the register report, making it harder to scan visually.
And you can't store more than one value there per transaction.
For these reasons you might want to avoid the code field and use [tags](#tags-1) instead.

## Description

After the date, status mark and/or code fields, the rest of the line (or until a comment is begun with `;`) is the transaction's description.
Here you can describe the transaction (called the "narration" in traditional bookkeeping),
or you can record a payee/payer name,
or you can leave it empty.

Transaction descriptions show up in [print](#print) output and in [register](#register) reports,
and can be listed with the [descriptions](#descriptions) command.

You can [query](#queries) by description with `desc:DESCREGEX`, 
or [pivot](#pivoting) on description with `--pivot desc`.

### Payee and note

Sometimes people want a dedicated payee/payer field that can be queried and checked more strictly.
If you want that, you can write a `|` (pipe) character in the description.
This divides it into a "payee" field on the left, and a "note" field on the right.
(Either can be empty.)

You can query these with `payee:PAYEEREGEX` and `note:NOTEREGEX`,
list their values with the [payees](#payees) and [notes](#notes) commands,
or pivot on `payee` or `note`.

Note: in transactions with no `|` character, description, payee, and note all have the same value.
Once a `|` is added, they become distinct.

If you want more strict error checking, you can declare the valid payee names with [payee directives](#payee-directive), 
and then enforce these with [hledger check payees](#check).
(Note: because of the above, for this you'll need to ensure every transaction description contains a `|` and therefore a checkable payee name, even if it's empty.)


## Transaction comments

Text following `;`, after a transaction description,
and/or on indented lines immediately below it, form comments for that transaction.
They are reproduced by `print` but otherwise ignored,
except they may contain [tags](#tags-1), which are not ignored.

```journal
2012-01-01 something  ; a transaction comment
    ; a second line of transaction comment
    expenses   1
    assets
```

## Postings

A posting is an addition of some amount to, or removal of some amount from, an account.
Each posting line begins with at least one space or tab (2 or 4 spaces is common), followed by:

- (optional) a [status](#status) character (empty, `!`, or `*`), followed by a space
- (required) an [account name](#account-names) (any text, optionally including single spaces.
  If anything follows the account name on the same line, the account name must be ended by **two or more spaces**.)
- (optional) an [amount](#amounts)
- (optional) a same-line [posting comment](#posting-comments), beginning with a semicolon (`;`).

If the amount is positive, it is being added to the account;
if negative, it is being removed from the account.

The posting amounts in a transaction must sum up to zero, indicating that the inflows and outflows are equal. We call this a balanced transaction.
(You can read more about the details of [transaction balancing](#transaction-balancing) below.)

If no amount is written, it will be calculated automatically from the other postings in the transaction, so as to balance the transaction.
In other words, in any transaction you can leave one posting amountless to save typing.

### Debits and credits

The traditional accounting concepts of debit and credit of course exist in hledger, but we represent them with numeric sign.
Positive and negative posting amounts represent debits and credits respectively.

You don't need to remember that, but if you would like to - eg for helping newcomers or for talking with your accountant - here's a handy mnemonic:

*`debit  / plus  / left  / short  words`*\
*`credit / minus / right / longer words`*

## Account names

Accounts are the main way of categorising things in hledger.
As in Double Entry Bookkeeping, they can represent real world accounts (such as a bank account),
or more abstract categories such as "money spent on food" or "money borrowed from Frank".

Account names are flexible. 
They may be capitalised or not; 
they may contain letters, numbers, punctuation, symbols, or single spaces;
they may be in any language.
Their parts, separated by `:`, can't be empty;
so an account name can't begin or end with `:`, or contain `::`.

Typically we use the five traditional accounting categories as the starting point for account names.
In english they are:

`assets`, `liabilities`, `equity`, `revenues`, `expenses`

These will be discussed more in [Account types](#account-types) below.
In hledger docs you may see them referred to as A, L, E, R, X for short.

### Two space delimiter

Note that hledger's account names, like Ledger's, may contain single spaces.
Because of this, they must be separated from anything following them on the same line
by **two or more spaces**. 
(Two or more tabs also work; but spaces are preferred. A single tab is not a separator, unlike in Ledger.)

This lets us use expressive account names, while still keeping the syntax light.
Here are some examples:

```
  assets:accounts receivable ; bad, only one space before the comment
  assets:accounts receivable  ; good
```
<!-- -->
```
  assets:accounts receivable $10    ; bad, one space before the amount
  assets:accounts receivable  $10   ; good
```
<!-- -->
```
  assets:accounts receivable = $1000   ; bad, one space before the balance assignment
  assets:accounts receivable  = $1000  ; good
```

The two-space delimiter is also required in [periodic transaction rules](#periodic-transactions),
between period expression and description:

```
~ every 5th day YouTube Premium     ; bad, one space before the description
~ every 5th day  YouTube Premium    ; good
```

When you are starting out, you can expect this delimiter will trip you up once or twice.
(If it happens too much, you can check account names [strictly](#strict-checks) to prevent it.)

### Account hierarchy

For more precise reporting, we usually divide accounts into more detailed subaccounts,
subsubaccounts, and so on,
by writing a full colon between account name parts. 
For example, instead of writing `assets` and `expenses`,
we might write `assets:bank:checking` and `expenses:food`.
From these names hledger will infer this hierarchy of five accounts:
```
assets
assets:bank
assets:bank:checking
expenses
expenses:food
```
Or as an outline:
```
assets
 bank
  checking
expenses
 food
```

hledger reports can summarise the account tree to any depth,
so you can make your subcategories as detailed as you like.
But don't go overboard, especially when getting started;
simpler categories can be less work.

### Other account name features

Enclosing the account name in parentheses or brackets, like `(expenses:food)`,
enables a non-standard bookkeeping feature: [virtual postings](#virtual-postings).

Account names can be rewritten and restructured, temporarily or permanently,
by [account aliases](#account-aliases).


## Amounts

After the account name, there is usually an amount.
(Remember: between account name and amount, there must be two or more spaces.)

hledger's amount format is flexible, supporting several international formats.
Here are some examples.
Amounts have a number (the "quantity"):

    1

..and usually a currency symbol or commodity name (more on this
below), to the left or right of the quantity, with or without a
separating space:

    $1
    4000 AAPL
    3 "green apples"

Amounts can be preceded by a minus sign (or a plus sign, though plus is the default),
The sign can be written before or after a left-side commodity symbol:

    -$1
    $-1

One or more spaces between the sign and the number are acceptable
when parsing (but they won't be displayed in output):

    + $1
    $-      1

Scientific E notation is allowed:

    1E-6
    EUR 1E3

(Exponents larger than 1000000 are rejected, since typos could
produce very large numbers using up a lot of time or memory.)

<a name="decimal-marks-digit-group-marks"></a>

### Decimal marks

A *decimal mark* can be written as a period or a comma:

    1.23
    1,23

Both of these are common in [international number formats][international number formats],
so hledger is not biased towards one or the other.
Because hledger also supports digit group marks (eg thousands separators),
this means that a number like `1,000` or `1.000` containing just one period or comma is ambiguous.
In such cases, hledger by default assumes it is a decimal mark, and will parse both of those as 1.

[international number formats]: https://en.wikipedia.org/wiki/Decimal_separator#Conventions_worldwide

To help hledger parse such ambiguous numbers accurately,
if you use digit group marks, we recommend declaring the decimal mark explicitly.
You can declare it per commodity with [`commodity`](#commodity-directive) directives,
or per file with a [`decimal-mark`](#decimal-mark-directive) directive at the top of each journal file
(described below).

hledger also accepts numbers like `10.` with no digits after the decimal mark
(and will sometimes display numbers that way to disambiguate them - see
[Trailing decimal marks](#trailing-decimal-marks)).

### Digit group marks

In the integer part of the amount quantity (left of the decimal mark),
groups of digits can optionally be separated by a *digit group mark* -
a comma or period (whichever is not used as decimal mark), an underscore, an apostrophe,
or a space (several Unicode space variants, like no-break space, are also accepted).
<!--
space,
no-break space,
en space,
em space,
punctuation space,
thin space,
narrow no-break space,
medium mathematical space).
-->
So these are all valid amounts in a journal file:

         $1,000,000.00
      EUR 2.000.000,00
    INR 9,99,99,999.00
      CHF 1'000'000.00
          1_000_000.00
          1 000 000.00   ; <- ordinary space
          1 000 000.00   ; <- no-break space

### Commodity

Amounts in hledger have both a "quantity", which is a signed decimal
number, and a "commodity", which is a currency symbol, stock ticker,
or any word or phrase describing something you are tracking.

If the commodity name contains non-letters (spaces, numbers, or
punctuation), you must always write it inside double quotes (`"green
apples"`, `"ABC123"`).
In particular, in a posting amount, a symbol that begins with `(` before the number, or with `/` after it,
or that contains `)` inside parentheses, must be quoted, eg `"(X)" 10` or `10 "/x"`,
or it would be read as part of an [amount expression](#amount-expressions).

If you write just a bare number, that too will have a commodity, with
name `""`; we call that the "no-symbol commodity".

Actually, hledger combines these single-commodity amounts into more
powerful multi-commodity amounts, which are what it works with most of
the time. A multi-commodity amount could be, eg: `1 USD, 2 EUR, 3.456 TSLA`. 
In practice, you will only see multi-commodity amounts in hledger's
output; you can't write them directly in the journal file. 
<!-- (Though an omitted balancing amount can be multi-commodity.) -->
<!-- (If you are writing scripts or working with hledger's internals, this is the `MixedAmount` type.) -->

By default, the format of amounts in the journal influences how hledger displays them in output.
This is explained in [Commodity display style](#commodity-display-style) below.

A posting amount can also be an arithmetic expression, like `$47.97 + $15.75`; see [Amount expressions](#amount-expressions).

<a name="transaction-prices"></a>

## Costs

When one commodity is exchanged for another - a currency conversion, or a purchase or sale of stock -
you can record the transacted price or conversion rate by writing `@ UNITCOST` or `@@ TOTALCOST` after a posting amount.
(hledger docs generically call this a "cost", whether buying or selling, though "cost" is an overloaded word.
"Transacted cost" or "transacted price" is more precise.)
Eg:

```journal
2026-01-01 buy euros
  assets:dollars     $-123
  assets:euros        €100 @ $1.23    ; unit cost (exchange rate)
```

or:

```journal
2026-01-01 buy euros
  assets:dollars     $-123
  assets:euros        €100 @@ $123    ; total cost
```

The cost should normally be a positive amount.
Negative costs are supported, but can be confusing, as discussed at 
[--infer-market-prices: market prices from transactions](#--infer-market-prices-market-prices-from-transactions).

Costs participate in [transaction balancing](#transaction-balancing):
amounts are converted to their cost before checking if the transaction is balanced.
So you could also write the above less redundantly, like so:

```journal
2026-01-01 buy euros
  assets:dollars                      ; $-123 is inferred
  assets:euros        €100 @ $1.23
```

or:

```journal
2026-01-01 buy euros
  assets:dollars                      ; $-123 is inferred
  assets:euros        €100 @@ $123
```

or even:

```journal
2026-01-01 buy euros
  assets:euros        €100            ;  @@ $123 is inferred
  assets:dollars     $-123
```

This last form works for transactions involving exactly two commodities, with neither cost notation nor equity postings.
If one of the postings is recognised as a [lot posting](#lots-and-capital-gains), the cost will be attached to that one.
Otherwise the cost will be attached to the first (top) posting - so it can be important to put the right one first.
Here we had to switch the order of postings, to get the same meaning as above.

This form is the easiest to make undetected errors with; so it is rejected by `hledger check balanced`, and by strict mode.

Reports can show amounts converted to their cost when you add the [`-B/--cost`](#reporting-at-cost) flag.

Costs can also be recorded in a more traditional double entry way, with equity postings; or with both notations at once.
See [Cost reporting](#cost-reporting) for a comparison of these styles, and how hledger can convert between them.

## Cost basis

This section briefly describes the `{}` cost basis syntax,
used to record the nominal cost of an investment being acquired, or to select lots being transferred or disposed.
This is described in more detail later in [Lots and capital gains](#lots-and-capital-gains).
If you're not tracking investment lots and capital gains, you can skip this.

hledger's cost basis annotations look like Beancount's: comma-separated parts enclosed in curly braces, after an amount.
All parts are optional, but when present they must be in this order:

1. a date, in YYYY-MM-DD format
2. a text label, enclosed in double quotes
3. a cost, as a single-commodity hledger [amount](#amounts).

Here are some valid hledger cost basis annotations:

    {2026-01-15, "12:05", $50}
    {2026-01-15, $50}
    {1.000.000,33 EUR}
    {$50}
    {}

This means: selling 10 AAPL, originally purchased at $50 each, for $60 each:

    -10 AAPL {$50} @ $60

Note the preferred order is to write {} before @, as shown.

hledger can also read Ledger's cost basis syntax. Here, the parts are written separately,
in any order, with different enclosing characters:

    10 AAPL {$50} [2026-01-15] (12:05)

If a Ledger-style label annotation contains double quotes, they will be stripped (`("foo")` is read as label `foo`).

## Balance assertions

hledger supports
[Ledger-style balance assertions](http://ledger-cli.org/3.0/doc/ledger3.html#Balance-assertions)
in journal files.
These look like, for example, `= EXPECTEDBALANCE` following a posting's amount.
Eg here we assert the expected dollar balance in accounts a and b after
each posting:

```journal
2013/1/1
  a   $1 =  $1
  b      = $-1

2013/1/2
  a   $1 =  $2
  b  $-1 = $-2
```

After reading a journal file, hledger will check all balance
assertions and report an error if any of them fail. Balance assertions
can protect you from, eg, inadvertently disrupting reconciled balances
while cleaning up old entries. You can disable them temporarily with
the `-I` or `--ignore-assertions` flag, which can be useful for
troubleshooting or for reading Ledger files.
(Note: this flag currently does not disable balance assignments, described below).

To check rules which should hold at all times, such as "no asset account is ever negative",
see [assert directives](#assert-directive).

### Assertions and ordering

hledger calculates and checks an account's balance assertions in date order
(and when there are multiple assertions on the same day, in parse order). 
Note this is different from Ledger, which checks assertions always in parse order, ignoring dates.

This means in hledger you can freely reorder transactions, postings, or files, and balance assertions will usually keep working.
The exception is when you reorder multiple postings on the same day, to the same account, which have balance assertions; those will likely need updating.

### Assertions and multiple files

If an account has transactions appearing in multiple files, balance assertions can still work - 
but *only if those files are part of a hierarchy made by [include directives](#include-directive)*.

If the same files are specified with two `-f` options on the command line,
the assertions in the second will not see the balances from the first.

To work around this, arrange your files in a hierarchy with `include`.
Or, you could concatenate the files temporarily, and process them like one big file.

This is for stable, predictable reports:
the file hierarchy is part of your data, while the order of command line arguments is not,
and reordering your arguments should not change whether your assertions pass.

### Assertions and costs

Balance assertions ignore [costs](#costs),
and should normally be written without one:

``` journal
2019/1/1
  (a)     $1 @ €1 = $1
```

We do allow costs to be written in balance assertion amounts, however, and [print](#print) shows them,
but they don't affect whether the assertion passes or fails.
This is for backward compatibility (hledger's [close](#close) command used to generate balance assertions with costs),
and because [balance *assignments*](#balance-assignments) do use costs (see below).

### Assertions and commodities

The balance assertions described so far are "**single commodity balance assertions**":
they assert and check the balance in one commodity, ignoring any others that may be present.
This is how balance assertions work in Ledger also.

If an account contains multiple commodities, you can assert their balances
by writing multiple postings with balance assertions, one for each commodity:

``` journal
2013/1/1
  usd   $-1
  eur   €-1
  both

2013/1/2
  both    0 = $1
  both    0 = €1
```

In hledger you can make a stronger "**sole commodity balance assertion**" by writing two equals signs (`== EXPECTEDBALANCE`).
This also asserts that there are no other commodities in the account besides the asserted one (or at least, that their current balance is zero):

```
2013/1/1
  usd   $-1  == $-1  ; these sole commodity assertions succeed
  eur   €-1  == €-1
  both      ;==  $1  ; this one would fail because 'both' contains $ and €
```

It's less easy to make a "**sole commodities balance assertion**" (note the plural) -
ie, asserting that an account contains two or more specified commodities and no others.
It can be done by 

1. isolating each commodity in a subaccount, and asserting those
2. and also asserting there are no commodities in the parent account itself:

``` journal
2013/1/1
  usd       $-1
  eur       €-1
  both        0 == 0   ; nothing up my sleeve
  both:usd   $1 == $1  ; a dollar here
  both:eur   €1 == €1  ; a euro there
```

### Assertions and subaccounts

All of the balance assertions above (both `=` and `==`) are "**subaccount-exclusive balance assertions**";
they ignore any balances that exist in deeper subaccounts.

In hledger you can make "**subaccount-inclusive balance assertions**" by adding a star after the equals (`=*` or `==*`):

```journal
2019/1/1
  equity:start
  assets:checking  $10
  assets:savings   $10
  assets            $0 ==* $20  ; assets + subaccounts contains $20 and nothing else
```

### Assertions and lot subaccounts

[Lot subaccounts](#lot-subaccounts) (a special kind of subaccount for tracking lots,
discussed in "Lots and capital gains" below) have only limited support for balance assertions:
the assertions will be checked correctly only if all postings to that lot
mention the subaccount name explicitly.

Since it's common practice to leave lot subaccounts implicit,
generally you should avoid writing balance assertions on individual
lots.  (`close --lots` also follows this rule.)  If you forget, the
balance assertion failure message will remind you.  If you really need
a balance assertion, you can usually write it on the parent account
instead.

(The restriction is because transaction balancing amounts, balance assignments,
and balance assertions must be calculated and checked before lot movements are known.)
See also [Lot postings and balance assertions](#lot-postings-and-balance-assertions).

### Assertions and status

Balance assertions always consider postings of all [statuses](#status) (unmarked, pending, or cleared);
they are not affected by the `-U`/`--unmarked` / `-P`/`--pending` / `-C`/`--cleared` flags or the `status:` query.

### Assertions and virtual postings

Balance assertions always consider both real and [virtual](#virtual-postings) postings;
they are not affected by the `--real/-R` flag or `real:` query.

### Assertions and auto postings

Balance assertions *are* affected by the `--auto` flag, which
generates [auto postings](#auto-postings), which can alter account
balances.  Because auto postings are optional in hledger, accounts
affected by them effectively have two balances. But balance assertions
can only test one or the other of these. So to avoid making fragile
assertions, either:

- assert the balance calculated with `--auto`, and always use `--auto` with that file
- or assert the balance calculated without `--auto`, and never use `--auto` with that file
- or avoid balance assertions on accounts affected by auto postings (or avoid auto postings entirely).

### Assertions and precision

Balance assertions compare the exactly calculated amounts,
which are not always what is shown by reports.
Eg a [commodity directive](#commodity-directive)
may limit the display precision, but this will not affect balance assertions.
Balance assertion failure messages show exact amounts.

### Assertions and hledger add

The `add` command also accepts balance assertions (and assignments),
and re-checks all of the journal's assertions as you enter amounts;
see [add and balance assertions](#add-and-balance-assertions).

## Posting comments

Text following `;`, at the end of a posting line, 
and/or on indented lines immediately below it, form comments for that posting.
They are reproduced by `print` but otherwise ignored,
except they may contain [tags](#tags-1), which are not ignored.

```journal
2012-01-01
    expenses   1  ; a comment for posting 1
    assets
    ; a comment for posting 2
    ; a second comment line for posting 2
```

## Tags

<!-- Note: same section name as Commands > tags, which comes first; so this section has anchor #tags-1 and that one #tags. If reordering these, update all #tags[-1] links. -->

Tags are a way to add extra labels or data fields to transactions, postings, or accounts,
which you can match with a `tag:` query in reports. (See [queries](#queries) below.)

Tags are a single word or hyphenated word, immediately followed by a full colon, written within a [comment](#account-comments).
(Yes, storing data in comments is slightly weird.)
Here's a transaction with a tag:

```journal
2025-01-01 groceries        ; some-tag:
    assets:checking
    expenses:food       $1
```

A tag can have a value: a single line of text written after the colon (tag values can't contain newlines):

```journal
2025-01-01 groceries        ; tag1: this is tag1's value
```

Multiple tags can be separated by comma (so tag values can't contain commas):

```journal
2025-01-01 groceries        ; tag1:value 1, tag2:value 2, comment text
```

A tag can have multiple values:

```journal
2025-01-01 groceries        ; tag1:value 1, tag1:value 2
```

You can write each tag on its own line if you prefer (but they still can't contain commas):
```journal
2025-01-01 groceries
    ; tag1: value 1
    ; tag2: value 2
```

Tags can be attached to individual postings, rather than the overall transaction:

```journal
2025-01-01 rent
    assets:checking
    expenses:rent       $1000  ; postingtag:
```

Tags can be attached to accounts, in their [account directive](#account-directive):

```journal
account assets:checking    ; acct-number: 123-45-6789
```

### Tag propagation

In addition to what they are attached to,
tags also affect related data in a few ways, allowing more powerful queries:

1. Accounts -> postings. Postings inherit tags from their account.
2. Transactions -> postings. Postings inherit tags from their transaction.
3. Postings -> transactions. Transactions also acquire the tags of their postings.
  <!-- Eg the assets:checking posting above will also inherit the acct-number: tag. -->
  <!-- Eg the assets:checking and expenses:food postings above will both inherit the some-tag: tag. -->
  <!-- Eg the rent transaction above will acquire the postingtag: tag. -->

So when you use a [`tag:` query](#tag-query) to match whole transactions, individual postings, or accounts,
it's good to understand how tags behave.
Here's an example showing all three kinds of propagation:

```journal
account assets:checking
account expenses:food           ; atag:

2025-01-01 groceries            ; ttag:
    assets:checking             ; p1tag:
    expenses:food           $1  ; p2tag:
```

| data part               | has tags                 | explanation
|-------------------------|--------------------------|---------------------------------------------------------------------------------
| assets:checking&nbsp;account |                     | no tags attached
| expenses:food   account | atag                     | atag:  in comment
| assets:checking posting | p1tag, ttag              | p1tag: in comment, ttag acquired from transaction
| expenses:food   posting | p2tag, atag, ttag        | p2tag: in comment, atag from account, ttag from transaction
| groceries   transaction | ttag, p1tag, p2tag, atag | ttag:  in comment, p1tag from first posting, p2tag and atag from second posting

### Displaying tags

You can use the [`tags` command](#tags) to list tag names or values.

The [`print` command](#print) also shows tags.

You can use [--pivot](#pivoting) to display tag values in other reports, in various ways (eg appended to account names, like pseudo subaccounts).

### When to use tags ?

Tags provide more dimensions of categorisation, complementing accounts and transaction descriptions.
When to use each of these is somewhat a matter of taste.
Accounts have the most built-in support, and regex queries on descriptions are also quite powerful. So you may not need tags at all.
But if you want to track multiple cross-cutting categories, they can be a good fit.
For example, you could tag trip-related transactions with `trip: YEAR:PLACE`, without disturbing your usual account categories.

### Tag names

What is allowed in a tag name ? Any sequence of non-whitespace non-newline characters. Eg `😀:` is a valid tag.

For extra error checking, you can declare valid tag names with the [`tag` directive](#tag-directive),
and then enforce these with the [`check` command](#check).
But note that tags are detected quite loosely at present, sometimes where you didn't intend them.
Eg a comment like `; see https://foo.com` adds a `https` tag.

There are several tag names which have special significance to hledger.
They are explained elsewhere, but here's a quick reference:
<!-- keep synced with JournalChecks.hs -->
```
 type                   -- declares an account's type
 alias                  -- declares an account's or commodity's alias
 lots                   -- declares an account's or commodity's lot tracking (cost basis method)
 date                   -- overrides a posting's date
 date2                  -- overrides a posting's secondary date
 assert                 -- appears on txns generated by close --assert
 retain                 -- appears on txns generated by close --retain
 start                  -- appears on txns generated by close --migrate/--close/--open/--assign
 t                      -- appears on postings generated from timedot letters

 generated-transaction  -- appears on txns generated by a periodic rule
 modified-transaction   -- appears on txns which have had auto postings added
 generated-posting      -- appears on generated postings
 cost-posting           -- appears on postings which have (or could have) a cost,
                           and which have equivalent conversion postings in the transaction
 conversion-posting     -- appears on postings which are to a V/Conversion account
                           and which have an equivalent cost posting in the transaction
 ptype                  -- appears on lot postings, with their type (acquire, dispose, etc.)
 feesplit-posting       -- appears on fee parts split off a lot transfer posting
 lotsplit-posting       -- appears on the parts of a posting split across several lots (with --lots)
 lot-parent-assertion   -- appears on postings carrying a balance assertion moved
                           from a posting that was split across several lots
 atcost-disposal        -- appears on the postings of a lot disposal without a price
                           (a fee or gift paid in kind..), which are priced at cost basis
```

The second group above (generated-transaction, etc.) are normally hidden, with a `_` prefix added.
This means `print` doesn't show them by default; but you can still use them in queries.
You can add the `--verbose-tags` flag to make them visible in `print` output, which can be useful for troubleshooting.

### Tag values

What is allowed in a tag value ? Any sequence of non-comma non-newline characters, with surrounding whitespace removed.

Note a tag can have multiple values, if the tag is repeated.
Eg `; foo:a, foo:b`.


## Directives

You can add directives to a `journal` file, to add error checking, improve parsing, et cetera.
Directives begin with a keyword, not a date. Some of them can have indented subdirectives.
hledger's directives are broadly similar to Ledger's, though with [differences](/ledger.md).

### Directive scopes

Directives differ in which entries they affect.
Some affect only the following entries, others affect both preceding and following entries;
and some reach only the current file and its subfiles, others reach every file.
Assuming this command and file layout:

```
hledger -f main.journal -f other.journal

main.journal           ; the parent file
  include a.journal    ; a child of main.journal
    include aa.journal ; a child of a.journal
  include b.journal    ; a child of main.journal, and a sibling of a.journal

other.journal          ; a separate file tree
```

here are the possible scopes, for a directive written in `a.journal`:

| scope                        | affects
|------------------------------|-----------------------------------------------------------------------------------------------------------------
| **rest of file + subfiles**  | following entries in or below `a.journal` (including `aa.journal` if it is included after the directive)
| **rest of file tree**        | as above, plus following entries in parent files (`main.journal` entries after the `include a.journal` directive, including `b.journal`)
| **file tree**                | all entries in `main.journal`, `a.journal`, `aa.journal` and `b.journal`, before and after the directive
| **all files**                | all entries in all file trees, no matter where the directive is written

The limited scopes help keep reports stable and deterministic, independent of the order of -f options or include directives.
This is sometimes inconvenient, but there are usually workarounds.
In particular, to have account aliases affect all entries in a file tree, declare them at the start of the main file, before any `include`s.
(Or to affect all file trees specified at runtime, use `--alias` options.)

### Combining file trees

When you read several file trees (with several `-f` options), hledger reads and processes each one separately, then combines them.
So one file tree can't change how another's entries are read:
account and commodity aliases, decimal marks, transaction balancing, balance assertions and assert directives,
auto postings, forecast transactions and lot tracking all work within each file tree.

But a few declarations reach all file trees ("all files" in the table below):

- Account declarations, including account types and display order.
- Commodity declarations, including display styles. If file trees declare a commodity's display style differently,
  the last one is used.
- Payee and tag declarations.
- [`P`](#p-directive) market prices, used for valuation.
- [Commodity aliases](#commodity-aliases), but only for valuation, and only as a last resort:
  when market prices can't convert an amount, eg if it's in an alias declared by another file tree.
  If file trees declare an alias differently (for a different commodity, or with a different quantity),
  converting to or from it this way is an error.

So you can combine file trees that weren't designed to work together.
The interactions to watch for are conflicting display styles, account types, and market prices.

These declarations reach other file trees only after each has been read and balanced;
they affect reports and [strict mode] checks, not how entries are read.
Eg an account type declared in one file tree is shown in reports and matched by `type:` queries everywhere,
but it doesn't help another file tree's entries balance, or get their [equity conversion postings](#equity-conversion-postings) recognised.
For that, declare it in the same file tree, eg by [including](#include-directive) the other file (a CSV file can be included too).
([`import`](#import) is an exception: it reads the new entries with the main journal's account types, lot tracking and commodity aliases in effect.)

### Directives summary

| directive            | what it does                                                                                                                                  | scope                       |
|----------------------|-----------------------------------------------------------------------------------------------------------------------------------------------|-----------------------------|
|                      | <br>**Affects file reading:**                                                                                                                 |                             |
| **[`include`]**      | Includes entries from another file (a "subfile"), as if they were written inline.                                                                           |                             |
| **[`comment`]**      | Ignores following entries and directives, until [`end comment`].                                                                      | rest of file + subfiles     |
| **[`alias`]**        | [Rewrites](#account-aliases) following matched account names, until [`end aliases`].                                                                                                | rest of file + subfiles     |
| **[`account`]** `alias:` tag | Rewrites following matched account names to this account's full name, until [`end aliases`].                                                                                                      | rest of file + subfiles     |
| **[`decimal-mark`]** | Declares the decimal mark for parsing following amounts of all commodities, until the next `decimal-mark` (subfiles can override).                      | rest of file + subfiles     |
| **[`commodity`]** sample amount | Declares the decimal mark for parsing following amounts of this commodity (`decimal-mark` can override).                                                   | rest of file tree           |
|                      | <br>**Declares data:**                                                                                                                        |                             |
| **[`account`]**      | Declares an account, and its [display order](#account-display-order).                                                 | all files                   |
| **[`account`]** `type:` tag | Declares the [account's type](#account-types). (Other file trees see it in reports only: see [combining file trees](#combining-file-trees).)     | all files                   |
| **[`account`]** `lots:` tag | Declares the account's [cost basis method](#cost-basis-methods).                                                                             | file tree                   |
| **[`commodity`]**    | Declares a commodity symbol.                                                               | all files                   |
| **[`commodity`]** sample amount | Declares the commodity's [display style](#commodity-display-style).                                                               | all files                   |
| **[`commodity`]** `alias:` tag | Declares [equivalent or related symbols](#commodity-aliases) for this commodity.                                                                                | file tree                   |
| **[`commodity`]** `lots:` tag | Declares that the commodity [tracks lots], and optionally their [cost basis method](#cost-basis-methods).                                               | file tree                   |
| **[`payee`]**        | Declares a payee name.                                                                                                          | all files                   |
| **[`tag`]**          | Declares a tag name.                                                                                                            | all files                   |
| **[`P`]**            | Declares a commodity's market price on some date, for [value](#value-reporting) and [gain](#lots-and-capital-gains) reports.                 | all files                   |
|                      | <br>**Generates data:**                                                                                                                       |                             |
| **[`=`]**            | Generates extra postings (after matched postings), with [`--auto`](#auto-postings). (Does not see sibling files: [#1212](https://github.com/hledgerorg/hledger/issues/1212).) | file tree |
| **[`~`]**            | Generates future transactions (after latest transaction in file tree, by default), with [`--forecast`](#--forecast). | file tree |
| **[`~`]**            | Generates budget goals and actual/goal percentages, with [`balance --budget`](#budget-report). | all files |
|                      | <br>**Checks data:**                                                                                                                          |                             |
| **[`assert`]**       | Declares a [standing rule](#assert-directive), a query that must match no rows or some rows, checked like balance assertions.                  | file tree                   |
|                      | <br>**File reading (legacy/deprecated):**                                                                                                     |                             |
| [`apply account`]    | Prepends a common parent account to all following account names, until `end apply account`.                                                             | rest of file + subfiles     |
| [`apply year`]       | Sets a default year for following yearless dates, until `end apply year`.                                                                               | rest of file + subfiles     |
| [`D`]                | Sets a default commodity for following no-symbol amounts. Also sets its parsing decimal mark (overridden by `commodity` or `decimal-mark`) and display style (overridden by `commodity`). | rest of file + subfiles |
| [`Y`]                | Sets a default year for following yearless dates.                                                                                                       | rest of file + subfiles     |
| [other][other-directives] | These other Ledger directives are accepted but ignored.                                                                                  |                             |

[`=`]:                       #auto-postings
[`D`]:                       #d-directive
[`P`]:                       #p-directive
[`Y`]:                       #y-directive
[`account`]:                 #account-directive
[`alias`]:                   #alias-directive
[`--alias`]:                 #--alias-option
[`apply account`]:           #apply-account-directive
[`apply year`]:              #apply-year-directive
[`assert`]:                  #assert-directive
[`comment`]:                 #comment-directive
[`commodity`]:               #commodity-directive
[`decimal-mark`]:            #decimal-mark-directive
[`end aliases`]:             #end-aliases-directive
[`end comment`]:             #end-comment-directive
[`include`]:                 #include-directive
[`payee`]:                   #payee-directive
[`tag`]:                     #tag-directive
[`~`]:                       #periodic-transactions
[other-directives]:          #other-ledger-directives
[tracks lots]:               #lotful-commodities


## `account` directive

`account` directives can be used to declare accounts 
(ie, the places that amounts are transferred from and to).
Though not required, these declarations can provide several benefits:

- They can document your intended chart of accounts, providing a reference.
- They can store additional account information as [comments](#account-comments),
  or as [tags](#tags-1) which can be used to filter or pivot reports.
- They can restrict which accounts may be posted to by transactions, eg in [strict mode], which helps prevent errors.
- They influence account display order in reports, allowing non-alphabetic sorting (eg Revenues to appear above Expenses).
- They can help hledger know your accounts' types (asset, liability, equity, revenue, expense), enabling reports like [balancesheet](#balancesheet) and [incomestatement](#incomestatement).
- They help with account name completion (in hledger add, hledger-web, hledger-iadd, ledger-mode, etc.)

They are written as the word `account` followed by a hledger-style [account name](#account-names). Eg:

```journal
account assets:bank:checking
```

Any indented subdirectives are ignored, except Ledger's `alias` subdirective (see [Account aliases](#account-aliases)).

### Account comments

Text following **two or more spaces** and `;` at the end of an account directive line,
and/or following `;` on indented lines immediately below it, form comments for that account.

Same-line account comments require two+ spaces before `;` because that character can appear in account names.

```journal
account assets:bank:checking    ; same-line comment, at least 2 spaces before the semicolon
  ; next-line comment
  ; some tags - type:A, acctnum:12345
```

### Account tags

An account directive's comment may contain [tags](#tags-1).
These will be inherited by all postings using that account,
except where the posting already has a value for that tag.
(A posting tag overrides an account tag.)
Note, these tags will be queryable but won't be shown in `print` output, even with --verbose-tags.

### Account aliases

An `alias:` tag on an account directive declares an alternate, usually shorter, name for that account.
This could make data entry quicker, and your journal less verbose (but also adds more names for you to remember).
Eg:

```journal
account assets:bank:checking    ; alias: checking

2024-01-01
    expenses:food     5
    checking
```

When hledger reads this, it rewrites `checking` to `assets:bank:checking`.
Reports, queries and `print` output show only the full name.
Subaccounts are rewritten too: `checking:pending` becomes `assets:bank:checking:pending`.
(The alias must match the whole account name or its leading components, exactly and case sensitively;
`Checking`, `checkingfoo` or `old:checking` would not be affected.)

To declare multiple aliases, add more `alias:` tags.
A Ledger-style `alias` subdirective, indented below the account directive, is also accepted,
and treated as an `alias:` tag.
To list the accounts with their aliases, run `hledger accounts --show-aliases`;
to find the account(s) with a certain alias, run `hledger accounts --show-aliases ALIAS`.

An alias affects the entries which follow it, in the current file and any files it includes
(see [directive scopes](#directive-scopes)), until an [`end aliases`](#end-aliases-directive) directive.
So it's best to declare accounts at the start of your main file, before any `include` directives.

More powerful aliases, such as regular expression aliases which rewrite many accounts at once,
can be declared with the [`alias` directive](#alias-directive), described below.
An alias: tag is equivalent to a basic alias directive written just after the account directive:

```journal
account assets:bank:checking    ; alias: checking
```
```journal
account assets:bank:checking
alias checking = assets:bank:checking
```

You can also apply aliases at runtime, without editing your files, using the [`--alias` option](#--alias-option).

### Account error checking

By default, accounts need not be declared; they come into existence when a posting references them.
This is convenient, but it means hledger can't warn you when you mis-spell an account name in the journal.
Usually you'll find that error later, as an extra account in balance reports, 
or an incorrect balance when reconciling.

In [strict mode], enabled with the `-s`/`--strict` flag, or when you run `hledger check accounts`,
hledger will report an error if any transaction uses an account name that has not been declared by an [account directive](#account-directive). 
Some notes:

- The declaration is case-sensitive; transactions must use the correct account name capitalisation.
- Account declarations affect all files (see [directive scopes](#directive-scopes)). The position of account directives within the file does not matter, though it's usual to put them at the top.
- Accounts can only be declared in `journal` files, but will affect [included](#include-directive) files of all types.
- It's currently not possible to declare "all possible subaccounts" with a wildcard; every account posted to must be declared.
- As an exception: lot subaccounts (a final account name component like `:{2026-01-15, $50}`) are always ignored by `check accounts`, and need not be declared.
- Also exempt are the accounts which hledger chooses for the postings it generates:
  [equity conversion postings](#inferring-equity-conversion-postings) (from `--infer-equity`),
  [gain postings](#gain-accounts) (in lot disposals),
  and [imbalance postings](#showing-imbalances) (from `--infer-imbalance`).
  Postings which you write to those accounts are checked as usual.

### Account display order

Account directives also cause hledger to display accounts in a particular order, not just alphabetically.
Eg, here is a conventional ordering for the top-level accounts:

```journal
account assets
account liabilities
account equity
account revenues
account expenses
```

Now hledger displays them in that order:
```cli
$ hledger accounts
assets
liabilities
equity
revenues
expenses
```

If there are undeclared accounts, those will be displayed last, in alphabetical order.

Sorting is done within each group of sibling accounts, at each level of the account tree.
Eg, a declaration like `account parent:child` influences `child`'s position among its siblings.

Note, it does not affect `parent`'s position; for that, you need an `account parent` declaration.

Sibling accounts are always displayed together; hledger won't display `x:y` in between `a:b` and `a:c`.

An account directive both declares an account as a valid posting target, and declares its display order; you can't easily do one without the other.

### Account types

hledger knows that [in accounting](https://en.wikipedia.org/wiki/Chart_of_accounts#Types_of_accounts) there are three main account types:

||||
|-|-|-|
| `Asset` | `A` | things you own |
| `Liability` | `L` | things you owe |
| `Equity` | `E` | owner's investment, balances the two above |

and two more representing changes in these:

||||
|-|-|-|
| `Revenue` | `R` | inflows  (also known as `Income`) |
| `Expense` | `X` | outflows |

hledger also uses a few subtypes:

||||
|-|-|-|
| `Cash` | `C` | liquid assets (subtype of Asset) |
| `Conversion` | `V` | commodity conversions equity (subtype of Equity) |
| `Gain` | `G` | realised capital gains/losses (subtype of Revenue) |
| `UnrealisedGain` | `U` | accumulated unrealised capital gains (subtype of Equity) |
| `Imbalance` | `M` | transactions' tolerated imbalances, shown by [`--infer-imbalance`](#showing-imbalances) (subtype of Equity) |

<!-- [liquid assets]: https://en.wikipedia.org/wiki/Cash_and_cash_equivalents -->

As a convenience, hledger will detect these types automatically from english account names.
But it's better to declare them explicitly by adding a `type:` [tag](#tags-1) in the account directives.
The tag's value can be any of the types or one-letter abbreviations above.

Here is a typical set of account type declarations.
Subaccounts will inherit their parent's type, or can override it:

```journal
account assets             ; type: A
account liabilities        ; type: L
account equity             ; type: E
account revenues           ; type: R
account expenses           ; type: X

account assets:bank        ; type: C
account assets:cash        ; type: C

account equity:conversion       ; type: V
account equity:unrealised gain  ; type: U

account revenues:gain           ; type: G
```

This enables the easy [balancesheet], [balancesheetequity], [cashflow] and [incomestatement] reports, and querying by [type:](#queries).

Tips:

- You can list accounts and their types, for troubleshooting:
  ```cli
  $ hledger accounts --types [ACCTPAT] [type:TYPECODES] [-DEPTH] [--locations]
  ```

- It's a good idea to declare at least one account for each account type.
  Having some types declared and some inferred can disrupt certain reports.

- Once you declare any account with a type (say `type:G`),
  hledger stops inferring that type from the names of other accounts.
  Inferring types from account names is only done as a fallback.

- The rules for inferring types from account names are as follows (using [Regular expressions](#regular-expressions)). \
  If they don't work for you, just ignore them and declare your types with `type:` tags.
  <!-- monospace to work around https://github.com/hledgerorg/hledger/issues/1573 -->
  ```
  If account's name contains this case insensitive regular expression | its type is
  --------------------------------------------------------------------|-------------
  ^assets?(:.+)?:(cash|bank|che(ck|que?)(ing)?|savings?|current)(:|$) | Cash
  ^assets?(:|$)                                                       | Asset
  ^(debts?|liabilit(y|ies))(:|$)                                      | Liability
  ^equity:(trad(e|ing)|conversion)s?(:|$)                             | Conversion
  ^equity:unreali[sz]ed([- ]?(capital[- ]?)?gains?)?(:|$)              | UnrealisedGain
  ^equity:imbalances?(:|$)                                            | Imbalance
  ^equity(:|$)                                                        | Equity
  ^(income|revenue)s?:(capital[- ]?)?(gains?|loss(es)?)(:|$)          | Gain
  ^(income|revenue)s?(:|$)                                            | Revenue
  ^expenses?(:|$)                                                     | Expense
  ```

- As mentioned above, subaccounts will inherit a type from their parent account. 
  To be precise, an account's type is decided by the first of these that exists:

  1. A `type:` declaration for this account.
  2. A `type:` declaration in the parent accounts above it, preferring the nearest.
  3. An account type inferred from this account's name.
  4. An account type inferred from a parent account's name, preferring the nearest parent.
  5. Otherwise, it will have no type.

- [Account aliases](#alias-directive) can [disrupt](#aliases-and-account-types) account types.

## `alias` directive

(Note: this section is about account aliases, not [commodity aliases](#commodity-aliases) or [command aliases](#command-aliases).)

`alias` directives are a more general and powerful form of the [account aliases](#account-aliases) tags described above.
(There is also a runtime variant, defined with the [`--alias` option](#--alias-option).)

Account alias rules rewrite your account names, or parts of them, after reading the journal
(affecting both directives and transactions), before generating reports.
They do not affect account names being entered via hledger add or hledger-web.

Account aliases can be useful for:

- expanding shorthand account names to their full form, allowing easier data entry and a less verbose journal
- adapting old journals to your current chart of accounts
- experimenting with new account organisations, like a new hierarchy
- combining two accounts into one, eg to see their sum or difference on one line
- customising reports

### Basic aliases

To set an account alias, use the `alias` directive in your journal file.
This affects all subsequent journal entries in the current file or its
[included files](#include-directive)
(but note: [not sibling or parent files](#aliases-and-multiple-files); see [directive scopes](#directive-scopes)).
The spaces around the = are optional:

```journal
alias OLD = NEW
```

Or, you can use [`--alias 'OLD=NEW'`](#--alias-option) on the command line.

Or, for a declared account, you can write the alias as an `alias:` tag on its [account directive](#account-aliases).

OLD and NEW are case sensitive full account names.
hledger will replace any occurrence of the old account name with the
new one. Subaccounts are also affected. Eg:

```journal
alias checking = assets:bank:wells fargo:checking
; rewrites "checking" to "assets:bank:wells fargo:checking", or "checking:a" to "assets:bank:wells fargo:checking:a"
```

### Regex aliases

There is also a more powerful variant that uses a [regular expression],
indicated by wrapping the pattern in forward slashes.
(This is the only place where hledger requires forward slashes around a regular expression.)

Eg:
```journal
alias /REGEX/ = REPLACEMENT
```
or:
```cli
$ hledger --alias '/REGEX/=REPLACEMENT' ...
```

Any part of an account name matched by REGEX will be replaced by REPLACEMENT.
REGEX is case-insensitive as usual. 

If you need to match a forward slash, escape it with a backslash, eg `/\/=:`.

If REGEX contains parenthesised match groups, these can be referenced
by the usual backslash and number in REPLACEMENT:

```journal
alias /^(.+):bank:([^:]+):(.*)/ = \1:\2 \3
; rewrites "assets:bank:wells fargo:checking" to  "assets:wells fargo checking"
```

REPLACEMENT continues to the end of line (or on command line, to end of option argument), 
so it can contain trailing whitespace.

### `--alias` option

The `--alias` command line option defines an account alias, using the same syntax as an `alias` directive
(basic or regex), without editing your files. Eg:

```cli
$ hledger bal --alias checking=assets:bank:checking
$ hledger bal --alias '/^expenses:(food|dining)/=expenses:food'
```

It can be repeated to define more aliases. These aliases affect all entries in all files
(including CSV, timeclock and timedot files), wherever the option appears on the command line;
and they are applied after any `alias` directives or `alias:` tags (see [Combining aliases](#combining-aliases)).
They are not cleared by [`end aliases`](#end-aliases-directive).
This makes `--alias` useful for trying out aliases interactively, or for customising particular reports.
You can also put `--alias` options in a [config file](#config-files).

### Combining aliases

You can define as many aliases as you like, using journal directives and/or command line options.

Recursive aliases - where an account name is rewritten by one alias, then by another alias, and so on - are allowed.
Each alias sees the effect of previously applied aliases.

In such cases it can be important to understand which aliases will be applied and in which order.
For (each account name in) each journal entry, we apply:

1. `alias` directives preceding the journal entry, most recently parsed first (ie, reading upward from the journal entry, bottom to top)
2. then any parent account from [`apply account`](#apply-account-directive) directives is prepended
3. then `--alias` options, in the order they appeared on the command line (left to right).

In other words, for (an account name in) a given journal entry:

- the nearest alias declaration before/above the entry is applied first
- the next alias before/above that will be applied next, and so on
- aliases defined after/below the entry do not affect it.

This gives nearby aliases precedence over distant ones, and helps
provide semantic stability - aliases will keep working the same way
independent of which files are being read and in which order.

So an alias that normalises account names for the others, such as one letting you write `.` instead of `:`,
usually belongs last, just above the entries, where it is applied first.
The other aliases then see normalised names, and should use `:` in their replacements:

```journal
alias ow = w:ow
alias /\./ = :

2025-01-01
  (ow.aaa)  1   ; -> w:ow:aaa
```

In case of trouble, adding `--debug=6` to the command line will show which aliases are being applied when.

### Aliases and multiple files

As explained at [Directive scopes](#directive-scopes),
`alias` directives (and `alias:` tags) do not affect parent or sibling files. Eg in this command,
```cli
hledger -f a.aliases -f b.journal
```
account aliases defined in a.aliases will not affect b.journal. 
Including the aliases doesn't work either:
```journal
include a.aliases

2023-01-01  ; not affected by a.aliases
  foo  1
  bar
```
This means that account aliases should usually be declared at the
start of your top-most file, like this:
```journal
alias foo=Foo
alias bar=Bar

2023-01-01  ; affected by aliases above
  foo  1
  bar

include c.journal  ; also affected
```

To affect all files read, whether they are included, or referenced by `-f` or the `import` command,
use [`--alias` options](#--alias-option) (which could be in a config file).
Eg here the alias affects both a.journal and b.journal:
```cli
hledger -f a.journal -f b.journal --alias foo=Foo
```

### `end aliases` directive

This directive clears (forgets) all account aliases from `alias` directives and account `alias:` tags seen so far
(but not aliases from command line `--alias` options):

```journal
end aliases
```

### Aliases can generate bad account names

Be aware that account aliases can produce malformed account names,
which could cause confusing reports or invalid [`print`](#print) output.
For example, you could erase all account names:

```journal
2021-01-01
  a:aa     1
  b
```
```cli
$ hledger print --alias '/.*/='
2021-01-01
                   1

```

The above `print` output is not a valid journal. 
Or you could insert an illegal double space, causing `print` output
that would give a different journal when reparsed:

```journal
2021-01-01
  old    1
  other
```
```cli
$ hledger print --alias old="new  USD" | hledger -f- print
2021-01-01
    new             USD 1
    other
```

### Aliases and account types

If an account with a type declaration (see [Declaring accounts > Account types](#account-types))
is renamed by an alias, normally the account type remains in effect.

However, renaming in a way that reshapes the account tree 
(eg renaming parent accounts but not their children, or vice versa) 
could prevent child accounts from inheriting the account type of their parents.
<!--
Eg: with `account expenses  ; type:X` and `hledger acc --alias /expenses$/=expenses:uncategorised`, 
"expenses:uncategorised" is declared to be type X and "expenses" has no type declared, 
nor do its children (because of the $, they do not get aliased and remain under "expenses").
-->

Secondly, if an account's type is being inferred from its name,
renaming it by an alias could prevent or alter that.
<!--
With `hledger -f examples/sample.journal acc --alias expenses=foo` and no account declarations, 
it tries and fails to infer a type for "foo".
-->

If you are using account aliases and the [`type:` query](#queries) is not matching accounts as you expect,
try troubleshooting with the accounts command, eg something like:

```cli
$ hledger accounts --types -1 --alias assets=bassetts
```

## `assert` directive

In addition to the point-in-time [balance assertions](#balance-assertions) in transaction entries,
you can use `assert` directives to declare more general **journal assertions**.
These are special [queries](#queries) asserting that certain report results do or do not exist at specified times.
Like balance assertions, hledger checks these each time it reads the journal, unless you use `--ignore-assertions` or `-I`.
You can declare conditions or goals that you want to be upheld, and whenever hledger reads the journal,
if any rule is broken, it will report an error. Think "guard rails for your finances".
(Note, a rule is only as good as its query, so test your new rules.)

The syntax is:

```
assert (none|some)[ PERIODEXPR][  QUERY]
```
Ie,
the `assert` keyword followed by `none` or `some`,
then an optional period expression specifying when to check the assertion,
then a two-or-more-spaces delimiter and a query specifying which postings or report rows to look for.
The query is written as on the command line, with quotes around terms containing spaces.
A `;` comment can follow.

A rule with a report interval can be followed by indented `skip` lines, each naming a date or period whose checks should be skipped,
with an optional comment (useful for recording the reason).
These skip checks, not data: postings in a skipped period still count in later balances.
As usual, a range's end date is exclusive.
Eg:

```journal
assert none daily  type:A balance:<0       ; no asset account is ever negative
  skip 2026-03-04..2026-03-08              ; transfer delayed by the bank holiday
  skip 2026-05                             ; moving house
```

A check is skipped if a date in a `skip` line is among the dates it examines.
For a rule with a `balance:` term and no `change:` term, that is the period's last day (where its balance is tested);
for other rules, it's any day in the period.

Here are some examples. (Aligning is optional; just remember to put at least two spaces before each query.):

```journal
assert none                                                                                ; no postings exist
assert some                                                                                ; some postings exist

; journal maintenance
assert some                         desc:'opening balances'                                ; the journal has an opening balances entry
assert none                         assets:oldbank date:2025-                              ; nothing is posted to a closed account
assert some                         assets:checking date:'-7 days..'                       ; bank data has been imported/added recently

; income
assert some monthly to this month   income:salary                                          ; there's a salary transaction in each past month
assert none monthly to this month   income:salary change:<2000                             ; at least this much was earned in each past month
assert none monthly to this month   income:salary change:>-2000                            ; a more careful signed test, handling contrabalances & sign typos
assert some monthly to this month   desc:invoice any:'receivable amt:>0'                   ; an invoice was sent in each past month
assert some monthly to this month   desc:'payment for.*invoice'                            ; an invoice payment was received in each past month
assert none                         assets:receivable balance:>15000                       ; unpaid invoices are less than this, currently

; assets
assert none daily                   type:A balance:<0                                      ; no asset account is ever negative (at end of day), in any commodity
assert none daily                   assets:savings balance:<+10000                         ; savings never drop below this much
assert some                         assets:savings balance:>=+20000                        ; savings hold at least this much, currently
assert some monthly to this month   not:tag:clopen assets:investments depth:2 change:>300  ; at least this much was invested in each past month (ignoring closing/opening entries)

; assets and liabilities
assert some                         taxes type:AL depth:0 balance:>0                       ; estimated tax savings exceed estimated tax due, currently

; liabilities
assert some monthly to this month   liabilities:card amt:>0 any:'assets amt:<0'            ; a credit card payment was made in each past month
assert none monthly                 liabilities:card balance:<-3000                        ; no month ends with more than this much owed on the credit card
assert none                         liabilities:card balance:<-500                         ; current credit card balance is less than this

; expenses
assert none                         expenses:misc amt:>+10                                 ; no single misc expense is larger than this (in any currency)
assert none monthly                 expenses:dining change:>+$300                          ; no month has more than this much $ dining expense
assert none monthly                 expenses:dining depth:2 change:>+$300                  ; the same, but include subaccounts like expenses:dining:fine
```

Most query terms, like `desc:`, `acct:`, or `amt:`, select postings.
[`balance:` and `change:`](#balance-and-change-queries) terms instead test the balance or change of the accounts those postings are in.

### How assert rules work

Assert rules are checked whenever the journal is read: by every command, and by hledger-ui and hledger-web when they reload
(unless disabled with `-I`/`--ignore-assertions`, eg while you work on a failing rule).
This happens after the journal is fully processed (after auto postings, transaction balancing, balance assertions and lot calculation),
so rules see generated postings and lot subaccounts, and [forecast transactions](#forecasting) when `--forecast` is used.
Rules are checked in the order they were read, and the first rule that fails stops reading, with an error.

Their scope is the [file tree](#directive-scopes): an assert rule sees all entries in the main file and its included files,
before and after it, but not entries read by other `-f` options.
To check some extra rules without adding them to the journal,
give them to the [check](#check) command as quoted arguments: eg `hledger check 'assert none daily  type:A balance:<0'`.

Each rule is checked as if by a [balance report](#balance), `hledger bal -E QUERY`, in four steps:

1. **Select postings.**
   The query's ordinary terms select and prepare postings as `balance` would:
   costs are ignored (amounts are summed in their original commodities),
   and `depth:` clips account names, merging subaccounts into their parent.
   `date:` terms don't select postings; they limit the report period, like `-b`/`-e`.
2. **Calculate report rows.**
   The selected postings are summed by account.
   Each row has the account's change during the period, and its balance at the end of the period (including all earlier postings, like `bal -H`).
   The rows are the accounts with selected postings in the period,
   plus, when the query has a `balance:` term, accounts with only earlier postings (their change is zero but their balance may not be).
3. **Filter rows.**
   `change:` terms test each row's change, and `balance:` terms test its end balance; a query can have both.
   Without these terms every row matches, so the rule is simply about whether any postings were selected.
4. **Test.**
   `none` passes if no row matches, and `some` passes if at least one does.

These steps are done at one or more checkpoints, in date order:

- With no period expression, there is one checkpoint, covering the whole journal (or the `date:` terms' span).
  So `balance:` tests the balances at the end of the journal, and `change:` tests the total change.
- With a [period expression](#period-expressions), each of its periods is a checkpoint, and the rule must pass at every one.
  The periods are those `bal` would show with that report interval and `-b START -e END`.
  Eg `daily` checks each day's end balances or changes; `monthly from 2024` checks each month from 2024 on.
- A period with no rows passes a `none` rule and fails a `some` rule.
- Relative dates in the period expression and query are resolved from today's date,
  so a rule like `assert some  assets:checking date:'-7 days..'` can start failing just because time passes.
- Daily is the smallest checking interval (`assert` does not check after every transaction).

So you can check "no asset account is ever negative (at end of day)" with `assert none daily  type:A balance:<0`.
Without `daily`, only the final balances would be checked.

When a rule fails, the error shows the rule, every period in which it failed,
and up to 10 of the rows (or postings) which matched in those periods.
Only the first failing rule is reported; others may be failing too.

These assertions have a cost: each rule makes reading the journal slightly slower.
Rules matching few postings cost less, and `balance:` rules checked daily across many accounts cost more.

### Tips for writing assert rules

- **`none` gives more useful errors.**
  When you have a choice, prefer `none`, because when it fails it shows the offending rows, whereas a failing `some` rule can only say nothing matched.
- **For more precise amount tests, add a sign and/or commodity.**
  A plain number, as in `balance:>100`, ignores sign, and matches if any commodity's amount does.
  Often that is enough, but if you want to handle contrabalances or sign typos, add a sign: `balance:>+100`.
  And to limit the test to one commodity, add its symbol, as in `balance:<-$5000`, or add a `cur:` term.
- **Subaccounts are not included by default.**
  Each row's amount is the account's own exclusive change or balance (like `=` in a balance assertion).
  To include subaccount balances, limit the depth: eg `expenses:dining depth:2` folds `expenses:dining`'s subaccounts into it.
  (To fold just some accounts, use `depth:REGEX=N`.)
- **`depth:0` folds all matched accounts into one row.** This lets you test two accounts of opposite sign against each other.
  Eg "savings always cover the credit card debt" is `assert none daily  acct:'^(assets:savings|liabilities:card)' depth:0 balance:<0`.
- **`date:` terms combine with the period expression's span.**
  Eg `assert none monthly  assets date:2026- balance:<0` means the same as `assert none monthly from 2026  assets balance:<0`.
  `to thismonth` is useful for "every past month" rules, excluding the current incomplete month.
- **Avoid `not:date:` in rules with a `balance:` term.** It does not skip that date's check, it removes that date's postings from all later balances.
  Use `skip` lines instead.
- **Account names are matched after [account aliases](#account-aliases) have been applied**, as in reports.

## `comment` directive

A line containing just `comment` causes all following lines to be ignored,
until an [end comment directive](#end-comment-directive) or file end.

### `end comment` directive

A line containing just `end comment` ends the effect of a preceding [comment directive](#comment-directive).

## `commodity` directive

`commodity` directives declare commodity symbols (for [error checking](#commodity-error-checking))
and their preferred [display style](#commodity-display-style) (digit group marks, decimal digits, and symbol position).
Eg:
```
commodity $1,000.00
commodity 1000,00 EUR
commodity ₹ 1,00,00,000.00
commodity 1000.   ; the no-symbol commodity
```

The sample amount must include a decimal mark (even if there are no decimal digits after it).
This tells the parser which decimal mark (period or comma) is used for this commodity in the journal file,
which can be useful in case of ambiguous digit group marks.
This affects subsequent entries in the current file, its included files, and the rest of any parent files (see [directive scopes](#directive-scopes)),
and it can be overridden by a `decimal-mark` directive.

<!-- Commodity display styles can be [overridden](#commodity-styles) by the `-c/--commodity-style` command line option. -->

### Commodity directive syntax

In more detail.
A commodity directive is normally the word `commodity`
followed by a sample [amount](#amounts) (only its format is significant),
and optionally a comment.
Eg:

```journal
commodity $1000.00
commodity 1.000,00 EUR
commodity 1 000 000.0000   ; the no-symbol commodity
```

A commodity directive's sample amount must always include a decimal mark (period or comma).
If you don't want to show any decimal digits, write the decimal mark at the end:

```journal
commodity 1000. AAAA       ; show AAAA with no decimals
```

Commodity symbols containing spaces, numbers, or punctuation must be enclosed in double quotes, [as usual](#commodity):

```journal
commodity 1.0000 "AAAA 2023"
```

Commodity directives normally include a sample amount, but can declare only a symbol (ie, just function 1 above):

```journal
commodity $
commodity INR
commodity "AAAA 2023"
commodity ""               ; the no-symbol commodity
```

Commodity directives may also be written with an indented `format` subdirective, as in Ledger.
The symbol is repeated and must be the same in both places.
Other subdirectives are ignored:

```journal
; display indian rupees with currency name on the left,
; thousands, lakhs and crores comma-separated,
; period as decimal point, and two decimal places.
commodity INR
  format INR 1,00,00,000.00
  other subdirective  ; ignored
```

A commodity can be declared more than once, eg in a main file and an included file, or in several files read with `-f`.
The later declaration will override or add to the earlier one, as follows:
its display style (if it has one) replaces the earlier style,
its tags take precedence over the earlier tags,
and its [aliases](#commodity-aliases) are added to the earlier aliases.
("Later" means later in the order hledger reads them: through each file and its included files, then the next `-f` file.)
`--debug=1` shows any commodities which files read with `-f` declare with different display styles.

### Commodity tags

A commodity directive's comment may contain [tags](#tags-1).
These will be inherited by all postings using that commodity in their main amount,
except where the posting already has a value for that tag.
(A posting tag or an account tag overrides a commodity tag.)
Note, these tags will be queryable but won't be shown in `print` output, even with --verbose-tags.

### Commodity aliases

An `alias:` tag on a commodity directive declares another symbol/name for that commodity.
You can add several (quoting any that contain spaces or other special characters, [as usual](#commodity)):

```journal
commodity USD 1.00    ; alias: $, alias: US$, alias: "us dollars"
```

When hledger reads the journal, amounts written with an alias are converted to the canonical commodity.
So they combine with it in reports, and a transaction can balance across them.
This helps when, eg, your bank data, manual entries and downloaded market prices use different symbols for the same currency.
Declare the symbol you want reports to show, and the others as its aliases.

Some details:

- `print` shows amounts as they were written; `print -x` shows them converted to the canonical commodity.
- [`cur:`](#cur-query) queries match the canonical symbol, not the aliases (with the above declaration, `$5` would be matched by `cur:USD`, and not by `cur:'\$'`).
- An alias can't have aliases of its own, and the same alias can't be declared on two different commodities.

#### Commodity units

A commodity alias can also specify a quantity.
Amounts written with the alias are divided by this quantity (and their unit costs and market prices are multiplied by it).
This is useful for expressing differently-sized units of a commodity. Eg:

```journal
commodity 1.00 hrs  ; alias: 60 min
commodity $1.00     ; alias: 0.001 K, alias: 0.000001 M
```

(Avoid decimal commas here, which would end the tag's value; use `.`, or exponential notation, `alias: 1E-6 M`.)

You can report in any of these units, eg with `-X min` or `-X M` (valuation, described later).

Note, these units keep the symbol placement they were declared with,
but inherit the canonical commodity's number format and display/transaction-balancing precisions.
If you want them to have a different display style, eg more decimals to make small quantities visible, give them a `commodity` directive too:

```journal
commodity $1.00      ; alias: 0.001 K, alias: 0.000001 M
commodity 1.000 K
commodity 1.000000 M
```

When the conversion gives a repeating decimal (like 1/60 hour per minute),
it is stored internally at maximum precision (255 decimals, see [Amount arithmetic](#amount-arithmetic)).
To keep costs and balance assertions exact,
a unit cost on such an amount is replaced by the exact total cost (`10 min @ $1` becomes `0.1666... hrs @@ $10`),
and [balance assertions](#balance-assertions) add up the alias amounts before converting them
(so three `10 min` amounts satisfy a `= 0.5 hrs` assertion).

#### Commodity aliases or market prices?

Both let you convert between symbols. When should you use one or the other ?

Use a commodity alias when the symbols mean the same thing in different names or units (`$` and `USD`, `min` and `hrs`).
The conversion happens always and automatically.

Use a [`P` directive](#p-directive) when they are different things with an exchange rate, even a fixed one.
The conversion happens only when you ask for it.

#### Commodity alias scope

Commodity aliases (with or without a quantity) work in two ways, with different scopes:

- When hledger reads the journal, they convert the amounts written with them, in their own [file tree](#directive-scopes) only
  (before or after the directive). A file read with another `-f` option is a separate file tree, so its amounts are not converted.
  To share aliases between journals, put the `commodity` directives in a file which they all [`include`](#include-directive) (or which includes them all).
- With `-X`, they also act as fixed exchange rates in all file trees, as a last resort when market prices can't do the conversion
  (see [Finding market price](#finding-market-price)).
  Eg `-X USD` can convert `$` amounts in another file tree that didn't declare that alias.

### Commodity error checking

In [strict mode] (`-s`/`--strict`) (or when you run `hledger check commodities`),
hledger will report an error if an undeclared commodity symbol is used (aliases count as declared).
There's one exception: zero amounts are always allowed to have no commodity symbol.

## `decimal-mark` directive

You can use a `decimal-mark` directive to declare unambiguously which
character (period or comma) represents a [decimal mark](#decimal-marks),
for all subsequent amounts in the current file and its included files (see [directive scopes](#directive-scopes)).
This helps when parsing ambiguous numbers (like `1.000` or `1,000` where you mean one thousand, not one).
It also makes hledger check that numbers use that decimal mark and no other,
which catches some typos and misparsed numbers.
With `decimal-mark ,`, a number like `1,000.00` is reported as an error;
and with `decimal-mark .`, a number like `1.2.34` is reported as an error, instead of being read as `1234`.

Eg, at the top of each journal file:

```journal
decimal-mark .
```
or
```journal
decimal-mark ,
```

This directive only affects parsing, and it takes precedence over `commodity` directives.
So you can declare preferred decimal marks for display,
which may be different from the decimal mark(s) used in the data files.
(The amounts in `commodity` and `D` directives are allowed to use a different decimal mark.)

Without a `decimal-mark` directive, a `commodity` directive's decimal mark is used
to interpret that commodity's ambiguous numbers, but it is not enforced:
numbers like `1.2.34` or `1.000,00` (when the format is `1,000.00`) are accepted.
So if you want these checks, use `decimal-mark`.

## `include` directive

You can pull in the content of additional files by writing an include directive, like this:

```journal
include SOMEFILE
```

This has the same effect as if SOMEFILE's content was inlined at this point.
(With any include directives in SOMEFILE processed similarly, recursively.)

Only journal files can include other files.
They can include journal, timeclock, timedot, CSV/SSV/TSV, or CSV rules files.

When a CSV file is included, its [rules file](#csv) is `FILE.rules` alongside it, as usual;
the `--rules` option is not used here.
To use a different rules file, or a data file located elsewhere (eg in your downloads directory),
include a rules file which has a [source](#source) rule instead.
Transactions generated from included CSV data are treated like inlined journal entries:
they are placed at this point, any [account aliases](#alias-directive) in effect are applied to them,
and their [balance assertions](#balance-assertions) are checked along with the rest of the journal
(unlike when reading a CSV file directly, where balance assertions are ignored).
Other directives which affect journal parsing (like `Y`, `D`, `decimal-mark`, `apply account`) do not affect CSV data.
Note that if you include a CSV file in your main journal, you should not also [import](#import) it,
or its transactions would be duplicated.

If the file path begins with a tilde, that means your home directory: `include ~/main.journal`.

If it begins with a slash, it is an absolute path: `include /home/user/main.journal`.
Otherwise it is relative to the including file's folder: `include ../finances/main.journal`.

Also, the path may have a file type prefix to force a specific file format, overriding the file extension(s)
(as described in [Data formats](#data-formats)): `include timedot:notes/2023.md`.

The path may contain [glob patterns](https://en.wikipedia.org/wiki/Glob_(programming))
to match multiple files.
hledger's globs are similar to zsh's:
`?` to match any character;
`[a-z]` to match any character in a range;
`*` to match zero or more characters that aren't a path separator (like `/`);
`**` to match zero or more subdirectories and/or zero or more characters at the start of a file name;
etc.
For convenience, `include` always excludes the current file. So, you can do 

- `include *.journal` to include all other journal files in the current directory (excluding [dot files](https://en.wikipedia.org/wiki/Hidden_file_and_hidden_directory))
- `include **.journal` to include all other journal files in this directory and below (excluding dot files and top-level dot directories)
- `include timelogs/2???.timedot` to include all timedot files named like a year number.

Note `*` and `**` usually won't match dot files or dot directories, with one exception: `**` does search non-top-level dot directories.
If this causes problems, make your glob pattern more specific (eg `**.journal` instead of `**`).

To see all the files being read, and which file includes each one, run `hledger files --tree`.

If you are using many, or deeply nested, include files, and have an error that's hard to pinpoint:
a good troubleshooting command is `hledger files --debug=6` (or 7).

<!-- https://hackage.haskell.org/package/Glob-0.9.2/docs/System-FilePath-Glob.html#v:compile -->


## `P` directive

The `P` directive declares a market price, which is
a conversion rate between two commodities on a certain date.
This allows [value reports](#value-reporting) to convert amounts of one commodity
to their value in another, on or after that date.
These prices are often obtained from
a [stock exchange](https://en.wikipedia.org/wiki/Stock_exchange),
[cryptocurrency exchange](https://en.wikipedia.org/wiki/Cryptocurrency_exchange),
or the [foreign exchange market](https://en.wikipedia.org/wiki/Foreign_exchange_market).

The format is:

```journal
P DATE COMMODITY1SYMBOL COMMODITY2AMOUNT
```
DATE is a [simple date](#simple-dates),
COMMODITY1SYMBOL is the symbol of the commodity being priced,
and COMMODITY2AMOUNT is the [amount](#amounts) (symbol and quantity) of commodity 2
that one unit of commodity 1 is worth on this date.
Examples:
```journal
# one euro was worth $1.35 from 2009-01-01 onward:
P 2009-01-01 € $1.35

# and $1.40 from 2010-01-01 onward:
P 2010-01-01 € $1.40
```

The `-V`, `-X` and `--value` flags use these market prices to show amount values
in another commodity. See [Value reporting](#value-reporting).

<a name="automated-postings"></a>

## `payee` directive

`payee PAYEE NAME`

This directive can be used to declare a limited set of payees which may appear in [transaction descriptions](#description-1).
The ["payees" check](#check) will report an error if any transaction refers to a payee that has not been declared.
(This is quite a strict check, and not often used.)

Eg:

```journal
payee Whole Foods    ; a comment
```

To declare the empty payee name, use `""`.
```journal
payee ""
```

Payees do not support tags.
Any indented subdirectives are ignored.

## `tag` directive

`tag TAGNAME`

This directive can be used to declare a limited set of tag names allowed in [tags](#tags-1).
TAGNAME should be a valid tag name (no spaces). Eg:

```journal
tag  item-id
```
Any indented subdirectives are ignored.

The ["tags" check](#check) will report an error if any undeclared tag name is used.
It is quite easy to accidentally create a tag through normal use of colons in [comments](#comments);
if you want to prevent this, you can declare and check your tags.

## Periodic transactions

The `~` directive declares a "periodic rule" which generates temporary extra transactions, usually recurring at some interval,
when hledger is run with the `--forecast` flag.
These "forecast transactions" are useful for [forecasting](#forecasting) future activity.
They exist only at report time, when `--forecast` is used; they are not saved in the journal file.

Periodic rules also have a second use: with the `--budget` flag they set budget goals for [budgeting](#budgeting).

Periodic rules can be a little tricky, so before you use them, read this whole section, or at least the following tips:

1. Two spaces accidentally added or omitted in the rule will cause you trouble - see below.
2. For troubleshooting, show the generated transactions with `hledger print --forecast tag:generated` or `hledger register --forecast tag:generated`.
3. Forecasted transactions will begin only after the last non-forecasted transaction's date.
4. Forecasted transactions will end 6 months from today, by default. See below for the exact start/end rules.
5. [Period expressions](#period-expressions) with [report intervals](#report-intervals) can be tricky; note how they make start/end [date adjustments](#date-adjustments).


### Periodic rule syntax

A periodic transaction rule looks like a normal journal entry,
with the date replaced by a tilde (`~`) followed by a
[period expression](#period-expressions)
(mnemonic: `~` looks like a recurring sine wave.):
```journal
# every first of month
~ monthly
    expenses:rent          $2000
    assets:bank:checking

# every 15th of month in 2023's second quarter:
~ monthly from 2023-04-15 to 2023-06-16
    expenses:utilities          $400
    assets:bank:checking
```

The period expression is the same syntax used for specifying multi-period reports,
just interpreted differently; there, it specifies report periods; 
here it specifies recurrence dates (the periods' start dates).

### Periodic rules and relative dates

Partial or relative dates (like `12/31`, `25`, `tomorrow`, `last week`, `next quarter`)
are usually not recommended in periodic rules, since the results will change as time passes.
If used, they will be interpreted relative to the date on which you are running the report
(or the date specified with `--today`), except that a `Y` directive in effect sets their year.
They will not be affected at all by report period or forecast period dates.

### Two spaces between period expression and description!

If the period expression is followed by a transaction description,
these must be separated by **two or more spaces**.
This helps hledger know where the period expression ends, so that descriptions
can not accidentally alter their meaning, as in this example:

```journal
; 2 or more spaces needed here, so the period is not understood as "every 2 months in 2023"
;               ||
;               vv
~ every 2 months  in 2023, we will review
    assets:bank:checking   $1500
    income:acme inc
```

So,

- Do write two spaces between your period expression and your transaction description, if any.
- Don't accidentally write two spaces in the middle of your period expression.

## Auto postings

The `=` directive declares an "auto posting rule", 
which adds extra [postings](#postings) to existing transactions.
(Remember, postings are the account name & amount lines below a transaction's date & description.)

In the journal, an auto posting rule looks quite like a transaction,
but instead of date and description it has `=` (mnemonic: "match") and a [query](#queries), like this:

```journal
= QUERY
    ACCOUNT    AMOUNT
    ...
```

Queries are just like command line queries; an account name substring is most common.
Query terms containing spaces should be enclosed in single or double quotes.

Each `=` rule works like this: when hledger is run with the `--auto` flag,
wherever the QUERY matches a posting in the journal,
the rule's postings are added to that transaction, immediately below the matched posting.
Note these generated postings are temporary, existing only for the duration of the report,
and only when `--auto` is used; they are not saved in the journal file by hledger.

The postings can contain the special string `%account` which will be expanded to
the account name of the matched account.

Generated postings' amounts can depend on the matched posting's amount.
So auto postings can be useful for, eg, adding tax postings with a standard percentage.
AMOUNT can be:

- a number with no commodity symbol, like `2`. 
  The matched posting's commodity symbol will be added to this.

- a normal amount with a commodity symbol, like `$2`.
  This will be used as-is.

- an asterisk followed by a number, like `*2`.
  This will multiply the matched posting's amount (and total price, if any) by the number.

- an asterisk followed by an amount with commodity symbol, like `*$2`.
  This multiplies and also replaces the commodity symbol with this new one.

Some examples:

```journal
; every time I buy food, schedule a dollar donation
= expenses:food
    (liabilities:charity)   $-1

; when I buy a gift, also deduct that amount from a budget envelope subaccount
= expenses:gifts
    assets:checking:gifts  *-1
    assets:checking         *1

2017/12/1
  expenses:food    $10
  assets:checking

2017/12/14
  expenses:gifts   $20
  assets:checking
```
```cli
$ hledger print --auto
2017-12-01
    expenses:food              $10
    assets:checking
    (liabilities:charity)      $-1

2017-12-14
    expenses:gifts             $20
    assets:checking
    assets:checking:gifts     -$20
    assets:checking            $20
```

Note that depending fully on generated data such as this has some drawbacks -
it's less portable, less future-proof, less auditable by others, and less robust
(eg your balance assertions will depend on whether you use or don't use `--auto`).
An alternative is to use auto postings in "one time" fashion -
use them to help build a complex journal entry, view it with `hledger print --auto`,
and then copy that output into the journal file to make it permanent.

### Auto postings and multiple files

An auto posting rule can affect any transaction in the current file,
or in any parent file or child file. Note, currently it will not
affect sibling files (when multiple `-f`/`--file` are used - see
[#1212](https://github.com/hledgerorg/hledger/issues/1212)).

### Auto postings and dates

A [posting date](#posting-dates) (or secondary date) in the matched posting,
or (taking precedence) a posting date in the auto posting rule itself,
will also be used in the generated posting.

### Auto postings and transaction balancing / inferred amounts / balance assertions

Currently, auto postings are added:

- after [missing amounts are inferred, and transactions are checked for balancedness](#postings),
- but before [balance assertions](#balance-assertions) are checked.

Note this means that journal entries must be balanced both before and
after auto postings are added.

This also means that you cannot have more than one auto-posting with a missing
amount applied to a given transaction, as it will be unable to infer amounts.

### Auto posting tags

Automated postings will have some extra [tags](#tags-1):

- `generated-posting:= QUERY`  - shows this was generated by an auto posting rule, and the query
- `_generated-posting:= QUERY` - a hidden tag, which does not appear in hledger's output.
                                     This can be used to match postings generated "just now",
                                     rather than generated in the past and saved to the journal.

Also, any transaction that has been changed by auto posting rules will have these tags added:

- `modified:` - this transaction was modified
- `_modified:` - a hidden tag not appearing in the comment; this transaction was modified "just now".

### Auto postings on forecast transactions only

Tip: you can can make auto postings that will apply to forecast transactions
but not recorded transactions, by adding `tag:_generated-transaction` to their QUERY.
This can be useful when generating new journal entries to be saved in the journal.

## Other syntax

hledger journal format supports quite a few other features,
mainly to make interoperating with or converting from Ledger easier.
Note some of the features below are powerful and can be useful in special cases,
but in general, features in this section are considered less important
or even not recommended for most users.
Downsides are mentioned to help you decide if you want to use them.

### Amount expressions

AKA "inline math". *Since 2.0*

A posting amount can also be a simple arithmetic expression, which hledger calculates when reading the journal.
This saves doing sums by hand, and records how an amount was arrived at:

```journal
2026-03-02 groceries, two receipts
    assets:checking
    expenses:food            $50.20 + $16.54          ; $66.74

2026-03-05 laptop, plus 5% sales tax
    liabilities:card
    expenses:equipment       $800.00
    expenses:tax             $800.00 * 0.05           ; $40.00

2026-03-07 hardware store, 3 boxes of screws less a $2 coupon
    liabilities:card
    expenses:supplies        3 * $4.99 - $2           ; $12.97
```

Downsides:
Complicates standard bookkeeping notation; could obscure a posting's true amount.
Makes it harder for other apps to read your journal.

#### Amount expression syntax

- You can use `+`, `-`, `*`, `/` and parentheses.
  `*` and `/` are done before `+` and `-`; otherwise it's left to right.
  A minus sign can also go before parentheses, eg `-($1 + $2)`.
- Spaces around the operators are optional, except that a `/` right after a commodity symbol needs a space before it:
  `10 EUR / 4` works, `10 EUR/4` is an error.
- `+` and `-` need amounts in the same commodity.
  You can write the commodity just once, since a plain number takes the other side's commodity: `$10 + 5` is $15.
- `*` and `/` need a plain number on at least one side, eg `$800.00 * 0.05`, `3 * $4.99` or `$100.00 / 3`.
  The result is in the other side's commodity.
  So a plain number divided by an amount is in that amount's commodity, as in Ledger;
  this is handy for inverting an exchange rate: `1 / 1.25 EUR` is 0.80 EUR.
- A cost, lot annotation or balance assertion can follow an expression, and applies to its result:
  `10 EUR + 5 EUR @ $1.10` is 15 EUR, costing $1.10 each.
- A [cost](#costs) can be an expression too, eg `1 GBP @ (1 / 1.14 EUR)` or `3 AAPL @@ $450 + $5`.
- Expressions can be used only in posting amounts (in journal format, or in [CSV rules](#amount-field)) and transacted costs,
  not in cost basis annotations, balance assertions, directives, or auto posting rule multipliers (`*AMT`).

#### Amount expression rounding

The result of `+` or `-` is exact, and shows as many decimal places as the more precise of the two amounts.

The result of `*` or `/` is rounded, using [banker's rounding](#display-rounding), to the entry's decimal places for that commodity:
the most decimal places written in that commodity's amounts in the entry,
including amounts inside expressions or balance assignments, but not cost amounts, or the plain numbers used with `*` or `/`.
These are the same decimal places hledger uses to check that the entry balances (see [Transaction balancing](#transaction-balancing)).
So:

- `$100/3` is $33.33 in an entry that also has `$-100.00`, but $33 when all of the entry's dollar amounts are whole numbers.
- `$10 * 0.15` on its own is $2; write `$10.00 * 0.15` to get $1.50.
- For more decimal places, write more: `$100.0000 / 3` is $33.3333.
- In [periodic transaction rules](#periodic-transactions) and [auto posting rules](#auto-postings),
  a result is rounded to its own decimal places, eg `$100/3` is $33 and `$100.00/3` is $33.33.
- A result with no commodity gets the default commodity from a [`D` directive](#d-directive), if any, as usual.
  It is then like any other plain number after a `D` directive, whose decimal places count:
  after `D $1,000.00`, `5 / 2` is $2.50.

A cost calculated with `*` or `/` is not rounded, since a rounded rate could be far off (`$10 / 1.14` would be $9).
hledger keeps it exact, and shows it with all its decimal places, or 8 if it's a repeating decimal (more if written),
eg `1 GBP @ $10 / 1.14` prints as `1 GBP @ $8.77192982`.

The rounded amount is what hledger stores (see also [Where hledger divides](#where-hledger-divides)).
So a split that doesn't divide evenly leaves the entry unbalanced, and the error message says that such amounts are rounded.
To fix it, leave one amount blank, and hledger will give it the remainder:

```journal
2026-03-09 dinner with Ana and Raj, split three ways
    liabilities:card         $-107.00
    assets:receivable:ana    ($92.00 + $15.00) / 3    ; $35.67
    assets:receivable:raj    ($92.00 + $15.00) / 3    ; $35.67
    expenses:food                                     ; $35.66
```

#### Amount expressions are not kept

hledger keeps only an expression's result.
`print` (including `--export`, and all its output formats), other reports and error messages
show the result, eg `$66.74`, not `$50.20 + $16.54`.
If you need to keep the parts visible, write them in a comment too.

### Balance assignments

[Ledger-style balance assignments](http://ledger-cli.org/3.0/doc/ledger3.html#Balance-assignments) are also supported.
These are like [balance assertions](#balance-assertions), but with no posting amount on the left side of the equals sign;
instead it is calculated automatically so as to satisfy the assertion.
This can be a convenience during data entry, eg when setting opening balances:
```journal
; starting a new journal, set asset account balances
2016/1/1 opening balances
  assets:checking            = $409.32
  assets:savings             = $735.24
  assets:cash                 = $42
  equity:opening balances
```
or when adjusting a balance to reality:
```journal
; no cash left; update balance, record any untracked spending as a generic expense
2016/1/15
  assets:cash    = $0
  expenses:misc
```

The calculated amount depends on the account's balance in the commodity at that point
(which depends on the previously-dated postings of the commodity to that account
since the last balance assertion or assignment).

Downsides: using balance assignments makes your journal less explicit;
to know the exact amount posted, you have to run hledger or do the
calculations yourself, instead of just reading it.  Also balance
assignments' forcing of balances can hide errors.  These things make
your financial data less portable, less future-proof, and less
trustworthy in an audit.

#### Balance assignments and costs

A [cost](#costs) in a balance assignment
will cause the calculated amount to have that cost attached:

``` journal
2019/1/1
  (a)             = $1 @ €2
```
```cli
$ hledger print --explicit
2019-01-01
    (a)         $1 @ €2 = $1 @ €2
```

#### Balance assignments and subaccounts

[Subaccount-inclusive](#assertions-and-subaccounts) balance assignments (`=*` or `==*`) are also supported.
The calculated amount is posted to the account named, making its balance including subaccounts equal the assigned balance;
the subaccounts' balances are not changed.
`=*` sets the balance in just the assigned commodity, while `==*` also clears any other commodities.

```journal
2026-01-01
  liabilities:card    $-30
  liabilities:loan   $-200
  expenses

2026-01-15 a windfall pays off all liabilities
  liabilities        ==* $0
  income:windfall
```
```cli
$ hledger print --explicit date:2026-01-15
2026-01-15 a windfall pays off all liabilities
    liabilities                                 $230 ==* $0
    income:windfall                            $-230

$ hledger bal liabilities
                $230  liabilities
                $-30  liabilities:card
               $-200  liabilities:loan
--------------------
                   0  
```

#### Balance assignments and multiple files

Balance assignments handle multiple files [like balance assertions](#assertions-and-multiple-files).
They see balance from other files previously included from the current file,
but not from previous sibling or parent files.

### Bracketed posting dates

For setting [posting dates](#posting-dates) and [secondary posting dates](#secondary-dates),
Ledger's bracketed date syntax is also supported:
`[DATE]`, `[DATE=DATE2]` or `[=DATE2]` in posting comments. 
hledger will attempt to parse any square-bracketed sequence of the
`0123456789/-.=` characters in this way.
With this syntax, DATE infers its year from the transaction and DATE2
infers its year from DATE.

Downsides: another syntax to learn, redundant with hledger's
`date:`/`date2:` tags, and confusingly similar to Ledger's lot date syntax.

### `D` directive

`D AMOUNT`

This directive sets a default commodity, to be used for any
subsequent commodityless amounts (ie, plain numbers) seen while
parsing the journal. This affects subsequent entries until the next `D` directive,
or the end of the current file (including its included files; see [directive scopes](#directive-scopes)).

For compatibility/historical reasons, `D` also acts like a [`commodity` directive](#commodity-directive)
(setting the commodity's decimal mark for parsing and [display style](#commodity-display-style) for output).
So its argument is not just a commodity symbol, but a full amount demonstrating the style.
The amount must include a decimal mark (either period or comma).
Eg:
```journal
; commodity-less amounts should be treated as dollars
; (and displayed with the dollar sign on the left, thousands separators and two decimal places)
D $1,000.00

1/1
  a     5  ; <- commodity-less amount, parsed as $5 and displayed as $5.00
  b
```

Interactions with other directives:

For setting a commodity's display style, a `commodity` directive has highest priority,
then a `D` directive.

For detecting a commodity's decimal mark during parsing, `decimal-mark` has highest priority,
then `commodity`, then `D`.

For checking commodity symbols with the [check command](#check),
a `commodity` directive is required (`hledger check commodities` ignores `D` directives).

Downsides:
omitting commodity symbols
makes your financial data less explicit, less portable, and less trustworthy in an audit.
It is usually an unsustainable shortcut; sooner or later you will want to track multiple commodities.
D is overloaded with functions redundant with `commodity` and `decimal-mark`.
And it works differently from Ledger's `D`.

### `apply account` directive

This directive sets a default parent account, which will be prepended
to all accounts in following entries, until an `end apply account` directive
or end of current file.
Eg:

```journal
apply account home

2010/1/1
    food    $10
    cash

end apply account
```

is equivalent to:
```journal
2010/01/01
    home:food           $10
    home:cash          $-10
```

(If the parent account name ends with a colon (`apply account home:`), it is ignored, as in Ledger.)

`account` directives are also affected, and so is any `include`d content.

Account names entered via hledger add or hledger-web are not affected.

Account aliases from `alias` directives are applied before the parent account is prepended (as in Ledger),
so they match the account names as written.
This means a file's aliases keep working when it is included under `apply account`.
(Before hledger 2, they were applied after.)
`--alias` options are applied after the parent account is prepended, so they match the full account names.

Downsides: this can make your financial data less explicit, less portable,
and less trustworthy in an audit.

### `Y` directive

`Y YEAR`

or (deprecated backward-compatible form):

`year YEAR`

The space is optional.
This sets a default year to be used for subsequent dates which don't specify a year.  Eg:

```journal
Y2009  ; set default year to 2009

12/15  ; equivalent to 2009/12/15
  expenses  1
  assets

year 2010  ; change default year to 2010

2009/1/30  ; specifies the year, not affected
  expenses  1
  assets

1/31   ; equivalent to 2010/1/31
  expenses  1
  assets
```

Downsides: 
omitting the year (from primary transaction dates, at least) 
makes your financial data less explicit, less portable, and less trustworthy in an audit.
Such dates can get separated from their corresponding Y directive,
eg when evaluating a region of the journal in your editor.
A missing Y directive makes reports dependent on today's date.

### `apply year` directive

`apply year YEAR` sets a default year like [`Y`](#y-directive),
but only until a matching `end apply year` directive
(or the end of the current file).
`end apply year` restores the default year that was in effect before the matching `apply year`.
These blocks can be nested, as in Ledger
(which also lets a bare `end` or `end apply` close them; hledger requires `end apply year`). Eg:

```journal
Y 2009

apply year 2010
1/31   ; 2010-01-31
  expenses  1
  assets
end apply year

2/28   ; 2009-02-28
  expenses  1
  assets
```

An `end apply year` with no matching `apply year` is an error.
(Before hledger 2, `apply year` worked like `Y`, and `end apply year` was ignored.)

### Secondary dates

A secondary date is written after the primary date, following an equals sign: `DATE1=DATE2`.
If the year is omitted, the primary date's year is assumed.
When running reports, the primary (left side) date is used by default,
but with the `--date2` flag (`--aux-date` or`--effective` also work, for Ledger users),
the secondary (right side) date will be used instead.

The meaning of secondary dates is up to you. Eg it could be
"primary is the bank's clearing date, secondary is the date the transaction was initiated, if different".

In practice, this feature usually adds confusion:

- You have to remember the primary and secondary dates' meaning, and follow that consistently.
- It splits your bookkeeping into two modes, and you have to remember which mode is appropriate for a given report.
- Usually your balance assertions will work with only one of these modes.
- It makes your financial data more complicated, less portable, and less clear in an audit.
- It interacts with every feature, creating an ongoing cost for implementors.
- It distracts new users and supporters.
- [Posting dates](#posting-dates) are simpler and work better.

So secondary dates are officially deprecated in hledger,
remaining only as a Ledger compatibility aid;
we recommend using posting dates instead.

### Star comments

Lines beginning with `*` (star/asterisk) are also comment lines, for Ledger compatibility.
Emacs users can use these as foldable org headings.
(But it's usually better to use ledger-mode, and add outshine minor mode for org-like folding.)

### Valuation expressions

Ledger allows a valuation function or value to be written in double parentheses after an amount.
hledger ignores these.

### Virtual postings

A posting with parentheses around the account name, like `(some:account)   10`, is called an *unbalanced virtual posting*.
These postings do not participate in transaction balancing.
(And if you write them without an amount, a zero amount is always inferred.)
These can occasionally be convenient for special circumstances,
but they violate double entry bookkeeping and make your data less portable across applications,
so many people avoid using them at all.

A posting with brackets around the account name (`[some:account]`) is called a *balanced virtual posting*.
The balanced virtual postings in a transaction must add up to zero, just like ordinary postings,
but separately from them. These are not part of double entry bookkeeping either, but they are at
least balanced. An example:

```journal
2022-01-01 buy food with cash, update budget envelope subaccounts, & something else
  assets:cash                    $-10  ; <- these balance each other
  expenses:food                    $7  ; <-
  expenses:food                    $3  ; <-
  [assets:checking:budget:food]  $-10  ;   <- and these balance each other
  [assets:checking:available]     $10  ;   <-
  (something:else)                 $5  ;     <- this is not required to balance
```

Ordinary postings, whose account names are neither parenthesised nor bracketed, are called *real postings*.
You can exclude virtual postings from reports with the `-R/--real` flag or a `real:1` query.

### Other Ledger directives

These other Ledger directives are currently accepted but ignored.
This allows hledger to read more Ledger files, 
but be aware that hledger's reports may differ from Ledger's if you use these.

```journal
apply fixed COMM AMT
apply tag   TAG
bucket / A  ACCT
capture     ACCT REGEX
check       EXPR
define      VAR=EXPR
end apply fixed
end apply tag
end tag
eval / expr EXPR
python
  PYTHONCODE
tag         NAME
value       EXPR
--command-line-flags
```

Ledger's `assert EXPR` directive is not supported:
`assert` is hledger's [assert directive](#assert-directive), which has a different syntax,
so a Ledger-style `assert` line is an error.

See also <https://hledger.org/ledger.html> for a detailed hledger/Ledger syntax comparison.

### Ledger virtual costs

In Ledger, `(@) UNITCOST` and `(@@) TOTALCOST` are [virtual costs][ledger: virtual posting costs], which do not generate market prices.
In hledger, these are equivalent to `@` and `@@`.

### Ledger cost basis

In Ledger, these annotations after an amount help specify or select a lot's [cost basis](#cost-basis):
`{LOTUNITCOST}` or `{{{{LOTTOTALCOST}}}}`, `[LOTDATE]`, and/or `(LOTNOTE)`.
hledger will read these, as an alternative to its own [cost basis syntax](#cost-basis).

Ledger's [fixed price][ledger: fixing lot prices] syntax,
`{=LOTUNITCOST}`, `{{{{=LOTTOTALCOST}}}}`, `@ =UNITCOST` or `@@ =TOTALCOST`, is not supported, and gives a parse error.
Use an ordinary cost (`@ UNITCOST`) or cost basis (`{LOTUNITCOST}`) instead;
or for a value that doesn't follow market prices, a separate commodity with a single P price.

[ledger: fixing lot prices]:        https://www.ledger-cli.org/3.0/doc/ledger3.html#Fixing-Lot-Prices
[ledger: virtual posting costs]:    https://www.ledger-cli.org/3.0/doc/ledger3.html#Virtual-posting-costs
[ledger: buying and selling stock]: https://www.ledger-cli.org/3.0/doc/ledger3.html#Buying-and-Selling-Stock
[ledger: lot dates]:                https://www.ledger-cli.org/3.0/doc/ledger3.html#Lot-dates
[ledger: lot notes]:                https://www.ledger-cli.org/3.0/doc/ledger3.html#Lot-notes


<a name="csv-format"></a>

# CSV

hledger can read transactions from CSV (comma-separated values) files.
More precisely, it can read [DSV](https://en.wikipedia.org/wiki/Delimiter-separated_values) (delimiter-separated values),
from a file or standard input.
Comma-separated, semicolon-separated and tab-separated are the most common variants,
and hledger recognises these three automatically from the [file extension](#file-extension).

(To learn about producing CSV or TSV *output*, see [Output format](#output-format).)

Each CSV file must be described by a corresponding *rules file*.
This contains rules describing the CSV data (header line, fields
layout, date format etc.), how to construct hledger transactions from
it, and how to categorise transactions based on description or other
attributes.

By default, hledger expects this rules file to be named like the CSV file, 
with an extra `.rules` extension added, in the same directory. 
Eg when asked to read `foo/FILE.csv`, hledger looks for `foo/FILE.csv.rules`. 
You can specify a different rules file with the `--rules` option
(for CSV files specified on the command line; not for ones [included](#include-directive) by a journal file).

At minimum, the rules file must identify the date and amount fields,
and often it also specifies the date format and how many header lines
there are. Here's a simple CSV file and a rules file for it:
```csv
Date, Description, Id, Amount
12/11/2019, Foo, 123, 10.23
```
```rules
# basic.csv.rules
skip         1
fields       date, description, , amount
date-format  %d/%m/%Y
```
```cli
$ hledger print -f basic.csv
2019-11-12 Foo
    expenses:unknown           10.23
    income:unknown            -10.23

```

Or you can read the rules file itself, if it has a [`source`](#source) rule saying where the data is
(eg `source ./basic.csv`): `hledger print -f basic.csv.rules`.
This is the usual setup for regular [importing](#import); see [Finding the data](#finding-the-data).

There's an introductory [Tutorial: Import CSV data](/import-csv.html) on hledger.org,
and more [CSV rules examples](#csv-rules-examples) below,
and a larger collection at <https://github.com/hledgerorg/hledger/tree/main/examples/csv>.

## CSV rules cheatsheet

The following kinds of rule can appear in the rules file, in any order.
(Blank lines and lines beginning with `#` or `;` are ignored.)

|                                                 |                                                                                          |
|-------------------------------------------------|------------------------------------------------------------------------------------------|
| [**`source`**](#source)                         | optionally declare which file to read data from                                          |
| [**`archive`**](#archive)                       | optionally enable an archive of imported files                                           |
| [**`dedup`**](#dedup)                           | select how import detects new records: by date (default), by key, or not at all          |
| [**`separator`**](#separator)                   | declare the field separator, instead of relying on file extension                        |
| [**`encoding`**](#encoding)                     | optionally declare which text encoding the data has                                      |
| [**`skip`**](#skip)                             | skip header line(s) at start of file, or (inside an if rule) the current record(s)       |
| [**`date-format`**](#date-format)               | declare how to parse CSV dates/date-times                                                |
| [**`timezone`**](#timezone)                     | declare the time zone of ambiguous CSV date-times                                        |
| [**`decimal-mark`**](#decimal-mark)             | declare the decimal mark used in CSV amounts, when ambiguous                             |
| [**`newest-first`**](#newest-first)             | improve txn order when: there are multiple records, newest first, all with the same date |
| [**`intra-day-reversed`**](#intra-day-reversed) | improve txn order when: same-day txns are in opposite order to the overall file          |
| [**`fields`**](#fields)                         | name CSV fields for easy reference, and optionally assign their values to hledger fields |
| [**Field assignment**](#field-assignment)       | assign a CSV value or interpolated text value to a hledger field                         |
| [**`balance-type`**](#balance-type)             | select which type of balance assertions/assignments to generate                          |
| [**`if`**](#if)                                 | conditionally assign values to hledger fields, or skip one or more records               |
| [**`ifs`**](#ifs)                               | declare multiple if rules in a compact table format                                      |
| [**`end`**](#end)                               | (inside an if rule) skip the current and all remaining records                           |
| [**`merge`**](#merge)                           | combine this record with the following one(s) - N, same key, or matching - into one txn  |
| [**`each row`**](#each-row)                     | generate postings from each row of a merged record                                       |
| [**`include`**](#include)                       | inline another CSV rules file                                                            |

[Working with CSV](#working-with-csv) tips
and [How CSV rules are evaluated](#how-csv-rules-are-evaluated) can be found below.

## Finding the data

You can name a CSV file on the command line, as in `hledger -f foo.csv CMD`,
and hledger will use the rules file named like it (`foo.csv.rules`).

Or you can name the rules file, as in `hledger -f foo.csv.rules CMD`.
The rules file must then have a [`source`](#source) rule (described below),
saying which data file to read (perhaps in your web browser's download directory),
or which command to run to get the data.

The second way is more powerful. This and the archive rule below,
and the default behaviour of the get and import commands,
help remove the busywork of managing CSV downloads.
Ideally, you can periodically

1. Download new CSVs from your banks (perhaps by just running `hledger get`).
2. Import new transactions from all the CSVs specified by rules files in `rules/`, by just running `hledger import`.

Or, do both with one command: `hledger import -g`

After import, you can discard the CSV immediately,
or leave it where it is for a while,
or archive it automatically (to `data/archive/`) with the archive rule.

It's also possible to [include](#include-directive) a CSV file or rules file in your journal,
in which case there's no import step at all; instead, the whole CSV is reconverted on each run.

### `source`

When hledger reads a rules file (`-f foo.csv.rules`), the `source` rule says which data file to read
(it is ignored if you name the data file instead, as in `-f foo.csv`):

```rules
source ./Checking1.csv
```

If the file does not exist, it is just considered empty, without raising an error.

A rules file (and any included rules file) can have only one `source` rule.
To read several data files, use a rules file for each; they can [include](#include) their common rules.

The file path is resolved this way:

- Absolute paths and `~`-prefixed paths are used as-is.
- A path beginning with `./` or `../` (`source ./Checking1.csv`)
  is anchored relative to the rules file's directory (as in hledger 1).
- Any other relative path (`source bank/Checking1.csv`), or a bare file name (`source Checking1.csv`),
  is searched for first in a `data/` directory next to the main journal file
  (also used by the [`archive`](#archive) rule and the [`get`](#get) command),
  then in your `~/Downloads` folder.

You can use a glob pattern, to avoid specifying the file name exactly:

```rules
source Checking1*.csv
```

A glob pattern has another benefit: if it matches multiple files, hledger reads just one of them:
the newest, so stale copies are ignored;
or when importing with `archive`, the oldest, which is then archived, so that successive imports process the copies in order.

#### Data cleaning / data generating commands

After `source`'s file pattern, you can write `|` (pipe) and a data cleaning command (or command pipeline) (since hledger 1.50).
If hledger's CSV rules aren't enough, you can pre-process the downloaded data here with a shell command or script, to make it more suitable for conversion.
The command will be executed by your default shell, in the directory of the rules file, will receive the data file's content as standard input,
and should output zero or more lines of character-separated-values, suitable for conversion by the CSV rules.

Examples:
```
source ./paypal.json | paypalcsv
source data/simplefin.json | simplefincsv - 'chase.*card'
source OfxDownload*.csv | grep -vE '^(([^,]*,){6}[^,]*|)$' | sort -t, -n +2
source History_for_Account_Z20144832*.csv   # | grep -E '^([^,]*,){12}[^,]*$' | sed -E -e 's/^ //' -e 's/\.([0-9]),/.\10,/g' -e 's/,([0-9]+),/,\1.00,/g'
```

Or, after `source` you can write `|` and a data generating command (with no file pattern before the `|`).
This command receives no input, and should output zero or more lines of character-separated values, suitable for conversion by the CSV rules.

Examples:
```
source | paypaljson | paypalcsv
source | paypalcsv data/paypal.json 
source | simplefinjson >data/simplefin.json && simplefincsv data/simplefin.json 'chase.*card'
source | simplefincsv data/simplefin.json 'unify.*checking'
```

(`paypal*` and `simplefin*` scripts are in [bin/](https://github.com/hledgerorg/hledger/tree/main/bin#readme))

Whenever hledger runs one of these commands, it will echo the command on stderr, prefixed by the rules file's name.
If the command produces error output, but exits successfully, hledger will show the error output as a warning.
If a data cleaning command fails, hledger will fail and show the error output in the error message.
If a data generating command fails, hledger will show the error as a warning and continue, treating this as if no data was found.
Then `import` says that it could not get data for this rules file, and leaves its record of already seen transactions unchanged.

These commands run in an `import --dry-run` too, since their output is needed to preview the data.
So they should be safe to run repeatedly: a data cleaning command should be a pure filter,
and a data generating command should not consume or change anything that the real import will need.
A fetch that isn't safe to repeat belongs in the [get](#get) command's `getdata` script instead
(which `get --dry-run` and `import --dry-run -g` don't run), with a file pattern to read its output.

### `archive`

With `archive` added to a rules file, the `import` command
will archive each successfully processed data file or data command output in an `archive/` subdirectory
of the `data/` directory next to the main journal file.
The archive file name will be based on the rules file and the data file's modification date and extension
(or for a data-generating command, the current date and the ".csv" extension).
The original data file, once archived, will be removed.

Also, in this mode `import` will prefer the oldest file matched by the `source` rule's glob pattern, not the newest.
(So if there are multiple downloads, they will be imported and archived oldest first.)

Archiving is optional, but it can be useful for
troubleshooting your CSV rules,
regenerating entries with improved rules,
checking for variations in your bank's CSV,
etc.

### `dedup`

```rules
dedup date|uid TEMPLATE|record|none
```

This selects how the [import](#import) command (and `print --new`) detects the new records in the data,
avoiding re-importing records it has seen before:

- `dedup date` - by [overlap detection](#overlap-detection): skip the records up to the latest date seen before.
  This is the default, used when there is no `dedup` rule.

- `dedup uid TEMPLATE` - by [deduplication](#deduplication): skip the records whose key was seen before.
  Each record's key is TEMPLATE, rendered like a [field assignment](#field-assignment)'s value.
  Eg `dedup uid %id`, if the CSV has a unique id field named `id`.
  If the bank reuses ids over time, include the date: `dedup uid %date %id`.
  If there is no id, the fields which identify a record and don't change between downloads can work,
  eg `dedup uid %date %amount %description`
  (but not a running balance, or a status which changes from pending to posted).
  Line breaks in a key are replaced by spaces, and its outer whitespace is removed.
  If a record's key is empty, its whole record is used instead, as with `dedup record`.

- `dedup record` - by deduplication, with each whole record as its key.
  This needs no configuration, but any change to a record between downloads makes it look new.
  Whole-record keys are saved as a hash, so that the state file doesn't hold a copy of your data.

- `dedup none` - don't detect new records: import all of them, every time, and save no state.
  This is for when you select the new records yourself, eg in a [`source`](#source) rule's data cleaning command.

The `dedup` rule can't be used inside an [`if` rule](#if).

### File Extension

To help hledger choose the CSV file reader and show the right error messages
(and choose the right field separator character by default),
it's best if CSV/SSV/TSV files are named with a `.csv`, `.ssv` or `.tsv`
filename extension. 
(More about this at [Data formats](#data-formats).)

When reading files with the "wrong" extension, you can ensure the CSV reader
(and the default field separator) by prefixing the file path with `csv:`, `ssv:` or `tsv:`:
Eg:
```cli
$ hledger -f ssv:foo.dat print
```

You can also override the default field separator with a [separator](#separator) rule if needed.

### Reading CSV from standard input

You'll need the file format prefix when reading CSV from stdin also, since hledger assumes journal format by default.
Eg:

```
$ cat foo.dat | hledger -f ssv:- print
```

### Reading multiple CSV files

If you use multiple `-f` options to read multiple CSV files at once,
hledger will look for a correspondingly-named rules file for each CSV file.
But if you specify a rules file with `--rules`, that rules file will be used for all the CSV files.

Alternatively, a journal file can [include](#include-directive) CSV files (or rules files).
In this case each CSV file always uses its correspondingly-named rules file; `--rules` has no effect.

## Reading the data

These tips and rules help hledger read the CSV data correctly:
check that it's valid, choose its separator, decode its text, skip any header lines,
parse its dates and numbers, and put its records in the right order.

### Valid CSV

Note that hledger will only accept valid CSV conforming to [RFC 4180](https://tools.ietf.org/html/rfc4180),
and equivalent SSV and TSV formats (like RFC 4180 but with semicolon or tab as separators).
This means, eg:

- Values may be enclosed in double quotes, or not. Enclosing in single quotes is not allowed. (Eg `'A','B'` is rejected.)
- When values are enclosed in double quotes, spaces outside the quotes are
  [not allowed](https://stackoverflow.com/questions/4863852/space-before-quote-in-csv-field). (Eg `"A", "B"` is rejected.)
- When values are not enclosed in quotes, they may not contain double quotes. (Eg `A"A, B` is rejected.)

If your CSV/SSV/TSV is not valid in this sense, you'll need to transform it before reading with hledger.
Try using sed, or a more permissive CSV parser like [python's csv lib](https://docs.python.org/3/library/csv.html).

### `separator`

You can use the `separator` rule to read other kinds of
character-separated data. The argument is any single separator
character, or the words `tab` or `space` (case insensitive). Eg, for
comma-separated values (CSV):

```rules
separator ,
```

or for semicolon-separated values (SSV):
```rules
separator ;
```

or for tab-separated values (TSV):
```rules
separator TAB
```

If the input file has a `.csv`, `.ssv` or `.tsv`
[file extension](#file-extension) (or a `csv:`, `ssv:`, `tsv:` prefix), 
the appropriate separator will be inferred automatically, and you
won't need this rule.

### `encoding`

```rules
encoding ENCODING
```

hledger normally expects non-ascii text to be using the system locale's text encoding.
If you need to read CSV files which have some other encoding,
you can do it by adding `encoding ENCODING` to your CSV rules.
Eg: `encoding iso-8859-1`.

The supported encodings are:
`ascii`, `utf-8`, `utf-16`, `utf-32`,
`iso-8859-1` to `iso-8859-11` and `iso-8859-13` to `iso-8859-16`,
`cp1250` to `cp1258`,
`koi8-r`, `koi8-u`, `gb18030`, `macintosh`,
`jis-x-0201`, `jis-x-0208`, `iso-2022-jp`, `shift-jis`,
`cp437`, `cp737`, `cp775`, `cp850`, `cp852`, `cp855`, `cp857`,
`cp860` to `cp866`, `cp869`, `cp874`, and `cp932`.

### `skip`

```rules
skip N
```
The word `skip` followed by a number (or no number, meaning 1)
tells hledger to ignore this many non-empty lines at the start of the input data.
You'll need this whenever your CSV data contains header lines.
Note, empty and blank lines are skipped automatically, so you don't need to count those.

`skip` has a second meaning: it can be used inside an [`if`](#if) rule (described below),
to skip one or more records whenever the condition is true.
Records skipped in this way are ignored, except they are still required to be [valid CSV](#valid-csv).

### `date-format`

```rules
date-format DATEFMT
```
This is a helper for the [`date`](#date-field) (and [`date2`](#date2-field)) fields.
If your CSV dates are not formatted like `YYYY-MM-DD`, `YYYY/MM/DD` or `YYYY.MM.DD`,
you'll need to add a date-format rule describing them with a strptime-style date parsing pattern - 
see <https://hackage.haskell.org/package/time/docs/Data-Time-Format.html#v:formatTime>.
The pattern must parse the CSV date value completely.
Some examples:
``` rules
# MM/DD/YY
date-format %m/%d/%y
```
``` rules
# D/M/YYYY
# The - makes leading zeros optional.
date-format %-d/%-m/%Y
```
``` rules
# YYYY-Mmm-DD
date-format %Y-%h-%d
```
``` rules
# M/D/YYYY HH:MM AM some other junk
# Note the time and junk must be fully parsed, though only the date is used.
date-format %-m/%-d/%Y %l:%M %p some other junk
```

Note currently there is no locale awareness for things like `%b`, and setting LC_TIME won't help.

### `timezone`

```rules
timezone TIMEZONE
```

When CSV contains date-times that are implicitly in some time zone
other than yours, but containing no explicit time zone information,
you can use this rule to declare the CSV's native time zone,
which helps prevent off-by-one dates.

When the CSV date-times do contain time zone information, 
you don't need this rule; instead, use `%Z` in `date-format`
(or `%z`, `%EZ`, `%Ez`; see the formatTime link above).

In either of these cases, hledger will do a time-zone-aware conversion,
localising the CSV date-times to your current system time zone.
If you prefer to localise to some other time zone, eg for reproducibility,
you can (on unix at least) set the output timezone with the TZ environment variable, eg:
```cli
$ TZ=-1000 hledger print -f foo.csv  # or TZ=-1000 hledger import foo.csv
```

`timezone` currently does not understand timezone names, except
"UTC", "GMT", "EST", "EDT", "CST", "CDT", "MST", "MDT", "PST", or "PDT".
For others, use numeric format: +HHMM or -HHMM.

### `decimal-mark`

```rules
decimal-mark .
```
or:
```rules
decimal-mark ,
```

hledger automatically accepts either period or comma as a decimal mark when parsing numbers
(cf [Amounts](#amounts)).
However if any numbers in the CSV contain digit group marks, such as thousand-separating commas,
you should declare the decimal mark explicitly with this rule, to avoid misparsed numbers.
Like the [`decimal-mark` directive](#decimal-mark-directive), this also makes hledger report
numbers using a different decimal mark, or repeating the declared one (like `1.2.34`), as errors.
This applies to amounts from the CSV fields and to amounts written in the rules.

### `newest-first`

hledger tries to ensure that the generated transactions will be ordered chronologically,
including same-day transactions.
Usually it can auto-detect how the CSV records are ordered.
But if it encounters CSV where all records are on the same date,
it assumes that the records are oldest first.
If in fact the CSV's records are normally newest first, like:
```csv
2022-10-01, txn 3...
2022-10-01, txn 2...
2022-10-01, txn 1...
```
you can add the `newest-first` rule to help
hledger generate the transactions in correct order.

```rules
# same-day CSV records are newest first
newest-first
```

### `intra-day-reversed`

If CSV records within a single day are ordered opposite to the overall record order,
you can add the `intra-day-reversed` rule to improve the order of journal entries.
Eg, here the overall record order is newest first, but same-day records are oldest first:
```csv
2022-10-02, txn 3...
2022-10-02, txn 4...
2022-10-01, txn 1...
2022-10-01, txn 2...
```
```rules
# transactions within each day are reversed with respect to the overall date order
intra-day-reversed
```

<a name="csv-fields-vs-hledger-fields"></a>

## CSV fields and hledger fields

The main task of CSV rules is to convert **CSV fields** to **hledger fields**.
It's important to know which is which, when you are creating rules:

1. CSV fields
   - are the parts of the records (lines) in your CSV data
   - are referenced by their position or assigned name, with a `%` prefix (eg `%1` or `%date`)
   - are read-only.

2. hledger fields
   - are the parts of a hledger journal entry (see [hledger fields](#hledger-fields))
     (eg `date`, `description`, `account1`, `amount1`)
   - are assigned to by rules, to construct a journal entry
   - can be referenced by their name, without a `%` prefix, inside a [`%{...}` expression](#functions)
     (eg `%{description}`; see [Referencing other fields](#referencing-other-fields)).

CSV rules can't make new fields; you can't define your own variables in a rules file.
(But you could add new CSV fields to the data before running rules, with a preprocessing script.)

It's ok for a CSV field and a hledger field to have the same name;
in a [`fields`](#fields) list, this causes the CSV field's value to be assigned to the hledger field ("field name punning").
hledger knows which kind of field is meant from the context:
in field values and matchers, `%NAME` is a CSV field,
and a bare `HLEDGERFIELDNAME` inside `%{...}` is a hledger field.
Some examples:

```rules
# set the journal entry's date to the value of CSV field 1
date %1
```
```rules
# name the CSV fields, and use the first as the entry's date
fields date, bankamt

# test the value of the CSV date field
if %date 2026
 ...
```
```rules
# add a tag to the hledger comment field, keeping any comment assigned before
comment %{join(", ", comment, "imported:")}
```

<a name="fields-list"></a>

## `fields`

```rules
fields FIELDNAME1, FIELDNAME2, ...
```
A `fields` list (the word `fields` followed by comma-separated field names) is optional, but convenient.
It does two things:

1. It names the CSV field in each column.
   This can be convenient if you are referencing them in other rules,
   so you can say `%SomeField` instead of remembering `%13`.

2. Whenever you use one of the special [hledger field names](#hledger-fields) (described below),
   it assigns the CSV value in this position to that hledger field.
   This is the quickest way to populate hledger's fields and build a transaction.

Here's an example that says
"use the 1st, 2nd and 4th fields as the transaction's date, description and amount;
name the last two fields for later reference; and ignore the others":
```rules
fields date, description, , amount, , , somefield, anotherfield
```

In `fields`, the names are always separated by commas; this is unrelated to the CSV file's separator.
Also:

- There must be least two items in the list (at least one comma).
- Field names may not contain spaces. Spaces before/after field names are optional.
- Field names may contain `_` (underscore) or `-` (hyphen).
- Fields you don't care about can be given a dummy name or an empty name.

If the CSV contains column headings, it's convenient to use these for your field names,
suitably modified (eg lower-cased with spaces replaced by underscores).

Sometimes you may want to alter a CSV field name to avoid assigning to a hledger field with the same name.
Eg you could call the CSV's "balance" field `balance_` to avoid directly setting hledger's `balance` field (and generating a balance assertion).

## Field assignment

```rules
HLEDGERFIELD FIELDVALUE
```

Field assignments are the more flexible way to assign CSV values to hledger fields.
They can be used instead of or in addition to a [`fields`](#fields) list (see above).

To assign a value to a hledger field, write the [field name](#hledger-fields)
(any of the standard hledger field/pseudo-field names, defined below),
a space, followed by a text value on the same line.
This text value may interpolate CSV fields,
referenced either by their 1-based position in the CSV record (`%N`)
or by the name they were given by [`fields`](#fields) (`%CSVFIELD`),
and regular expression [match groups](#match-groups) (`\N`),
and can transform them with [functions](#functions) (`%{upper(%CSVFIELD)}`)
or use other hledger fields' values (`%{description}`; see [Referencing other fields](#referencing-other-fields)).
You can also write `%(CSVFIELD)` to delimit the field name from adjacent text
(eg `%(field)suffix`).
When CSV records have been combined by a [`merge` rule](#merge),
a `_ROWNUM` suffix (eg `%amt_2`, `%4_2`) references the later rows' fields.
Interpolation strips outer whitespace (so a CSV value like `" 1 "`
becomes `1` when interpolated)
([#1051](https://github.com/hledgerorg/hledger/issues/1051)).

Some examples:

```rules
# set the amount to the 4th CSV field, with " USD" appended
amount %4 USD

# combine three fields to make a comment, containing note: and date: tags
comment note: %somefield - %anotherfield, date: %1

# use parenthesised form when the field name would run into adjacent text
account1 assets:%(type)checking
```

### Functions

*Since 2.0; experimental*

To transform a value while interpolating it, write a `%{...}` expression
calling one of the built-in functions below. Eg:

```rules
# upper-case the description
description %{upper(%desc)}

# use the category in lower case, or "misc" if it's empty
account2 expenses:%{lower(default(%category, "misc"))}

# remove a reference number from the description
description %{replace(%desc, " *ref#[0-9]+", "")}

# put the date's year and month in a tag
comment month:%{substr(%date, 1, 7)}

# show the last four digits of the card number
comment card:%{substr(%card, -4)}
```

Function arguments can be CSV field references (`%summary` or `%3`),
[hledger field names](#referencing-other-fields) (`comment`),
match group references (`\1`),
double-quoted text (`"misc"`),
numbers,
or other function calls.
Use `\"` for a double quote inside double-quoted text.
Each expression's result has outer whitespace removed, like other interpolated values.

| function                       | result                                                                                |
|--------------------------------|---------------------------------------------------------------------------------------|
| `upper(TEXT)`                  | TEXT in upper case                                                                    |
| `lower(TEXT)`                  | TEXT in lower case                                                                    |
| `capitalize(TEXT)`             | TEXT with each word's first letter in upper case and the rest in lower case (`capitalise` also works) |
| `trim(TEXT)`                   | TEXT without outer whitespace                                                         |
| `negate(AMOUNT)`               | AMOUNT with its sign flipped, eg `5` -> `-5`, `-5` or `(5)` -> `5`                    |
| `abs(AMOUNT)`                  | AMOUNT without a minus sign, eg `-5` or `(5)` -> `5`                                  |
| `concat(TEXT, ...)`            | all the arguments joined together                                                     |
| `join(SEP, TEXT, ...)`         | the TEXTs that aren't empty, joined with SEP between them                             |
| `default(TEXT, ...)`           | the first argument that's not empty                                                   |
| `replace(TEXT, REGEX, REPL)`   | TEXT with each match of REGEX replaced by REPL                                        |
| `substr(TEXT, START, LENGTH)`  | LENGTH characters of TEXT, starting at position START (1 is the first, -1 the last); LENGTH is optional |

For `replace`, REGEX must be double-quoted text,
and is a case-insensitive [regular expression](#regular-expressions-in-csv-rules).
REPL can use `\1`, `\2` etc. to insert REGEX's match groups.
(Unquoted `\1` etc. outside double quotes refer to the [match groups](#match-groups) of an enclosing `if` rule instead.)
For `substr`, START and LENGTH must be numbers.
A negative START counts from the end, so eg `substr(%card, -4)` gives the last four characters.
Positions before the start or after the end of TEXT are treated as the start or end.

For `negate` and `abs`, AMOUNT is a number,
optionally with a commodity symbol before or after it,
and optionally with a sign: `-` or `+` before it,
or parentheses meaning negative around it.
The sign can be before or after a commodity symbol written in front of the number.
Eg these are all negative amounts: `-5`, `(5)`, `-$5`, `$-5`, `$(5)`, `USD -5`, `-5 USD`, `(5 USD)`.
The number itself isn't parsed, so its decimal mark and digit group marks don't matter.
`negate` converts `5` to `-5` and `$-1,000.50` to `$1,000.50`,
and `abs` converts any of the above to the unsigned form.
A sign after the number (`5-`), or parentheses around just the number when the symbol comes after it (`(5) USD`), are not supported.

`join` is useful for combining parts which may be empty, without stray separators.
Eg `comment %{join(", ", %note, %ref)}`.

Mistakes in an expression, like an unknown function or the wrong number of arguments,
are reported when the rules file is read.
Text beginning with `%{` is always taken as an expression.

### Referencing other fields

To use a hledger field's value, write its name (without `%`) inside a [`%{...}` expression](#functions).
`%NAME` always means a CSV field, even when a hledger field has the same name:

```rules
# name the third CSV field "amount1"
fields date, description, amount1
# set hledger's amount1 to the CSV amount1 field, followed by USD
amount1 %amount1 USD
# the CSV amount1 field, eg "5"
comment %amount1
# hledger's amount1 field, eg "5 USD"
comment1 %{amount1}
```

When there are multiple field assignments to the same hledger field,
only the last one takes effect (though it can include the earlier value, see below).
Here, comment's value will be B, or C if "something" is matched, but never A:

```rules
comment A
comment B
if something
 comment C
```

In an assignment to the same field, a hledger field's name gives the field's value from its previous assignment,
so you can add to it. This is handy for appending to a comment:

```rules
fields date, description, comment, amount
if refund
 # add a refund tag
 comment %{comment}, refund:
 # or, avoiding a redundant separator when comment is empty:
 #comment %{join(", ", comment, "refund:")}
```

"Previous assignment" here means the one before this one, in this order:
top-level assignments (including those made by `fields`),
then assignments in matched `if` rules, each in the order written.
(So a top-level assignment comes before any `if` rule's, even if written after it.)

In an assignment to a different field, a hledger field's name gives that field's final value,
wherever it is assigned. Eg here, comment is set to the final value of the hledger description:

```rules
comment %{description}
```

When interpolating a hledger field, the value is the text assigned to the field by these rules,
before further processing by hledger.
Eg `%{amount1}` is the amount text before any sign simplification,
and `%{account2}` is empty if account2 isn't assigned (not `expenses:unknown`).

<a name="hledger-field-names"></a>

## hledger fields

Here are all the hledger fields you can assign to.
They correspond to parts of a journal entry,
or in some cases they are pseudo-fields which have a special effect.
You can also interpolate their values in [`%{...}` expressions](#referencing-other-fields),
except for the `-in`/`-out` amount fields.

### date field

Assigning to `date` sets the [transaction date](#simple-dates). This is required.
If the CSV dates aren't like `YYYY-MM-DD`, see [`date-format`](#date-format) (and [`timezone`](#timezone)).

### date2 field

`date2` sets the transaction's [secondary date](#secondary-dates), if any.

### status field

`status` sets the transaction's [status](#status), if any.

### code field

`code` sets the transaction's [code](#code), if any.

Journal format can't represent a right parenthesis in a code
(when reparsed, it would end the code early).
So any right parentheses here will be replaced with `]`, with a warning.

### description field

`description` sets the transaction's [description](#description-1), if any.

Journal format can't represent a semicolon in a description
(when reparsed, it would start a comment, truncating the description).
So any semicolons here will be replaced with `.,` (a semicolon on its side), and a warning is printed.

### comment field

`comment` sets the transaction's [comment](#transaction-comments), if any.

`commentN`, where N is a number, sets the Nth posting's comment.

You can assign multi-line comments by writing literal `\n` in the code. A comment starting with `\n` will begin on a new line.

Comments can contain [tags](#tags-1), as usual.

Posting comments can also contain a [posting date](#posting-dates). A secondary date, or a year-less date, will be ignored.

### account field

Assigning to `accountN`, where N is 1 to 99, 
sets the account name of the Nth [posting](#postings),
and causes that posting to be generated.

Most often there are two postings, so you'll want to set `account1` and `account2`.
Typically `account1` is associated with the CSV file, and is set once with a top-level assignment,
while `account2` is set based on each transaction's description, in [`if` rules](#if).

If a posting's account name is left unset but its amount is set,
the account name will be set to `expenses:unknown` or `income:unknown` (depending on the amount's sign).

### amount field

There are several ways to set posting amounts from CSV, useful in different situations.

1. **`amount`** is the oldest and simplest. Assigning to this sets the amount of the first and second postings.
  In the second posting, the amount will be negated; also, if it has a [cost](#costs) attached, it will be converted to cost.
  
2. **`amount-in`** and **`amount-out`** work exactly like the above, but should be used when
  the CSV has two amount fields (such as "Debit" and "Credit", or "Inflow" and "Outflow").
  Whichever field has a non-zero value will be used as the amount of the first and second postings.
  Here are some tips to avoid confusion:
  
    - It's not "amount-in for posting 1 and amount-out for posting 2",
      it is "extract a single amount from the amount-in or amount-out field, and use that for posting 1 and (negated) for posting 2".
    - Don't use both `amount` and `amount-in`/`amount-out` in the same rules file;
      choose based on whether the amount is in a single CSV field or spread across two fields.
    - In each record, at most one of the two CSV fields should contain a non-zero amount; the other field must contain a zero or nothing.
    - hledger assumes both CSV fields contain unsigned numbers, and it automatically negates the amount-out values.
    - If the data doesn't fit these requirements, you'll probably need an if rule (see [Setting amounts](#setting-amounts)).

3. **`amountN`** (where N is a number from 1 to 99) sets the amount of only a single posting:
  the Nth posting in the transaction.
  You'll usually need at least two such assignments to make a balanced transaction.
  You can also generate more than two postings, to represent more complex transactions.
  The posting numbers don't have to be consecutive; with if rules, higher posting numbers
  can be useful to ensure a certain order of postings.
  
4. **`amountN-in`** and **`amountN-out`** work exactly like the above, but should be used when
  the CSV has two amount fields.
  This is analogous to `amount-in` and `amount-out`, and those tips also apply here.

    If a record has values for both a numbered and an unnumbered amount rule for the same posting
    (posting 1 or 2), the numbered one is used.
    Eg with `amount %a` and `amount2 %b`, posting 2's amount is `%b`,
    or the negated `%a` in records where `%b` is empty.

5. Remember that `fields` can also do assignments. So if you name a CSV field "amount" in `fields`,
  that counts as assigning to `amount`. (If you don't want that, call it something else there,
  like "amount_".)

6. The above don't handle every situation; if you need more flexibility, use an `if` rule
  to set amounts conditionally. See [Setting amounts](#setting-amounts) below
  for more on this and on amount-setting generally.

If the CSV numbers have digit group marks (like `1,000.00`), see [`decimal-mark`](#decimal-mark).

An amount value can be an [amount expression](#amount-expressions), eg `amount1 %price + %fee`
(see [Amount signs](#amount-signs) for how this interacts with sign handling).

#### Setting amounts

Which amount fields to use depends on how the CSV shows amounts:

1. **If the amount is in a single CSV field:**

   - **If its sign indicates direction of flow:**\
     Assign it to `amountN`, to set the Nth posting's amount.
     N is usually 1 or 2 but can go up to 99.

   - **If another field indicates direction of flow:**\
     Use one or more `if` rules to set the appropriate amount sign. Eg:
     ```rules
     # assume a withdrawal unless Type contains "deposit":
     amount1  -%Amount
     if %Type deposit
       amount1  %Amount
     ```

2. **If the amount is in two CSV fields (such as Debit and Credit, or In and Out):**

   - **If both fields are unsigned:**\
     Assign one field to `amountN-in` and the other to `amountN-out`.
     hledger will automatically negate the "out" field,
     and will use whichever field value is non-zero as posting N's amount.

   - **If either field is signed:**\
     You will probably need to override hledger's sign for one or the other field,
     as in the following example:
     ```rules
     # Negate the -out value, but only if it is not empty:
     fields date, description, amount1-in, amount1-out
     if %amount1-out [1-9]
      amount1-out -%amount1-out
     ```

   - **If both fields can contain a non-zero value (or both can be empty):**\
     The -in/-out rules normally choose the value which is non-zero/non-empty.
     Some value pairs can be ambiguous, such as `1` and `none`.
     For such cases, use [`if` rules](#if) to help select the amount.
     Eg, to handle the above you could select the value containing non-zero digits:
     ```rules
     fields date, description, in, out
     if %in [1-9]
      amount1 %in
     if %out [1-9]
      amount1 %out
     ```

3. **If you want posting 2's amount converted to cost:**\
   Use the unnumbered `amount` (or `amount-in` and `amount-out`) syntax.

4. **If the CSV has only balance amounts, not transaction amounts:**\
   Assign to `balanceN`, to set a [balance assignment](#balance-assignments) on the Nth posting,
   causing the posting's amount to be calculated automatically.
   `balance` with no number is equivalent to `balance1`.
   In this situation hledger is more likely to guess the wrong default account name,
   so you may need to set that explicitly.

#### Amount signs

There is some special handling making it easier to parse and to reverse amount signs. (This only works for whole amounts, not for cost amounts such as COST in `amount1  AMT @ COST`):

- **If an amount value begins with a plus sign:**\
  that will be removed: `+AMT` becomes `AMT`

- **If an amount value is parenthesised:**\
  it will be de-parenthesised and sign-flipped: `(AMT)` becomes `-AMT`

- **If an amount value has two minus signs (or two sets of parentheses, or a minus sign and parentheses):**\
  they cancel out and will be removed: `--AMT` or `-(AMT)` becomes `AMT`

- **If an amount value contains just a sign (or just a set of parentheses):**\
  that is removed, making it an empty value. `"+"` or `"-"` or `"()"` becomes `""`.

These rules don't apply to a value containing an arithmetic operator
(`*`, `/`, or a `+` or `-` which is not a leading sign or an exponent sign as in `1e-5`),
which is read as an [amount expression](#amount-expressions) instead.
In an expression, parentheses group rather than negate: `-(%price + %fee)` is minus the sum.

To set an amount to its absolute value, ie discard its sign, use the [`abs`](#functions) function, eg `amount1 %{abs(%amt)}`.

#### Amount decimal places

When you are reading CSV data, eg with a command like `hledger -f foo.csv print`,
hledger will infer each commodity's decimal precision (and other [commodity display styles](#commodity-display-style)) from the amounts -
much as when reading a journal file without `commodity` directives (see the link).

Note, the commodity styles are not inferred from the numbers in the original CSV data;
rather, they are inferred from the amounts generated by the CSV rules.

When you are importing CSV data with the `import` command, eg `hledger import foo.csv`, there's another step:
`import` tries to make the new entries [conform](#commodity-display-style) to the journal's existing styles.
So for each commodity - let's say it's EUR - `import` will choose:

1. the style declared for EUR by [a `commodity` directive](#commodity-directive) in the journal
2. otherwise, the style inferred from EUR amounts in the journal
3. otherwise, the style inferred from EUR amounts generated by the CSV rules.

But the decimal mark is always the one the receiving file will read them with
(declared by a `decimal-mark`, `commodity` or `D` directive), so that they are read back unchanged.

TLDR: if `import` is not generating the precisions or styles you want, add a `commodity` directive to specify them.

### currency field

`currency` sets a default commodity symbol, to be used for any posting (or balance) amounts which don't have one.
You can use this if the CSV amounts do not have a currency symbol, eg if it is in a separate column.
(You can also set the symbol within an amount assignment, like `amount %amt USD`,
but sometimes it's more convenient to set it this way.)
The value can be:

- a commodity symbol, like `USD` or `$` or `"Some Fund"`; this is placed on the left of the number, with no space (`USD5`).
- or a dummy amount with that symbol, like `1 USD` or `USD 1` or `1USD`, showing the symbol's position and spacing to use.
  (The amount's number style, if any, like `1.000,00 EUR`, is also used as a default
  [display style](#commodity-display-style) for that commodity.)

Note the symbol's placement and display style don't matter much when using `import`,
since that command applies the journal's existing commodity styles to the new entries
(see [Amount decimal places](#amount-decimal-places)).

`currencyN` does the same for just the Nth posting's amount.

#### Setting currency/commodity

If the currency/commodity symbol is included in the  CSV's amount field(s):

```csv
2023-01-01,foo,$123.00
```

you don't have to do anything special for the commodity symbol, it will be assigned as part of the amount. Eg:

```rules
fields date,description,amount
```
```journal
2023-01-01 foo
    expenses:unknown         $123.00
    income:unknown          $-123.00
```

If the currency is provided as a separate CSV field:

```csv
2023-01-01,foo,USD,123.00
```

You can name that field `currency`; this is a special rule, which sets the
commodity of every amount in the transaction which doesn't have one
(placing the symbol on the left, with no separating space):

```rules
fields date,description,currency,amount
```
```journal
2023-01-01 foo
    expenses:unknown       USD123.00
    income:unknown        USD-123.00
```

To put the symbol on the right, separated by a space, give the `currency` rule a dummy amount showing that:

```rules
fields date,description,cur,amt
currency 1 %cur
amount %amt
```
```journal
2023-01-01 foo
    expenses:unknown        123.00 USD
    income:unknown         -123.00 USD
```

Or, you can use a field assignment to construct the amount yourself: `amount %amt %cur`.

### balance field

`balanceN` sets a [balance assertion](#balance-assertions) amount
(or if the posting amount is left empty, a [balance assignment](#balance-assignments))
on posting N.

`balance` is a compatibility spelling for hledger <1.17;
it is equivalent to `balance1`.

You can adjust the type of assertion/assignment with the
[`balance-type` rule](#balance-type) (see below).
If the CSV has only balances, not transaction amounts, see [Setting amounts](#setting-amounts).

## `balance-type`

Balance assertions generated by [assigning to balanceN](#balance-field)
are of the simple `=` type by default,
which is a [single-commodity](#assertions-and-commodities),
[subaccount-excluding](#assertions-and-subaccounts) assertion.
You may find the subaccount-including variants more useful,
eg if you have created some virtual subaccounts of checking to help with budgeting.
You can select a different type of assertion with the `balance-type` rule:
```rules
# balance assertions will consider all commodities and all subaccounts
balance-type ==*
```

Here are the balance assertion types for quick reference:
```
=    single commodity, exclude subaccounts
=*   single commodity, include subaccounts
==   multi commodity,  exclude subaccounts
==*  multi commodity,  include subaccounts
```

## `if`

Rules can be applied conditionally, depending on patterns in the CSV data.
This is how you can categorise transactions, selecting an appropriate account based on their description (eg).

An `if` rule is the word `if`,
followed by one or more "matcher" expressions starting on the same line or the next line,
followed by one or more indented rules.
Eg,

```rules
if MATCHER
 RULE
```

or

```rules
if
MATCHER
MATCHER
MATCHER
 RULE
 RULE
```

Comment lines can appear anywhere within an `if` rule,
and blank lines can also appear among the indented rules;
these do not end the rule.
(One exception: a matcher on the same line as `if` can begin with a comment character
(eg `if #groceries` matches records containing "#groceries");
but on the lines below `if`, such a line would be read as a comment.
There, escape the comment character with a backslash, eg `\#groceries`.)

If any of the matchers succeeds, all of the indented rules will be applied.
The rules are usually [field assignments](#field-assignment),
but the following special rules may also be used within an `if` rule:

- `skip`  - skips the matched CSV record (generating no transaction from it) ([described above](#skip)).
- `end`   - skips the rest of the current CSV file ([described below](#end)).
- `merge` - combines the matched CSV record and the next record(s) into one record ([described below](#merge)).

Some examples:

```rules
# if the record contains "groceries", set account2 to "expenses:groceries"
if groceries
 account2 expenses:groceries
```

```rules
# if the record contains any of these phrases, set account2 and a transaction comment as shown
if
monthly service fee
atm transaction fee
banking thru software
 account2 expenses:business:banking
 comment  XXX deductible ? check it
```

## Matchers

There are two kinds of matcher:

1. A whole record matcher is simplest: it is just a word, single-line text fragment, or other regular expression,
   which hledger will try to match case-insensitively anywhere within the CSV record.\
  Eg: `whole foods`.

2. A field matcher has a percent-prefixed CSV field number or name before the pattern.\
   Eg: `%3 whole foods` or `%description whole foods`.\
   hledger will try to match the pattern just within the named CSV field.
   (In records combined by a [`merge` rule](#merge), a `_ROWNUM` suffix
   selects a later row's field, eg `%description_2`.)

When using these, there's two things to be aware of:

1. Whole record matchers don't see the exact original record;
   they see a reconstruction of it, in which values are comma-separated,
   and quotes enclosing values and whitespace outside those quotes are removed.\
   Eg when reading an SSV record like:   `2023-01-01 ; "Acme, Inc. " ;  1,000`\
   the whole record matcher sees instead: `2023-01-01,Acme, Inc. ,1,000`

2. Field matchers expect either a CSV field number, or a [CSV field name](#csv-fields-and-hledger-fields) declared with [`fields`](#fields).
   Anything else will cause it to match against the empty string, and probably fail silently
   (this makes it easier to reuse common rules with different CSV files).
   Don't use a hledger field name here (see [CSV fields and hledger fields](#csv-fields-and-hledger-fields)).

You can also prefix a matcher line with `!` to negate it (at the start of the line; you can't negate individual terms within the line).
Eg `! whole foods`, `! %3 whole foods`, `!%description whole foods` will match if "whole foods" is NOT present.

The pattern is, as usual in hledger, a POSIX extended regular expression
that also supports GNU word boundaries (`\b`, `\B`, `\<`, `\>`) and nothing else.
For more details and tips, see [Regular expressions in CSV rules](#regular-expressions-in-csv-rules) below.

A field matcher can also [compare the field's number or date](#comparisons), eg `%amount > 0` or `%date < 2025-01-01`,
or [test a date's day of month or month](#day-and-month-tests), eg `%date day 29..2`.

### Comparisons

In a field matcher, a comparison operator (`<`, `<=`, `>`, `>=` or `=`) and a number or date, in place of the pattern,
compares the field's value numerically, or as a date. Eg:

```rules
if %amount < 0
 account2 expenses:unknown

if %amount = 0
 skip

if %amount >= 1000
& %description transfer
 comment large transfer

if %date < 2025-01-01
 skip
```

- Write a number plainly: an optional `+` or `-` sign, digits, and optionally a decimal part,
  with no digit group marks or commodity symbol, eg `1000` or `-12.50`.
  If you write a decimal mark here it must be a period.
- Write a date in YYYY-MM-DD format, eg `2025-01-31`.
- As with [`amt:` queries](#amt-query), a number without a sign is compared with the size of the field's value, ignoring its sign:
  `%amount = 3.99` matches 3.99 and -3.99, and `%amount > 100` matches 150 and -150.
  This keeps rules working with data sources that show signs differently.
  A number with a `+` or `-` sign, or a zero, is compared with the signed value:
  `%amount < 0` matches only negative values, and `%amount > +100` matches 150 but not -150.
- With a number, the field's value is read like the [amount field](#setting-amounts):
  using the [`decimal-mark`](#decimal-mark) rule if any,
  with parentheses or a double minus sign meaning negative,
  and ignoring any commodity symbol.
- With a date, the field's value is read like the date field:
  using the [`date-format`](#date-format) rule if any, otherwise the simple date formats.
  So in a CSV with several date fields, only those in that format can be compared.
  Any time in the value is ignored, and the date is the one written in the field, with no time zone conversion.
- A value which can't be read as a number or date (eg an empty value) never matches (so with `!` it always matches).
  If a comparison never matches, check that the field's values are in the expected format.
- A field matcher pattern beginning with `<`, `>` or `=` is always a comparison.
  To match text beginning with one of those characters, write the character in brackets, eg `%description [<]b>`.

### Day and month tests

In a field matcher, the word `day` and a day of month (1 to 31), or the word `month` and a month (1 to 12),
or a range of these, in place of the pattern, tests the day of month or month of the field's date.
This helps identify recurring transactions whose dates vary by a few days. Eg:

```rules
# a monthly charge, near the end or start of the month
if APPLE.COM/BILL
& %amount = 3.99
& %date day 29..2
 account2 expenses:equipment

# a yearly renewal, around March 15th
if DOMAIN RENEWAL
& %date month 3
& %date day 13..17
 account2 expenses:web
```

- `day 15` matches the 15th of any month; `day 10..14` matches the 10th to the 14th.
  Likewise `month 3` matches March, and `month 4..6` matches April to June.
- A range whose first value is greater than its second wraps around:
  `day 29..2` matches the 29th, 30th, 31st, 1st and 2nd, and `month 11..2` matches November to February.
- Days a month doesn't have don't occur in it: in February, `day 29..2` matches only the 1st and 2nd
  (use `day 28..2` to include February 28th).
- The field's value is read as a date, as for [comparisons](#comparisons),
  so this works however the CSV writes its dates, if the `date-format` rule matches them.
  A value which can't be read as a date never matches (so with `!` it always matches).
- A field matcher pattern beginning with `day` or `month` and a number is always a day or month test,
  and an invalid value or range is an error.
  Other patterns beginning with those words, like `%description day pass`, are regular expressions as usual.

### Multiple matchers

When an `if` rule has multiple matchers, each on its own line,

- By default they are OR'd (any of them can match).
- Matcher lines beginning with `&` (or `&&`) are AND'ed with the matcher above (all in the AND'ed group must match).
- Matcher lines beginning with `& !` (or `&& !`) are first negated and then AND'ed with the matcher above.

You can also combine multiple matchers on the same line separated by `&&` (AND) or `&& !` (AND NOT).
Eg `%description amazon && %date 2025-01-01` will match only when the
description field contains "amazon" and the date field contains "2025-01-01".

### Match groups

Matchers can define match groups: parenthesised portions of the regular expression
which are available for reference in field assignments. Groups are enclosed
in regular parentheses (`(` and `)`) and can be nested. Each group is available
in field assignments using the token `\N`, where N is an index into the match groups
for this `if` rule (e.g. `\1`, `\2`, etc.).

Example: Warp credit card payment postings to the beginning of the billing period (Month
start), to match how they are presented in statements, using [posting dates](#posting-dates):

```rules
if %date (....-..)-..
  comment2 date:\1-01
```

Another example: Read the expense account from the CSV field, but throw away a prefix:

```rules
if %account1 liabilities:family:(expenses:.*)
    account1 \1
```

### Regular expressions in CSV rules

Regular expressions in `if` conditions (AKA matchers) are POSIX extended regular expressions,
that also support GNU word boundaries (`\b`, `\B`, `\<`, `\>`), and nothing else.
(For more detail, see [Regular expressions](#regular-expressions).)

Here are some examples that might be useful in CSV rules:

- Is field "foo" truly empty ? `if %foo ^$`
- Is it empty or containing only whitespace ? `if %foo ^ *$`
- Is it non-empty ? `if %foo .`
- Does it contain non-whitespace ? `if %foo [^ ]`

To test the value of a numeric field, a [comparison](#comparisons) like `if %foo > 0` is usually easiest.
But you can also use a regular expression, eg for values that can't be read as an amount.

Note the content and layout of number fields in CSV varies,
and can change over time (eg if you switch data providers).
So numeric regexps are always somewhat specific to your particular CSV data;
and it's a good idea to make them defensive and robust if you can.

Here are some examples:

- Does foo contain a non-zero number ? `if %foo [1-9]`
- Is it negative ? `if %foo -`
- Is it non-negative ? `if ! %foo -`
- Is it >= 10 ? `if %foo [1-9][0-9]+\.` (assuming a decimal period and no leading zeros)
- Is it >= 10 and < 20 ? `if %foo \b1[0-9]\.`

<a name="if-table"></a>

## `ifs`

An "ifs table" is a more compact way to write many [if rules](#if).

- The first line begins with `ifs`, then one or more [hledger field names](#hledger-fields),
  all separated by a delimiter character (any punctuation character, your choice) plus optional whitespace.
  (An older form is also supported for backward compatibility: `if` followed by the delimiter with no space between them.)
- The following lines begin with a [matcher](#matchers), then values to assign to each of those hledger fields.
- Comment lines, beginning with `;` or `#` (optionally indented), are also allowed.
- A blank line (or the end of the file) ends the table.

Eg:

```rules
ifs     | HLEDGERFIELD1 | HLEDGERFIELD2 | ...
MATCHER | VALUE         | VALUE         | ...
MATCHER | VALUE         | VALUE         | ...
MATCHER | VALUE         | VALUE         | ...
<empty line>
```

This means: for each line in turn, if the matcher matches the current CSV record,
assign all of the non-blank values on that line, without their surrounding whitespace, to the corresponding hledger fields.
All of the lines are processed, so later lines may override earlier ones.
Except for the blank/whitespace handling, it's equivalent to writing these if rules:

```rules
if MATCHER
  HLEDGERFIELD1 VALUE
  HLEDGERFIELD2 VALUE
  ...

if MATCHER
  HLEDGERFIELD1 VALUE
  HLEDGERFIELD2 VALUE
  ...

if MATCHER
  HLEDGERFIELD1 VALUE
  HLEDGERFIELD2 VALUE
  ...
```

Because every matching row is applied in order, the last one that matches wins.
To supply a default, set the field before the table (or put a catch-all matcher such as `.*` as the first row); later, more-specific rows will override it when they match.

```rules
account2  expenses:unknown

ifs | account2
WHOLE FOODS | expenses:food
WHOLE FOODS.*organic | expenses:food:organic
```

In this example a transaction whose description contains "WHOLE FOODS organic" matches both WHOLE FOODS rows; the last assignment is the one that remains.

The [`skip`](#skip), [`end`](#end) and [`merge`](#merge) actions can also be table columns.
Write a number in the cell on lines where the action should happen, and leave it blank on other lines.
For `skip` and `merge` the number is how many records to skip or merge (1 or more);
for `end`, write 1 (any non-blank value will end). Eg:

```rules
ifs                 | account2         | skip
atm withdrawal fee  | expenses:banking |
transfer to savings |                  | 1
```

The delimiter must appear the same number of times in each line of the table,
and it must not appear in the field names, matchers, or values used in the table
(though inside `%{...}` expressions is ok). You cannot escape it with a backslash.

Note, the delimiter in an ifs table is unrelated to the one used in the data file
(consider avoiding `,` or `;`, because they look confusing).

In fact, it's hard to find a delimiter character that never clashes with anything,
so the flexibility can be useful. Some examples:

```rules
# | as delimiter; can use a leading !, can't use regex | operator
ifs                     | account2          | comment
! %amount [0-9][0-9]+\. | expenses:misc     |
%desc amazon            | expenses:shopping |
%desc amzn              | expenses:shopping |
%amount [0-9]{4,}       |                   | TODO: large amount, check it
```

```rules
# ! as delimiter; can't use leading !, can use regex |
ifs               ! account2
%desc amazon|amzn ! expenses:shopping
```

```rules
# ` as delimiter; can use both leading ! and regex |
ifs                     ` account2
! %amount [0-9][0-9]+\. ` expenses:misc
%desc amazon|amzn       ` expenses:shopping
```

## `end`

The word `end`, used inside an [`if`](#if) or [`ifs`](#ifs) rule,
tells hledger to skip the current record and remaining records in the current CSV file, whenever the condition is true.
Eg:

```rules
# if an empty record is seen (assuming five fields), ignore the rest of the CSV file
if ,,,,
 end
```

## `merge`

```rules
if MATCHER
 merge N
```

Some banks and brokers export a single transaction as multiple CSV records -
eg a currency conversion or stock trade, with each side of the trade on its own row.
The `merge` rule combines such related records,
so that they can generate a single journal transaction.

When a record matches an `if` rule containing `merge N`
(the word `merge` followed by a number, or no number, meaning 1),
the next N records are joined onto the matched record, forming a group of rows.
Conversion then proceeds as usual, with the whole group generating one transaction.

Fields of the later rows are referenced by adding a `_ROWNUM` suffix
to the usual field name or number:
`%amt_2` or `%4_2` is row 2's `amt`/fourth field (and `%amt_1` is the first row's).
Unsuffixed references (`%amt`, `%4`) mean the first row
(except in an [`each row`](#each-row) block, where they mean the current row),
so the same [`fields`](#fields) list describes every row.
A reference to a row that isn't there (eg in an unmerged record)
just has an empty value.
And if you have declared a field name that looks like `NAME_ROWNUM`,
it keeps its declared meaning; the suffix interpretation is only a fallback.

For example, to convert this two-row currency conversion:

```csv
2026-09-01,PAYMENT,coffee,-3.50,USD
2026-09-02,CONVERT,converted USD to EUR,-100.00,USD
2026-09-02,CONVERT,converted USD to EUR,90.00,EUR
```

```rules
fields date, type, desc, amt, cur
description %desc
account1 assets:bank:%cur
amount1  %amt %cur

# a conversion's second row holds the amount received; make it posting 2
if %type CONVERT
 merge
 account2 assets:bank:%cur_2
 amount2  %amt_2 %cur_2

if %type PAYMENT
 account2 expenses:unknown
```

```cli
$ hledger print -f conversion.csv
2026-09-01 coffee
    assets:bank:USD          -3.50 USD
    expenses:unknown

2026-09-02 converted USD to EUR
    assets:bank:USD        -100.00 USD
    assets:bank:EUR          90.00 EUR
```

Things to note:

- `merge` can also be used as a top-level rule (unconditionally),
  useful for files where every transaction is exactly N+1 rows.
- `skip` and `end` rules are applied before row merging -
  skipped records don't count toward a merge group.
- The rows of a group must be consecutive in the file (ignoring skipped records),
  and the merging record must be the first of them.
- Matchers which (if successful) will trigger a `merge` rule,
  can only usefully reference the first row's fields -
  the other row fields will be empty at this stage.
- But once a `merge` rule has been evaluated, later `if` rules 
  can see the whole group; eg
  a whole-record matcher will see all of its rows combined as one,
  and field matchers can use `%FIELD_ROWNUM` references.
- If fewer than N records remain in the file, just those are merged.

### `merge by`

```rules
merge by REFS
```

`merge by` joins the following records which have the same key as this one.
REFS is one or more CSV field references (eg `%id`) or [`%{...}` expressions](#functions), separated by spaces,
and the key is their values.
Use it when each transaction's rows share an id, and the number of rows varies.

- The rows must be consecutive. A key seen again after a different one starts a new transaction.
- A record whose referenced values are all empty is not merged. If only some are empty, the key is compared as usual.
- In an `if` rule, `merge by` applies when the group's first record matches.
  Following records join if their key is the same, whether or not they match.
- Each reference must be a whole field, not text around one. To change a value before comparing, use an expression,
  eg `merge by %{lower(%id)}`.
- Rows that no rule refers to are ignored. So when `merge by` (or `merge while`) joins more rows
  than the highest `%FIELD_ROWNUM` referenced, and there is no [`each row`](#each-row) block,
  hledger shows a warning (once per file).

For example, `hledger print -O csv` writes a row for each posting, with the transaction's number in the `txnidx` field:

```csv
"txnidx","date","date2","status","code","description","comment","account","amount","commodity","debit","credit","posting-status","posting-comment"
"1","2026-01-01","2026-01-03","*","2102","Invoice | Company Inc.","qbid:10350","assets:receivable","5555.00","$","5555.00","","",""
"1","2026-01-01","2026-01-03","*","2102","Invoice | Company Inc.","qbid:10350","revenues:sales","-5555.00","$","","5555.00","","Some Company"
"2","2026-01-02","","","","Payment","","assets:checking","60","€","60","","",""
"2","2026-01-02","","","","Payment","","assets:receivable","-60","€","","60","",""
```

These rules (in `print.csv.rules`) read its transactions back, with an [`each row`](#each-row) block making a posting from each row:

```rules
skip 1
fields txnidx, date, d2, status, code, description, comment, account, amount, commodity, debit, credit, pstatus, pcomment
merge by %txnidx

# date2 is often empty, which the date2 field doesn't accept
if %d2 .
 date2 %d2

each row
 account  %account
 amount   %amount
 currency %commodity
 comment  %pcomment
```

```cli
$ hledger print -f print.csv
2026-01-01=2026-01-03 * (2102) Invoice | Company Inc.  ; qbid:10350
    assets:receivable                          $5555.00
    revenues:sales                            $-5555.00  ; Some Company

2026-01-02 Payment
    assets:checking                              €60
    assets:receivable                           €-60

```

The `fields` rule names the date, status, code, description and comment columns after the hledger fields,
so it assigns them directly, from the first row.
(It doesn't assign the `amount` column, since this file has an `each row` block; see [`each row`](#each-row).)
Costs and posting statuses are lost: `print -O csv` doesn't show costs, and CSV rules can't set a posting's status.

### `merge while`

```rules
merge while MATCHER
```

`merge while` joins the following records for as long as they match.
MATCHER is written as in an [`if` rule](#matchers), on one line;
several can be combined there with `&&` and `&& !`.
Each following record is tested on its own, so `%FIELD_ROWNUM` references are empty here.
Use it when a transaction is a header row followed by detail rows that don't repeat its id.

For example, some accounting reports have a row with a transaction's id, date and description,
then a row for each posting, then a total row:

```csv
1001,2026-01-05,invoice ACME,,
,,,assets:receivable,100
,,,income:sales,-100
,,Total for 1001,,0
1002,2026-01-06,cash sale,,
,,,assets:cash,20
,,,income:sales,-20
```

```rules
fields id, date, desc, acct, amt
# skip rules apply before merging, so the total rows don't end or join a transaction
if %desc ^Total for
 skip
merge while %id ^$
description %desc
# a posting from each row; the header row has no account, so it makes none
each row
 account %acct
 amount  %amt
```

```cli
$ hledger -f report.csv print
2026-01-05 invoice ACME
    assets:receivable            100
    income:sales                -100

2026-01-06 cash sale
    assets:cash                   20
    income:sales                 -20
```

To stop earlier, add conditions: eg `merge while %id ^$ && ! %kind new`
stops at a row whose `kind` field contains `new`.

## `each row`

```rules
each row
 RULES
```

An `each row` block generates postings from each row of a record group, however many rows it has.
Use it with [`merge`](#merge) rules, when transactions have varying numbers of rows.
There can be one `each row` block, at top level, with its rules indented below it.
A record that wasn't merged is a group of one row, so `each row` works without a merge rule too.

In its simplest form, the block's rules make one posting for each row:

```rules
fields id, date, description, account, debit, credit
merge by %id
each row
 account    %account
 amount-in  %debit
 amount-out %credit
```

The rules allowed in `each row` are `account`, `amount`, `amount-in`, `amount-out`, `balance`, `comment` and `currency`,
plus `if`, `ifs` and `posting`.
They work like the numbered rules (`account1`, `amount1`, ...), but set only the posting being generated.
(The special treatment of unnumbered `amount` rules, for postings 1 and 2, doesn't apply.)
As with numbered postings:

- An empty account generates no posting. Header and memo rows usually have no account, so they generate nothing.
- An amount (or balance) with no account rule goes to `expenses:unknown`, or `income:unknown` if negative.
- An account with no amount makes a posting whose amount is found by balancing.
  A transaction can have only one such posting.

Inside `each row`, a CSV field reference like `%account` means the current row's field.
`%FIELD_N` still means row N's field, and `%FIELD_1` means the first row's, eg a header row's id.
A whole-record matcher tests just the current row.
When `each row` sets no currency, the top-level `currency` rule is used, also evaluated for the current row;
so eg `currency %cur` gives each row's posting the currency in that row.
In `%{...}` expressions, `amount`, `balance`, `comment` and `currency` refer to the posting's own fields
(transaction fields like `description` are empty there).

The postings made by numbered rules come first,
then the postings from each row in turn, in the order they are written.

In a rules file with an `each row` block, the names `amount`, `amount-in`, `amount-out` and `balance` are for each row's postings.
Their [top-level meaning](#amount-field), setting postings 1 and 2, isn't available there:
a `fields` list naming a column `amount` (etc.) just names it, so `%amount` can be used in `each row`,
and an `amount` (etc.) rule outside the block is an error.
To add fixed postings, use numbered rules, like `amount1`.

### Several postings for each row

To generate more than one posting from each row, write `posting` blocks inside `each row`:

```rules
each row
 posting
  account income:sales
  amount  -%net
 posting
  account liabilities:sales-tax
  amount  -%tax
```

Rules written directly in `each row` are then defaults for all of its postings,
and a posting's own rule for the same field wins.
In that rule, the field's own name in a `%{...}` expression gives the default it replaces,
eg `comment %{comment}, with tax`.
`amount`, `amount-in` and `amount-out` count as one field here:
a posting with its own `amount-in` doesn't use a default `amount`.

### `if` and `ifs` in `each row`

`if` rules and `ifs` tables can be used directly in `each row`, and in `posting` blocks.
They test the current row, and as at top level, they override the unconditional rules beside them.
An `if` rule can also contain `posting` blocks, which are generated only for the rows it matches.
It can't contain both `posting` blocks and other rules, or another `if` rule or `ifs` table.

```rules
each row
 if %type Invoice
  posting
   account %account
   amount  %net
  posting
   account liabilities:sales-tax
   amount  %tax
 if %type Payment
  posting
   account    %account
   amount-in  %debit
   amount-out %credit
```

Indentation shows what is inside what:
a `posting` block or `if` rule contains the following lines which are indented more than it is.
An `if` rule's further matchers go on the lines below it, indented as much as `if`.
As at top level, an `ifs` table ends at a blank line;
without one, the lines after it would be read as more table rows.
A tab counts as one space, so it's best not to mix tabs and spaces.

### `each row` example

A QuickBooks "Journal" report has a row with each transaction's number, then a row for each posting,
then a total row:

```csv
Trans #,Date,Transaction Type,Num,Name,Memo/Description,Account #,Account,Debit,Credit
10350,,,,,,,,,
,1/1/26,Invoice,2102,Customer A,,1200,Accounts Receivable,"100,000.00",
,1/1/26,Invoice,2102,Customer A,Some Company,4000,Sales,,"100,000.00"
,,,,,Purchase Order #12,,,,
Total for 10350,,,,,,,,"100,000.00","100,000.00"
```

```rules
skip 1
fields id, date, type, num, name, description, acctnum, account, debit, credit
date-format %-m/%-d/%y
currency $

if %id ^Total
 skip

# a transaction number starts a transaction; the rows below it, with no number, join it
if %id ^[0-9]+$
 merge while %id ^$

# the transaction fields come from the first posting row, row 2
date        %date_2
code        %num_2
description %type_2 %name_2
comment     qbid:%id

# a posting from each row; the header and memo rows have no account, so they make none
each row
 account    %acctnum %account
 amount-in  %debit
 amount-out %credit
 comment    %description
```

```cli
$ hledger -f journal.csv print
2026-01-01 (2102) Invoice Customer A  ; qbid:10350
    1200 Accounts Receivable                $100,000.00
    4000 Sales                             $-100,000.00  ; Some Company
```

## `include`

```rules
include RULESFILE
```

This includes the contents of another CSV rules file at this point.
`RULESFILE` is an absolute file path or a path relative to the current file's directory.
This can be useful for sharing common rules between several rules files, eg:
```rules
# someaccount.csv.rules

## someaccount-specific rules
fields   date,description,amount
account1 assets:someaccount
account2 expenses:misc

## common rules
include categorisation.rules
```

Since included rules are effectively inlined, and since for most rules the
last declaration wins, you can override an included file's rules by writing
rules after the `include` line.

## Working with CSV

Some tips for creating rules and importing CSV data regularly:

### CSV rules examples

For real-world rules files for many banks, brokers, exchanges and apps,
see the [hledger CSV rules library](https://github.com/hledgerorg/hledger/tree/main/examples/csv)
in the hledger repo. These aren't necessarily maintained, and may need adapting,
but they are a good source of ideas and examples.

### Rapid feedback

It's a good idea to get rapid feedback while creating/troubleshooting CSV rules.
Here's a good way, using entr from [eradman.com/entrproject](https://eradman.com/entrproject):
```cli
$ ls foo.csv* | entr bash -c 'echo ----; hledger -f foo.csv print desc:SOMEDESC'
```
A desc: query (eg) is used to select just one, or a few, transactions of interest.
"bash -c" is used to run multiple commands, so we can echo a separator each time
the command re-runs, making it easier to read the output.

### Well factored rules

Some things that can help reduce duplication and complexity in rules files:

- Extracting common rules usable with multiple CSV files into a `common.rules`, and adding [`include common.rules`](#include) to each CSV's rules file.

- Splitting `if` rules into smaller `if` rules, extracting the frequently used parts.

### Deduplicating, importing

When you download a CSV file periodically, eg to get your latest bank
transactions, the new file may overlap with the old one, containing
some of the same records.

The [import](#import) command will (a) detect the new
transactions, and (b) append just those transactions to your main
journal. It is idempotent, so you don't have to remember how many
times you ran it or with which version of the CSV.
(It keeps state in a hidden `.latest.FILE.csv` file,
or with a [`dedup`](#dedup) rule, a `.seen.FILE.csv` file.)
This is the easiest way to import CSV data. Eg:

```cli
# download the latest CSV files, then run this command.
# Note, no -f flags needed here.
$ hledger import *.csv [--dry]
```

This method works for most CSV files.
(Where records have a stable chronological order, and new records appear only at the new end.
If not, but the records have unique ids, use a [`dedup uid`](#dedup) rule.)

A number of other tools and workflows, hledger-specific and otherwise,
exist for converting, deduplicating, classifying and managing CSV
data. See:

- <https://hledger.org/workflows.html#comparing-csv-workflows>
- <https://hledger.org/doc.html#setups-and-workflows>
- <https://plaintextaccounting.org> -> data import/conversion

### Valid transactions

After reading a CSV file, hledger post-processes and validates the
generated journal entries as it would for a journal file - balancing
them, applying balance assignments, and canonicalising amount styles.
Any errors at this stage will be reported in the usual way, displaying
the problem entry.

There is one exception: balance assertions, if you have generated
them, will not be checked, since normally these will work only when
the CSV data is part of the main journal. If you do need to check
balance assertions generated from CSV right away, pipe into another hledger:
```cli
$ hledger -f file.csv print | hledger -f- print
```

## How CSV rules are evaluated

Here's how to think of CSV rules being evaluated.
If you get a confusing error while reading a CSV file, it may help to try to understand which of these steps is failing:

1. Any [included](#include) rules files are inlined, from top to bottom, depth first
   (scanning each included file for further includes, recursively, before proceeding).

2. Top level rules (`date-format`, `fields`, `newest-first`, `skip` etc) are read, top to bottom.
   "Top level rules" means non-conditional rules.
   If a rule occurs more than once, the last one wins;
   except for the `skip` rule, where the first one wins,
   and the `source` rule, which may occur only once.
   A rule written after an `include` would override the same rule in the included file.

3. The CSV file is read as text.
   Any non-ascii characters will be decoded using the text encoding specified by the `encoding` rule,
   otherwise the system locale's text encoding.

4. Any top-level skip or end rule is applied.
   `skip [N]` immediately skips the current or next N CSV records;
   `end` immediately skips all remaining CSV records (not normally used at top level).

5. Now any remaining CSV records are processed. For each CSV record, in file order:

   - Is there a conditional skip/end rule that applies for this record ?
     Search the `if` rules, from top to bottom, for a succeeding one containing a `skip` or `end` rule.
     If found, skip the specified number of CSV records, then continue at 5.\
     Otherwise...

   - Is there a `merge` rule that applies for this record (top level or conditional) ?
     If so, join the next N CSV records (or with `merge by`, the following records with the same key;
     with `merge while`, the following records which match) onto this record, making one combined record.
 
   - Do some basic validation on this CSV record (eg, check that it has at least two fields).

   - For each hledger field (`date`, `description`, `account1`, etc.):
 
     1. Get the field's assigned value,
        first searching top level assignments, made directly or by the `fields` rule,
        then assignments made inside succeeding `if` rules.
        If there are more than one, the last one wins
        (though it can include the previous one's value with `%{FIELDNAME}`).

     2. Compute the field's actual value (as text),
        by interpolating any %CSVFIELD references and %{...} expressions within the assigned value
        (which may use other hledger fields' values, computing them first);
        or by choosing a default value if there was no assignment.

   - Generate a hledger transaction from the hledger field values,
     parsing them if needed (eg from text to an amount).
     If there is an `each row` block, evaluate its rules for each row of the record in turn,
     adding the postings they generate after the numbered ones.

This is all done by the CSV reader, one of several readers hledger can use to read transactions from an input file.
When all input files have been read successfully,
their transactions are passed to whichever hledger command the user specified.

<a name="timeclock-format"></a>

# Timeclock

hledger can read time logs in the timeclock time logging format
of [timeclock.el](http://www.emacswiki.org/emacs/TimeClock).
As with [Ledger](http://ledger-cli.org/3.0/doc/ledger3.html#Time-Keeping),
hledger's timeclock format is a subset/variant of timeclock.el's.

hledger's timeclock format was updated in hledger 1.43 and 1.50.
If your old time logs are rejected, you should adapt them to modern hledger;
for now, you can restore the pre-1.43 behaviour with the `--old-timeclock` flag.

Here is the timeclock format (in hledger 1.50+):

```timeclock
# Comment lines like these, and blank lines, are ignored:
# comment line
; comment line
* comment line

# Lines beginning with b, h, or capital O are also ignored, for compatibility:
b SIMPLEDATE HH:MM[:SS][+-ZZZZ][ TEXT]
h SIMPLEDATE HH:MM[:SS][+-ZZZZ][ TEXT]
O SIMPLEDATE HH:MM[:SS][+-ZZZZ][ TEXT]

# Lines beginning with i or o are are clock-in / clock-out entries:
i SIMPLEDATE HH:MM[:SS][+-ZZZZ] ACCOUNT[  DESCRIPTION][;COMMENT]]
o SIMPLEDATE HH:MM[:SS][+-ZZZZ][ ACCOUNT][;COMMENT]
```

The date is a hledger [simple date](#simple-dates) (YYYY-MM-DD or similar).
The time parts must use two digits.
The seconds are optional.
A + or - four-digit time zone is accepted for compatibility, but currently ignored; times are always interpreted as a local time.

In clock-in entries (`i`), the account name is required.
A transaction description, separated from the account name by 2+ spaces, is optional.
A transaction comment, beginning with `;`, is also optional.
(Indented following comment lines are also allowed, as in journal format.)

Clock-out entries (`o`) have no description, but can have a comment if you wish.
A clock-in and clock-out pair form a "transaction" posting some number of hours to an account - also known as a session.
Eg:

```timeclock
i 2015/03/30 09:00:00 session1
o 2015/03/30 10:00:00
```

```cli
$ hledger -f a.timeclock print
2015-03-30 * 09:00-10:00
    (session1)           1.00h
```

Clock-ins and clock-outs are matched by their account/session name.
If a clock-out does not specify a name, the most recent unclosed clock-in is closed.
You can have multiple sessions active simultaneously.
Entries are processed in the order they are parsed.
Sessions spanning more than one day are automatically split at day boundaries.

Eg, the following time log:

```timeclock
i 2015/03/30 09:00:00 some account  optional description after 2 spaces ; optional comment, tags:
o 2015/03/30 09:20:00
i 2015/03/31 22:21:45 another:account
o 2015/04/01 02:00:34
i 2015/04/02 12:00:00 another:account  ; this demonstrates multiple sessions being clocked in
i 2015/04/02 13:00:00 some account
o 2015/04/02 14:00:00
o 2015/04/02 15:00:00 another:account
```

generates these transactions:

```cli
$ hledger -f t.timeclock print
2015-03-30 * optional description after 2 spaces   ; optional comment, tags:
    (some account)           0.33333333h

2015-03-31 * 22:21-23:59
    (another:account)           1.6375h

2015-04-01 * 00:00-02:00
    (another:account)           2.00944444h

2015-04-02 * 12:00-15:00  ; this demonstrates multiple sessions being clocked in
    (another:account)           3.00h

2015-04-02 * 13:00-14:00
    (some account)           1.00h

```

Here is a
[sample.timeclock](https://raw.github.com/hledgerorg/hledger/main/examples/sample.timeclock) to
download and some queries to try:

```cli
$ hledger -f sample.timeclock balance                               # current time balances
$ hledger -f sample.timeclock register -p 2009/3                    # sessions in march 2009
$ hledger -f sample.timeclock register -p weekly --depth 1 --empty  # time summary by week
```

To generate time logs, ie to clock in and clock out, you could:

- use these shell aliases at the command line:

    ```cli
    alias ti='echo i `date "+%Y-%m-%d %H:%M:%S"` $* >>$TIMELOG'
    alias to='echo o `date "+%Y-%m-%d %H:%M:%S"` >>$TIMELOG'
    ```

- or Emacs's built-in timeclock.el, or
  the extended [timeclock-x.el](http://www.emacswiki.org/emacs/timeclock-x.el),
  and perhaps the extras in [ledgerutils.el](http://hub.darcs.net/simon/ledgertools/ledgerutils.el)

- or use the old `ti` and `to` scripts in the [ledger 2.x repository](https://github.com/ledger/ledger/tree/maint/scripts).
  These rely on a "timeclock" executable which I think is just the ledger 2 executable renamed.


<a name="timedot-format"></a>

# Timedot

`timedot` format is hledger's human-friendly time logging format.
Compared to [`timeclock` format](#timeclock), it is
more convenient for quick, approximate, and retroactive time logging,
and more human-readable (you can see at a glance where time was spent).
A quick example:

```timedot
2023-05-01
hom:errands          .... ....  ; two hours; the space is ignored
fos:hledger:timedot  ..         ; half an hour
per:admin:finance               ; no time spent yet
```

hledger reads this as a transaction on this day with three
(unbalanced) postings, where each dot represents 0.25 (of an hour, we usually assume).

```cli
$ hledger -f a.timedot print   # .timedot file extension (or timedot: prefix) is required
2023-05-01 *
    (hom:errands)                                  2.00  ; two hours; the space is ignored
    (fos:hledger:timedot)                          0.50  ; half an hour
    (per:admin:finance)                            0.00  ; no time spent yet
```

A timedot file specifies a series of transactions, usually one per day.
(Unlike in a journal file, these "transactions" don't need to balance;
time logs use "single entry accounting".)

Each transaction begins with a **date line**: a line whose first word looks like a [simple date](#simple-dates),
ie three groups of digits separated by `-`, `/`, or `.`
(if these cannot be parsed as a valid date, an error is raised).
After the date, on the same line, there can optionally be a transaction description,
and after `;`, a [transaction comment](#transaction-comments) (possibly containing tags).

After the date line are zero or more **posting lines**. 
A timedot posting line begins with a hledger-style [account name](#account-names), optionally indented.
After the account name there are **two or more spaces** and then a **timedot amount**.
(Or nothing, which is equivalent to a zero amount.)

Timedot amounts can be written in several ways:

  - One or more **dots** (`.`) \
    Each dot represents a quarter hour.
    (There's no commodity symbol, but usually we assume hours.)
    Spaces can optionally be used for aligning or grouping dots,
    eg `.... .... ..` is easy to read as 2.5 hours.

  - A **bare number** (integer or decimal) \
    This can be more precise or more convenient, eg for large durations.

  - A **number followed by a time unit** (`s`, `m`, `h`, `d`, `w`, `mo`, or `y`) \
    representing seconds, minutes, hours, days, weeks, months or years,
    which will be converted to hours using these ratios:
    60s  = 1m,
    60m  = 1h,
    24h  = 1d,
    7d   = 1w,
    30d  = 1mo,
    365d = 1y.
    This allows use of more convenient time units.
  
  - One or more **timedot letters** \
    These work like dots,
    except they also generate a posting tag `t:` (short for "type") with the letter as its value,
    and a separate posting for each of the letter values.
    This adds a second dimension of categorisation - in addition to account name,
    you'll have the `t` tag's value, which can be shown in reports with `--pivot t`, `--pivot acct:t`, etc.

Posting lines can end with a hledger-style [posting comment](#posting-comments) (text after `;`), optionally containing tags.

Lines beginning with `#` or `;` are **comment lines**, and ignored. Blank lines are also ignored.

There is some additional support for users of Emacs org mode:

- Before the first date line, lines beginning with `*` are also treated as comments,
  and ignored. This allows top-level org headings in a timedot file.

- From the first date line onward, org heading prefixes (one or more `*`'s followed by a space)
  are ignored, with the rest of the line being parsed normally.
  This allows timedot date or posting lines to also be org headings.

Timedot files don't support directives like journal files.
So a common pattern is to have a main journal file that contains any needed directives,
and then [includes](#include-directive) the timedot file (`include time.timedot`).

## Timedot examples

Numbers:

```timedot
2016/2/3
inc:client1   4
fos:hledger   3h
biz:research  60m
```

Dots:

```timedot
# on this day, 6h was spent on client work, 1.5h on haskell FOSS work, etc.
2016/2/1
inc:client1   .... .... .... .... .... ....
fos:haskell   .... ..
biz:research  .

2016/2/2
inc:client1   .... ....
biz:research  .
```
```cli
$ hledger -f a.timedot print date:2016/2/2
2016-02-02 *
    (inc:client1)                                  2.00
    (biz:research)                                 0.25
```
```cli
$ hledger -f a.timedot bal --daily
Balance changes in 2016-02-01..2016-02-02:

              || 2016-02-01  2016-02-02 
==============++========================
 biz:research ||       0.25        0.25 
 fos:haskell  ||       1.50           0 
 inc:client1  ||       6.00        2.00 
--------------++------------------------
              ||       7.75        2.25 
```

Letters:

```timedot
# Activity types:
#  c cleanup/catchup/repair
#  e enhancement
#  s support
#  l learning/research

2023-11-01
work:adm  ccecces
```
```cli
$ hledger -f a.timedot print
2023-11-01 *
    (work:adm)                                     1.00  ; t:c
    (work:adm)                                     0.50  ; t:e
    (work:adm)                                     0.25  ; t:s
```
```cli
$ hledger -f a.timedot bal
                1.75  work:adm
--------------------
                1.75  
```
```cli
$ hledger -f a.timedot bal --pivot t
                1.00  c
                0.50  e
                0.25  s
--------------------
                1.75  
```

Org:

```timedot
* 2023 Work Diary
** Q1
*** 2023-02-28
**** DONE
yoga  ....
**** BEGUN
hom:chores
 cleaning  ...
 water plants
  outdoor - one full watering can
  indoor - light watering
**** TODO
adm:planning:trip
*** LATER
```

Using `.` as account name separator:

```timedot
2016/2/4
fos.hledger.timedot  4h
fos.ledger           ..
```
```cli
$ hledger -f a.timedot --alias '/\./=:' bal -t
                4.50  fos
                4.00    hledger:timedot
                0.50    ledger
--------------------
                4.50  
```

# PART 4: CONCEPTS

# Time periods

<a name="report-period"></a>

## Report start & end date

Most hledger reports will by default show the full time period represented by the journal.
The report start date will be the earliest transaction or posting date,
and the report end date will be the latest transaction, posting, or market price date.

Often you will want to see a shorter period, such as the current month.
You can specify a start and/or end date with the
[`-b/--begin`](#options),
[`-e/--end`](#options),
or
[`-p/--period`](#period-expressions) options,
or a [`date:`](#queries) query argument, described below.
All of these accept the [smart date](#smart-dates) syntax, also described below.

End dates are exclusive; specify the day after the last day you want to see in the report.

When dates are specified by multiple options, the last (right-most) option wins.
And when `date:` queries and date options are combined, the report period will be their intersection.

Examples:

`-b 2016/3/17`
: beginning on St. Patrick’s day 2016

`-e 12/1`
: ending at the start of December 1st in the current year

`-p 'this month'`
: during the current month

`-p thismonth`
: same as above, spaces are optional

`-b 2023`
: beginning on the first day of 2023

`date:2023..` or `date:2023-`
: same as above

`-b 2024 -e 2025 -p '2000 to 2030' date:2020-01 date:2020 `
:\
during January 2020 (the smallest common period, with the -p overriding -b and -e)

## Smart dates

In hledger's user interfaces (though not in the journal file), you can optionally use "smart date" syntax.
Smart dates can be written with english words, can be relative, and can have parts omitted.
Missing parts are inferred as 1, when needed.
Smart dates can be interpreted as dates or periods depending on the context.

Examples:

`2004-01-01`, `2004/10/1`, `2004.9.1`, `20240504`, `2024Q1`
:\
Exact dates. The year must have at least four digits, the month must be 1-12, the day must be 1-31, the separator can be `-` or `/` or `.` or nothing.
The q can be upper or lower case and the quarter number must be 1-4.

`2004-10`
: start of month

`2004q3`
: start of third quarter of 2004

`q3`
: start of third quarter of current year

`2004`
: start of year

`10/1` or `oct` or `october`
: October 1st in current year

`21`
: 21st day in current month

`yesterday, today, tomorrow`
: -1, 0, 1 days from today

`last/this/next day/week/month/quarter/year`
: -1, 0, 1 periods from the current period

`last/this/next tuesday`
: the previous occurrence of the named day, or the next occurrence after today

`last/this/next february`
: the previous occurrence of 1st of the named month, or the next occurrence after the current month

`in n days/weeks/months/quarters/years`
: n periods from the current period

`n days/weeks/months/quarters/years ahead`
: n periods from the current period

`n days/weeks/months/quarters/years ago`
: -n periods from the current period

`20181201`
: 8 digit YYYYMMDD with valid year month and day

`201812`
: 6 digit YYYYMM with valid year and month


Dates with no separators are allowed but might give surprising results if mistyped:

- `20181301` (YYYYMMDD with an invalid month) is parsed as an eight-digit year
- `20181232` (YYYYMMDD with an invalid day) gives a parse error
- `201801012` (a valid YYYYMMDD followed by additional digits) gives a parse error

The meaning of relative dates depends on today's date.
If you need to test or reproduce old reports, you can use the `--today` option to override that.
(Except for periodic transaction rules, which are not affected by `--today`.)

## Report intervals

A report interval can be specified so that reports like
[register](#register), [balance](#balance) or [activity](#activity)
become multi-period, showing each subperiod as a separate row or column.

The following standard intervals can be enabled with command-line flags:

- `-D/--daily`
- `-W/--weekly`
- `-M/--monthly`
- `-Q/--quarterly`
- `-Y/--yearly`

More complex intervals can be specified using `-p/--period`, described below.

## Date adjustments

### Start date adjustment

If you let hledger infer a report's start date, it will adjust the date to the previous natural boundary of the report interval,
for convenient periodic reports. (If you don't want that, specify a start date.)

For example, if the journal's first transaction is on january 10th,

- `hledger register` (no report interval) will start the report on january 10th.
- `hledger register --monthly` will start the report on the previous month boundary, january 1st.
- `hledger register --monthly --begin 1/5` will start the report on january 5th [1].

The start date of transactions generated by [periodic transaction rules](#periodic-transactions)
is chosen separately; see [Forecast period, in detail](#forecast-period-in-detail).

### End date adjustment

A report's end date is always adjusted to include a whole number of intervals,
so that the last subperiod has the same length as the others.

For example, if the journal's last transaction is on february 20th,

- `hledger register` will end the report on february 20th.
- `hledger register --monthly` will end the report at the end of february.
- `hledger register --monthly --end 2/14` also will end the report at the end of february (overriding the requested end date).
- `hledger register --monthly --begin 1/5 --end 2/14` will end the report on march 4th.

## Period expressions

The `-p/--period` option specifies a period expression, which is a compact way
of expressing a start date, end date, and/or report interval.

Here's a period expression with a start and end date (specifying the first quarter of 2009):

|                                  |
|----------------------------------|
| `-p "from 2009/1/1 to 2009/4/1"` |

Several keywords like "from" and "to" are supported for readability; these are optional.
"to" can also be written as ".." or "-".
(Except that a lone day number, directly after a "-" with no spaces, is not accepted;
eg `2026-13` is more likely a mistyped date than "2026 to the 13th of this month", so it's an error.
To mean the latter, write `2026..13`.)
The spaces are also optional, as long as you don't run two dates together.
So the following are equivalent to the above:

|                           |
|---------------------------|
| `-p "2009/1/1 2009/4/1"`  |
| `-p2009/1/1to2009/4/1`    |
| `-p2009/1/1..2009/4/1`    |

Dates are [smart dates](#smart-dates), so if the current year is 2009,
these are also equivalent to the above:

|                         |
|-------------------------|
| `-p "1/1 4/1"`          |
| `-p "jan-apr"`          |
| `-p "this year to 4/1"` |

If you specify only one date, the missing start or end date will be the
earliest or latest transaction date in the journal:

|                      |                                   |
|----------------------|-----------------------------------|
| `-p "from 2009/1/1"` | everything after january 1, 2009  |
| `-p "since 2009/1"`  | the same, since is a synonym      |
| `-p "from 2009"`     | the same                          |
| `-p "to 2009"`       | everything before january 1, 2009 |

You can also specify a period by writing a single partial or full date:

|                 |                                                                 |
|-----------------|-----------------------------------------------------------------|
| `-p "2009"`     | the year 2009; equivalent to “2009/1/1 to 2010/1/1”             |
| `-p "2009/1"`   | the month of january 2009; equivalent to “2009/1/1 to 2009/2/1” |
| `-p "2009/1/1"` | the first day of 2009; equivalent to “2009/1/1 to 2009/1/2”     |

or by using the "Q" quarter-year syntax (case insensitive):

|                 |                                                             |
|-----------------|-------------------------------------------------------------|
| `-p "2009Q1"`   | first quarter of 2009, equivalent to “2009/1/1 to 2009/4/1” |
| `-p "q4"`       | fourth quarter of the current year                          |

### Period expressions with a report interval

A period expression can also begin with a [report interval](#report-intervals),
separated from the start/end dates (if any) by a space or the word `in`:

|                                         |
|-----------------------------------------|
| `-p "weekly from 2009/1/1 to 2009/4/1"` |
| `-p "monthly in 2008"`                  |
| `-p "quarterly"`                        |

### More complex report intervals

Some more complex intervals can be specified within period expressions, such as:

- `biweekly` (every two weeks)
- `fortnightly`
- `bimonthly` (every two months)
- `every day|week|month|quarter|year`
- `every N days|weeks|months|quarters|years`

Weekly on a custom day:

- `every Nth day of week` (`th`, `nd`, `rd`, or `st` are all accepted after the number)
- `every WEEKDAYNAME` (full or three-letter english weekday name, case insensitive)

Monthly on a custom day:

- `every Nth day [of month]` (`31st day` will be adjusted to each month's last day)
- `every Nth WEEKDAYNAME [of month]`

Yearly on a custom month and day:

- `every MM/DD [of year]` (month number and day of month number)
- `every MONTHNAME DDth [of year]` (full or three-letter english month name, case insensitive, and day of month number)
- `every DDth MONTHNAME [of year]` (equivalent to the above)

Examples:

|                                    |                                                          |
|------------------------------------|----------------------------------------------------------|
| `-p "bimonthly from 2008"`         |                                                          |
| `-p "every 2 weeks"`               |                                                          |
| `-p "every 5 months from 2009/03"` |                                                          |
| `-p "every 2nd day of week"`       | periods will go from Tue to Tue                          |
| `-p "every Tue"`                   | same                                                     |
| `-p "every 15th day"`              | period boundaries will be on 15th of each month          |
| `-p "every 2nd Monday"`            | period boundaries will be on second Monday of each month |
| `-p "every 11/05"`                 | yearly periods with boundaries on 5th of November        |
| `-p "every 5th November"`          | same                                                     |
| `-p "every Nov 5th"`               | same                                                     |

Show historical balances at end of the 15th day of each month (N is an end date, exclusive as always):

```cli
$ hledger balance -H -p "every 16th day"
```

Group postings from the start of wednesday to end of the following tuesday (N is both (inclusive) start date and (exclusive) end date):

```cli
$ hledger register checking -p "every 3rd day of week"
```

### Multiple weekday intervals

This special form is also supported:

- `every WEEKDAYNAME,WEEKDAYNAME,...` (full or three-letter english weekday names, case insensitive)

Also, `weekday` and `weekendday` are shorthand for `mon,tue,wed,thu,fri` and `sat,sun`.

This is mainly intended for use with `--forecast`, to generate 
[periodic transactions](#periodic-transactions) on arbitrary days of the week.
It may be less useful with `-p`, since it divides each week into subperiods of unequal length, which is unusual.
(Related: [#1632](https://github.com/hledgerorg/hledger/pull/1632))

Examples:

|                              |                                                                                        |
|------------------------------|----------------------------------------------------------------------------------------|
| `-p "every mon,wed,fri"`     | dates will be Mon, Wed, Fri; <br>periods will be Mon-Tue, Wed-Thu, Fri-Sun             |
| `-p "every weekday"`         | dates will be Mon, Tue, Wed, Thu, Fri; <br>periods will be Mon, Tue, Wed, Thu, Fri-Sun |
| `-p "every weekendday"`      | dates will be Sat, Sun; <br>periods will be Sat, Sun-Fri                               |

# Queries

Many hledger commands accept query arguments,
which restrict their scope  and let you report on a precise subset of your data.
Here's a quick overview of hledger's queries:

- By default, a query argument is treated as a case-insensitive substring pattern for matching [account names](#account-names).
  Eg:

  `dining groceries`\
  `car:fuel`\

- Patterns containing spaces or other [special characters](#special-characters) must be enclosed in single or double quotes:

  `'personal care'`\

- Patterns are actually regular expressions,
  so you can add regexp metacharacters for more precision
  (or you may need to backslash-escape certain characters;
  see "[Regular expressions](#regular-expressions)" above):

  `'^expenses\b'`\
  `'food$'`\
  `'fuel|repair'`\
  `'accounts (payable|receivable)'`\

- To match something other than the account name, you can add a query type prefix, such as:

  `date:202312-`\
  `status:`\
  `desc:amazon`\
  `cur:USD`\
  `cur:\\$`\
  `amt:'>0'`\
  `change:'>100'`, `balance:'<0'`  (match report rows or entries by their change or balance, see below) \
  `acct:groceries`  (but `acct:` is the default, so we usually don't bother writing it) \

- To match in any field, or by date, use the `find:` query type, or `::` for short:

  `::amazon`\
  `::2024`\
  `::amazon ::2024`  (both must match) \

- To negate a query, add a `not:` prefix:

  `not:status:'*'`\
  `not:desc:'opening|closing'`\
  `not:cur:USD`\

- Multiple query terms can be combined, as [space-separated queries](#space-separated-queries)
  Eg: `hledger print date:2022 desc:amazon desc:amzn`
  (show transactions dated in 2022 whose description contains "amazon" or "amzn").\

- Or more flexibly as [boolean queries](#boolean-queries).
  Eg: `hledger print expr:'date:2022 and (desc:amazon or desc:amzn) and not date:202210'`\

All hledger commands use the same query language, but different commands may interpret the query in different ways.
Here's the gist of it (see [PART 2: COMMANDS](#part-2-commands) above for the commands):

- Transaction-oriented commands
  (`print`, `aregister`, `close`, `import`, `descriptions`..)
  try to match [transactions](#transactions-1) (including the transaction's postings).

- Posting-oriented commands
  (`register`, `balance`, `balancesheet`, `incomestatement`, `accounts`..)
  try to match [postings](#postings).
  Postings inherit their transaction's attributes for querying purposes,
  so transaction fields like date or description can still be referenced in a posting query.

- A few commands match in more specific ways.
  (Eg `aregister`, which has a special first argument.)

## Query types

Here are the query types available.

In the ones which take a regular expression, an empty one (eg `desc:` or `::`) matches anything.
(Except in `cur:`, which must match the whole symbol, so an empty `cur:` matches amounts with no commodity symbol.)

### acct: query
**`acct:REGEX`**, or just **`REGEX`**\
Match account names containing this case insensitive [regular expression].\
This is the default query type, so we usually don't bother writing the "acct:" prefix.

### amt: query
**`amt:N, amt:'<N', amt:'<=N', amt:'>N', amt:'>=N'`**, optionally with a commodity symbol, eg `amt:'>$100'` or `amt:'>100 EUR'`\
Match postings with an amount equal to, less than, or greater than N.
`amt:` needs quotes to hide the less than/greater than sign from the command line shell.

The comparison has two modes: 
if N is preceded by a + or - sign (or is 0), the two signed numbers are compared. 
Otherwise, the absolute magnitudes are compared, ignoring sign.

If N has a commodity symbol (before or after the number, quoted with `"` if needed),
only amounts in that commodity are compared; a posting with none doesn't match.
Otherwise, amounts in any commodity are compared.
A posting whose amount has several commodities matches if any one of them does.

Keep in mind that `amt:` matches posting amounts, not account balances.
To match accounts, or periods, by their change or balance, use [`change:` or `balance:`](#balance-and-change-queries).

### balance: and change: queries
**`change:N, change:'<N', change:'<=N', change:'>N', change:'>=N'`**,
**`balance:N, balance:'<N', balance:'<=N', balance:'>N', balance:'>=N'`**,
optionally with a commodity symbol, eg `change:'>$100'` or `balance:'<0 EUR'`\
Match report rows (or entries) by their summed amounts:
`change:` by the row's change, the sum of its postings;
`balance:` by the row's balance, the sum of all its postings up to the end of its period.
Unlike `amt:`, which tests each posting before postings are added up, these test the amounts a report shows after adding them up.
Eg:

```cli
$ hledger bal expenses change:'>100'    # expense accounts which changed by more than 100
$ hledger bal assets balance:'<0'       # asset accounts with a negative balance
$ hledger reg gifts -M change:'>100'    # months with more than 100 in gift expenses
$ hledger areg checking balance:'<0'    # the transactions after which checking was overdrawn
$ hledger print not:change:0            # entries with a tolerated imbalance or unbalanced virtual postings
```

The comparison works as with [`amt:`](#amt-query): signed if N has a + or - sign (or is 0), otherwise by absolute magnitude.
Like `amt:`, these test amounts' real signs, not the signs they are displayed with
(after `--invert`, or the sign normalisation in `balancesheet`, `incomestatement` etc.);
so `incomestatement change:'<-1000'` finds the large revenues.
If N has a commodity symbol, only that commodity's part of the amount is compared, and an amount with none of it doesn't match.
An amount with several commodities matches if any one of them does.

`balance:` always means the actual balance, from the start of the journal (or of the postings matched by the other query terms),
whether or not the report is a historical (`-H`) one.
So the amounts a report shows are not always the ones tested; `-H` shows balances.
A date span (`date:2026`, `-p`, `-b`/`-e`) sets the report period and does not limit the balance, as with `-H`.
But query terms which exclude postings also exclude them from the balance; this includes `not:date:` and date terms combined with OR.

What is tested depends on the kind of item being matched:

- In balance reports (`balance`, `balancesheet`, `incomestatement`, etc.),
  each account's own change over the report period, or its own balance at the end of the report period,
  as shown in list mode (without or with `-H`).
  In a multi-period report, the change is the row's Total column, and the balance is the last column's (with `-H`).
  Accounts which don't match are left out, as if excluded by an account query.
  So in tree mode, a parent account is shown if it has matching subaccounts, with a balance including just those;
  and the report's totals and percentages include just the matching accounts.
  To test parent accounts' subaccount-inclusive amounts instead, limit the depth, eg `bal -1 change:'>100'`.
  An account matched by `balance:` is shown even if it had no postings in the report period.

- In budget reports (`balance --budget`), rows are hidden if their actual change or balance (including subaccounts) doesn't match.
  The other rows, and the totals, are unchanged, since budget goals are often set on parent accounts.

- In `register`, `change:` tests each posting's amount, or with a report interval, each period's amount;
  `balance:` tests the running total after it (the actual balance, even without `-H`).

- In `aregister`, `change:` tests each transaction's change to the account; `balance:` tests the account's balance after it.

- In `print` (and `descriptions`, `notes` and `codes`), both test each entry's sum of postings
  (an entry has no balance), converted to cost as in [transaction balancing](#transaction-balancing),
  including any unbalanced virtual postings.
  Since an entry's real postings must balance, this will be zero, or a small [tolerated imbalance](#accumulated-imbalances),
  plus the amount of any unbalanced virtual postings.
  (To find large transactions, use `amt:` instead, eg `print amt:'>1000'`.)

- In `holdings`, each line (one commodity in one account) has two amounts, its units and its market value.
  `balance:` tests the units, or with a commodity symbol, whichever of them is in that commodity
  (so `balance:'>$1000'` tests the value).
  `change:` likewise tests the change in units during the report period, or its value.
  Unlike in other reports, `-V`/`-X` don't change which amount is tested; to test the value, write its commodity symbol.
  With `-B`, the cost is tested instead of the value (eg `holdings -B balance:'>$1000'`).
  The totals cover just the lines shown, but Weight is still relative to all the holdings.

- Other commands ignore these terms.

In registers, hidden rows still count in the running total or balance, which is the account's real one.
(Unlike `amt:`, which excludes the postings themselves, so they don't count.)

`change:` and `balance:` can be combined with other query terms only by AND, and negated with `not:`.
They can't be used inside OR, a negated group, `any:` or `all:`.
As with other query terms which aren't OR'd, multiple terms must all match, so `change:'>100' change:'<500'` selects a range,
and `change:'>100' balance:'<0'` requires both.

### code: query
**`code:REGEX`**\
Match by transaction code (eg check number).

### cur: query
**`cur:FULLREGEX`**\
Match postings or transactions including any amounts whose currency/commodity symbol is fully matched by REGEX.
(Contrary to hledger's usual infix matching. To do infix matching, write `.*REGEX.*`.) 

To match [special characters](#special-characters) which are regex-significant, escape them with `\`.
And at the command line, characters which are shell-significant need one more level of escaping -
eg to match the dollar sign, write `cur:\\$` or `cur:'\$'`.

Amounts written with a [commodity alias](#commodity-aliases) have been converted to the commodity,
so `cur:` matches them by the commodity's symbol, not the alias.
\

### desc: query
**`desc:REGEX`**\
Match transaction descriptions.

### date: query
**`date:PERIODEXPR`**\
Match dates (or with the `--date2` flag, [secondary dates](#secondary-dates)) within the specified period.
PERIODEXPR is a [period expression](#period-expressions).
Examples:\
`date:2016`, `date:thismonth`, `date:2/1-2/15`, `date:2021-07-27..nextquarter`.

PERIODEXPR may include a report interval (since 1.52).
On the command line, this is equivalent to specifying a report interval with a command line option.
In other contexts (hledger-ui, hledger-web), the report interval may be ignored.

### date2: query
**`date2:PERIODEXPR`**\
If you use secondary dates: this matches secondary dates within the specified period.
It is not affected by the `--date2` flag.
A report interval in PERIODEXPR will be ignored.

### depth: query
**`depth:[REGEXP=]N`**\
Match (or display, depending on command) accounts at or above this depth,
optionally only for accounts matching a provided regular expression.
See [Depth](#depth) for detailed rules.

### find: query
**`find:REGEX`**, or **`::REGEX`**\
Match if any text field contains this case insensitive regular expression:
the account name, the amount (as it would be displayed), the comment,
the transaction's description, code and comment,
or the name or value of any tag.
Tags include [hidden tags](#tag-names) and tags inherited from
[account](#account-tags) and [commodity](#commodity-tags) declarations,
so a match may come from a tag not shown in `print` output.
Eg `::dispose` finds lot disposals, which have a hidden `ptype: dispose` tag.
To see why something matched, `print --verbose-tags` shows the hidden tags;
for inherited tags, check the account or commodity directive.
Or, if REGEX is also a valid [period expression](#period-expressions),
match if the date is within that period.
So `::amazon` finds "amazon" anywhere, and `::2024` finds "2024" in any field or a date in 2024.
Unlike `date:`, this does not set the report period.

Multiple `find:` terms must all match, like the words of a search.
Eg `::amazon ::2024` shows things matching both.
(In a [transaction-oriented](#queries) command like `print`, the terms may be matched by different postings.)
To match alternatives, use a regular expression: `::'amazon|amzn'`.

### note: query
**`note:REGEX`**\
Match transaction [notes](#payee-and-note)
(the part of the description right of `|`, or the whole description if there's no `|`).

### payee: query
**`payee:REGEX`**\
Match transaction [payee/payer names](#payee-and-note)
(the part of the description left of `|`, or the whole description if there's no `|`).

### real: query
**`real:, real:0`**\
Match real or virtual postings respectively.

### status: query
**`status:, status:!, status:*`**\
Match unmarked, pending, or cleared transactions respectively.

### type: query
**`type:TYPECODES`**\
Match by account type (see [Declaring accounts > Account types](#account-types)).
`TYPECODES` is one or more of the single-letter account type codes
`ALERXCVGUM`, case insensitive.
Note `type:A`, `type:E`, and `type:R` will also match their respective subtypes
`C` (Cash), `V` (Conversion), `U` (UnrealisedGain) and `M` (Imbalance), and `G` (Gain).
Certain kinds of account alias can disrupt account types, see 
[Rewriting accounts > Aliases and account types](#aliases-and-account-types).

### tag: query
**`tag:NAMEREGEX[=VALREGEX]`**\
Match by tag name, and optionally also by tag value. Note:

- Both regular expressions do infix matching.
  If you need a complete match, use `^` and `$`.\
  Eg: `tag:'^fullname$'`, `tag:'^fullname$=^fullvalue$`
- To match values, ignoring names, do `tag:=VALREGEX`
- With an empty NAMEREGEX, `tag:` matches anything which has a tag,
  and `not:tag:` matches anything which has none.
- With an empty VALREGEX, `tag:NAMEREGEX=` matches that tag with any value.
- Accounts also inherit the tags of their parent accounts.
- Postings also inherit the tags of their account and their transaction .
- Transactions also acquire the tags of their postings.

## Negative queries

### not: query
**`not:QUERY`**\
You can prepend **`not:`** to a query to negate the match.\
Eg: `not:equity`, `not:desc:apple`\
(Also, a trick: `not:not:...` can sometimes solve query problems conveniently.)

## Space-separated queries

When given multiple space-separated query terms, most commands select things which match:

- any of the description terms AND
- any of the account terms AND
- any of the status terms AND
- all the other terms.

The [print](#print) command is a little different, showing transactions which:

- match any of the description terms AND
- have any postings matching any of the positive account terms AND
- have no postings matching any of the negative account terms AND
- match all the other terms.

## Boolean queries

For more complex needs, you can combine query terms with
`NOT`, `AND`, `OR` operators (case insensitive) and parentheses,
writing the whole expression in quotes with one of three prefixes:
`expr:`, `any:` or `all:`.
Eg, to show transactions involving both cash and expense accounts:

```cli
hledger print expr:'cash AND expenses'
```

The prefix and the quotes are required.
Two more things to know:

- `date:` queries may not be used inside an OR expression
  (it could produce a report with disjoint or unclear report periods).
- Space-separated terms can also appear inside a boolean query,
  combining as described in [space-separated queries](#space-separated-queries);
  but it's probably clearer to avoid mixing the two styles.

### expr: query
**`expr:'QUERYEXPR'`**\
The general purpose boolean query.
It can match transactions, postings, accounts, etc. depending on context.
Eg, `expr:'date:lastmonth AND NOT (food OR rent)'` matches things
dated in the last month, without food or rent in the account name.

With transaction-oriented commands like `print`,
posting-oriented terms like `acct:` and `amt:` match a transaction
if they match any of its postings.
So, `hledger print expr:'cash AND amt:>0'` shows transactions which have
at least one cash posting and at least one positive-amount posting
(these are not necessarily the same posting).

### any: query
**`any:'QUERYEXPR'`**\
Matches a transaction, if at least one of its postings is matched by QUERYEXPR.
So, `hledger print any:'cash AND amt:>0'` shows transactions which have
at least one posting that both involves a cash account and has a positive amount.

Unlike `expr:`, `any:` always considers whole transactions.
So, `hledger balance expenses any:cash` shows expenses from transactions involving cash,
and `hledger balance expenses not:any:cash` shows expenses from transactions not involving cash.

A query containing only `any:` (or `all:`) terms selects entire transactions,
so its balance report will be zero-balanced,
showing where the money in those transactions came from and went to.
For the same reason, such a query combined with `register`'s `--related` flag shows nothing:
every posting is matched, so there are no unmatched related postings left to show.

### all: query
**`all:'QUERYEXPR'`**\
Matches a transaction, if it has at least one posting and all of its postings
are matched by QUERYEXPR.
So, `hledger print all:'cash OR checking'` shows transactions
touching only cash and/or checking accounts.

Like `any:`, `all:` always considers whole transactions.
So, `hledger register all:'cash OR checking'` shows the postings of transactions
touching only cash and/or checking accounts - eg, transfers between those two.
By contrast, `hledger register expr:'cash OR checking'` tests each posting on its own,
so it could also show, say, the cash posting of a grocery purchase.

## Queries and command options

Some queries can also be expressed as command-line options:
`depth:2` is equivalent to `--depth 2`, 
`date:2023` is equivalent to `-p 2023`, etc.
When you mix command options and query arguments, 
generally the resulting query is their intersection.

## Queries and account aliases

When account names are rewritten by [account aliases](#alias-directive),
queries see only the new account names. Eg with `alias checking = assets:bank:checking`,
`acct:bank` matches the rewritten postings, but `acct:^checking` does not.

## Queries and valuation

When amounts are converted to other commodities in [cost](#cost-reporting) or [value](#value-reporting) reports,
`cur:` and `amt:` match the old commodity symbol and the old amount quantity, not the new ones.
`change:` and `balance:` match the converted amounts, except in `print` (see [balance: and change: queries](#balance-and-change-queries)).
(With `-B` and no `--lots`, a sale from several [lots](#lots-and-capital-gains) may be left out by `cur:` or `amt:`,
since it is matched as converted to cost; add `--lots` to match it as written.)

# Depth

With the `--depth NUM` option (short form, usually preferred: `-NUM`), 
reports will show accounts only to the specified depth, hiding deeper subaccounts.
Use this when you want a summary with less detail.
This flag has the same effect as a `depth:` query argument.
So all of these are equivalent: `depth:2`, `--depth=2`, `-2`.

You can also provide custom depths for specific accounts,
by providing a `REGEX=NUM` argument instead of just `NUM`.
For example, `--depth assets=2` (or `depth:assets=2`) will collapse accounts matching the regular expression "assets" to depth 2.
So `assets:bank:savings` would be collapsed to `assets:bank`, but `liabilities:bank:credit card` would not be affected.

If REGEX contains spaces or other special characters, enclose it in quotes in the [usual way](#special-characters).
Eg: `--depth 'credit card=2'`

## Combining depth options

If a command line contains multiple general depth options, the last one wins. 
(Useful for overriding a depth specified by scripts.)

Or a command may contain a combination of general and custom depth options.
In this case, the most specifically (deepest) matching option wins.
Some examples:

- `--depth assets=3 --depth expenses=2 --depth 1` would collapse
  accounts containing "assets" to depth 3,
  accounts containing "expenses" to depth 2,
  and all other accounts to depth 1.

- `--depth assets=1 --depth savings=2` would collapse
  `assets:bank:savings` to depth 2
  (not depth 1; because "savings" matches a deeper part of the account name than "assets").

Note currently, to override a custom depth option `--depth REGEX=NUM` with a later option,
the later option must use the same REGEX.

# Pivoting

Normally, hledger groups amounts and displays their totals by account (name).
With `--pivot PIVOTEXPR`, some other field's (or multiple fields') value is used as a synthetic account name, causing different grouping and display.
PIVOTEXPR can be 

- any of these standard transaction or posting fields (their value is substituted): `status`, `code`, `desc`/`description`, `payee`, `note`, `acct`/`account`, `comm`/`cur`, `amt`, `cost`
- or a tag name
- or any combination of these, colon-separated.

Some special cases:

- Colons appearing in PIVOTEXPR or in a pivoted tag value will generate account hierarchy.
- When pivoting a posting that has multiple values for a tag, the tag's first value will be used as the pivoted value.
- When a posting has no value for the field or tag (eg the tag is absent or empty,
  or "comm"/"cur" is pivoted on a posting with multiple commodities),
  its pivoted value will be `-`.
  So pivoted account names are never empty, and `print --pivot` output remains a valid journal.
  (If the `-` values are distracting, consider excluding those postings from the report.)

Examples:

```journal
2016/02/16 Yearly Dues Payment
    assets:bank account                 2 EUR
    income:dues                        -2 EUR  ; member: John Doe, kind: Lifetime
```
Normal balance report showing account names:
```cli
$ hledger balance
               2 EUR  assets:bank account
              -2 EUR  income:dues
--------------------
                   0
```
Pivoted balance report, using member: tag values instead:
```cli
$ hledger balance --pivot member
               2 EUR  -
              -2 EUR  John Doe
--------------------
                   0
```
One way to show only amounts with a member: value (using a [query](#queries)):
```cli
$ hledger balance --pivot member tag:member=.
              -2 EUR  John Doe
--------------------
              -2 EUR
```
Another way (the acct: query matches against the pivoted "account name"):
```cli
$ hledger balance --pivot member not:acct:^-$
              -2 EUR  John Doe
--------------------
              -2 EUR
```
Hierarchical reports can be generated with multiple pivot values:
```cli
$ hledger balance Income:Dues --pivot kind:member
              -2 EUR  Lifetime:John Doe
--------------------
              -2 EUR
```

# Report titles

Some reports (`aregister`, `balance` (multi-period), `balancesheet`, `balancesheetequity`, `cashflow`, `holdings`, `incomestatement`) are displayed with
a title by default, and others are not.  For most reports you can set a title with `--title='Some Text'`,
or suppress the title with `--title=`.
Titles are shown in text and HTML output (and in some commands' CSV/TSV output).
In HTML output the title is an `<h3 class="report-title">` element, which you can style with a `hledger.css` file.

Compound reports, like those just mentioned, also have subreport headings, like Assets and Liabilities in the balance sheet.
You can customise these with `--subreport-titles=HEADING1|HEADING2..`,
or suppress them with `--subreport-titles=`.

In both `--title` and `--subreport-titles`, you can use `\n` to generate a newline.

In [multi-period reports](#report-intervals)
each period has a heading describing its date range or end date.
When date ranges correspond to natural period boundaries,
they are described compactly by default.
Eg: `2026`, `Q1`, `Jan`, `W02`. (Month names follow the [`--lang` option](#languages).)
You can disable these compact descriptions by using `--period-titles=dates`;
then periods will always be described as `STARTDATE..ENDDATE`.

# Languages

hledger's output is in English by default.
Report titles, section headings, column headings, month names and similar structural text
can be shown in another language with the `--lang` option (which can also be set in a [config file](#config-files)),
when a translation catalog for that language is available.
(This is hledger's localization support; it covers the language of hledger's own text,
not number or date formats, which come from the journal, as described below.)

- `--lang=LANG` selects a language by its tag, like `de` or `pt-BR`. An unavailable language is an error.
- `--lang=auto` selects the language from the environment
  (the LANGUAGE, LC_ALL, LC_MESSAGES and LANG variables, see [Environment](#environment)), falling back to English.
- `--lang=en`, or no `--lang` option, selects English.

To always get German output, for example, put it in your config file's general options:

```
# ~/.config/hledger/hledger.conf
--lang de
```

Currently Brazilian Portuguese (`pt-BR`), French (`fr`), German (`de`), Hawaiian (`haw`), Irish (`ga`), Italian (`it`), Japanese (`ja`), Russian (`ru`), Simplified Chinese (`zh`, also selected by `zh_CN` or `zh-Hans`), Spanish (`es`) and Ukrainian (`uk`) catalogs are built in.
Catalogs are [gettext PO files](https://www.gnu.org/software/gettext/manual/html_node/PO-Files.html),
which the usual translation tools can edit.
hledger also looks for catalogs in the `locale` subdirectory of its config directory
(`~/.config/hledger/locale/LANG.po` on unix, `%APPDATA%\hledger\locale\LANG.po` on windows),
and merges a catalog found there over the built-in catalog for the same language, if any.
So a translator can work on a new language with a released hledger,
and a user can adjust terminology to taste.
`hledger --write-lang=LANG` puts a catalog there to start from:
a copy of the built-in catalog for that language, or for a new language, an untranslated one.
(It won't overwrite a catalog that is already there.)
Contributed catalogs are welcome, and no programming is needed:
see [Translating hledger](https://hledger.org/TRANSLATING.html) in the developer docs.

Only hledger's own structural text is translated.
Your data (account names, descriptions, amounts) is never changed;
dates keep their ISO format, and numbers keep the display styles declared for each commodity.
Error messages, journal-format output, and the column headings of CSV, TSV and JSON output stay in English,
since they are commonly read by other programs.
Report titles, however, are translated wherever they appear, as they would be with `--title`;
and an explicit `--title` or `--subreport-titles` is always used as given, untranslated.

# Amount arithmetic

<a name="arithmetic-precision"></a>

hledger uses decimal ([Decimal](https://hackage.haskell.org/package/Decimal/docs/Data-Decimal.html)) numbers for accounting arithmetic: amounts, balances, costs, prices, valuation and gains.
Floating point ([Double](https://hackage.haskell.org/package/base/docs/Prelude.html#t:Double)) numbers are used
for inherently approximate statistics like `stats` txns/s, `prices --summary` coverage, `roi` and `holdings` rates of return,
and debug timings, where they are a better fit.

Unlike the usual floating point numbers, which are binary and fixed-size, and so frequently rounded,
decimal numbers are base ten, so amounts like 0.1 are stored exactly,
and they can have up to 255 decimal places (and any number of digits in the integer part).
Addition, subtraction and multiplication are exact (as long as the result needs no more than 255 decimal places).
Division can produce a non-terminating decimal (like 1/3 = 0.333...); hledger rounds these to 255 decimal places.
The error is less than 10^-250, too small to affect transaction balancing or reports at normal display precisions.
When hledger shows such a rounded amount in full, eg in `print` output, it shows 8 decimal places.

## Where hledger divides

Non-terminating decimals can arise only where hledger divides.
(Journal amounts are written as finite decimals, and [amount expressions](#amount-expressions) round their results, except in costs.)
Here's when that happens:

| When | What is divided | Visible effect |
|------------------------------|--------------|------------------------------------|
| Dividing in an [amount expression](#amount-expressions) (`$100.00 / 3`) | amount / number | None: the result is rounded to the entry's decimal places for that commodity when the journal is read, so it is exactly what `print` shows. A split that doesn't divide evenly makes the transaction unbalanced, unless one amount is left blank. |
| Dividing in a [cost](#costs) expression (`@ 1 / 1.14 EUR`) | amount / number, or number / amount | None in calculations: the cost is kept exact. `print` shows a repeating decimal with 8 decimal places (more if written), so text copied from it is slightly rounded. |
| Converting a lot's total [cost](#costs) (`@@`) or total [cost basis](#cost-basis) (`{{ }}`) to a unit cost | total cost / quantity | None in calculations: gains use the unrounded unit cost. Lot names and `print` show it with up to 8 decimal places (more if the cost commodity's display style has more), so text copied from them is slightly rounded; see [Cost basis precision](#cost-basis-precision). |
| Inferring market prices from costs, with [`--infer-market-prices`](#--infer-market-prices-market-prices-from-transactions) | total cost / quantity | None |
| Using a [reverse market price](#finding-market-price) | 1 / price | None |
| Averaging lot costs, with the AVERAGE [cost basis methods](#cost-basis-methods) or in [holdings](#holdings) | total cost / total quantity | None |
| Inferring costs from [equity conversion postings](#equity-conversion-postings) | one amount / the other | None |
| Inferring a unit cost for several postings in one commodity, in an [implicit conversion](#costs) | total / quantity | None in calculations. `print -x` shows it with 8 decimal places (more if the commodities' decimal places add up to more), so text copied from it is slightly rounded. |
| Converting amounts written with a [commodity alias](#commodity-aliases) that has a quantity | amount / alias quantity | None in calculations: unit costs are replaced by exact total costs, and balance assertions convert the alias amounts' total (so three `10 min` amounts satisfy a `= 0.5 h` assertion). `print -x` shows converted amounts with all their decimal places (8 for a repeating decimal). |
| Calculating averages (eg `-A`) and percentages (eg `-%`) in reports | total / count, part / total | None: these are displayed rounded |
| Converting times to hours in [timeclock](#timeclock) entries, and [timedot](#timedot) durations written in minutes or seconds (`10m`) | time / hour length | Negligible: each is rounded at the 255th decimal place, so eg three `10m` timedot entries total 0.50 hours, as displayed. But that total isn't exactly 0.5, so a balance assertion of `0.5` hours on it would fail. Reports show durations with 2 decimal places; `print` shows a repeating decimal with 8 (`0.16666667`). |
| Calculating rates of return: [roi](#roi)'s IRR and TWR, and [holdings](#holdings)' XIRR column | various | Rates are approximate (calculated with floating point numbers; IRR and XIRR by iteration) |

# Transaction balancing

A transaction's postings must add up to zero.
When they are all in one commodity, this is simple: the sum must be exactly zero.
But when a transaction converts between commodities using a [cost](#costs),
the cost is often rounded (by you, or by your bank or broker),
and requiring an exact zero would reject many correct-looking entries.
So, like Ledger and Beancount, hledger allows a small tolerance.

## How balancing is checked

For each commodity in a journal entry, hledger:

1. adds up the posting amounts in that commodity, after converting any amounts that have a cost to the cost's commodity
   (exactly; see [Amount arithmetic](#amount-arithmetic))
2. finds the entry's *balancing precision* for that commodity:
   the most decimal places used by that commodity's amounts in the entry, not counting cost amounts
3. considers the entry balanced if the sum rounds to zero at that precision.
   In other words, the imbalance can be at most half a unit in the last decimal place:
   0.005 for amounts with 2 decimal places, 0.5 for amounts with no decimal places.

Eg:
```journal
2024-01-30 currency exchange
    assets:usd   -19110.17 USD @ 0.869050 CHF
    assets:chf    16607.69 CHF
```
The first posting converts to -16607.6932385 CHF, so the sum in CHF is -0.0032385 CHF.
The balancing precision for CHF is 2 (from 16607.69 CHF; the cost amount 0.869050 CHF doesn't count).
-0.0032385 rounded to 2 decimal places is zero, so this entry is accepted.

To make hledger check an entry more strictly, write its amounts with more decimal places.
Eg if the second amount above is written as 16607.690 CHF, the balancing precision becomes 3 and the entry is rejected.

## Where imbalances come from

- Rounded unit costs (`@`).
  The exact rate may have infinitely many decimal places
  (above, the exact rate is 16607.69 / 19110.17 = 0.86904983053...),
  or just more than your bank or broker shows you.
  This is the most common cause.

- Total costs (`@@`) that don't quite match the other amounts.
  Eg this entry is accepted, because the balancing precision for $ is 0 (because $100 was written with no decimals):
  ```journal
  2026-01-01
      assets:stock   -3 AAPL @@ $100.40
      assets:cash          $100
  ```

## Accumulated imbalances

Accepted imbalances are not corrected; they stay in the data, and add up.
So reports which convert amounts at cost, like `balance -B` or `balancesheetequity -B`
(or `balancesheetequity -V`, whose unrealised gain is calculated from costs),
may show a small non-zero total where you would expect zero.
Eg after three of the currency exchange entries above, `hledger bal -B` shows a total of -0.01 CHF.
Typically this is a few cents, but each entry can contribute up to half a unit in its last decimal place.

(Without cost conversion, these imbalances aren't directly visible.
And with [`--infer-equity`](#inferring-equity-conversion-postings), each commodity balances exactly,
and the imbalances become part of the conversion rates.)

To see an accumulated imbalance more precisely, increase the display precision with [`-c`](#commodity-style-override). Eg:
```cli
$ hledger bal -B -c 'CHF 1.000000000'
```
And to see which entries contribute to it, use a register report: `hledger reg -B -c 'CHF 1.000000000'`.
Or, show the imbalances explicitly, as described next.

## Showing imbalances

With the `--infer-imbalance` flag, hledger shows entry imbalances explicitly,
by generating postings to an imbalance account (`equity:imbalance` by default) which make the entry balance exactly
(as if you had added an amountless posting to that account). Eg:
```cli
$ hledger print --infer-imbalance
2024-01-30 currency exchange
    assets:usd                                -19110.17 USD @ 0.869050 CHF
    assets:chf                                 16607.69 CHF
    equity:imbalance                               0.0032385 CHF

```
This doesn't change which entries are accepted. But totals at cost are now exactly zero,
and the accumulated imbalance appears as the balance of `equity:imbalance`.
Eg after three of the currency exchange entries:
```cli
$ hledger bal -B --infer-imbalance
        49823.07 CHF  assets:chf
       -49823.08 CHF  assets:usd
            0.01 CHF  equity:imbalance
--------------------
                   0
```
The imbalance postings' amounts are usually smaller than the display precision,
so to see them individually, increase the display precision. Eg:
```cli
$ hledger areg equity:imbalance --infer-imbalance -c 'CHF 1.0000000'
Transactions in equity:imbalance and subaccounts:
2024-01-30 currency exchange   as:usd, as:chf       CHF 0.0032385  CHF 0.0032385
2024-01-30 currency exchange   as:usd, as:chf       CHF 0.0032385  CHF 0.0064770
2024-01-30 currency exchange   as:usd, as:chf       CHF 0.0032385  CHF 0.0097155
```
Some notes:

- The imbalance postings have a hidden `_imbalance-posting` tag (shown by `--verbose-tags`), so they can also be matched with `tag:imbalance-posting`.
- To use a different account, declare it with the `M`/`Imbalance` [account type](#account-types)
  (the first one declared is used, if there are several).
  Imbalance accounts, including `equity:imbalance`, can be matched with `type:M`.
- With [`--infer-equity`](#inferring-equity-conversion-postings) as well, the generated equity conversion postings use the exact cost amounts,
  so every commodity balances exactly.
- No imbalance posting is generated if its amount would display as zero (at 8 decimal places, for a repeating decimal).
  This ignores the tiny leftovers of hledger's own division (see [Amount arithmetic](#amount-arithmetic)).
- The imbalance account need not be declared, even in [strict mode].
- To list the entries with an imbalance, without generating postings, you can use `hledger print not:change:0` (see [change: query](#balance-and-change-queries)).
  (This also lists entries with unbalanced virtual postings; `not:change:0 change:'<1'` would list only the small imbalances.)
- If you use this flag with [`import`](#import), the imbalance postings will be added to your journal too.

## Avoiding imbalances

You can avoid imbalances by writing exact entries. Any of these will do:

- Use a total cost (`@@`) instead of a unit cost (`@`) when the unit cost would be rounded.
  Total costs are converted exactly.
  Eg `-19110.17 USD @@ 16607.69 CHF`.
- Write the unit cost with enough decimal places to be exact, when possible.
- Add a posting to absorb the imbalance, eg to an `expenses:rounding` account.
  If you leave its amount blank, hledger will [calculate it](#postings) exactly.

## Transaction balancing before 1.50

hledger versions before 1.50 used the commodity's display precision as the balancing precision,
instead of the precision in the entry.
This masked larger imbalances, and made balancing depend on display settings (see issue #2402).
So some journal entries (or CSV rules) that worked with hledger <1.50 are now rejected with an "unbalanced transaction" error.
If you hit this, please fix the problem entries, in one of these ways:

1. make cost amounts more precise (add more or better decimal digits)
2. or make non-cost amounts less precise (remove unnecessary decimal digits that are raising the precision)
3. or add a posting to absorb the imbalance, as described above.

Or, you can restore the old behaviour by adding `--txn-tolerance=display` (formerly `--txn-balancing=old`)
to the command or to your `~/.hledger.conf` file. This lets you keep using old journals unchanged,
but it is deprecated.

# Amount formatting

<a name="amount-display-style"></a>

## Commodity display style

For the amounts in each commodity, hledger chooses a consistent display style 
(symbol placement, decimal mark and digit group marks, number of decimal digits)
to use in most reports. This is inferred as follows:

First, if there's a [`D` directive](#d-directive) declaring a default commodity,
that commodity symbol and amount format is applied to all no-symbol amounts in the journal.

Then each commodity's display style is determined from its
[`commodity` directive](#commodity-directive). We recommend always
declaring commodities with `commodity` directives, since they help
ensure consistent display styles and precisions, and bring other
benefits such as error checking for commodity symbols.
Here's an example:

```journal
# Set display styles (and decimal marks, for parsing, if there is no decimal-mark directive)
# for the $, EUR, INR and no-symbol commodities:
commodity $1,000.00
commodity EUR 1.000,00
commodity INR 9,99,99,999.00
commodity 1 000 000.9455
```

But for convenience, if a `commodity` directive is not present,
hledger infers a commodity's display styles from its amounts as they are written in the journal
(excluding cost amounts and amounts in periodic transaction rules or auto posting rules).
It uses

- the symbol placement and decimal mark of the first amount seen
- the digit group marks of the first amount with digit group marks
- and the maximum number of decimal digits seen across all amounts.

And as fallback if no applicable amounts are found, it would use a
default style, like `$1000.00` (symbol on the left with no space,
period as decimal mark, and two decimal digits).

Finally, commodity styles can be overridden by
the `-c/--commodity-style` command line option, described next.

<a name="commodity-styles"></a>

## Commodity style override

The `-c/--commodity-style` option overrides a commodity's declared or inferred display style, for the current command.
Its argument is a sample amount, as in the [commodity directive](#commodity-directive).
Eg, to show dollar amounts with period digit group marks, comma decimal mark, and one decimal digit:

```cli
$ hledger print -c '$1.000,0'
```

Some things to note:

- The option can be repeated, to set the display style of several commodities.
- Omitting the commodity symbol sets the style of just the no-symbol commodity, not of all commodities.
- For [cost amounts](#costs), and amounts displayed by the [`print`](#print) command,
  it affects only the symbol placement and digit group/decimal marks;
  those amounts are always displayed with all of their decimal digits.
- In some cases hledger will adjust number formatting to improve parseability,
  eg by adding [trailing decimal marks](#trailing-decimal-marks) when needed.

<a name="rounding"></a>

## Display rounding

Amounts are stored internally as decimal numbers with up to 255 decimal places (see [Amount arithmetic](#amount-arithmetic)).
They are displayed 
with their original journal precisions by print and print-like reports,
and rounded to their display precision (the number of decimal digits specified by the commodity display style)
by other reports.
When rounding, hledger uses [banker's rounding](https://en.wikipedia.org/wiki/Bankers_rounding)
(it rounds to the nearest even digit). So eg 0.5 displayed with zero decimal digits appears as "0".

## Trailing decimal marks

If you're wondering why your [`print`](#print) report sometimes shows
trailing decimal marks, with no decimal digits; it does this when
showing amounts that have digit group marks but no decimal digits,
to disambiguate them and allow them to be re-parsed reliably
(see [Decimal marks](#decimal-marks)).
Eg:

```journal
commodity $1,000.00

2023-01-02
    (a)      $1000
```

```cli
$ hledger print
2023-01-02
    (a)        $1,000.

```

You can avoid this by disabling digit group marks, eg temporarily with [-c/--commodity](#commodity-styles):

```cli
$ hledger print -c '$1000.00'
2023-01-02
    (a)          $1000

```

or by forcing print to show some decimal digits, with [--round](#print-amount-style):

```cli
$ hledger print -c '$1,000.00' --round=soft
2023-01-02
    (a)      $1,000.00

```

## Amount parseability

More generally, hledger output falls into three rough categories, which
format amounts a little bit differently to suit different consumers:

**1. "hledger-readable output" - should be readable by hledger (and by humans)**

  - This is produced by reports that show full journal entries: `print`, `import`, `close`, `rewrite` etc.
  - It shows amounts with their original journal precisions, which may not be consistent from one amount to the next.
  - It adds a trailing decimal mark when needed to avoid showing ambiguous amounts.
  - It can be parsed reliably (by hledger and ledger2beancount at least, but perhaps not by Ledger..)

**2. "human-readable output" - usually for humans**

  - This is produced by all other reports.
  - It shows amounts with standard display precisions, which will be consistent within each commodity.
  - It shows ambiguous amounts unmodified.
  - It can be parsed reliably in the context of a known report
    (when you know decimals are consistently not being shown, you can assume a single mark is a digit group mark).

**3. "machine-readable output" - usually for other software**

  - This is produced by all reports when an output format like `csv`, `tsv`, `json`, or `sql` is selected.
  - It shows amounts as 1 or 2 do, but without digit group marks.
  - It can be parsed reliably (if needed, the decimal mark can be changed with -c/--commodity-style).

# Cost reporting

In some transactions - for example a currency conversion, or a purchase
or sale of stock - one commodity is exchanged for another. In these
transactions there is a conversion rate, also called the cost (when
buying) or selling price (when selling). (In hledger docs we just say
"cost" generically for convenience.)
With the `-B/--cost` flag, hledger can show amounts "at cost", converted to the cost's commodity.

## Recording costs

We'll explore several ways of recording transactions involving costs.
These are also compared at [Currency conversion > Four ways to record a conversion, compared](/currency-conversion.md#four-ways-to-record-a-conversion-compared).

Costs can be recorded explicitly in the journal, using the `@ UNITCOST` or `@@ TOTALCOST` notation described in [Journal > Costs](#costs):

**Variant 1**

```journal
2022-01-01
  assets:dollars    $-135
  assets:euros       €100 @ $1.35   ; $1.35 per euro (unit cost)
```

**Variant 2**

```journal
2022-01-01
  assets:dollars    $-135
  assets:euros       €100 @@ $135   ; $135 total cost
```

Typically, writing the unit cost (variant 1) is preferable;
it can be more effort, requiring more attention to decimal digits;
but it reveals the per-unit cost basis, and makes stock sales easier.

Costs can also be left implicit, and hledger will infer the cost
that is consistent with a balanced transaction:

**Variant 3**

```journal
2022-01-01
  assets:dollars    $-135
  assets:euros       €100
```

Here, hledger will attach a `@@ €100` cost to the first amount (you can see it with `hledger print -x`).
This form looks convenient, but there are downsides:

- It sacrifices some error checking. For example, if you accidentally wrote €10
  instead of €100, hledger would not be able to detect the mistake.

- It is sensitive to the order of postings - if they were reversed, 
  a different entry would be inferred and reports would be different.

- The per-unit cost basis is not easy to read.

So generally this kind of entry is not recommended.
You can make sure you have none of these by using `-s` ([strict mode](#strict-mode)),
or by running `hledger check balanced`.

## Reporting at cost

Now when you add the `-B`/`--cost` flag to reports ("B" is from Ledger's -B/--basis/--cost flag),
any amounts which have been annotated with costs will be converted to their cost's commodity (in the report output).
Ie they will be displayed "at cost" or "at sale price".

For [lot](#lots-and-capital-gains) postings, which carry a cost basis, `-B` converts to the cost basis instead:
a disposal shows what the disposed units cost, not what they sold for,
consistent with how such entries balance, so eg a lot account's cost balance is the
cost of the units still held (and zero once they are all sold), and `bse -B` balances.
To see transacted amounts (proceeds) instead, use `--value=transacted`.

Some things to note:

- Costs are attached to specific posting amounts in specific transactions, and once recorded they do not change.
  This contrasts with [market prices](#p-directive), which are ambient and fluctuating.

- Conversion to cost is performed before conversion to market value (described below).

- A total at cost can be slightly off zero where you might expect zero (eg a few cents in `bse -B`),
  because hledger accepts entries whose costs were rounded; see [Accumulated imbalances](#accumulated-imbalances).

## Equity conversion postings

There is a problem with the entries above - they are not conventional Double Entry Bookkeeping (DEB) notation,
and because of the "magical" transformation of one commodity into another,
they cause an imbalance in the Accounting Equation.
This shows up as a non-zero grand total in balance reports like `hledger bse`.

Most hledger users use cost notation and don't use equity postings;
for them this imbalance doesn't matter in practice and can safely be ignored.
But if you'd like to learn more, keep reading.

Conventional DEB uses an extra pair of equity postings to balance the transaction.
Of course you can do this in hledger as well:

**Variant 4**

```journal
2022-01-01
    assets:dollars      $-135
    assets:euros         €100
    equity:conversion    $135
    equity:conversion   €-100
```

Now the transaction is perfectly balanced according to standard DEB,
and `hledger bse`'s total will not be disrupted.
It also translates easily to any other double entry accounting system.

And, hledger can still infer the cost for cost reporting,
but it's not done by default - you must add the `--infer-costs` flag like so:

```cli
$ hledger print --infer-costs
2022-01-01 one hundred euros purchased at $1.35 each
    assets:dollars       $-135 @@ €100
    assets:euros                  €100
    equity:conversion             $135
    equity:conversion            €-100

```
```cli
$ hledger bal --infer-costs -B
               €-100  assets:dollars                                                                                                                                              
                €100  assets:euros                                                                                                                                                
--------------------                                                                                                                                                              
                   0                                                                                                                                                              
```

Here are some downsides of this kind of entry:

- The per-unit cost basis is not easy to read.

- Instead of `-B` you must remember to type `-B --infer-costs`.

- `--infer-costs` works only where hledger can identify the two equity:conversion postings
  and match them up with the two non-equity postings.
  So writing the journal entry in a particular format becomes more important. More on this below.

## Inferring equity conversion postings

Can we go in the other direction ? Yes, if you have transactions written with the @/@@ cost notation,
hledger can infer the missing equity postings, if you add the `--infer-equity` flag.
Eg:

```journal
2022-01-01
  assets:dollars  -$135
  assets:euros     €100 @ $1.35
```

```cli
$ hledger print --infer-equity
2022-01-01
    assets:dollars                    $-135
    assets:euros               €100 @ $1.35
    equity:conversion:$-€             €-100
    equity:conversion:$-€           $135.00
```

Each pair of commodities gets one equity account, named "equity:conversion:A-B",
where A is the alphabetically first commodity symbol; it holds both commodities.
(Before hledger 2.0.1, each commodity had its own subaccount, "equity:conversion:A-B:A" and "equity:conversion:A-B:B".)
You can customise the "equity:conversion" part by declaring an account with the `V`/`Conversion` [account type](#account-types)
(the first-declared one, if there are several;
or if none is declared, the alphabetically first account whose type is inferred as V, such as `equity:trading`, is used).

For a [lot](#lots-and-capital-gains) disposal, the conversion postings record the units sold at their cost basis,
not at the sale price, so that the entry (and your balance sheet) still sums to zero;
the difference between the two is the [gain posting](#gains). Eg:

```journal
commodity AAPL  ; lots:

2026-01-02 buy
    assets:stock    10 AAPL @@ $1000
    assets:cash

2026-01-03 sell
    assets:stock    -4 AAPL @@ $600
    assets:cash      $600
```

```cli
$ hledger print --infer-equity desc:sell
2026-01-03 sell
    assets:stock                     -4 AAPL {2026-01-02, $100} @@ $600
    equity:conversion:$-AAPL          4 AAPL
    equity:conversion:$-AAPL         $-400
    assets:cash                      $600
    revenues:gain                   $-200
```

If you write such an entry yourself, write the conversion postings at cost basis like this,
and keep the transacted cost (`@`/`@@`) on the disposal posting, since the gain is calculated from it.
The cost basis on the disposal posting can be written in full, left for hledger to fill in (`{}`), or omitted.
Include the gain posting; its amount can be omitted.
Conversion postings which don't match the cost basis (eg recording the sale price instead) are reported as an error.
Or, with [`--infer-costs`](#requirements-for-detecting-equity-conversion-postings), you can write the gain amount(s)
and omit the transacted cost; it will be inferred as the cost basis plus the gain.
(This requires that the entry has just one lot disposal, and that its gain postings are in the cost's commodity.
Without gain postings, the disposal is assumed to be at cost.)
With conversion postings, the gain posting must use a [Gain account](#gain-accounts) (type `G`, declared or inferred from its name);
a posting to any other account is taken for an ordinary revenue or expense, such as a fee.

The generated equity conversion accounts need not be [declared](#account-error-checking), even in strict mode.
(And unlike normal postings, generated equity postings do not inherit tags from account declarations.)

## Combining costs and equity conversion postings

Finally, you can use both the @/@@ cost notation and equity postings at the same time.
This in theory gives the best of all worlds - preserving the accounting equation, 
revealing the per-unit cost basis, and providing more flexibility in how you write the entry:

**Variant 5**

```journal
2022-01-01 one hundred euros purchased at $1.35 each
    assets:dollars      $-135
    equity:conversion    $135
    equity:conversion   €-100
    assets:euros         €100 @ $1.35
```

All the other variants above can (usually) be rewritten to this final form with:
```cli
$ hledger print -x --infer-costs --infer-equity
```
Or you can enable both flags always, eg in your [config file](#config-files),
and your reports will have the advantages of both.

Downsides:

- The precise format of the journal entry becomes more important.
  If hledger can't detect and match up the cost and equity postings, it will give a transaction balancing error.

- The [add](#add) command does not yet accept this kind of entry ([#2056](https://github.com/hledgerorg/hledger/issues/2056)).

- This is the most verbose form.

## Requirements for detecting equity conversion postings

`--infer-costs` has certain requirements (unlike `--infer-equity`, which always works).
It will infer costs only in transactions with:

- Two non-equity postings, in different commodities.
  If one of them acquires or disposes of a [lot](#lots-and-capital-gains), the cost will be added to that one;
  otherwise it will be added to the first (top) one.
  (A lot disposal's conversion postings record its cost basis, so its cost is inferred as that plus any gain postings,
  as described [above](#inferring-equity-conversion-postings).)

- Two postings to equity conversion accounts, next to one another, which balance the two non-equity postings.
  This balancing is checked to the same precision (number of decimal places) used in the conversion posting's amount.
  Equity conversion accounts are:

  - any accounts declared with account type `V`/`Conversion`, or their subaccounts
  - otherwise, accounts named `equity:conversion`, `equity:trade`, or `equity:trading`, or their subaccounts.

And multiple such four-posting groups can coexist within a single transaction, even identical ones.
When several postings could match a pair of conversion postings, they are matched in order:
the first pair of conversion postings with the first matching posting, the second pair with the next one, and so on.
When `--infer-costs` fails, it does not infer a cost in that transaction, and does not raise an error (ie, it infers costs where it can).

Reading variant 5 journal entries, combining cost notation and equity postings, has all the same requirements.
When reading such an entry fails, hledger raises an "unbalanced transaction" error.
For a [lot](#lots-and-capital-gains) disposal, the conversion postings balance the disposal's cost basis
instead of its transacted cost, as described [above](#inferring-equity-conversion-postings).


<a name="valuation"></a>

# Value reporting

hledger can also show amounts "at market value", 
converted to some other commodity using the market price or conversion rate on a certain date. 

This is controlled by the `--value=TYPE[,COMMODITY]` option.
We also provide simpler `-V` and `-X COMMODITY` aliases for this, which are often sufficient.
The market prices are declared with a special `P` directive, and/or they can be inferred from the costs recorded in transactions, by using the `--infer-market-prices` flag.

## -X: Value in specified commodity

The `-X COMM` (or `--exchange=COMM`) option converts amounts to their market value in the specified commodity,
using the [market prices](#p-directive) in effect on the *valuation date(s)*, if any.
(More on these in a minute.)

Use this when you want to (eg) show everything in your base currency as far as possible.
(Commodities for which no conversion rate can be found, will not be converted.)

If no conversion price to COMM can be found, a warning is printed,
suggesting an equivalent journal commodity if one exists.
Remember to quote [special shell characters](#special-characters), if needed.
Some examples:

- `-X €`
- `-X \$`
- `-X$`    (with no space, quoting $ is not needed)
- `-X CNY`
- `-X 'red apples'`

## -V: Value in default commodity(s)

The `-V/--market` flag is a variant of `-X` where you don't have to specify COMM.
Instead it tries to guess a *default valuation commodity* for each original commodity,
based on the [market prices](#p-directive) in effect on the valuation date(s).

`-V` can often be a convenient shortcut for `-X MYCURRENCY`, but not always;
depending on your data it could guess multiple valuation commodities.
Usually you want to convert to a single commodity, so it's better to use `-X`,
unless you're sure `-V` is doing what you want.

## Valuation date

Market prices can change from day to day. 
hledger will use the prices on a particular valuation date (or on more than one date).
By default hledger uses "end" dates for valuation. More specifically:

- For single period reports (including normal print and register reports):
  - If an explicit [report end date](#report-start--end-date) is specified, that is used.
  - Otherwise the latest transaction date or non-future P directive date is used.

- For [multiperiod reports](#report-intervals), each period is valued on its last day.

This can be customised with the --value option described below,
which can select either "then", "end", "now", or "custom" dates.

## Finding market price

To convert a commodity A to its market value in another commodity B,
hledger looks for a suitable market price (exchange rate) as follows,
in this order of preference:

1. A *declared market price* or *inferred market price*:
   A's latest market price in B on or before the valuation date
   as declared by a [P directive](#p-directive), 
   or (with the `--infer-market-prices` flag)
   inferred from [costs](#costs).
   <!-- (Latest by date, then parse order.) -->
   <!-- (A declared price overrides an inferred price on the same date.) -->
  
2. A *reverse market price*:
   the inverse of a declared or inferred market price from B to A.

3. A *forward chain of market prices*:
   a synthetic price formed by combining the shortest chain of
   "forward" (only 1 above) market prices, leading from A to B.

4. *Any chain of market prices*:
   a chain of any market prices, including both forward and
   reverse prices (1 and 2 above), leading from A to B.

5. *Commodity alias rates*:
   if none of the above is found, the same search is repeated,
   also using [commodity aliases](#commodity-aliases) as fixed exchange rates
   (between a commodity and its alias, when there are no market prices between them).
   This lets you value amounts in an alias declared by another file, or show amounts in an alias with `-X`,
   but aliases never change a conversion that market prices can provide.
   To see these rates and where their aliases were declared, use [`prices --show-aliases --locations`](#prices);
   `--debug=2` output shows when they are tried.

There is a limit to the length of these price chains; if hledger
reaches that length without finding a complete chain or exhausting 
all possibilities, it will give up (with a "gave up" message 
visible in `--debug=2` output). That limit is currently 1000.

Amounts for which no suitable market price can be found, are not converted.

Commodity alias rates are used only for converting, never as a default valuation commodity for `-V`.

## --infer-market-prices: market prices from transactions

Normally, market value in hledger is fully controlled by, and requires,
[P directives](#p-directive) in your journal.
Since adding and updating those can be a chore,
and since transactions usually take place at close to market value,
why not use the recorded [costs](#costs)
as additional market prices (as Ledger does) ?
Adding the `--infer-market-prices` flag to `-V`, `-X` or `--value` enables this.

So for example, `hledger bs -V --infer-market-prices` will get market
prices both from P directives and from transactions.
If both occur on the same day, the P directive takes precedence.

There is a downside: value reports can sometimes  be affected in
confusing/undesired ways by your journal entries. If this happens to
you, read all of this [Value reporting](#value-reporting) section carefully,
and try adding `--debug` or `--debug=2` to troubleshoot.

`--infer-market-prices` can infer market prices from:

- multicommodity transactions with explicit prices (`@`/`@@`)

- multicommodity transactions with implicit prices (no `@`, two commodities, unbalanced).
  (With these, the order of postings matters. `hledger print -x` can be useful for troubleshooting.)

- [multicommodity transactions with equity postings](#equity-conversion-postings),
  if cost is inferred with [`--infer-costs`](#requirements-for-detecting-equity-conversion-postings).
  
There is a limitation (bug) currently: when a valuation commodity is not specified, 
prices inferred with `--infer-market-prices` do not help select a default valuation commodity,
as `P` prices would.
So conversion might not happen because no valuation commodity was detected (`--debug=2` will show this). 
To be safe, specify the valuation commmodity, eg:

- `-X EUR --infer-market-prices`, not `-V --infer-market-prices`
- `--value=then,EUR --infer-market-prices`, not `--value=then --infer-market-prices`

Signed costs and market prices can be confusing.
For reference, here is the current behaviour.
(If you think it should work differently, see [#1870](https://github.com/hledgerorg/hledger/issues/1870).)

```journal
2022-01-01 Positive Unit prices
    a        A 1
    b        B -1 @ A 1

2022-01-01 Positive Total prices
    a        A 1
    b        B -1 @@ A 1


2022-01-02 Negative unit prices
    a        A 1
    b        B 1 @ A -1

2022-01-02 Negative total prices
    a        A 1
    b        B 1 @@ A -1


2022-01-03 Double Negative unit prices
    a        A -1
    b        B -1 @ A -1

2022-01-03 Double Negative total prices
    a        A -1
    b        B -1 @@ A -1
```

All of the transactions above are considered balanced (and on each day, the two transactions are considered equivalent).
Here are the market prices inferred for B:

```cli
$ hledger -f- --infer-market-prices prices
P 2022-01-01 B A 1
P 2022-01-01 B A 1.0
P 2022-01-02 B A -1
P 2022-01-02 B A -1.0
P 2022-01-03 B A -1
P 2022-01-03 B A -1.0
```

## Valuation commodity

**When you specify a valuation commodity (`-X COMM` or `--value TYPE,COMM`):**\
hledger will convert all amounts to COMM,
wherever it can find a suitable market price (including by reversing or chaining prices).

**When you leave the valuation commodity unspecified (`-V` or `--value TYPE`):**\
For each commodity A, hledger picks a default valuation commodity as
follows, in this order of preference:

1. The price commodity from the latest P-declared market price for A
   on or before valuation date.

2. The price commodity from the latest P-declared market price for A on
   any date. (Allows conversion to proceed when there are inferred
   prices before the valuation date.)

3. If there are no P directives at all (any commodity or date) and the
   `--infer-market-prices` flag is used: the price commodity from the latest
   transaction-inferred price for A on or before valuation date.

This means:

- If you have [P directives](#p-directive), 
  they determine which commodities `-V` will convert, and to what.

- If you have no P directives, and use the `--infer-market-prices` flag, 
  [costs](#costs) determine it.

Amounts for which no valuation commodity can be found are not converted.

## --value: Flexible valuation

`-V` and `-X` are special cases of the more general `--value` option:

     --value=TYPE[,COMM]  TYPE is then, end, now, YYYY-MM-DD, cost or transacted.
                          COMM is an optional commodity symbol.
                          Shows amounts converted to:
                          - default valuation commodity (or COMM) using market prices at posting dates
                          - default valuation commodity (or COMM) using market prices at period end(s)
                          - default valuation commodity (or COMM) using current market prices
                          - default valuation commodity (or COMM) using market prices at some date
                          - cost basis, or else transacted cost (like -B)
                          - transacted cost only

The TYPE part selects cost or value and valuation date:

`--value=then`
: Convert amounts to their value in the [default valuation commodity](#valuation-commodity),
  using market prices on each posting's date.

`--value=end`
: Convert amounts to their value in the default valuation commodity, using market prices
  on the last day of the report period (or if unspecified, the journal's end date);
  or in multiperiod reports, market prices on the last day of each subperiod.

`--value=now`
: Convert amounts to their value in the default valuation commodity
  using current market prices (as of when report is generated).

`--value=YYYY-MM-DD`
: Convert amounts to their value in the default valuation commodity
  using market prices on this date.

`--value=cost`
: Convert amounts to their cost basis where they have one (lot postings),
  otherwise to their transacted cost. Same as `-B`/`--cost`; see [Reporting at cost](#reporting-at-cost).

`--value=transacted`
: Convert amounts to their transacted cost or sale amount (`@`/`@@`),
  ignoring any cost basis. This is `-B`'s behaviour for non-lot postings,
  and shows proceeds rather than cost for lot disposals.

To select a different valuation commodity, add the optional `,COMM` part:
a comma, then the target commodity's symbol. Eg: **`--value=now,EUR`**.
hledger will do its best to convert amounts to this commodity, deducing
[market prices](#p-directive) as described above.

The symbol may be written in double quotes, as in a journal.
To select the [no-symbol commodity](#commodity), write it as `""`, or leave the symbol empty:
**`--value=now,'""'`**, **`--value=now,`**, **`-X '""'`** and **`-X ''`** all work.

## Valuation examples

Here are some quick examples of `-V`:

```journal
; one euro is worth this many dollars from nov 1
P 2016/11/01 € $1.10

; purchase some euros on nov 3
2016/11/3
    assets:euros        €100
    assets:checking

; the euro is worth fewer dollars by dec 21
P 2016/12/21 € $1.03
```
How many euros do I have ?
```cli
$ hledger -f t.j bal -N euros
                €100  assets:euros
```
What are they worth at end of nov 3 ?
```cli
$ hledger -f t.j bal -N euros -V -e 2016/11/4
             $110.00  assets:euros
```
What are they worth after 2016/12/21 ? (no report end date specified, defaults to today)
```cli
$ hledger -f t.j bal -N euros -V
             $103.00  assets:euros
```


Here are some examples showing the effect of `--value`, as seen with `print`:

```journal
P 2000-01-01 A  1 B
P 2000-02-01 A  2 B
P 2000-03-01 A  3 B
P 2000-04-01 A  4 B

2000-01-01
  (a)      1 A @ 5 B

2000-02-01
  (a)      1 A @ 6 B

2000-03-01
  (a)      1 A @ 7 B
```

Show the cost of each posting:
```cli
$ hledger -f- print --cost
2000-01-01
    (a)             5 B

2000-02-01
    (a)             6 B

2000-03-01
    (a)             7 B

```

Show the value as of the last day of the report period (2000-02-29):
```cli
$ hledger -f- print --value=end date:2000/01-2000/03
2000-01-01
    (a)             2 B

2000-02-01
    (a)             2 B

```

With no report period specified, the latest transaction date or price date
is used as valuation date (2000-04-01):
```cli
$ hledger -f- print --value=end
2000-01-01
    (a)             3 B

2000-02-01
    (a)             3 B

2000-03-01
    (a)             3 B

```

The value today is the same (the 2000-04-01 price is still in effect):
```cli
$ hledger -f- print --value=now
2000-01-01
    (a)             4 B

2000-02-01
    (a)             4 B

2000-03-01
    (a)             4 B

```

Show the value on 2000/01/15:
```cli
$ hledger -f- print --value=2000-01-15
2000-01-01
    (a)             1 B

2000-02-01
    (a)             1 B

2000-03-01
    (a)             1 B

```

## Interaction of valuation and queries

When matching postings based on queries in the presence of valuation, the following happens:

1. The query is separated into two parts:
    1. the currency (`cur:`) or amount (`amt:`).
    2. all other parts.
2. The postings are matched to the currency and amount queries based on pre-valued amounts.
3. Valuation is applied to the postings.
4. The postings are matched to the other parts of the query based on post-valued amounts.

Related:
[#1625](https://github.com/hledgerorg/hledger/issues/1625)


## Effect of valuation on reports

Here is a reference for how valuation is supposed to affect each part of hledger's reports.
It may be useful when troubleshooting.
Related:
[#329](https://github.com/hledgerorg/hledger/issues/329),
[#1083](https://github.com/hledgerorg/hledger/issues/1083).

First, a quick glossary:

*cost*
: calculated using price(s) recorded in the transaction(s).

*value*
: market value using available market price declarations, or the unchanged amount if no conversion rate can be found.

*report start*
: the first day of the report period specified with -b or -p or date:, otherwise today.

*report or journal start*
: the first day of the report period specified with -b or -p or date:, otherwise the earliest transaction date in the journal, otherwise today.

*report end*
: the last day of the report period specified with -e or -p or date:, otherwise today.

*report or journal end*
: the last day of the report period specified with -e or -p or date:, otherwise the latest transaction date in the journal, otherwise today.

*report interval*
: a flag (-D/-W/-M/-Q/-Y) or period expression that activates the report's multi-period mode (whether showing one or many subperiods).


| Report type                                         | `-B`, `--cost`                                                   | `-V`, `-X`                                                        | `--value=then`                                                                                 | `--value=end`                                                     | `--value=DATE`, `--value=now`           |
|-----------------------------------------------------|------------------------------------------------------------------|-------------------------------------------------------------------|------------------------------------------------------------------------------------------------|-------------------------------------------------------------------|-----------------------------------------|
| **print**                                           |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| posting amounts                                     | cost                                                             | value at report end or today                                      | value at posting date                                                                          | value at report or journal end                                    | value at DATE/today                     |
| balance assertions/assignments                      | unchanged                                                        | unchanged                                                         | unchanged                                                                                      | unchanged                                                         | unchanged                               |
| <br>                                                |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| **register**                                        |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| starting balance (-H)                               | cost                                                             | value at report or journal end                                    | valued at day each historical posting was made                                                 | value at report or journal end                                    | value at DATE/today                     |
| starting balance (-H) with report interval          | cost                                                             | value at day before report or journal start                       | valued at day each historical posting was made                                                 | value at day before report or journal start                       | value at DATE/today                     |
| posting amounts                                     | cost                                                             | value at report or journal end                                    | value at posting date                                                                          | value at report or journal end                                    | value at DATE/today                     |
| summary posting amounts with report interval        | summarised cost                                                  | value at period ends                                              | sum of postings in interval, valued at interval start                                          | value at period ends                                              | value at DATE/today                     |
| running total/average                               | sum/average of displayed values                                  | sum/average of displayed values                                   | sum/average of displayed values                                                                | sum/average of displayed values                                   | sum/average of displayed values         |
| <br>                                                |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| **balance (bs, bse, cf, is)**                       |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| balance changes                                     | sums of costs                                                    | value at report end or today of sums of postings                  | value at posting date                                                                          | value at report or journal end of sums of postings                | value at DATE/today of sums of postings |
| budget amounts (--budget)                           | like balance changes                                             | like balance changes                                              | like balance changes                                                                           | like balances                                                     | like balance changes                    |
| grand total                                         | sum of displayed values                                          | sum of displayed values                                           | sum of displayed valued                                                                        | sum of displayed values                                           | sum of displayed values                 |
| <br>                                                |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| **balance (bs, bse, cf, is) with report interval**  |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |
| starting balances (-H)                              | sums of costs of postings before report start                    | value at report start of sums of all postings before report start | sums of values of postings before report start at respective posting dates                     | value at report start of sums of all postings before report start | sums of postings before report start    |
| balance changes (bal, is, bs --change, cf --change) | sums of costs of postings in period                              | same as --value=end                                               | sums of values of postings in period at respective posting dates                               | balance change in each period, valued at period ends              | value at DATE/today of sums of postings |
| end balances (bal -H, is --H, bs, cf)               | sums of costs of postings from before report start to period end | same as --value=end                                               | sums of values of postings from before period start to period end at respective posting dates  | period end balances, valued at period ends                        | value at DATE/today of sums of postings |
| budget amounts (--budget)                           | like balance changes/end balances                                | like balance changes/end balances                                 | like balance changes/end balances                                                              | like balances                                                     | like balance changes/end balances       |
| row totals, row averages (-T, -A)                   | sums, averages of displayed values                               | sums, averages of displayed values                                | sums, averages of displayed values                                                             | sums, averages of displayed values                                | sums, averages of displayed values      |
| column totals                                       | sums of displayed values                                         | sums of displayed values                                          | sums of displayed values                                                                       | sums of displayed values                                          | sums of displayed values                |
| grand total, grand average                          | sum, average of column totals                                    | sum, average of column totals                                     | sum, average of column totals                                                                  | sum, average of column totals                                     | sum, average of column totals           |
| <br>                                                |                                                                  |                                                                   |                                                                                                |                                                                   |                                         |

`--cumulative` is omitted to save space, it works like `-H` but with a zero starting balance.

<a name="lot-reporting"></a>

# Lots and capital gains

When you buy (acquire) some amount of an investment commodity (a lot),
it can be important (depending on your local tax rules) 
to keep track of its original cost and acquisition date (cost basis),
so that when you sell (dispose) it,
you can calculate capital gains (or losses),
and document how you satisfied the rules about disposal order, short term vs long term gains, and so on.

For many kinds of investment, each individual lot has its own cost basis, 
which must be tracked even if the lot is reduced, split up, or transferred.
Also lots may need to be moved and disposed of in a prescribed order.
All this can be very hard to keep track of by hand, 
so usually it is done by an investment broker, cryptocurrency exchange, or specialised tax software.
Now, you can also do it yourself with hledger.

Automated lot tracking and capital gains reporting is the biggest new feature of hledger 2.
Lot tracking was first shipped in Ledger, then improved in Beancount; hledger 2 evolves PTA lot tracking further,
making it more powerful and ergonomic. 
You can record lot details explicitly, or let hledger infer them.
hledger checks lot entries; tracks, infers and validates lot movements; and calculates capital gains when lots are sold.

Note hledger 2's lot processing happens only for entries that use lot notation, or where lots are inferred.
If you have hledger 1 journal files that you want to migrate, or use with both hledger 1 and hledger 2,
see [hledger 1 and hledger 2](#hledger-1-and-hledger-2).

For practical advice on turning on lot tracking in an existing journal, see [Start tracking lots](https://hledger.org/start-tracking-lots.html).
For a more technical version of what's in this manual, see [SPEC-lots](/SPEC-lots.html).

## First lots example

hledger's lot tracking does not require much extra work. Here is a small example, using just the familiar @ syntax, and new `lots` tag.
([Several ways to write lot entries](#several-ways-to-write-lot-entries) below shows the other notations.):

```journal
commodity AAPL  ; lots:

2026-01-15 buy
    assets:cash     -$500
    assets:stocks      10 AAPL @ $50

2026-02-01 sell some
    assets:stocks      -5 AAPL @ $70
    assets:cash      $350

```

Lot tracking is activated for AAPL by the `lots` tag, so hledger will

- keep track of each lot that's acquired (and optionally show them in reports)
- dispose of lots in the right order (FIFO by default)
- calculate the resulting capital gain, and add the gain posting if missing
- check for many kinds of error (such as selling more than you have).

`print` shows the inferred cost basis annotations and gain posting
(so its output can be re-read even without the `commodity` directive,
if the default cost basis method is used):

```cli
$ hledger print
2026-01-15 buy
    assets:cash                                $-500
    assets:stocks                                 10 AAPL {$50} @ $50

2026-02-01 sell some
    assets:stocks                                 -5 AAPL {2026-01-15, $50} @ $70
    assets:cash                                 $350
    revenues:gain                              $-100

```

`print`'s `-a` flag (short for `--all`) shows maximum detail, including the lots as subaccounts and tags showing how the entry was analysed:

```cli
$ hledger print -a
2026-01-15 buy
    assets:cash                                $-500
    assets:stocks:{2026-01-15, $50}               10 AAPL {$50} @ $50  ; ptype: acquire

2026-02-01 sell some
    assets:stocks:{2026-01-15, $50}               -5 AAPL {2026-01-15, $50} @ $70  ; ptype: dispose
    assets:cash                                 $350
    revenues:gain                              $-100  ; ptype: gain, generated-posting:

```

If anything looks wrong, see [Troubleshooting lots](#troubleshooting-lots) below.

Once you have lot entries, [`holdings`](#holdings) will show an overview of your investments -
units held, per-unit and total cost and value, realised and unrealised gain, and [XIRR] (extended internal rate of return).
To see all of these, add at least one market price declaration, eg:

```journal
P 2027-01-15 AAPL $72
```

Then:

```cli
$ hledger holdings -e 2027-01-16
Holdings on 2027-01-15

               ||       Date   Age   Units  Avg cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR 
===============++===============================================================================================================
 assets:stocks || 2026-01-15  1.0y  5 AAPL       $50         $72        $250         $360  100.0%   $110   44.0%   $100  121.4% 
---------------++---------------------------------------------------------------------------------------------------------------
               ||                   5 AAPL       $50                    $250         $360  100.0%   $110   44.0%   $100  121.4% 
```

You can add `--lots` to see the individual lots (this works with all reports):
```cli
$ hledger holdings -e 2027-01-16 --lots
Holdings on 2027-01-15

                                 ||       Date   Age   Units  Unit cost  Unit price  Total cost  Total value  Weight  UGain  UGain%  RGain    XIRR 
=================================++================================================================================================================
 assets:stocks:{2026-01-15, $50} || 2026-01-15  1.0y  5 AAPL        $50         $72        $250         $360  100.0%   $110   44.0%   $100  121.4% 
---------------------------------++----------------------------------------------------------------------------------------------------------------
                                 ||                   5 AAPL        $50                    $250         $360  100.0%   $110   44.0%   $100  121.4% 
```

[XIRR]: https://en.wikipedia.org/wiki/Internal_rate_of_return

## Writing lot entries

Lot tracking can be enabled in two ways:

- *Per posting:*
  write explicit [cost basis annotations](#cost-basis-annotations) like in Ledger or Beancount,
  or explicit [lot subaccount names](#lot-subaccounts).
  These postings will be tracked lotfully.

- *Per commodity:* declare the commodity lotful with a [`lots` tag](#lotful-commodities).
  All of its postings are tracked lotfully, and the annotations are inferred for you.
  This is convenient, and recommended.

Within one account, a commodity's postings must be all lot-tracked, or all not.
So if you choose per posting tracking, be sure to annotate all of the account's postings in that commodity
(eg sales as well as purchases); hledger will report an error if you miss one.
Otherwise, the account's lots and its balance would disagree.
To hold both tracked and untracked units, use separate accounts or subaccounts.

Lots are held in asset and liability accounts (and in accounts whose [type](#account-types) is not known, if you write lot annotations there).
Revenue, expense and equity accounts don't hold lots, so their postings may not have lot annotations or lot subaccount names.
When lots move to or from one of these accounts without a price - eg a fee or gift paid in kind (see [Dispose](#dispose)),
or a closing or opening balances entry made by [`close --lots`](#close) -
hledger records them at their cost basis, so that the entry balances at cost, and so do reports like `bse -B`.
`print -x` shows the costs inferred.

A posting with any of these is called a lot posting.

### Cost basis annotations

Each acquisition of an investment creates a *lot*, with a *cost basis*.
In hledger, a lot's cost basis has 2-3 parts:

1. The nominal acquisition date (required). Usually this is the date you acquired the lot.
2. A short text label (optional). This can be used to distinguish lots acquired on the same date.
3. The nominal acquisition cost (required). Usually this is what you paid for it.

In the journal, we can write *cost basis annotations*, enclosed in {} after an amount
(the syntax is described in [Cost basis](#cost-basis)), above.
These often mention only part of the cost basis, typically just the cost (`{$50}`),
or nothing at all (`{}`); hledger infers the rest.

On an acquisition, the annotation records the new lot's cost basis.
On a disposal or transfer, it is instead a *lot selector*, choosing which existing lot(s) to take from:
a full or partial cost basis, like `{2026-01-15, $50}` or `{2026-01-15}`, identifies one specific lot,
while `{}` (or no annotation) lets hledger choose, using the [cost basis method](#cost-basis-methods).

### Lotful commodities

A more convenient way to record lot transactions, is to declare commodities as *lotful*,
by adding a `lots` tag in their declaration. Eg:

```journal
commodity AAPL          ; lots:
```

This tells hledger that postings involving these commodities always involve lots,
so it will infer cost basis annotations automatically, and you won't need to write them in the journal.

The `lots` tag can also have a value, selecting the disposal order (see [Cost basis methods](#cost-basis-methods));
and on account declarations it disables or customises lot tracking per account,
as described in [Disabling lot tracking](#disabling-lot-tracking) below.

### Lot subaccounts

Internally, hledger tracks each lot in a subaccount, named like the cost basis.
You don't need to write these subaccounts in the journal; hledger infers them automatically.
They are hidden from reports by default, since there can be many lots.
To show them, add the `--lots` flag to any report
(the [holdings](#holdings) command is designed for viewing them).

If you do write a lot subaccount in the journal,
it is equivalent to writing a cost basis annotation on the amount:

```journal
2026-01-15 buy
    assets:stocks:{2026-01-15, $50}    10 AAPL
    assets:cash
```
```cli
$ hledger print 
2026-01-15 buy
    assets:stocks    10 AAPL {2026-01-15, $50}
    assets:cash
```

A final account name part enclosed in `{` and `}` is reserved for lot subaccounts,
and it must be a valid lot subaccount name (unless using `-I` or `--ignore-lots`).
Lot subaccount names must be complete, including all cost basis parts - date, label if any, and cost.
hledger shows the cost in lot names, and in cost basis annotations, without digit group marks (eg `{2026-01-15, $1500}`), so that they can be read back unambiguously.
Digit group marks written in a lot name are still accepted, and an ambiguous number like `$1,500`
is read like other amounts, using the `decimal-mark` and `commodity` directives in effect (see [Decimal marks](#decimal-marks)).

When [strictly checking account names](#account-error-checking), lot subaccounts are ignored -
you only need to declare the base account (eg `assets:stocks`), not the lot subaccounts.

### Several ways to write lot entries

Here are two acquisitions and a disposal, written in several ways.
First, with explicit lot subaccounts:

```journal
2026-01-15 buy low
    assets:stocks:{2026-01-15, $50}      10 AAPL
    assets:cash                       -$500

2026-02-01 buy high
    assets:stocks:{2026-02-01, $60}      10 AAPL
    assets:cash                       -$600

2026-03-01 sell some
    assets:stocks:{2026-01-15, $50}      -5 AAPL @ $70
    assets:cash                        $350
```

Second, with cost basis annotations (here the `{}` selector means: use the default method, FIFO;
and the `@` costs could be omitted, since hledger can infer them from the cash postings):

```journal
2026-01-15 buy low
    assets:stocks      10 AAPL {$50}
    assets:cash     -$500

2026-02-01 buy high
    assets:stocks      10 AAPL {$60}
    assets:cash     -$600

2026-03-01 sell some
    assets:stocks      -5 AAPL {} @ $70
    assets:cash      $350
```

Third, with a `lots` tag on the commodity, lots are inferred from the transacted costs:

```journal
commodity AAPL  ; lots:

2026-01-15 buy low
    assets:stocks      10 AAPL @ $50
    assets:cash     -$500

2026-02-01 buy high
    assets:stocks      10 AAPL @ $60
    assets:cash     -$600

2026-03-01 sell some
    assets:stocks      -5 AAPL @ $70
    assets:cash      $350
```

All three notations produce the same lots and the same $100 gain; [Lot reports](#lot-reports) below shows them.

### Disabling lot tracking

If you want a commodity tracked lotfully in only some accounts, use annotations in those accounts, rather than the `lots` tag.
Or if it should be tracked everywhere except certain accounts (eg tax-sheltered accounts
where cost basis doesn't matter), use the `lots` tag,
and add a `lots: NONE` tag to those accounts' declarations to disable lot tracking there:

```journal
account assets:ira      ; lots: NONE
```

Postings in such accounts are not lot-tracked, get no lot subaccounts or gain postings,
and may not have lot annotations.
Subaccounts inherit this, but a subaccount can re-enable lot tracking with its own `lots` tag
specifying a [cost basis method](#cost-basis-methods), eg `lots: FIFO`.
Moving a lotful commodity from a tracked account into such an account is a disposal
(at cost basis, if you don't write a price);
moving it out again needs a cost basis or price on the receiving posting.

Sometimes you may want to disable lots/gains processing entirely,
to silence lot-related errors when you are working with incomplete journals
(eg, when piping hledger print into another hledger command,
or when fixing a complex journal's problems one at a time).
For this, use the `--ignore-lots` flag, or just `-I`.
This skips lot tracking, capital gains calculation, and all lot error
checking, while still doing enough lot inference that lot entries
balance as usual.
Reports then show no lot subaccounts or gains, and `print` shows lot entries
as you wrote them, without inferred cost basis annotations or gain postings
(explicit annotations are kept, and may not be readable by hledger 1;
if that's needed, use `-O ledger` to write them in Ledger's syntax, which hledger 1 accepts and ignores).

## Lot movements

hledger understands three kinds of lot movement: acquire, transfer, and dispose.
Other real-world lot events can usually be modelled using combinations of these
(see [Other lot events](#other-lot-events) below).
These are described for lots in asset accounts;
in liability accounts, which hold [short positions](#short-positions), the signs are reversed.

Lots are calculated in date order, and entries on the same date in the order they are read
(an included file is read at the point where it is included).
So an entry which takes lots out of an account must come after the entries that put them there,
even on the same date; hledger doesn't reorder entries to make lots available.
When this goes wrong, the "no lots available" error names a later entry on the same date
which would have supplied the lots, if there is one.

Within an entry, postings select their lots in the order they are written.
So when several postings take the same commodity from the same account, write the ones
that name their lots first (eg `-5 AAPL {$50}` before a plain `-3 AAPL`),
otherwise the plain one may take the lots the other needed.
Likewise in a transfer, the first receiving posting receives the first lots sent.

### Acquire

A positive lot posting in an asset account creates a new lot.

```journal
2026-01-01 buy shares
    assets:cash     -$500
    assets:broker      10 ETSY {$50}
```

The asset posting's cost is the lot's cost basis; hledger balances the transaction and calculates gains with it.
It can be written as a cost basis annotation (`{UNITCOST}` or `{{{{TOTALCOST}}}}`)
or as a transacted cost (`@ UNITCOST` or `@@ TOTALCOST`); in an acquisition these mean the same thing.
(Note, `@` alone makes a lot posting only if the commodity is [declared lotful](#lotful-commodities) or the account is named like a lot subaccount;
otherwise it is just a conversion and creates no lot. To make it an acquisition, adding just `{}` would be enough, eg `10 ETSY {} @ $50`.)
Usually you write just one and the other is inferred; if both are written, they must agree
(at the precision you wrote the basis with; the exact transacted cost is then used as the basis;
see also [Basis and transacted cost must agree](#basis-and-transacted-cost-must-agree)).
(The total cost forms are useful when the unit cost is non-terminating.)
The cost can also be inferred from a lot subaccount name, or, for a lotful commodity,
from the transaction's other postings - so even a bare positive posting (no `{}` or `@`) can be an acquire.

The other postings show what funded the basis, such as:

- cash for what you paid (including fees if you want those capitalised in the basis; see [Capitalising fees](#capitalising-fees))
- an expense posting for any part of what you paid that isn't basis (a fee you don't want to capitalise)
- an income or equity posting for any part you didn't pay (as with a gift's carryover basis or shares received as compensation).

Eg shares received as a gift, with the giver's basis carried over:

```journal
2026-01-01 gift of 10 AAPL, carryover basis $50/share
    equity:gifts received     $-500
    assets:stocks              10 AAPL @ $50
```

Other cases with a basis differing from what was paid include inheritance (stepped-up basis),
stock options and RSUs, and wash sales; see <https://en.wikipedia.org/wiki/Cost_basis>.
Recording them this way keeps the accounting equation balanced and shows where the basis came from.

#### Basis and transacted cost must agree

In an acquisition, if both a cost basis (`{}`) and a transacted cost (`@`) are written, they must be the same.
(Ledger and Beancount allow them to differ; hledger reports an error.)
This is because:

- In hledger, `@` has one consistent meaning: the transacted cost, what was actually exchanged.
  It's what transactions balance with
  (except for lot disposals, which balance with the cost basis; see [Gains](#gains)).
  Market prices are recorded with `P` directives, and cost basis with `{}` annotations.
  (hledger may infer the `{}` from `@` in a lot acquisition, as `print -a` will show.)

- If `@` and `{}` could differ, the difference would have no proper place.
  If the entry balanced with `@` while gains were calculated from `{}`, the difference would be unaccounted for:
  it would be neither gain nor income, and cost reports (eg `bse -B`) would be off by it.
  If it balanced with `{}` instead (as in Ledger and Beancount), `@` would need a second meaning, an informational market price.

- Real cases where the basis differs from what was paid (gifts, inheritance, RSUs..) don't need it.
  They are better recorded as shown above, with the difference funded by a separate posting, recording where it came from.

- It catches mistakes. Otherwise, a typo in either amount would silently miscalculate gains.

So, if you have such entries (eg from Ledger or Beancount), you can rewrite them depending on what was intended:

- If `@` was meant as a market price (the usual Ledger and Beancount meaning), drop it, and record the price with a [`P` directive](#p-directive).
  Eg, this Ledger entry, which balances with the basis, and records a market price of 1.30 USD:

  ```journal
  2026-01-01 buy
      assets:test               10.00 EUR {1.23 USD} @ 1.30 USD
      assets:bank
  ```

  can be written for hledger like this:

  ```journal
  P 2026-01-01 EUR 1.30 USD

  2026-01-01 buy
      assets:test               10.00 EUR {1.23 USD}
      assets:bank
  ```

- If the basis really differs from what you paid, write the same amount in both (or just one of them),
  and record the difference with a separate posting, as in the gift example above.

- If they differ only by rounding, write the basis with more decimal places, or use the total cost forms.

- To load an old journal without errors (and without lot tracking), use `-I`/`--ignore-lots`.

#### Capitalising fees

hledger does not automatically capitalise fees into cost basis
(as some tax treatments allow, for purchase or transfer fees).
To capitalise an acquisition fee, fold it into the acquisition cost:

```journal
2026-01-15 buy 10 AAPL at $50, plus a $10 commission, capitalised
    assets:stocks     10 AAPL @@ $510
    assets:cash      -$510
```

This lot's cost basis is $51 per share.
(Recording the commission as a separate expense posting would instead keep it out of the basis.)
Capitalising an in-kind transfer fee is possible too, but fiddly; see [Other lot events](#other-lot-events).

### Transfer

A matching pair of negative/positive lotful postings moves one or more existing lots between accounts, preserving their cost basis.

```journal
2026-05-01 transfer to another broker
    assets:broker     -10 ETSY
    assets:broker2     10 ETSY
```

Transfer postings should not have a transacted price,
and the total quantities sent and received must match: transferred lots keep their identity.
Within that, source and destination postings need not pair up one to one -
one source posting can feed several destination accounts, or several sources one destination.
The destination amount, or the source amount, can also be elided, even when
the other posting carries a lot selector (eg `assets:broker -10 ETSY {2026-01-01}`
balanced by a bare `assets:broker2` posting, or vice versa).
(But not when that posting would receive or send other commodities too, such as cash; then write them on separate postings.)

A consequence: a disposal entry mistakenly written without a selling price,
and with the other amount left implicit, looks like a lot transfer, and
is quietly read as one, without raising an error. If in doubt, `print -a` shows how an entry was read.

#### Transfer fees

If the destination receives less than the source sends (eg because an exchange deducted a fee),
record the fee as its own posting in the same commodity, eg `expenses:fees  0.001 ETH @ $3000` (or without the price);
several fee postings which together make up the difference also work.
hledger reads the fee as a small disposal (consuming lots in the usual [cost basis method](#cost-basis-methods) order, before the transfer)
and transfers the rest. With a price, the fee disposal gets a gain calculated;
without one, it is recorded at cost basis, with no gain (see [Dispose](#dispose) below).
Otherwise, mismatched sent/received totals are an error.
`print --lots` (or `print -a`) shows how the entry was read.

Conversely, if the destination receives *more* than the source sends
(eg a reclaimed fee, or dust from a past bookkeeping error), a fee can't explain that,
and the extra should be recorded as its own acquisition:
give it a real or dummy cost basis (or price) annotation, which keeps it out of the transfer matching. Eg:

```journal
2026-05-01 transfer, plus a reclaimed fee
    assets:broker      -10 ETH
    assets:broker2      10 ETH
    expenses:fees   -0.001 ETH
    assets:broker2   0.001 ETH {$0}
```

#### Transfers recorded in two entries

A transfer between your own accounts is sometimes recorded twice, once from each account's statement,
the two entries meeting in a clearing account:

```journal
2026-01-03 send to wallet A                 ; from wallet B's statement
    assets:wallet B       -0.11 ETH
    assets:transfers       0.10 ETH
    expenses:fees          0.01 ETH

2026-01-03 receive from wallet B            ; from wallet A's statement
    assets:transfers      -0.10 ETH
    assets:wallet A        0.10 ETH
```

The receiving entry takes the lots out of the clearing account, so the sending entry must be read first
(see [Lot movements](#lot-movements)).
When each statement is imported into its own file, this depends on the order the files are included in.
Some ways to make it reliable:

- Record the transfer as one entry, from one statement, and drop it from the other
  (eg with a [`skip`](#skip) rule in that account's CSV rules).
  This is the most accurate model of a single event, and doesn't depend on order.
- Include the sending account's files before the receiving account's.
  This stops working if, on some date, transfers go both ways.

### Dispose

A negative lot posting sells from one or more existing lots.

```journal
2026-08-01 sell at a gain
    assets:broker2     -10 ETSY {$50} @ $90   ; selecting the lot by specific identification
    assets:cash       $900
    revenues:gain    $-400                    ; gain can be recorded explicitly or left implicit
```

The disposal posting must have a transacted price (the selling price), either explicit or inferred: $90 here.

One exception: an *in-kind disposal*, where the entry's non-asset postings receive the disposed units
(the same commodity, in the same total quantity, possibly split across postings), may be priceless.
Eg a transfer fee deducted in the commodity, a gift or donation, or inventory used.
This is recorded as a disposal at cost: the disposed units are priced at their lots' cost basis,
and the receiving postings get the same total cost, so there is no gain or loss,
and the entry balances at cost (in `-B`, `-V` and `--infer-equity` reports, too). Eg

```journal
2026-08-02 a gift
    assets:broker2     -1 ETSY
    expenses:gifts      1 ETSY
```

is read (as `print -x` shows) as

```journal
2026-08-02 a gift
    assets:broker2     -1 ETSY {2026-01-15, $50} @@ $50
    expenses:gifts      1 ETSY @@ $50
```

At cost is often the right record: for gifts and donations (not a sale for the giver in many tax jurisdictions),
inventory expensed as cost of goods sold, losses or theft, fees inside accounts whose gains don't matter.
But when you pay with an appreciated asset in a taxable account (a fee paid in kind, spending),
you may need to recognise the realised gain: then give the receiving posting a transacted price,
eg `expenses:fees  0.001 ETH @ $3000`, and the gain will be calculated as for a sale.
(Your net income is the same either way; only its split between gain and expense differs.)

To review the disposals recorded at cost, query their hidden `_atcost-disposal` tag,
eg `hledger print tag:_atcost-disposal`, or `hledger reg tag:_atcost-disposal cur:ETH`.

When the gain posting is inferred, it is calculated from the entry's dispose postings only
(the quantity times the difference between selling price and cost basis, summed);
acquire postings in the same entry don't contribute.

### Short positions

A short position - units sold before they are bought, with the broker lending them -
is recorded as lots in a *liability* account (type `L`, declared or inferred from the account name).
There the signs are reversed: a *negative* lot posting opens a short lot (it is an acquire,
whose cost basis is the short-sale price), and a *positive* lot posting closes it, by buying units back
(it is a disposal, whose transacted price is the buying price).
A short lot's gain is its basis minus the buying price, so it is positive when the price has fallen:

```journal
commodity XYZ  ; lots:

2026-01-02 sell short
    liabilities:broker:XYZ    -10 XYZ @ $100
    assets:broker:cash

P 2026-01-31 XYZ $90

2026-02-02 cover
    liabilities:broker:XYZ     10 XYZ @ $90
    assets:broker:cash
    revenues:gain
```

```cli
$ hledger -f short.journal print -x
2026-01-02 sell short
    liabilities:broker:XYZ                       -10 XYZ {$100} @ $100
    assets:broker:cash                         $1000

2026-02-02 cover
    liabilities:broker:XYZ                        10 XYZ {2026-01-02, $100} @ $90
    assets:broker:cash                         $-900
    revenues:gain                              $-100

```

Reports work as for long positions.
While the position is open, `bs -B` shows the liability at cost ($1000), offsetting the cash received;
`bs -V` shows it at market value ($900), so the net worth includes the unrealised gain;
`bal --gain` shows that gain ($100); and `holdings` shows negative units and cost
(but no XIRR, which is not meaningful for a short position).
After covering, the realised gain is in `revenues:gain`, and `bse` balances, showing it as retained earnings.

Everything else is as for lots in asset accounts: cost basis annotations and lot subaccounts,
lot selectors and cost basis methods, generated or user-written gain postings, and `lots: NONE` to opt out.
Note that HIFO covers the highest short-sale price first, which realises the largest gain first;
use SPECID to choose. Long lots and short lots of the same commodity are separate pools,
so they may use different methods.

Transferring a short position between accounts is not yet supported:
cover it in one account and open it in the other, with prices.
(`close --lots` can move short lots to and from equity, though.)
A negative posting in an *asset* account holding no lots is still an error, since it is usually a mistake.

### Other lot events

Other real-world events - a gift received with a carryover cost basis, bonus shares,
a stock split, capitalising an in-kind transfer fee - can be recorded as combinations of acquires, transfers and disposals.
[Other lot events](/lot-events.html) on hledger.org has worked examples.
The right treatment varies by jurisdiction, so check your local tax rules.

## Cost basis methods

If a lot transfer or a lot disposal doesn't specifically identify the lot(s) involved,
hledger selects from the available lots automatically, using a *cost basis method*
(AKA disposal method / reduction method / booking method).

Use the method your tax jurisdiction requires or allows.
The default method is FIFO (first in, first out).
You can override this with a `lots` tag value on the commodity or account declaration.
(An account tag will take precedence; on an account, the tag requires a method value.)
Eg:

```journal
commodity FUND                  ; lots: AVERAGE
account assets:stocks           ; lots: LIFO
```

These methods are supported:

| Method             | Lots selected                     | Disposal cost basis         | Error checking
|--------------------|-----------------------------------|-----------------------------|---------------------------------------------------------------------------------------
| **SPECID**         | one specific lot                  | specified lot's cost        | A matching lot, with sufficient balance, exists in the account.
| **FIFO**           | oldest first                      | each lot's cost             | Sufficient lot(s) exist in the account.
| **LIFO**           | newest first                      | each lot's cost             | "
| **HIFO**           | highest cost first                | each lot's cost             | "
| **AVERAGE**        | oldest first                      | average cost                | "
| **FIFOALL**        | oldest first (all accounts)       | each lot's cost             | Sufficient lot(s) exist in the account, and are highest priority across all accounts.
| **LIFOALL**        | newest first (all accounts)       | each lot's cost             | "
| **HIFOALL**        | highest cost first (all accounts) | each lot's cost             | "
| **AVERAGEALL**     | oldest first (all accounts)       | average cost (all accounts) | Sufficient lot(s) exist across all accounts.

**SPECID** (specific identification) is what you're using when a disposal names its lot(s),
with a lot selector like `{2026-01-15, $50}` or an explicit lot subaccount.
Select by date (and label) rather than by cost alone: costs shown in lot names may be rounded
(see [Cost basis precision](#cost-basis-precision)), so a cost-only selector like `{$50}` can match more lots than intended
(an ambiguity error under SPECID; under other methods, consumed in the method's order).

**AVERAGE** keeps one running average cost per account (pool), recalculated at each acquisition
and applied to every lot in the pool; disposals use it, consuming lots in FIFO order
so acquisition dates stay meaningful for holding periods.
Lot names omit the cost (`{2026-01-15}`), the average appears in the [holdings](#holdings) Avg cost column
and in disposal postings shown by `print -x`,
and transferring lots into or out of the pool carries the average with them
(a lot's original cost can't be recovered from a pool).
Balance reports add up postings, which keep the costs as written,
so `balance --lots` with `-B` or `--gain` divides an account's cost (and gain) between its lots by their purchase costs,
not by the average; the account totals are right, and `holdings --lots` shows each lot at the average cost.
[close --lots](#close) writes each lot with the pool's average cost as of the closing date
(`{2026-01-15, $55}`), so that its output can be read back, eg to start a new file.
(`print --lots` output for AVERAGE lots can't be read back yet.)

The **\*ALL** variants additionally check that the lots selected are the ones that would be chosen
across all accounts holding the commodity, and raise an error naming the other account otherwise;
use them to enforce a global disposal order across brokers, exchanges and wallets.
Since they involve every account, declare them on the commodity, not on accounts.
**AVERAGEALL** likewise keeps a single average across all accounts.

### Changing the cost basis method

hledger recalculates all lots on each run, using the currently declared methods.
So changing a declared method also reinterprets past history under the new method.
Sometimes that's fine; but usually you'll want past disposals to keep their
original lot selections and gains
(tax authorities generally expect a method change to apply only going forward).
Things to know:

- Disposals recorded without explicit lot selectors or gain amounts will
  select different lots under the new method, changing their cost bases and
  realised gains.

- Disposals which do record the old method's selections - as explicit gain
  amounts, lot selectors, lot subaccount names, or balance assertions - will
  be checked against the new method's selections, and any differences will
  be reported as errors.

hledger doesn't yet support declaring different methods for different time
periods, but you can make a method change apply only to the future, in
either of two ways:

1. Make past disposals fully explicit, with lot selectors and gain amounts,
   so they no longer depend on the declared method
   (`print -x` and `print --lots` can help with this).
   Then change the method.

2. Or, start a new journal file at the changeover date, using
   [`close --clopen --lots`](#close) to carry the current lots into it,
   and declare the new method in the new file.

## Gains

Each disposal transaction has a **gain posting**, usually on a Gain-type account,
recording the capital gain (or loss) as revenue (or negative revenue).
(Following the [usual PTA style](faq.md#why-are-my-revenue-income-liability-and-equity-balances-negative-),
a negative number here means profit, a positive number means loss.)

A disposal balances at cost basis, not at transacted cost:
the disposed units count as their quantity times their cost basis (what they cost you),
the proceeds are what you received, and the gain posting accounts for the difference.
Eg selling 5 AAPL bought at $50 for $70 each: `-5 AAPL {$50} @ $70` counts as -$250, `$350` is received,
and `revenues:gain $-100` balances the entry.
(This is the historical cost accounting convention, and is how hledger 1 users have recorded gains.
Unrealised gains are not recorded as postings, but can be reported from market prices,
eg with [holdings](#holdings) or [`--gain`](#unrealised-gains).
Consequently the accounting equation stays balanced through disposals.)

The gain posting can be left implicit (and hledger will infer it);
or it can be written explicitly in the journal.
[Recording gains](#recording-gains) below shows examples of both.

In an inferred gain posting, the gain amount will be rounded to the entry's local precision for the gain commodity
(or if the local precision is zero, two decimal digits will be shown - except when both of those digits are zero).
More decimals can be seen by increasing the display precision (eg `hledger print --round=soft -c '$1.0000'`).

An explicit gain posting can also be written without an amount,
in which case hledger fills in the calculated gain (as when the gain posting is omitted, but with your choice of account).
At most one gain posting per entry can be left amountless.

When an explicit gain posting has an amount, hledger checks it against the calculated gain.
It can be rounded up or down, to the number of decimal places used in the entry
(so if the gain is 51.025, you can write 51.02 or 51.03).
If the entry has no decimal places, the gain is checked at two decimal places;
so if the gain is 33.333, write 33.33 (even in a currency like JPY), or omit the amount.

### Gain accounts

The **`Gain`** (**`G`**) [account type](#account-types) is a subtype of Revenue.
Declaring an account with the G type serves three purposes:

1. **Recognising gain postings** - 
   explicit gain postings which use the G account will be detected reliably by account type,
   and error messages may be clearer.
2. **Customising account names** -
   inferred gain postings will use the first-declared G account,
   rather than the default (`revenues:gain`).
   (If no account is declared with the G type, they use the alphabetically first account whose type is inferred as G, if any.)
3. **Categorising** - when reporting, you can match on the G account type specifically.

G is inferred from conventional English account names
(eg `revenues:gain`, `income:capital-gains`;
see the regex table under [Account types](#account-types)).
You can also declare it explicitly:

```journal
account revenues:capital gain   ; type: G
```

(There is also an **`UnrealisedGain`** (**`U`**) account type, a subtype of Equity,
for accounts like `equity:unrealised gain`. hledger does not generate postings to these,
but a valued [balancesheetequity](#balancesheetequity) report shows the unrealised gain in one.)

Why do we post both gains and losses to a revenue account ?
It's more convenient than using separate revenue and expense accounts, and the sign keeps things correct.

### Recording gains

In a disposal entry, you can leave the gain posting out and let hledger infer it.
This is the simplest style, and avoids most problems:

```journal
2026-02-01 sell
    assets:stocks   -1 AAPL {$50} @ $60
    assets:cash     $60
```

Or you can write it, on an account declared with the G [account type](#gain-accounts).
hledger then checks your amount against the calculated gain, catching more errors:

```journal
account revenues:gain  ; type:G

2026-02-01 sell
    assets:stocks     -1 AAPL {$50} @ $60
    assets:cash      $60
    revenues:gain   $-10
```

Multiple gain postings are allowed, eg one per lot when disposing from several lots.

Your amount needs to match the calculated gain only at the entry's precision
(the most decimal places used by the entry's amounts in that commodity, as in [transaction balancing](#transaction-balancing)).
hledger then uses the exact calculated gain, so that the small difference isn't left unaccounted for
(with several gain postings, it adjusts the last one).
`print` still shows your amount as written.

A written gain posting also protects your history, like a [balance assertion](#balance-assertions):
hledger recalculates lots and gains from the whole journal each time it runs,
so if a past acquisition is edited, an inferred gain could silently change,
whereas a written one no longer matches and is reported as an error.
`hledger print -x` shows the inferred gain postings, if you want to write them into the journal.

A gain posting on an undeclared account also works: hledger detects it heuristically
(roughly: a posting to a non-asset/liability/equity account, not itself a lot posting,
without which the rest of the entry balances).
But the heuristic fails when the entry has another such posting, eg a fee, and the entry is then reported as unbalanced.
So if you write gain postings, declare the account's type. `hledger print -a` shows what was detected.

(Earlier hledger 2 previews also generated an `equity:unrealised-gain` counter posting in each disposal,
so that disposals balanced at transacted cost. This is no longer done, and such postings,
if written explicitly, will now leave the entry unbalanced; remove them.)

## Lot reports

Once lot entries are in the journal, all the usual reports work as normal,
hiding lot detail by default; `--lots` shows it.
Using the [several ways](#several-ways-to-write-lot-entries) journal above (any version):

`holdings` gives an overview of your investments: units held, cost, value, unrealised and realised gain, and XIRR
(see [First lots example](#first-lots-example); add `--lots` for per-lot detail, `-e` to choose the date).

`balance --lots` (or `bs --lots`) shows the current lots:

```cli
$ hledger bal assets:stocks --lots -N
              5 AAPL  assets:stocks:{2026-01-15, $50}
             10 AAPL  assets:stocks:{2026-02-01, $60}
```

### Realised gains

Realised gains are on the Gain-type account (see [Gain accounts](#gain-accounts)),
so `type:G` queries select them. The total for a period:

```cli
$ hledger bal type:G -p 2026
               $-100  revenues:gain
--------------------
               $-100  
```

Each disposal's gain, with a running total:

```cli
$ hledger reg type:G
2026-03-01 sell some            revenues:gain                $-100         $-100
```

The disposal entries, with the lots and gain amounts hledger inferred
(`-x` shows inferred amounts, `--lots` the lot subaccounts, `-a` everything including each posting's classification):

```cli
$ hledger print tag:ptype=dispose -x --lots
2026-03-01 sell some
    assets:stocks:{2026-01-15, $50}               -5 AAPL {2026-01-15, $50} @ $70
    assets:cash                                 $350
    revenues:gain                              $-100

```

When using the [roi](#roi) command with a journal that records lots,
make sure `--pnl` matches the gain account, eg:

```cli
$ hledger roi --inv assets:stocks --pnl revenues:gain
```

so that realised gains are counted as profit rather than as cash flows out of the investment.

### Unrealised gains

Unrealised gains - on the units you still hold - are not recorded in the journal
(see [Gains](#gains)); hledger calculates them from [market prices](#p-directive) when asked.
Adding some month-end prices to the journal above:

```journal
P 2026-01-31 AAPL $55
P 2026-02-28 AAPL $65
P 2026-03-31 AAPL $80
```

`holdings` shows the unrealised gain (UGain) next to the realised gain (RGain),
per commodity or per lot (`--lots`), as of today or some other date (`-e`).

[`balance --gain`](#calculation-mode) shows the unrealised gain per account: the current value of the units held,
minus what they cost. Like `-V`, it uses the market price at the end of the report period
(today, unless you specify `-e` or a period):

```cli
$ hledger bal assets:stocks --gain
                $350  assets:stocks
--------------------
                $350  
```

That is: 15 AAPL are held, which cost $850 and are worth $1200 at $80.
`--lots` breaks it down by lot:

```cli
$ hledger bal assets:stocks --gain --lots -N
                $150  assets:stocks:{2026-01-15, $50}
                $200  assets:stocks:{2026-02-01, $60}
```

With a report interval, `-H` shows the unrealised gain as of each period end,
and without `-H`, how much it changed during each period:

```cli
$ hledger bal assets:stocks --gain -M -H
Historical gain in 2026Q1, valued at period ends:

               || 2026-01-31  2026-02-28  2026-03-31 
===============++====================================
 assets:stocks ||        $50        $200        $350 
---------------++------------------------------------
               ||        $50        $200        $350 
```

(This is not the same as `--valuechange`, which shows how much an account's value changed in each period,
from price movements and from buying and selling.)

`--gain` needs a market price for the units; where none is found, the units are shown unconverted,
alongside the negated cost.
Realised and unrealised gains don't overlap: the gain on units sold is realised, the gain on units held is unrealised,
and together they are the total gain on the investment so far (here, $100 + $350).

A valued balance sheet with equity (`bse -V`) shows the unrealised gain as a row in Equity,
so that it balances as it would at cost (see [balancesheetequity](#balancesheetequity)).

## Lot details

Some finer points, for reference.

### Lot labels

Internally, each lot is identified by its cost basis date plus an optional label.
Lots of a commodity acquired on the same date (even in different accounts) must have unique labels to help identify them.
If you don't provide these, hledger adds sequential labels automatically (`"0001"`, `"0002"`, ..).
`print -x` shows these on the acquiring postings, as well as on later postings referring to those lots.
Labels are used for sorting, so if you write your own, make them sortable.

Automatic labels depend on which transactions hledger reads, so the same lot can get a different label when files are combined
(eg yearly files with closing and opening balances).
If a lot needs a stable label, eg an acquisition dated to an earlier purchase's date after a split or demerger, write your own.
Use a descriptive label, eg `"demerger"`, not numbers like `"0001"`, which can clash with automatic labels.
(More detail: [SPEC-lots](/SPEC-lots.html#lot-ids).)

### Cost basis precision

An inferred cost basis can be a non-terminating decimal (eg `3 ABC @@ $10` gives a $10/3 unit cost).
hledger keeps such costs at high precision internally and calculates gains from the unrounded value,
but in lot names it displays at most 8 decimal digits, or more if the cost commodity's declared display style has more.
Two consequences:
when lots are carried into a new file as text (eg with `close --lots`), only the displayed digits survive,
so if you track commodities needing finer cost precision, declare a wider display style for the cost commodity up front;
and changing a commodity's display precision can change how lot names render,
so lot selectors written with the old rendering will need updating (see [Troubleshooting lots](#troubleshooting-lots)).
Selectors using just the date (and label) don't embed a cost, and are unaffected.
(More detail: [SPEC-lots](/SPEC-lots.html#cost-basis-precision).)

### Lot postings and balance assertions

See also [Assertions and lot subaccounts](#assertions-and-lot-subaccounts) above.

On a dispose or transfer posting without an explicit lot subaccount, a [balance assertion](#balance-assertions)
always refers to the parent account's balance. So if lot subaccounts are added with `--lots`, the assertion is not affected.

By contrast, in a journal entry where the lot subaccounts are recorded explicitly, a balance assertion
refers to the lot subaccount's balance.

This means that `hledger print --lots`, if it adds explicit lot subaccounts to a journal entry,
could potentially change the meaning of balance assertions, breaking them. To avoid this, in such cases it will move
the balance assertion to a new zero-amount posting to the parent account (and make sure it's subaccount-inclusive).
(So eg `hledger -f- print --lots -x | hledger -f- check assertions` will still pass.)

## Troubleshooting lots

hledger analyses lot entries carefully, but it won't understand every possible shape.
When it reports a lot-related error, or a report looks wrong:

- `hledger print -a` shows how each entry was read:
  the inferred cost basis, lot subaccounts and gain posting, and each posting's classification
  (`ptype: acquire`, `dispose`, `transfer-from`, `transfer-to` or `gain`).
  If an entry was misread, rewrite it more explicitly, eg by adding a cost basis annotation, or a transacted cost.
- "no lots matching ..." means a lot selector matched nothing in that account; the error lists the account's actual lots.
  Common causes: the lot is in another account, or a cost-only selector no longer matches the displayed cost
  (see [Cost basis precision](#cost-basis-precision); date selectors avoid this).
- A disposal written without a selling price, with the other amount left implicit, is silently read as a transfer.
  Add the price.
- "realised gain amount is wrong" means a written gain posting doesn't match the calculated gain;
  the error shows both amounts. Check which lots were selected (`print -a`) and the amounts.
  If they differ only by rounding, write more decimal places, or omit the amount.
- "cost basis ... differs from its transacted cost" means an acquisition wrote both a `{}` basis and an `@` cost which don't agree.
  Write just one of them, or see [Basis and transacted cost must agree](#basis-and-transacted-cost-must-agree) for other fixes.
- "no ... lots available for disposal" means a sale from an account holding none of the commodity.
  If it is a short sale, record it in a liability account (see [Short positions](#short-positions)).
  If the purchases were written with just an `@` cost (common in Ledger journals), they did not create lots;
  declare the commodity [lotful](#lotful-commodities).
- For more detail, `--debug=5` (eg `hledger check --debug=5`) traces lot processing step by step.
  It's verbose, and mostly useful for advanced troubleshooting or bug reports.
- To silence lot processing while fixing other problems, use `-I` or `--ignore-lots`.


# Generating data

hledger can enrich the data provided to it, or generate new data, in a number of ways.
Mostly, this is done only if you request it:

- Missing amounts, costs, cost basis, and capital gain amounts are inferred automatically when possible.
- Lot subaccounts are also inferred (invisibly by default; `--lots` makes them visible in reports).
- The `--infer-equity` flag infers missing conversion equity postings from @/@@ costs.
- The `--infer-costs` flag infers missing costs from conversion equity postings.
- The `--infer-market-prices` flag infers `P` price directives from costs.
- The `--auto` flag adds extra postings to transactions matched by [auto posting rules](#auto-postings).
- The `--forecast` option generates transactions from [periodic transaction rules](#periodic-transactions).
- The `balance --budget` report infers budget goals from periodic transaction rules.
- Commands like `close`, `rewrite`, and `hledger-interest` generate transactions or postings.
- CSV data is converted to transactions by applying CSV conversion rules.. etc.

Such generated data is temporary, existing only at report time.
You can convert it to permanent recorded data by, eg, capturing the output of `hledger print` and saving it in your journal file.
This can sometimes be useful as a data entry aid.

If you are curious what data is being generated and why, run `hledger print -a` (equivalent to `--explicit --lots --verbose-tags`).
`-x/--explicit` shows inferred amounts and conversion prices, 
`--lots` shows lot subaccounts and lot-specific postings,
and `--verbose-tags` shows the hidden tags which hledger uses for analysing transactions .

# Forecasting

Forecasting, or speculative future reporting, can be useful for estimating future balances, or for exploring different future scenarios.

The simplest and most flexible way to do it with hledger is to manually record a bunch of future-dated transactions. You could keep these in a separate `future.journal` and include that with `-f` only when you want to see them.

## --forecast
There is another way: with the `--forecast` option, hledger can generate temporary "forecast transactions" for reporting purposes, according to [periodic transaction rules](#periodic-transactions) defined in the journal. 
Each rule can generate multiple recurring transactions, so by changing one rule you can change many forecasted transactions.

Forecast transactions usually start after ordinary transactions end. By default, they begin after your latest-dated ordinary transaction, or today, whichever is later, and they end six months from today. (The exact rules are a little more complicated, and are given below.)

This is the "forecast period", which need not be the same as the [report period](#report-period). 
You can override it - eg to forecast farther into the future, or to force forecast transactions to overlap your ordinary transactions - by giving the --forecast option a [period expression](#period-expressions) argument, like `--forecast=..2099` or `--forecast=2023-02-15..`. Note that the `=` is required.

## Inspecting forecast transactions

`print` is the best command for inspecting and troubleshooting forecast transactions. Eg:
```journal
~ monthly from 2022-12-20    rent
    assets:bank:checking
    expenses:rent           $1000
```
```cli
$ hledger print --forecast --today=2023/4/21
2023-05-20 rent
    ; generated-transaction: ~ monthly from 2022-12-20
    assets:bank:checking
    expenses:rent                  $1000

2023-06-20 rent
    ; generated-transaction: ~ monthly from 2022-12-20
    assets:bank:checking
    expenses:rent                  $1000

2023-07-20 rent
    ; generated-transaction: ~ monthly from 2022-12-20
    assets:bank:checking
    expenses:rent                  $1000

2023-08-20 rent
    ; generated-transaction: ~ monthly from 2022-12-20
    assets:bank:checking
    expenses:rent                  $1000

2023-09-20 rent
    ; generated-transaction: ~ monthly from 2022-12-20
    assets:bank:checking
    expenses:rent                  $1000
```

Here there are no ordinary transactions, so the forecasted transactions begin on the first occurrence after today's date.
(You won't normally use `--today`; it's just to make these examples reproducible.)

## Forecast reports

Forecast transactions affect all reports, as you would expect. Eg:

```cli
$ hledger areg rent --forecast --today=2023/4/21
Transactions in expenses:rent and subaccounts:
2023-05-20 rent                 as:ba:checking               $1000         $1000
2023-06-20 rent                 as:ba:checking               $1000         $2000
2023-07-20 rent                 as:ba:checking               $1000         $3000
2023-08-20 rent                 as:ba:checking               $1000         $4000
2023-09-20 rent                 as:ba:checking               $1000         $5000
```

```cli
$ hledger bal -M expenses --forecast --today=2023/4/21
Balance changes in 2023-05-01..2023-09-30:

               ||   May    Jun    Jul    Aug    Sep 
===============++===================================
 expenses:rent || $1000  $1000  $1000  $1000  $1000 
---------------++-----------------------------------
               || $1000  $1000  $1000  $1000  $1000 
```

## Forecast tags

Forecast transactions generated by --forecast have a hidden tag, `_generated-transaction`. 
So if you ever need to match forecast transactions, you could use `tag:_generated-transaction` (or just `tag:generated`) in a query.

For troubleshooting, you can add the `--verbose-tags` flag. Then, visible `generated-transaction` tags will be added also,
so you can view them with the `print` command. Their value indicates which periodic rule was responsible.

## Forecast period, in detail

Forecast start/end dates are chosen so as to do something useful by default in almost all situations, while also being flexible. Here are (with luck) the exact rules, to help with troubleshooting:

The forecast period starts on:

- the later of
  - the start date in the periodic transaction rule
  - the start date in `--forecast`'s argument
- otherwise (if those are not available): the later of
  - the report start date specified with `-b`/`-p`/`date:`
  - the day after the latest ordinary transaction in the same file tree
- otherwise (if none of these are available): today.

When you read several file trees (with several `-f` options), each one's forecast is generated separately
(see [Combining file trees](#combining-file-trees)).
So a file containing only periodic transaction rules, read alongside a file of ordinary transactions,
will forecast from today, not from the other file's latest transaction.
To forecast from the latest ordinary transaction, read both files in one file tree,
using a parent file which [includes](#include-directive) them;
or set the start date explicitly with `--forecast=START..`.

The forecast period ends on:

- the earlier of
  - the end date in the periodic transaction rule
  - the end date in `--forecast`'s argument
- otherwise: the report end date specified with `-e`/`-p`/`date:`
- otherwise: 180 days (~6 months) from today.

## Forecast troubleshooting

When --forecast is not doing what you expect, one of these tips should help:

- Remember to use the `--forecast` option.
- Remember to have at least one periodic transaction rule in your journal. 
- Test with `print --forecast`.
- Check for typos or too-restrictive start/end dates in your periodic transaction rule.
- Leave at least 2 spaces between the rule's period expression and description fields.
- Check for future-dated ordinary transactions suppressing forecasted transactions.
- Try setting explicit report start and/or end dates with `-b`, `-e`, `-p` or `date:`
- Try adding the `-E` flag to encourage display of empty periods/zero transactions.
- Try setting explicit forecast start and/or end dates with `--forecast=START..END`
- Consult [Forecast period, in detail](#forecast-period-in-detail), above.
- Check inside the engine: add `--debug=2` (eg).

# Budgeting

With the balance command's [`--budget` report](#budget-report),
each periodic transaction rule generates recurring budget goals in specified accounts,
and goals and actual performance can be compared.
See the balance command's doc below.

You can generate budget goals and forecast transactions at the same time, from the same or different periodic transaction rules: `hledger bal -M --budget --forecast ...`

See also: [Budgeting](/budgeting.html) on hledger.org.

# Posting types

hledger detects and tags certain kinds of postings, to help it understand complex transactions.
Here is quick overview of the posting detection rules.

By default, these [tags](#tags-1) are hidden (with a `_` prefix), so they can be queried but they won't appear in `print` output.
To also add visible tags, for troubleshooting, use `print`'s `--verbose-tags` or `-a/--all` flags.

| Tag                   | Detected pattern                                                                                                                                                         | Effect                                                                                                |
|-----------------------|--------------------------------------------------------------------------------------------------------------------------------------------------------------------------|-------------------------------------------------------------------------------------------------------|
| `conversion-posting`  | A pair of adjacent, single-commodity, costless postings to `Conversion`-type accounts, with a nearby corresponding costful or potentially corresponding costless posting | Helps transaction balancer infer costs or avoid redundancy in commodity conversions                   |
| `cost-posting`        | A costful posting whose amount and transacted cost correspond to a conversion postings pair; or a costless posting matching one of the pair                              | Helps transaction balancer infer costs or avoid redundancy in commodity conversions                   |
| `generated-posting`   | Postings generated at runtime                                                                                                                                            | Helps users understand or find postings added at runtime by hledger                                   |
| `ptype:acquire`       | Positive postings with [lot annotations](#cost-basis-annotations), or in a lotful commodity, with no matching counterposting (negative, in a liability account: a [short position](#short-positions)) | Creates a new lot                                                                                     |
| `ptype:dispose`       | Negative postings with lot annotations, or in a lotful commodity, with no matching counterposting (positive, in a liability account: covering a short position)       | Selects and reduces existing lots                                                                     |
| `ptype:transfer-from` | The negative posting of a pair of counterpostings, at least one with lot annotation or a lotful commodity; or a negative lot posting with an equity counterpart (equity transfer) | Moves lots between accounts, preserving cost basis                                                    |
| `ptype:transfer-to`   | The positive posting of a transfer pair; or a positive lot posting with an equity counterpart (equity transfer, e.g. opening balances)                                   | As above                                                                                              |
| `atcost-disposal`     | The dispose postings, and the receiving non-asset postings, of an in-kind disposal without a price (a fee, gift..) | Prices them at cost basis, so the entry balances at cost with no gain                                 |
| `ptype:gain`          | In a disposal: a user-written posting to a `Gain`-type account (or, failing that, a non-asset/liability/equity posting without which the entry balances); or the realised-gain posting hledger generates | Records the realised capital gain/loss; set aside by the transaction balancer, so the disposal balances at cost basis |

# PART 5: MORE ABOUT THE COMMAND LINE

# Output

## Output destination

hledger commands send their output to the terminal by default.
You can of course redirect this, eg into a file, using standard shell syntax:
```cli
$ hledger print > foo.txt
```

Some commands (print, register, stats, the balance commands) also
provide the `-o`/`--output-file` option, which does the same thing
without needing the shell. Eg:
```cli
$ hledger print -o foo.txt
$ hledger print -o -        # write to stdout (the default)
```

These commands (except stats) also provide `--view`, which writes the output to a file
and opens it in your system's default viewer for that kind of file, eg a web browser for HTML.
The file is the one given by `-o`, or else `view.FMT` in hledger's cache directory
(`$XDG_CACHE_HOME/hledger/` or `~/.cache/hledger/`, or `%LOCALAPPDATA%\hledger\` on Windows),
replaced each time, and readable only by you (on unix systems).
hledger shows the file's path; if the report is sensitive, you can delete the file when you're done with it,
or use `-o` to save it somewhere else.
The output format is HTML unless you choose another, with `-O` or the `-o` file's extension. Eg:
```cli
$ hledger is -M --chart --view      # see an income statement chart and table in a web browser
$ hledger reg -O csv --view         # or a register in a spreadsheet
```
To view several reports at once, on one page, use [`run`](#run) with `--view`:
```cli
$ hledger run --view -- is -M --chart -- bs -Q --chart -- reg expenses -p thismonth
```

## Output format

Some commands offer other kinds of output, not just text on the terminal.
Here are those commands and the formats currently supported:

|  command           | txt | journal | html | csv/tsv | fods | ledger | beancount | sql | json | svg |
|--------------------|-----|---------|------|---------|------|--------|-----------|-----|------|-----|
| aregister          | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| balance            | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| balancesheet       | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| balancesheetequity | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| cashflow           | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| holdings           | Y   |         | Y    | Y       | Y    |        |           |     | Y    |     |
| incomestatement    | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |
| print              |     | Y       | Y    | Y       | Y    | Y      | Y         | Y   | Y    |     |
| register           | Y   |         | Y    | Y       | Y    |        |           |     | Y    | Y   |

<!--
| accounts              |     |     |      |      |     |
| activity              |     |     |      |      |     |
| add                   |     |     |      |      |     |
| check                 |     |     |      |      |     |

| check-tagfiles        |     |     |      |      |     |
| close                 |     |     |      |      |     |
| codes                 |     |     |      |      |     |
| commodities           |     |     |      |      |     |
| descriptions          |     |     |      |      |     |
| diff                  |     |     |      |      |     |
| files                 |     |     |      |      |     |
| iadd                  |     |     |      |      |     |
| import                |     |     |      |      |     |
| init                  |     |     |      |      |     |
| interest              |     |     |      |      |     |
| notes                 |     |     |      |      |     |
| payees                |     |     |      |      |     |
| prices                |     |     |      |      |     |
| rewrite               |     |     |      |      |     |
| roi                   |     |     |      |      |     |
| setup                 |     |     |      |      |     |
| stats                 |     |     |      |      |     |
| stockquotes           |     |     |      |      |     |
| tags                  |     |     |      |      |     |
| test                  |     |     |      |      |     |
-->

You can also see which output formats a command supports by running
`hledger CMD -h` and looking for the `-O`/`--output-format=FMT` option,

You can select the output format by using that option:
```cli
$ hledger print -O csv    # print CSV to standard output
```

or by choosing a suitable filename extension with the `-o`/`--output-file=FILE.FMT` option:
```cli
$ hledger balancesheet -o foo.csv    # write CSV to foo.csv
```

The `-O` option can be combined with `-o` to override the file extension if needed:
```cli
$ hledger balancesheet -o foo.txt -O csv    # write CSV to foo.txt
```

Here are some notes about the various output formats.

### Text output

This is the default: human readable, plain text report output, suitable for viewing with a monospace font in a terminal.
If your data contains unicode or wide characters, you'll need a terminal and font that render those correctly.
(This can be challenging on MS Windows.)

Some reports (`register`, `aregister`) will normally use the full window width.
If this isn't working or you want to override it, you can use the `-w`/`--width` option.

Balance reports (`balance`, `balancesheet`, `incomestatement`...) use whatever width they need.
Multi-period multi-currency reports can often be wider than the window. Besides using a pager,
helpful techniques for this situation include
`--layout=bare`, `-X COMM`, `cur:`, `--transpose`, `--tree`, `--depth`, `--drop`, switching to html output, etc.

The display style of amounts (symbol placement, decimal and digit group marks, number of decimal digits)
is inferred per commodity, and can be overridden with `-c/--commodity-style`;
see [Amount formatting](#amount-formatting).

#### Box-drawing characters

hledger draws simple table borders by default, to minimise the risk of display problems
caused by a terminal/font not supporting box-drawing characters.

But your terminal and font probably do support them, so we recommend
using the `--pretty` flag to show prettier tables in the terminal.
This is a good flag to add to your hledger config file.

#### Colour

hledger tries to automatically detect ANSI colour and text styling support and use it when appropriate.
(Currently, it is used rather minimally: some reports show negative numbers in red, and help output uses bold text for emphasis.)
Colour is not used when the `TERM` environment variable is `dumb`, or `NO_COLOR` is set, or output is not going to a colour-capable terminal.

You can override this by setting the `NO_COLOR` environment variable to disable it,
or by using the `--color/--colour` option, perhaps in your config file,
with a `y`/`yes` or `n`/`no` value to force it on or off.

#### Paging

In unix-like environments, when displaying large output (in any output format) in the terminal,
hledger tries to use a pager when appropriate.
(You can disable this with the `--pager=no` option, perhaps in your config file.)

The pager shows one page of text at a time, and lets you scroll around to see more.
While it is active, usually `SPACE` shows the next page, `h` shows help, and `q` quits.
The home/end/page up/page down/cursor keys, and mouse scrolling, may also work.

hledger will use the pager specified by the `PAGER` environment variable, otherwise `less` if available, otherwise `more` if available.
(With one exception: `hledger help -p TOPIC` will always use `less`, so that it can scroll to the topic.)

The pager is expected to display hledger's ANSI colour and text styling.
If you see junk characters, you might need to configure your pager to handle ANSI codes.
Or you could disable colour as described above.

If you are using the [`less` pager](https://www.greenwoodsoftware.com/less/faq.html),
hledger tries to provide a consistently pleasant experience by running it with some extra options added to your `LESS` environment variable:

--chop-long-lines
--hilite-unread
--ignore-case
--no-init
--quit-if-one-screen
--shift=8
--squeeze-blank-lines
--use-backslash

and when colour output is enabled:

--RAW-CONTROL-CHARS

You can prevent this by setting your preferred options in the `HLEDGER_LESS` variable, which will be used instead of `LESS`.

### HTML output

HTML output has some default styling built in; eg, it prevents wrapping
within dates and individual commodity amounts.
It can be customised (or overridden) by an optional `hledger.css` file in the
same directory (there is a sample in the hledger repo).

With `--chart`, commands that can show charts show one (as inline SVG), with the text report collapsed below it
(see [Balance charts](#balance-charts)).

HTML output will be a HTML fragment, not a complete HTML document.
It has a newline after each table row, for readability.
Like other hledger output, for non-ascii characters it will use the system locale's text encoding
(see [Text encoding](#text-encoding)).

### CSV / TSV output

In CSV or TSV output, [digit group marks](#digit-group-marks) (such as thousands separators)
are disabled automatically.

### FODS output

[FODS] is the OpenDocument Spreadsheet format as plain XML, as read by LibreOffice and OpenOffice.
For those spreadsheet applications it is better than CSV.
It works across locales: decimal point or comma, and the character encoding is stored in the XML header, so non-ascii text is safe.
It supports fixed header rows and columns, cell types (string, number, date), styles (bold) and borders.
And it keeps number and currency separate, so amounts show their currency but remain numbers usable in formulas.
You can still extract CSV from FODS/ODS if needed, with utilities like `libreoffice --headless` or
[ods2csv](https://hackage.haskell.org/package/ods2csv).

ODS supports only the locale's thousands separator as a [digit group mark](#digit-group-marks),
so FODS output enables thousands separators if your commodity style has any digit groups.

[FODS]: https://en.wikipedia.org/wiki/OpenDocument

### Ledger output

This is a Ledger-specific journal format supported by the `print` command.
It is currently identical to hledger's default `print` output
except that cost basis annotations will use [Ledger's syntax](#ledger-cost-basis),
(`{COST} [DATE] (NOTE)`), not hledger's (`{DATE, "LABEL", COST}`).
With [`print --export`](#print-export-mode), directives and comments are also reproduced,
and directives which Ledger does not support are commented out.

### Beancount output

This is [Beancount's journal format][beancount journal], supported by the `print` command.
You can use this to export your hledger data to [Beancount], eg to use the [Fava] web app.

hledger will try to adjust your data to suit Beancount, automatically.
By default only transactions are converted; with [`print --export`](#print-export-mode),
the options and `commodity`, `open` and `price` directives Beancount needs are generated too,
and top-level comments are converted, so the output can be read by Beancount directly.
Be cautious and check the conversion until you are confident it is good.
If you plan to export to Beancount often, you may want to follow its [conventions], for a cleaner conversion:

- use Beancount-friendly account names
- use currency codes instead of currency symbols
- use cost notation instead of equity conversion postings
- avoid virtual postings, balance assignments, and secondary dates.

[conventions]: https://plaintextaccounting.org/#other-features

There is one big adjustment: for Beancount, the top level account names must be
`Assets`, `Liabilities`, `Equity`, `Income`, and/or `Expenses`.
A top level hledger account named `revenue` or `revenues` (case insensitive) will be converted to `Income`.
Any other top level account whose [account type](#account-types) is known (declared or inferred)
will have the corresponding Beancount top level account prepended; eg with `account bonds  ; type:A`,
`bonds:treasury` becomes `Assets:Bonds:Treasury`.
Otherwise, you should use `--alias` (see [`--alias` option](#--alias-option),
or this [hledger2beancount.conf](https://github.com/hledgerorg/hledger/blob/main/examples/hledger2beancount.conf) file).
<!-- (see also "hledger and Beancount" <https://hledger.org/beancount.html>). -->

Other adjustments hledger makes:

- **Account names:** aside from the top-level names, hledger makes valid
  [Beancount account names](https://beancount.github.io/docs/beancount_language_syntax.html#accounts)
  by capitalising each part, replacing spaces and underscores with `-`,
  replacing other unsupported characters with `C<HEXBYTES>`,
  prepending `A` to parts which don't begin with a letter or digit,
  and appending `:A` to account names which have only one part.

- **Commodity names:** hledger makes valid
  [Beancount commodity/currency names](https://beancount.github.io/docs/beancount_language_syntax.html#commodities-currencies),
  which must be 2-24 uppercase letters, digits, or `'`, `.`, `_`, `-`, beginning with a letter and ending with a letter or digit.
  Known currency symbols become [ISO 4217 currency codes](https://en.wikipedia.org/wiki/ISO_4217#Active_codes);
  otherwise letters are capitalised, spaces become `-`, other unsupported characters become `C<HEXBYTES>`,
  and `C` is prepended or appended if needed. One-letter symbols are doubled, and the no-symbol commodity becomes `CC`.
  (hledger tries to keep your commodities distinct, but collisions are possible with short symbols like
  `CC`, `C` and no-symbol, which are distinct in hledger but all become `CC` in Beancount.)

- **Balance assignments** are not supported by Beancount, so they are converted to explicit amounts.

- **Virtual postings** are not allowed by Beancount, so any [virtual postings](#virtual-postings) are omitted.

- **Tags** become [Beancount metadata](https://beancount.github.io/docs/beancount_language_syntax.html#metadata-1)
  (except tags whose name begins with `_`).
  Metadata names are adjusted to be Beancount-compatible: beginning with a lowercase letter,
  at least two characters long, with unsupported characters encoded; values use Beancount's string type.
  A tag repeated with multiple values (eg an account with both `type:Asset` and `type:Cash`)
  becomes one metadata entry with the values comma separated: `type: "Asset, Cash"`.

- **Costs:** Beancount doesn't allow [redundant costs and conversion postings](#combining-costs-and-equity-conversion-postings) as hledger does;
  if you have any, the conversion postings are omitted.
  Currently at most one cost + conversion postings group per transaction is supported.

- **Directives:** with `print --export`, hledger generates a `commodity` directive for each declared commodity,
  and an `open` directive for each declared or used account, dated on the account's earliest posting
  (or the earliest transaction date). Account and commodity tags become metadata on these directives,
  and an account's `lots:` tag becomes its Beancount booking method.
  Other hledger directives have no Beancount equivalent and are dropped.

- **Tolerance:** with `print --export`, a sample `inferred_tolerance_default` option is provided, commented out.
  If Beancount complains that transactions aren't balanced, this is an easy workaround.

- **Operating currency:** declaring one or more improves Beancount and Fava reports.
  With `print --export`, hledger declares each currency used in cost amounts as an operating currency.
  If needed, replace these with your own declaration, like `option "operating_currency" "USD"`.

[Beancount]: https://beancount.github.io
[beancount journal]: https://beancount.github.io/docs/beancount_language_syntax.html
[Beancount Query Language]: https://beancount.github.io/docs/beancount_query_language.html
[Fava]: https://beancount.github.io/fava/

### SQL output

SQL output is expected to work at least with SQLite, MySQL and Postgres.

The SQL statements are expected to be executed in the empty database.
If you already have tables created via SQL output of hledger,
you would probably want to either clear data from these
(via `delete` or `truncate` SQL statements) or `drop` the tables completely
before import; otherwise your postings would be duplicated.

For SQLite, it is more useful if you modify the generated `id` field
to be a PRIMARY KEY. Eg:
```
$ hledger print -O sql | sed 's/id serial/id INTEGER PRIMARY KEY AUTOINCREMENT NOT NULL/g' | ...
```

### JSON output

Our JSON is rather large and verbose, since it is a faithful representation of hledger's internal data types. 
To understand its structure, read the Haskell type definitions, which are mostly in
<https://github.com/hledgerorg/hledger/blob/main/hledger-lib/Hledger/Data/Types.hs>.
[hledger-web's OpenAPI specification][openapi.yaml] may also be relevant.

[openapi.yaml]: https://github.com/hledgerorg/hledger/blob/main/hledger-web/config/openapi.yaml

hledger stores numbers with sometimes up to 255 significant digits.
This is too many digits for most JSON consumers,
so in JSON output we round numbers to at most 10 decimal places.
(We don't limit the number of integer digits.)
Related: [#1195](https://github.com/hledgerorg/hledger/issues/1195)

### SVG output

SVG output shows a chart of the report, rather than the report's table
(as the `--chart` flag does with text output; see [Balance charts](#balance-charts)).
It is a self-contained image file, viewable in web browsers and many image viewers.
It has a light and a dark colour scheme, chosen by the viewer's preference,
and tooltips showing each bar's or point's values.
Currently the `aregister`, `balance`, `balancesheet`, `balancesheetequity`, `cashflow`, `incomestatement` and `register` commands can produce it. Eg:
```cli
$ hledger bal -M expenses -o expenses.svg
```

## Debug output

We intend hledger to be relatively easy to troubleshoot, introspect and develop.
You can add `--debug[=N]` to any hledger command line to see additional debug output.
N ranges from 1 (least output, the default) to 9 (maximum output).
Typically you would start with 1 and increase until you are seeing enough.
At level 1 or higher, the output includes timing lines, showing the run time and memory allocation
of each phase of hledger's work: reading and parsing data, each stage of journal finalising, and running the command.
These can show where the time goes when processing a large journal.
Debug output goes to stderr, and is not affected by `-o/--output-file` (unless you redirect stderr to stdout, eg: `2>&1`).
It will be interleaved with normal output, which can help reveal when parts of the code are evaluated.
To capture debug output in a log file instead, you can usually redirect stderr, eg:
```cli
hledger bal --debug=3 2>hledger.log
```
(This option doesn't work in a config file yet.)

## Built-in tests

hledger's unit tests are built in to the executable,
and `--test` runs them, printing the results and exiting with a non-zero code if any fail.
`--test=PATTERN` runs just the tests whose names contain PATTERN
(it can also be a [tasty pattern](https://github.com/UnkindPartition/tasty#patterns)).
Eg:
```cli
$ hledger --test               # run all unit tests
$ hledger --test=balance       # run tests with "balance" in their name
```
This can be a sanity check of an unusual hledger build;
failures are unlikely, but if you see one, please report it as a bug.
(hledger-web also has a `--test` flag, which runs its own tests.)

# Charts

hledger can show many reports as a chart: add `--chart` to a
`balance`, `balancesheet`, `balancesheetequity`, `cashflow`, `incomestatement`, `aregister`, `register` or `holdings` report.
(The `activity` command always shows one.)
A suitable kind of chart is chosen for the report: eg stacked bars per period for balance changes,
lines for balances over time, or a bar per account for a single period.
In the terminal the chart is drawn with text characters, filling the terminal's width (or the width set by `-w`):

```cli
$ hledger bal -Q expenses income --chart -w 50
Balance changes in 2008:

░ expenses:food  ▒ expenses:supplies
█ income:gifts  ▓ income:salary

2008Q1  $-1  ▓▓▓▓▓▓▓▓▓▓▓▓│
2008Q2   $1  ████████████│░░░░░░░░░░░░▒▒▒▒▒▒▒▒▒▒▒▒
2008Q3    0              │
2008Q4    0              │
```

With [SVG output](#svg-output) (eg `-o chart.svg`) it is a graphical chart;
with [HTML output](#html-output) it is shown with the report's table collapsed below it;
and with CSV, TSV or JSON output you get the chart's data.
To see a graphical chart quickly, add [`--view`](#output-destination), eg `hledger is -M --chart --view`.
`--chart` also accepts a chart kind, `net` (to draw the net total, which charts leave out by default), and a fixed scale, eg to compare charts.
For the details, see [Balance charts](#balance-charts), [aregister](#aregister), [Register charts](#register-charts) and [Holdings charts](#holdings-charts).

# Command line tips

Here are some tips for using hledger at the command line;
feel free to skip these until you need them.

## Special characters

In commands you type at the command line,
certain characters have special meaning and sometimes need to be "escaped" or "quoted",
by prefixing backslashes or enclosing in quotes.

If you are able to minimise the use of special characters in your data, you won't have to deal with this as much.
For example, you could use hyphen `-` or underscore `_` instead of spaces in account names, 
and you could use the `USD` currency code instead of the `$` currency symbol in amounts.

But if you prefer to use spaced account names and `$`, it's fine.
Just be aware of this topic so you can check this doc when needed.
(These examples are mostly tested on unix; some details might need to be adapted if you're on Windows.)

### Escaping shell special characters

These are some characters which may have special meaning to your shell (the program which interprets command lines):

- SPACE, `<`, `>`, `(`, `)`, `|`, `\`, `%`
- `$` if followed by a word character

So for example, to match an account name containing spaces, like "credit card", don't write:
```cli
$ hledger register credit card
```

Instead, enclose the name in single quotes:
```cli
$ hledger register 'credit card'
```

On unix or in Windows powershell, if you use double quotes your shell will silently treat `$` as variable interpolation.
So you should probably avoid double quotes, unless you want that behaviour, eg in a script:
```cli
$ hledger register "assets:$SOMEACCT"
```

But in an older Windows CMD.EXE window, you must use double quotes:
```cli
C:\Users\Me> hledger register "credit card"
```

On unix or in Windows powershell, as an alternative to quotes you can write a backslash before each special character:
```cli
$ hledger register credit\ card
```

Finally, since hledger's query arguments are [regular expressions] (described below),
you could also fill that gap with `.` which matches any character:
```cli
$ hledger register credit.card
```


### Escaping regular expression special characters

Some characters also have special meaning in [regular expressions], which hledger's arguments often are. Those include:

- `.`, `^`, `$`, `[`, `]`, `(`, `)`, `|`, `\`

To escape one of these, write `\` before it.
But note this is in addition to the shell escaping above.
So for characters which are special to both shell and regular expressions, like `\` and `$`, you will sometimes need two levels of escaping.

For example, a balance report that uses a `cur:` query restricting it to just the $ currency, should be written like this:
```cli
$ hledger balance cur:\\$
```
Explanation:

1. Add a backslash `\` before the dollar sign `$` to protect it from regular expressions (so it will be matched literally with no special meaning).
2. Add another backslash before that backslash, to protect it from the shell (so the shell won't consume it).
3. `$` doesn't need to be protected from the shell in this case, because it's not followed by a word character; but it would be harmless to do so.

But here's another way to write that, which tends to be easier:
add backslashes to escape from regular expressions, then enclose with quotes to escape from the shell:
```cli
$ hledger balance cur:'\$'
```

### Escaping in other situations

hledger options and arguments are sometimes used in places other than the command line, where the escaping/quoting rules are different.
For example, backslash-quoting may not be available.
Here's a quick reference:

|                               ||
|:------------------------------|:--------------------------------------------------------------------------------------------
| In unix shell                 | Use single quotes and/or backslash (or double quotes for variable interpolation)
| In Windows `powershell`       | Use single quotes (or double quotes for variable interpolation)
| In Windows `cmd`              | Use double quotes
| In hledger-ui's filter prompt | Use single or double quotes
| In hledger-web's search form  | Use single or double quotes
| In an [argument file]         | Don't use spaces, don't shell-escape, do regex-escape, write one argument/option per line
| In a [config file]            | Use single or double quotes, enclosing all or part of an argument <br>(`'desc:a b'` or `desc:'a b'`, as in the unix shell)
| In `repl` or a `run` script   | Use single or double quotes, enclosing all or part of an argument
| In `ghci` (the Haskell REPL)  | Use double quotes, and enclose the whole argument

[argument file]: #argument-files
[config file]: #config-files

### Wildcards

On unix, the shell expands wildcards like `*.csv` into matching file names before hledger sees them.
(So quote query arguments containing `*`, `?` or `[`, in case they match some files.)
Windows CMD and PowerShell don't do that; they pass wildcards to the program.

So hledger expands glob patterns itself in some places:
the [import](#import) command's file arguments (all matched files),
`-f` and `LEDGER_FILE` (the first matched file only),
and the [`include`](#include-directive) directive and CSV [`source`](#source) rule.

To read several files with `-f` on Windows, list them (`-f a.journal -f b.journal`),
or [include](#include-directive) them from one file.

## Unicode characters

hledger is expected to handle non-ascii characters correctly:

- they should be parsed correctly in input files and on the command
line, by all hledger tools (add, iadd, hledger-web's search/add/edit
forms, etc.)

- they should be displayed correctly by all hledger tools,
  and on-screen alignment should be preserved.

This requires a well-configured environment. Here are some tips:

- A system locale must be configured, which can decode the characters being used.
  This is essential - see [Text encoding](#text-encoding)
  and [Install: Text encoding](install.md#text-encoding).

- Your terminal software (eg Terminal.app, iTerm, CMD.exe, xterm..)  must support unicode.
  On Windows, you may need to use Windows Terminal.

- The terminal must be using a font which includes the required unicode glyphs.

- The terminal should be configured to display wide characters as double width (for report alignment).

- On Windows, for best results you should run hledger in the same kind of environment in which it was built.
  Eg hledger built in the standard CMD.EXE environment (like the binaries on our download page)
  might show display problems when run in a cygwin or msys terminal, and vice versa.
  (See eg [#961](https://github.com/hledgerorg/hledger/issues/961#issuecomment-471229644)).

## Regular expressions

A [regular expression](https://en.wikipedia.org/wiki/regular_expression) (regexp)
is a small piece of text where certain characters
(like `.`, `^`, `$`, `+`, `*`, `()`, `|`, `[]`, `\`) have special meanings,
forming a tiny language for matching text precisely - very useful in hledger and elsewhere. 
To learn all about them, visit [regular-expressions.info](https://www.regular-expressions.info).

hledger supports regexps whenever you are entering a pattern to match something, eg in
[query arguments](#queries), 
[account aliases](#regex-aliases),
[CSV if rules](#if),
hledger-web's search form,
hledger-ui's `/` search,
etc.
You may need to wrap them in quotes, especially at the command line (see [Special characters](#special-characters) above).
Here are some examples:

Account name queries (quoted for command line use):
```
Regular expression:  Matches:
-------------------  ------------------------------------------------------------
bank                 assets:bank, assets:bank:savings, expenses:art:banksy, ...
:bank                assets:bank:savings, expenses:art:banksy
:bank:               assets:bank:savings
'^bank'              none of those ( ^ matches beginning of text )
'bank$'              assets:bank   ( $ matches end of text )
'big \$ bank'        big $ bank    ( \ disables following character's special meaning )
'\bbank\b'           assets:bank, assets:bank:savings  ( \b matches word boundaries )
'(sav|check)ing'     saving or checking  ( (|) matches either alternative )
'saving|checking'    saving or checking  ( outer parentheses are not needed )
'savings?'           saving or savings   ( ? matches 0 or 1 of the preceding thing )
'my +bank'           my bank, my  bank, ... ( + matches 1 or more of the preceding thing )
'my *bank'           mybank, my bank, my  bank, ... ( * matches 0 or more of the preceding thing )
'b.nk'               bank, bonk, b nk, ... ( . matches any character )
```

Some other queries:
```
desc:'amazon|amzn|audible'  Amazon transactions
cur:EUR              amounts with commodity symbol EUR
cur:\\$              amounts with commodity symbol $
cur:....?            amounts with 3- or 4-character symbols
tag:.=202[1-3]       things with any tag whose value contains 2021, 2022 or 2023
```

Account name aliases: accept `.` instead of `:` as account separator:
```
alias /\./=:         replaces all periods in account names with colons
```

Show multiple top-level accounts combined as one:
```
--alias='/^[^:]+/=combined'  ( [^:] matches any character other than : )
```

Show accounts with the second-level part removed:
```
--alias '/^([^:]+):[^:]+/ = \1'
                     match a top-level account and a second-level account
                     and replace those with just the top-level account
                     ( \1 in the replacement text means "whatever was matched
                     by the first parenthesised part of the regexp"
```

CSV rules: match CSV records containing dining-related MCC codes:
```
if \?MCC581[124]
```

Match CSV records with a specific amount around the end/start of month:
```
if %amount \b3\.99
&  %date   (29|30|31|01|02|03)$
```

### hledger's regular expressions

hledger's regular expressions come from the
[regex-tdfa](http://hackage.haskell.org/package/regex-tdfa/docs/Text-Regex-TDFA.html)
library. 
If they're not doing what you expect, it's important to know exactly what they support:

1. they are case insensitive
2. they are infix matching (they do not need to match the entire thing being matched)
3. they are [POSIX ERE] (extended regular expressions)
4. they also support [GNU word boundaries] (`\b`, `\B`, `\<`, `\>`)
5. [backreferences] are supported when doing text replacement in [account
   aliases](#regex-aliases) or [CSV rules](#csv), where [backreferences]
   can be used in the replacement string to reference [capturing groups] in the
   search regexp. Otherwise, if you write `\1`, it will match the digit `1`.
6. they do not support [lazy quantifiers] (`*?`), [mode modifiers] (`(?s)`), character classes (`\w`, `\d`), or anything else not mentioned above.
7. they may not (I'm guessing not) properly support right-to-left or bidirectional text.

[POSIX ERE]: http://www.regular-expressions.info/posix.html#ere
[backreferences]: https://www.regular-expressions.info/backref.html
[capturing groups]: http://www.regular-expressions.info/refcapture.html
[lazy quantifiers]: http://www.regular-expressions.info/repeat.html#lazy
[mode modifiers]: http://www.regular-expressions.info/modifiers.html
[GNU word boundaries]: http://www.regular-expressions.info/wordboundaries.html

Some things to note:

- In the `alias` directive and `--alias` option, regular expressions
must be enclosed in forward slashes (`/REGEX/`). Elsewhere in hledger,
these are not required.

- In queries, to match a regular expression metacharacter like `$`
as a literal character, prepend a backslash. Eg to search for amounts with the
dollar sign in hledger-web, write `cur:\$`.

- On the command line, some metacharacters like `$` have a special
meaning to the shell and so must be escaped at least once more.
See [Special characters](#special-characters).

## Argument files

You can save a set of command line options and arguments in a file,
and then use them by writing `@FILE.args` as a hledger command argument.
The `.args` file extension is conventional, but not required.
In an argument file,

- Each line can contain one argument, flag, or option.
- Blank lines or lines beginning with `#` are ignored.
- An option's flag and value should be joined by `=`.
- An option value or an argument may contain spaces. Don't use single or double quotes.
- And generally, use one less level of quoting/escaping than at the command line.
  Eg `cur:\$`, not `cur:\\$` as on the command line.

For example:
```text
# cash.args

assets:cash
assets:charles schwab:sweep
cur:\$
-c=$1.
```
```cli
$ hledger bal @cash.args
```

## Shell completions

If you use the bash, zsh or fish shells, you can optionally set up context-sensitive autocompletion for hledger command lines.
Try pressing `hledger<SPACE><TAB><TAB>` (should list all hledger commands)
or `hledger reg acct:<TAB><TAB>` (should list your top-level account names).
If completions aren't working, or for more details, see [Install > Shell completions](install.html#shell-completions).

# PART 6: COMMON TASKS

For a gentle, step by step introduction to hledger - installing, starting a journal,
recording transactions, and running the main reports - see
[hledger by example](https://hledger.org/hbe.html) on the website.
For a faster tour, see the [5 minute quick start](https://hledger.org/5-minute-quick-start.html).
Here are a few more tasks which aren't covered there.

# Setting LEDGER_FILE

hledger looks for your accounting data in a journal file, `$HOME/.hledger.journal` by default.
You can override this by setting the `LEDGER_FILE` environment variable
(see [Environment](#environment)), eg to `~/finance/main.journal`.
Here's how to do that on different systems:

## Set LEDGER_FILE on unix

It depends on your shell, but running these commands in the terminal will work for many people;
adapt if needed:
```cli
$ echo 'export LEDGER_FILE=~/finance/main.journal' >> ~/.profile
$ source ~/.profile
```

<!-- 
fish: 
set -Ux LEDGER_FILE ~/finance/main.journal
-->

When correctly configured:

- `env | grep LEDGER_FILE` will show your new setting
- and so should `hledger setup` and `hledger files`.

## Set LEDGER_FILE on mac

In a terminal window, follow the unix procedure above.

Note GUI applications started from the Dock or Spotlight, such as a GUI Emacs,
don't see variables set in your shell profile.
If needed, you can set the variable for them too, until the next reboot, with
`launchctl setenv LEDGER_FILE ~/finance/main.journal`
(then restart the application).

## Set LEDGER_FILE on Windows

It can be easier to create a default file at `C:\Users\USER\.hledger.journal`,
and have it [include](hledger.md#include-directive) your other files.
See [I'm on Windows, how do I keep my files in `AppData\Roaming` ?](faq.md#im-on-windows-how-do-i-keep-my-files-in-appdataroaming-)

Otherwise: using the gui is easiest:

1. In task bar, search for `environment variables`, and choose "Edit environment variables for your account".
2. Create or change a `LEDGER_FILE` setting in the User variables pane.
   A typical value would be `C:\Users\USER\finance\main.journal`.
3. Click OK to complete the change.
4. And open a new powershell window. (Existing windows won't see the change.)

Or at the command line, you can do it this way:

1. In a powershell window, run `[Environment]::SetEnvironmentVariable("LEDGER_FILE", "C:\User\USER\finance\main.journal", [System.EnvironmentVariableTarget]::User)`
2. And open a new powershell window. (Existing windows won't see the change.)

Other methods you may find online are often unreliable: they may not persist, may not affect the current window,
or may need administrator rights or a newer powershell.
If you still have trouble, see eg
[Setting Windows PowerShell environment variables](https://stackoverflow.com/questions/714877/setting-windows-powershell-environment-variables)
or [Adding path permanently to windows using powershell doesn't appear to work](https://stackoverflow.com/questions/69236623/adding-path-permanently-to-windows-using-powershell-doesnt-appear-to-work).

When correctly configured:

- in a new powershell window, `$env:LEDGER_FILE` will show your new setting
- and so should `hledger setup` and (once the file exists) `hledger files`.

# Reconciling

Periodically you should reconcile - compare your hledger-reported balances
against external sources of truth, like bank statements or your bank's website -
to be sure that your ledger accurately represents the real-world balances
(and, that the real-world institutions have not made a mistake!).
This gets easy and fast with (1) practice and (2) frequency.
If you do it daily, it can take 2-10 minutes.
If you let it pile up, expect it to take longer as you hunt down errors and discrepancies.

A typical workflow:

1. Reconcile cash.
   Count what's in your wallet.
   Compare with what hledger reports (`hledger bal cash`).
   If they are different, try to remember the missing transaction,
   or look for the error in the already-recorded transactions.
   A register report can be helpful (`hledger reg cash`).
   If you can't find the error, add an adjustment transaction.
   Eg if you have $105 in your wallet but hledger says $107, and can't explain the missing $2, it could be:
   ```journal
   2023-01-16 * adjust cash
       assets:cash    $-2 = $105
       expenses:misc
   ```

2. Reconcile checking.
   Log in to your bank's website.
   Compare today's (cleared) balance with hledger's cleared balance (`hledger bal checking -C`).
   If they are different, track down the error or record the missing transaction(s)
   or add an adjustment transaction, similar to the above.
   Unlike the cash case, you can usually compare the transaction history and running balance from your bank
   with the one reported by `hledger reg checking -C`.
   This will be easier if you generally record transaction dates
   quite similar to your bank's clearing dates.

3. Repeat for other asset/liability accounts.

Tip: an institution's numbers can be rounded differently in different places -
its website, its CSV or other exports, its emailed and paper statements.
Choose one as your reference (usually the official statement),
and aim to reproduce its numbers:
adjust hledger's display precision with `-c` or `--round` (see [Display rounding](#display-rounding)),
and record any small remaining differences with an adjustment transaction,
eg to an `expenses:rounding` account.

Tip: instead of the register command, use hledger-ui to see a
live-updating register while you edit the journal:
`hledger-ui --register checking -C`

After reconciling, it could be a good time to mark the reconciled
transactions' [status](#status) as "cleared and confirmed", if you want to track
that, by adding the `*` marker after the date.

If you're using version control, this can be a good time to commit:
```cli
$ git commit -m 'txns' 2023.journal
```

# Closing a journal file

At the end of the year, you may want to continue your journal in a new file,
so that old transactions don't slow down or clutter your reports,
and to help ensure the integrity of your accounting history.
See the [close command](#close).

If using version control, don't forget to `git add` the new file.

# hledger 1 and hledger 2

hledger 2 reads hledger 1 data,
and most hledger 1 journals work unchanged.
hledger 1 (1.52.x) continues to receive essential fixes,
and both can be installed side by side (eg by renaming the hledger 1 executable to `hledger1`).

To upgrade from hledger 1:

1. Back up your data files, or commit them to version control.
2. Run `hledger check` with hledger 2. If you import CSV, also run your usual import command with `--dry-run`.
3. Compare your usual reports with hledger 1's (eg `hledger1 bs` and `hledger bs`), and investigate any differences.

Things that can need attention include cost basis annotations like `{$50}`,
which hledger 1 ignored but hledger 2 uses to track lots,
and a few checks that are now stricter.
[Upgrading to hledger 2](https://hledger.org/upgrading.html) describes them all, with fixes,
and how to switch back, or keep data usable with both versions.

# BUGS

_reportbugs_

Some known issues and limitations:

hledger uses the system's text encoding when reading non-ascii text.
If no system encoding is configured, or if the data's encoding is different,
hledger will give an error.
(See [Text encoding](#text-encoding) and [Troubleshooting](#troubleshooting).)

On Microsoft Windows, depending what kind of terminal window you use,
non-ascii characters, ANSI text formatting, and/or the add command's TAB key, may not be fully supported.
(For best results, try a powershell window.)

When showing colour, hledger sometimes asks the terminal for its background colour,
to choose colours that suit it (for headings, and for charts in terminals advertising 24-bit colour).
Occasionally this can misbehave: a terminal that doesn't answer (eg some tmux setups) can delay the output by up to half a second;
over a slow connection, a late answer may appear as stray characters at your shell prompt;
on macOS, hledger can hang if its input is explicitly redirected from `/dev/tty`;
and hledger may be stopped if it is run in the background.
`--color=no` avoids these.

When processing large data files, hledger uses more memory than Ledger.
You can cap its memory use with GHC runtime system options, eg `hledger +RTS -M2G -RTS ...`
(if it needs more, it will stop with an error),
and see memory and garbage collection statistics with `+RTS -s -RTS`.
To use less memory at some cost in speed, add `+RTS -c -RTS` to use the compacting garbage collector;
on large journals this can reduce memory use by 20-40%, while running 40-60% slower.
(A RTS `-M` limit also enables this automatically, as memory use approaches the limit.)
To keep a typo (such as a mistyped year) from making hledger hang or use up all memory,
hledger limits how much it will generate, to one million of each of these:
report periods; multi-period balance report cells (accounts times periods);
transactions generated by `--forecast`; and days in a timeclock session.
Exceeding one is an error, which helps you find the mistyped date or narrow the report.
(Numbers in amounts are also limited, to exponents of one million, eg `1e1000000`.)

## Troubleshooting

Here are some common issues you might encounter when you run hledger,
and how to resolve them
(and remember also you can usually get quick [Support](support.md)):

**PATH issues: I get an error like "No command 'hledger' found"**\
Depending how you installed hledger, the executables may not be in your shell's PATH. 
Eg on unix systems, stack installs hledger in `~/.local/bin`
and cabal installs it in `~/.cabal/bin`.
You may need to add one of these directories to your shell's PATH,
and/or open a new terminal window.

**LEDGER_FILE issues: I configured LEDGER_FILE but hledger is not using it**\

- `LEDGER_FILE` should be a real environment variable, not just a shell variable.
  Eg on unix, the command `env | grep LEDGER_FILE` should show it.
  You may need to use `export` (see <https://stackoverflow.com/a/7411509>).
  On Windows, `$env:LEDGER_FILE` should show it.
- You may need to force your shell to see the new configuration.
  A simple way is to close your terminal window and open a new one.

**Text decoding issues: I get errors like "Illegal byte sequence" or "Invalid or incomplete multibyte or wide character" or "commitAndReleaseBuffer: invalid argument (invalid character)"**\
hledger usually needs its input to be decodable with the system locale's text encoding.
See [Text encoding](#text-encoding) and [Install: Text encoding](/install.md#text-encoding).

**COMPATIBILITY ISSUES: hledger gives an error with my Ledger file**\
Not all of Ledger's journal file syntax or feature set is supported.
See [hledger and Ledger](/ledger.md) for full details.


m4_dnl Some common markdown links.
m4_dnl These are also usable in hledger/Hledger/Cli/Commands/*.md.
m4_dnl Some are defined there also - don't remove, they are needed there for Shake cmddocs eg.
m4_dnl Duplicate definitions won't give warnings as long as the target is identical.
m4_dnl Be wary of pandoc/mdbook handling [shortcut] link syntax differently ?

[add-on commands]:     #add-on-commands
[balance assertions]:  #balance-assertions
[balancesheet]:        #balancesheet
[balancesheetequity]:  #balancesheetequity
[cashflow]:            #cashflow
[commands-list]:       #part-2-commands
[common tasks]:        #common-tasks
[csv]:                 #csv
[directives]:          #directives
[incomestatement]:     #incomestatement
[journal]:             #journal
[period expressions]:  #period-expressions
[queries]:             #queries
[regular expression]:  #regular-expressions
[regular expressions]: #regular-expressions
[strict mode]:         #strict-mode
[timeclock]:           #timeclock
[timedot]:             #timedot
[costs]:  #costs
[valuation]:           #valuation

m4_dnl Tips for editing hledger .m4.md docs.
m4_dnl
m4_dnl  .m4.md are hledger docs source files processed with m4 to generate markdown.
m4_dnl  Lines beginning with m4_dnl are comments.
m4_dnl  Words enclosed in underscores are macros, defined in doc/common.m4.
m4_dnl  Macro arguments are enclosed in ().
m4_dnl  Literal text macro arguments are enclosed in {{}}.
m4_dnl  "{{foo}}" in docs can be written as "{{{{foo}}}}".
m4_dnl  Macros can depend on command line flags, configured in Shake.hs.
m4_dnl  Emacs markdown-mode can be helpful:
m4_dnl   S-TAB cycles visibility of all sections.
m4_dnl   TAB on a heading toggles that section.
m4_dnl   C-x n s on a heading narrows to that section, C-x n w widens again.
