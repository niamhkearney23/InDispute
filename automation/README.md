# Daily Instagram/LinkedIn content automation

Generates one ready-to-post carousel per weekday: research (Claude + real
web search), house-style copy, rendered slides, a posting kit, and a
`reports/POST-QUEUE.md` entry. Friday runs "The Big Case File" per
CLAUDE.md instead of a regular judgment post.

Run by `.github/workflows/daily-instagram-carousel.yml`. Uses the same
`ANTHROPIC_API_KEY` repository secret as the other daily automation
(`lawgistics-site/automation/`), no new secret needed if that one's already
set up.

## The one rule that matters

**Nothing gets invented.** The research prompt requires a real, verifiable
source URL for every fact, and an explicit "nothing qualified today"
(`hasLead: false`) is treated as a correct result, not something to force
past with a weaker or unconfirmed post. If you ever see a fact on a
generated slide that looks wrong or unconfirmable, that's a prompt bug, not
intended behaviour, flag it.

## Delivery stays MANUAL

This commits assets and posting kits, it does **not** post to Instagram or
LinkedIn. Each morning's output needs a human to actually read the posting
kit, spot-check the facts against the source URL it names, and post it (or
not). Same standing rule as everywhere else in this repo.

## Running it manually

GitHub: **Actions** tab -> **Daily Instagram carousel** -> **Run workflow**.

Locally, from `automation/`:

```bash
npm install
npx playwright install chromium
export ANTHROPIC_API_KEY=sk-ant-...
node daily-carousel.mjs
```

Writes straight into `reports/` and `reports/assets/YYYY-MM-DD/` in your
working copy, commit and push yourself if you run it this way.

## How it decides what to post

Each weekday has its own series label and pillar (CLAUDE.md), so the feed follows the
six-pillar mix instead of being a court case every day:

| Day (Sydney) | Series label | What it looks for |
|---|---|---|
| Monday | CAREER MOVE | getting hired and getting ahead: applications, interviews, CVs, first year |
| Tuesday | CASE IN 60 | the most significant Australian judgment of the last 1-5 business days, searched on court sites only, commercial preferred over criminal |
| Wednesday | AI + LAW | a real, recent AI ruling, practice note, sanction or regulator statement |
| Thursday | THE SHORT ANSWER | what law school does not teach: billing, drafting, court etiquette, networking |
| Friday | LAW, EXPLAINED | The Big Case File, which must be confirmed by two independent publishers |

**If the day's post cannot be verified** (no qualifying judgment, a Big Case File on one
source, or a malformed answer) a practical post is written instead (CAREER MOVE on
Thursday), and the posting kit says so. Only if that also fails does the run produce
nothing, which fails the workflow loudly as before. The People and Beyond the Degree
pillars need real people and real program details, so they stay with a human, as does
The Job Board (live listings and deadlines).

**What comes out is ready to paste.** Captions are plain text (no HTML codes, no
markdown), never end with a question or a call to comment, never contain an em dash, and
both the Instagram caption and the LinkedIn post end with "General information only, not
legal advice." Case posts also carry the internship sign-off.

**A malformed answer gets one repair attempt** (syntax only, no new research) before the
day is given up.

## Tests

`npm test` (or `node test/offline.mjs`) runs 30 offline checks with canned answers, no
API key and no cost: the weekday rotation, the backup post, the two source rule, plain
text captions, the closing question, the disclaimer. The workflow runs them before each
day's generation, so a broken change fails before it spends anything.

## If a run fails

Exits non-zero with a clear error (missing API key, wrong slide count,
non-JSON final answer) rather than committing something broken. Check the
failed run's log under the **Actions** tab. A failed run never touches
`reports/`, so nothing already committed is at risk.
