# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Architecture Overview

hledger is a plain text accounting system written in Haskell, organized as multiple packages:

- **hledger-lib** - Core library with data types, parsers, and reporting functionality
- **hledger** - Command-line interface and commands 
- **hledger-ui** - Terminal UI using brick
- **hledger-web** - Web interface using Yesod

### Key Components

**Data Layer (hledger-lib/Hledger/Data/)**:
- `Types.hs` - Core data types (Journal, Transaction, Posting, etc.)
- `Amount.hs` - Commodity amounts and arithmetic
- `Account.hs` - Account names and trees
- `Journal.hs` - Journal operations and queries
- `Balancing.hs` - Transaction balancing logic
- **Tags**: Stored in two places - the queryable `*tags` field (always used), and optionally embedded in the `*comment` field (makes them visible in print output). Use `postingAddHiddenAndMaybeVisibleTag` to add tags to both fields. Tags whose names begin with `_` tend to be for internal use and are documented as "hidden tags". These are not shown in print output by default (`--verbose-tags` will show some of them). 

**Parsing (hledger-lib/Hledger/Read/)**:
- `JournalReader.hs` - Main journal file parser
- `CsvReader.hs` - CSV import with rules
- `TimeclockReader.hs` - Timeclock format parser
- `RulesReader.hs` - CSV rules parser

**Reporting (hledger-lib/Hledger/Reports/)**:
- `BalanceReport.hs` - Balance sheet/income statement reports
- `MultiBalanceReport.hs` - Multi-period balance reports
- `PostingsReport.hs` - Register/transaction reports
- `BudgetReport.hs` - Budget vs actual reports

**CLI Commands (hledger/Hledger/Cli/Commands/)**:
- Each command is a separate module (Balance.hs, Register.hs, etc.)
- Commands follow consistent patterns for options, execution, and output

## Design principles

- Prize behaviour that is understandable, intuitive, consistent and predictable.
- Prefer principled rules that can apply everywhere over special cases.
- The same option should work similarly across different commands, where applicable.
- Where an option can't apply, make it work or say so; never ignore it silently.
- But don't add machinery that produces information-free output just for uniformity.

## Documentation

