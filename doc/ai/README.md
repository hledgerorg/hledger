# AI usage reports

Additional notes about the hledger project's AI usage,
complementing the [AI policy](https://hledger.org/AI.html).

Related scripts are in Justfile: run `just ai help` (or `just help` in this directory)

Files in this directory. The parenthesised ones are not committed.

- ccusage.rules            - for reading `ccusage` output to generate ccusage.journal.
- (ccusage.journal)        - a snapshot of local claude code usage (from ccusage).
- (aicommits.csv)          - a snapshot of AI usage data extracted from commits with `aicommits`.
- aicommits.csv.rules      - for reading from aicommits.csv or `aicommits`.
- ai.journal               - the project's permanent log of estimated AI usage.

Related scripts in tools/:

- aicommits                - extracts the "AI usage:" lines from commits in hledger, and in site and finance if checked out inside it.
- aireconcile              - compares a month's local Claude Code usage with what your commits and ai.journal entries record.

## Monthly update

Early each month (and at release time), a maintainer updates the reports:

1. `just ai aij-import` - append last month's total of commits' AI usage lines to ai.journal, dated at month end.
2. `just ai reconcile`  - compare last month's local usage with your recorded usage, day by day.
   Record any remaining gap as an ai.journal entry at the end, dated at month end (copy the format of recent `sm | ...` entries),
   describing what it was for (the busiest sessions on the days where the gap grew are a good clue),
   and rerun until the total gap is about zero.
3. `just ai report`     - regenerate the report in [../AI.md](../AI.md#report).
4. Commit doc/ai and doc/AI.md as `;doc: ai usage`.

## Usage report

This is now in the [AI policy](https://hledger.org/AI.html#report).

## Offset scenarios

This is now in the [AI policy](https://hledger.org/AI.html#offset-scenarios).
