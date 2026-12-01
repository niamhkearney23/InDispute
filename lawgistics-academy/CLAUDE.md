@AGENTS.md

# Lawgistics Academy

Adaptive litigation training for Australian and Malaysian law students,
graduates and junior lawyers (PLT students in Australia, pupils and interns in
Malaysia), plus the induction a firm puts in front of somebody before their
first day. PLT is an Australian stage and is never offered to a Malaysian.

Built by a lawyer, not a developer. Explain things in plain language, give
click-by-click instructions for anything involving Supabase or Vercel, and never
assume a terminal is available.

## Scope

**The academy, and the firm induction that goes with it.** That is the product.
It is called the **Lawgistics Academy**, set as the default brand in
`src/lib/brand.ts`, and the part that belongs to the firm's trainee programme
is the **Litigation Trainee Academy** (`brand.traineeAcademy`). The owner
named both; it was briefly called the Litigation Academy before that. White
labelling still works exactly as before: a firm's own name overrides the
default per deployment, the default just changed.

**The end goal, in the owner's words: a law firm buys this to teach their
interns and paralegals everything.** The individual learner is real and matters,
but they are not who signs the cheque. When a decision could go either way, the
tie-break is what a firm buying this for their juniors would want, and what
their juniors would actually be taught by it.

Deliberately **not** in scope: a firm intranet. No home page of firm news, no
events, no contacts directory, no document storage, no leave requests. That was
considered and set aside: contracts and leave are a different risk class, they
bring data-protection obligations the firm carries, and most firms already have
somewhere those live.

White labelling exists in `src/lib/brand.ts` and works. **The owner has changed
direction on it: firms wanting to buy it is now something to serve rather than
a possibility to ignore.** `../lawgistics-site/academy.html` is written as the
worked example, a real firm running the product on itself, and its "For firms"
section is the pitch.

Two things that did not change with it. It is still one firm per deployment,
their own Vercel project and their own Supabase project, and it is still not
multi-tenancy: nothing should claim, or be built towards, a single deployment
serving many firms until there is a firm model, membership, and separation that
stands up to a firm asking who else can see their people. And the showcase must
stay a showcase of something true. No invented client, no testimonial nobody
gave, no case study that did not happen.

## Standing rules

These come from the owner and are not up for renegotiation.

- **No em dashes.** Anywhere. Prose, comments, commit messages, UI copy.
- **Row Level Security on every table.** RLS is the floor, not the ceiling.
- **Never expose** the Supabase service role key, the OpenAI or Anthropic keys,
  or admin credentials. Hiding an admin button is presentation, not security:
  authorisation happens server-side, in every action, before anything else.
- **Staff roles, and the lines between them hold.** A firm administrator
  (0037, below) runs the firm's own people and setup and never content. An administrator writes
  content and runs the firm's setup. A **coach** is the lawyer who supervises
  the juniors: they sign content off and record supervisor decisions, weekly,
  and they cannot write content. Editing a question mints a new version and
  clears its sign-off, so an account that could edit and verify could sign its
  own rewrite with the audit trail showing an ordinary review. A coach who
  thinks an item is wrong flags it with a note; somebody else changes it.
  Exactly nineteen actions accept a coach, named in `tests/authorisation-contract`,
  and a test fails if a twentieth quietly does. Two of the nineteen are the coach's
  own **sessions**: they record something, paste a YouTube or Vimeo link, and
  it leads the dashboard the morning it is for. That is not an exception to
  the rule, it is outside it: a session has no version chain, no answer key,
  no sign-off, and never reaches the training engine. It is the coach's own
  teaching, under their own name, and the training runs 7am to 11am daily,
  so the coach needs to be able to put something in front of people without a
  developer and a deployment. Two more are the **certification register**
  under `/admin/certification`: a coach's own trainees, on their own real
  court files, graded against a fixed set of competency boxes that live in
  code rather than in the database. This is the plainest fit of anything on
  the list for "record supervisor decisions": it is Malaysia-specific,
  entirely outside the question bank and the review queue, and a mis-graded
  entry is corrected in place, the same way a coach fixes a session they
  already published. The last three are the **work board** under `/admin/work`:
  a coach posts a piece of work or something to read, typed or as a voice
  memo recorded in the page, for their trainees or for everyone in a
  country, says how many people may take it, an intern puts their name on
  it and hands a file in, and the coach marks it with a verdict and a
  paragraph. Each piece has a message thread between the intern and the
  coaches. What was handed in is append-only and the marking trigger cannot
  touch it; every upload carries the intern's own declaration that nothing
  in it identifies a client, and the database refuses a row without that.
  The third action asks the AI to suggest how long a task will take; it
  saves nothing, and what an intern sees is the number the coach confirmed.
  The eleventh is **confirming a trainee**: the trainee sign-up page is public,
  so saying you are a trainee opens nothing until a coach or administrator
  confirms it (`trainee_approved_at`, 0023), a decision about a person under
  their name. Joining by invitation is confirmed on the way in. Two more
  are **matters** (0027): signing a matter off, which is the same judgement
  as signing off a question and is refused from whoever last wrote the
  words, and marking a learner's handed-in attempt. Writing and publishing a
  matter stay with an administrator. The fourteenth is **confirming access**
  (0030): somebody who entered a firm's code is free only once a coach or
  administrator says they really are with that firm. Making and switching
  off codes stays with an administrator. The fifteenth is **signing off a
  lesson** (0032): lessons are written in the code, and a sign-off is pinned
  to a SHA-256 of every word a learner sees, so any change needs signing
  again. The sixteenth is **signing off a court map or an essay topic**
  (0046, `signOffReference`): the same judgement for the other legal content
  written in the code, asking `checkReviewer` like the lesson one.
  The seventeenth is **keeping a work-board message for supervision**
  (`keepForSupervision`, 0045, `checkReviewer`): a lawyer marks a learner's
  message or comment kept, with a reason, so it survives the learner deleting
  their account and the retention period. A decision about a person's words
  under the lawyer's name; it touches no content.
  The eighteenth is the **morning note** (`saveMorningNote`, 0050,
  `checkCoach`): a few lines from the coach at the top of Today, for one
  morning. Outside the content rule for the same reason as sessions: the
  coach's own words under their own name, no version, no sign-off, never
  the training engine.
  The nineteenth is **reviewing an Advocacy Studio recording**
  (`reviewStudioAttempt`, 0053, `checkReviewer`): a lawyer's view of a
  person's advocacy, on a recording the learner chose to share, under the
  lawyer's own name and beside the AI's feedback, never changing it. Insert
  only; a second thought is a second review.
- **AI never publishes legal content.** It may draft. A named person signs off,
  and that sign-off is a statement they are answerable for.
- **Say what is true.** The product's whole value is a record a firm can rely
  on. Anything that overstates what has been checked is worse than nothing,
  because unchecked content at least looks unchecked.

## The shape of it

Two halves that share a login and touch as little as possible.

**Ours.** Questions and daily briefs that we write and verify. Diagnostic, skill
map, spaced repetition, mastery per concept and per skill. Content is versioned
and immutable; editing mints a new version and clears the sign-off. Answers
never reach the browser. Australian and Malaysian law are kept strictly apart:
every question records its jurisdiction.

**Theirs.** The firm's welcome, AI policy and joining checklist, in the firm's
words. Never enters our review queue, never enters training. An acknowledgement
is pinned to the version read, so republishing puts it back in front of
everyone. Nothing here concludes a person is ready: a named supervisor decides,
and the record keeps their name, the date, and how many items were still
outstanding when they decided.

Every record in the firm half is insert and select only, for everybody
including administrators. A mistake is undone by recording a correction, never
by deleting.

## The other thing in this repository

`../lawgistics-site` is a static rebuild of lawgistics.my, 29 pages plus an
admin CMS that talks to the live Payload API. It was uploaded as a zip and is
committed here so it stops living in a temporary folder. It is not wired to
this app in any way yet.

Two things to know before touching it.

`academy.html` **used to be a second academy** with self-ticked checkboxes, XP
and a paid-work application gated on a number the candidate could edit in
devtools. That is gone. It is now the front door to this app and does not
assess anything: it describes each strand, marks nothing, and sends people here
for the questions. The two academies question is settled, and this one won.

Three things about it are load-bearing:

- It asks which country before anything that changes with the answer, keeps the
  choice in `localStorage` under `lg.country`, and reads `?c=my` / `?c=au` from
  the address. It passes the answer to `/signup?next=...&country=...`, so
  changing how signup reads `country` breaks the handoff.
- `?only=my` / `?only=au` is a different thing from `?c=`. It is that country's
  academy on its own address, reached as `/malaysia` and `/australia` through
  the Vercel rewrites and linked that way from the footer. There is no country
  switch on it, it does not write the choice to `localStorage`, and the
  Australian one drops the daily question and the two notes explaining the
  Malaysian bank, because none of the three offers an Australian anything.
  Anything new that mentions the other country needs hiding there too.
- Australia deliberately shows fewer strands than Malaysia. Four app modules
  have Australian questions; the fourth, "Running a file", is pointed to from
  the Australian note rather than given a strand of its own. Do not pad it.
- The Malaysian page has a "Join as a trainee" link to `/trainee` that does
  not wait on `questionsOpen`, because the trainee programme works without
  published questions.
- Advocacy is the one strand marked on the site rather than here, and its coach
  prompt is told the learner's country so a correct Australian citation is not
  read as an error.

Its layout is checked by `tools/site-qa/device-check.mjs`, which looks for the
two failures that are invisible at desktop width: anything wider than the
screen, and text with no gutter beside it. Seven pages failed when it arrived.

## Where things stand

- Migrations run to `0059`.
  `supabase/UPDATE.sql` is the one-paste update for a database that already exists; `SETUP.sql` is for a new one. Both are generated
  by `npm run build:sql` and a test fails if they go stale.
- `0022` came out of an audit of what the database allowed against what the
  app does. Learners now only read their own training record (the server
  writes it), work is handed in unmarked and a mark carries whoever made it,
  a firm policy version's words are frozen, the firm-half records refuse
  updates for everybody, nobody can sign off a version they wrote, and "put
  everything back" only restores what a person withdrew (`withdrawn_at`), so it
  can never publish the Malaysian bank. Keep new learner-owned tables
  select-only for learners unless a page genuinely writes through RLS.
