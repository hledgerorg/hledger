# AI policy

Last updated: 2026-12-03

The productivity benefits from AI-assisted software development are becoming obvious.
And the disruptions, costs and risks of AI will keep becoming clearer.
I (SM, hledger project leader) currently feel that attempting strict abstinence from all assistive AI use is probably not the right course for this project.
This policy could change, but here is the summary of current status:
 
## hledger 2 and AI

 <!-- keep synced with whatsnew.md -->

Since 2026, in hledger 2.x, we are exploring ethical and effective use of AI to assist hledger development.
In brief:

- hledger, hledger-ui and hledger-web do not use AI at runtime.

- hledger developers use AI tools carefully (Level 5-6 on [this scale](https://www.visidata.org/blog/2026/ai/#self-assessed-ai-level-for-contributions)):
  a human directs, reviews and is responsible for every change, and each commit discloses the model and approximate tokens used.
  We don't use OpenAI, and don't accept AI-generated code in first-time contributions.

- We track and [report](#usage-report) our AI usage.

- Why: AI assistance made it possible to deliver robust lot and capital gains tracking,
  a complex feature that was long [needed](whatsnew.md#investments) but too big for a part-time community project.
  It also allowed us to make hledger more secure, more correct, better tested, better documented, and much faster.

- Also: an efficient, reliable tool, built once with AI's help, can save much repeated AI computation
  by people who would otherwise ask an AI to do accounting calculations.
  I conjecture that moving AI computation upstream can [offset](#offset-scenarios)
  and could even reduce overall AI usage.

- hledger's use of AI as a dev tool is an experiment that we can stop at any time;
  we do not depend on AI to keep moving forward.

If you prefer to avoid hledger 2, hledger 1 is still a great tool,
and has had no AI-assisted development up to 1.52.1.
(hledger-web 1.52.2+, and hledger 1.52.5+, contain a few small but necessary security fixes made with AI assistance.)

The rest of this page gives more background, project rules, some notes on the unresolved issues, and collects related links.

## Rules for developers

Here are our current policies for AI use in hledger.

1. hledger does not use AI at runtime.

2. hledger 1.x (2007..2025) was developed without AI assistance.
   New commits intended for the legacy hledger1 branch may not use AI,
   except rarely, at maintainer's discretion, for security-related fixes
   (disclosure is still required).

3. hledger 2.x (2026..) is developed with careful AI assistance,
   in ways that increase quality and human maintainability.
   At any time we can stop using AI and keep moving forward.

4. We require disclosure of non-trivial AI usage, including 
   the provider, model, and a rough estimate of output tokens used,
   in commit messages (or at least the main commit).
   It be one line, similar to this: "AI usage: Claude Opus 5.5, ~10k output tokens."
   (For tips on estimation/automation, see "Measuring usage" below.)

5. We try to use the more principled, trustworthy, efficient tools and providers,
   such as local LLMs, Ecosia, Anthropic.
   We don't allow use of OpenAI models.

6. We don't allow AI-generated code, tests or docs in pull requests from first-time hledger contributors.
   Human-generated commit messages and discussion are also encouraged.
   (We understand that some contributors are non-english speakers, who may want to use AI tools for translation.
   We are happy to see human communication, even with imperfections.)

7. The human committer is responsible for everything in their commits.
   Review your work before submitting it.

8. PRs require review by maintainers; if they are hard to review, they don't get merged, as always.

9. We track, optimise, and limit our AI resource usage as a project.
   We monitor the impacts of our AI usage, and adjust our process and policy when needed.

## More thoughts

### Justifications for AI use in this project

- I needed it to fully design and implement robust tax lot tracking in hledger.
  This is a feature that I have been thinking about and wanting for many years, but it was just too big/intricate to tackle.
  Use of AI tools made it possible. It's unlikely hledger would have ever got this feature without them.

- Although lot tracking features exist in other free software (Beancount/Ledger/rustledger/BittyTax/rotki/RP2/..),
  this new implementation provides flexibility currently not available elsewhere
  (precisely modelling real world lot movements as required for tax reporting in the US,
  including pre- and post-2025 US booking methods, privately and offline).
  This can (I hope) provide value to many.

- I imagine it is overall more efficient in resources and human energy,
  for developers to use AI to develop efficient deterministic software,
  than to have everyone using AI individually to try and do the same tasks less efficiently and less reliably.
  Ie, let's move the AI use upstream as far as possible - use it briefly at design/implementation time,
  not repeatedly at usage time.

- The "bitter lesson" says that general computation always eventually wins over special-purpose systems -
  suggesting that the lifetime and value of specialised tools like hledger will decrease.
  However, there is at least a time lag, and for some time yet there will be a gap in efficiency, cost, reliability,
  and so on, making this work worthwhile.

- We are making mindful limited use of unsustainable technologies for a short time, 
  in preparation for more sustainable versions (local LLMs, ASIC LLMs) coming soon.

- It is a learning experiment that can be discontinued or even rolled back at any time.

### Can engaging with the AI phenomenon be ethical ?

- Choosing to avoid AI use entirely will become increasingly hard if not impossible.
But it's one possible stance, requiring Amish- or Stallman-like discipline.
My gut feeling is that absolute non-engagement isn't the right course for most of us.
It's possible that could change.

- It is here and will continue to unfold and impact us all for at least the next N years.
It shouldn't be left only to the boosters and zealots.

### Generating code with AI violates copyright of the training sources ?

- First, I'll note that the topic of copyright comes up only when using AI to generate code (docs, content..)
that is to be published. Much of the discussion here focusses on generated code, but let's keep in mind
that is just one of many ways AI can be used. Allowing AI use but writing all code by hand is a possible policy.

- Both in manual and automated coding, there's much grey area between clear plagiarism/theft, and fair use/independent invention.

- At some point, code is like science or mathematics: not ownable, belonging to all.

- "Copyright" is not a law of nature, not a consistent human law around the world, and not consistently applied,
eg to individuals and to large corporations. It's a mechanism, that was invented to achieve certain goals in a certain context.
The deeper goals we really care about are fairness, rule of law, innovation, stability, healthy society, etc.

### AI-generated code has unclear copyright / license ?

Remarks from gecko, summarised:
US courts have not recognised copyright in works that lack a human author, including works generated autonomously by AI.
In March 2025 the U.S. Court of Appeals for the D.C. Circuit affirmed, in Thaler v. Perlmutter,
that the Copyright Act "requires all eligible work to be authored in the first instance by a human being".
The Congressional Research Service's [LSB10922](https://www.congress.gov/crs-product/LSB10922) adds that
"human authorship is an essential part of a valid copyright claim", and that
"what matters is the extent to which the human had creative control over the work's expression".
Other jurisdictions, such as Europe, have their own rules.
So if fully AI-generated code were added to hledger, it might not be copyrightable,
could not then be licensed under the GPL, and the project could end up holding unlicensed code.

My (SM's) position: I'm assuming AI-assisted code is equivalent to code written by the human committer, until we hear otherwise.
I don't see how anything else is practical at present.
The lots work is essentially human-authored, using powerful tools -
similar in principle to how compiled machine code is human-authored, using a compiler to generate it.
Of course it's a spectrum, and we'll find out what the various courts decide.

### Is AI-generated code a copyright time bomb ?

I think hledger has less to lose there than a large business; we are a GPLv3+ project,
which means in practice nothing depends on us except similar projects.
Worst case, we roll back to hledger 1.x and rewrite things by hand.

### AI-generated code should be explicitly tagged ?

- That's a policy that might make sense in some cases. (I have annotated the merge of the recent lots branch this way, eg.)
But there's a spectrum of AI involvement which would complicate this,
and in the most general case I don't think it's enforceable or scalable.
I think it's more practical to keep associating authorship and responsibility with the human committer.

### AI's environmental impact ?

- It's bad of course, probably worse than we can see, and will remain so until we require it not to be.
It will continue to become more efficient and less costly in resources, possibly more quickly than we might expect.
Smaller AIs running on local devices powered by solar energy, eg.
Offsetting costly AI use with compensating actions could be helpful. (As eg Ecosia does.)

- We live in a time of collapse. Are current AI use and trends sustainable ?
Will widespread reliable energy, resources, infrastructure, stability, etc. continue to allow it ?
No, at least not in the ways we're used to. But AI is going to remain "cheap" and widely used for a while yet.

- Are the true costs of AI (capitalism+AI, really) being hidden from users ? Of course, as usual.
We should strive for more complete accounting, transparency, and truthful discourse
that includes all impacts on society and the planet.

### After 18 years of development, what was the sudden shortcoming?
Was it a shortage of time/labor or a technical problem that humans couldn't solve alone?

- Lots tracking in hledger was unimplemented for many years,
because the cost of designing and building it outweighed the need and the available resources
(part-time FOSS developer + occasional contributors). Lately,

    - The need has intensified. US tax reporting has become more strict and more complex,
    requiring the aid of software tools, and in the cryptocurrency era most of those are a security risk.
    - The latest AI tools (opus 4.6, claude code..) have dramatically lowered the cost.
    - As a lifelong programmer, once you have experienced the labour saving of a good AI setup,
    it becomes very hard to keep forcing your mind to jump through those hoops which are better suited to a machine.
    It feels like a waste of human spirit and energy.
    - Given the times, this was a good project to motivate exploring the new tech and surrounding issues,
    and how to use it or to respond to others using it.

## Further reading

A few informative AI-related links - resources, experience reports, discussions, pro and con.

### Research
- <http://www.incompleteideas.net/IncIdeas/BitterLesson.html> (2019)
- [AI 2027](https://ai-2027.com)
- [AI 2040](https://ai-2040.com)
- Jaron Lanier: <https://www.newyorker.com/science/annals-of-artificial-intelligence/there-is-no-ai>
- Margaret-Anne Storey: [From Technical Debt to Cognitive and Intent Debt: Rethinking Software Health in the Age of AI](https://arxiv.org/pdf/2603.22106)

### Risks
- <https://simonwillison.net/2025/Jun/16/the-lethal-trifecta/> (one of many)

### Law
- <https://www.congress.gov/crs-product/LSB10922>
- <https://legallayer.substack.com/p/who-owns-the-claude-code-wrote> ([discussion](https://news.ycombinator.com/item?id=47932937))

### Discussions
- in the hledger community
  - [mastodon](https://fosstodon.org/@happyborg/116312844334306281)
  - [mail list](https://groups.google.com/g/hledger/c/S7wCGw562yE)
  - [matrix](https://matrix.to/#/!6BCfAOV-btRKuqChph9Z_ppkIj8KttMoIL_rB4eU0Os/$Lu9jFe8JV5-uR8Mu0E9w4kv0moO2P48o64dmeO1InPs?via=asgard.chat&via=matrix.org&via=tchncs.de)
  - [Non-AI Tools? (/r/plaintextaccounting)](https://www.reddit.com/r/plaintextaccounting/comments/1sd1iar/nonai_tools)
- in the Haskell community
  - <https://discourse.haskell.org/search?q=LLM>
  - <https://www.reddit.com/r/haskell/search?q=ai+OR+llm&restrict_sr=on&sort=new&t=all>
- elsewhere
  - [The Closing of the Frontier](https://tanyaverma.sh/2026/04/10/closing-of-the-frontier.html) ([discussion](https://news.ycombinator.com/item?id=47742790))
  - [The Wonders of AI: We Are Retiring Our Bug Bounty Program](https://turso.tech/blog/the-wonders-of-ai) ([discussion](https://news.ycombinator.com/item?id=48148391))
  - <https://news.ycombinator.com/item?id=48142553> Have a Coherent AI Policy
  - <https://github.com/rust-lang/rust-forge/pull/1040> Add an LLM policy for rust-lang/rust
  - <https://plicara.ai/essays/bitter-lesson-still-upon-us/> (2026) [discussion](https://news.ycombinator.com/item?id=51017768)

### Software Practitioners
- Igor Babuschkin: <https://babuschk.in/posts/2026-01-25-life-on-claude-nine.html>
- Andy Balaam: <https://artificialworlds.net/blog/2025/12/16/why-i-dont-use-ai/>, <https://artificialworlds.net/blog/2026/09/11/feeling-sad-about-ai/>
- Kent Beck: <https://tidyfirst.substack.com/t/genies>, <https://www.youtube.com/watch?v=5htJ2ML7BKU> 
- Bryan Cantrill: <https://bcantrill.dtrace.org/2026/09/05/the-revolt-of-the-reader/> on AI-assisted writing
- Martin Fowler: <https://martinfowler.com/fragments/2026-04-02.html>
- Donald Knuth: <https://cs.stanford.edu/~knuth/papers/claude-cycles.pdf>
- Raffael Schneider: <https://raskell.io/articles/looking-back-on-2025>
- <https://news.ycombinator.com/item?id=47648828> Eight years of wanting, three months of building with AI
- <https://www.courtbouillon.org/blog/00079-impact-of-ai-on-opensource-maintainers/>
- Postgres developers:\
  [AI-generated patches - review requested](https://www.postgresql.org/message-id/flat/CA+TgmoZj71r7nC6EmxkPdH151zj7rfA=3ey7n10HqK-A87cc0A@mail.gmail.com)\
  [Thoughts on AI-generated patches](https://www.postgresql.org/message-id/flat/ayn1oSofHYrpI6iO%40paquier.xyz#844bc36ca86091eb526621fc41b60c10)\

### Policies
- [Perspectiva Kogui / An Urgent Message On Artificial Intelligence From The Kogui People](https://sonidoselva.com/perspectiva-kogui)
- [Pope Leo XIV: Magnifica Humanitas: On Safeguarding The Human Person In The Time Of Artificial Intelligence](https://www.vatican.va/content/leo-xiv/en/encyclicals/documents/20260515-magnifica-humanitas.html)
  ([summary](https://www.theregister.com/ai-ml/2026/05/26/pope-leo-warns-ai-boom-can-give-big-tech-and-the-people-who-run-it-too-much-power/5245883))
- <https://sfconservancy.org/llm-gen-ai/llm-backed-generative-ai-recommendations.html>
- <https://docs.fedoraproject.org/en-US/council/policy/ai-contribution-policy>
- <https://github.com/stanford-cs336/assignment1-basics/blob/main/CLAUDE.md>
- <https://ladybird.org/posts/changing-how-we-develop-ladybird/> ([discussion](https://news.ycombinator.com/item?id=48409191))
- <https://blog.rust-lang.org/inside-rust/2026/08/05/rust-langrust-is-adopting-an-llm-policy> ([discussion](https://news.ycombinator.com/item?id=49179039))
- <https://dbushell.com/ai/> ([discussion](https://news.ycombinator.com/item?id=49537900))
- <https://www.visidata.org/blog/2026/ai/#self-assessed-ai-level-for-contributions>
- <https://rfd.shared.oxide.computer/rfd/0576>

### Tools
- <https://ccusage.com>
- <https://github.com/ratherlegit/environmental-impact-tracker>
- <https://www.pangram.com>
- <https://isaiprofitable.com>

## hledger developer tips
### AI dev notes 2026-12-02

> I would appreciate to read how you worked on it with AI. What worked? What didn't work?
> Did you care of code quality? If yes, how did you encourage AI to write good quality code? What tools did you use? 
> Did you ask AI to generate large changes or a lot of small ones? Did you review everything?

From <https://discourse.haskell.org/t/well-typed-blog-not-slop-haskell-in-the-age-of-ai/15237/11>:\
*Another data point: I just released hledger 2.0, built over the last
year with (careful, hands-on) AI assistance for coding (and design),
as an update of the (19 year old, unassisted) hledger 1 codebase. This
was highly effective, and my experience of AI-assisted coding seemed
more positive than that of many netizens. After a little instruction,
it essentially never makes coding mistakes (at least, not without
self-correcting) and it codes better than me. I attribute this to
Haskell, and perhaps to starting with a
well-structured/documented/heavily-tested codebase with established
processes. (And, consistent supervision/course correction.)*

> What worked?

Claude code. Picking a sufficiently smart model for the task at hand.

> What didn't work?

Models below opus 5 or so for hard tasks. Can't remember much else.

> Did you care of code quality?

Yes, of course.

> If yes, how did you encourage AI to write good quality code?

Early on, I asked it to create project notes in CLAUDE.md (with /init or something).
And I checked everything it was doing, running in Manual mode.
I also gave it a bunch of code quality checks to run before each commit.
Later I saved that as a skill in the repo (.claude/skills/pcc I think).

There is a gradual building of confidence through working with (your particular setup) and learning how it behaves.
While still remembering it can do something crazy any day, so various safeguards are in effect.
(In my case: version control, daily backups, keeping tasks within the project directory, running in manual mode when unsure,
making a plan before doing work, loads of pre-commit tests and quality checks, saved rules about things it should never do,
keeping an eye on it as it runs, working in small steps, etc).

> What tools did you use?

Mainly the claude code extension in vs code, in Auto mode, and opus 5.5 (and sometimes fable)

> Did you ask AI to generate large changes or a lot of small ones?

Lots of small ones

> Did you review everything?

Yes

Here are the skills I've made so far: <https://github.com/hledgerorg/hledger/tree/main/.claude/skills>
CLAUDE.md is about 200 lines of project and codebase and workflows overview. I haven't committed it yet
(in the beginning when trying things out I didn't want to commit any ai stuff).

Basically: claude code and opus; lots of tests for it to run; and it figures out the rest.
I think starting from a well structured, well documented, heavily tested, Haskell codebase may help quite a bit.
I also often used it for design discussions - to help me find weaknesses in my ideas, or choose between alternatives, or even to suggest design ideas.
Sometimes if it was slow I would work on other tasks in parallel chat sessions. But not often, as it's quickly tiring.

I leaned on it most in the lots work, which (combined with PTA) has such a huge design space and surface area a human mind can't hold it all and explore all consequences.
Once stabliised and coded, it's quite understandable for a human programmer though.
that said, at those times I could still see the big picture, suggest good directions, and steer it in the right direction.
It's a bit like pair programming. With asymmetric, complementary strengths.

### Using AI tools efficiently

Some habits that reduce token and energy use with coding agents like Claude Code,
roughly in order of payoff (2026-12):

1. Start a fresh session for each topic. Every turn re-reads the whole conversation,
   so long, wandering sessions pay for their history again and again.
   Keep standing knowledge in files the agent loads (CLAUDE.md, skills, docs), so a new session loses little.
2. Match the model to the task: the largest models for design and hard debugging,
   smaller ones for mechanical work (renumbering tests, doc edits, changelog polishing).
3. Keep noisy output out of the conversation: hide passing test output (`just functest --hide`),
   show only the end of build output, and read the relevant part of a large file rather than all of it.
4. Point the agent at the place: a file and function name, or an editor selection,
   costs much less than a description it must search for.
5. Keep working notes for multi-day work in the repo (doc/PLAN-*.md, doc/NOTE-*.md),
   not in the agent's private memory, and remove them when the work lands.
6. Prune periodically, eg after each release: remove notes about finished work,
   and rules that have moved into the docs.
7. Avoid running two sessions in one working copy; use separate git worktrees for parallel work.
8. Scale checks to the change: don't run full builds and test suites for changes that can't affect them
   (see the pcc skill); CI is the safety net.

## Measuring usage

Rule 4 above asks for an estimate of the output tokens used in each AI-assisted commit.
Why do we care ? In the current age, measuring and transparent reporting is vital. 
As with spending: you can't limit or change it if you don't see it.
Most human activities should disclose details of AI computation, energy use, water use, carbon emissions, etc.
Like required financial statements, nutrient labels, or carcinogen warnings.

Here is how we measure/estimate, record and report such costs incurred by hledger development, with notes for anyone setting up something similar.
(Just relating to AI usage for now, which is presumed the most significant; other impacts, like running CI tests, are of interest but not included here.)
Our scripts are in the hledger repo: `just ai help` lists them, and [doc/ai](https://github.com/hledgerorg/hledger/tree/main/doc/ai) describes them.

### Measuring

- With API pricing, the provider's usage page shows monthly totals,
  eg Analytics > Usage at <https://platform.claude.com/usage>.

- Claude Code (with any plan) keeps transcripts on your machine, in ~/.claude/projects, which record each response's token counts.
  - `just ai session SESSIONID [SINCE]` totals one session's output tokens (including its subagents), optionally since a given time.
    It counts only that session, so it stays accurate when several run at once.
    We use this to measure the work before making a commit.
  - [ccusage](https://ccusage.com) shows daily and monthly totals across sessions.
    (Avoid its per-session reports for this: `ccusage session --id` counts repeated log lines, about doubling the total.)
  - Claude Code deletes transcripts after 30 days by default.
    To be able to check a month's usage afterwards, keep them longer with the `cleanupPeriodDays` setting, eg 365.

- With other tools, use equivalent methods, or your best estimate. We count output tokens, which are the most significant.

### Recording in commits

Since July 2026, each AI-assisted commit has a line like `AI usage: Claude Opus 5.5, ~12k output tokens`.
Usage not associated with a commit (research, reviews, planning) is also recorded;
contributors should add it to their pull request's main commit,
maintainers add additional entries in ai.journal.

Three files instruct claude to do this, and could be adapted for other projects:

- [CLAUDE.md](https://github.com/hledgerorg/hledger/blob/main/CLAUDE.md) ("Commit Conventions")
  gives the line's format and requires it in every substantial commit.
- The [ai-usage skill](https://github.com/hledgerorg/hledger/blob/main/.claude/skills/ai-usage/SKILL.md)
  says how to measure (with `just ai session`), which model to name, how to record usage no commit carries,
  and to check for unrecorded usage at the end of a session.
- The [pcc skill](https://github.com/hledgerorg/hledger/blob/main/.claude/skills/pcc/SKILL.md),
  a checklist run before every commit, requires the line in the commit step.
  Before we added this (in December 2026), lines were sometimes left out: in October 2026, about a quarter of the month's usage went unrecorded.

### Collecting

`tools/aicommits` extracts the lines from commits in the hledger, site and finance repos.
Each month, `just ai aij-import` appends the last month's total to
[doc/ai/ai.journal](https://github.com/hledgerorg/hledger/blob/main/doc/ai/ai.journal),
an hledger journal which is the project's permanent record, alongside the entries for usage no commit carries.

### Reconciling

Each month, a maintainer also compares the month's Claude Code usage on their machine, day by day,
with what their commits and ai.journal entries recorded (`just ai reconcile`),
and records any remaining gap in ai.journal, so the monthly totals stay complete.
Compare against your own records only: other people's recorded usage can hide a gap in month-level totals.

### Reporting

[doc/ai/hledger.conf](https://github.com/hledgerorg/hledger/blob/main/doc/ai/hledger.conf)
defines some hledger reports showing tokens as equivalent energy, CO2 and water, and other everyday equivalents;
`just ai report` regenerates the usage report below.
The monthly procedure is in [doc/ai/README.md](https://github.com/hledgerorg/hledger/tree/main/doc/ai#monthly-update).

## Usage report

Here is the hledger project's estimated AI usage to date,
[measured](#measuring-usage) in generic output megatokens (mostly opus 5.x).

<!-- generated by just ai report -->
Last updated: 2026-12-11

```
┌─────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬──────┬─────┬─────┬─────┬─────────┬─────────┐
│     ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │  Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞═════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪══════╪═════╪═════╪═════╪═════════╪═════════╡
│ ... ║ Mt        │ 0.7 │ 3.4 │ 1.9 │ 0.7 │ 2.2 │ 1.3 │ 1.5 │ 5.9 │ 11.8 │ 7.8 │ 4.5 │   0 │    41.7 │     3.5 │
└─────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴──────┴─────┴─────┴─────┴─────────┴─────────┘
```
<!-- end -->

<!-- generated by just ai report -->
In 2026 (Jan-Nov), the estimated resource costs of this usage were as follows.
They include our share of training the models: a very rough estimate, half as much again as running them
(so 2/3 of these figures represents running cost, the other 1/3 represents training cost).

- **Electricity:** about 870 kWh. Like 170 hours of a tumble dryer, or 430 hours of an oven.
- **CO2:** about 480 kg. Like 0.62 economy return flights London - New York (per passenger),
  1200 miles in an average US car, or 120 quarter-pound beef burgers.
- **Water:** about 4300 L, mostly evaporated at power stations. Like 67 average US showers,
  or 14 days of one American's household water use.

These are very rough: the true figures could be a third as much, or three times as much.
<!-- end -->

Here are those resource estimates broken down by month and running vs training.
See [ai.journal](https://github.com/hledgerorg/hledger/blob/main/doc/ai/ai.journal) for more detail on these calculations.

<!-- generated by just ai report -->
```

Kilowatt-hours of electricity:

┌─────────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│             ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞═════════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:running  ║ kWh       │  10 │  47 │  26 │  10 │  31 │  18 │  20 │  82 │ 163 │ 108 │  63 │   1 │     579 │      48 │
│ ai:training ║ kWh       │   5 │  23 │  13 │   5 │  15 │   9 │  10 │  41 │  82 │  54 │  31 │   0 │     289 │      24 │
├─────────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│             ║ kWh       │  16 │  70 │  39 │  15 │  46 │  27 │  30 │ 124 │ 245 │ 162 │  94 │   1 │     868 │      72 │
└─────────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘

Litres of water (data centers + power generation):

┌─────────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬──────┬─────┬─────┬─────┬─────────┬─────────┐
│             ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │  Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞═════════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪══════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:running  ║ L         │  52 │ 234 │ 131 │  49 │ 153 │  90 │ 101 │ 412 │  817 │ 540 │ 313 │   3 │    2894 │     241 │
│ ai:training ║ L         │  26 │ 117 │  66 │  25 │  76 │  45 │  51 │ 206 │  408 │ 270 │ 156 │   1 │    1447 │     121 │
├─────────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼──────┼─────┼─────┼─────┼─────────┼─────────┤
│             ║ L         │  78 │ 351 │ 197 │  74 │ 229 │ 135 │ 152 │ 618 │ 1225 │ 810 │ 469 │   4 │    4341 │     362 │
└─────────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴──────┴─────┴─────┴─────┴─────────┴─────────┘

Kilograms of CO2 emitted:

┌─────────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│             ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞═════════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:running  ║ kg        │   6 │  26 │  14 │   5 │  17 │  10 │  11 │  45 │  90 │  59 │  34 │   0 │     318 │      27 │
│ ai:training ║ kg        │   3 │  13 │   7 │   3 │   8 │   5 │   6 │  23 │  45 │  30 │  17 │   0 │     159 │      13 │
├─────────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│             ║ kg        │   9 │  39 │  22 │   8 │  25 │  15 │  17 │  68 │ 135 │  89 │  52 │   0 │     478 │      40 │
└─────────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘
```
<!-- end -->

### Offset scenarios

Here are some scenarios where hledger development's AI usage is offset by users' AI usage reductions from using hledger.
I think these effects will be real:

- users will sometimes choose hledger instead of AI for a task
- users' AI sessions will sometimes use hledger for a task instead of burning a lot of tokens doing it another way

Large numbers of people will use AI for their finances.
Current AI agents don't do heavy calculation themselves; they drive a tool, such as a spreadsheet or a script they write.
But most of an agentic session's energy goes on rereading its context (see ai.journal),
and driving a general-purpose tool still means inspecting the data, building and fixing formulas or code,
and checking and reworking the results. hledger can reduce that:

- less setup: the data model, import rules and reports already exist and are tested,
  so the AI runs a command rather than building and checking a calculation
- less checking and rework (probably the biggest cost):
  double entry, balance assertions and deterministic reports catch errors mechanically
- compact plain text data, cheap for an AI to read and edit.

So providing an efficient tool, even one where AI was used in building it, can bring a net reduction in carbon emissions,
if enough people use it this way.
("Let's move the AI use upstream as far as possible - use it briefly at design/implementation time, not repeatedly at usage time.")

The saving per user is the difference between AI driving a general-purpose tool and AI driving hledger (or no AI):
probably a factor of a few per task, not orders of magnitude.
These scenarios assume a saved token costs about as much energy as one of ours, since both are in agentic sessions.
They assume each user saves 10 kt per month, roughly one moderate reporting session with a few rounds of correction
(much more would be a heavy user, such as a small business), and vary the number of users, which is the big unknown.
A well set up spreadsheet gets some of the same benefits, and hledger may also bring AI usage from people
who wouldn't otherwise have used AI for their finances.
At our 2026 average of about 4 Mt per month, it would take about 400 such users to offset our usage.

For simplicity these assume constant savings from the start of 2026, which overstates them, especially in the early months:
in reality savings would start small and grow as users arrive.

<!-- generated by just ai report -->
```

AI output megatokens

100 users each saving 10 kt per month (plausible now):

┌──────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│          ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞══════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:used  ║ Mt        │   1 │   3 │   2 │   1 │   2 │   1 │   1 │   6 │  12 │   8 │   5 │   0 │      42 │       3 │
│ ai:saved ║ Mt        │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │  -1 │     -12 │      -1 │
├──────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│          ║ Mt        │   0 │   2 │   1 │   0 │   1 │   0 │   0 │   5 │  11 │   7 │   4 │  -1 │      30 │       2 │
└──────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘

1,000 users each saving 10 kt per month (possible in a few years):

┌──────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│          ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞══════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:used  ║ Mt        │   1 │   3 │   2 │   1 │   2 │   1 │   1 │   6 │  12 │   8 │   5 │   0 │      42 │       3 │
│ ai:saved ║ Mt        │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │ -10 │    -120 │     -10 │
├──────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│          ║ Mt        │  -9 │  -7 │  -8 │  -9 │  -8 │  -9 │  -9 │  -4 │   2 │  -2 │  -5 │ -10 │     -78 │      -7 │
└──────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘

10,000 users each saving 10 kt per month (needs hledger to be a common tool for AI agents):

┌──────────╥───────────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬─────────┬─────────┐
│          ║ Commodity │  Jan │  Feb │  Mar │  Apr │  May │  Jun │  Jul │  Aug │  Sep │  Oct │  Nov │  Dec │   Total │ Average │
╞══════════╬═══════════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪═════════╪═════════╡
│ ai:used  ║ Mt        │    1 │    3 │    2 │    1 │    2 │    1 │    1 │    6 │   12 │    8 │    5 │    0 │      42 │       3 │
│ ai:saved ║ Mt        │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │ -100 │   -1200 │    -100 │
├──────────╫───────────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼─────────┼─────────┤
│          ║ Mt        │  -99 │  -97 │  -98 │  -99 │  -98 │  -99 │  -99 │  -94 │  -88 │  -92 │  -95 │ -100 │   -1158 │     -97 │
└──────────╨───────────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴─────────┴─────────┘

Kilograms of CO2 emitted

100 users each saving 10 kt per month (plausible now):

┌──────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│          ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞══════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:used  ║ kg        │   6 │  26 │  14 │   5 │  17 │  10 │  11 │  45 │  90 │  59 │  34 │   0 │     318 │      27 │
│ ai:saved ║ kg        │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │  -8 │     -92 │      -8 │
├──────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│          ║ kg        │  -2 │  18 │   7 │  -2 │   9 │   2 │   3 │  38 │  82 │  52 │  27 │  -7 │     227 │      19 │
└──────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘

1,000 users each saving 10 kt per month (possible in a few years): 

┌──────────╥───────────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────┬─────────┬─────────┐
│          ║ Commodity │ Jan │ Feb │ Mar │ Apr │ May │ Jun │ Jul │ Aug │ Sep │ Oct │ Nov │ Dec │   Total │ Average │
╞══════════╬═══════════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════╪═════════╪═════════╡
│ ai:used  ║ kg        │   6 │  26 │  14 │   5 │  17 │  10 │  11 │  45 │  90 │  59 │  34 │   0 │     318 │      27 │
│ ai:saved ║ kg        │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │ -76 │    -917 │     -76 │
├──────────╫───────────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────┼─────────┼─────────┤
│          ║ kg        │ -71 │ -51 │ -62 │ -71 │ -60 │ -66 │ -65 │ -31 │  13 │ -17 │ -42 │ -76 │    -598 │     -50 │
└──────────╨───────────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────┴─────────┴─────────┘

10,000 users each saving 10 kt per month (needs hledger to be a common tool for AI agents): 

┌──────────╥───────────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬──────┬─────────┬─────────┐
│          ║ Commodity │  Jan │  Feb │  Mar │  Apr │  May │  Jun │  Jul │  Aug │  Sep │  Oct │  Nov │  Dec │   Total │ Average │
╞══════════╬═══════════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪══════╪═════════╪═════════╡
│ ai:used  ║ kg        │    6 │   26 │   14 │    5 │   17 │   10 │   11 │   45 │   90 │   59 │   34 │    0 │     318 │      27 │
│ ai:saved ║ kg        │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │ -764 │   -9167 │    -764 │
├──────────╫───────────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼──────┼─────────┼─────────┤
│          ║ kg        │ -758 │ -738 │ -749 │ -758 │ -747 │ -754 │ -753 │ -719 │ -674 │ -705 │ -729 │ -764 │   -8848 │    -737 │
└──────────╨───────────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴──────┴─────────┴─────────┘
```
<!-- end -->