For more detail, see **doc/** directory:
- **CODE.md** - architecture, module map, conventions, debug output (read this first)
- **SPEC-*.md** - specifications of implemented features (lots, holdings, journal, print, finalising, special postings, charts, assert rules, balance:/change: queries)
- **NOTE-*.md**, **PLAN-*.md** - unpublished working notes and plans (superseded ones are removed from git; see doc/old/ locally or git history)
- **DECISIONS.md** - notable design decisions
- Other development documentation

Editing docs:
- Some docs are generated; edit only their sources, and leave the generated files to the maintainer.
  - Command docs: edit `hledger/Hledger/Cli/Commands/COMMAND.md`, never `COMMAND.txt`, and don't run `./Shake cmddocs` (its `-c` also commits).
    A new command needs a placeholder COMMAND.txt to compile; copy the format of an existing minimal one, and say it needs regenerating.
  - Manuals: edit `*.m4.md`; don't regenerate or edit the `.1`, `.txt`, `.info` manuals.
- When a change adds, changes or removes translatable text (`tr`, `HMsg`), run `just i18n-pot` and commit the updated
  hledger-lib/locale/hledger.pot with it. Don't merge it into the `.po` catalogs; that happens in the message freeze
  before each release (doc/RELEASING.md), so between releases the catalogs lag behind the template.
- Don't edit the CHANGES.md files during feature work; they are updated separately (see the changelogs skill).
- In journal examples, order postings to follow the flow of money: the source first (eg `income:salary`), then the destination (`assets:checking`).
- Use an ASCII hyphen (` - `), not an em dash (—).

## Build Commands

- Build hledger-lib and hledger (normal development): `stack build hledger --ghc-options=-Werror`.
  Builds must be warning-free, since CI builds with -Werror; use the flag on every build
  (`just functest` does too, so stack doesn't rebuild everything when the options change).
  Build all packages, including hledger-ui and hledger-web, occasionally: `stack build --ghc-options=-Werror`.
- Type-check one module quickly (about 2s): see doc/DEVWORKFLOWS.md#type-check-quickly
  (VER is the `version:` in hledger/package.yaml).
- For faster incremental builds: `stack build --fast --work-dir .stack-fast`. But this risks confusion between different build modes; avoid for now.
- Run all tests: `just test`
- Run functional tests: `just functest --hide`. This rebuilds hledger if needed;
  excludes the ledger-compat, perf and `_`-prefixed tests; and includes the unit tests (via hledger/test/0unittests.test),
  so there's no need to run `hledger test` separately.
- Run unit tests: `just unittest`
- Run doctests: `just doctest`
- Run a single test: `stack exec -- shelltest --execdir path/to/test.test`
- To run functional tests with the latest build: `stack exec -- shelltest ...` (or `just functest ...`)
- Run hledger: `stack exec -- hledger <args>`, from the project directory.
  Elsewhere, stack exec may run another hledger (an old one in ~/.local/bin, or a release built as a dependency),
  whose errors can look like real bugs; use absolute paths for files elsewhere, or pass `--stack-yaml PROJECTDIR/stack.yaml`.
  When output looks wrong, check `stack exec -- which hledger`.
- Start GHCI: `just ghci`
- Generate Haddock docs: `just haddock`
- Check commit messages: `tools/commitlint`

## Testing Framework

- **Functional tests**: shelltest (.test files) for CLI behavior and output
- **Unit tests**: tasty framework for Haskell unit tests
- **Doctests**: embedded in Haskell source comments
- **Embedded files**: `tools/checkembeddedfiles` validates embedded content
- Test files located in each package's `test/` directory
- **After implementing new functionality**: Propose new tests (usually functional tests) rather than testing yourself
- **shelltest -i option**: Takes a glob pattern (not regex) to match test names. Examples: `-i1` (test 1), `-i{4,5,6}` (tests 4,5,6). See `shelltest --help` for more examples.
- **Writing shelltests**:
  - Use shelltestrunner's v3 format: `<` input, `$` command, `>` stdout, `>2` stderr, `>=` exit code.
  - Number tests (`# ** N.`) with sequential natural numbers, never 4b/4c; renumber the following tests when inserting one.
  - A blank line before `>=` counts as part of the expected stdout.
    Most reports (bal, reg..) don't end with a blank line, so put `>=` right after their last line;
    `print` and print-like reports do, so keep that blank line.
  - The `>=` line is needed only when the expected output ends with blank lines, or the exit code is non-zero (`>=1`).

## GHC Compatibility

- See `tested-with:` in `hledger-lib/package.yaml` for the supported GHC versions (currently 9.6+).
- Keep imports compatible with the oldest supported GHC; avoid relying on functions only available in newer Preludes (e.g. `foldl'` moved to Prelude in base 4.20 / GHC 9.10; for older GHCs it must be imported from `Data.List`).
  The `*-compat` packages (like base-compat) are sometimes helpful for this. We try to avoid using CPP, but we use it when we must;
  eg `{-# LANGUAGE CPP #-}` with `#if !MIN_VERSION_base(4,20,0)` / `import Data.List (foldl')` / `#endif` (as in Lots.hs, MultiBalanceReport.hs).
- The `oldest-ghc` github branch triggers CI that tests the build with the oldest supported GHC.
- Edit `package.yaml` files, not `.cabal` files directly; `stack build` regenerates `.cabal` from `package.yaml`.

## Code Style & Conventions

- Format with `stylish-haskell` (config in stylish-haskell.yaml)
- Import style: no alignment, post-qualify imports (`import Data.Map qualified as M`)
- Language pragmas: vertical style, not aligned
- Use standard warnings: -Wall with exceptions for incomplete patterns, missing signatures, orphans
- Error handling: prefer MonadFail/Maybe/Either over exceptions
- Naming: CamelCase for types, mixedCase for functions
- Module organization: follow existing hierarchical patterns
- When inserting code, keep existing haddock comments next to the code they describe.
- Prefer concise, idiomatic, readable code; avoid verbose or clever code that checks obscure conditions.
  Name things with well-named helpers: local if used once, top-level if potentially reusable.
- Never add code that can fail at runtime: no `error`, `undefined`, partial functions or incomplete patterns.
  If one seems unavoidable, stop and ask for human review.
- Keep decimal arithmetic exact rather than adding tolerances or hard-coded precision limits
  (below Decimal's 255 places): eg keep totals rather than unit amounts, and divide once, as late as possible.
- Resource guards should raise an error above a simple threshold set far beyond realistic use
  (usually `generatedDataLimit`, one million), so a typo can't make hledger hang or use up all memory.
  Check it in bounded time (eg `lengthExceeds`), before doing the work.
  Avoid C code, FFI and platform-specific hardware queries, for portability.
- User-visible errors follow the standard format, with source position and excerpt: see doc/CODE.md#conventions.

## Commit Conventions

- Before every commit, run the pre-commit checks in the `pcc` skill (.claude/skills/pcc/SKILL.md).
- If the working copy is jj-colocated (a `.jj/` directory exists), commit with jj, never with `git commit`, `git cherry-pick`
  (use `jj duplicate`) or `git rebase`; switch branches only with a clean working copy; and after a recipe that commits with git
  (`just relbranch`, `just manuals`, `./Shake.hs ... -c`), check for stray snapshots with
  `jj log -r 'description(exact:"") & ~empty() & mutable() & ~@'`. Git-side commits leave such leftovers behind.
  After jj operations that move the working-copy parent (commit, new, rebase...), move the branch's bookmark if needed
  and run `just git-main`, which reattaches git HEAD where the branch is at HEAD.
- Format: `[;]type[!]: [topic:] Summary`, described in doc/COMMITS.md and checked by `tools/commitlint`.
- Types: `feat`, `imp`, `fix` for user-visible changes; `perf` for speed or memory improvements;
  `dev` for internal changes (refactoring, removing partiality, test infrastructure); also `doc`, `test`, `tools`, `pkg`, `ci`...
- A leading `;` (which makes CI skip its expensive tests) is only for commits that don't touch product code (docs, tools, tests).
  Commits changing product code have no `;`.
- For user-visible changes, the first paragraph of the body says what users will see, or why it matters to them;
  internal details (mechanism, functions changed) come later, if at all. Commit messages feed the release notes.
- When a code change needs a doc update, commit the doc source together with the code.
- Disclose AI assistance (doc/AI.md) with one line in each substantial commit: `AI usage: <model>, ~<N>k output tokens`,
  eg `AI usage: Claude Opus 5.5, ~12k output tokens`. Name the model actually used; for several, `Claude A/B` with one combined count.
  For a series of commits, split the total between them; never repeat it. Don't add `Co-Authored-By` lines.
  Measure the figure, and record usage no commit carries, as the `ai-usage` skill describes.
- Examples:
  `feat: accounts: --types shows account types (#1820)`,
  `fix: csv: balance assertion errors now cite the CSV file and line`,
  `perf: web: the sidebar's balances are hidden, and not calculated, by default`,
  `dev: holdings: make the periodic reports and their title reusable`,
  `;doc: releasing: tweaks`

## Development Workflow

- Use `just` for build automation (replaces Make)
- Check available commands: `just help`
- Watch for file changes and rerun a just recipe: `just watch RECIPE`
- In Justfiles, give each recipe one comment line just above it: `just --list` shows only that line as its help.
  Put any further detail inside the recipe, as comments in its body.
- Multi-package project: changes often span hledger-lib and hledger packages
- Stack manages dependencies and builds across all packages
- Use `just ghci` to start interactive development session

- hledger's functional tests are in hledger/test/ and use shelltestrunner format. 
  An easy way to run all of them is `just functest --hide`; this also rebuilds the hledger binary if needed to ensure it's up to date.
  During development we usually run a subset of them for speed, with a command like this (does not rebuild hledger): 
  `shelltest --exec --hide -j8 hledger/test/SOMEFILE.test`.
  The tests are numbered; a specific test can be selected by adding `-i REGEX` to that command, eg `-i4`.
- Website content is in site/src and also symbolically linked from elsewhere. It is rendered as markdown by mdbook. It may contain embedded HTML. Blank lines should be avoided inside the HTML sections except when a transition back to markdown processing is wanted.
- hledger.org updates itself: a webhook pulls and rebuilds the site whenever hledger's `main` or the site repo's `master` is pushed,
  so a push to either goes live within minutes.

## Debugging / Investigation

For any investigation: 1) Check local docs in ./doc, hledger*/hledger*.m4.md, and hledger/Hledger/Cli/Commands/*.md first, 2) Read relevant source files, 3) Only use Task agents or web search if local resources are insufficient.

## Web Research / External Resources

For web content that fails to fetch (JavaScript-heavy sites), ask the user to paste the content directly rather than retrying.

## UI/Configuration Changes

When working on UI modifications or configuration changes, confirm the desired end state before implementing to avoid multiple iteration cycles.

## Efficiency

See doc/AI.md, "Using AI tools efficiently". In particular:
- Keep noisy output out of the conversation: `--hide` for tests, `| tail` for builds, limited `git log`.
- Read the relevant part of large files (the manuals, Journal.hs, JournalReader.hs), not the whole file.
- Keep working state for multi-day work in doc/PLAN-*.md or NOTE-*.md, with at most a one-line pointer in memory;
  don't let memory notes grow into session logs.
- Suggest a fresh session when the topic changes, and a smaller model for mechanical work.

## Tool Preferences

Prefer using your Edit tool over calling out to tools like sed when making changes.
Prefer using your Search tool over calling out to tools like grep or rg when searching.
If a Justfile or Makefile is present, prefer its recipes to calling tools directly.