- `0024` is the second audit. A "not valid" check is re-checked on every update
  of an old row, so 0022's no-self-sign-off rule froze self-signed items solid;
  those sign-offs are cleared and the rule validated. Never add a constraint
  "not valid" to a table whose old rows must still be editable. It also stops
  learners changing `profiles.email` (staff identify people by it; the
  make-coach and make-admin scripts now look people up through auth, not
  profiles), keeps publish names and dates fixed, and requires a confirmed
  trainee to keep seeing trainee work they took.
- `0025` is the firm's weekly leaderboard: off until an administrator turns it
  on (`firm_settings`, one row), first names and XP only, read through one
  security definer function that gives nothing back while the setting is off
  and leaves staff and anyone who opted out (`profiles.leaderboard_opt_out`)
  off it. Module completion is still every question right at least once; the
  summary and the dashboard now say the number rather than "not finished".
- `0026` lets a coach mark a session **trainees only** (confirmed trainees
  and staff, enforced in the read policy; the learner reader filters it too
  because it uses the service client), and adds **comments** under work
  posts: public to everybody who can see the post, insert and select only,
  the author always the caller. Names on the board (who is on a post, who
  commented) come only through two security definer functions that return
  first names by the leaderboard's rule, never ids or emails.
- `0027` is **matters**: a short practice file on invented facts with a time
  limit and four tasks (procedure, a short advice, a spoken explanation of up
  to three minutes, and five follow-up questions the AI asks about the
  learner's own draft; the AI asks and never answers or states law, and the
  standard questions are used, and labelled, when it is not available). The
  lawyer's approach is column-revoked from learners and reaches them only
  through `matter_model_answer()` after they hand in. Publishing needs a
  sign-off from somebody other than the writer; editing the words clears it
  and takes the matter down; an attempt keeps a snapshot of what it was given
  and is frozen at hand-in. `certificates` are issued once, by the server,
  when every required module is finished and five matters are marked Good.
  The spoken explanation is sent with the form as a file the page holds
  (Safari on an iPad ignores a file put into a hidden field, so the server
  said "Record something first"), and pressing Save is the learner's
  statement that it names no client, said beside the button, in place of a
  tick box the owner found silly on a file with an invented client.
  `0028` loads five AI-drafted Malaysian matters, unpublished, unsigned and
  with no author, for a lawyer to correct and sign off.
- `0029` is **work by email**: a lawyer emails the inbound address,
  `/api/inbound/work` (off unless `INBOUND_EMAIL_TOKEN` is set, Basic auth,
  constant-time compare) turns it into an **unpublished draft** under their
  name, only if the sender's address matches a coach or administrator, and
  answers every sender the same. The draft is the subject and the email as
  typed (since 0039 the AI no longer tidies it: an email may name a client,
  and nothing goes to a third party before a lawyer has looked), attachments
  are not stored (the reply says to add the file on the draft page, under the
  declaration); one draft per message id; the page reminds the lawyer to take
  client names out before publishing.
- `0030` is **who pays**. Somebody on their own pays (RM 349 a month or RM 2,990
  a year in Malaysia, A$209 or A$1,790 in Australia, in `src/lib/access/rules.ts`),
  priced as a practical course rather than an app. Trainees are shown that
  real yearly price beside "Free", and never any other figure.
  Staff, confirmed trainees and anyone who joined by a firm's invitation are
  free. Anyone else from a firm or university enters its code and is free once
  a coach confirms them, because codes get passed around; switching a code off
  ends it for everyone on it. **Payments are off** unless the deployment sets
  `PAYMENTS=on` and a Stripe key, and the owner's decision is to keep them off
  until the questions and matters are signed off. Payment goes through
  Stripe's own checkout, and only the signed webhook (`/api/stripe/webhook`)
  records it. Every training page calls `requireAccess()` and a test fails if
  a new one does not; the actions that start training or call the AI check
  `hasAccess` too. None of the three tables is written by a learner.
- `0031` is the **tutor** (`/tutor`), two modes. "Explain it back": the
  learner explains an idea as if to a ten-year-old and the AI stops them at
  jargon, skipped steps and oversimplification, one question at a time; it is
  told never to explain the idea or state law, and to send anything legally
  doubtful to the lesson or a coach. "Test me": up to five questions from one
  module, only questions that still stand today (current version, published,
  `human_verified`, not `review_flagged`, `review_due_on` null or in the
  future, exactly one right answer: `stillChecked` and `askable` in
  `src/lib/tutor/rules.ts`), marked by the server from the answer key; the
  AI's comment is drawn from the checked explanation, which the page shows in
  its own box only while it still stands. A question taken back mid-test is
  skipped ("Carry on"), not marked. Every AI reply goes through
  `src/lib/tutor/guard.ts` first: anything law-shaped (sections, orders,
  Acts, cases, citations, courts, money, time limits, matched as whole
  tokens) not in the checked words is thrown away and replaced with fixed
  words. The learner's own words come back only inside quotation marks, so
  a learner cannot type a time limit and have the tutor hand it back as
  fact, and "Explain it back" never tells them they are right or wrong
  (0038 work). Learner text is fenced (`quoted`, every angle bracket and
  invisible character stripped, lookalike speaker names caught) so it reads
  as words, never instructions. One answer
  per question and one asking per question are unique indexes; the answer
  form names the question it shows, so an old tab cannot answer a new one.
  Staff read conversations through the server only (the RLS policies name
  the owner and nobody else): a coach sees only people the firm supervises
  (confirmed trainees, accepted invitations, confirmed on an active code), an
  administrator sees everybody, and the notice above each conversation says
  which. Messages are never changed or deleted, except that an administrator
  may blank one once (`redactTutorMessage`, admin only, the database checks
  the words and stamps who and when); deletes only arrive by cascade from the
  account going, or from its erasure (0043). Sixty learner messages and
  twenty conversations a day each, forty messages per "Explain it back"; a count that cannot be read counts as
  the limit reached. More
  modes (sprint, error simulator, learning path) were proposed and deferred
  until matters and questions are signed off.
  **Hidden for now** (the owner, November 2026: "can we get rid of the
  tutor section for now actually?"): `TUTOR_SHOWN = false` in
  `src/lib/tutor/shown.ts` keeps it off Learn and the tour, sends its pages
  to Learn and makes its actions start nothing. Conversations stay, and
  staff still read them at Admin, Tutor chats.
- `0032` is **lesson sign-offs**. Lessons live in `src/content/seed/lessons.ts`;
  `DRAFT_LESSONS` are rewrites (a client story, a guess before each screen)
  that replace a live lesson only once signed off at Admin, Lessons, and are
  shown to no learner before. Since 0046 no lesson reaches a learner
  unsigned (see below). A sign-off covers one wording
  (`lessonContent` hashed); the table is insert-only, server-written, staff
  only.
- `0033` is a **cartoon of yourself**: a person builds a face on the Account
  page (skin, hair or head covering, eyes, glasses, clothes and so on) and it
  shows beside their name instead of a photo or initial, including to coaches
  on Admin, Trainees. Nothing is drawn from a photo. What is stored
  (`profiles.avatar_style`) is the list of choices, every one from the lists in
  `src/lib/avatar/cartoon.ts`; the database holds it to short plain words and
  the drawing puts anything off a list back to its default. The drawings are
  Avataaars by Pablo Stanley (free for personal and commercial use), drawn by
  DiceBear (MIT); a test checks every choice is one the library can draw.
  A face is served from `/cartoon/<choices>.svg` (public, cached for good,
  draws only listed choices, its own strict content security policy in
  `next.config.ts`), so a page of faces carries addresses, not drawings. The
  drawing library lives in `src/lib/avatar/draw.ts` and reaches the browser
  only on the maker.
- `0034` counts the figures on Admin, Trainees in the database
  (`learner_answer_summary`, service role only). Counting raw answers in the
  app stopped at the thousand rows a request returns, so a busy month
  undercounted everyone. The page says when figures could not be read rather
  than showing zeros, and when it lists only the first 500 people.
- `0036` is the third audit. Coaches edit but never delete sessions,
  certification trainees and entries, or work posts (each table had one
  "for all" coach policy; the register now has its own read policy). A work
  post's files must sit in its own folder, a matter recording under its own
  learner and attempt, and a photo in the learner's own avatars folder.
  `area_scores` counts each answer once by its question's area, so scores
  by area are the share of answers right, as the pages say (the app falls
  back to the old per-concept sum on a database without 0036). Inbound
  email needs a check from the sender's own domain before the address is
  looked up (0039 narrowed this to DMARC or aligned DKIM; see below). Rounds count only answers given in the round's
  own hour, with no grace (the ten-minute grace 0036 shipped with was taken
  out later): a round left at 7:59 cannot be filled in at 10:45 or finished
  unanswered. The calendar starts at the later of the start date and the day
  rounds start counting (see Rounds), and ends on day twenty when no end
  date is set.
- `0039` is the fourth audit, on uploads and email. A coach's file or voice
  memo on a work post, and a learner's matter recording, carry the same
  declaration an intern makes (`declared_clean`, `recording_declared_clean`);
  the database refuses one without it. Rows from before were marked covered
  rather than left to fail (a "not valid" check would have frozen them, see
  0024), except unpublished email drafts, whose attachment was taken off.
  Inbound email reads only the topmost Authentication-Results header (the one
  the receiving server wrote; `INBOUND_AUTHSERV_ID` pins whose it must be) and
  needs DMARC pass or DKIM from the From domain itself; SPF alone no longer
  counts, `inbound_auth` records which, and older drafts are shown as
  unconfirmed. A hand-in carries its form's nonce (`client_nonce`, unique) so
  a double press is one submission, and a refused insert removes the file it
  uploaded. Ten wrong access codes an hour per person (`code_attempts`,
  server only). Display names are 1 to 80 characters and the signup trigger
  cuts to fit. Every AI call aborts after 25 seconds (`AI_TIMEOUT_MS`), and a
  tutor explanation is saved only with its reply. Learners never see a
  database or storage message; only `MissingSettingError` (src/lib/env.ts) is
  shown as written. Server settings live in `env-server.ts` (`server-only`).
  Error pages: `global-error.tsx`, `(app)/error.tsx`, `admin/error.tsx`,
  `not-found.tsx`.
- `0037` is the **firm administrator** (`is_firm_admin`), the firm's own
  person who runs their people: invitations, confirming trainees, the
  joining checklist and the firm's documents, codes, programme dates, the
  leaderboard switch, the work board and the firm's figures. In the
  database they are a coach; in the app the ten setup actions ask
  `checkFirmAdmin` and the six actions that are a lawyer's judgement
  (signing off a question, matter or lesson, marking a matter, the
  register) ask `checkReviewer`, which a firm administrator alone does not
  pass. Only an administrator grants either staff flag, at Admin, Staff.
  Each firm still gets its own copy: `docs/NEW-FIRM.md` is the setup, and
  `NEXT_PUBLIC_BRAND_LOGO` puts its logo in the wordmark.
- `0038` keeps each country's law in that country at the database too:
  the delivery view and the daily brief's read policy filter by the
  caller's country (`caller_country()`), staff and the service role read
  both. A fact's jurisdiction change clears its sign-off; a question's
  country moves only with its new version.
- `0040` makes sign-offs hold at the database. Administrators read content
  but write it only through the server; `guard_signoff` clears a sign-off
  when the explanation, its supporting text or the source changes (a
  fact's title, body, why it matters or jurisdiction), stamps the date
  itself, refuses a signed-in caller signing in somebody else's name, and
  keeps who wrote it. A sign-off, a fact sign-off and a matter decision
  must name the `updated_at` the reviewer saw and fail if it moved. Nobody
  marks their own hand-in or matter. Homework is written by the server
  only. `/setup` needs `SETUP_TOKEN` and claims the first administrator in
  one locked statement (`claim_first_admin`). A matter is handed in only
  with every part done. Only the server clears `must_change_password`.
- `0041` is **cohorts**: an intake's name, first and last day, the timezone
  its rounds run on (from a short list of cities, `TIMEZONES`), the hours
  they open at (5am to 8pm, one to eight of them, each open for its own
  hour) and the public holidays it skips. A firm administrator makes them at
  Admin, Cohorts and puts confirmed trainees in (`saveCohort`,
  `assignCohort`). Putting somebody in copies the cohort's dates onto their
  profile and changing a cohort's dates moves its people, so homework,
  rounds and the joining checklist still read the person's own dates. The
  clock is a `Schedule` (`src/lib/training/schedule.ts`); somebody in no
  cohort, or whose cohort cannot be read, runs on `DEFAULT_SCHEDULE`, which
  is the programme as first built (Kuala Lumpur, 7 to 10am, holidays.ts).
  `cohort_id` is changed only by the server or an administrator. The public
  trainee page and the front page describe the next unfinished cohort, or
  `PROGRAMME` when there is none.
- `0042` is **firm reports** (Admin, Reports, the firm administrator's):
  active people per month, which is what a firm is invoiced on (somebody
  counts once a month when they answered, ticked homework, handed in work or
  started a matter; `firm_activity`, service role only), each person's
  progress (homework, rounds, work and matters marked Good, certificate) and
  the certification register, each as CSV or a branded PDF from
  `/admin/reports/export/<kind>`, which checks `checkFirmAdmin` before it
  reads anything. Only the people the firm supervises are counted, staff
  left out. PDFs are made with pdf-lib (`src/lib/reports/pdf.ts`) in the
  firm's colour with its name and, when it is a PNG or JPEG, its logo; the
  built-in fonts cover Western European letters, so other characters fall
  back to plain letters in the PDF while the CSV keeps them. CSV cells that
  start like a formula get an apostrophe. A learner downloads their own
  certificate of completion as a PDF from `/certificate/pdf`.
- `0044` is the **publication gate**: nothing reaches a learner until a
  lawyer has signed it off, in either country. Loading content publishes
  nothing (`seedContent` writes only `requires_review`; there is no publish
  option and no "withdraw all / put back" pair any more). The database
  refuses to publish an unsigned question or fact, takes a published item
  back to review when its current wording loses its sign-off, and
  `v_question_delivery` and the daily brief's read policy check
  `human_verified` as well as the status. Fixtures in schema-guarantees sign
  off before they publish.
- `0046` is the **content gate**, the owner's decision: "Hide unverified
  lessons and legal courts content until a qualified lawyer approves them.
  Apply the same rule to Australia and Malaysia." A learner sees a lesson,
  a country's court map (`/courts`, the court diagram on lesson screens and
  on court questions) or a comparison essay topic only once a lawyer has
  signed off its current wording. The rule is one function,
  `forViewer` in `src/lib/content/gate.ts`; pages ask
  `src/lib/content/service.ts` (`lessonFor`, `courtMapFor`, `courtMapsFor`,
  `essayFor`) and never import the content themselves. Browser components
  take the courts as a prop (shapes in `court-shape.ts`); a test follows
  every import from every `'use client'` file and fails if one reaches
  `court-hierarchies.ts`, `lessons.ts`, `essay-topics.ts` or
  `src/lib/content/wording.ts`, because a browser import ships the text to
  everybody. Sign-offs of court maps and essays are in `content_signoffs`
  (insert-only, server-written, a coach or administrator only and never a
  firm administrator alone, never in somebody else's name, no browser access
  at all), signed at Admin, Courts and essays (`/admin/reference`). Each is
  pinned to a SHA-256 of the wording (`src/lib/content/wording.ts`), so
  editing the code withdraws it. A sign-off that cannot be read counts as
  none. Learners are told the part is waiting for a lawyer's check; the
  Courts menu item, the court map card on Learn and the tour's courts card
  appear only when the map is there to open; a court question without a
  signed map is answered from a plain list. Staff (administrator, coach,
  firm administrator) see everything, marked "Not yet checked by a lawyer".
  In the database: `matter_model_answer` gives a learner the lawyer's
  approach only while the matter is signed off and not flagged,
  `matters_read` asks for the sign-off as well as published, and
  `legal_sources` (unsigned, unused by learner pages) is staff only. In the
  app: an answer's explanation is withheld, and no AI note written, when the
  version lost its sign-off after the question was given out. The visual
  check's stand-in signs the Malaysian map and the Australian court lesson
  (`tools/visual-qa/signed-fixtures.ts`); `MOCK_NOTHING_SIGNED=1` draws a
  fresh install, and pages can say what text must and must not be on them.
  Two more were found by the integration crawl (October 2026) and gated: a
  module's `rationale` (it states law in places) is shown to staff only, and
  the twenty rules on the sign-in pages (the programme concepts' `remember`
  lines) are a reference item, `programme-maxims`, sent to the page by
  `signedMaxims()` only once signed off; `RotatingMaxim` takes them as a prop
  and no browser file may import `programme-concepts.ts`.
  Not gated, because they state no law: module names and summaries, the
  programme plan, days and concepts (coach prompts and practice maxims,
  marked not yet reviewed by the firm), the training file (invented facts),
  homework, the tour, coach sessions and work posts (the coach's own
  teaching under their name), and the firm's own documents.
- `0050` is **morning notes**, the owner's request (October 2026: "make it
  more like a coach, and this is the homework"). A coach writes a few lines
  at Admin, Morning notes (`/admin/notes`) for one date, for everyone or
  confirmed trainees only, in one country or both, up to 700 characters. The
  note is always in its author's name (the caller, and never moved after),
  only its author may change it, and nothing deletes one, not even the server
  (a trigger). Learners read their country's or both, trainee-only once
  confirmed (the read policy, and `src/lib/notes/rules.ts` again because
  pages read through the service client). Today leads with it
  (`MorningNoteCard`), then **Set for today** (`todaysHomework`,
  `src/lib/homework/today-list.ts`, pure): the diagnostic if it is due, the
  day's training (the open or next round for a trainee, the daily goal
  otherwise), the day's programme homework, the coach's session dated today,
  work they took on that is not marked Good (soonest due first, at most
  three, handed in counts as done) and the next required module. It records
  nothing; every line links to where the work is done. A video is listed but
  never ticked. Not legal content and not gated, like sessions.
  **Today is short** (the owner, October 2026: "fix all this now"): the
  greeting, the note, Set for today (its first line is what the firm needs
  first, the joining list or the firm's reading; an open matter is a line;
  the training line carries the real start button, `BeginSessionButton
  compact`, except while waiting for the next round), the coach's video, the
  daily brief, one line to Programme for trainees and one to Progress. What
  used to sit below moved, unchanged: the streak, leaderboard, numbers,
  level, review lists (`ProgressDetails`) and the placement, essay topic
  and day-one comparison to Progress (`/skills`, whose own scores by area
  replace Today's old skill map); today's concept, the shortcut tiles and
  the calendar of mornings to Programme. The work, homework and matters
  cards went because their lines are on the list and their pages exist.
  Beyond three pieces of work the list says "N more" with a link to the
  work board; work sent back stays "another go" even with a reply; a
  placement whose end date comes before day twenty stops at its own last
  working day, so days it never had cannot be ticked or counted as missed.
- `0051` came out of the final independent review (October 2026).
  **A sign-off past the date it runs out on is no sign-off**: the delivery
  view and the daily facts read policy ask for `review_due_on` null or in
  the future, as the tutor always did, and training asks again
  (`stillSignedOff`, `src/lib/review/expiry.ts`) before showing an
  explanation or writing an AI note for a version given out earlier.
  0052 moves a lapsed item back to the queue by itself (below). **No table can be emptied** by anon, authenticated
  or the server (TRUNCATE revoked on every public table, and by default on
  new ones; a schema guarantee checks every table), and the server cannot
  delete deletion jobs, their review items, lesson and court-map sign-offs,
  morning notes or the certification register. **The firm half and the
  learner's own record are kept even from the server**: acknowledgements,
  step declarations and confirmations, onboarding decisions, homework,
  hand-ins, matter attempts and certificates lose the server's DELETE and
  carry a trigger (`refuse_record_delete`) that refuses the row even on a
  cascade, so deleting such a person in Supabase Auth fails; the academy's
  own deletion (0043, 0045) touches none of them. A deletion job cascades
  from its person in Supabase Auth as the table owner, so a trigger refuses
  to delete one until it is finished and its review closed (and a review
  item until decided): deleting, in Supabase Auth, somebody whose deletion
  is unfinished fails, as does deleting anybody who signed content off,
  wrote a morning note or has any of the records above. None of this holds against the database owner or a
  Supabase administrator. **Learner pages count staff as staff only with
  the code typed on the session** (`staffSessionChecked`,
  `src/lib/auth/two-step-server.ts`, used by `viewerIsStaff` and
  `seesTraineeVideos(profile, staffChecked)`), as the database has since
  0047: a password alone shows a coach what a learner sees, with no
  unsigned content, trainee-only notes, videos or training-file notes.
- `0052` is **content that stops being approved** (the owner, before
  staging). `return_lapsed_content()` (service role only) takes every
  current question version and daily fact past its `review_due_on` back to
  the review queue with a note, after writing what the sign-off was (who,
  when, the date it ran out) to `content_lapses`, which nobody may change,
  delete or empty. It runs nightly (`/api/cron/content-review`, the
  `CRON_SECRET` bearer token, 404 when unset; in `vercel.json`) and when a
  reviewer opens the review queue or the daily brief list
  (`returnLapsedContent`, `src/lib/review/lapse.ts`). Learners' answers are
  never touched. **Answering a question taken back since it was shown**
  (sign-off run out or withdrawn, flagged, unpublished, or a new version
  minted) marks and records nothing and sends neither the answer key nor
  any explanation: `submitAnswer` asks `v_question_delivery` about that
  exact version first and returns `withdrawnFeedback` (the page says "Not
  marked"); `getCoachNote` writes no note for one. Today's daily brief asks
  for a current sign-off for everybody, since an administrator may read
  every fact. Tests: `tests-integration/content-expiry.it.test.ts` drives a
  real session while the approval changes and checks the server's own reply.
- `0053` is the **Advocacy Studio** (`/studio`, the owner's brief "record,
  review, refine", October 2026). A learner makes three separate choices
  (`studio_consents`, insert only, kept even from the server, pinned to
  `NOTICE_VERSION` in `src/lib/studio/rules.ts` so a changed notice asks
  again): be recorded, send recordings for AI transcription and feedback,
  share with the coaches. They record in the browser (MediaRecorder; the
  format is whatever the browser says it supports, `chooseMime`), up to the
  exercise's limit. The file goes **straight from the browser to Storage**
  through a one-time signed upload link for exactly its path
  (`startStudioAttempt`), so the 4MB website limit does not apply (50MB
  bucket cap); `confirmStudioUpload` checks it arrived. The bucket
  `studio-recordings` is private with **no storage policy at all**: nobody
  reads or writes it with their own token, and playback is a 30-minute
  signed link the server makes after reading the row under the caller's
  own rules. Feedback (`requestStudioFeedback`, from the attempt page,
  `maxDuration` 60): transcription by OpenAI or Groq (`transcriberFor`,
  `src/lib/studio/transcribe.ts`: `STUDIO_TRANSCRIBE_PROVIDER`, else Groq
  when `GROQ_API_KEY` is set, else OpenAI; Whisper, segment timings; 25MB
  at most), then the configured AI (Claude or OpenAI) against the
  exercise's rubric inside a 52-second budget (`ASSESS_BUDGET_MS`), then
  `groundFeedback`, which trusts nothing: a
  quotation stays only if its words are in the transcript, a strength or a
  mark only with one, a mark only for a rubric dimension and as a whole
  number 0 to 10, "not assessed" otherwise with the reason, legal reasoning
  never without approved authorities, anything stating law the exercise does
  not contain is dropped (the tutor's guard), no total. Without a
  transcription key or AI the attempt is `not_configured` and says so.
  **Exercises** are written in `src/content/studio/exercises.ts` and are
  reference items (`studio-<slug>`): no learner sees one until a lawyer
  signs off its exact wording, rubric included, at Admin, Courts and
  essays; the attempt pins the hash it was given and feedback is refused if
  the wording changed since. The consent notice names the companies
  actually switched on; `NOTICE_VERSION` changes whenever its words or a
  company change, so everybody is asked again (2026-11 when Groq became
  possible). The four written are drafts on invented facts
  with no authorities, so legal reasoning is assessed on none. **Coaches**
  (Admin, Studio, reviewers only) see only attempts shared and not deleted,
  read through the server only: since 0054 the read policies have no coach
  clause, so a coach's own token reads nothing. Opening one
  writes `studio_access_log` first and shows nothing if that fails, because
  the learner is told every opening is recorded. The log is server only, and
  a trigger refuses update, delete and truncate for anybody the app runs as;
  like every rule here, it does not hold against the database owner or a
  Supabase administrator. A review is
  insert only, never by the learner themselves, only on a shared attempt.
  **Deleting** a recording removes the file and empties the attempt of
  transcript and feedback; a deleted attempt stays deleted. Account erasure
  empties every attempt (`profiles_erase_studio`) and removes the files
  (`studio-recordings` is in `PERSONAL_BUCKETS`). **No retention period for
  recordings has been set**; the consent notice says so. Forty attempts a
  person a day. The camera and microphone are allowed for the site's own
  pages only (`Permissions-Policy`, set site-wide because client-side
  navigation keeps the first page's policy). Tests: `tests/studio-rules`,
  the 0053 section of schema-guarantees, `tests-integration/studio.it`
  (bucket, links, who reads what, nobody writes from a browser, the log),
  and after-update check 18.
- **Schema version.** `npm run build:sql` ends both SQL files with
  `schema_version()` (the newest migration's number, service role only) and
  writes `src/lib/schema-version.ts`. The admin layout shows an administrator
  "The database needs updating" when the database reports less, or has no
  such function. The mock answers `rpc/schema_version` from the same file.
- **Certification register** asks for the firm's internal matter reference
  (`case_no`), never the court case number, and no longer asks for a court
  file reference; an older entry that has one shows it so it can be cleared.
- `docs/SECURITY-SETUP.md` is the click-by-click for what only an account
  owner can switch on: SMTP and Confirm email, staff two-step sign-in,
  account 2FA, backups and a test restore, UPDATE.sql in step, repository
  visibility, PDPA and AI data terms, an independent test.
- `0043` is **deleting an account** (PDPA erasure, and Apple's rule should a
  phone app be built). The owner's decision: **remove the name, email and
  photo, do not destroy what the firm relies on.** What stays is not
  anonymous and nothing may say it is: written answers, messages, files and
  certification records can still identify somebody. A learner deletes their own on the Account page
  (typing DELETE and their own address; the id is the session's), an
  administrator deletes a learner at Admin, Trainees, [id] (`eraseLearner`,
  `checkAdmin` only). Staff are refused, by the page and by the database:
  take the role off at Admin, Staff first. `src/lib/account/erasure.ts` runs
  `erase_account` (service role only, one transaction), then changes the
  sign-in address to `erased-<id>@invalid.invalid`, sets a password nobody
  knows (64 characters; Supabase refuses more than 72) and bans the account
  for a hundred years, then deletes the photo and recordings from storage.
  **Goes:** name (now "Deleted account"), email, photo and cartoon, timezone,
  goals, career stage, tutor conversations, `code_attempts`, an undecided
  code request, matter recordings (even handed in), and the name and address
  on the accepted invitation. **Stays, under the same id now named "Deleted
  account":** answers, homework, work claims, submissions and their files,
  work-board messages and comments that were kept for supervision (0045
  replaces the rest), matter attempts and marks, onboarding records,
  certificates, XP and mastery. That split is the owner's to change, in the
  migration and here. The certification register is reviewed through 0045's
  link. `erased_at` is set only inside the function
  and never cleared or moved, and an erased name, address and picture stay
  cleared. The guards on handed-in recordings and tutor conversations let
  erasure through only when `app.erasing` names the row's person **and** the
  caller is running as `erase_account`'s owner (`erasing()`), so a client
  setting the same value is still refused. A banned account counts as
  signed out (`signInRefused`, in `getCurrentUser` and the middleware) and a
  deleted person lands on `/goodbye`. Reports keep counting the months they
  were active; the leaderboard leaves them off.
- `0045` makes deletion **safe to rely on** (the owner's review of 0043).
  **Access ends in the database**, whatever Supabase Auth does: `erase_account`
  deletes `auth.sessions` and `auth.refresh_tokens` rows in its own
  transaction (guarded by `to_regclass`); PostgREST runs `check_request()`
  before every request (`alter role authenticator set pgrst.db_pre_request`,
  registered by `register_request_check()` only where that role exists), which
  raises 42501 for a caller whose profile is erased and never errors for
  anybody else; and every RLS table in `public`, plus `storage.objects`, has
  a restrictive policy `erased_account_refused` (`refuse_erased_callers()`,
  run by 0045 and again at the end of SETUP.sql and UPDATE.sql, so later
  tables are covered). The policy calls `caller_erased()` directly, not as
  `(select ...)`: as a subquery Postgres reports infinite recursion on
  tables reached from another table's policy (work_claims from work_posts).
  `getCurrentUser` and the middleware also ask `caller_erased` with the
  person's own session (`erasedByCheck`), so the app signs out an erased
  profile even when the ban never happened. **Deletion is a job**
  (`account_erasures`, one row per person, service role only): who asked and
  when, when each step finished (database, sessions, sign-in, files),
  attempts, last error, `completed_at` (a constraint refuses it while a step
  is missing). `runErasure` (`src/lib/account/erasure.ts`, every Supabase call
  through `ErasureDeps`, `serviceErasureDeps(client)` for the real thing)
  resumes whatever is unfinished. Files are listed page by page and a step
  fails on any listing or deletion error, on fewer removed than asked, or if
  a fresh listing is not empty; then the person sees "the deletion is being
  finished", never "deleted" (`goodbyeCopy`), and the administrator a
  warning (`adminErasureMessage`). Admin, Deletions (`/admin/deletions`,
  administrators) lists unfinished and recent jobs with each step and Retry.
  `/api/cron/erasure-retry` (Vercel cron, daily, `Authorization: Bearer
  $CRON_SECRET`, 404 when unset, constant-time compare) retries and applies
  the retention period. **Work board:** on deletion the person's own messages
  and comments become "Removed when the account was deleted." unless a coach
  or administrator kept one for supervision, with a reason; text on work
  that closed (last activity or due date) more than **24 months** ago
  (`WORK_BOARD_RETENTION_MONTHS` in `src/lib/account/retention.ts`, the only
  place the number lives) would be replaced the same way by the daily job
  unless kept. **The period is pending legal approval**:
  `WORK_BOARD_RETENTION_APPROVED = false` makes the daily job remove nothing
  by it until the owner approves it in writing. Only `redact_*` functions can change the text (`redacting()`, the
  same two-part test as `erasing()`). **Review:** the job keeps the former
  display name only until the review closes, so `erasure_identifying_records`
  can list what may still identify them (kept messages, words naming them,
  hand-ins, matter answers, notes, certificate, register) with Redact for
  work-board text. **Certification:** an administrator links a register record
  to an account (`certification_trainees.profile_id`,
  `linkCertificationTrainee`); a deletion queues the record and each entry
  (`erasure_review_items`) to redact (names and free text cleared; grades,
  dates, boxes and firm kept) or retain with a reason. The review closes only
  when every item is decided, and closing clears the former name. Accounts
  deleted under 0043 get a job on upgrade with sessions revoked; the daily
  job then makes sure sign-in is closed and files are gone.
- **Two-step sign-in for staff** (no migration; Supabase Auth's own TOTP).
  Every function in `src/lib/admin/guard.ts` asks for it once the role check
  passes: staff with no authenticator app are sent to `/account/two-step`,
  staff whose session is not `aal2` to `/two-step`, and the check functions
  refuse. The level is read with `getClaims` (a verified token), the devices
  from the user `getUser` returned. The middleware sends anybody with an app,
  learner or staff, to the code step first. Up to two devices, because
  Supabase keeps no recovery codes; an administrator removes a lost one in
  the Supabase dashboard (`docs/NEW-FIRM.md`). `STAFF_TWO_STEP=off` turns it
  off for local work and the visual check's mock only; unset is on, and a
  Vercel production deployment ignores it. Rules and tests:
  `src/lib/auth/two-step.ts`, `tests/two-step.test.ts`.
- `0047` makes **a staff role count in the database only once the code has
  been typed**: `is_admin`, `is_coach` and `is_firm_admin` are true only on
  an `aal2` token (`staff_session_checked`; no `aal` claim at all, as in the
  SQL editor or the service role, changes nothing). Before it, a coach's
  password alone read the certification register straight through the API,
  around the website's two-step check. Found by the integration tests.
- `0048`: `guard_signoff` (0040) looked accounts up in `auth.users`, which
  the server's role may not read on real Supabase. Postgres checks table
  rights when it plans the statement, and once a connection switched to a
  generic plan every server update to a fact, question version or matter
  failed with "permission denied for table users". It now asks
  `account_exists(uuid)` (security definer). Never read `auth.users` from a
  function that runs as the caller; found only by the integration tests.
- **Rollback is fail secure** (the owner's decision, after rejecting a
  rollback that put back password-only staff access in the database): restrict
  access first, then fix forward; never deploy a build without two-step
  sign-in (`b0161d8` or earlier), never undo `0043` to `0052`.
  `docs/ROLLBACK.md` is the owner's guide and lists every security control
  with the only conditions under which one may be relaxed (exceptions are
  recorded in `docs/SECURITY-EXCEPTIONS.md`). The switch is `SITE_ACCESS`,
  read at runtime by `src/lib/security/site-access.ts`: unset or `open` is
  normal; `staff-closed` closes /admin, `/api/inbound/work`, `/api/digest`
  and `/setup` (503 maintenance page from the middleware) and every guard in
  `src/lib/admin/guard.ts` refuses first (`require*` redirect to
  `/maintenance`, `check*` return null), because a server action can be
  posted to any page's address; `closed` makes the middleware answer 503
  everywhere except `/api/cron/erasure-retry` (and not that with a
  `Next-Action` header), `getCurrentUser` answers nobody, and `join` refuses.
  Any other value counts as `closed`. The switch can only refuse: no value
  touches two-step sign-in. Tests call every server action and the real
  middleware under each value (`tests/site-access*.test.ts`), and the
  authorisation contract holds every guard and `getCurrentUser` to asking it
  first. The old SQL file that undid `0047` is withdrawn; do not write
  another.
- `0049` makes **an unfinished deletion impossible to miss** (the owner's
  finding: the nightly route answered 200 with jobs still incomplete). After
  retrying, `/api/cron/erasure-retry` reads back every job not completed and
  judges the run (`assessErasureRun`, `src/lib/account/erasure-monitoring.ts`,
  pure, where every threshold lives): **ok** nothing outstanding, **warning**
  outstanding but every one tried tonight and none failing repeatedly,
  **escalate** any failing repeatedly (attempts >= 3, or waiting more than 72
  hours) or any **not attempted** (outstanding and not tried: the batch limit,
  `ERASURE_RETRY_LIMIT` 1 to 100 else 25, or the 45-second deadline), or the
  read failing. HTTP 200 only at ok, 503 otherwise (500 at ok when the
  retention period, the retry or the record failed), so Vercel's cron view
  shows the failure. The body has counts, ages and levels only. Every run is
  a row in `operational_runs` (service role select and insert only, no
  policy for anybody, update, delete and truncate refused by trigger even for
  the owner, `ok` only with `outstanding = 0`, carries 0045's restrictive
  policy). `ALERT_WEBHOOK_URL` (https only, five seconds, never thrown, never
  echoed) gets `{text, level, counts}` at warning and escalate and one
  `resolved` on the first ok after a run that was not; `alert_sent` and
  `alert_error` record what happened. Every admin page shows administrators
  (not coaches) `adminErasureNotices`: N not finished, and at escalate how
  many failed repeatedly, were not attempted last night and how long the
  oldest waited; "The nightly deletion check is not running" when
  `CRON_SECRET` is unset or no run is recorded in 36 hours; and says so when
  it cannot read, never nothing (`readAdminErasureNotices`,
  `src/lib/account/erasure-monitor-store.ts`). Admin, Deletions lists the
  last seven runs. The escalation procedure is `docs/SECURITY-SETUP.md`,
  section 7a. `handleErasureCron(request, secret, work, { env, fetch, now })`
  takes everything it touches, and `erasureRunStore(db)` is the real
  database half, for the integration tests.
- **Integration tests on a throwaway Supabase** (`tools/integration`,
  `tests-integration`, Docker): Supabase's own Postgres image, Auth,
  PostgREST and Storage, pinned. `npm run it:up`, `npm run test:integration`,
  `tools/integration/app.sh up` for the browser tests, and
  `tools/integration/rehearse-update.sh <live commit>` rehearses UPDATE.sql
  on the live site's schema with production-like data, using
  `supabase/checks/before-update.sql` and `after-update.sql`.
- **The programme's book** (the owner, November 2026: day 1 of the academy
  they read *Pleadings Without Tears*, and everyone reads it). A reading
  list, not the book: `src/content/seed/reading.ts` gives chapters and pages
  (eighth edition, Oxford University Press) for each working day 1 to 20,
  by the week's subject (`READING_WEEKS`, the owner: "this week we are just
  seeing what pleadings are, next week drafting pleadings and drafting
  affidavits"), so week 1 is the Introduction and Chapter 1 and the start
  of the claim, week 2 the claim, the defence and Chapter 10 on witness
  statements and affidavits, and the rest after. Every page is read exactly
  once (a test checks). **It is set a week at a time** (the owner, November
  2026: "welcome to week 1, this week's reading ... but don't say it
  daily"): `READING_BY_WEEK`, each week naming its own book (all four the
  programme's book today). Today says it once, on the first working day of
  the week ("Welcome to week N: this week's reading"; listed, never ticked
  or counted, since nothing records it); Homework shows it under each
  week's heading; `/reading`, linked from Learn, lists the four weeks, so
  somebody without a start date sees it too. **No copy of the book is stored, linked or shown**: it is in
  copyright, and the owner's copy is an edition for sale in South Asia
  only. Learners read from their own copy or the firm's. The note says it
  is written for England and Wales and to check court rules with the
  supervisor. Not legal content, like homework. Tests: `tests/reading.test.ts`.
- **Malaysia only, for now** (the owner, November 2026: "just have
  Malaysian for now, and Australian keep it there but don't have it
  visible"). `NEXT_PUBLIC_OPEN_COUNTRIES` (`src/lib/countries.ts`; unset is
  `MY`, `MY,AU` opens Australia again) decides what is offered: the front
  page's country buttons and prices, the sign-up question (hidden when one
  country is open; the trainee link stays), the first questions (told, not
  asked), a staff invitation, the site description and the default
  tagline. `saveOnboarding`, `invite` and `createAccount` refuse a closed
  country on the server too; `saveOnboarding` lets somebody keep one they
  finished setting up on, never a new account carrying the database's
  default. Nothing is removed: Australian questions, lessons, the court map
  and sign-offs stay, staff still review them, and anybody already on
  Australia keeps it. The marketing site (`../lawgistics-site`) is a
  separate deployment and was not changed. Tests: `tests/countries.test.ts`.
- **Admin Today** (`/admin/today`, the owner, November 2026: "an Admin
  Today page that tells you and Mathew what needs attention ... making
  daily supervision easier"). The first screen of Admin for every staff
  role: the masthead, the Today menu group, the app header's Admin or
  Marking link, the two-step return path, and a coach or firm administrator
  opening an administrator's page all land here. Six sections, each its own
  Suspense boundary reading its own data (`src/lib/admin/today-service.ts`),
  each saying "could not be read" on a failed read, never "nothing waiting":
  **Work awaiting feedback** (each unmarked hand-in, thread whose last word
  is the intern's, handed-in matter and unreviewed Studio share, oldest
  first, with who and how long; listing a Studio share never touches the
  access log), **Trainees needing attention** (the firm's supervised people:
  rounds missed this week, work past its due date not handed in or sent
  back, homework days not ticked, questions wrong twice in a fortnight,
  each with the reason; thresholds in `ATTENTION`), **Today's teaching**
  (the morning note, today's video and due work from the intake plan, the
  next day's video, intake setup gaps), **People awaiting confirmation**
  (trainees, code requests, joiners starting within a fortnight with items
  outstanding or steps waiting on the firm), **Content awaiting review**
  (live without a sign-off and lapsed first, then what holds up teaching:
  no published Malaysian questions, no signed Studio exercise, the court
  map; then ready to publish for an administrator, then the queue; there
  is no stored link from a programme day to content), and **Operational
  problems** (database behind, region, deletions), an administrator's only,
  at the top when there is one; the layout hides its own banners on this
  page (`HiddenOn`). Order by role is `sectionsFor` (`src/lib/admin/today.ts`,
  pure, tested): coach work, trainees, teaching; firm administrator people,
  teaching; administrator alone content, operations. A firm administrator's
  marking is work and replies only. Nothing on the page writes.
- **Your next task** (Today, under the coach's note): one action, what to
  do, when it is due and where the feedback is (`nextTask`,
  `src/lib/homework/next-task.ts`, pure, tested). Order: the firm's joining
  list, an open round, a matter with its clock running, work sent back
  (to `/work/<id>#feedback`, before anything new), a matter sent back, a
  coach's reply, the diagnostic, work to hand in (overdue first), today's
  homework, the daily goal, the next round. Work marked Good in the last
  three days is a line under it, pointing at the feedback and Progress.
- **Emails when work is marked** (the owner, November 2026). Marking a
  hand-in, a practice file or reviewing a Studio recording emails the
  learner after the response has gone (`emailFeedbackLater`, Next's
  `after`), only once the action's own write succeeded, through Resend
  (`src/lib/email/`). Off unless `RESEND_API_KEY` and `EMAIL_FROM` are both
  set. The email says what happened (Good, another go, reviewed) and links to
  the page; it never carries the coach's comments, which stay behind the
  sign-in. A deleted account, or an address ending `.invalid`, gets nothing.
  Links use `NEXT_PUBLIC_SITE_URL`, else Vercel's production address, never
  a local one. Five-second timeout, never throws; a failed email never
  touches the mark. No opt-out yet: it is the firm's training notice.
- **Server region per firm.** `vercel.json` pins no region; each firm's Vercel
  project sets its Function Region to match its database (sin1 or syd1) and
  names it in `EXPECTED_FUNCTION_REGION`; Admin warns when they differ
  (`src/lib/region.ts`).
- **Options are shown shuffled** (`src/lib/learning/option-order.ts`), fixed per
  question version or lesson screen, and the letter shown is the place on the
  screen, never the id. The bank was written with the right answer B three
  times in four. The right answer is also usually the longest, which shuffling
  cannot fix: the sign-off screens say so per question
  (`src/lib/review/answer-cue.ts`) for the reviewer to even out.
- **No "by skill" scores are shown.** Questions carry skill tags, but they were
  attached loosely when drafted, and a multiple-choice answer cannot show
  speaking or writing. Scores by area (domain) stay. In October 2026 every
  question's area, topics and skills were reviewed strictly (a label stays only
  where answering depends on it): 201 of 203 changed, 156 now carry no skill,
  and the seed check refuses oral or written communication on a question and
  allows none. Eleven questions use the closest topic because none fits; that
  list is in PR #43. `0035` applies the same labels to a database that already
  has the questions, because the app only loads questions the database lacks;
  any future relabel needs the same kind of migration.
- **Rounds** (`src/lib/training/rounds.ts`): on a working day of the placement a
  confirmed trainee trains in four rounds of ten questions, opening at 7, 8, 9
  and 10am Kuala Lumpur time whatever their own timezone. A round is open for
  exactly its hour and missed for good after it, with no grace: an answer
  counts for the round whose hour it was given in by the server's clock
  (`answered_at`), whatever session it belongs to, so 7:59:59 counts for 7am
  and 8:00:01 for 8am, and somebody answering across the hour is never marked
  missing. A round is done at ten answers in its hour, or a short session
  (the bank had fewer than ten) started, answered and finished inside it.
  `beginSession` refuses a daily session outside an open round and sizes it
  to what the round still needs, by the same count. Which days have rounds
  is one function, `roundsDayNumber` (working days from the start date to
  the end date, or day twenty when none is set), used by today's rounds and
  the calendar alike. Nothing is missed before rounds start counting
  (`notBefore`: the later of `trainee_approved_at` and the first sign-off of
  a published question for the country, since questions have no publication
  time); a round that closed by then shows as not counted. A corner clock
  counts down to the next opening or the open round's close, Today's list
  shows the open or next round, Programme has a little calendar of every
  morning, and a coach sees the
  calendar and missed count on Admin, Trainees. No rounds run until
  questions are published for the trainee's country.
- **Score over time** (`src/lib/learning/score-history.ts`): the overall score
  is the share of every answer ever given that was right, drawn as a line with a
  point per day, on Progress for the learner and on Admin, Trainees for staff.
  Answers are read page by page (`answerMarks`), never just the first thousand.
- **The front page video** (`video/front-page/`, HyperFrames): 32 seconds,
  silent, in the hero where the example matter card was. It shows the same
  matter worked and marked, the trainee mornings and the score rule, and no
  brand name, so a firm's deployment can use it unchanged. Change it when any
  of those change; `video/front-page/README.md` says how to render it again.
  The middleware matcher lets `.mp4` through so signed-out visitors get it.
- **The how-to video for trainees** (`video/how-to-use/`, served at
  `/video/how-to-use.mp4`): 70 seconds, portrait, for sending by WhatsApp. It
  names the firm and the start date and shows real screens, the ones with
  sample data marked "Example"; change it when the dates, the rounds or a
  screen it shows change.
- **Interns are not litigation trainees.** The firm's interns join by
  invitation (choose "Malaysian"), use the academy as homework whenever it
  suits them and have no rounds; nothing in the app calls them trainees. Their
  how-to video is `video/how-to-use-interns/` (`/video/how-to-use-interns.mp4`).
- **The LinkedIn ad** for the trainee programme is `video/linkedin-trainee-ad/`,
  with the video, stills and post text in `out/`. Posted by hand, once the
  firm has approved it.
- **The tour** (`/welcome`, words in `src/content/tour.ts`): a short
  card-by-card tour of what each part of the academy is and where to find
  it. Trainees also get the rounds, the work board and the month. Since
  November 2026 joining no longer passes through it (the first visit, below,
  goes straight to the diagnostic); it is opened from Account. Change it
  when a menu item or a rule it describes changes.
- **The first visit** (the owner, November 2026: "it says like hi, what's
  your name? Then it says do a test to see where you're at and don't have
  another option ... the diagnostic thing is just a one-time thing").
  `src/lib/learning/first-steps.ts` (pure, tested) says which step somebody
  is on: **onboarding** until they finish their first steps, then
  **diagnostic** until it is done, only while their country has published
  questions (a failed count is not a yes: `questionsPublished` returns null
  and nobody is held), never for staff. While held, only the step, Account
  and Pricing open; every other page sends them back. The sending is in
  `requireAccess` (`holdForFirstSteps`, `first-steps-server.ts`), which every
  training page calls, never in the layout: a redirect thrown by a layout
  looped while moving between pages. The layout only draws the plain shell
  (`first-visit-shell.tsx`: the name and an account menu with Account
  settings and Sign out), dark like the sign-in pages for the greeting,
  Today and the start of the test, paper for the questions. The first steps
  (`onboarding/first-steps.tsx`) are one question to a screen: "Hi." and
  their name, their cartoon (`CartoonPicker`, saved by `saveOnboarding`
  through `strictCartoon`), career stage, minutes a day, where in the
  country, then "Continue to the assessment". The assessment screen
  (`FirstTest`) is set out like an assessment notice (the owner: "more
  serious"): "Diagnostic assessment", one line, and its terms as a list. Goals start on litigation knowledge and
  are changed on Account. Today and `/diagnostic` show only `FirstTest`
  until it is done; `finishSession` re-reads every layout so the full shell
  appears with the result. Sign-up asks only for an email and password; the
  name is the first question after it. **The programme is never the
  person's to change**: `saveOnboarding` keeps the invitation's track or the
  profile's, whatever the form sends.
- **The diagnostic** (the owner, November 2026: "way too easy", having come
  out Advanced without studying Malaysian law). `diagnosticPaper`
  (`selection.ts`, pure, tested on the real bank) gives every area an even
  share and spreads each share from that area's easiest question to its
  hardest, and runs the paper easy to hard; it used to take each area's
  easiest. **Its own questions** (`0055`, `questions.diagnostic_only`, at
  the end of `v_question_delivery`; `src/lib/learning/diagnostic-set.ts`):
  daily training, modules, reviews and the tutor's "Test me" never serve
  one and a module never counts one; the diagnostic draws on them alone
  once a country has a paper's worth published (thirty), and on the whole
  bank until then. **They never open training**: `questionsPublished` (so
  `trainingOpen` and the first-visit hold), the rounds clock
  (`firstQuestionAt`) and Admin Today count training questions only, because
  with only the diagnostic set published every round would be missed. A
  **retake** leaves out every question an earlier diagnostic asked
  (`forRetake`): the unseen ones of its own set when there are thirty,
  otherwise any unseen question; repeats only when nothing else fills a
  paper. A database without 0055 is read exactly as before (`missingFlag`:
  only a missing-column error naming `diagnostic_only`, 42703 or PGRST204,
  never any other failure, because the read again treats every question as
  an ordinary one); loading content there skips the diagnostic questions
  rather than making them ordinary ones and says how many it skipped, and
  the flag follows the seed for questions already loaded.
  `src/content/seed/questions/diagnostic-my.ts` holds 32 Malaysian ones,
  four an area at difficulty 2 to 5, AI-drafted and unsigned, four marked
  tentative. An AI audit (November 2026, secondary sources only) found no
  marked answer wrong and six to correct; they were corrected, and the
  Sessions Court fact's date with them (1 March 2013, not 2012). The result page says how many questions each area rests on,
  and that Advocacy and Drafting are multiple-choice questions about them,
  never a measure of how anybody speaks or writes (the owner: "how the hell
  can it score my advocacy skills?"); Progress says the same. The running
  count covers the whole session (`answeredBefore`, `correctBefore` from the
  server), so a reopened page no longer finishes on "24 of 28".
- **Exams** (`0056`, the owner, November 2026: "like how it can help for
  law school"): `/exams`, a row on Learn. A **mock exam** (40 questions, 60
  minutes, spread across every area from easy to hard like the diagnostic)
  or a **drill** the learner builds (areas, difficulty easy 1-2, medium 3,
  hard 4-5, 10/20/40 questions, untimed or 10 to 60 minutes, any question,
  ones never answered or ones last answered wrong), then a history of
  attempts with the score, time taken and a result page per attempt
  (`/exams/<id>`: by area and every answer, the right answer and explanation
  only while the version is still signed off). An exam is a training
  session of kind `exam` (`training_sessions.exam_settings` holds the
  choices), so questions come only from the training bank (signed off,
  published, in date, the learner's country, never diagnostic-only), the
  server marks each answer once, and the learner writes nothing. Answers are
  final and nothing is marked on screen until the end (no confidence
  question). The time limit is `target_minutes` from `started_at` on the
  server (`examOver`, 15 seconds' grace): `submitAnswer` refuses an answer
  after it, the page finishes the exam at zero, and an exam whose time ran
  out with the page closed is finished on the next visit. One exam at a
  time. Rules in `src/lib/exams/rules.ts` (pure, `tests/exams.test.ts`),
  reads and writes in `src/lib/exams/service.ts`, the action is
  `beginExam`; `tests-integration/exams.it.test.ts` sits one in a browser.
- **Practice skills** (the owner, November 2026: ten skills "the new
  generation of lawyers" can build, "practical soft skills", "also want
  questions on this"): plain-language communication, precise drafting,
  legal research and checking it, time management, commercial awareness,
  client care, negotiation, business development, technology fluency, and
  resilience and self-management. Seven are areas of their own
  (`PRACTICE_SKILL_DOMAINS`, `taxonomy.ts`); drafting, legal research and
  technology fluency (in Ethics and AI) are the existing areas.
  `src/content/seed/questions/practice-skills-my.ts` has 45 Malaysian
  situational-judgement questions, AI-drafted, unsigned and loaded as drafts
  like everything else, three marked tentative (publicity, touting and
  recording a client call, which touch the profession's own rules). They
  state almost no law: a senior lawyer's judgement signs them off, and a
  chosen option shows what somebody knows to do, never how well they speak,
  write, negotiate or cope, and the pages say so. The diagnostic stays on
  the eight knowledge areas; the mock exam, drills and daily training use
  all fifteen. A Learn module (`practice-skills-my`) holds the seven, with
  no lesson for now (its questions are the teaching). The right answer is
  the longest option no more often than chance (`tests/practice-skills`).
  No migration: areas and concepts are loaded by "Load the missing content".
- **The level in a word** (`src/lib/learning/skill-level.ts`): Basic (up to
  55% right), Intermediate (56 to 79%), Advanced (80% or more), the same
  lines as every score (`masteryBand`), with what each means. The diagnostic
  result leads with it; Today's progress tile and Progress show it from
  every answer by area once there are 20. XP and its game levels are effort,
  not accuracy: on Progress under "Streak and XP" and on the leaderboard.
- **The front page's pathways** (the owner, November 2026: law firms, then
  Thomas Philip, then Litigation Trainee; and one for anyone else): three
  cards. "On your own" (sign-up for individuals), "Law firms" (a list of
  firms: Thomas Philip, which leads to the Litigation Trainee programme at
  `/trainee`, and "Your firm", an email to `brand.partnersEmail` about their
  own copy; one firm still means one deployment, so nothing here is a sign-up
  for a firm) and "University partner". Another firm's deployment names its
  own firm in the first row (`brand.firm`).
- **The front page** says "In association with Thomas Philip" under the
  headline (`brand.association`, shown only under the Lawgistics name). Since October 2026 it shows the firm's own logo there in place of the
  name (`brand.associationLogo`, `public/brand/thomas-philip-lockup.png`,
  reversed out in white on the navy), and the foot of every academy page
  carries it too. It is the logo as the firm supplied it on a clear
  background, cut off above the "Litigation, Arbitration, Mediation" line,
  which cannot be read that small; the whole logo is
  `public/brand/thomas-philip.png`. Another name, another firm, or a changed
  association line shows no logo unless `NEXT_PUBLIC_BRAND_ASSOCIATION_LOGO`
  is set. The
  trainee page (`/trainee`) has the same navy hero and the same video.
- **The look.** The academy (everything under `src/app/(app)`), Admin and the
  code step use the `theme-paper` class on their layouts, which swaps the
  colour tokens in `globals.css`: ivory paper, deep navy type and buttons,
  Thomas Philip's own taupe (#746c5a) for small labels, progress lines and
  details, white cards with a hairline and a soft shadow, a navy greeting
  card. No gold, by the owner's choice. Headings Newsreader, body Figtree.
  The Advocacy Studio uses the same look; its one colour of its own is
  terracotta (`record` #BA594B, `record-ink` for small text), shown only
  while a camera or microphone is recording. In late October 2026 the whole
  academy briefly went forest and citron (the Studio brief's palette, with
  Instrument Serif, Manrope and Inter); the owner went back to navy in
  November ("I kind of like navy"), the old look exactly, Studio included.
  Feel (the owner, November 2026: "premium like an expert designed it"):
  every page fades in (`template.tsx`, `page-in`), a grey placeholder shows
  the moment a link is tapped (`loading.tsx`), buttons give under the finger
  (`active:scale`), and any card or row that is a link uses `pressable`.
  A card that is a link is a link all over (the stretched-link `::after`),
  not a card with an underlined line at the bottom. Shortcuts are grouped as
  one list of rows with an icon and a chevron (Learn, "Ways to practise"),
  never a stack of separate boxes each with its own button.
  **The design system** (the owner's design brief, November 2026: "a
  premium legal learning product: editorial, intelligent, welcoming and
  exceptionally easy to navigate"). Ivory paper, white surfaces with a fine
  border, navy type, and one restrained **periwinkle** (`periwinkle`,
  `periwinkle-ink` for text, `periwinkle-wash`) only for what is selected
  and for learning progress; green, amber and red only for status. Shadows
  sparingly; no decorative gradients or glass (the header and bottom menu
  are solid). Serif for page titles and the odd editorial moment, sans for
  everything else. Shared pieces in `ui.tsx`: `PageHeader` (one title size
  for every page), `ProgressBar` (always with its count in words),
  `StatusBadge` (Not started, In progress, Complete, Not published yet).
  **Shell:** a compact header with three places, Today, Learn and Coach (the
  owner, November 2026: "there's too much things happening"); Admin (or
  Marking) is an outlined pill after a hairline; Progress, Account settings,
  "Help: quick tour" and Sign out live in the account menu behind the
  picture (`account-menu.tsx`, a disclosure: Escape and a tap outside close
  it). The phone's bottom menu has the same three. Courts is not in any
  menu: it is a row under Learn, Practice and reference, shown only once the
  map is signed off. The
  footer follows the content and is compact; `main` no longer stretches to
  push it down. **Today:** compact greeting, the navy next-task card ("Start"
  or "Continue today's questions" from real state), then Set for today split
  into Required (with its own "x of y done") and Also today (not counted);
  progress, programme and the daily fact beside it from 1024px. A pending
  trainee gets one short status line. **Learn:** optional, at your own pace
  (what the coach sets is on Today); "Carry on" only for a module with
  something right in it (answered is not begun: diagnostic and daily
  answers count as answered, and "Continue" on 0 of 19 confused the owner);
  the firm's reading; the modules as one numbered contents list with no
  pictures (the owner found the illustrated cards "very AI"); then Practice
  and reference as one list of rows. **Coach:** honest groups (Feedback for you, To do,
  Awaiting feedback, Open to take, To read, Done); an empty board says
  "Waiting for confirmation" to a pending trainee, never "No work set".
  **Progress** (behind the picture): Accuracy (with its sample), Modules
  complete, Streak and the level in a word apart; What to practise next,
  each traceable to a result on the page; Progress by topic with counts; the
  trend line only from three days of answers. **Courts:** a list by rung on
  a phone, the diagram from tablet up, and a details panel beside it from
  1024px; the legal words are unchanged. **Learner tour** (`learner-tour.tsx`):
  four steps on Today on a first visit, Skip or Finish remembered on the
  browser, reopened by "Help: quick tour" (`/dashboard?tour=1`).
  The owner tried bright and playful and went back (October 2026): "it
  doesn't look like a law firm. Make it more like a coach, and this is the
  homework." Figma has the direction on the "Coach and homework" page: the
  coach and their note first, the homework they set, their marking. A firm's
  `NEXT_PUBLIC_BRAND_ACCENT` still wins (`--brand-accent`). The work board is
  "Coach" in the menu (its page is "From your coach"), and the staff link to
  Admin, Work is "Marking". **On a phone the menu is at the foot of the screen**
  (`src/components/bottom-nav.tsx`: Today, Learn, Coach, hidden from `sm:`
  up, where the header carries the same names); the header keeps Admin or
  Marking and the account menu (Progress and Sign out are in it). It only
  links to pages every learner could already open. The round clock sits
  above it. The front page stays cream. The sign-in pages (login, sign-up,
  the trainee sign-up, a forgotten password) are one centred column on a
  dark page (#0c1520) opening on "Hi." in Libre Caslon Display
  (`src/app/fonts.ts`, loaded by the (auth) and (app) layouts only),
  arriving slowly (`auth-in`); a sent email replaces the form with "Check
  your email." and the address it went to. Their submit button is disabled
  until the page's code runs (`useHydrated`), as is `BeginSessionButton`, so
  an early tap is not silently lost. The emails Supabase sends are branded
  by `docs/email-templates/` (custom SMTP removes Supabase's footer). The certificate and a
  matter's case file stay cream paper inside it. The Advocacy Studio is on
  Learn, not in the menu.
  Use the tokens, never fixed Tailwind colours, or a page breaks in one look.
- **Content security policy** (`src/lib/security/csp.ts`, set by
  `src/middleware.ts`): scripts run only with a nonce minted per request, so
  every page must render per request (the root layout awaits `connection()`);
  a page built ahead of time shows but nothing on it works. A new outside host
  (a video site, a logo, a payment page) needs adding there, and frame-src is
  built from `src/lib/lessons/embed.ts`. Downloads and the cartoon keep their
  own stricter policy in `next.config.ts`.
- Verified on 21 October 2026 at commit `a58d35f` (after 0052): 692 unit and
  contract tests, 621 schema guarantees against a real Postgres (fresh, and
  SETUP then UPDATE again), 62 integration tests on a throwaway Supabase
  (`npm run test:integration`, twice, each on a freshly created database,
  the seventeen after-update checks OK on each), and the update rehearsed
  from the live site's schema (`rehearse-update.sh b0161d8`, seventeen OK
  after each of three pastes). The five-device sweep (485 combinations) and
  the 144 page states at 320 to 430px were last run at `65d5fc4`, before the
  content-expiry work, which changed no layout but the "Not marked" panel.
  None failed or was skipped. Contract tests are
  mutation-tested; keep it that way.
- Uploads are capped at 4MB because Vercel refuses a request over about 4.5MB
  before the app sees it; the forms check before sending. The Advocacy
  Studio is the exception: its recordings go from the browser straight to
  Storage through a signed upload link (0053).
- The two marked exercises are checked by `npm run qa:marker`, which drives the
  real pages with `/claude` stubbed. It exists because the drafting exercise
  returned a bare 504 on a good letter and nothing caught it: rendering a page
  is not pressing its button.
- **The gate: the review queue is written but not verified.** This is the only
  thing standing between the app and being real. It is lawyer time and it
  cannot be delegated to a model. Do not let building crowd it out.
- `npm run plan:review [-- MY|AU]` sorts it into the three piles it actually
  is: sign from experience, check the citation, find a citation first. Malaysia
  is 27 signable today, 42 behind 38 sources, 12 blocked. Australia is 67, 36
  behind 35 sources, 19 blocked. The 27 are the shortest path to a live
  Malaysian module, after which `questionsOpen.MY` in the site's `config.js`
  flips to true.
- `npx tsx scripts/make-coach.ts them@theirfirm.com` grants the coach role, and
  they must sign up themselves first: a sign-off records who decided, and that
  is worth nothing if the account was not theirs.
- Account creation on the joining path needs a real Supabase project and is not
  covered by the mock, so it wants one throwaway invitation before a real one.

## Working here

```bash
npm run typecheck && npm run lint && npm test && npm run build
npm run build:sql                  # after touching supabase/migrations/
npm run qa:devices                 # see tools/visual-qa/README.md

# The static site checks want it served first:
#   python3 -m http.server 8466 --directory ../lawgistics-site
npm run qa:site && npm run qa:a11y && npm run qa:marker
psql "$DATABASE_URL" -f supabase/tests/schema-guarantees.sql
```

Read `README.md` before changing anything: it explains the reasoning, not just
the structure. The commit messages carry the *why* and are worth reading when a
decision looks strange, because most of the strange ones were deliberate.

When adding anything that produces a record a firm might rely on, add a schema
guarantee for it, and plant a deliberate error to prove the test catches it.

- **Reading aloud and ElevenLabs** (`0057`, the owner, November 2026). Three
  uses, all optional and off until the keys are set. (1) Studio transcription:
  `STUDIO_TRANSCRIBE_PROVIDER=elevenlabs` with `ELEVENLABS_API_KEY` (Scribe);
  never chosen by default, and the consent notice version moved to `2026-11b`
  so people are asked again. (2) A "Listen" button on lesson steps and the daily
  fact, served by `GET /api/speak` (signed in, with access), which needs
  `ELEVENLABS_API_KEY` and `ELEVENLABS_VOICE_ID` (optional
  `ELEVENLABS_TTS_MODEL`). Audio is made once and kept in the private `speech`
  bucket (no policies, server only) keyed by a hash of the words, voice and
  model, so cost follows the amount of content, not plays.

- **Installable app and the icon** (November 2026). `src/app/manifest.ts`
  makes the site installable (standalone, starts at `/dashboard`); icons are
  PNGs from `/pwa-icon/{180,192,512}`, drawn by `src/lib/brand-mark.ts` (scales
  of justice, cream and gold on the brand navy; a deployment that sets its own
  accent keeps its own letter). The manifest and icons are outside the
  middleware matcher so a signed-out browser can read them. No service worker
  yet, so it needs a connection, as the site does.

- **Ask a question** (`0058`) was built and then **removed** at the owner's
  request (November 2026: "The ask a question just looks stupid ... let's just
  delete that"). The box, `/api/ask` and `src/lib/ask` are gone. The
  `ask_usage` table stays in the database, empty and server only; dropping it
  would need its own migration.
- **"Coach" is now "Work"** in the menu (the owner: "what the hell's coach?").
  The header, the phone's bottom menu, the tour and Today say Work; the page is
  "Work from your lawyers". The staff role is still called coach.

- **The urgent injunction** (the owner, November 2026: "The Four Intelligences
  Module", module 1 of five; the owner's own pilot plan is to build it alone and
  try it on the trainees and interns before the other four). One legal task as
  one story over six screens (the brief, the law, the pressure point, the
  people, the setback, the debrief): `urgent-injunction-my` in `modules.ts`, its
  lesson in `WORKED_LESSONS` (`lessons.ts`; a story from the start, so nothing
  for it to replace), its area `urgent-applications` in `WORKED_TASK_DOMAINS`
  (left out of the diagnostic and Malaysian only, `NOT_KNOWLEDGE_DOMAINS`) and
  14 questions in `questions/urgent-injunction-my.ts`, six on the law and eight
  on the client, the people and the setback. All AI-drafted and unsigned: the
  law is the owner's starting outline (Order 29 of the Rules of Court 2012, the
  American Cyanamid approach, full and frank disclosure) and a Malaysian
  litigator must check every rule and case before anyone but staff sees it.
  The outline's sub-rule numbers and the lapse period of a without-notice order
  are deliberately NOT stated anywhere (a test checks). The owner's build rules
  are tested: no lesson or question leads with IQ, EQ, SQ or AQ, the "80 per
  cent" claim is not used, the strands are never called measured
  intelligences. The writing and voice tasks the story asks for are done on
  paper or with a supervisor for now; nothing marks them (marking them on the
  Advocacy Studio is the next step, if the owner wants it). Modules 2 to 5
  (letter of demand, first client meeting, defence under a deadline, settlement)
  are not built.

- **The chronology** (the owner, November 2026: "AI does the junior work now.
  We train your juniors to check it"). The template for modules in four parts:
  the task done by hand once, what an AI tool does with it, what the tool
  missed, and what the lawyer adds. `ai-chronology-my` (`modules.ts`), its
  lesson in `WORKED_LESSONS` (invented facts, a supply dispute and forty
  emails), its area `checking-ai-work` in `WORKED_TASK_DOMAINS`, and 13
  situational questions in `questions/ai-chronology-my.ts` (one tentative:
  putting client documents into a public AI tool). It states no law (a test
  checks), so a senior lawyer's judgement signs it off; AI-drafted and unsigned
  like everything else, staff only until then. The other modules proposed with
  it (client intake, vulnerable clients, plain language, when AI is wrong) are
  not built: the owner's test is to run this one with the interns first.

- **Studio consent notice versions may end in a letter** (`0059`). The consent
  table refused "2026-11b" (0053 allowed only YYYY-MM), so every Studio choice
  failed with "Your choice could not be saved". Relaxed, nothing else changed.

- **Today made clearer** (the owner, November 2026: "its WAY to confusing").
  The navy "Your next task" card is gone from Today: it repeated the list's
  first line, which the list already marks "Up next". The learner tour no
  longer opens by itself (Account menu, Help, opens it). Learner pages, the
  tour and the feedback emails say "supervisor" where they said "coach";
  the Studio consent notice keeps its words, because changing them asks
  everybody to agree again. `NextTaskCard` and `nextTask` stay in the code
  (`nextTask` still picks the Up next line).
- **Learn and Work tidied** (the owner, November 2026: "tidy them"). Learn says
  once, under Modules, that "Not open yet" means a lawyer has not yet checked
  the questions, and each such module carries that small label instead of a
  sentence on every row. Work keeps tasks someone could still take ("You can
  take these") apart from tasks whose every place is taken ("Already full", at
  the end), and drops the "For everyone" pill from the learner's list (Admin
  still shows how many places a task has).

- **Studio self-review switch** (`0060`, the owner, November 2026: "change it
  so I can review my own work ... I just want to test something"; told why the
  rule exists, "remove it as I say"). Kept as a switch, not removed:
  `studio_settings.self_review_allowed`, off by default, readable by the server
  only and writable by nobody the app runs as, so it is turned on and off in the
  Supabase SQL editor. While it is on, a lawyer may review their own shared
  recording; the database stamps that review `self_review = true` and every page
  names it "(self-review, for testing)". Off again, the old rule holds
  exactly. Work-board hand-ins and practice files are unchanged.

- **The Modern Law School** (the owner's brief, December 2026: "editorial
  sophistication of an independent design magazine, the precision of Linear,
  the credibility of Harvey, the immersion of MasterClass"; no gavels, no
  scales, no purple, no generic SaaS cards). Phase one: the design system and
  Today. **Tokens** (`.theme-paper` in `globals.css`): warm ivory paper
  (#f4f1ea), midnight navy ink (#0e1a2b), charcoal, and one muted chartreuse
  (`chartreuse` #c5cb6a, and the old `periwinkle` names now carry it) for what
  is current, selected or in progress; thin rules instead of shadows; corners
  2 to 4px. **Type** (`layout.tsx`): Instrument Serif for headlines (one weight,
  never bolded), Geist for the interface, IBM Plex Mono (`font-mono`, and every
  `.eyebrow`) for numbers, dates, metadata and references. **Today**: a
  masthead (the date as a reference, the greeting set large with the name in
  italic, a three-figure ledger, and `DeskMark`, an abstract drawing of a
  document's clauses with the current one in chartreuse), then "On your desk"
  (the list as a docket: mono numbers, hairlines, a chartreuse rule on the line
  to do first) with the morning video under it, and the supervisor's note set
  as marginalia beside it on a wide screen and above the desk on a phone. Every
  other page took the new tokens unchanged; their own compositions are the
  next phase. The scales app icon predates the brief and is a candidate to
  change.
