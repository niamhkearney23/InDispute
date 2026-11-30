-- =============================================================================
-- Litigation Academy: update an existing database
-- =============================================================================
-- Paste this whole file into the Supabase SQL editor and run it.
--
-- Use this one if you have set the app up before and the database already has
-- tables in it. Use SETUP.sql instead only on a brand new, empty project.
--
-- Running this more than once is safe. Every statement in it checks first, so
-- if you have already applied some of these it will apply the rest and leave
-- what is there alone. Nothing in it deletes anything.
--
-- Generated from supabase/migrations/. Do not edit by hand.
--
-- Contains, in order:
--   0004_malaysia.sql
--   0005_court_hierarchy_questions.sql
--   0006_signup_country.sql
--   0007_firm_modules.sql
--   0008_before_you_begin.sql
--   0009_joining.sql
--   0010_verification_expires.sql
--   0011_coach.sql
--   0012_coach_videos.sql
--   0013_restore_start_date_guard.sql
--   0014_avatars.sql
--   0015_certification.sql
--   0016_placement_dates.sql
--   0017_homework.sql
--   0018_learner_track.sql
--   0019_work_board.sql
--   0020_work_memos_messages_slots.sql
--   0021_invite_track_and_first_password.sql
--   0022_close_direct_writes.sql
--   0023_trainee_approval.sql
--   0024_second_audit.sql
--   0025_leaderboard.sql
--   0026_trainee_videos_and_comments.sql
--   0027_matters.sql
--   0028_draft_matters.sql
--   0029_email_work.sql
--   0030_access.sql
--   0031_tutor.sql
--   0032_lesson_signoffs.sql
--   0033_cartoon_avatar.sql
--   0034_trainee_answer_summary.sql
--   0035_relabel_questions.sql
--   0036_third_audit.sql
--   0037_firm_admin.sql
--   0038_jurisdiction_and_tutor.sql
--   0039_uploads_and_email.sql
--   0040_signoff_integrity.sql
--   0041_cohorts.sql
--   0042_firm_reports.sql
--   0043_account_erasure.sql
--   0044_publication_gate.sql
--   0045_erasure_hardening.sql
--   0046_content_gate.sql
--   0047_staff_two_step_in_database.sql
--   0048_signoff_guard_account_lookup.sql
--   0049_erasure_monitoring.sql
--   0050_morning_notes.sql
--   0051_lapsed_signoffs_and_truncate.sql
--   0052_content_expiry.sql
--   0053_advocacy_studio.sql
--   0054_studio_reads_via_server.sql
--   0055_diagnostic_questions.sql
--   0056_exams.sql
--   0057_speech_cache.sql
--   0058_ask_usage.sql
--   0059_notice_version_letter.sql
--   0060_studio_self_review.sql
-- =============================================================================


-- >>> 0004_malaysia.sql -------------------------------------------

-- =============================================================================
-- 0004  Malaysia
-- =============================================================================
-- Adds a second legal system. Australian and Malaysian civil procedure are
-- different bodies of law, so this is not a display preference: a learner is
-- only ever served questions from their own country, and onboarding asks which
-- one before it asks anything else.
--
-- Note on ordering. Postgres will not let a value added by ALTER TYPE ADD VALUE
-- be used in the same transaction that added it, and the combined SETUP.sql
-- runs every migration in one go. So this file adds the jurisdictions and does
-- not reference them anywhere below. The Malaysian defaults live in the
-- application, which is also where the country to jurisdiction mapping is
-- asserted by tests.
-- =============================================================================

alter type jurisdiction add value if not exists 'MY_GENERAL';
alter type jurisdiction add value if not exists 'MY_FEDERAL';
alter type jurisdiction add value if not exists 'MY_MALAYA';
alter type jurisdiction add value if not exists 'MY_SABAH_SARAWAK';

-- A freshly created enum may be used immediately; the restriction above applies
-- only to values added to an existing type.
do $$
begin
  if not exists (select 1 from pg_type where typname = 'country') then
    create type country as enum ('AU', 'MY');
  end if;
end
$$;

-- Every existing learner and every existing question is Australian, which is
-- what the default records. Nothing is guessed from the jurisdiction column,
-- because at this point nothing in the database can be anything else.
alter table public.profiles
  add column if not exists country country not null default 'AU';

alter table public.questions
  add column if not exists country country not null default 'AU';

alter table public.daily_facts
  add column if not exists country country not null default 'AU';

-- Selection filters on this on every session, for every learner.
create index if not exists questions_country_status_idx
  on public.questions (country, status);

create index if not exists daily_facts_country_status_idx
  on public.daily_facts (country, status);

-- The delivery view omits answer keys and is what learners read through. It has
-- to carry country too, or selection would have to join back to `questions`
-- and defeat the point of the view.
drop view if exists public.v_question_delivery;

create view public.v_question_delivery
with (security_invoker = false) as
select
  q.id                as question_id,
  q.slug,
  q.country,
  q.domain_id,
  d.slug              as domain_slug,
  d.name              as domain_name,
  qv.id               as question_version_id,
  qv.version,
  qv.question_type,
  qv.scenario,
  qv.stem,
  qv.options,
  qv.difficulty,
  qv.jurisdiction,
  qv.court
from public.questions q
join public.question_versions qv
  on qv.question_id = q.id and qv.is_current
join public.domains d on d.id = q.domain_id
where q.status = 'published';

revoke all on public.v_question_delivery from anon, authenticated;
grant select on public.v_question_delivery to authenticated;

comment on view public.v_question_delivery is
  'Questions as a learner may see them: no answer key, no explanation. Country '
  'is carried so a session can be filtered to one legal system without joining '
  'back to a table learners cannot read.';


-- >>> 0005_court_hierarchy_questions.sql --------------------------

-- =============================================================================
-- 0005  Court hierarchy questions
-- =============================================================================
-- A question type that draws the court hierarchy and asks the learner to pick a
-- court from it, rather than from a list of sentences.
--
-- Nothing else changes. The options are the courts and the answer key is the
-- right one, so grading, the immutable version history and the attempt ledger
-- are all untouched: this is a way of presenting a question, not a new way of
-- being right.
--
-- As in 0004, the new value is added here and used nowhere in this file, since
-- Postgres will not let a value added by ALTER TYPE ADD VALUE be used in the
-- transaction that added it, and SETUP.sql runs every migration in one go.
-- =============================================================================

alter type question_type add value if not exists 'court_hierarchy';


-- >>> 0006_signup_country.sql -------------------------------------

-- =============================================================================
-- 0006  Country chosen at signup
-- =============================================================================
-- The country question moves to the signup page, so a Malaysian visitor can see
-- the app covers them before deciding whether to create an account. Onboarding
-- still asks, pre-set to this answer, because it is the question that decides
-- what a learner is ever shown and it deserves confirming.
--
-- The value arrives in the auth user's metadata, which is written by the client
-- at signup. It is therefore untrusted: anything could be in there. It is
-- narrowed to 'MY' here, and anything else, including nothing, becomes 'AU'.
-- =============================================================================

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, display_name, country)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1)),
    case when new.raw_user_meta_data ->> 'country' = 'MY' then 'MY' else 'AU' end::country
  )
  on conflict (id) do nothing;

  insert into public.user_streaks (user_id) values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;


-- >>> 0007_firm_modules.sql ---------------------------------------

-- =============================================================================
-- Firm modules: the firm's own induction, in the firm's own words
-- =============================================================================
-- Everything in this database so far is content we wrote and we verify. A
-- firm's welcome and a firm's AI policy are neither. They are the firm's words,
-- about the firm's rules, and a firm will not accept somebody else writing them
-- or signing them off. So they live in their own tables, with their own
-- lifecycle, and they touch nothing that the training loop reads.
--
-- Three things follow from that, and they are the whole design:
--
--   * Firm content never enters the review queue. /admin/review exists to sign
--     off statements of law we are answerable for. A firm's policy is not a
--     statement of law and we are not answerable for it. There is deliberately
--     no verification_status column here.
--
--   * Firm content never enters the training pool. No spaced repetition, no
--     diagnostic, no mastery. An induction is a record that something was
--     covered on a date, not a skill to be strengthened.
--
--   * An acknowledgement is pinned to the version that was read. This is the
--     part a firm is actually buying. "Everyone has read the AI policy" is
--     worth nothing if the policy changed in March; what a firm needs to be
--     able to say is who has read the policy as it stands today. Publish a new
--     version and it is outstanding again for everyone, which is correct and
--     is the reason it is versioned rather than edited in place.
-- =============================================================================

do $$
begin
  if not exists (select 1 from pg_type where typname = 'firm_module_kind') then
    create type firm_module_kind as enum ('welcome', 'policy');
  end if;
end
$$;

create table if not exists public.firm_modules (
  id          uuid primary key default gen_random_uuid(),
  slug        text not null unique,
  name        text not null,
  summary     text not null default '',
  -- A welcome is read. A policy is read and acknowledged. The difference is
  -- whether finishing it produces a record with somebody's name on it.
  kind        firm_module_kind not null default 'policy',
  -- Null means everyone, and null is the default on purpose. A firm's own
  -- rules apply to whoever walks through the door, and this app already
  -- supports an Australian-trained intern sitting in a Malaysian firm. Scoping
  -- firm content by the country on a learner's account would hide the firm's
  -- AI policy from exactly the people most likely to need telling.
  country     country,
  required    boolean not null default true,
  position    integer not null default 0,
  published   boolean not null default false,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- `or replace` throughout the rest of this file, so the whole thing can be run
-- again on a database that already has some of it. The people setting this up
-- are not developers and will not know which half they already applied; a
-- second paste that errors halfway is worse than no guard at all.
create or replace trigger firm_modules_touch
  before update on public.firm_modules
  for each row execute function public.touch_updated_at();

create table if not exists public.firm_module_versions (
  id             uuid primary key default gen_random_uuid(),
  firm_module_id uuid not null references public.firm_modules (id) on delete cascade,
  version        integer not null,
  body           text not null,
  is_current     boolean not null default true,
  created_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  unique (firm_module_id, version)
);

-- One current version per module, enforced here rather than remembered in the
-- application. Two current versions means two different answers to "what does
-- the policy say", and the acknowledgements stop meaning anything.
create unique index if not exists firm_module_versions_current_idx
  on public.firm_module_versions (firm_module_id)
  where is_current;

create table if not exists public.firm_module_acknowledgements (
  id                     uuid primary key default gen_random_uuid(),
  user_id                uuid not null references auth.users (id) on delete cascade,
  -- restrict, not cascade. A version somebody has acknowledged cannot be
  -- deleted, and because deleting a module cascades to its versions, an
  -- acknowledged module cannot be deleted either. Unpublish it instead. A
  -- compliance record that disappears when somebody tidies up is not a record.
  firm_module_version_id uuid not null
    references public.firm_module_versions (id) on delete restrict,
  acknowledged_at        timestamptz not null default now(),
  unique (user_id, firm_module_version_id)
);

create index if not exists firm_ack_version_idx
  on public.firm_module_acknowledgements (firm_module_version_id);

-- The timestamp is the database's, not the client's. Without this a request
-- could name its own acknowledgement date, and the one column the whole record
-- rests on would be a value somebody chose.
create or replace function public.stamp_acknowledgement()
returns trigger language plpgsql as $$
begin
  new.acknowledged_at := now();
  return new;
end;
$$;

create or replace trigger firm_module_ack_stamp
  before insert on public.firm_module_acknowledgements
  for each row execute function public.stamp_acknowledgement();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.firm_modules                enable row level security;
alter table public.firm_module_versions        enable row level security;
alter table public.firm_module_acknowledgements enable row level security;

drop policy if exists firm_modules_read on public.firm_modules;
create policy firm_modules_read on public.firm_modules
  for select to authenticated using (published or public.is_admin());
drop policy if exists firm_modules_admin on public.firm_modules;
create policy firm_modules_admin on public.firm_modules
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- A learner reads the current version of a published module and nothing else.
-- Drafts and superseded versions are not theirs to see: a superseded policy is
-- the thing they must not be following.
drop policy if exists firm_module_versions_read on public.firm_module_versions;
create policy firm_module_versions_read on public.firm_module_versions
  for select to authenticated using (
    public.is_admin()
    or (
      is_current
      and exists (
        select 1 from public.firm_modules m
        where m.id = firm_module_id and m.published
      )
    )
  );
drop policy if exists firm_module_versions_admin on public.firm_module_versions;
create policy firm_module_versions_admin on public.firm_module_versions
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- Insert and select only, and no admin write policy at all. There is
-- deliberately no way through this API for a learner to withdraw an
-- acknowledgement or for an administrator to add one on someone's behalf. The
-- record says a named person pressed the button on a date, and it is worth
-- having only for as long as that stays true.
drop policy if exists firm_ack_insert_own on public.firm_module_acknowledgements;
create policy firm_ack_insert_own on public.firm_module_acknowledgements
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists firm_ack_select_own on public.firm_module_acknowledgements;
create policy firm_ack_select_own on public.firm_module_acknowledgements
  for select to authenticated using (user_id = auth.uid() or public.is_admin());


-- >>> 0008_before_you_begin.sql -----------------------------------

-- =============================================================================
-- Before you begin: the firm's pre-start checklist, and the person who oversees it
-- =============================================================================
-- 0007 let a firm write its own induction and recorded who had read it. This is
-- the other half, and it is the half a firm actually asks for: somebody starts
-- on a date, and before that date they must have read the right things and
-- signed the right documents, and a named person at the firm has to have
-- checked.
--
-- Four decisions shape this file:
--
--   * The app does not decide anybody is ready. It cannot. It cannot see a
--     signed NDA, it cannot see whether IT set up a mailbox, and it certainly
--     cannot see whether somebody understood a handbook. What it can do is put
--     the list in one place, record what each person has said and done, and
--     then hand the decision to a supervisor whose name goes on it. That is
--     what `onboarding_decisions` is.
--
--   * A person saying they have done something and the firm confirming it are
--     two different facts, and a checklist that conflates them is worth
--     nothing. "I have signed the NDA and posted it" is the joiner's claim.
--     "We have it" is the firm's. They live in two tables, both append-only,
--     because the gap between them is exactly what a supervisor is chasing.
--
--   * Clearing somebody with items still outstanding is allowed, and recorded
--     as such. Firms have real exceptions and a system that forbids them gets
--     worked around outside the system, which is worse than useless. So the
--     count of what was still outstanding is written into the decision itself
--     and cannot be tidied up afterwards.
--
--   * Nothing here is ever edited or deleted. Every table below is insert and
--     select only, for everyone, administrators included. A clearance given in
--     error is withdrawn by recording a withdrawal, not by removing the
--     clearance: the question a firm will one day be asked is not only "was
--     this person cleared" but "who cleared them, when, and what did they know".
-- =============================================================================

-- -----------------------------------------------------------------------------
-- When somebody begins
-- -----------------------------------------------------------------------------
-- Deliberately on the profile rather than in a separate table: a person has one
-- start date, and the whole of this feature is "what is outstanding before it".
alter table public.profiles
  add column if not exists starts_on date;

comment on column public.profiles.starts_on is
  'The date this person begins at the firm. Set by an administrator, not by them.';

-- A start date is the firm's fact about a person, not the person's own setting.
-- Someone who could move their own start date could clear their own deadline,
-- so this joins is_admin behind the existing guard. RLS cannot restrict columns,
-- which is why this is a trigger rather than a policy.
create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  -- The service role and the database owner are trusted: that is how the first
  -- administrator gets created (scripts/make-admin.ts). Everyone else, including
  -- an authenticated user editing their own row, is blocked.
  if new.is_admin is distinct from old.is_admin
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin may only be changed by an administrator';
  end if;

  if new.starts_on is distinct from old.starts_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'starts_on may only be changed by an administrator';
  end if;

  new.id := old.id;
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- The checklist
-- -----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_type where typname = 'firm_step_kind') then
    -- read: one of the firm's own modules from 0007, finished by acknowledging it.
    -- sign: a document that leaves the app entirely and comes back on paper.
    -- task: anything else the firm needs done. A mailbox, a bank form, a pass.
    create type firm_step_kind as enum ('read', 'sign', 'task');
  end if;
end
$$;

create table if not exists public.firm_steps (
  id             uuid primary key default gen_random_uuid(),
  slug           text not null unique,
  title          text not null,
  -- What the person has to actually do, in the firm's words. A checklist item
  -- with no instructions generates a question to somebody's supervisor, which
  -- is the cost this whole feature exists to remove.
  detail         text not null default '',
  kind           firm_step_kind not null default 'task',
  -- Set for a 'read' step and null for everything else, enforced below. A read
  -- step owns no content of its own: it points at a module from 0007 so that
  -- the versioning and the acknowledgement record already built there are the
  -- ones being used, rather than a second, weaker copy of them.
  firm_module_id uuid references public.firm_modules (id) on delete restrict,
  -- Whether the firm has to confirm this, over and above the person saying so.
  -- True for anything the firm can actually observe: a signed document arriving,
  -- a mailbox existing. False where the person's word is the only evidence
  -- there will ever be, and pretending otherwise would be theatre.
  needs_firm_check boolean not null default false,
  -- Null means everyone, as in 0007. An Australian-trained intern at a
  -- Malaysian firm signs the same NDA as everybody else.
  country        country,
  required       boolean not null default true,
  position       integer not null default 0,
  published      boolean not null default false,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),

  -- A read step must point at a module, and nothing else may.
  constraint firm_steps_module_matches_kind
    check ((kind = 'read') = (firm_module_id is not null)),

  -- Nobody confirms that somebody else read something. The acknowledgement is
  -- the record for a read step, and a supervisor ticking it as well would be
  -- adding a signature to a fact they cannot see.
  constraint firm_steps_no_check_on_reading
    check (kind <> 'read' or not needs_firm_check)
);

create or replace trigger firm_steps_touch
  before update on public.firm_steps
  for each row execute function public.touch_updated_at();

-- -----------------------------------------------------------------------------
-- What the person says they have done
-- -----------------------------------------------------------------------------
create table if not exists public.firm_step_declarations (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  firm_step_id uuid not null references public.firm_steps (id) on delete restrict,
  declared_at  timestamptz not null default now(),
  unique (user_id, firm_step_id)
);

create index if not exists firm_step_declarations_step_idx
  on public.firm_step_declarations (firm_step_id);

-- -----------------------------------------------------------------------------
-- What the firm has confirmed
-- -----------------------------------------------------------------------------
-- Separate from the declaration on purpose. The whole job of whoever oversees
-- this is the difference between the two lists, and merging them into one row
-- with a nullable column would make "they say they posted it" and "it arrived"
-- the same fact with a flag on it.
create table if not exists public.firm_step_confirmations (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  firm_step_id uuid not null references public.firm_steps (id) on delete restrict,
  -- Whose confirmation this is. restrict, because deleting the account of the
  -- person who checked the NDAs must not quietly empty the column that says
  -- somebody checked them.
  confirmed_by uuid not null references auth.users (id) on delete restrict,
  confirmed_at timestamptz not null default now(),
  unique (user_id, firm_step_id)
);

create index if not exists firm_step_confirmations_step_idx
  on public.firm_step_confirmations (firm_step_id);

-- -----------------------------------------------------------------------------
-- The decision
-- -----------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_type where typname = 'onboarding_decision') then
    create type onboarding_decision as enum ('cleared', 'withdrawn');
  end if;
end
$$;

-- An append-only log, not a status column. The current state is the most recent
-- row. Clearing somebody in error is undone by recording a withdrawal, which is
-- itself a dated act by a named person, because the alternative is a record
-- that can be made to have always said the right thing.
create table if not exists public.onboarding_decisions (
  id                uuid primary key default gen_random_uuid(),
  user_id           uuid not null references auth.users (id) on delete cascade,
  decision          onboarding_decision not null,
  decided_by        uuid not null references auth.users (id) on delete restrict,
  decided_at        timestamptz not null default now(),
  -- How many required items were still outstanding at the moment of the
  -- decision, counted by the server. A firm is allowed to clear somebody early
  -- and sometimes has to; what it is not allowed to do is have that look
  -- afterwards like everything had been done.
  outstanding_count integer not null default 0 check (outstanding_count >= 0),
  note              text not null default ''
);

create index if not exists onboarding_decisions_user_idx
  on public.onboarding_decisions (user_id, decided_at desc);

-- -----------------------------------------------------------------------------
-- Server-stamped timestamps
-- -----------------------------------------------------------------------------
-- As in 0007: the date is the entire evidentiary value of every table above, so
-- it is the database's and never the request's. Without these, a client could
-- name the date on which it signed an NDA.
create or replace function public.stamp_declared_at()
returns trigger language plpgsql as $$
begin
  new.declared_at := now();
  return new;
end;
$$;

create or replace trigger firm_step_declarations_stamp
  before insert on public.firm_step_declarations
  for each row execute function public.stamp_declared_at();

create or replace function public.stamp_confirmed_at()
returns trigger language plpgsql as $$
begin
  new.confirmed_at := now();
  return new;
end;
$$;

create or replace trigger firm_step_confirmations_stamp
  before insert on public.firm_step_confirmations
  for each row execute function public.stamp_confirmed_at();

create or replace function public.stamp_decided_at()
returns trigger language plpgsql as $$
begin
  new.decided_at := now();
  return new;
end;
$$;

create or replace trigger onboarding_decisions_stamp
  before insert on public.onboarding_decisions
  for each row execute function public.stamp_decided_at();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.firm_steps              enable row level security;
alter table public.firm_step_declarations  enable row level security;
alter table public.firm_step_confirmations enable row level security;
alter table public.onboarding_decisions    enable row level security;

drop policy if exists firm_steps_read on public.firm_steps;
create policy firm_steps_read on public.firm_steps
  for select to authenticated using (published or public.is_admin());
drop policy if exists firm_steps_admin on public.firm_steps;
create policy firm_steps_admin on public.firm_steps
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

-- A person declares their own steps and nobody else's, and cannot take a
-- declaration back. Insert and select only, with no admin write policy: an
-- administrator who could declare on somebody's behalf would turn "they told us
-- they had signed it" into something the firm had said to itself.
drop policy if exists firm_step_declarations_insert_own on public.firm_step_declarations;
create policy firm_step_declarations_insert_own on public.firm_step_declarations
  for insert to authenticated with check (user_id = auth.uid());
drop policy if exists firm_step_declarations_select_own on public.firm_step_declarations;
create policy firm_step_declarations_select_own on public.firm_step_declarations
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

-- Only an administrator confirms, only in their own name, and never afterwards.
-- `confirmed_by = auth.uid()` is the part that matters: without it an
-- administrator could write somebody else's name into the column that says who
-- checked, which is the one column the record is for.
drop policy if exists firm_step_confirmations_insert on public.firm_step_confirmations;
create policy firm_step_confirmations_insert on public.firm_step_confirmations
  for insert to authenticated
  with check (public.is_admin() and confirmed_by = auth.uid());
drop policy if exists firm_step_confirmations_select on public.firm_step_confirmations;
create policy firm_step_confirmations_select on public.firm_step_confirmations
  for select to authenticated using (user_id = auth.uid() or public.is_admin());

-- Same shape, and for the same reason. A person may read the decision made
-- about them, which is not a courtesy: being cleared to begin work, or not, is
-- a thing they are entitled to see.
drop policy if exists onboarding_decisions_insert on public.onboarding_decisions;
create policy onboarding_decisions_insert on public.onboarding_decisions
  for insert to authenticated
  with check (public.is_admin() and decided_by = auth.uid());
drop policy if exists onboarding_decisions_select on public.onboarding_decisions;
create policy onboarding_decisions_select on public.onboarding_decisions
  for select to authenticated using (user_id = auth.uid() or public.is_admin());


-- >>> 0009_joining.sql --------------------------------------------

-- =============================================================================
-- Joining: the firm starts the process, not the joiner
-- =============================================================================
-- 0008 gave a joiner a checklist and gave the firm somebody to oversee it, but
-- it still assumed the joiner had found the sign-up page and made an account
-- by themselves, and that somebody at the firm had then found them in a list
-- and typed in a start date. That is not "everyone joins through the app",
-- it is "everyone joins, and then the app finds out".
--
-- So the firm invites them. An administrator enters a name, an email and a
-- start date, and gets a link. The person opens it, sets a password, and lands
-- on their own checklist with their start date already on it. There is one
-- path into the firm and it runs through here.
--
-- What that means for this table:
--
--   * The link is the credential, so the token is never stored. Only a SHA-256
--     hash of it is, exactly as a password would be. Somebody who gets read
--     access to this table gets a list of hashes and no way into anybody's
--     account.
--
--   * The invitation carries the email, the name, the country and the start
--     date. None of those are asked for on the joining form, because a form
--     that asked would let whoever held the link decide who they were joining
--     as, and the start date is the firm's fact about somebody rather than
--     theirs.
--
--   * There is deliberately no column here that could grant administrator
--     rights. An invitation is the least privileged thing in this database and
--     it is handed to people who do not work here yet.
-- =============================================================================

create table if not exists public.joiner_invitations (
  id            uuid primary key default gen_random_uuid(),
  -- SHA-256 of the token, hex. The token itself exists only in the link.
  token_hash    text not null unique,
  email         text not null,
  display_name  text not null default '',
  -- Nullable, because a firm does not always know the start date when it makes
  -- the offer, and an invitation that had to wait for one would be sent late.
  starts_on     date,
  country       country not null default 'AU',
  invited_by    uuid not null references auth.users (id) on delete restrict,
  invited_at    timestamptz not null default now(),
  -- A link that works forever is a credential nobody remembers issuing.
  expires_at    timestamptz not null default now() + interval '14 days',
  accepted_at   timestamptz,
  accepted_by   uuid references auth.users (id) on delete set null,
  revoked_at    timestamptz,

  -- An invitation cannot be both taken up and called back.
  constraint joiner_invitations_one_outcome
    check (accepted_at is null or revoked_at is null),
  -- If it was accepted, we know by whom.
  constraint joiner_invitations_accepted_by_known
    check ((accepted_at is null) = (accepted_by is null))
);

-- One live invitation per person. Without this, resending an invitation twice
-- leaves two working links, and revoking the one somebody remembers sending
-- does not close the door. Case-insensitive, because nobody types their own
-- email address the same way twice.
create unique index if not exists joiner_invitations_pending_email_idx
  on public.joiner_invitations (lower(email))
  where accepted_at is null and revoked_at is null;

create index if not exists joiner_invitations_pending_idx
  on public.joiner_invitations (invited_at desc)
  where accepted_at is null and revoked_at is null;

-- The dates are the database's, as everywhere else in this feature. An
-- invitation that could name its own expiry is not an expiry.
create or replace function public.stamp_invited_at()
returns trigger language plpgsql as $$
begin
  new.invited_at := now();
  -- Only on insert: an administrator extending an expiry later is a legitimate
  -- thing to do, and this trigger does not run on update anyway.
  if new.expires_at is null or new.expires_at > now() + interval '30 days' then
    new.expires_at := now() + interval '14 days';
  end if;
  new.accepted_at := null;
  new.accepted_by := null;
  new.revoked_at := null;
  return new;
end;
$$;

create or replace trigger joiner_invitations_stamp
  before insert on public.joiner_invitations
  for each row execute function public.stamp_invited_at();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.joiner_invitations enable row level security;

-- Administrators only, and nobody else at all. There is deliberately no policy
-- letting a signed-in learner read this table: the hashes are useless to them,
-- but the list of who is about to join a firm and when is not nothing, and
-- there is no reason for anybody but an administrator to have it.
--
-- The joining page itself is opened by somebody with no account, so it is read
-- through the service role rather than by a policy here. That is the same
-- pattern the rest of the app uses for work a signed-out visitor must do, and
-- it is why the token is hashed: the lookup is by hash, so the page cannot be
-- made to return a row by anybody who has not been given the link.
drop policy if exists joiner_invitations_admin on public.joiner_invitations;
create policy joiner_invitations_admin on public.joiner_invitations
  for all to authenticated
  using (public.is_admin()) with check (public.is_admin());


-- >>> 0010_verification_expires.sql -------------------------------

-- =============================================================================
-- Verification expires, so the record stays true for as long as the firm has it
-- =============================================================================
-- Until now, `human_verified` was permanent. A lawyer signed an item off once
-- and it stayed signed off, for good.
--
-- That is fine for a demonstration and wrong for something a firm keeps. Rules
-- of court are amended. Practice notes are reissued. The Bar Council replaced
-- its 2023 AI circular in 2025. None of that touches a verification stamp, so
-- the longer the app runs the more of its content is confidently wrong, and the
-- stamp that was the whole point becomes the thing doing the damage: an item
-- nobody has checked at least looks unchecked.
--
-- So a verification now has a date it runs out on, and when it does the item
-- goes back into the queue by itself. Three things follow:
--
--   * The reviewer chooses how long it holds. They are the only one who knows
--     whether they just verified that the plaintiff bears the onus of proof or
--     that a filing fee is RM 100. A regex cannot tell those apart and should
--     not try; the queue's risk score only picks the default.
--
--   * A verified row cannot exist without a date. Enforced by a trigger rather
--     than a constraint, so rows written before this migration are repaired on
--     the way past instead of rejected.
--
--   * Losing verification clears the date. An item that was flagged is not
--     "verified until March", it is not verified.
-- =============================================================================

alter table public.question_versions
  add column if not exists review_due_on date;

alter table public.daily_facts
  add column if not exists review_due_on date;

comment on column public.question_versions.review_due_on is
  'When this verification runs out and the item returns to the review queue.';
comment on column public.daily_facts.review_due_on is
  'When this verification runs out and the item returns to the review queue.';

-- -----------------------------------------------------------------------------
-- No verification without an expiry
-- -----------------------------------------------------------------------------
-- A default rather than a rule: twelve months is what the application sends
-- when nobody chooses, and this is the backstop for anything that reaches the
-- table another way.
create or replace function public.stamp_review_due()
returns trigger language plpgsql as $$
begin
  if new.verification_status = 'human_verified' then
    if new.review_due_on is null then
      new.review_due_on := current_date + interval '12 months';
    end if;
  else
    -- Not verified means not verified. Carrying the old date forward would
    -- leave a flagged item looking like it had been signed off until March.
    new.review_due_on := null;
  end if;
  return new;
end;
$$;

create or replace trigger question_versions_review_due
  before insert or update on public.question_versions
  for each row execute function public.stamp_review_due();

create or replace trigger daily_facts_review_due
  before insert or update on public.daily_facts
  for each row execute function public.stamp_review_due();

-- Anything signed off before this migration existed. Given a year from today
-- rather than backdated: the sign-off was real, it simply had no end date, and
-- inventing one in the past would put the whole bank into the queue at once and
-- teach everybody to ignore it.
update public.question_versions
  set review_due_on = current_date + interval '12 months'
  where verification_status = 'human_verified' and review_due_on is null;

update public.daily_facts
  set review_due_on = current_date + interval '12 months'
  where verification_status = 'human_verified' and review_due_on is null;

-- -----------------------------------------------------------------------------
-- Finding what has lapsed
-- -----------------------------------------------------------------------------
create index if not exists question_versions_review_due_idx
  on public.question_versions (review_due_on)
  where verification_status = 'human_verified';

create index if not exists daily_facts_review_due_idx
  on public.daily_facts (review_due_on)
  where verification_status = 'human_verified';


-- >>> 0011_coach.sql ----------------------------------------------

-- =============================================================================
-- The coach: a lawyer who signs content off and watches their people, and who
-- is not handed the keys to the product to do it
-- =============================================================================
-- There was one permission flag, `is_admin`, and it meant everything: sign off
-- questions, rewrite questions, invite people, edit the firm's own documents,
-- run setup. Fine while the only administrator was the person who built it.
--
-- It stops being fine the moment a firm buys this. The lawyer who supervises
-- the paralegals is not a one-off reviewer who signs a batch and leaves. They
-- are the coach. They log in every week, they decide whether content is sound,
-- and they decide whether a person is ready to be put in front of a client.
-- Giving them `is_admin` to do that hands them the question bank as well, and
-- an account with rights nobody intended is how a record a firm relies on stops
-- being reliable.
--
-- So there are two flags now.
--
--   * A coach signs content off, and records the supervisor decisions about
--     their own people. Those are judgements only a practitioner can make, and
--     they are the whole reason the role exists.
--
--   * A coach does not write content. Editing a question mints a new version
--     and clears its sign-off, so somebody who could both edit and verify could
--     rewrite an item and sign their own rewrite in one sitting, with the audit
--     trail showing an ordinary review. The queue already lets them flag an
--     item with a note saying what is wrong, and a flag without a note is
--     refused. That is the route: the coach says it is wrong, somebody else
--     changes it, and the two acts stay separate and attributable.
--
-- An administrator is a coach as well. Every place that asks "may this person
-- coach" gets yes for an administrator, because the alternative is an
-- administrator locked out of the review queue by a flag they did not set.
--
-- Neither flag can be granted from the browser. `is_admin` was already guarded
-- by a trigger, and the guard is widened to cover `is_coach` here, because a
-- coach who could promote themselves to coach could promote anybody.
-- =============================================================================

alter table public.profiles
  add column if not exists is_coach boolean not null default false;

comment on column public.profiles.is_coach is
  'May sign content off in the review queue and record supervisor decisions. '
  'Does not imply any right to write content. Administrators are coaches too, '
  'so read this through public.is_coach() rather than directly.';

-- SECURITY DEFINER for the same reason is_admin() is: policies on `profiles`
-- call it, and it must not recurse through their own RLS.
--
-- An administrator answers true. Every caller asks "may this person coach",
-- never "is this person only a coach", so folding the two together here means
-- no call site has to remember to check both and none can forget.
create or replace function public.is_coach()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select p.is_coach or p.is_admin from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

-- The privilege guard, widened. Same rule for both flags: only an existing
-- administrator may change them, and the service role and database owner are
-- trusted so the first administrator can be created at all.
--
-- Deliberately NOT security definer, unchanged from the original: this has to
-- see the *calling* role in `current_user`. Running it as its owner would make
-- every caller look like the database owner and the check would pass for
-- anyone.
create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.is_admin is distinct from old.is_admin
      or new.is_coach is distinct from old.is_coach)
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin and is_coach may only be changed by an administrator';
  end if;
  new.id := old.id;
  return new;
end;
$$;

-- Row Level Security is deliberately NOT widened for coaches.
--
-- Every page a coach uses is a server component reading through the service
-- role client, which bypasses RLS entirely and is gated by requireCoach() in
-- application code. Granting the browser session direct select on other
-- people's profiles would buy nothing, because nothing asks for it that way,
-- and would widen what a stolen session token reaches. The floor stays where
-- it is.


-- >>> 0012_coach_videos.sql ---------------------------------------

-- =============================================================================
-- Sessions: the coach's own teaching, published by the coach, watched by their
-- people at seven in the morning
-- =============================================================================
-- The training runs seven to eight, daily. Until now everything a learner could
-- open at seven was written months earlier by somebody who is not in the room:
-- our questions, our lessons, both compiled into the application and unchangeable
-- without a developer and a deployment.
--
-- The coach is in the room. They know what went wrong in court on Tuesday and
-- what the juniors got wrong last week, and they cannot put any of it in front
-- of anybody. That is the gap this closes. They record something, publish it,
-- and it is there the next morning.
--
-- Three decisions, and they are the design.
--
--   * A COACH MAY PUBLISH THESE, and that does not break the rule that a coach
--     may not write content. That rule is about the question bank: versioned,
--     immutable, carrying an answer key and a sign-off somebody is answerable
--     for, feeding a training engine that decides what a learner sees next.
--     A session is none of those things. It is the coach's own teaching, under
--     the coach's own name, that nobody signs off because nobody else is
--     standing behind it. Keeping the coach out of it would leave the person
--     who actually teaches these juniors unable to teach them.
--
--   * SESSIONS NEVER ENTER THE REVIEW QUEUE, for the same reason firm content
--     does not. The queue exists to sign off statements of law we are
--     answerable for. There is deliberately no verification_status here, and
--     there must not be one: a stamp saying a video had been checked, on a
--     recording nobody transcribed, would be the most misleading thing in the
--     product.
--
--   * SESSIONS NEVER ENTER THE TRAINING POOL. No spaced repetition, no
--     diagnostic, no mastery. Watching is not answering, and a system that
--     counted a video as evidence of a skill would be lying to a firm about
--     what its juniors can do.
--
-- The url is checked twice. Here, so a row that could frame an arbitrary page
-- cannot exist at all, and again in the application before it is rendered. An
-- iframe src is somebody else's page running inside ours, so the question is
-- never whether a link looks safe but whether we chose the host.
-- =============================================================================

create table if not exists public.coach_sessions (
  id           uuid primary key default gen_random_uuid(),
  title        text not null,
  -- What it covers, so somebody deciding whether to watch at seven in the
  -- morning can decide before pressing play rather than after four minutes.
  summary      text not null default '',
  url          text not null,

  -- Null means everyone. Unlike a question, which is always the law of exactly
  -- one place, a coach talking about how to run a file is often talking about
  -- craft that travels. Making them choose a country would push them to pick
  -- one rather than say "both", and the wrong half would never see it.
  country      country,

  -- The morning it belongs to. Nullable, because not everything is a daily
  -- session: some of it is a library somebody works through in their own time.
  -- When it is set, it is the day the session leads with.
  airs_on      date,

  published    boolean not null default false,

  -- Who put it there. Not decoration: this is somebody's teaching appearing in
  -- front of juniors under the firm's roof, and it should say whose.
  published_by uuid references auth.users (id) on delete set null,
  published_at timestamptz,

  position     integer not null default 0,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now()
);

-- The same allowlist the player enforces, as a constraint, so it holds against
-- anything that writes to this table rather than only against the one form that
-- is supposed to. Named hosts rather than a pattern: a rule clever enough to
-- match "any video site" is clever enough to match somewhere we did not choose.
alter table public.coach_sessions
  drop constraint if exists coach_sessions_url_host;
alter table public.coach_sessions
  add constraint coach_sessions_url_host check (
    url ~ '^https://(www\.)?(youtube\.com|youtube-nocookie\.com)/'
    or url ~ '^https://player\.vimeo\.com/'
  );

-- A published session must say who published it and when. Without this, "the
-- coach published it" is an assertion nobody can stand behind, which is the
-- same failure the whole product exists to avoid.
create or replace function public.stamp_coach_session()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.published and not coalesce(old.published, false) then
    new.published_at := now();
  elsif not new.published then
    new.published_at := null;
    new.published_by := null;
  end if;
  return new;
end;
$$;

create or replace trigger coach_sessions_stamp
  before insert or update on public.coach_sessions
  for each row execute function public.stamp_coach_session();

create or replace trigger coach_sessions_touch
  before update on public.coach_sessions
  for each row execute function public.touch_updated_at();

create index if not exists coach_sessions_airing_idx
  on public.coach_sessions (airs_on desc nulls last)
  where published;

alter table public.coach_sessions enable row level security;

-- A learner sees what is published and nothing else. A draft is the coach
-- part-way through writing a title.
drop policy if exists coach_sessions_read on public.coach_sessions;
create policy coach_sessions_read on public.coach_sessions
  for select to authenticated using (published or public.is_coach());

-- And a coach may write them. This is the one place in the product where that
-- is true, and it is deliberate: see the note at the top of this file.
drop policy if exists coach_sessions_write on public.coach_sessions;
create policy coach_sessions_write on public.coach_sessions
  for all to authenticated using (public.is_coach()) with check (public.is_coach());


-- >>> 0013_restore_start_date_guard.sql ---------------------------

-- =============================================================================
-- Restoring a guard that 0011_coach.sql silently deleted
-- =============================================================================
-- guard_profile_privileges() is redefined three times across this history:
-- 0001_init.sql wrote it to protect is_admin. 0008_before_you_begin.sql
-- redefined the whole function to protect starts_on as well, because a joiner
-- who could move their own start date could move their own deadline, and the
-- comment on that column says exactly that: "Set by an administrator, not by
-- them." 0011_coach.sql redefined the whole function again to add is_coach,
-- but it was written against 0001's version rather than 0008's, so the
-- starts_on clause was not carried forward. `create or replace function`
-- replaces the entire body: from the moment 0011 ran, a joiner could set their
-- own starts_on to whatever they liked, and nothing objected.
--
-- This was not caught by anything that ran before this was written, because
-- proving it needs a real Postgres: RLS and a trigger are exactly the two
-- things a mocked backend cannot exercise, and this repository's own schema
-- guarantee suite, which does run against real Postgres and does have a test
-- for precisely this, had apparently not been run against a real database
-- since 0011 was added. It was run here, deliberately, and found this on the
-- first attempt.
--
-- The lesson generalises past this one column: a function redefined by more
-- than one migration is redefining the WHOLE function, not adding to it, and
-- every migration that touches one has to be checked against the CURRENT body,
-- not the one it happened to have open. There is now a structural test for
-- that shape of mistake (tests/coach.test.ts), and this migration is the
-- immediate fix: restore the clause, keep everything 0011 added.
-- =============================================================================

create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.is_admin is distinct from old.is_admin
      or new.is_coach is distinct from old.is_coach)
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin and is_coach may only be changed by an administrator';
  end if;

  if new.starts_on is distinct from old.starts_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'starts_on may only be changed by an administrator';
  end if;

  new.id := old.id;
  return new;
end;
$$;


-- >>> 0014_avatars.sql --------------------------------------------

-- =============================================================================
-- Avatars: a person's own photo, on their own account
-- =============================================================================
-- Nothing in this product currently puts a face to a name. The one place that
-- would matter most is the coach's own session card, which already says whose
-- teaching it is; a photo next to that name is a real, honest detail rather
-- than a stock image standing in for one, which is why this is a photo people
-- upload of themselves rather than anything chosen for them.
--
-- A photo is not legal content and it is not a firm record, so it sits outside
-- every rule written for those: no version chain, no sign-off, no review queue.
-- It is closer to a display name than to a question. What it is not is free of
-- Row Level Security: a bucket that let anybody overwrite anybody else's file
-- would be a stranger's photo appearing under a different person's name, and
-- that is worse than no photo at all.
--
-- One file per person, at `{user_id}/avatar`, upsert on re-upload. The bucket
-- is public because a photo on a training page is not a secret and every place
-- it is shown, a plain <img src>, needs to load it without a session.
-- =============================================================================

alter table public.profiles add column if not exists avatar_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 5242880, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Anybody may look. The next three policies are the ones that matter: they are
-- what stops the read policy from being the only thing standing between one
-- person's account and another person's photo.
drop policy if exists avatars_read on storage.objects;
create policy avatars_read on storage.objects
  for select to public using (bucket_id = 'avatars');

-- Write access is scoped to the first path segment, which the application
-- always sets to the uploader's own id. Nobody, including a learner who has
-- read the source of the upload form, can write to a path that does not start
-- with their own auth.uid().
drop policy if exists avatars_write_own on storage.objects;
create policy avatars_write_own on storage.objects
  for insert to authenticated with check (
    bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text
  );

drop policy if exists avatars_update_own on storage.objects;
create policy avatars_update_own on storage.objects
  for update to authenticated
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text)
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

drop policy if exists avatars_delete_own on storage.objects;
create policy avatars_delete_own on storage.objects
  for delete to authenticated using (
    bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text
  );


-- >>> 0015_certification.sql --------------------------------------

-- =============================================================================
-- Certification: a coach's own trainees, on their own real cases
-- =============================================================================
-- Everything else in this schema is about people training on our questions, in
-- our diagnostic and skill map. This is not that. A coach who supervises
-- trainees at real firms, on real live files, needs somewhere to record what
-- each trainee has actually produced and how it graded, so that "this person
-- is certified" is something the coach can point at rather than remember.
--
-- The certification model itself (fifteen numbered work products, three grade
-- levels, a fixed rule for what counts as certified) is content the coach
-- designed, not something this schema invents or lets anybody edit: it lives
-- in code, in src/content/seed/certification-boxes.ts, the same way the court
-- hierarchies do. What this migration adds is only the register: who the
-- trainees are, and what they have been assessed on.
--
-- Two tables, both coach-owned in the same shape coach_sessions already is,
-- not the append-only shape onboarding_decisions is. The difference: an
-- onboarding decision is one person's accountability for another person's
-- clearance, and must never quietly change. This is a coach grading their own
-- trainee's own work, closer to a coach correcting their own published
-- session than to a decision about a third party's rights. A mis-graded entry
-- is fixed in place, the same way a coach fixes a session they already put up.
--
-- Trainees are not app users. They have no login, no profile, no row in
-- auth.users: they are lawyers at other firms whose supervisor happens to use
-- this app to keep the register. Everything here is reachable by a coach or
-- administrator only; a learner has no reason to see any of it and no policy
-- gives them one.
-- =============================================================================

do $$
begin
  if not exists (select 1 from pg_type where typname = 'certification_grade') then
    create type certification_grade as enum ('l1_observed', 'l2_assisted', 'l3_independent');
  end if;
end
$$;

create table if not exists public.certification_trainees (
  id         uuid primary key default gen_random_uuid(),
  full_name  text not null,
  firm_name  text not null,
  country    country not null default 'MY',
  notes      text not null default '',
  created_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace trigger certification_trainees_touch before update on public.certification_trainees
  for each row execute function public.touch_updated_at();

create table if not exists public.certification_entries (
  id                  uuid primary key default gen_random_uuid(),
  trainee_id          uuid not null references public.certification_trainees (id) on delete cascade,
  box_number          int not null check (box_number between 1 and 15),
  case_no             text not null,
  court_file_ref      text not null default '',
  case_type_stage     text not null default '',
  date_in             date not null default current_date,
  -- Nullable throughout: a box is often assigned before the draft comes back,
  -- and graded only once it does.
  draft_back          date,
  grade               certification_grade,
  -- The coach's own record that the intake screening in the brief (live file,
  -- client consent, no conflict) was actually done, not assumed.
  screening_confirmed boolean not null default false,
  note                text not null default '',
  created_by          uuid references auth.users (id) on delete set null,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now()
);

create or replace trigger certification_entries_touch before update on public.certification_entries
  for each row execute function public.touch_updated_at();

create index if not exists certification_entries_trainee_idx
  on public.certification_entries (trainee_id, box_number);

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.certification_trainees enable row level security;
alter table public.certification_entries enable row level security;

-- Coach-owned, the same shape as coach_sessions: is_coach() already covers an
-- administrator (see 0011_coach.sql), so this is deliberately not "or
-- is_admin()" as well.
drop policy if exists certification_trainees_write on public.certification_trainees;
create policy certification_trainees_write on public.certification_trainees
  for all to authenticated using (public.is_coach()) with check (public.is_coach());

drop policy if exists certification_entries_write on public.certification_entries;
create policy certification_entries_write on public.certification_entries
  for all to authenticated using (public.is_coach()) with check (public.is_coach());


-- >>> 0016_placement_dates.sql ------------------------------------

-- =============================================================================
-- Placement dates and an assigned essay topic
-- =============================================================================
-- The first piece of the placement program described in "Lawgistics
-- Academy: the brief": a learner on a fixed-length placement (Kuala Lumpur,
-- to start) has a start date and an end date, sits the diagnostic on day
-- one and again near the end, and the two skill maps sit side by side. Most
-- of that already existed: the diagnostic already supports being retaken,
-- and every sitting is already an immutable, timestamped snapshot in
-- diagnostic_results. What was missing is an end date to go with starts_on,
-- and somewhere to remember the one comparison essay topic assigned on day
-- one.
--
-- ends_on follows starts_on exactly: admin-only write, enforced by the same
-- trigger. That trigger has been redefined three times before this
-- migration (0001, 0008, 0011, restored by 0013 after 0011 silently dropped
-- 0008's clause). The lesson from that mistake is carried forward here: this
-- redefinition keeps every earlier clause and adds one.
-- =============================================================================

alter table public.profiles add column if not exists ends_on date;

comment on column public.profiles.ends_on is
  'The last day of a placement or program. Set by an administrator, not by '
  'them, for the same reason starts_on is: a person who could move their own '
  'end date could give themselves a longer, or shorter, placement than the '
  'one they were actually offered.';

alter table public.diagnostic_results
  add column if not exists essay_topic_slug text;

comment on column public.diagnostic_results.essay_topic_slug is
  'Set only on a learner''s first diagnostic, from their weakest priority '
  'domain. A later retake never reassigns it: the essay is set once, on day '
  'one, the same way the placement itself is.';

create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.is_admin is distinct from old.is_admin
      or new.is_coach is distinct from old.is_coach)
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin and is_coach may only be changed by an administrator';
  end if;

  if new.starts_on is distinct from old.starts_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'starts_on may only be changed by an administrator';
  end if;

  if new.ends_on is distinct from old.ends_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'ends_on may only be changed by an administrator';
  end if;

  new.id := old.id;
  return new;
end;
$$;


-- >>> 0017_homework.sql -------------------------------------------

-- =============================================================================
-- Daily homework
-- =============================================================================
-- The next piece of the placement program in "Lawgistics Academy: the
-- brief": four weeks of daily homework, one task per working day, tied to
-- the learner's own start date rather than to a firm-wide calendar.
--
-- A task here is something the person does in the firm, not something they
-- read about the law, so nothing in it needs a lawyer's sign-off and none of
-- it enters the review queue. The tasks themselves live in code
-- (src/content/seed/homework.ts) for the same reason the certification boxes
-- do: twenty fixed items that a firm adjusts once, not content anybody edits
-- in the app.
--
-- This table holds one fact and nothing else: that a person said they had
-- done day N. No marking, no confirmation, no upload. It is the same trust
-- model as an ordinary firm step that needs no firm check, and the same
-- append-only treatment, because it is a record a firm may later rely on to
-- show what an intern was set and what they said they did.
-- =============================================================================

create table if not exists public.homework_declarations (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,

  -- Which working day of their own placement, one to twenty. Bounded here and
  -- not merely in the application: a row for day 37 would be a record of
  -- homework that does not exist. Four weeks is twenty working days, and a
  -- longer program is a migration rather than a silently wider column.
  day         smallint not null check (day between 1 and 20),

  -- The task as it stood when they ticked it. If the firm rewrites day three
  -- next year, this row still says which task was actually done.
  task_slug   text not null,

  declared_at timestamptz not null default now(),

  unique (user_id, day)
);

create index if not exists homework_declarations_user_idx
  on public.homework_declarations (user_id, day);

-- As in 0008: the date is the whole evidentiary value of the row, so it is
-- the database's and never the request's.
create or replace trigger homework_declarations_stamp
  before insert on public.homework_declarations
  for each row execute function public.stamp_declared_at();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.homework_declarations enable row level security;

-- Insert and select only, exactly as firm_step_declarations. There is no
-- update or delete policy for anybody, administrators included: an
-- administrator who could tick somebody's homework, or untick it, would turn
-- "they told us they had done it" into something the firm said to itself.
drop policy if exists homework_declarations_insert_own on public.homework_declarations;
create policy homework_declarations_insert_own on public.homework_declarations
  for insert to authenticated with check (user_id = auth.uid());

drop policy if exists homework_declarations_select_own on public.homework_declarations;
create policy homework_declarations_select_own on public.homework_declarations
  for select to authenticated using (user_id = auth.uid() or public.is_admin());


-- >>> 0018_learner_track.sql --------------------------------------

-- =============================================================================
-- Which programme somebody is on
-- =============================================================================
-- The signup and onboarding country question grows a third choice: a
-- litigation trainee, on a Malaysian firm's programme. It is recorded as its
-- own column rather than folded into career_stage, because it is not a stage
-- of a career: a trainee may be a student or a graduate, and the firm's
-- programme is a fact about the placement, not the person.
--
-- For now a trainee is shown the same things as any Malaysian learner. The
-- column exists so the app knows who they are before it starts treating them
-- differently, and so a firm reading a roster can tell its trainees from
-- everyone else who happened to pick Malaysia.
--
-- Self-service, like country: the person says which programme they are on,
-- and the firm's confirmations and placement dates remain the firm's to set.
-- =============================================================================

do $$
begin
  if not exists (select 1 from pg_type where typname = 'learner_track') then
    create type learner_track as enum ('general', 'litigation_trainee');
  end if;
end
$$;

alter table public.profiles
  add column if not exists track learner_track not null default 'general';

comment on column public.profiles.track is
  'Which programme they are on. A litigation trainee is on a Malaysian firm''s '
  'programme; everyone else is general. Self-set, like country.';

-- The trainee programme is a Malaysian one, so the track has no meaning
-- against Australian law. Enforced here rather than in the forms alone: a
-- profile can be changed from more than one place, and every one of them
-- should get the same answer.
alter table public.profiles drop constraint if exists profiles_trainee_is_malaysian;
alter table public.profiles add constraint profiles_trainee_is_malaysian
  check (track <> 'litigation_trainee' or country = 'MY');

-- As in 0006: the values arrive in the auth user's metadata, written by the
-- browser, and are narrowed rather than trusted. Choosing the trainee track
-- also settles the country, so the constraint above cannot fail at signup.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  chosen_track learner_track :=
    case when new.raw_user_meta_data ->> 'track' = 'litigation_trainee'
      then 'litigation_trainee' else 'general' end;
begin
  insert into public.profiles (id, email, display_name, country, track)
  values (
    new.id,
    new.email,
    coalesce(new.raw_user_meta_data ->> 'display_name', split_part(new.email, '@', 1)),
    case
      when chosen_track = 'litigation_trainee' then 'MY'
      when new.raw_user_meta_data ->> 'country' = 'MY' then 'MY'
      else 'AU'
    end::country,
    chosen_track
  )
  on conflict (id) do nothing;

  insert into public.user_streaks (user_id) values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;


-- >>> 0019_work_board.sql -----------------------------------------

-- =============================================================================
-- The work board: a coach posts work, an intern puts their name on it, hands
-- it in, and the coach marks it
-- =============================================================================
-- Until now a coach could put a video in front of their juniors and nothing
-- else. This is the rest of what supervising actually looks like: here is a
-- piece of work, who is doing it, show me what you did, here is what I think.
--
-- Three tables and a bucket.
--
--   * work_posts is what the coach puts up. Two kinds: a task, which somebody
--     claims and hands in, and a material, which is a reading attached to a
--     session or a homework day and claimed by nobody. A post carries either
--     an uploaded file or a link to a document somewhere the firm already
--     keeps things (Google Drive, Docs), host-checked here and in the app.
--   * work_claims is a name on a piece of work. A post is either for one
--     person, and the first name wins, or for everyone, and each intern does
--     their own. Insert and select only: a name stays put.
--   * work_submissions is what was handed in, append-only for the intern.
--     Handing it in again is a new row. The coach marks a row in place, and a
--     trigger makes sure marking is the only thing that can change on it.
--
-- Every upload carries a declaration that it holds no client-identifying
-- information, checked true at the database and not merely by a tick box.
-- That declaration is how live-matter work is allowed on here at all: the
-- platform is not a document store, and nothing confidential is meant to
-- reach it.
--
-- Who sees what. A post is for litigation trainees unless the coach widens
-- it, and for one country unless the coach says both. The rule lives in one
-- SQL function, work_visible, used by every policy that needs it, so the app
-- never re-decides it in TypeScript.
-- =============================================================================

do $$
begin
  if not exists (select 1 from pg_type where typname = 'work_kind') then
    create type work_kind as enum ('task', 'material');
  end if;
  if not exists (select 1 from pg_type where typname = 'work_scope') then
    create type work_scope as enum ('one', 'everyone');
  end if;
  if not exists (select 1 from pg_type where typname = 'work_verdict') then
    create type work_verdict as enum ('good', 'again');
  end if;
end
$$;

-- -----------------------------------------------------------------------------
-- What the coach puts up
-- -----------------------------------------------------------------------------
create table if not exists public.work_posts (
  id            uuid primary key default gen_random_uuid(),
  kind          work_kind not null default 'task',
  title         text not null,
  instructions  text not null default '',

  -- One or the other, or neither if the instructions are the whole task. The
  -- file is an object in the 'work' bucket; file_name is what the coach
  -- called it, so nobody is shown a storage path.
  file_path     text,
  file_name     text,
  link_url      text,

  scope         work_scope not null default 'one',
  trainees_only boolean not null default true,
  -- Null means both countries, as coach_sessions.
  country       country,
  -- Information for the intern, not a rule for the database: a late
  -- submission is still a record, and is shown as late.
  due_on        date,

  -- Where it hangs, if anywhere: under a session, or under one of the twenty
  -- homework days. A post can stand on its own on the board as well.
  session_id    uuid references public.coach_sessions (id) on delete set null,
  homework_day  smallint check (homework_day between 1 and 20),

  published     boolean not null default false,
  published_at  timestamptz,
  posted_by     uuid references auth.users (id) on delete set null,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);

-- Named hosts, as the video allowlist is, checked here and again in the app:
-- a link on a training page is somewhere we are sending a junior, so the
-- question is whether we chose the destination.
alter table public.work_posts
  drop constraint if exists work_posts_link_host;
alter table public.work_posts
  add constraint work_posts_link_host check (
    link_url is null or link_url ~ '^https://(drive|docs)\.google\.com/'
  );

create or replace function public.stamp_work_post()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.published and not coalesce(old.published, false) then
    new.published_at := now();
  elsif not new.published then
    new.published_at := null;
  end if;
  return new;
end;
$$;

create or replace trigger work_posts_stamp
  before insert or update on public.work_posts
  for each row execute function public.stamp_work_post();

create or replace trigger work_posts_touch
  before update on public.work_posts
  for each row execute function public.touch_updated_at();

create index if not exists work_posts_board_idx
  on public.work_posts (published, country, trainees_only);

create index if not exists work_posts_session_idx
  on public.work_posts (session_id)
  where session_id is not null;

create index if not exists work_posts_homework_idx
  on public.work_posts (homework_day)
  where homework_day is not null;

-- Whether the person asking can see a post. Security definer so the read of
-- profiles inside a policy does not go back through profiles' own policies,
-- the same reason is_coach() is. Coalesced, so somebody with no profile row
-- sees nothing rather than a null that some caller mistakes for true.
create or replace function public.work_visible(post public.work_posts)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select post.published
        and (post.country is null or post.country = p.country)
        and (not post.trainees_only or p.track = 'litigation_trainee')
       from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

-- -----------------------------------------------------------------------------
-- A name on a piece of work
-- -----------------------------------------------------------------------------
create table if not exists public.work_claims (
  id         uuid primary key default gen_random_uuid(),
  -- restrict, not cascade: a coach withdraws a post by unpublishing it, and
  -- no script gets to make an intern's record vanish by deleting the post.
  post_id    uuid not null references public.work_posts (id) on delete restrict,
  user_id    uuid not null references auth.users (id) on delete cascade,
  claimed_at timestamptz not null default now(),
  unique (post_id, user_id)
);

create index if not exists work_claims_post_idx
  on public.work_claims (post_id);

-- First name wins on a post that is for one person. Security definer, and it
-- has to be: run as the intern, the lock would need an update policy on
-- work_posts they do not have, and the count of other people's claims would
-- be hidden by the select policy, so both checks would come back empty
-- exactly when they matter. As the owner, both reads are honest, and the
-- rule holds for the service role too. The lock on the post row is what
-- stops two interns clicking at the same moment from both getting it.
create or replace function public.guard_work_claim()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  post public.work_posts%rowtype;
begin
  select * into post from public.work_posts where id = new.post_id for update;
  if not found then
    raise exception 'That piece of work does not exist';
  end if;
  if post.kind <> 'task' then
    raise exception 'A material is for reading, not for claiming';
  end if;
  if post.scope = 'one'
     and exists (select 1 from public.work_claims where post_id = new.post_id) then
    raise exception 'This piece of work already has somebody''s name on it';
  end if;
  -- The date is the record, so it is the database's and never the request's.
  new.claimed_at := now();
  return new;
end;
$$;

create or replace trigger work_claims_guard
  before insert on public.work_claims
  for each row execute function public.guard_work_claim();

-- How many names are on each post, and nothing else. An intern deciding
-- whether a piece of work is still open needs the number and must not see
-- the names, which the select policy on work_claims keeps to their own. A
-- view runs as its owner rather than as the person reading it, so this is
-- the one deliberate window through that policy, and it is a count.
drop view if exists public.work_claim_counts;
create view public.work_claim_counts as
select post_id, count(*)::integer as claims
from public.work_claims
group by post_id;

grant select on public.work_claim_counts to authenticated;

-- -----------------------------------------------------------------------------
-- What was handed in
-- -----------------------------------------------------------------------------
create table if not exists public.work_submissions (
  id             uuid primary key default gen_random_uuid(),
  post_id        uuid not null references public.work_posts (id) on delete restrict,
  user_id        uuid not null references auth.users (id) on delete cascade,
  file_path      text not null,
  file_name      text not null default '',
  note           text not null default '',
  -- Checked true here, not only by the tick box on the form. A row that
  -- says the work was not de-identified cannot exist.
  declared_clean boolean not null check (declared_clean),
  submitted_at   timestamptz not null default now(),

  -- The marking. Nullable until the coach has looked.
  verdict        work_verdict,
  feedback       text not null default '',
  marked_by      uuid references auth.users (id) on delete set null,
  marked_at      timestamptz
);

create index if not exists work_submissions_post_idx
  on public.work_submissions (post_id, user_id, submitted_at desc);

create or replace function public.stamp_work_submission()
returns trigger language plpgsql set search_path = public as $$
begin
  new.submitted_at := now();
  return new;
end;
$$;

create or replace trigger work_submissions_stamp
  before insert on public.work_submissions
  for each row execute function public.stamp_work_submission();

-- A submission is what was handed in. Marking it is the only thing that may
-- change afterwards, and the mark carries its own date, stamped here rather
-- than trusted from the request, as every other date in the firm half is.
create or replace function public.guard_work_mark()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.id is distinct from old.id
     or new.post_id is distinct from old.post_id
     or new.user_id is distinct from old.user_id
     or new.file_path is distinct from old.file_path
     or new.file_name is distinct from old.file_name
     or new.note is distinct from old.note
     or new.declared_clean is distinct from old.declared_clean
     or new.submitted_at is distinct from old.submitted_at then
    raise exception 'A submission is what was handed in; only the marking may change';
  end if;
  if new.verdict is distinct from old.verdict
     or new.feedback is distinct from old.feedback then
    new.marked_at := now();
  end if;
  return new;
end;
$$;

create or replace trigger work_submissions_guard
  before update on public.work_submissions
  for each row execute function public.guard_work_mark();

-- -----------------------------------------------------------------------------
-- Row Level Security
-- -----------------------------------------------------------------------------
alter table public.work_posts       enable row level security;
alter table public.work_claims      enable row level security;
alter table public.work_submissions enable row level security;

-- A post is seen by the people it is for, by every coach, and by anybody who
-- already put their name on it. The last clause is what lets a coach
-- unpublish a post to stop new claims without hiding it from somebody who
-- has already handed work in against it.
drop policy if exists work_posts_read on public.work_posts;
create policy work_posts_read on public.work_posts
  for select to authenticated using (
    public.work_visible(work_posts)
    or public.is_coach()
    or exists (
      select 1 from public.work_claims c
      where c.post_id = work_posts.id and c.user_id = auth.uid()
    )
  );

-- And a coach may write them, as with sessions.
drop policy if exists work_posts_write on public.work_posts;
create policy work_posts_write on public.work_posts
  for all to authenticated using (public.is_coach()) with check (public.is_coach());

-- Your own name, on a task you can actually see. Insert and select only, for
-- everybody: nobody, including an administrator, takes a name off.
drop policy if exists work_claims_read on public.work_claims;
create policy work_claims_read on public.work_claims
  for select to authenticated using (user_id = auth.uid() or public.is_coach());

drop policy if exists work_claims_insert_own on public.work_claims;
create policy work_claims_insert_own on public.work_claims
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.work_posts p
      where p.id = work_claims.post_id and p.kind = 'task' and public.work_visible(p)
    )
  );

-- Your own work, on something you put your name on. The intern never edits
-- or removes a submission; a coach may mark it, and the trigger above keeps
-- that to the marking columns.
drop policy if exists work_submissions_read on public.work_submissions;
create policy work_submissions_read on public.work_submissions
  for select to authenticated using (user_id = auth.uid() or public.is_coach());

drop policy if exists work_submissions_insert_own on public.work_submissions;
create policy work_submissions_insert_own on public.work_submissions
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.work_claims c
      where c.post_id = work_submissions.post_id and c.user_id = auth.uid()
    )
  );

drop policy if exists work_submissions_mark on public.work_submissions;
create policy work_submissions_mark on public.work_submissions
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

-- -----------------------------------------------------------------------------
-- The bucket
-- -----------------------------------------------------------------------------
-- Private, unlike avatars. Nobody reads it with a bare URL: the server checks
-- the row through the policies above and hands out a short-lived signed
-- link. Coaches write under posts/, an intern writes under their own folder
-- of submissions/, and only a coach may list or read objects directly.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('work', 'work', false, 20971520, array[
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'image/jpeg',
  'image/png'
])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists work_read_coach on storage.objects;
create policy work_read_coach on storage.objects
  for select to authenticated using (bucket_id = 'work' and public.is_coach());

drop policy if exists work_posts_insert_coach on storage.objects;
create policy work_posts_insert_coach on storage.objects
  for insert to authenticated with check (
    bucket_id = 'work' and (storage.foldername(name))[1] = 'posts' and public.is_coach()
  );

drop policy if exists work_posts_update_coach on storage.objects;
create policy work_posts_update_coach on storage.objects
  for update to authenticated
  using (bucket_id = 'work' and (storage.foldername(name))[1] = 'posts' and public.is_coach())
  with check (bucket_id = 'work' and (storage.foldername(name))[1] = 'posts' and public.is_coach());

drop policy if exists work_posts_delete_coach on storage.objects;
create policy work_posts_delete_coach on storage.objects
  for delete to authenticated using (
    bucket_id = 'work' and (storage.foldername(name))[1] = 'posts' and public.is_coach()
  );

drop policy if exists work_submissions_insert_own on storage.objects;
create policy work_submissions_insert_own on storage.objects
  for insert to authenticated with check (
    bucket_id = 'work'
    and (storage.foldername(name))[1] = 'submissions'
    and (storage.foldername(name))[2] = auth.uid()::text
  );


-- >>> 0020_work_memos_messages_slots.sql --------------------------

-- =============================================================================
-- The work board, second pass: a voice memo, a message thread, and how many
-- people may take a task
-- =============================================================================
-- Three things a lawyer asked for after using the board for a day.
--
-- A VOICE MEMO. A lawyer explaining a task out loud for a minute is how they
-- would brief a junior in the corridor, and it is often clearer than what
-- they would type. The recording is a file in the same private bucket as
-- everything else on the board, under the post, signed for by row exactly
-- as the post's document is.
--
-- A MESSAGE THREAD. "Message me for more info" is the sentence under every
-- task. One thread per intern per post: the intern and the coaches, nobody
-- else. Append-only, like everything an intern writes in the firm half: a
-- question asked is a question asked, and nobody edits it afterwards.
--
-- HOW MANY. "For one person" and "for everyone" were the two choices; the
-- lawyer wants "three people" as well. So the choice becomes a number, or
-- nothing for no limit, and the first-name-wins rule becomes the first N
-- names win. The old two-value column goes: two sources of truth for the
-- same rule is how a rule quietly stops holding.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- The memo, and a time estimate the coach confirms
-- -----------------------------------------------------------------------------
alter table public.work_posts add column if not exists memo_path text;
alter table public.work_posts add column if not exists memo_type text;

-- How long the coach expects it to take, in minutes. The app may suggest a
-- number, but what is stored is what the coach saved: an estimate shown to
-- an intern under the coach's name has to be the coach's.
alter table public.work_posts add column if not exists expected_minutes smallint;
alter table public.work_posts
  drop constraint if exists work_posts_expected_minutes_positive;
alter table public.work_posts
  add constraint work_posts_expected_minutes_positive check (
    expected_minutes is null or expected_minutes between 1 and 6000
  );

-- The bucket now takes what a browser records: WebM and Ogg on most
-- browsers, MP4 on Safari, and MP3 and WAV for anybody attaching a file
-- recorded elsewhere.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('work', 'work', false, 20971520, array[
  'application/pdf',
  'application/msword',
  'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'image/jpeg',
  'image/png',
  'audio/webm',
  'audio/ogg',
  'audio/mp4',
  'audio/mpeg',
  'audio/wav'
])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- -----------------------------------------------------------------------------
-- How many people may take it
-- -----------------------------------------------------------------------------
alter table public.work_posts add column if not exists max_claims smallint;
alter table public.work_posts
  drop constraint if exists work_posts_max_claims_positive;
alter table public.work_posts
  add constraint work_posts_max_claims_positive check (
    max_claims is null or max_claims between 1 and 100
  );

-- Carry the old two-way choice across, then retire it. Guarded so a second
-- paste of the update file, after the column is gone, does nothing.
do $$
begin
  if exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'work_posts' and column_name = 'scope'
  ) then
    update public.work_posts set max_claims = 1 where max_claims is null and scope = 'one';
    alter table public.work_posts drop column scope;
  end if;
end $$;

drop type if exists public.work_scope;

-- The first N names win. Everything said about this trigger in 0019 still
-- holds: security definer, because as the intern both the lock and the
-- count would come back empty; a row lock on the post, because that is the
-- only thing that stops two clicks at the same moment from both getting
-- the last place.
create or replace function public.guard_work_claim()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  post public.work_posts%rowtype;
  taken integer;
begin
  select * into post from public.work_posts where id = new.post_id for update;
  if not found then
    raise exception 'That piece of work does not exist';
  end if;
  if post.kind <> 'task' then
    raise exception 'A material is for reading, not for claiming';
  end if;
  if post.max_claims is not null then
    select count(*) into taken from public.work_claims where post_id = new.post_id;
    if taken >= post.max_claims then
      raise exception 'This piece of work already has all the names it can take';
    end if;
  end if;
  -- The date is the record, so it is the database's and never the request's.
  new.claimed_at := now();
  return new;
end;
$$;

-- -----------------------------------------------------------------------------
-- Messages
-- -----------------------------------------------------------------------------
-- A thread is (post, intern). The intern writes into their own; a coach
-- writes into any. Nobody edits or deletes: this is the firm half's rule
-- for anything a person says on the record, and a question to a supervisor
-- is on the record.
create table if not exists public.work_messages (
  id             uuid primary key default gen_random_uuid(),
  post_id        uuid not null references public.work_posts (id) on delete restrict,
  -- Whose thread this is: always the intern, even when a coach is writing.
  thread_user_id uuid not null references auth.users (id) on delete cascade,
  sender_id      uuid not null references auth.users (id) on delete set null,
  body           text not null check (length(body) between 1 and 2000),
  sent_at        timestamptz not null default now()
);

create index if not exists work_messages_thread_idx
  on public.work_messages (post_id, thread_user_id, sent_at);

create or replace function public.stamp_work_message()
returns trigger language plpgsql set search_path = public as $$
begin
  new.sent_at := now();
  return new;
end;
$$;

create or replace trigger work_messages_stamp
  before insert on public.work_messages
  for each row execute function public.stamp_work_message();

alter table public.work_messages enable row level security;

drop policy if exists work_messages_read on public.work_messages;
create policy work_messages_read on public.work_messages
  for select to authenticated using (thread_user_id = auth.uid() or public.is_coach());

-- An intern may write into their own thread on a post they can see. A coach
-- may write into any thread. In both cases the sender is the caller and
-- nobody else: a message under somebody's name is that person's message.
drop policy if exists work_messages_insert on public.work_messages;
create policy work_messages_insert on public.work_messages
  for insert to authenticated with check (
    sender_id = auth.uid()
    and (
      public.is_coach()
      or (
        thread_user_id = auth.uid()
        and exists (
          select 1 from public.work_posts p
          where p.id = work_messages.post_id
            and (public.work_visible(p) or exists (
              select 1 from public.work_claims c
              where c.post_id = p.id and c.user_id = auth.uid()
            ))
        )
      )
    )
  );


-- >>> 0021_invite_track_and_first_password.sql --------------------

-- =============================================================================
-- Inviting a litigation trainee, and an account made by the administrator
-- =============================================================================
-- Two small things the joining path was missing.
--
-- An invitation now says which programme the person is on, so a litigation
-- trainee arrives as one rather than having to pick it on their first
-- screen. The same rule as profiles: a trainee is Malaysian.
--
-- And an administrator can now make the account outright, with a temporary
-- password they hand over, for a firm that would rather do that than send
-- a link. The account is marked as needing its password changed, and the
-- app puts the choice of a new one in front of that person before anything
-- else, so the password the administrator saw stops working the first time
-- the person signs in. That flag is the person's own to clear, once they
-- have chosen: it is a convenience for them, not a right, and nothing else
-- turns on it.
-- =============================================================================

alter table public.joiner_invitations
  add column if not exists track learner_track not null default 'general';

alter table public.joiner_invitations
  drop constraint if exists joiner_invitations_trainee_is_malaysian;
alter table public.joiner_invitations
  add constraint joiner_invitations_trainee_is_malaysian check (
    track <> 'litigation_trainee' or country = 'MY'
  );

alter table public.profiles
  add column if not exists must_change_password boolean not null default false;


-- >>> 0022_close_direct_writes.sql --------------------------------

-- =============================================================================
-- Closing the doors the app never uses
-- =============================================================================
-- An audit read every policy against what the app actually does, and found
-- places where the database allowed more than any page ever asks for. None
-- of them is reachable by pressing a button. All of them are reachable by
-- somebody who takes their own sign-in token to the public API, and the
-- record a firm relies on is only as good as the least guarded way in.
--
-- 1. A learner's training record was theirs to write. Sessions, mastery,
--    review dates, streaks and diagnostic results all had "for all"
--    policies, and attempts had an insert policy, although every write the
--    app makes to them goes through the server with the service role. So a
--    learner could set every mastery score to 100, rewrite the diagnostic a
--    firm compares against, or add a question of their choosing to their own
--    session and be told its answer. Learners now read these and nothing
--    else. The server writes them, as it always has.
--
-- 2. A piece of work could be handed in already marked. The insert policy
--    checked who and which post, not the marking columns, so an intern could
--    submit with verdict 'good' and a coach's name on it. Marking columns are
--    now cleared on the way in, and a mark records the person who made it
--    and the moment they made it, never a value from the request. The file
--    path must be the intern's own folder for that post, so a row cannot
--    name somebody else's file for the server to sign a link to.
--
-- 3. A firm policy could be reworded after people had acknowledged it. The
--    acknowledgement is pinned to a version, and that only means something
--    if the version's words cannot change. The wording of a version is now
--    frozen; the app only ever moves the "current" marker, and a new wording
--    is a new version, which puts it back in front of everyone.
--
-- 4. The firm-half records were insert and select only by policy alone,
--    while the API roles still held the table rights to update and delete.
--    Those rights are withdrawn, and an update is refused outright, for
--    everybody. A delete is still possible for the service role, so that
--    removing a person's account removes what belongs to them.
--
-- 5. Smaller ones: a profile could be created with staff flags set, where
--    the signup trigger had not already made one; the count of names on each
--    piece of work was readable without signing in; and the name on a
--    published session or a posted piece of work came from the request when
--    written directly.
--
-- 6. "Put everything back in front of learners" would have published the
--    whole unchecked Malaysian bank; it now puts back only what a person
--    withdrew. See section 6 below.
--
-- 7. An administrator could sign off a version they wrote themselves, which
--    is the one thing the split between the two staff roles exists to stop.
--
-- 8. The bucket let anybody store files in their own folder for any post; a
--    file is now stored only for work they have put their name on.
--
-- 9. The AI note on an answer is asked for once and kept, rather than being
--    a paid call to the model on every request.
-- =============================================================================

-- 1. The training record is the server's to write ---------------------------

drop policy if exists sessions_own on public.training_sessions;
drop policy if exists sessions_select_own on public.training_sessions;
create policy sessions_select_own on public.training_sessions
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tsq_own on public.training_session_questions;
drop policy if exists tsq_select_own on public.training_session_questions;
create policy tsq_select_own on public.training_session_questions
  for select to authenticated
  using (exists (select 1 from public.training_sessions s
                 where s.id = session_id and s.user_id = auth.uid()));

drop policy if exists attempts_insert_own on public.user_question_attempts;

drop policy if exists concept_mastery_own on public.user_concept_mastery;
drop policy if exists concept_mastery_select_own on public.user_concept_mastery;
create policy concept_mastery_select_own on public.user_concept_mastery
  for select to authenticated using (user_id = auth.uid());

drop policy if exists skill_mastery_own on public.user_skill_mastery;
drop policy if exists skill_mastery_select_own on public.user_skill_mastery;
create policy skill_mastery_select_own on public.user_skill_mastery
  for select to authenticated using (user_id = auth.uid());

drop policy if exists review_schedule_own on public.review_schedule;
drop policy if exists review_schedule_select_own on public.review_schedule;
create policy review_schedule_select_own on public.review_schedule
  for select to authenticated using (user_id = auth.uid());

drop policy if exists diagnostic_results_own on public.diagnostic_results;
drop policy if exists diagnostic_results_select_own on public.diagnostic_results;
create policy diagnostic_results_select_own on public.diagnostic_results
  for select to authenticated using (user_id = auth.uid());

drop policy if exists streaks_own on public.user_streaks;
drop policy if exists streaks_select_own on public.user_streaks;
create policy streaks_select_own on public.user_streaks
  for select to authenticated using (user_id = auth.uid());

-- 2. Work is handed in unmarked, and a mark is whoever made it ---------------

create or replace function public.stamp_work_submission()
returns trigger language plpgsql set search_path = public as $$
begin
  new.submitted_at := now();
  new.verdict := null;
  new.feedback := '';
  new.marked_by := null;
  new.marked_at := null;
  return new;
end;
$$;

create or replace function public.guard_work_mark()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.id is distinct from old.id
     or new.post_id is distinct from old.post_id
     or new.user_id is distinct from old.user_id
     or new.file_path is distinct from old.file_path
     or new.file_name is distinct from old.file_name
     or new.note is distinct from old.note
     or new.declared_clean is distinct from old.declared_clean
     or new.submitted_at is distinct from old.submitted_at then
    raise exception 'A submission is what was handed in; only the marking may change';
  end if;
  if new.verdict is distinct from old.verdict
     or new.feedback is distinct from old.feedback then
    new.marked_at := now();
    -- Through the API the marker is the person signed in, whatever the
    -- request said. The server marks with the service role, where there is
    -- no signed-in person, and names the coach from their session itself.
    if auth.uid() is not null then
      new.marked_by := auth.uid();
    end if;
  else
    -- Nothing about the mark changed, so neither may its name or its date.
    new.marked_at := old.marked_at;
    new.marked_by := old.marked_by;
  end if;
  return new;
end;
$$;

-- Not valid: the rows already there were all written by the app, which
-- builds exactly this path, and the check applies to every row from here.
alter table public.work_submissions
  drop constraint if exists work_submissions_own_folder;
alter table public.work_submissions
  add constraint work_submissions_own_folder check (
    file_path like 'submissions/' || user_id::text || '/' || post_id::text || '/%'
  ) not valid;

-- 3. The words of a firm policy version are fixed -----------------------------

create or replace function public.freeze_firm_module_version()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.body is distinct from old.body
     or new.version is distinct from old.version
     or new.firm_module_id is distinct from old.firm_module_id
     or new.created_at is distinct from old.created_at
     or new.created_by is distinct from old.created_by then
    raise exception 'A published version is what people acknowledged; publish a new version instead';
  end if;
  return new;
end;
$$;

create or replace trigger firm_module_versions_freeze
  before update on public.firm_module_versions
  for each row execute function public.freeze_firm_module_version();

-- 4. Firm-half records: insert and select, for everybody ----------------------

-- The one change let through is a column becoming empty, which is what a
-- foreign key does when the account it names is removed. Anything else is a
-- change to what was recorded.
create or replace function public.block_record_update()
returns trigger language plpgsql set search_path = public as $$
declare
  was jsonb := to_jsonb(old);
  now_is jsonb := to_jsonb(new);
  k text;
begin
  for k in select jsonb_object_keys(was) loop
    if now_is -> k is distinct from was -> k and now_is -> k <> 'null'::jsonb then
      raise exception '% is a record: add a correction, do not change what was recorded',
        tg_table_name;
    end if;
  end loop;
  return new;
end;
$$;

do $$
declare
  t text;
begin
  foreach t in array array[
    'firm_module_acknowledgements',
    'firm_step_declarations',
    'firm_step_confirmations',
    'onboarding_decisions',
    'homework_declarations',
    'work_claims',
    'work_messages'
  ] loop
    execute format('revoke update, delete, truncate on public.%I from anon, authenticated', t);
    execute format(
      'create or replace trigger %I before update on public.%I for each row execute function public.block_record_update()',
      t || '_no_update', t
    );
  end loop;
end
$$;

revoke delete, truncate on public.work_submissions from anon, authenticated;
revoke update, delete, truncate on public.user_question_attempts from anon, authenticated;

-- 5. The smaller ones ---------------------------------------------------------

drop policy if exists profiles_insert_own on public.profiles;
create policy profiles_insert_own on public.profiles
  for insert to authenticated
  with check (id = auth.uid() and not is_admin and not coalesce(is_coach, false));

revoke all on public.work_claim_counts from anon;

create or replace function public.stamp_coach_session()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.published and not coalesce(old.published, false) then
    new.published_at := now();
    if auth.uid() is not null then
      new.published_by := auth.uid();
    end if;
  elsif not new.published then
    new.published_at := null;
    new.published_by := null;
  end if;
  return new;
end;
$$;

create or replace function public.stamp_work_post_author()
returns trigger language plpgsql set search_path = public as $$
begin
  if auth.uid() is not null then
    new.posted_by := auth.uid();
  end if;
  return new;
end;
$$;

create or replace trigger work_posts_author
  before insert on public.work_posts
  for each row execute function public.stamp_work_post_author();

-- 6. Withdrawn by a person, not merely unpublished ----------------------------
-- "Put everything back in front of learners" undoes a bulk withdrawal. It
-- found what to put back by status alone, and the Malaysian bank arrives with
-- that same status because it never publishes itself, so on a new install the
-- button would have published every unchecked Malaysian question at once.
-- Withdrawing now stamps the moment, and only stamped content goes back.
alter table public.questions add column if not exists withdrawn_at timestamptz;
alter table public.daily_facts add column if not exists withdrawn_at timestamptz;

-- 7. Nobody signs off their own writing ----------------------------------------
-- The server refuses it; this is the same rule where no request can reach
-- round it. Not valid, so an existing row is not judged by a rule it predates.
alter table public.question_versions
  drop constraint if exists question_versions_not_self_verified;
alter table public.question_versions
  add constraint question_versions_not_self_verified check (
    verified_by is null or created_by is null or verified_by <> created_by
  ) not valid;

alter table public.daily_facts
  drop constraint if exists daily_facts_not_self_verified;
alter table public.daily_facts
  add constraint daily_facts_not_self_verified check (
    verified_by is null or created_by is null or verified_by <> created_by
  ) not valid;

-- 8. A file is handed in only for work with your name on it --------------------
-- The folder check alone let anybody signed in store files under their own
-- name for any post, or none, up to the bucket's limit, as often as they
-- liked. The third folder is the post, and it has to be one they claimed.
drop policy if exists work_submissions_insert_own on storage.objects;
create policy work_submissions_insert_own on storage.objects
  for insert to authenticated with check (
    bucket_id = 'work'
    and (storage.foldername(name))[1] = 'submissions'
    and (storage.foldername(name))[2] = auth.uid()::text
    and exists (
      select 1 from public.work_claims c
      where c.user_id = auth.uid()
        and c.post_id::text = (storage.foldername(name))[3]
    )
  );

-- 9. One AI note per answer ------------------------------------------------------
-- Asking for the coach's note on an answered question was a fresh paid call to
-- the model every time, with nothing to stop it being asked for in a loop. The
-- note is now kept against the answer and handed back on a second request.
alter table public.training_session_questions
  add column if not exists coach_note text;
alter table public.training_session_questions
  add column if not exists coach_note_at timestamptz;


-- >>> 0023_trainee_approval.sql -----------------------------------

-- =============================================================================
-- A trainee is a trainee once somebody at the firm says so
-- =============================================================================
-- The trainee sign-up page is public, on purpose: the owner wants a trainee
-- to be able to find it and join without waiting for a link. But what being
-- a trainee opens (the work coaches post for trainees, the files and voice
-- memos on it, and a place on work that only a few people may take) was
-- decided by a field the person set about themselves. Anybody who found the
-- page could read the firm's trainee work and take the places on it.
--
-- So the programme is now two things: saying you are on it, which anybody
-- may, and a coach or administrator confirming it, which only they may. The
-- confirmation records who and when. Until it exists, trainee work stays
-- out of sight and everything else in the app works as normal.
--
-- Joining by invitation, or through an account an administrator made, is
-- confirmed on the way in: the firm chose the programme when it invited
-- them. Trainees who already joined that way are confirmed here from their
-- invitation. Anybody who signed themselves up before this is not, and a
-- coach confirms them in a click; that is the point of the change.
--
-- A person changing their own programme loses the confirmation, because it
-- was a statement about the programme they were on.
-- =============================================================================

alter table public.profiles
  add column if not exists trainee_approved_at timestamptz;
alter table public.profiles
  add column if not exists trainee_approved_by uuid references auth.users (id) on delete set null;

update public.profiles p
set trainee_approved_at = i.accepted_at,
    trainee_approved_by = i.invited_by
from public.joiner_invitations i
where i.accepted_by = p.id
  and i.track = 'litigation_trainee'
  and i.accepted_at is not null
  and p.track = 'litigation_trainee'
  and p.trainee_approved_at is null;

create or replace function public.guard_trainee_approval()
returns trigger language plpgsql set search_path = public as $$
begin
  -- Staff, and the server acting for them, may confirm. Even they cannot
  -- leave a confirmation on somebody who is not on the programme.
  if current_user in ('service_role', 'postgres', 'supabase_admin') or public.is_coach() then
    if new.track is distinct from 'litigation_trainee' then
      new.trainee_approved_at := null;
      new.trainee_approved_by := null;
    end if;
    return new;
  end if;

  -- Anybody else: never set it themselves, and lose it if they change
  -- programme.
  if tg_op = 'INSERT' or new.track is distinct from old.track then
    new.trainee_approved_at := null;
    new.trainee_approved_by := null;
  else
    new.trainee_approved_at := old.trainee_approved_at;
    new.trainee_approved_by := old.trainee_approved_by;
  end if;
  return new;
end;
$$;

create or replace trigger profiles_guard_trainee_approval
  before insert or update on public.profiles
  for each row execute function public.guard_trainee_approval();

-- Trainee-only work is for confirmed trainees.
create or replace function public.work_visible(post public.work_posts)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select post.published
        and (post.country is null or post.country = p.country)
        and (not post.trainees_only
             or (p.track = 'litigation_trainee' and p.trainee_approved_at is not null))
       from public.profiles p where p.id = auth.uid()),
    false
  );
$$;


-- >>> 0024_second_audit.sql ---------------------------------------

-- =============================================================================
-- What a second audit found
-- =============================================================================
-- A second pass over the schema, after 0022 and 0023, found one thing 0022
-- itself got wrong and a handful of smaller gaps.
--
-- 1. The rule that nobody signs off their own writing was added "not valid",
--    to leave older rows alone. Postgres checks such a rule again whenever a
--    row changes, so any item somebody had already signed off themselves
--    could no longer be changed at all: not withdrawn, not flagged, not
--    replaced by a new version. Those sign-offs are cleared here, because
--    under the rule they were never sign-offs, and the rule is then checked
--    against every row. The items go back to "needs review" and show in the
--    queue as such. Nothing about what learners can see changes here.
--
-- 2. A hand-in's file path could climb out of its folder with "..", which
--    the link-signing on the server then followed to somebody else's file.
--    The path must now be exactly the shape the app writes.
--
-- 3. The name and date on a published session or a posted piece of work
--    could be rewritten after the fact, and a certification entry could be
--    logged under another coach's name, when written directly.
--
-- 4. A learner could rewrite the email address on their own profile, which
--    is how staff pages identify people, so a stranger could pose as the
--    trainee a coach was expecting and be confirmed. Email and the date the
--    account was made are now the server's, along with the placement dates
--    and "must change password" on a newly made profile.
--
-- 5. A staff confirmation of a trainee made directly now records the person
--    who made it and the moment, not values from the request.
--
-- 6. An acknowledgement could be recorded against a version that is not the
--    current one of a published policy.
--
-- 7. The count of names on each piece of work showed posts the reader could
--    not otherwise see.
--
-- 8. An administrator could confirm their own checklist item, or clear
--    themselves, by writing directly; the app refused it, the database now
--    does too.
--
-- 9. Somebody who took a place on trainee work before 0023, or who has been
--    moved off the programme since, kept seeing that work and its files.
-- =============================================================================

-- 1. Self sign-offs -------------------------------------------------------------

update public.question_versions
set verification_status = 'requires_review',
    verified_by = null,
    verified_at = null,
    review_due_on = null
where verified_by is not null
  and created_by is not null
  and verified_by = created_by;

update public.daily_facts
set verification_status = 'requires_review',
    verified_by = null,
    verified_at = null,
    review_due_on = null
where verified_by is not null
  and created_by is not null
  and verified_by = created_by;

do $$
begin
  alter table public.question_versions validate constraint question_versions_not_self_verified;
  alter table public.daily_facts validate constraint daily_facts_not_self_verified;
exception when others then
  raise notice 'self sign-off rule left unvalidated: %', sqlerrm;
end
$$;

-- 2. A hand-in's file is where the app put it ------------------------------------

alter table public.work_submissions
  drop constraint if exists work_submissions_own_folder;
alter table public.work_submissions
  add constraint work_submissions_own_folder check (
    file_path ~ ('^submissions/' || user_id::text || '/' || post_id::text || '/[0-9]+\.[a-z0-9]+$')
  ) not valid;

do $$
begin
  alter table public.work_submissions validate constraint work_submissions_own_folder;
exception when others then
  raise notice 'hand-in path rule left unvalidated: %', sqlerrm;
end
$$;

-- 3. Names and dates on what coaches publish -----------------------------------

create or replace function public.stamp_coach_session()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.published and not coalesce(old.published, false) then
    new.published_at := now();
    if auth.uid() is not null then
      new.published_by := auth.uid();
    end if;
  elsif new.published then
    -- Still published: who published it, and when, stay as they were.
    new.published_at := old.published_at;
    new.published_by := old.published_by;
  else
    new.published_at := null;
    new.published_by := null;
  end if;
  return new;
end;
$$;

create or replace function public.stamp_work_post()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.published and not coalesce(old.published, false) then
    new.published_at := now();
  elsif new.published then
    new.published_at := old.published_at;
  else
    new.published_at := null;
  end if;
  if tg_op = 'UPDATE' then
    new.posted_by := old.posted_by;
  end if;
  return new;
end;
$$;

create or replace function public.stamp_created_by()
returns trigger language plpgsql set search_path = public as $$
begin
  if auth.uid() is not null then
    new.created_by := auth.uid();
  end if;
  return new;
end;
$$;

create or replace trigger certification_trainees_author
  before insert on public.certification_trainees
  for each row execute function public.stamp_created_by();

create or replace trigger certification_entries_author
  before insert on public.certification_entries
  for each row execute function public.stamp_created_by();

-- 4. What a person may not change about their own profile ------------------------

create or replace function public.guard_profile_identity()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('service_role', 'postgres', 'supabase_admin') or public.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    -- Only reachable where the signup trigger did not make the row. Nothing
    -- the firm decides may arrive with it.
    new.starts_on := null;
    new.ends_on := null;
    new.must_change_password := false;
    new.diagnostic_completed_at := null;
    new.created_at := now();
    return new;
  end if;

  new.email := old.email;
  new.created_at := old.created_at;
  -- Set by the server when the diagnostic is finished, not by the learner.
  new.diagnostic_completed_at := old.diagnostic_completed_at;
  -- A person may clear "choose your own password", never set it.
  if new.must_change_password and not old.must_change_password then
    new.must_change_password := false;
  end if;
  return new;
end;
$$;

create or replace trigger profiles_guard_identity
  before insert or update on public.profiles
  for each row execute function public.guard_profile_identity();

-- 5. A trainee confirmation carries who made it ----------------------------------

create or replace function public.guard_trainee_approval()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('service_role', 'postgres', 'supabase_admin') or public.is_coach() then
    if new.track is distinct from 'litigation_trainee' then
      new.trainee_approved_at := null;
      new.trainee_approved_by := null;
    elsif auth.uid() is not null
          and new.trainee_approved_at is not null
          and (tg_op = 'INSERT' or old.trainee_approved_at is null) then
      -- A member of staff confirming directly: their name, now.
      new.trainee_approved_at := now();
      new.trainee_approved_by := auth.uid();
    elsif auth.uid() is not null and tg_op = 'UPDATE' and new.trainee_approved_at is not null then
      new.trainee_approved_at := old.trainee_approved_at;
      new.trainee_approved_by := old.trainee_approved_by;
    end if;
    return new;
  end if;

  if tg_op = 'INSERT' or new.track is distinct from old.track then
    new.trainee_approved_at := null;
    new.trainee_approved_by := null;
  else
    new.trainee_approved_at := old.trainee_approved_at;
    new.trainee_approved_by := old.trainee_approved_by;
  end if;
  return new;
end;
$$;

-- 6. Acknowledging the policy that is actually in force --------------------------

drop policy if exists firm_ack_insert_own on public.firm_module_acknowledgements;
create policy firm_ack_insert_own on public.firm_module_acknowledgements
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (
      select 1
      from public.firm_module_versions v
      join public.firm_modules m on m.id = v.firm_module_id
      where v.id = firm_module_version_id
        and v.is_current
        and m.published
    )
  );

-- 7. Counts only for work the reader can see ------------------------------------

create or replace view public.work_claim_counts as
select c.post_id, count(*)::integer as claims
from public.work_claims c
where exists (
  select 1 from public.work_posts p
  where p.id = c.post_id
    and (public.work_visible(p) or public.is_coach()
         or exists (select 1 from public.work_claims mine
                    where mine.post_id = p.id and mine.user_id = auth.uid()))
)
group by c.post_id;

revoke all on public.work_claim_counts from anon;
grant select on public.work_claim_counts to authenticated;

-- 8. Nobody confirms or clears themselves, in the database too -------------------
-- The app already refuses it. This is the same rule where a direct write
-- cannot reach round it.

drop policy if exists firm_step_confirmations_insert on public.firm_step_confirmations;
create policy firm_step_confirmations_insert on public.firm_step_confirmations
  for insert to authenticated
  with check (public.is_admin() and confirmed_by = auth.uid() and user_id <> auth.uid());

drop policy if exists onboarding_decisions_insert on public.onboarding_decisions;
create policy onboarding_decisions_insert on public.onboarding_decisions
  for insert to authenticated
  with check (public.is_admin() and decided_by = auth.uid() and user_id <> auth.uid());

-- 9. Keeping a trainee post you took needs you to still be a trainee -------------
-- Somebody who put their name on a post keeps seeing it after it is
-- unpublished, deliberately. For a post that is for trainees, that now also
-- needs them to be a confirmed trainee, so anybody who took a place before
-- 0023, or who has since been moved off the programme, loses it.

create or replace function public.is_confirmed_trainee()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select track = 'litigation_trainee' and trainee_approved_at is not null
     from public.profiles where id = auth.uid()),
    false
  );
$$;

drop policy if exists work_posts_read on public.work_posts;
create policy work_posts_read on public.work_posts
  for select to authenticated using (
    public.work_visible(work_posts)
    or public.is_coach()
    or (
      exists (
        select 1 from public.work_claims c
        where c.post_id = work_posts.id and c.user_id = auth.uid()
      )
      and (not work_posts.trainees_only or public.is_confirmed_trainee())
    )
  );

drop policy if exists work_messages_insert on public.work_messages;
create policy work_messages_insert on public.work_messages
  for insert to authenticated with check (
    sender_id = auth.uid()
    and (
      public.is_coach()
      or (
        thread_user_id = auth.uid()
        and exists (
          select 1 from public.work_posts p
          where p.id = work_messages.post_id
            and (public.work_visible(p) or (
              exists (
                select 1 from public.work_claims c
                where c.post_id = p.id and c.user_id = auth.uid()
              )
              and (not p.trainees_only or public.is_confirmed_trainee())
            ))
        )
      )
    )
  );


-- >>> 0025_leaderboard.sql ----------------------------------------

-- =============================================================================
-- The firm's weekly leaderboard
-- =============================================================================
-- XP this week, among the learners of one deployment, first names only.
--
-- Off until an administrator turns it on. Some firms want it and some
-- trainees hate it, so it is the firm's call, made in one place, and a
-- learner who would rather not appear can take themselves off it without
-- asking anybody. Staff never appear: a coach on the table would be the
-- wrong kind of competition.
--
-- The table is read through one function that runs as its owner, because
-- the alternative is a policy letting every learner read every other
-- learner's XP ledger and profile, and the function gives back the only
-- two things a leaderboard needs: a first name and a number. It gives back
-- nothing at all while the setting is off, whoever asks.
-- =============================================================================

create table if not exists public.firm_settings (
  -- One row. The key is the boolean true, and the check keeps it that way.
  id                  boolean primary key default true check (id),
  leaderboard_enabled boolean not null default false,
  updated_at          timestamptz not null default now(),
  updated_by          uuid references auth.users (id) on delete set null
);

insert into public.firm_settings (id) values (true) on conflict (id) do nothing;

alter table public.firm_settings enable row level security;

-- Everyone signed in may read the flag, and only the flag: who switched it
-- and when is the firm's business, not every learner's.
revoke select on public.firm_settings from anon, authenticated;
grant select (id, leaderboard_enabled) on public.firm_settings to authenticated;

drop policy if exists firm_settings_read on public.firm_settings;
create policy firm_settings_read on public.firm_settings
  for select to authenticated using (true);
drop policy if exists firm_settings_admin on public.firm_settings;
create policy firm_settings_admin on public.firm_settings
  for update to authenticated using (public.is_admin()) with check (public.is_admin());

create or replace function public.stamp_firm_settings()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  if auth.uid() is not null then
    new.updated_by := auth.uid();
  end if;
  return new;
end;
$$;

create or replace trigger firm_settings_stamp
  before update on public.firm_settings
  for each row execute function public.stamp_firm_settings();

alter table public.profiles
  add column if not exists leaderboard_opt_out boolean not null default false;

create or replace function public.weekly_leaderboard()
returns table (place integer, first_name text, xp integer, is_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  with totals as (
    select
      p.id,
      -- A first name, or "Someone". A display name that is really the
      -- email's local part (what sign-up fills in when no name is given)
      -- is not a first name and would put the email on every dashboard.
      case
        when nullif(trim(p.display_name), '') is null then 'Someone'
        when p.display_name like '%@%' then 'Someone'
        when lower(trim(p.display_name)) = lower(split_part(coalesce(p.email, ''), '@', 1)) then 'Someone'
        else split_part(trim(p.display_name), ' ', 1)
      end as first_name,
      coalesce(sum(x.amount), 0)::integer as xp
    from public.profiles p
    left join public.xp_events x
      on x.user_id = p.id
     and x.created_at >= now() - interval '7 days'
    where not p.is_admin
      and not coalesce(p.is_coach, false)
      and not p.leaderboard_opt_out
    group by p.id, p.display_name
  ),
  ranked as (
    select id, first_name, xp,
           rank() over (order by xp desc, first_name asc, id asc)::integer as place
    from totals
    where xp > 0
  )
  select place, first_name, xp, id = auth.uid() as is_me
  from ranked
  where auth.uid() is not null
    and (select leaderboard_enabled from public.firm_settings where id)
    and (place <= 10 or id = auth.uid())
  order by place;
$$;

revoke all on function public.weekly_leaderboard() from public;
revoke all on function public.weekly_leaderboard() from anon;
grant execute on function public.weekly_leaderboard() to authenticated;


-- >>> 0026_trainee_videos_and_comments.sql ------------------------

-- =============================================================================
-- Trainee-only videos, and comments on the work board
-- =============================================================================
-- Two things the owner asked for once the trainee programme had a start date.
--
-- TRAINEE-ONLY VIDEOS. The coach posts a short video every morning of the
-- programme about what the trainees are doing that day. It is for them:
-- an intern on the general academy, or a student who signed up from the
-- home page, should not see it. Until now a published session was shown to
-- everybody in its country. A session can now be marked for confirmed
-- trainees only, and that is decided here, in the read policy, not by a
-- page remembering to filter. Existing sessions keep the default, which is
-- everybody, so nothing already published disappears.
--
-- COMMENTS AND WHO IS ON IT. A lawyer posts a piece of work for the
-- trainees or for everybody. People put their names on it (that already
-- exists, 0019), and now everybody who can see the post sees who is on it
-- and can say something underneath. This is different from the message
-- thread (0020), which is private between one intern and the coaches.
-- Comments are public to the post's readers.
--
-- Names. Other people are shown by first name only, through two security
-- definer functions, because profiles are not readable across learners and
-- should not become so. The first-name rule is the leaderboard's (0025): a
-- display name that is empty, has an @ in it, or is really the email's
-- local part comes back as "Someone", so nobody's inbox lands on a page the
-- whole cohort reads.
--
-- Comments are on the record. Insert and select only, for everybody: a
-- comment is not edited into something else afterwards and is not deleted
-- to make a thread read differently. The date is the database's.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Trainee-only sessions
-- -----------------------------------------------------------------------------
alter table public.coach_sessions
  add column if not exists trainees_only boolean not null default false;

-- A learner sees what is published and meant for them. A trainee-only
-- session needs a confirmed trainee: saying you are a trainee at sign-up
-- opens nothing until a coach confirms it (0023). Coaches see everything,
-- drafts included, as before.
drop policy if exists coach_sessions_read on public.coach_sessions;
create policy coach_sessions_read on public.coach_sessions
  for select to authenticated using (
    (published and (not trainees_only or public.is_confirmed_trainee()))
    or public.is_coach()
  );

-- -----------------------------------------------------------------------------
-- 2. Who may see a post, as one function
-- -----------------------------------------------------------------------------
-- The same three ways in as the read policy on work_posts (0024): it is
-- meant for them, they are staff, or they already put their name on it and
-- still qualify. Security definer, so a comment policy can ask the question
-- without reading work_posts and work_claims through the caller's own RLS.
create or replace function public.can_see_work_post(post uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select public.work_visible(p)
         or public.is_coach()
         or (
           exists (
             select 1 from public.work_claims c
             where c.post_id = p.id and c.user_id = auth.uid()
           )
           and (not p.trainees_only or public.is_confirmed_trainee())
         )
       from public.work_posts p where p.id = post),
    false
  );
$$;

revoke all on function public.can_see_work_post(uuid) from public;
revoke all on function public.can_see_work_post(uuid) from anon;
grant execute on function public.can_see_work_post(uuid) to authenticated;

-- The first name a cohort sees, or "Someone". One definition, used by both
-- functions below.
create or replace function public.shown_first_name(display_name text, email text)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when nullif(trim(display_name), '') is null then 'Someone'
    when display_name like '%@%' then 'Someone'
    when lower(trim(display_name)) = lower(split_part(coalesce(email, ''), '@', 1)) then 'Someone'
    else split_part(trim(display_name), ' ', 1)
  end;
$$;

-- -----------------------------------------------------------------------------
-- 3. Comments
-- -----------------------------------------------------------------------------
create table if not exists public.work_comments (
  id         uuid primary key default gen_random_uuid(),
  post_id    uuid not null references public.work_posts (id) on delete restrict,
  author_id  uuid references auth.users (id) on delete set null,
  body       text not null check (length(trim(body)) between 1 and 1000),
  created_at timestamptz not null default now()
);

create index if not exists work_comments_post_idx
  on public.work_comments (post_id, created_at);

-- The date is the record, so it is the database's and never the request's.
create or replace function public.stamp_work_comment()
returns trigger language plpgsql set search_path = public as $$
begin
  new.created_at := now();
  return new;
end;
$$;

create or replace trigger work_comments_stamp
  before insert on public.work_comments
  for each row execute function public.stamp_work_comment();

alter table public.work_comments enable row level security;

drop policy if exists work_comments_read on public.work_comments;
create policy work_comments_read on public.work_comments
  for select to authenticated using (public.can_see_work_post(post_id));

-- Anybody who can see a published post may say something under it, as
-- themselves. Staff may comment on a draft too, to leave a note for each
-- other before it goes up. No update and no delete policy, for anybody.
drop policy if exists work_comments_insert on public.work_comments;
create policy work_comments_insert on public.work_comments
  for insert to authenticated with check (
    author_id = auth.uid()
    and (
      public.is_coach()
      or exists (
        select 1 from public.work_posts p
        where p.id = work_comments.post_id
          and p.published
          and public.can_see_work_post(p.id)
      )
    )
  );

-- -----------------------------------------------------------------------------
-- 4. Names, for people who can see the post
-- -----------------------------------------------------------------------------
-- Who has their name on each post the caller can see. First names only,
-- and no ids: what the page needs is "Aisyah, Wei and you", not a handle on
-- another person's account.
create or replace function public.work_board_people()
returns table (post_id uuid, first_name text, is_me boolean, claimed_at timestamptz)
language sql
stable
security definer
set search_path = public
as $$
  select c.post_id,
         public.shown_first_name(p.display_name, p.email),
         c.user_id = auth.uid(),
         c.claimed_at
  from public.work_claims c
  join public.profiles p on p.id = c.user_id
  where auth.uid() is not null
    and public.can_see_work_post(c.post_id)
  order by c.post_id, c.claimed_at;
$$;

revoke all on function public.work_board_people() from public;
revoke all on function public.work_board_people() from anon;
grant execute on function public.work_board_people() to authenticated;

-- The comments under one post, oldest first, with who wrote each. Staff
-- are marked so a lawyer's answer stands out from the cohort's.
create or replace function public.work_post_comments(post uuid)
returns table (
  id uuid,
  body text,
  created_at timestamptz,
  first_name text,
  is_me boolean,
  is_staff boolean
)
language sql
stable
security definer
set search_path = public
as $$
  select w.id,
         w.body,
         w.created_at,
         coalesce(public.shown_first_name(p.display_name, p.email), 'Someone'),
         w.author_id is not null and w.author_id = auth.uid(),
         coalesce(p.is_admin or coalesce(p.is_coach, false), false)
  from public.work_comments w
  left join public.profiles p on p.id = w.author_id
  where w.post_id = post
    and auth.uid() is not null
    and public.can_see_work_post(post)
  order by w.created_at, w.id;
$$;

revoke all on function public.work_post_comments(uuid) from public;
revoke all on function public.work_post_comments(uuid) from anon;
grant execute on function public.work_post_comments(uuid) to authenticated;


-- >>> 0027_matters.sql --------------------------------------------

-- =============================================================================
-- Matters: a problem first, then how a lawyer would approach it
-- =============================================================================
-- A matter is a short practice file. The learner gets the facts and a time
-- limit, and works four tasks: identify the procedure, draft a short advice,
-- record a spoken explanation of up to three minutes, and answer five
-- follow-up questions asked about their own draft. Once they hand it in they
-- see the lawyer's approach, and a coach may mark it Good or Needs another go.
--
-- A matter is legal content, so it follows the questions' rules:
--
--   * An administrator writes it. A coach signs it off. Nobody signs off what
--     they wrote, and that is a constraint here, not only a check in the app.
--   * Nothing is published until it is signed off, and changing what a
--     matter says clears the sign-off and takes it down again, so a signed
--     record always describes the words that were actually checked.
--   * The lawyer's approach is never readable by a learner before they have
--     handed in their own attempt. Column grants keep it out of the table's
--     public face; one security definer function hands it over, and only for
--     an attempt the caller owns and has submitted.
--
-- An attempt keeps a copy of the matter as it stood when it was started, so
-- a later edit never changes what somebody was actually asked. What they
-- hand in is frozen once submitted: marking can add a verdict and a
-- paragraph, and nothing else.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Matters
-- -----------------------------------------------------------------------------
create table if not exists public.matters (
  id                 uuid primary key default gen_random_uuid(),
  slug               text not null unique,
  number             smallint not null default 1 check (number between 1 and 999),
  title              text not null check (length(title) between 3 and 200),
  country            country not null default 'MY',
  area               text not null default '' check (length(area) <= 80),
  brief              text not null check (length(brief) between 20 and 6000),
  time_limit_minutes smallint not null default 45 check (time_limit_minutes between 5 and 240),
  procedure_prompt   text not null default 'Identify the applicable procedure, and the rule or provision it comes from.',
  draft_prompt       text not null default 'Draft a short advice to the client: what they should do, by when, and why.',
  speak_prompt       text not null default 'Explain your advice out loud, as you would to the client, in no more than three minutes.',
  model_answer       text not null default '' check (length(model_answer) <= 12000),
  sources            text not null default '' check (length(sources) <= 2000),
  published          boolean not null default false,
  published_at       timestamptz,
  verified_by        uuid
                     references auth.users (id) on delete set null,
  verified_at        timestamptz,
  review_flagged     boolean not null default false,
  review_note        text not null default '' check (length(review_note) <= 2000),
  reviewed_by        uuid
                     references auth.users (id) on delete set null,
  reviewed_at        timestamptz,
  created_by         uuid
                     references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);

-- Nobody signs off their own writing.
alter table public.matters drop constraint if exists matters_not_self_verified;
alter table public.matters
  add constraint matters_not_self_verified check (
    verified_by is null or created_by is null or verified_by <> created_by
  );

-- Nothing reaches a learner unchecked, and nothing flagged stays up.
alter table public.matters drop constraint if exists matters_published_only_when_verified;
alter table public.matters
  add constraint matters_published_only_when_verified check (
    not published or (verified_by is not null and not review_flagged)
  );

create or replace trigger matters_touch
  before update on public.matters
  for each row execute function public.touch_updated_at();

-- Changing what a matter says clears its sign-off and takes it down. The
-- sign-off was a statement about particular words; it does not carry over to
-- new ones. Publishing stamps its own date.
create or replace function public.guard_matter()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'UPDATE' and (
       new.title is distinct from old.title
    or new.country is distinct from old.country
    or new.area is distinct from old.area
    or new.brief is distinct from old.brief
    or new.time_limit_minutes is distinct from old.time_limit_minutes
    or new.procedure_prompt is distinct from old.procedure_prompt
    or new.draft_prompt is distinct from old.draft_prompt
    or new.speak_prompt is distinct from old.speak_prompt
    or new.model_answer is distinct from old.model_answer
    or new.sources is distinct from old.sources
  ) then
    new.verified_by := null;
    new.verified_at := null;
    new.published := false;
  end if;

  -- A flag takes it down, as a flag on a question does.
  if new.review_flagged then
    new.published := false;
  end if;

  if new.verified_by is not null
     and (tg_op = 'INSERT' or new.verified_by is distinct from old.verified_by) then
    new.verified_at := now();
  end if;

  if new.published and (tg_op = 'INSERT' or not old.published) then
    new.published_at := now();
  elsif not new.published then
    new.published_at := null;
  end if;
  return new;
end;
$$;

create or replace trigger matters_guard
  before insert or update on public.matters
  for each row execute function public.guard_matter();

alter table public.matters enable row level security;

-- A learner sees published matters for their own country; staff see all.
-- Writes go through the server, after the role is checked, so there is no
-- write policy for anybody.
drop policy if exists matters_read on public.matters;
create policy matters_read on public.matters
  for select to authenticated using (
    public.is_coach()
    or (
      published
      and country = (select p.country from public.profiles p where p.id = auth.uid())
    )
  );

-- The lawyer's approach is not part of what a learner can select. Every
-- other column is.
revoke select on public.matters from anon, authenticated;
grant select (
  id, slug, number, title, country, area, brief, time_limit_minutes,
  procedure_prompt, draft_prompt, speak_prompt, published, published_at,
  verified_at, created_at, updated_at
) on public.matters to authenticated;

-- -----------------------------------------------------------------------------
-- 2. Attempts
-- -----------------------------------------------------------------------------
create table if not exists public.matter_attempts (
  id                 uuid primary key default gen_random_uuid(),
  matter_id          uuid not null
                     references public.matters (id) on delete restrict,
  user_id            uuid not null
                     references auth.users (id) on delete cascade,
  started_at         timestamptz not null default now(),
  deadline_at        timestamptz not null default now(),
  snapshot           jsonb not null default '{}'::jsonb,
  procedure_answer   text not null default '' check (length(procedure_answer) <= 4000),
  draft_answer       text not null default '' check (length(draft_answer) <= 12000),
  recording_path     text,
  recording_seconds  smallint check (recording_seconds is null or recording_seconds between 1 and 200),
  followup_questions jsonb not null default '[]'::jsonb,
  followup_answers   jsonb not null default '[]'::jsonb,
  followups_by_ai    boolean,
  followups_asked_at timestamptz,
  submitted_at       timestamptz,
  submitted_late     boolean,
  verdict            work_verdict,
  feedback           text not null default '' check (length(feedback) <= 4000),
  marked_by          uuid
                     references auth.users (id) on delete set null,
  marked_at          timestamptz
);

create index if not exists matter_attempts_user_idx
  on public.matter_attempts (user_id, matter_id, started_at desc);

-- One open attempt per person per matter. Another go is a new attempt, once
-- the last one is handed in.
create unique index if not exists matter_attempts_one_open
  on public.matter_attempts (matter_id, user_id) where submitted_at is null;

-- Starting: the clock, the deadline and the copy of the matter are the
-- database's, never the request's. Security definer, because the copy is
-- taken from columns a learner cannot read; the lawyer's approach is left out
-- of it all the same.
create or replace function public.stamp_matter_attempt()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  m public.matters%rowtype;
begin
  select * into m from public.matters where id = new.matter_id;
  if not found then
    raise exception 'That matter does not exist';
  end if;
  new.started_at := now();
  new.deadline_at := now() + make_interval(mins => m.time_limit_minutes);
  new.snapshot := jsonb_build_object(
    'number', m.number,
    'title', m.title,
    'country', m.country,
    'area', m.area,
    'brief', m.brief,
    'time_limit_minutes', m.time_limit_minutes,
    'procedure_prompt', m.procedure_prompt,
    'draft_prompt', m.draft_prompt,
    'speak_prompt', m.speak_prompt
  );
  new.procedure_answer := '';
  new.draft_answer := '';
  new.recording_path := null;
  new.recording_seconds := null;
  new.followup_questions := '[]'::jsonb;
  new.followup_answers := '[]'::jsonb;
  new.followups_by_ai := null;
  new.followups_asked_at := null;
  new.submitted_at := null;
  new.submitted_late := null;
  new.verdict := null;
  new.feedback := '';
  new.marked_by := null;
  new.marked_at := null;
  return new;
end;
$$;

create or replace trigger matter_attempts_stamp
  before insert on public.matter_attempts
  for each row execute function public.stamp_matter_attempt();

-- After starting: the start, the deadline, the copy and whose it is never
-- change. Handing in stamps its own time and whether it was late. Once
-- handed in, what was handed in is frozen; marking may set the verdict and
-- the paragraph, and only on something handed in.
create or replace function public.guard_matter_attempt()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.matter_id is distinct from old.matter_id
     or new.user_id is distinct from old.user_id
     or new.started_at is distinct from old.started_at
     or new.deadline_at is distinct from old.deadline_at
     or new.snapshot is distinct from old.snapshot then
    raise exception 'An attempt keeps the matter, the person and the clock it started with';
  end if;

  if old.submitted_at is not null then
    if new.procedure_answer is distinct from old.procedure_answer
       or new.draft_answer is distinct from old.draft_answer
       or new.recording_path is distinct from old.recording_path
       or new.recording_seconds is distinct from old.recording_seconds
       or new.followup_questions is distinct from old.followup_questions
       or new.followup_answers is distinct from old.followup_answers
       or new.followups_by_ai is distinct from old.followups_by_ai
       or new.followups_asked_at is distinct from old.followups_asked_at
       or new.submitted_at is distinct from old.submitted_at
       or new.submitted_late is distinct from old.submitted_late then
      raise exception 'What was handed in is not changed afterwards';
    end if;
  elsif new.submitted_at is not null then
    new.submitted_at := now();
    new.submitted_late := now() > old.deadline_at;
  end if;

  if new.verdict is distinct from old.verdict or new.feedback is distinct from old.feedback then
    if old.submitted_at is null then
      raise exception 'Only an attempt that has been handed in can be marked';
    end if;
    new.marked_at := now();
  end if;
  return new;
end;
$$;

create or replace trigger matter_attempts_guard
  before update on public.matter_attempts
  for each row execute function public.guard_matter_attempt();

alter table public.matter_attempts enable row level security;

drop policy if exists matter_attempts_read on public.matter_attempts;
create policy matter_attempts_read on public.matter_attempts
  for select to authenticated using (user_id = auth.uid() or public.is_coach());

-- Starting one: as yourself, on a matter you can see that is up.
drop policy if exists matter_attempts_start on public.matter_attempts;
create policy matter_attempts_start on public.matter_attempts
  for insert to authenticated with check (
    user_id = auth.uid()
    and exists (
      select 1 from public.matters m
      where m.id = matter_attempts.matter_id and m.published
    )
  );

-- Working on it: your own, until it is handed in. The guard above keeps the
-- clock and the copy fixed, and freezes it at hand-in.
drop policy if exists matter_attempts_work on public.matter_attempts;
create policy matter_attempts_work on public.matter_attempts
  for update to authenticated
  using (user_id = auth.uid() and submitted_at is null)
  with check (user_id = auth.uid() and verdict is null and marked_by is null);

-- Learners may change only the columns their work lives in. The follow-up
-- questions are written by the server, which asks them; the answers are the
-- learner's.
revoke update on public.matter_attempts from anon, authenticated;
grant update (
  procedure_answer, draft_answer, recording_path, recording_seconds,
  followup_answers, submitted_at
) on public.matter_attempts to authenticated;

-- -----------------------------------------------------------------------------
-- 3. The lawyer's approach, after you have handed in your own
-- -----------------------------------------------------------------------------
create or replace function public.matter_model_answer(attempt uuid)
returns table (model_answer text, sources text)
language sql
stable
security definer
set search_path = public
as $$
  select m.model_answer, m.sources
  from public.matter_attempts a
  join public.matters m on m.id = a.matter_id
  where a.id = attempt
    and auth.uid() is not null
    and (
      public.is_coach()
      or (a.user_id = auth.uid() and a.submitted_at is not null)
    );
$$;

revoke all on function public.matter_model_answer(uuid) from public;
revoke all on function public.matter_model_answer(uuid) from anon;
grant execute on function public.matter_model_answer(uuid) to authenticated;

-- -----------------------------------------------------------------------------
-- 4. Recordings
-- -----------------------------------------------------------------------------
-- Private. A learner uploads into their own folder, for an attempt of their
-- own that is still open; only staff read the bucket directly, and a learner
-- hears their own recording through a short-lived link the server signs
-- after reading the attempt through their own client.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('matter-recordings', 'matter-recordings', false, 4194304, array[
  'audio/webm',
  'audio/ogg',
  'audio/mp4',
  'audio/mpeg',
  'audio/wav'
])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists matter_recordings_insert_own on storage.objects;
create policy matter_recordings_insert_own on storage.objects
  for insert to authenticated with check (
    bucket_id = 'matter-recordings'
    and (storage.foldername(name))[1] = auth.uid()::text
    and exists (
      select 1 from public.matter_attempts a
      where a.user_id = auth.uid()
        and a.submitted_at is null
        and a.id::text = (storage.foldername(name))[2]
    )
  );

drop policy if exists matter_recordings_staff_read on storage.objects;
create policy matter_recordings_staff_read on storage.objects
  for select to authenticated using (
    bucket_id = 'matter-recordings' and public.is_coach()
  );

-- -----------------------------------------------------------------------------
-- 5. Certificates
-- -----------------------------------------------------------------------------
-- Issued once, by the server, the first time somebody is seen to have met
-- the requirements: every required module finished and the set number of
-- matters marked Good by a lawyer. Insert and select only, like every other
-- record a firm might rely on.
create table if not exists public.certificates (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null unique
             references auth.users (id) on delete cascade,
  country    country not null,
  matters    smallint not null check (matters >= 1),
  issued_at  timestamptz not null default now()
);

create or replace function public.stamp_certificate()
returns trigger language plpgsql set search_path = public as $$
begin
  new.issued_at := now();
  return new;
end;
$$;

create or replace trigger certificates_stamp
  before insert on public.certificates
  for each row execute function public.stamp_certificate();

alter table public.certificates enable row level security;

drop policy if exists certificates_read on public.certificates;
create policy certificates_read on public.certificates
  for select to authenticated using (user_id = auth.uid() or public.is_coach());


-- >>> 0028_draft_matters.sql --------------------------------------

-- =============================================================================
-- Five draft Malaysian matters, unchecked
-- =============================================================================
-- Written with AI assistance as a starting point, on invented facts. They go
-- in unpublished and unsigned, with no author recorded, so that a lawyer can
-- read each one, correct it, and sign it off in the admin area before any
-- learner sees it. Nothing here is a statement of the law until then: the
-- schema refuses to publish a matter nobody has signed off.
--
-- Re-running this file does nothing to a matter that is already there, so a
-- lawyer's corrections are never overwritten.
-- =============================================================================

insert into public.matters (slug, number, title, country, area, brief, time_limit_minutes, model_answer, sources)
values
(
  'my-statutory-demand', 1, 'A statutory demand', 'MY', 'Companies and insolvency',
  $b$Your client, Harimau Fabrication Sdn Bhd, has received a notice of demand under section 466 of the Companies Act 2016 from a supplier, Kilang Besi Utara Sdn Bhd, for RM180,000 said to be due on three invoices. The demand was served at the client's registered office nine days ago.

The client's managing director tells you the steel delivered under the second and third invoices (RM120,000 together) was the wrong grade and was rejected in writing within a week of delivery. The supplier never replied to the rejection. The first invoice (RM60,000) is not disputed, but the client says it has been short of cash since a large customer paid late.

The managing director wants to know whether the company is about to be wound up, and what it should do this week.$b$,
  45,
  $m$How a lawyer would approach it

1. Work out the clock first. A company that does not pay, secure or compound the sum within the time stated in a section 466 demand is deemed unable to pay its debts, which opens the door to a winding-up petition. Check the period the Act now gives and the current prescribed threshold, count from service, and diarise the last day. With nine days gone there is little time.

2. Separate the undisputed part from the disputed part. RM60,000 is admitted. The disputed RM120,000 turns on rejection of the goods, and there is a written rejection the supplier never answered. That is the kind of evidence a court looks for before accepting a dispute is genuine.

3. Identify the procedure. Malaysian practice does not have a separate application to set aside a statutory demand. The usual protective step is an application for an injunction to restrain the presentation of a winding-up petition, on the basis that the debt is bona fide disputed on substantial grounds. A court will also ask whether the company is solvent and whether the undisputed part has been paid or tendered.

4. Advise on the undisputed RM60,000. Paying or tendering it, or offering security, removes the easiest ground for a petition and strengthens the injunction application on the rest. If cash is short, a written proposal to pay by instalments is better than silence.

5. Write to the supplier now: set out the rejection, attach the correspondence, state that RM120,000 is disputed, and ask for an undertaking not to present a petition. Keep it factual.

6. Gather the evidence an affidavit will need: the purchase orders, specifications, delivery orders, the rejection letter and proof it was sent, and any test results on the steel.

The advice to the client, in one line: the company is not wound up by the demand itself, but it must act before the period runs out; pay or offer terms on the RM60,000, dispute the RM120,000 in writing with the evidence, and be ready to apply for an injunction if the supplier will not undertake to hold off.$m$,
  $s$Companies Act 2016, ss 465 and 466. Rules of Court 2012, O 29 (injunctions). Draft written with AI assistance, not yet checked by a lawyer.$s$
),
(
  'my-default-judgment', 2, 'Judgment in default', 'MY', 'Civil procedure',
  $b$Your client, Puan Rosnah, runs a small catering business. She tells you a sealed writ and statement of claim from a party-hire company, Majlis Ceria Enterprise, were left with her son at her house five weeks ago. She thought it was a sales letter and put it in a drawer. Yesterday she received a judgment in default of appearance for RM46,500, with costs.

She says she never agreed the price claimed. She hired tents and chairs for a wedding, but half the chairs never arrived, she complained by WhatsApp on the day, and the company's manager replied that they would "sort out the bill later". She has the messages.

She wants the judgment gone.$b$,
  40,
  $m$How a lawyer would approach it

1. Read the judgment and the court file before anything else: which court, the date of service on the affidavit of service, the date the judgment was entered, and on what basis.

2. Identify the procedure. A judgment entered in default of appearance can be set aside by the court under the Rules of Court 2012 (O 13 r 8), on application by summons supported by an affidavit.

3. Ask whether the judgment is regular or irregular. If service was not properly effected, or the judgment was entered too early, it is irregular and the defendant is generally entitled to have it set aside. Check how the writ was served (leaving it with a family member at home may or may not be good service depending on the mode used) and count the days allowed to enter appearance from the date of service.

4. If it is regular, the client needs to show a defence on the merits: an issue that deserves to be tried. Here, the missing chairs, the complaint on the day and the manager's reply about sorting out the bill go to the amount claimed. Exhibit the messages.

5. Explain the delay honestly in the affidavit. Courts look at how promptly the application is made once the defendant knows of the judgment. File quickly, and ask for a stay of execution in the meantime if enforcement is threatened.

6. Prepare the draft defence to exhibit, so the court can see the defence is real.

The advice to the client, in one line: the judgment can be challenged, but she must move now; we will check whether it was properly obtained, and if it was, we will ask the court to set it aside because she has a real defence on the amount, supported by her messages.$m$,
  $s$Rules of Court 2012, O 12, O 13 r 8. Draft written with AI assistance, not yet checked by a lawyer.$s$
),
(
  'my-limitation', 3, 'An old debt', 'MY', 'Limitation',
  $b$A new client, Encik Farid, lent RM75,000 to a former business partner, Mr Tan, under a written loan agreement signed in March 2019. The full sum was repayable in one lump on 1 March 2020. Mr Tan paid nothing.

In June 2023 Mr Tan sent Encik Farid a WhatsApp message: "I know I owe you the 75k, give me until end of year." Nothing more was paid. Encik Farid has now come to you, in October 2026, asking to sue.

He wants to know if it is too late.$b$,
  35,
  $m$How a lawyer would approach it

1. Identify the cause of action and when it accrued. This is a claim in contract for a debt. The cause of action accrued when the money became repayable and was not paid: 1 March 2020.

2. Identify the limitation period. Under the Limitation Act 1953 (Peninsular Malaysia), an action founded on a contract may not be brought after six years from the date on which the cause of action accrued. Six years from 1 March 2020 ends on 1 March 2026, so on that count the claim is already out of time in October 2026.

3. Look for anything that restarts the clock. The Act provides that where a debt is acknowledged in writing signed by the person liable, the right of action is treated as accruing on the date of the acknowledgment. The June 2023 message admits the debt. If it qualifies as a signed written acknowledgment, time runs afresh from June 2023 and the claim is in time until June 2029.

4. That turns on the message. Check the exact words, that it clearly came from Mr Tan's number, and whether an electronic message satisfies the requirements of writing and signature. Preserve it properly: screenshots, the phone itself, and the chat export.

5. Check the place. If the parties or the transaction are in Sabah or Sarawak, the limitation law there is different and must be checked separately.

6. Act promptly either way: send a letter of demand, then file.

The advice to the client, in one line: on the original dates the claim would be out of time, but Mr Tan's 2023 message admitting the debt is likely to restart the clock, so the claim can probably still be brought; we need to secure that message and issue soon.$m$,
  $s$Limitation Act 1953, ss 6 and 26. Draft written with AI assistance, not yet checked by a lawyer.$s$
),
(
  'my-summary-judgment', 4, 'A defence that does not hold', 'MY', 'Civil procedure',
  $b$Your firm acts for Sinar Logistik Sdn Bhd, which delivered goods for a retailer, Kedai Rumah Hijau Sdn Bhd, for twelve months. Kedai Rumah Hijau stopped paying in the last three months and owes RM212,400 on invoices it signed for on delivery. Its finance manager confirmed the amount in an email in August.

You issued a writ. The defendant entered appearance and has now filed a two-paragraph defence saying only that "the Defendant denies being indebted to the Plaintiff and puts the Plaintiff to strict proof".

Your partner asks you how to bring this to an end without a full trial.$b$,
  45,
  $m$How a lawyer would approach it

1. Identify the procedure: summary judgment under Order 14 of the Rules of Court 2012. It is available where the defendant has entered appearance, and the plaintiff says there is no defence to the claim.

2. Prepare the application: a summons in Form 14 (check the current form), supported by an affidavit verifying the facts and stating the deponent's belief that there is no defence. Exhibit the signed delivery orders, the invoices, the statement of account, and the finance manager's email confirming the amount.

3. Understand the test. Once the plaintiff shows a prima facie case, the burden moves to the defendant to show a triable issue or some other reason for a trial. A bare denial, as here, is generally not enough; the court looks for a real dispute supported by facts.

4. Watch the timing. Check the time limits in Order 14 for filing the application after the defence is served, and diarise them.

5. Expect the defendant to respond with an affidavit raising new points (quality, set-off, a disputed rate). Prepare for that: are any of those points answered by the signed delivery orders and the August email?

6. Ask for interest and costs in the summons, and consider whether part of the claim should be pursued separately if a genuine dispute appears on part only.

The advice, in one line: apply for summary judgment under Order 14 now, with the signed documents and the August email; a bare denial does not raise a triable issue.$m$,
  $s$Rules of Court 2012, O 14. Draft written with AI assistance, not yet checked by a lawyer.$s$
),
(
  'my-interim-injunction', 5, 'Stop the sale', 'MY', 'Injunctions',
  $b$Your client, Dr Leela, is one of two equal shareholders and directors of a clinic company, Klinik Seri Pagi Sdn Bhd. She learned this morning that the other director has signed an agreement to sell the clinic's only premises to his brother-in-law for well below market value. Completion is set for Friday, four days away. No board meeting was held and Dr Leela was not told.

She has the land search, a valuation from last year, and a message from the clinic's accountant mentioning the sale.

She wants it stopped before Friday.$b$,
  45,
  $m$How a lawyer would approach it

1. Identify the procedure: an application for an interim injunction under Order 29 of the Rules of Court 2012, made urgently and, if necessary, ex parte first, given the four days. An ex parte injunction is short-lived and is followed by an inter partes hearing.

2. Identify the underlying claim the injunction protects. The injunction is not free-standing: there must be a cause of action, for example breach of directors' duties, lack of authority to sell without a board resolution, or a shareholder's remedy. A writ or originating process should be filed with, or immediately after, the application.

3. Apply the test the Malaysian courts follow for interim injunctions: is there a bona fide serious issue to be tried; where does the balance of convenience lie, including whether damages would be an adequate remedy; and the court's overall sense of where the least injustice lies. Land is usually treated as unique, which helps on adequacy of damages.

4. Full and frank disclosure. On an ex parte application the client must put everything material before the court, including points against her. Failure can lose the injunction.

5. The undertaking as to damages. The court will usually require the applicant to undertake to pay damages if the injunction turns out to have been wrongly granted. Explain this to Dr Leela, and check she can stand behind it.

6. Evidence by Friday: an affidavit exhibiting the land search, the valuation, the accountant's message, the company's constitution on directors' powers, and any minutes. Consider also lodging a private caveat if there is a caveatable interest, and writing to the purchaser putting them on notice.

The advice, in one line: we can ask the court for an urgent injunction to stop completion, on the basis that the sale was not authorised and is at an undervalue, but she must give an undertaking as to damages and we must disclose everything relevant.$m$,
  $s$Rules of Court 2012, O 29. Companies Act 2016 (directors' duties). Draft written with AI assistance, not yet checked by a lawyer.$s$
)
on conflict (slug) do nothing;


-- >>> 0029_email_work.sql -----------------------------------------

-- =============================================================================
-- Work that arrives by email
-- =============================================================================
-- A lawyer emails a piece of work to the academy's address. The app turns it
-- into a draft post on the work board, under the lawyer's name, and the
-- lawyer checks it and presses Publish. Nothing that arrives by email is ever
-- published by arriving: the post starts unpublished, like any other draft.
--
-- Three columns say where a post came from, so the board can show a draft
-- from email as one, with a reminder to take out client names before it goes
-- up. The email's own message id is kept so that the same email delivered
-- twice (inbound services retry) makes one draft, not two.
-- =============================================================================

alter table public.work_posts
  add column if not exists source text not null default 'form';
alter table public.work_posts drop constraint if exists work_posts_source_known;
alter table public.work_posts
  add constraint work_posts_source_known check (source in ('form', 'email'));

alter table public.work_posts add column if not exists inbound_message_id text;
alter table public.work_posts add column if not exists inbound_from text;
-- Whether the sending domain's own check (SPF) passed. A draft that failed it
-- is still made, because forwarding breaks SPF more often than forgery does,
-- but the page says so, and it is still only a draft.
alter table public.work_posts add column if not exists inbound_verified boolean;

create unique index if not exists work_posts_inbound_message_once
  on public.work_posts (inbound_message_id) where inbound_message_id is not null;


-- >>> 0030_access.sql ---------------------------------------------

-- =============================================================================
-- Who pays, and who does not
-- =============================================================================
-- Somebody training on their own pays. Somebody at a firm or university the
-- academy works with does not: their firm gives them a code, they enter it,
-- and a coach or administrator confirms they really are with that firm. A
-- code on its own opens nothing, because codes get passed around.
--
-- Staff, confirmed trainees and people who joined by a firm's invitation are
-- free without a code, and that is decided in the app, from what the
-- database already records about them.
--
-- Nothing in these three tables is written by a learner. Asking to use a
-- code, recording a payment and confirming a person all go through the
-- server, after it has checked who is asking, so a learner cannot mark
-- themselves as paid or confirmed by writing to a table.
-- =============================================================================

create table if not exists public.access_codes (
  id          uuid primary key default gen_random_uuid(),
  -- What people type: capitals, digits and hyphens, so that "thomas philip"
  -- and "THOMAS-PHILIP" are not two codes that look the same to a person.
  code        text not null unique,
  -- Who it is for, as a person would say it: "Thomas Philip".
  label       text not null,
  active      boolean not null default true,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now()
);

alter table public.access_codes drop constraint if exists access_codes_code_shape;
alter table public.access_codes
  add constraint access_codes_code_shape check (code ~ '^[A-Z0-9-]{4,32}$');
alter table public.access_codes drop constraint if exists access_codes_label_present;
alter table public.access_codes
  add constraint access_codes_label_present check (length(trim(label)) between 1 and 120);

alter table public.access_codes enable row level security;

-- Administrators see the list. Learners never read it: a code is checked by
-- the server, one at a time, so nobody can list what codes exist.
drop policy if exists access_codes_admin_read on public.access_codes;
create policy access_codes_admin_read on public.access_codes
  for select to authenticated using (public.is_admin());

create table if not exists public.access_grants (
  -- One request per person. Entering another code replaces it.
  user_id      uuid primary key references auth.users (id) on delete cascade,
  code_id      uuid not null references public.access_codes (id) on delete restrict,
  requested_at timestamptz not null default now(),
  decision     text,
  decided_by   uuid references auth.users (id) on delete set null,
  decided_at   timestamptz
);

alter table public.access_grants drop constraint if exists access_grants_decision_known;
alter table public.access_grants
  add constraint access_grants_decision_known check (decision in ('confirmed', 'declined'));
-- Nobody confirms themselves, the same rule as signing off your own work.
alter table public.access_grants drop constraint if exists access_grants_not_self;
alter table public.access_grants
  add constraint access_grants_not_self check (decided_by is null or decided_by <> user_id);

create or replace function public.stamp_access_grant()
returns trigger language plpgsql set search_path = public as $$
begin
  -- A new code is a new request: whatever was decided about the old one
  -- does not carry over to a different firm.
  if tg_op = 'UPDATE' and new.code_id is distinct from old.code_id then
    new.requested_at := now();
    new.decision := null;
    new.decided_by := null;
    new.decided_at := null;
    return new;
  end if;
  if tg_op = 'INSERT' then
    new.requested_at := now();
  end if;
  -- The date of a decision is the database's, never the caller's.
  if new.decision is null then
    new.decided_at := null;
    new.decided_by := null;
  elsif tg_op = 'INSERT' or new.decision is distinct from old.decision then
    new.decided_at := now();
  end if;
  return new;
end;
$$;

create or replace trigger access_grants_stamp
  before insert or update on public.access_grants
  for each row execute function public.stamp_access_grant();

create index if not exists access_grants_waiting
  on public.access_grants (requested_at) where decision is null;

alter table public.access_grants enable row level security;

drop policy if exists access_grants_read on public.access_grants;
create policy access_grants_read on public.access_grants
  for select to authenticated using (user_id = auth.uid() or public.is_coach());

create table if not exists public.subscriptions (
  user_id                uuid primary key references auth.users (id) on delete cascade,
  stripe_customer_id     text unique,
  stripe_subscription_id text unique,
  -- Stripe's own word for it: active, trialing, past_due, canceled and so on.
  status                 text,
  current_period_end     timestamptz,
  updated_at             timestamptz not null default now()
);

create or replace function public.touch_subscription()
returns trigger language plpgsql set search_path = public as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create or replace trigger subscriptions_touch
  before insert or update on public.subscriptions
  for each row execute function public.touch_subscription();

alter table public.subscriptions enable row level security;

drop policy if exists subscriptions_read on public.subscriptions;
create policy subscriptions_read on public.subscriptions
  for select to authenticated using (user_id = auth.uid() or public.is_admin());


-- >>> 0031_tutor.sql ----------------------------------------------

-- =============================================================================
-- The tutor
-- =============================================================================
-- Two ways to practise with an AI tutor. "Explain it back": the learner
-- explains an idea as if to a ten-year-old and the tutor stops them at jargon,
-- skipped steps and oversimplification, asking one question at a time.
-- "Test me": five questions from the lawyer-verified bank, one at a time,
-- each followed by what the answer suggests is missing.
--
-- The tutor never states law of its own. What it says about the law comes
-- from a verified question's explanation, which is shown beside it.
--
-- A learner reads their own conversations through the database. Staff read
-- them only through the server, which shows a coach the conversations of
-- people the firm supervises and an administrator everybody's; the page
-- says who can read before the first message. Nothing here is written by a
-- learner directly: the server writes each message after checking who is
-- asking. Once written a message is never changed or deleted, with one
-- exception: an administrator may blank one (somebody typed a client's
-- name), and the record shows who did it and when.
-- =============================================================================

create table if not exists public.tutor_conversations (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users (id) on delete cascade,
  mode        text not null,
  topic       text not null,
  -- The module a "Test me" draws its questions from.
  module_slug text,
  created_at  timestamptz not null default now()
);

-- How many questions this "Test me" was set at when it started, so the
-- count it shows ("Question 2 of 5") does not move if questions are
-- signed off or taken back while it runs.
alter table public.tutor_conversations add column if not exists test_length smallint;

alter table public.tutor_conversations drop constraint if exists tutor_conversations_mode_known;
alter table public.tutor_conversations
  add constraint tutor_conversations_mode_known check (mode in ('explain', 'test'));
alter table public.tutor_conversations drop constraint if exists tutor_conversations_topic_present;
alter table public.tutor_conversations
  add constraint tutor_conversations_topic_present check (length(trim(topic)) between 1 and 200);
alter table public.tutor_conversations drop constraint if exists tutor_conversations_test_length_range;
alter table public.tutor_conversations
  add constraint tutor_conversations_test_length_range
  check (test_length is null or test_length between 1 and 5);

create index if not exists tutor_conversations_by_user
  on public.tutor_conversations (user_id, created_at desc);

create table if not exists public.tutor_messages (
  id                  uuid primary key default gen_random_uuid(),
  conversation_id     uuid not null references public.tutor_conversations (id) on delete cascade,
  role                text not null,
  body                text not null,
  -- "Test me": the verified question this message asks or answers.
  question_version_id uuid references public.question_versions (id) on delete restrict,
  -- "Test me": the option the learner chose, and whether it was right,
  -- worked out by the server from the answer key.
  chosen_option       text,
  correct             boolean,
  created_at          timestamptz not null default now()
);

-- When an administrator blanked this message, and who.
alter table public.tutor_messages add column if not exists redacted_at timestamptz;
alter table public.tutor_messages
  add column if not exists redacted_by uuid references auth.users (id) on delete set null;

alter table public.tutor_messages drop constraint if exists tutor_messages_role_known;
alter table public.tutor_messages
  add constraint tutor_messages_role_known check (role in ('learner', 'tutor'));
alter table public.tutor_messages drop constraint if exists tutor_messages_body_present;
alter table public.tutor_messages
  add constraint tutor_messages_body_present check (length(trim(body)) between 1 and 6000);

create index if not exists tutor_messages_by_conversation
  on public.tutor_messages (conversation_id, created_at);

-- One answer to each question in a test, and each question asked once. Two
-- presses of "Answer" (or two tabs) cannot both be marked, and cannot ask
-- the next question twice.
create unique index if not exists tutor_messages_one_answer
  on public.tutor_messages (conversation_id, question_version_id)
  where role = 'learner' and question_version_id is not null;
create unique index if not exists tutor_messages_one_asking
  on public.tutor_messages (conversation_id, question_version_id)
  where role = 'tutor' and question_version_id is not null;

-- The time of a row is the database's, and a row, once written, stays as it
-- was: a coach reading a conversation reads what was said. Nothing is
-- deleted on its own either; a conversation goes only when the account it
-- belongs to does (a delete that arrives by cascade, from inside another
-- trigger, so pg_trigger_depth() is above one).
create or replace function public.stamp_tutor_row()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    return new;
  end if;
  if tg_op = 'DELETE' and pg_trigger_depth() > 1 then
    return old;
  end if;
  raise exception 'tutor conversations are kept as they were said';
end;
$$;

-- A message: the same, except that an administrator may blank one, once.
-- Only the body changes, only to the fixed words, and the time is the
-- database's. Who did it is set by the server from the signed-in
-- administrator and must be present.
create or replace function public.guard_tutor_message()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    new.redacted_at := null;
    new.redacted_by := null;
    return new;
  end if;
  if tg_op = 'DELETE' then
    if pg_trigger_depth() > 1 then
      return old;
    end if;
    raise exception 'tutor conversations are kept as they were said';
  end if;
  if old.redacted_at is null
     and new.redacted_by is not null
     and new.body = '[Removed by an administrator]'
     and (new.id, new.conversation_id, new.role, new.question_version_id,
          new.chosen_option, new.correct, new.created_at)
         is not distinct from
         (old.id, old.conversation_id, old.role, old.question_version_id,
          old.chosen_option, old.correct, old.created_at) then
    new.redacted_at := now();
    return new;
  end if;
  raise exception 'tutor conversations are kept as they were said';
end;
$$;

create or replace trigger tutor_conversations_stamp
  before insert or update or delete on public.tutor_conversations
  for each row execute function public.stamp_tutor_row();
create or replace trigger tutor_messages_stamp
  before insert or update or delete on public.tutor_messages
  for each row execute function public.guard_tutor_message();

alter table public.tutor_conversations enable row level security;
alter table public.tutor_messages enable row level security;

drop policy if exists tutor_conversations_read on public.tutor_conversations;
create policy tutor_conversations_read on public.tutor_conversations
  for select to authenticated using (user_id = auth.uid());

drop policy if exists tutor_messages_read on public.tutor_messages;
create policy tutor_messages_read on public.tutor_messages
  for select to authenticated using (
    exists (
      select 1 from public.tutor_conversations c
      where c.id = conversation_id and c.user_id = auth.uid()
    )
  );


-- >>> 0032_lesson_signoffs.sql ------------------------------------

-- =============================================================================
-- Lesson sign-offs
-- =============================================================================
-- Lessons are written in the code, not the database, so a reviewer can fix a
-- sentence in one line. Until now nothing recorded that a lawyer had read
-- one. This does: a coach or administrator signs off a lesson exactly as it
-- stands, and the sign-off is pinned to a fingerprint of every word a learner
-- sees (`content_hash`, SHA-256 of the lesson's content). Change a word, a
-- guess or which answer is right and the fingerprint changes, so the old
-- sign-off no longer covers it and the lesson needs signing again.
--
-- A rewritten lesson is shown to learners only once it is signed off. A
-- sign-off is a record somebody is answerable for: it is written by the
-- server after checking who is asking, carries their name and the
-- database's time, and is never changed or deleted.
-- =============================================================================

create table if not exists public.lesson_signoffs (
  id           uuid primary key default gen_random_uuid(),
  lesson_slug  text not null,
  content_hash text not null,
  signed_by    uuid not null references auth.users (id) on delete restrict,
  signed_at    timestamptz not null default now()
);

alter table public.lesson_signoffs drop constraint if exists lesson_signoffs_slug_shape;
alter table public.lesson_signoffs
  add constraint lesson_signoffs_slug_shape check (lesson_slug ~ '^[a-z0-9-]{3,80}$');
alter table public.lesson_signoffs drop constraint if exists lesson_signoffs_hash_shape;
alter table public.lesson_signoffs
  add constraint lesson_signoffs_hash_shape check (content_hash ~ '^[0-9a-f]{64}$');

-- One sign-off per wording. Signing the same words twice adds nothing.
create unique index if not exists lesson_signoffs_one_per_wording
  on public.lesson_signoffs (lesson_slug, content_hash);

-- Only a coach or administrator signs a lesson off, the time is the
-- database's, and a sign-off, once given, stays as it was.
create or replace function public.guard_lesson_signoff()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not exists (
      select 1 from public.profiles p
      where p.id = new.signed_by and (p.is_coach or p.is_admin)
    ) then
      raise exception 'a lesson is signed off by a coach or an administrator';
    end if;
    new.signed_at := now();
    return new;
  end if;
  raise exception 'a lesson sign-off is kept as it was given';
end;
$$;

create or replace trigger lesson_signoffs_guard
  before insert or update or delete on public.lesson_signoffs
  for each row execute function public.guard_lesson_signoff();

-- Read and written by the server only: no policy lets anybody at it through
-- the database directly, so a learner's browser cannot add one.
alter table public.lesson_signoffs enable row level security;


-- >>> 0033_cartoon_avatar.sql -------------------------------------

-- =============================================================================
-- A cartoon of yourself
-- =============================================================================
-- Trainees can build a cartoon face (skin, hair, eyes, glasses, clothes and
-- so on) and it shows beside their name instead of a photo or an initial.
-- Nothing is drawn from a photo: the person picks every part themselves, and
-- what is stored is the list of choices, never a picture.
--
-- The app only ever saves choices from a fixed list in the code and draws the
-- face from them. The database cannot know that list, so it holds the shape:
-- a small object whose names and values are short plain words, nothing
-- else: no lists, no objects, no markup. A value that is not on the app's
-- list is ignored when the face is drawn.
--
-- A person sets and clears their own, through their own session, under the
-- existing rule that a learner may only update their own profile.
-- =============================================================================

alter table public.profiles
  add column if not exists avatar_style jsonb;

alter table public.profiles drop constraint if exists profiles_avatar_style_shape;
alter table public.profiles
  add constraint profiles_avatar_style_shape check (
    avatar_style is null
    or (
      jsonb_typeof(avatar_style) = 'object'
      and octet_length(avatar_style::text) <= 1024
      -- Strict mode: in the default (lax) mode a list is opened up before
      -- it is tested, so ["bob","fro"] would pass as if it were words.
      and not jsonb_path_exists(avatar_style, 'strict $.* ? (@.type() != "string")')
      and not jsonb_path_exists(avatar_style, 'strict $.* ? (!(@ like_regex "^[A-Za-z0-9]{1,40}$"))')
      and not jsonb_path_exists(avatar_style, 'strict $.keyvalue() ? (!(@.key like_regex "^[A-Za-z]{1,40}$"))')
    )
  );


-- >>> 0034_trainee_answer_summary.sql -----------------------------

-- =============================================================================
-- How each learner is getting on, counted in the database
-- =============================================================================
-- Admin, Trainees shows, for each learner, how many questions they answered
-- in the last thirty days, how many were right, when they last answered,
-- and the concept they are weakest on. Those figures were counted in the
-- app from the raw answers, and a request returns at most a thousand rows,
-- so a busy month quietly undercounted everyone. This counts them here and
-- returns one row per person.
--
-- Only the server calls it, after it has checked who is asking and narrowed
-- the list to the people that reader may see. Nobody can call it from the
-- browser.
-- =============================================================================

create or replace function public.learner_answer_summary(ids uuid[], since timestamptz)
returns table (
  user_id       uuid,
  answered      integer,
  right_answers integer,
  last_answered timestamptz,
  weakest       text
)
language sql
stable
set search_path = public
as $$
  select
    p.id as user_id,
    coalesce(a.answered, 0)::integer,
    coalesce(a.right_answers, 0)::integer,
    a.last_answered,
    w.name
  from unnest(ids) as p(id)
  left join lateral (
    select
      count(*) as answered,
      count(*) filter (where q.is_correct) as right_answers,
      max(q.answered_at) as last_answered
    from public.user_question_attempts q
    where q.user_id = p.id
      and q.answered_at >= since
  ) a on true
  left join lateral (
    select c.name
    from public.user_concept_mastery m
    join public.concepts c on c.id = m.concept_id
    where m.user_id = p.id
      and m.attempts >= 2
    order by m.mastery asc, c.name asc
    limit 1
  ) w on true
$$;

revoke all on function public.learner_answer_summary(uuid[], timestamptz) from public;
revoke all on function public.learner_answer_summary(uuid[], timestamptz) from anon;
revoke all on function public.learner_answer_summary(uuid[], timestamptz) from authenticated;
grant execute on function public.learner_answer_summary(uuid[], timestamptz) to service_role;


-- >>> 0035_relabel_questions.sql ----------------------------------

-- =============================================================================
-- Every question's labels, reviewed strictly
-- =============================================================================
-- Scores by area and by topic are built from the labels on each question:
-- its area (domain), its topics (concepts) and its skills. Those labels were
-- attached loosely when the questions were drafted, and a rule that every
-- question must carry a skill forced one onto recall questions ("which court
-- sits in the middle" was tagged attention to detail). In October 2026 every
-- question was reviewed against one rule: a label stays only where answering
-- the question correctly genuinely depends on it. 201 of 203 changed.
--
-- The labels in the code are the same as these. This brings a database that
-- already has the questions up to date, since the app only loads content
-- the database does not have. Running it again changes nothing. A database
-- without the questions yet is unaffected; they arrive labelled correctly.
--
-- What learners have already been credited for under the old labels stays
-- in their record; new answers count under the new ones.
--
-- One statement, on purpose. The Supabase SQL editor can run each statement
-- on its own connection, so a scratch table made by one statement was gone
-- by the next ("relation relabel_0035 does not exist"). Here the list is part
-- of every statement that uses it, inside a single block.
-- =============================================================================

do $$
begin
  drop table if exists relabel_0035;
  create temporary table relabel_0035 (
    slug     text primary key,
    domain   text not null,
    concepts text[] not null,
    skills   text[] not null
  ) on commit drop;

  insert into relabel_0035 (slug, domain, concepts, skills) values
  ('my-cs-apex-court', 'court-system', array['my-court-structure', 'court-hierarchy']::text[], array[]::text[]),
  ('my-cs-two-high-courts', 'court-system', array['my-court-structure']::text[], array[]::text[]),
  ('my-cs-subordinate-courts', 'court-system', array['my-court-structure']::text[], array[]::text[]),
  ('my-cs-sessions-limit', 'court-system', array['my-monetary-jurisdiction']::text[], array[]::text[]),
  ('my-cs-magistrates-limit', 'court-system', array['my-monetary-jurisdiction']::text[], array[]::text[]),
  ('my-cs-syariah-separate', 'court-system', array['syariah-courts']::text[], array[]::text[]),
  ('my-cs-appeal-from-sessions', 'court-system', array['appellate-structure', 'my-court-structure']::text[], array[]::text[]),
  ('my-cs-leave-to-federal-court', 'court-system', array['appellate-structure', 'my-court-structure']::text[], array['procedural-sequencing']::text[]),
  ('my-cp-rules-of-court', 'civil-procedure', array['rules-of-court-2012']::text[], array[]::text[]),
  ('my-cp-writ-or-os', 'civil-procedure', array['originating-process']::text[], array['strategic-reasoning']::text[]),
  ('my-cp-writ-validity', 'civil-procedure', array['originating-process', 'rules-of-court-2012']::text[], array[]::text[]),
  ('my-cp-limitation-contract', 'civil-procedure', array['limitation-periods']::text[], array[]::text[]),
  ('my-cp-appearance-time', 'civil-procedure', array['originating-process', 'rules-of-court-2012']::text[], array[]::text[]),
  ('my-cp-default-judgment', 'civil-procedure', array['default-judgment']::text[], array['procedural-sequencing']::text[]),
  ('my-cp-order-14', 'civil-procedure', array['summary-judgment', 'rules-of-court-2012']::text[], array[]::text[]),
  ('my-cp-discovery', 'civil-procedure', array['discovery', 'rules-of-court-2012']::text[], array[]::text[]),
  ('my-cp-costs-follow-event', 'civil-procedure', array['costs']::text[], array[]::text[]),
  ('my-ev-evidence-act', 'evidence', array['evidence-act-1950']::text[], array[]::text[]),
  ('my-ev-relevance-code', 'evidence', array['evidence-act-1950', 'relevance']::text[], array[]::text[]),
  ('my-ev-expert-opinion', 'evidence', array['evidence-act-1950', 'opinion-evidence']::text[], array[]::text[]),
  ('my-ev-privilege', 'evidence', array['evidence-act-1950', 'client-legal-privilege']::text[], array[]::text[]),
  ('my-ev-without-prejudice', 'evidence', array['settlement-privilege']::text[], array[]::text[]),
  ('my-ev-burden', 'evidence', array['evidence-act-1950', 'onus-of-proof']::text[], array[]::text[]),
  ('my-ev-civil-standard', 'evidence', array['standard-of-proof']::text[], array[]::text[]),
  ('my-ad-leading-questions', 'evidence', array['questioning-rules', 'evidence-act-1950']::text[], array[]::text[]),
  ('my-ad-duty-to-court', 'advocacy', array['duty-to-court', 'candour-and-disclosure']::text[], array['professional-judgment']::text[]),
  ('my-ad-reexamination', 'advocacy', array['re-examination']::text[], array[]::text[]),
  ('my-ad-answer-the-bench', 'advocacy', array['oral-submissions']::text[], array['strategic-reasoning']::text[]),
  ('my-dr-statement-of-claim', 'drafting', array['drafting-pleadings', 'pleadings']::text[], array[]::text[]),
  ('my-dr-affidavit-content', 'drafting', array['affidavits']::text[], array[]::text[]),
  ('my-dr-prayer-for-relief', 'drafting', array['relief-claimed']::text[], array[]::text[]),
  ('my-lr-federal-court-binds', 'legal-reasoning', array['stare-decisis']::text[], array['argument-construction']::text[]),
  ('my-lr-ratio-obiter', 'legal-reasoning', array['ratio-and-obiter']::text[], array[]::text[]),
  ('my-lr-purposive-approach', 'legal-reasoning', array['statutory-interpretation']::text[], array[]::text[]),
  ('my-lr-elements-analysis', 'legal-reasoning', array['elements-analysis', 'issue-identification']::text[], array['argument-construction']::text[]),
  ('my-ad-objection-ground', 'advocacy', array['objections']::text[], array[]::text[]),
  ('my-ad-putting-your-case', 'advocacy', array['browne-v-dunn']::text[], array[]::text[]),
  ('my-dr-letter-of-demand', 'drafting', array['letters-of-demand']::text[], array[]::text[]),
  ('my-dr-chronology', 'drafting', array['chronologies']::text[], array[]::text[]),
  ('my-dr-written-submissions', 'drafting', array['written-submissions']::text[], array[]::text[]),
  ('my-lr-distinguishing', 'legal-reasoning', array['distinguishing']::text[], array[]::text[]),
  ('my-res-start-secondary', 'legal-research', array['research-strategy']::text[], array[]::text[]),
  ('my-res-current-legislation', 'legal-research', array['currency', 'authoritative-sources']::text[], array[]::text[]),
  ('my-res-noting-up', 'legal-research', array['noting-up']::text[], array[]::text[]),
  ('my-res-report-series', 'legal-research', array['authoritative-sources']::text[], array[]::text[]),
  ('my-res-search-terms', 'legal-research', array['search-technique']::text[], array[]::text[]),
  ('my-res-record-and-stop', 'legal-research', array['recording-research']::text[], array[]::text[]),
  ('ch-au-appeal-from-intermediate', 'court-system', array['court-hierarchy', 'appellate-structure']::text[], array[]::text[]),
  ('ch-au-where-hierarchies-meet', 'court-system', array['court-hierarchy', 'federal-jurisdiction']::text[], array[]::text[]),
  ('ch-au-small-claim-starts', 'court-system', array['monetary-jurisdiction']::text[], array[]::text[]),
  ('ch-my-apex', 'court-system', array['my-court-structure', 'court-hierarchy']::text[], array[]::text[]),
  ('ch-my-appeal-from-sessions', 'court-system', array['my-court-structure', 'appellate-structure']::text[], array[]::text[]),
  ('ch-my-two-high-courts', 'court-system', array['my-court-structure', 'court-hierarchy']::text[], array['attention-to-detail']::text[]),
  ('cp-subpoena-non-party-documents', 'civil-procedure', array['subpoenas']::text[], array[]::text[]),
  ('cp-conduct-money', 'civil-procedure', array['subpoenas']::text[], array[]::text[]),
  ('cp-fishing-expedition', 'civil-procedure', array['subpoenas']::text[], array['argument-construction', 'attention-to-detail']::text[]),
  ('cp-discovery-scope', 'civil-procedure', array['discovery']::text[], array[]::text[]),
  ('cp-pleadings-material-facts', 'civil-procedure', array['pleadings']::text[], array[]::text[]),
  ('cp-particulars-function', 'civil-procedure', array['particulars']::text[], array[]::text[]),
  ('cp-default-judgment', 'civil-procedure', array['default-judgment']::text[], array['procedural-sequencing']::text[]),
  ('cp-summary-judgment-vic-test', 'civil-procedure', array['summary-judgment']::text[], array[]::text[]),
  ('cp-limitation-contract-vic', 'civil-procedure', array['limitation-periods']::text[], array[]::text[]),
  ('cp-costs-follow-the-event', 'civil-procedure', array['costs']::text[], array[]::text[]),
  ('cp-indemnity-costs', 'civil-procedure', array['costs']::text[], array[]::text[]),
  ('cp-interlocutory-meaning', 'civil-procedure', array['interlocutory-applications']::text[], array[]::text[]),
  ('cp-service-purpose', 'civil-procedure', array['originating-process']::text[], array['procedural-sequencing']::text[]),
  ('ev-uniform-evidence-jurisdictions', 'evidence', array['uniform-evidence-acts']::text[], array[]::text[]),
  ('ev-relevance-threshold', 'evidence', array['relevance']::text[], array[]::text[]),
  ('ev-hearsay-definition', 'evidence', array['hearsay']::text[], array[]::text[]),
  ('ev-non-hearsay-purpose', 'evidence', array['hearsay']::text[], array['evidence-analysis']::text[]),
  ('ev-opinion-rule-expert', 'evidence', array['opinion-evidence']::text[], array[]::text[]),
  ('ev-advice-privilege', 'evidence', array['client-legal-privilege']::text[], array[]::text[]),
  ('ev-litigation-privilege-scenario', 'evidence', array['client-legal-privilege']::text[], array['evidence-analysis']::text[]),
  ('ev-without-prejudice', 'evidence', array['settlement-privilege']::text[], array[]::text[]),
  ('ev-civil-standard', 'evidence', array['standard-of-proof']::text[], array[]::text[]),
  ('ev-briginshaw', 'evidence', array['standard-of-proof']::text[], array[]::text[]),
  ('ev-onus-civil', 'evidence', array['onus-of-proof']::text[], array[]::text[]),
  ('ev-business-records', 'evidence', array['documentary-evidence', 'hearsay']::text[], array[]::text[]),
  ('ev-leading-questions-in-chief', 'evidence', array['questioning-rules']::text[], array[]::text[]),
  ('cs-final-court-of-appeal', 'court-system', array['court-hierarchy', 'appellate-structure']::text[], array[]::text[]),
  ('cs-special-leave', 'court-system', array['appellate-structure']::text[], array['procedural-sequencing']::text[]),
  ('cs-vic-intermediate-court', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('cs-nsw-intermediate-court', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('cs-act-no-intermediate', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('cs-vic-appeal-from-county', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('cs-fcfcoa', 'court-system', array['federal-jurisdiction']::text[], array[]::text[]),
  ('cs-mode-of-address-judge', 'court-system', array['courtroom-conduct']::text[], array[]::text[]),
  ('cs-tribunal-not-court', 'court-system', array['tribunals']::text[], array[]::text[]),
  ('cs-leave-interlocutory-appeal', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('cs-first-instance', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('cs-parties-terminology', 'court-system', array['court-terminology']::text[], array['attention-to-detail']::text[]),
  ('cs-vic-magistrates-jurisdictional-limit', 'court-system', array['monetary-jurisdiction']::text[], array[]::text[]),
  ('res-start-secondary', 'legal-research', array['research-strategy']::text[], array['procedural-sequencing']::text[]),
  ('res-currency-legislation', 'legal-research', array['currency']::text[], array[]::text[]),
  ('res-noting-up', 'legal-research', array['noting-up']::text[], array[]::text[]),
  ('res-authorised-report', 'legal-research', array['authoritative-sources']::text[], array[]::text[]),
  ('res-search-terms', 'legal-research', array['search-technique']::text[], array[]::text[]),
  ('res-record-what-you-did', 'legal-research', array['recording-research']::text[], array[]::text[]),
  ('res-when-to-stop', 'legal-research', array['knowing-when-to-stop']::text[], array[]::text[]),
  ('ad-browne-v-dunn', 'advocacy', array['browne-v-dunn']::text[], array[]::text[]),
  ('ad-cross-leading-permitted', 'advocacy', array['cross-examination', 'questioning-rules']::text[], array[]::text[]),
  ('ad-re-examination-scope', 'advocacy', array['re-examination']::text[], array[]::text[]),
  ('ad-paramount-duty', 'advocacy', array['duty-to-court']::text[], array[]::text[]),
  ('ad-adverse-authority', 'advocacy', array['candour-and-disclosure']::text[], array['professional-judgment']::text[]),
  ('ad-no-personal-opinion', 'advocacy', array['candour-and-disclosure']::text[], array[]::text[]),
  ('ad-objection-ground', 'advocacy', array['objections']::text[], array[]::text[]),
  ('ad-opening-purpose', 'advocacy', array['oral-submissions']::text[], array[]::text[]),
  ('ad-answering-judicial-question', 'advocacy', array['oral-submissions']::text[], array['strategic-reasoning']::text[]),
  ('ad-concession', 'advocacy', array['oral-submissions']::text[], array['strategic-reasoning']::text[]),
  ('ad-taking-instructions', 'advocacy', array['oral-submissions']::text[], array['professional-judgment']::text[]),
  ('ad-cross-purpose', 'advocacy', array['cross-examination']::text[], array[]::text[]),
  ('ad-witness-preparation-limit', 'advocacy', array['duty-to-court']::text[], array[]::text[]),
  ('lr-ratio-decidendi', 'legal-reasoning', array['ratio-and-obiter']::text[], array[]::text[]),
  ('lr-obiter-persuasive', 'legal-reasoning', array['ratio-and-obiter', 'stare-decisis']::text[], array[]::text[]),
  ('lr-stare-decisis-hierarchy', 'legal-reasoning', array['stare-decisis']::text[], array[]::text[]),
  ('lr-interstate-appellate', 'legal-reasoning', array['appellate-comity']::text[], array[]::text[]),
  ('lr-comity-single-judges', 'legal-reasoning', array['appellate-comity']::text[], array[]::text[]),
  ('lr-purposive-interpretation', 'legal-reasoning', array['statutory-interpretation']::text[], array[]::text[]),
  ('lr-extrinsic-materials', 'legal-reasoning', array['extrinsic-materials']::text[], array[]::text[]),
  ('lr-text-context-purpose', 'legal-reasoning', array['statutory-interpretation']::text[], array[]::text[]),
  ('lr-elements-analysis', 'legal-reasoning', array['elements-analysis']::text[], array['procedural-sequencing']::text[]),
  ('lr-distinguishing', 'legal-reasoning', array['distinguishing']::text[], array[]::text[]),
  ('lr-issue-identification', 'legal-reasoning', array['issue-identification', 'pleadings']::text[], array['attention-to-detail']::text[]),
  ('lr-analogical-reasoning', 'legal-reasoning', array['distinguishing']::text[], array['argument-construction']::text[]),
  ('lr-dissent-status', 'legal-reasoning', array['ratio-and-obiter']::text[], array[]::text[]),
  ('dr-affidavit-sworn-or-affirmed', 'drafting', array['affidavits']::text[], array[]::text[]),
  ('dr-affidavit-no-submissions', 'drafting', array['affidavits']::text[], array[]::text[]),
  ('dr-affidavit-information-and-belief', 'drafting', array['affidavits']::text[], array[]::text[]),
  ('dr-jurat', 'drafting', array['affidavit-formalities']::text[], array[]::text[]),
  ('dr-exhibit-vs-annexure', 'drafting', array['affidavit-formalities']::text[], array[]::text[]),
  ('dr-statutory-declaration', 'drafting', array['statutory-declarations']::text[], array[]::text[]),
  ('dr-letter-of-demand-elements', 'drafting', array['letters-of-demand']::text[], array['professional-judgment']::text[]),
  ('dr-prayer-for-relief', 'drafting', array['relief-claimed']::text[], array[]::text[]),
  ('dr-chronology-purpose', 'drafting', array['chronologies']::text[], array[]::text[]),
  ('dr-first-person-affidavit', 'drafting', array['affidavits']::text[], array[]::text[]),
  ('dr-alterations-initialled', 'drafting', array['affidavit-formalities']::text[], array[]::text[]),
  ('dr-written-submissions-structure', 'drafting', array['written-submissions']::text[], array[]::text[]),
  ('dr-pleading-a-contract-claim', 'drafting', array['drafting-pleadings']::text[], array[]::text[]),
  ('bas-what-is-a-hierarchy', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('bas-what-is-an-appeal', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('bas-what-binding-means', 'legal-reasoning', array['stare-decisis']::text[], array[]::text[]),
  ('bas-trial-vs-appeal-court', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('bas-what-is-jurisdiction', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('bas-first-instance', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('bas-who-decides-facts', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('bas-parties-names', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('adv-my-striking-out-no-evidence', 'civil-procedure', array['rules-of-court-2012', 'pleadings']::text[], array['attention-to-detail']::text[]),
  ('adv-my-adverse-inference-114g', 'evidence', array['evidence-act-1950']::text[], array['statutory-analysis']::text[]),
  ('adv-my-s91-92-oral-variation', 'evidence', array['evidence-act-1950', 'documentary-evidence']::text[], array['evidence-analysis']::text[]),
  ('adv-my-setting-aside-regular-irregular', 'civil-procedure', array['default-judgment', 'rules-of-court-2012']::text[], array['strategic-reasoning']::text[]),
  ('adv-my-order-14a-point-of-law', 'civil-procedure', array['rules-of-court-2012', 'summary-judgment']::text[], array['strategic-reasoning']::text[]),
  ('adv-my-mareva-requirements', 'civil-procedure', array['interlocutory-applications']::text[], array[]::text[]),
  ('adv-my-anton-piller-threshold', 'civil-procedure', array['interlocutory-applications']::text[], array[]::text[]),
  ('adv-my-federal-court-leave-criteria', 'court-system', array['appellate-structure', 'my-court-structure']::text[], array[]::text[]),
  ('adv-my-order-14-triable-issue', 'civil-procedure', array['summary-judgment', 'rules-of-court-2012']::text[], array[]::text[]),
  ('adv-my-limitation-fraud-postponement', 'civil-procedure', array['limitation-periods']::text[], array['strategic-reasoning']::text[]),
  ('adv-au-anshun-estoppel', 'civil-procedure', array['pleadings']::text[], array['attention-to-detail']::text[]),
  ('adv-au-house-v-king', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('adv-au-browne-v-dunn-remedy', 'advocacy', array['browne-v-dunn']::text[], array[]::text[]),
  ('adv-au-dominant-purpose', 'evidence', array['client-legal-privilege']::text[], array['attention-to-detail', 'evidence-analysis']::text[]),
  ('adv-au-jones-v-dunkel-limit', 'evidence', array['onus-of-proof']::text[], array['evidence-analysis']::text[]),
  ('adv-au-briginshaw', 'evidence', array['standard-of-proof']::text[], array[]::text[]),
  ('adv-au-calderbank-vs-formal-offer', 'civil-procedure', array['costs']::text[], array[]::text[]),
  ('adv-au-expert-reasoning-exposed', 'evidence', array['opinion-evidence']::text[], array['evidence-analysis', 'attention-to-detail']::text[]),
  ('adv-au-security-for-costs-impecuniosity', 'civil-procedure', array['costs', 'interlocutory-applications']::text[], array[]::text[]),
  ('adv-au-without-prejudice-exception', 'evidence', array['settlement-privilege']::text[], array['evidence-analysis']::text[]),
  ('aic-approved-tools', 'ethics-and-ai', array['ai-policy']::text[], array[]::text[]),
  ('aic-vendor-terms', 'ethics-and-ai', array['ai-vendor-terms']::text[], array[]::text[]),
  ('aic-client-consent', 'ethics-and-ai', array['ai-client-consent']::text[], array['professional-judgment']::text[]),
  ('aic-incident-path', 'ethics-and-ai', array['ai-incident']::text[], array['professional-judgment']::text[]),
  ('aic-records', 'ethics-and-ai', array['ai-records']::text[], array[]::text[]),
  ('aic-supervision', 'ethics-and-ai', array['ai-supervision']::text[], array[]::text[]),
  ('my-aic-approved-tools', 'ethics-and-ai', array['ai-policy']::text[], array[]::text[]),
  ('my-aic-vendor-terms', 'ethics-and-ai', array['ai-vendor-terms']::text[], array[]::text[]),
  ('my-aic-incident-path', 'ethics-and-ai', array['ai-incident']::text[], array['professional-judgment']::text[]),
  ('my-aic-records', 'ethics-and-ai', array['ai-records']::text[], array[]::text[]),
  ('my-aic-supervision', 'ethics-and-ai', array['ai-supervision']::text[], array[]::text[]),
  ('ai-confidentiality-public-tool', 'ethics-and-ai', array['ai-confidentiality']::text[], array['professional-judgment']::text[]),
  ('ai-fabricated-citation', 'ethics-and-ai', array['ai-verification']::text[], array['professional-judgment']::text[]),
  ('ai-duty-to-court-paramount', 'ethics-and-ai', array['ai-supervision']::text[], array[]::text[]),
  ('ai-disclosure-to-court', 'ethics-and-ai', array['ai-candour']::text[], array['professional-judgment']::text[]),
  ('ai-affidavit-prohibition', 'ethics-and-ai', array['ai-candour', 'affidavits']::text[], array[]::text[]),
  ('ai-privilege-third-party', 'ethics-and-ai', array['ai-privilege']::text[], array[]::text[]),
  ('ai-competence-obligation', 'ethics-and-ai', array['ai-competence']::text[], array[]::text[]),
  ('ai-billing-time', 'ethics-and-ai', array['ai-billing']::text[], array['professional-judgment']::text[]),
  ('ai-advice-is-yours', 'ethics-and-ai', array['ai-supervision']::text[], array[]::text[]),
  ('ai-correcting-the-record', 'ethics-and-ai', array['ai-candour']::text[], array['professional-judgment']::text[]),
  ('my-ai-confidentiality', 'ethics-and-ai', array['ai-confidentiality']::text[], array['professional-judgment']::text[]),
  ('my-ai-fabricated-citation', 'ethics-and-ai', array['ai-verification']::text[], array['professional-judgment']::text[]),
  ('my-ai-bar-council-guidance', 'ethics-and-ai', array['ai-competence']::text[], array[]::text[]),
  ('my-ai-responsibility', 'ethics-and-ai', array['ai-supervision']::text[], array[]::text[]),
  ('my-ai-firm-policy', 'ethics-and-ai', array['ai-policy']::text[], array['professional-judgment']::text[]),
  ('my-ai-competence', 'ethics-and-ai', array['ai-competence']::text[], array[]::text[]),
  ('my-ai-jurisdiction-drift', 'ethics-and-ai', array['ai-competence']::text[], array[]::text[]),
  ('my-ai-correcting-the-record', 'ethics-and-ai', array['ai-candour']::text[], array['professional-judgment']::text[]),
  ('my-bas-what-is-a-hierarchy', 'court-system', array['court-hierarchy']::text[], array[]::text[]),
  ('my-bas-what-is-an-appeal', 'court-system', array['appellate-structure']::text[], array[]::text[]),
  ('my-bas-binding', 'legal-reasoning', array['stare-decisis']::text[], array[]::text[]),
  ('my-bas-two-high-courts-basic', 'court-system', array['my-court-structure']::text[], array[]::text[]),
  ('my-bas-syariah-basic', 'court-system', array['syariah-courts']::text[], array[]::text[]),
  ('my-bas-jurisdiction', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('my-bas-first-instance', 'court-system', array['court-terminology']::text[], array[]::text[]),
  ('my-bas-parties', 'court-system', array['court-terminology']::text[], array[]::text[]);

  update public.questions q
  set domain_id = d.id
  from relabel_0035 l
  join public.domains d on d.slug = l.domain
  where q.slug = l.slug
    and q.domain_id is distinct from d.id;

  delete from public.question_concepts qc
  using public.questions q, relabel_0035 l
  where qc.question_id = q.id
    and q.slug = l.slug;

  insert into public.question_concepts (question_id, concept_id)
  select q.id, c.id
  from relabel_0035 l
  join public.questions q on q.slug = l.slug
  cross join lateral unnest(l.concepts) as wanted(slug)
  join public.concepts c on c.slug = wanted.slug;

  delete from public.question_skills qs
  using public.questions q, relabel_0035 l
  where qs.question_id = q.id
    and q.slug = l.slug;

  insert into public.question_skills (question_id, skill_id)
  select q.id, s.id
  from relabel_0035 l
  join public.questions q on q.slug = l.slug
  cross join lateral unnest(l.skills) as wanted(slug)
  join public.skills s on s.slug = wanted.slug;

  drop table relabel_0035;
end
$$;


-- >>> 0036_third_audit.sql ----------------------------------------

-- =============================================================================
-- The third audit: what the database still allowed that the app never does
-- =============================================================================
-- 1. A coach could delete a session, a certification trainee (and with it
--    every graded entry) or a work post by calling the database directly,
--    because each table had one "for all" policy for coaches. The app never
--    deletes any of them: a session is taken down by unpublishing, a graded
--    entry is corrected in place. Writes are now insert and update only.
-- 2. A work post's file could be pointed at any object in the bucket,
--    including an intern's handed-in work, which the app would then sign a
--    link to for everybody who can see the post. A post's files now have to
--    sit in that post's own folder.
-- 3. A learner could set their matter recording's path to anybody's file,
--    which the server would then sign. It now has to be under their own
--    folder and that attempt.
-- 4. A learner could set their photo to any address on the internet, which
--    every coach opening Admin, Trainees would then load. It now has to be
--    their own file in the avatars bucket.
-- 5. Scores by area were added up per concept, so a question tagged with
--    three concepts counted three times. area_scores counts answers, once
--    each, by the question's own area: the share of answers that were right,
--    as the pages say. Server only.
-- =============================================================================

-- 1. No deletes by coaches ----------------------------------------------------

drop policy if exists coach_sessions_write on public.coach_sessions;
drop policy if exists coach_sessions_insert on public.coach_sessions;
create policy coach_sessions_insert on public.coach_sessions
  for insert to authenticated with check (public.is_coach());
drop policy if exists coach_sessions_update on public.coach_sessions;
create policy coach_sessions_update on public.coach_sessions
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

-- The register had no read policy of its own: "for all" covered reading
-- too. Coaches keep reading it.
drop policy if exists certification_trainees_read on public.certification_trainees;
create policy certification_trainees_read on public.certification_trainees
  for select to authenticated using (public.is_coach());
drop policy if exists certification_entries_read on public.certification_entries;
create policy certification_entries_read on public.certification_entries
  for select to authenticated using (public.is_coach());

drop policy if exists certification_trainees_write on public.certification_trainees;
drop policy if exists certification_trainees_insert on public.certification_trainees;
create policy certification_trainees_insert on public.certification_trainees
  for insert to authenticated with check (public.is_coach());
drop policy if exists certification_trainees_update on public.certification_trainees;
create policy certification_trainees_update on public.certification_trainees
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

drop policy if exists certification_entries_write on public.certification_entries;
drop policy if exists certification_entries_insert on public.certification_entries;
create policy certification_entries_insert on public.certification_entries
  for insert to authenticated with check (public.is_coach());
drop policy if exists certification_entries_update on public.certification_entries;
create policy certification_entries_update on public.certification_entries
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

drop policy if exists work_posts_write on public.work_posts;
drop policy if exists work_posts_insert on public.work_posts;
create policy work_posts_insert on public.work_posts
  for insert to authenticated with check (public.is_coach());
drop policy if exists work_posts_update on public.work_posts;
create policy work_posts_update on public.work_posts
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

-- 2. A post's files live in its own folder -------------------------------------

alter table public.work_posts drop constraint if exists work_posts_files_own_folder;
alter table public.work_posts add constraint work_posts_files_own_folder check (
  (file_path is null or file_path like 'posts/' || id::text || '/%')
  and (memo_path is null or memo_path like 'posts/' || id::text || '/%')
);

-- 3. A recording lives under its own learner and attempt -----------------------

alter table public.matter_attempts drop constraint if exists matter_attempts_recording_own_folder;
alter table public.matter_attempts add constraint matter_attempts_recording_own_folder check (
  recording_path is null
  or recording_path ~ ('^' || user_id::text || '/' || id::text || '/[0-9]+\.[a-z0-9]+$')
);

-- 4. A photo is your own file in the avatars bucket ----------------------------

alter table public.profiles drop constraint if exists profiles_avatar_own_file;
alter table public.profiles add constraint profiles_avatar_own_file check (
  avatar_url is null
  or avatar_url like '%/storage/v1/object/public/avatars/' || id::text || '/%'
);

-- 5. Scores by area, one count per answer --------------------------------------

create or replace function public.area_scores(uid uuid)
returns table (domain_id uuid, answered integer, right_answers integer)
language sql
stable
set search_path = public
as $$
  select q.domain_id,
         count(*)::integer,
         (count(*) filter (where a.is_correct))::integer
  from public.user_question_attempts a
  join public.questions q on q.id = a.question_id
  where a.user_id = uid
  group by q.domain_id
$$;

revoke all on function public.area_scores(uuid) from public;
revoke all on function public.area_scores(uuid) from anon;
revoke all on function public.area_scores(uuid) from authenticated;
grant execute on function public.area_scores(uuid) to service_role;


-- >>> 0037_firm_admin.sql -----------------------------------------

-- =============================================================================
-- The firm administrator: the firm's own person who runs their people
-- =============================================================================
-- Each firm gets its own copy of the academy: its own Vercel project and its
-- own database, so one firm never shares a table with another. Inside a copy
-- there were two staff flags. An administrator owns the product: writes the
-- questions, matters and daily brief and publishes them. A coach is the lawyer
-- who signs content off and supervises the juniors.
--
-- A firm buying this needs a third: somebody at the firm who runs their own
-- people without being handed the question bank. They invite people and
-- confirm trainees, run the joining checklist and the firm's own documents,
-- make and switch off the firm's codes, set the programme dates, post and mark
-- work, and see the firm's figures. They do not write or publish content.
--
-- In the database a firm administrator is a coach: everything is_coach()
-- opens (the work board, the register, sessions, reading people's records)
-- they need too. In the app they are not a reviewer: signing a question, a
-- matter or a lesson off asks for the coach flag itself, so a firm
-- administrator who is not a lawyer cannot sign legal content off. A firm
-- administrator who is a lawyer is given both flags.
--
-- Only an administrator, the service role or the database owner may change
-- the flag. guard_profile_privileges() is redefined whole here from its
-- latest body (0016), with the new flag added to the first clause.
-- =============================================================================

alter table public.profiles
  add column if not exists is_firm_admin boolean not null default false;

comment on column public.profiles.is_firm_admin is
  'Runs the firm''s own people: invitations, the joining checklist, codes, '
  'programme dates, the work board and the firm''s figures. Never writes or '
  'publishes content, and does not sign content off unless also a coach. '
  'Read through public.is_firm_admin(), which an administrator also answers.';

create or replace function public.is_coach()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select p.is_coach or p.is_admin or p.is_firm_admin
       from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

create or replace function public.is_firm_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select p.is_firm_admin or p.is_admin from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

revoke all on function public.is_firm_admin() from public;
revoke all on function public.is_firm_admin() from anon;
grant execute on function public.is_firm_admin() to authenticated;

create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.is_admin is distinct from old.is_admin
      or new.is_coach is distinct from old.is_coach
      or new.is_firm_admin is distinct from old.is_firm_admin)
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin, is_coach and is_firm_admin may only be changed by an administrator';
  end if;

  if new.starts_on is distinct from old.starts_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'starts_on may only be changed by an administrator';
  end if;

  if new.ends_on is distinct from old.ends_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'ends_on may only be changed by an administrator';
  end if;

  new.id := old.id;
  return new;
end;
$$;

-- The leaderboard is the firm's choice, so the firm administrator makes it.
drop policy if exists firm_settings_admin on public.firm_settings;
create policy firm_settings_admin on public.firm_settings
  for update to authenticated using (public.is_firm_admin()) with check (public.is_firm_admin());

-- A firm administrator is staff, so, like administrators and coaches, they
-- are not on the learners' leaderboard. Redefined whole from its 0025 body.
create or replace function public.weekly_leaderboard()
returns table (place integer, first_name text, xp integer, is_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  with totals as (
    select
      p.id,
      -- A first name, or "Someone". A display name that is really the
      -- email's local part (what sign-up fills in when no name is given)
      -- is not a first name and would put the email on every dashboard.
      case
        when nullif(trim(p.display_name), '') is null then 'Someone'
        when p.display_name like '%@%' then 'Someone'
        when lower(trim(p.display_name)) = lower(split_part(coalesce(p.email, ''), '@', 1)) then 'Someone'
        else split_part(trim(p.display_name), ' ', 1)
      end as first_name,
      coalesce(sum(x.amount), 0)::integer as xp
    from public.profiles p
    left join public.xp_events x
      on x.user_id = p.id
     and x.created_at >= now() - interval '7 days'
    where not p.is_admin
      and not coalesce(p.is_coach, false)
      and not p.is_firm_admin
      and not p.leaderboard_opt_out
    group by p.id, p.display_name
  ),
  ranked as (
    select id, first_name, xp,
           rank() over (order by xp desc, first_name asc, id asc)::integer as place
    from totals
    where xp > 0
  )
  select place, first_name, xp, id = auth.uid() as is_me
  from ranked
  where auth.uid() is not null
    and (select leaderboard_enabled from public.firm_settings where id)
    and (place <= 10 or id = auth.uid())
  order by place;
$$;


-- >>> 0038_jurisdiction_and_tutor.sql -----------------------------

-- =============================================================================
-- Each country's law reaches only that country's learners
-- =============================================================================
-- Australian and Malaysian law are kept strictly apart: a rule from the wrong
-- one is not merely irrelevant, it is wrong. The app already filters by the
-- learner's country, but two doors in the database did not:
--
-- 1. v_question_delivery showed every published question, from both
--    countries, to anybody signed in. The app reads it with the service role,
--    so it never relied on that; a learner calling the database directly
--    could read the other country's bank. It now shows a learner only their
--    own country's questions. Staff and the service role still see both.
-- 2. The daily facts read policy was "published", with no country, so the
--    same was true of the daily brief. It now checks the learner's country
--    too, and staff still pass.
--
-- The view keeps its body from 0004 and only gains the condition, so its
-- columns, its grants and everything that reads it are unchanged.
-- =============================================================================

-- The caller's own country. SECURITY DEFINER for the same reason is_coach()
-- is: a policy calls it, and it must not depend on the caller being able to
-- read their own profile through that table's RLS.
create or replace function public.caller_country()
returns country
language sql
stable
security definer
set search_path = public
as $$
  select p.country from public.profiles p where p.id = auth.uid();
$$;

revoke all on function public.caller_country() from public;
grant execute on function public.caller_country() to authenticated, service_role;

-- 1. The delivery view ---------------------------------------------------------

-- A definer view runs as its owner, but current_user inside it is still the
-- caller, which is how the service role is told apart from a learner here.
create or replace view public.v_question_delivery
with (security_invoker = false) as
select
  q.id                as question_id,
  q.slug,
  q.country,
  q.domain_id,
  d.slug              as domain_slug,
  d.name              as domain_name,
  qv.id               as question_version_id,
  qv.version,
  qv.question_type,
  qv.scenario,
  qv.stem,
  qv.options,
  qv.difficulty,
  qv.jurisdiction,
  qv.court
from public.questions q
join public.question_versions qv
  on qv.question_id = q.id and qv.is_current
join public.domains d on d.id = q.domain_id
where q.status = 'published'
  and (
    current_user in ('service_role', 'postgres', 'supabase_admin')
    or public.is_coach()
    or q.country = public.caller_country()
  );

revoke all on public.v_question_delivery from anon, authenticated;
grant select on public.v_question_delivery to authenticated;

comment on view public.v_question_delivery is
  'Questions as a learner may see them: no answer key, no explanation, and only '
  'their own country''s. Staff and the service role see both countries. Country '
  'is carried so a session can be filtered to one legal system without joining '
  'back to a table learners cannot read.';

-- 2. The daily brief -----------------------------------------------------------

drop policy if exists daily_facts_read_published on public.daily_facts;
create policy daily_facts_read_published on public.daily_facts
  for select to authenticated using (
    status = 'published'
    and (public.is_coach() or country = public.caller_country())
  );


-- >>> 0039_uploads_and_email.sql ----------------------------------

-- =============================================================================
-- Uploads, email and names: the fourth audit
-- =============================================================================
-- 1. A coach's file or voice memo on a work post now carries the same
--    declaration an intern makes when handing work in: nothing in it
--    identifies a client. The database refuses a post with a file or a memo
--    and no declaration.
-- 2. A learner's recorded explanation on a matter carries it too.
-- 3. A file handed in carries the nonce of the form it came from, so pressing
--    the button twice, or a retry after a slow upload, makes one submission.
-- 4. Entering a firm's code is limited: ten wrong codes in an hour and the
--    form stops looking codes up, so the codes cannot be guessed by trying.
-- 5. A display name is one to eighty characters, and the signup trigger
--    shortens what arrives instead of failing on it.
-- 6. A draft from email records what vouched for the sender: DMARC, or a
--    DKIM signature from the From address's own domain. SPF on its own no
--    longer lets an email in, because it checks the envelope sender, which
--    is not the address anybody sees.
--
-- None of the checks here is "not valid" (see 0024: a not valid check is
-- re-checked on every update of an old row, which froze rows solid). The old
-- rows are brought into line first, below, and every check is then validated
-- against everything already there.
-- =============================================================================

-- 1. A coach's upload carries a declaration ------------------------------------

alter table public.work_posts
  add column if not exists declared_clean boolean not null default false;

-- Posts with a file or a memo from before the declaration existed. There was
-- no box to tick when they went up, so these are marked as covered rather than
-- left to fail the check below; without this, no old post with a file could
-- be edited again, not even to take it down. The one exception is a draft
-- that arrived by email and is not up: nobody may have looked at that
-- attachment, so it is taken off the draft instead of being vouched for. The
-- file itself stays in storage under the post's folder; the coach attaches
-- it again, with the declaration, if they still want it.
update public.work_posts
   set file_path = null, file_name = null
 where source = 'email' and not published
   and file_path is not null and not declared_clean;

update public.work_posts
   set declared_clean = true
 where not declared_clean
   and (file_path is not null or memo_path is not null);

alter table public.work_posts drop constraint if exists work_posts_files_declared_clean;
alter table public.work_posts add constraint work_posts_files_declared_clean check (
  (file_path is null and memo_path is null) or declared_clean
);

-- 2. A matter recording carries a declaration ----------------------------------

alter table public.matter_attempts
  add column if not exists recording_declared_clean boolean not null default false;

-- Recordings from before the declaration existed, marked as covered for the
-- same reason as the posts above: an attempt that cannot be updated cannot
-- be marked. This runs before the guard below learns the column, so it
-- reaches attempts already handed in as well.
update public.matter_attempts
   set recording_declared_clean = true
 where recording_path is not null and not recording_declared_clean;

alter table public.matter_attempts drop constraint if exists matter_attempts_recording_declared_clean;
alter table public.matter_attempts add constraint matter_attempts_recording_declared_clean check (
  recording_path is null or recording_declared_clean
);

-- The learner makes the declaration through their own client, with the
-- recording, so they may write the column; the guard freezes it at hand-in.
grant update (recording_declared_clean) on public.matter_attempts to authenticated;

-- As in 0027, with the declaration added to what is frozen at hand-in.
create or replace function public.guard_matter_attempt()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.matter_id is distinct from old.matter_id
     or new.user_id is distinct from old.user_id
     or new.started_at is distinct from old.started_at
     or new.deadline_at is distinct from old.deadline_at
     or new.snapshot is distinct from old.snapshot then
    raise exception 'An attempt keeps the matter, the person and the clock it started with';
  end if;

  if old.submitted_at is not null then
    if new.procedure_answer is distinct from old.procedure_answer
       or new.draft_answer is distinct from old.draft_answer
       or new.recording_path is distinct from old.recording_path
       or new.recording_seconds is distinct from old.recording_seconds
       or new.recording_declared_clean is distinct from old.recording_declared_clean
       or new.followup_questions is distinct from old.followup_questions
       or new.followup_answers is distinct from old.followup_answers
       or new.followups_by_ai is distinct from old.followups_by_ai
       or new.followups_asked_at is distinct from old.followups_asked_at
       or new.submitted_at is distinct from old.submitted_at
       or new.submitted_late is distinct from old.submitted_late then
      raise exception 'What was handed in is not changed afterwards';
    end if;
  elsif new.submitted_at is not null then
    new.submitted_at := now();
    new.submitted_late := now() > old.deadline_at;
  end if;

  if new.verdict is distinct from old.verdict or new.feedback is distinct from old.feedback then
    if old.submitted_at is null then
      raise exception 'Only an attempt that has been handed in can be marked';
    end if;
    new.marked_at := now();
  end if;
  return new;
end;
$$;

-- 3. One submission per form ----------------------------------------------------

-- Made by the form when it is drawn. Null on everything handed in before.
alter table public.work_submissions add column if not exists client_nonce uuid;

create unique index if not exists work_submissions_client_nonce_once
  on public.work_submissions (client_nonce) where client_nonce is not null;

-- As in 0022, with the nonce added to what is handed in and never changes.
create or replace function public.guard_work_mark()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.id is distinct from old.id
     or new.post_id is distinct from old.post_id
     or new.user_id is distinct from old.user_id
     or new.file_path is distinct from old.file_path
     or new.file_name is distinct from old.file_name
     or new.note is distinct from old.note
     or new.declared_clean is distinct from old.declared_clean
     or new.client_nonce is distinct from old.client_nonce
     or new.submitted_at is distinct from old.submitted_at then
    raise exception 'A submission is what was handed in; only the marking may change';
  end if;
  if new.verdict is distinct from old.verdict
     or new.feedback is distinct from old.feedback then
    new.marked_at := now();
    -- Through the API the marker is the person signed in, whatever the
    -- request said. The server marks with the service role, where there is
    -- no signed-in person, and names the coach from their session itself.
    if auth.uid() is not null then
      new.marked_by := auth.uid();
    end if;
  else
    -- Nothing about the mark changed, so neither may its name or its date.
    new.marked_at := old.marked_at;
    new.marked_by := old.marked_by;
  end if;
  return new;
end;
$$;

-- 4. Wrong codes, counted ---------------------------------------------------------

-- One row per code entered that matched nothing. Written by the server with
-- the service role and read by it; no learner policy, so a learner can
-- neither read the count nor clear it.
create table if not exists public.code_attempts (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references auth.users (id) on delete cascade,
  attempted_at timestamptz not null default now()
);

create index if not exists code_attempts_user_recent
  on public.code_attempts (user_id, attempted_at desc);

alter table public.code_attempts enable row level security;
revoke all on public.code_attempts from anon, authenticated;

-- 5. A display name is one to eighty characters ---------------------------------

-- Anything already there is brought inside the rule first: spaces off both
-- ends, cut to eighty, and a name that is nothing but spaces becomes no name.
update public.profiles
   set display_name = nullif(btrim(left(btrim(display_name), 80)), '')
 where display_name is not null
   and (display_name <> btrim(display_name) or char_length(display_name) > 80 or btrim(display_name) = '');

alter table public.profiles drop constraint if exists profiles_display_name_length;
alter table public.profiles add constraint profiles_display_name_length check (
  display_name is null or char_length(display_name) between 1 and 80
);

-- As in 0018, with the name cut to the same rule. The name arrives from the
-- browser and could be any length; a signup that failed on it would leave an
-- auth user with no profile.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  chosen_track learner_track :=
    case when new.raw_user_meta_data ->> 'track' = 'litigation_trainee'
      then 'litigation_trainee' else 'general' end;
begin
  insert into public.profiles (id, email, display_name, country, track)
  values (
    new.id,
    new.email,
    coalesce(
      nullif(btrim(left(btrim(new.raw_user_meta_data ->> 'display_name'), 80)), ''),
      nullif(btrim(left(split_part(new.email, '@', 1), 80)), '')
    ),
    case
      when chosen_track = 'litigation_trainee' then 'MY'
      when new.raw_user_meta_data ->> 'country' = 'MY' then 'MY'
      else 'AU'
    end::country,
    chosen_track
  )
  on conflict (id) do nothing;

  insert into public.user_streaks (user_id) values (new.id)
  on conflict (user_id) do nothing;

  return new;
end;
$$;

-- 6. What vouched for an email's sender -------------------------------------------

-- 'dmarc' or 'dkim' (a signature from the From address's own domain). Null on
-- drafts from before this, which were let in on SPF alone, and the page says
-- so on those.
alter table public.work_posts add column if not exists inbound_auth text;
alter table public.work_posts drop constraint if exists work_posts_inbound_auth_known;
alter table public.work_posts add constraint work_posts_inbound_auth_known check (
  inbound_auth is null or inbound_auth in ('dmarc', 'dkim')
);


-- >>> 0040_signoff_integrity.sql ----------------------------------

-- =============================================================================
-- A sign-off, a mark and a hand-in mean what they say
-- =============================================================================
-- A fourth audit tried each record a firm relies on through the public API,
-- with an ordinary sign-in token, and found these.
--
-- 1. An administrator could write question versions, daily facts, questions
--    and invitations directly. Each had one "for all" policy, so an
--    administrator could put somebody else's name on a sign-off and backdate
--    it, empty "who wrote this" and then sign off their own words, rewrite a
--    signed-off explanation or fact and keep the sign-off, or delete a
--    signed-off fact. Every write the app makes to these tables goes through
--    the server with the service role, after the role is checked, so the
--    policies now only read. Triggers hold the rules for every caller,
--    the server included: new words clear the sign-off, the writer cannot be
--    emptied, and a sign-off is dated by the database.
--
-- 2. A coach could mark their own hand-in, on the work board or on a matter,
--    and five matters they marked Good themselves issued a certificate.
--
-- 3. Question versions carry an "updated at", so the review card can say
--    which words the reviewer read and the sign-off lands only on those.
--
-- 4. A learner could declare homework for a day that had not come yet by
--    writing directly. The server writes it now, after its own checks.
--
-- 5. The first-run page granted administrator rights with a check and a
--    write, so two people pressing it together could both be made one. One
--    function now does both under a lock.
--
-- 6. A matter could be handed in empty by writing directly.
--
-- 7. A learner could clear "choose your own password" without choosing one.
-- =============================================================================

-- 1. Sign-offs ------------------------------------------------------------------

drop policy if exists questions_admin on public.questions;
drop policy if exists questions_admin_read on public.questions;
create policy questions_admin_read on public.questions
  for select to authenticated using (public.is_admin());

drop policy if exists question_versions_admin on public.question_versions;
drop policy if exists question_versions_admin_read on public.question_versions;
create policy question_versions_admin_read on public.question_versions
  for select to authenticated using (public.is_admin());

-- Learners keep reading the published pool through daily_facts_read_published.
drop policy if exists daily_facts_admin on public.daily_facts;
drop policy if exists daily_facts_admin_read on public.daily_facts;
create policy daily_facts_admin_read on public.daily_facts
  for select to authenticated using (public.is_admin());

drop policy if exists joiner_invitations_admin on public.joiner_invitations;
drop policy if exists joiner_invitations_admin_read on public.joiner_invitations;
create policy joiner_invitations_admin_read on public.joiner_invitations
  for select to authenticated using (public.is_admin());

-- The policies already refuse these; the rights go too, so a policy added by
-- mistake later does not quietly reopen them. Truncate ignores policies.
revoke insert, update, delete, truncate on public.questions from anon, authenticated;
revoke insert, update, delete, truncate on public.question_versions from anon, authenticated;
revoke insert, update, delete, truncate on public.daily_facts from anon, authenticated;
revoke insert, update, delete, truncate on public.joiner_invitations from anon, authenticated;

-- Which words the reviewer read. Touched on every change, so the server can
-- make a sign-off conditional on it in the same statement.
alter table public.question_versions
  add column if not exists updated_at timestamptz not null default now();

create or replace trigger question_versions_touch
  before update on public.question_versions
  for each row execute function public.touch_updated_at();

-- One guard for both tables. The trigger's arguments are the columns a
-- sign-off covers on that table; the stem, options and answer of a question
-- are frozen already, so a version only lists what can change in place.
--
-- Not security definer: it has to see the caller in current_user. The
-- service role and the database owner are the server and the migrations; an
-- authenticated caller is somebody with a sign-in token.
create or replace function public.guard_signoff()
returns trigger language plpgsql set search_path = public as $$
declare
  server boolean := current_user in ('service_role', 'postgres', 'supabase_admin');
  was jsonb;
  now_is jsonb;
  col text;
  reworded boolean := false;
  signing boolean;
begin
  if tg_op = 'UPDATE' then
    -- Who wrote it is what stops them signing it off. It empties only when
    -- the account itself is removed, which is the foreign key doing it.
    if old.created_by is not null and new.created_by is null
       and (not server or exists (select 1 from auth.users u where u.id = old.created_by)) then
      raise exception 'Who wrote this is part of the record and cannot be cleared';
    end if;

    was := to_jsonb(old);
    now_is := to_jsonb(new);
    foreach col in array tg_argv loop
      if now_is -> col is distinct from was -> col then
        reworded := true;
      end if;
    end loop;

    -- A sign-off was a statement about the words that were there. New words
    -- have not been signed off by anybody, whatever the request said.
    if reworded then
      if new.verification_status = 'human_verified' then
        new.verification_status := 'requires_review';
      end if;
      new.verified_by := null;
      new.verified_at := null;
      new.review_due_on := null;
      if old.verification_status = 'human_verified' then
        if tg_table_name = 'daily_facts' then
          if new.status = 'verified' then
            new.status := 'requires_review';
          end if;
        elsif new.is_current then
          update public.questions set status = 'requires_review'
          where id = new.question_id and status = 'verified';
        end if;
      end if;
      return new;
    end if;
  end if;

  -- Giving a sign-off: a new name, or the status coming back to verified.
  signing := new.verified_by is not null and (
    tg_op = 'INSERT'
    or new.verified_by is distinct from old.verified_by
    or (new.verification_status = 'human_verified'
        and old.verification_status is distinct from 'human_verified')
  );

  if signing then
    -- Through the API the name on a sign-off is the person signed in. The
    -- server signs for the coach whose session it checked, and names them.
    if not server and new.verified_by is distinct from auth.uid() then
      raise exception 'A sign-off is in the name of the person giving it';
    end if;
    new.verified_at := now();
  elsif not server and new.verification_status = 'human_verified'
        and (tg_op = 'INSERT' or old.verification_status is distinct from 'human_verified') then
    raise exception 'A sign-off is in the name of the person giving it';
  elsif tg_op = 'UPDATE' then
    -- No new sign-off, so its date stays as it was, or goes with the name.
    new.verified_at := case when new.verified_by is null then null else old.verified_at end;
  elsif new.verified_by is null then
    new.verified_at := null;
  end if;
  return new;
end;
$$;

-- Named to run after the freeze and before the expiry stamp, which then
-- clears the expiry of anything this took the sign-off from.
create or replace trigger question_versions_guard_signoff
  before insert or update on public.question_versions
  for each row execute function public.guard_signoff(
    'explanation', 'why_it_matters', 'common_misconception', 'memory_trick',
    'source_id', 'source_reference', 'source_url', 'source_checked_on'
  );

create or replace trigger daily_facts_guard_signoff
  before insert or update on public.daily_facts
  for each row execute function public.guard_signoff(
    'title', 'body', 'why_it_matters', 'jurisdiction'
  );

-- 2. Nobody marks their own work ---------------------------------------------------
-- Any self-mark already there is cleared first, so the rule can be checked
-- against every row rather than added "not valid", which would freeze those
-- rows (see 0024). Under this rule they were never marks: the work goes back
-- to waiting for a coach, and a certificate already issued is left alone.
update public.work_submissions
set verdict = null, feedback = '', marked_by = null
where marked_by is not null and marked_by = user_id;

update public.matter_attempts
set verdict = null, feedback = '', marked_by = null
where marked_by is not null and marked_by = user_id;

alter table public.work_submissions drop constraint if exists work_submissions_not_self_marked;
alter table public.work_submissions
  add constraint work_submissions_not_self_marked check (marked_by is null or marked_by <> user_id);

alter table public.matter_attempts drop constraint if exists matter_attempts_not_self_marked;
alter table public.matter_attempts
  add constraint matter_attempts_not_self_marked check (marked_by is null or marked_by <> user_id);

-- 4. Homework is declared through the server --------------------------------------
-- The server checks the day has come round before writing. Learners still
-- read their own through homework_declarations_select_own.
drop policy if exists homework_declarations_insert_own on public.homework_declarations;
revoke insert on public.homework_declarations from anon, authenticated;

-- 5. One first administrator ------------------------------------------------------
-- The check and the grant in one call, under a lock, so two people pressing
-- the first-run button at once cannot both come away an administrator. True
-- when this call made them one. The server alone may call it.
create or replace function public.claim_first_admin(uid uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(hashtext('public.claim_first_admin'));
  if exists (select 1 from public.profiles where is_admin) then
    return false;
  end if;
  update public.profiles set is_admin = true where id = uid;
  return found;
end;
$$;

revoke all on function public.claim_first_admin(uuid) from public;
revoke all on function public.claim_first_admin(uuid) from anon;
revoke all on function public.claim_first_admin(uuid) from authenticated;
grant execute on function public.claim_first_admin(uuid) to service_role;

-- 6. A hand-in has its parts ------------------------------------------------------
-- The same rule as missingForHandIn in src/lib/matters/rules.ts: the
-- procedure, the advice, the follow-up questions asked, and an answer to
-- every one of them. Text counts when it has something other than spaces.
-- Redefined whole from its 0039 body, which also freezes the recording's
-- declaration at hand-in.
create or replace function public.guard_matter_attempt()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.matter_id is distinct from old.matter_id
     or new.user_id is distinct from old.user_id
     or new.started_at is distinct from old.started_at
     or new.deadline_at is distinct from old.deadline_at
     or new.snapshot is distinct from old.snapshot then
    raise exception 'An attempt keeps the matter, the person and the clock it started with';
  end if;

  if old.submitted_at is not null then
    if new.procedure_answer is distinct from old.procedure_answer
       or new.draft_answer is distinct from old.draft_answer
       or new.recording_path is distinct from old.recording_path
       or new.recording_seconds is distinct from old.recording_seconds
       or new.recording_declared_clean is distinct from old.recording_declared_clean
       or new.followup_questions is distinct from old.followup_questions
       or new.followup_answers is distinct from old.followup_answers
       or new.followups_by_ai is distinct from old.followups_by_ai
       or new.followups_asked_at is distinct from old.followups_asked_at
       or new.submitted_at is distinct from old.submitted_at
       or new.submitted_late is distinct from old.submitted_late then
      raise exception 'What was handed in is not changed afterwards';
    end if;
  elsif new.submitted_at is not null then
    if new.procedure_answer !~ '\S'
       or new.draft_answer !~ '\S'
       or jsonb_typeof(new.followup_questions) is distinct from 'array'
       or jsonb_array_length(new.followup_questions) = 0
       or jsonb_typeof(new.followup_answers) is distinct from 'array'
       or exists (
         select 1
         from generate_series(0, jsonb_array_length(new.followup_questions) - 1) i
         where coalesce(new.followup_answers ->> i, '') !~ '\S'
       ) then
      raise exception 'A matter is handed in with the procedure, the advice and an answer to every follow-up question';
    end if;
    new.submitted_at := now();
    new.submitted_late := now() > old.deadline_at;
  end if;

  if new.verdict is distinct from old.verdict or new.feedback is distinct from old.feedback then
    if old.submitted_at is null then
      raise exception 'Only an attempt that has been handed in can be marked';
    end if;
    new.marked_at := now();
  end if;
  return new;
end;
$$;

-- 7. Choosing your own password ---------------------------------------------------
-- The flag comes off when the server has seen the new password saved, never
-- because a request asked. Everything else is as 0024 left it.
create or replace function public.guard_profile_identity()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'UPDATE'
     and old.must_change_password and not new.must_change_password
     and current_user not in ('service_role', 'postgres', 'supabase_admin') then
    new.must_change_password := true;
  end if;

  if current_user in ('service_role', 'postgres', 'supabase_admin') or public.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    -- Only reachable where the signup trigger did not make the row. Nothing
    -- the firm decides may arrive with it.
    new.starts_on := null;
    new.ends_on := null;
    new.must_change_password := false;
    new.diagnostic_completed_at := null;
    new.created_at := now();
    return new;
  end if;

  new.email := old.email;
  new.created_at := old.created_at;
  -- Set by the server when the diagnostic is finished, not by the learner.
  new.diagnostic_completed_at := old.diagnostic_completed_at;
  -- Nor may a person set "choose your own password" on themselves.
  if new.must_change_password and not old.must_change_password then
    new.must_change_password := false;
  end if;
  return new;
end;
$$;


-- >>> 0041_cohorts.sql --------------------------------------------

-- =============================================================================
-- Cohorts: each intake's own dates, clock and holidays
-- =============================================================================
-- The programme was built for one intake: 2 to 30 November 2026, rounds at
-- 7, 8, 9 and 10am Kuala Lumpur time, Deepavali skipped. A firm runs more
-- than one intake, and a firm outside Kuala Lumpur runs on its own clock, so
-- each intake is now a cohort with its own first and last day, timezone,
-- round hours and the public holidays it does not run on.
--
-- A trainee belongs to at most one cohort (`profiles.cohort_id`). Their start
-- and end dates are still on their own profile, because homework, rounds and
-- the joining checklist all read them there: putting somebody in a cohort
-- copies its dates on, and changing a cohort's dates moves its people with
-- it. Anybody in no cohort keeps the programme as it was.
--
-- Written by the server only, after the app has checked the caller is an
-- administrator or the firm's administrator. Everybody signed in may read a
-- cohort: a trainee's pages need their own, and nothing in one is private.
-- =============================================================================

create table if not exists public.cohorts (
  id          uuid primary key default gen_random_uuid(),
  name        text not null check (char_length(trim(name)) between 1 and 80),
  starts_on   date not null,
  ends_on     date not null,
  timezone    text not null check (char_length(timezone) between 3 and 60),
  round_hours smallint[] not null,
  holidays    jsonb not null default '[]'::jsonb,
  created_by  uuid references auth.users (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  constraint cohorts_dates_in_order check (ends_on >= starts_on),
  constraint cohorts_round_hours_sane check (
    cardinality(round_hours) between 1 and 8
    and 5 <= all (round_hours)
    and 20 >= all (round_hours)
  ),
  constraint cohorts_holidays_list check (jsonb_typeof(holidays) = 'array')
);

comment on table public.cohorts is
  'An intake: its first and last day, the timezone its rounds run on, the '
  'hours they open at and the public holidays it skips. Server-written.';

create or replace trigger cohorts_touch before update on public.cohorts
  for each row execute function public.touch_updated_at();

alter table public.cohorts enable row level security;

drop policy if exists cohorts_read on public.cohorts;
create policy cohorts_read on public.cohorts
  for select to authenticated using (true);

revoke insert, update, delete, truncate on public.cohorts from anon, authenticated;

alter table public.profiles
  add column if not exists cohort_id uuid references public.cohorts (id) on delete set null;

comment on column public.profiles.cohort_id is
  'The intake this person is in. Set by the server for an administrator or '
  'the firm''s administrator, never by the person.';

-- The privilege guard, redefined whole from its 0037 body with the cohort
-- added: which intake somebody is in decides when their mornings are, so it
-- is the firm's decision, not theirs.
create or replace function public.guard_profile_privileges()
returns trigger language plpgsql set search_path = public as $$
begin
  if (new.is_admin is distinct from old.is_admin
      or new.is_coach is distinct from old.is_coach
      or new.is_firm_admin is distinct from old.is_firm_admin)
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'is_admin, is_coach and is_firm_admin may only be changed by an administrator';
  end if;

  if new.starts_on is distinct from old.starts_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'starts_on may only be changed by an administrator';
  end if;

  if new.ends_on is distinct from old.ends_on
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'ends_on may only be changed by an administrator';
  end if;

  if new.cohort_id is distinct from old.cohort_id
     and current_user not in ('service_role', 'postgres', 'supabase_admin')
     and not public.is_admin() then
    raise exception 'cohort_id may only be changed by an administrator';
  end if;

  new.id := old.id;
  return new;
end;
$$;


-- >>> 0042_firm_reports.sql ---------------------------------------

-- =============================================================================
-- Firm reports: who was active in which month
-- =============================================================================
-- A firm is invoiced on the number of its people who were active in a month,
-- so the figure has to be one a firm can check: somebody counts for a month
-- when they answered a question, ticked a day's homework, handed in work or
-- started a practice matter in it. Logging in and looking around does not
-- count.
--
-- Counted in the database, once per person per month, because counting raw
-- answers in the app stops at the thousand rows a request returns (see 0034).
-- Months are calendar months on the firm's clock, passed in as a timezone.
-- Service role only: the report page has checked the caller is the firm's
-- administrator, and it passes the people the firm supervises.
-- =============================================================================

create or replace function public.firm_activity(
  ids uuid[],
  since timestamptz,
  until timestamptz,
  zone text default 'Asia/Kuala_Lumpur'
)
returns table (user_id uuid, month date)
language sql
stable
set search_path = public
as $$
  select distinct x.user_id, date_trunc('month', x.at at time zone zone)::date
  from (
    select a.user_id, a.answered_at as at
      from public.user_question_attempts a
     where a.user_id = any (ids) and a.answered_at >= since and a.answered_at < until
    union all
    select h.user_id, h.declared_at
      from public.homework_declarations h
     where h.user_id = any (ids) and h.declared_at >= since and h.declared_at < until
    union all
    select s.user_id, s.submitted_at
      from public.work_submissions s
     where s.user_id = any (ids) and s.submitted_at >= since and s.submitted_at < until
    union all
    select m.user_id, m.started_at
      from public.matter_attempts m
     where m.user_id = any (ids) and m.started_at >= since and m.started_at < until
  ) x
$$;

revoke all on function public.firm_activity(uuid[], timestamptz, timestamptz, text) from public;
revoke all on function public.firm_activity(uuid[], timestamptz, timestamptz, text) from anon;
revoke all on function public.firm_activity(uuid[], timestamptz, timestamptz, text) from authenticated;
grant execute on function public.firm_activity(uuid[], timestamptz, timestamptz, text) to service_role;


-- >>> 0043_account_erasure.sql ------------------------------------

-- =============================================================================
-- Account erasure: a person can leave, and the firm keeps its training records
-- =============================================================================
-- Until now nobody could delete their account. Deleting the auth user would
-- cascade into user_question_attempts, whose trigger refuses every delete, and
-- into the firm-half records, which are append-only for everybody. Malaysia's
-- PDPA gives a person the right to ask, and Apple requires a way out of any
-- phone app, so there has to be one.
--
-- The owner's decision: remove the person's name, email and photo, and do
-- not destroy what the firm relies on. The account stays as a row named
-- "Deleted account", and is banned at the auth server so it can never be
-- signed in to again (done by the server, src/lib/account/erasure.ts, which
-- also changes the sign-in email and password and deletes the stored files).
-- What stays can still identify the person; 0045 adds the review for it.
--
-- What goes, because it is the person and not the firm's record:
--   * the name, email, photo and cartoon, timezone, goals and career stage on
--     the profile (the name becomes "Deleted account");
--   * tutor conversations and their messages;
--   * wrong-code attempts (code_attempts);
--   * a request to join on a firm's code that nobody has decided yet;
--   * matter recordings: a voice is the person, so the file is deleted and
--     the column emptied, even on a matter already handed in;
--   * the email and name on the invitation they accepted.
-- There is no push or device token table to clear.
--
-- What stays, under the same account id, now named "Deleted account",
-- because it is the firm's training record: answers, homework declarations,
-- work claims, submissions and their files, the work-board messages and
-- comments (0045 replaces the person's own unless kept for supervision),
-- matter attempts (the written answers and the mark), onboarding
-- acknowledgements, declarations, confirmations and decisions, certificates,
-- XP, mastery and streaks. Written answers, messages, files and notes may
-- still identify the person even without their name. This is a choice the
-- owner can change: anything listed here can be added to erase_account with
-- a matching guard exception.
--
-- Not touched here: the certification register (certification_trainees). It
-- was typed by a coach and not linked to any account. 0045 lets an
-- administrator link it, and a deletion then queues it for review.
--
-- Staff accounts are refused: take the staff role off at Admin, Staff first.
-- =============================================================================

alter table public.profiles add column if not exists erased_at timestamptz;

-- -----------------------------------------------------------------------------
-- 1. The erasure itself, one transaction, the server only
-- -----------------------------------------------------------------------------
-- Security definer so it can do, inside the guards, what nobody can do
-- through the API. The guards below recognise it by two things together: a
-- transaction-local setting naming the person being erased, and the current
-- user being this function's owner, which only happens inside a security
-- definer function it owns (or for the database owner, who can do anything
-- anyway). A client that sets the setting itself is still `authenticated`
-- or `service_role`, and is refused.
--
-- Running it twice is safe and changes nothing the first run did not, so the
-- server can retry deleting files. It returns the recording paths it cleared.
create or replace function public.erase_account(uid uuid)
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  who public.profiles%rowtype;
  recordings text[];
  erased_address text := 'erased-' || uid::text || '@invalid.invalid';
begin
  select * into who from public.profiles where id = uid for update;
  if not found then
    raise exception 'There is no such account';
  end if;
  if who.is_admin or who.is_coach or who.is_firm_admin then
    raise exception 'A staff account is not erased this way: take the staff role off first';
  end if;

  perform set_config('app.erasing', uid::text, true);

  select coalesce(array_agg(recording_path order by id), '{}') into recordings
    from public.matter_attempts
   where user_id = uid and recording_path is not null;
  update public.matter_attempts set recording_path = null
   where user_id = uid and recording_path is not null;

  -- Messages go with their conversation, by cascade.
  delete from public.tutor_conversations where user_id = uid;
  delete from public.code_attempts where user_id = uid;
  delete from public.access_grants where user_id = uid and decision is null;

  -- The invitation stays, so the firm still supervises the record (and
  -- counts its months); who it was addressed to does not.
  update public.joiner_invitations
     set email = erased_address, display_name = ''
   where accepted_by = uid;

  update public.profiles set
    display_name = 'Deleted account',
    email = erased_address,
    avatar_url = null,
    avatar_style = null,
    career_stage = null,
    improvement_goals = '{}',
    daily_goal_minutes = 10,
    timezone = case when country = 'MY' then 'Asia/Kuala_Lumpur' else 'Australia/Melbourne' end,
    leaderboard_opt_out = true,
    must_change_password = false,
    erased_at = coalesce(erased_at, now())
  where id = uid;

  perform set_config('app.erasing', '', true);
  return recordings;
end;
$$;

revoke all on function public.erase_account(uuid) from public;
revoke all on function public.erase_account(uuid) from anon;
revoke all on function public.erase_account(uuid) from authenticated;
grant execute on function public.erase_account(uuid) to service_role;

-- Whether this row is being erased right now, by erase_account. Not security
-- definer: it has to see the caller's own current_user to tell the function
-- apart from a client that set the same setting.
create or replace function public.erasing(uid uuid)
returns boolean
language sql
stable
set search_path = public
as $$
  select uid is not null
    and coalesce(current_setting('app.erasing', true), '') = uid::text
    and current_user = (
      select pg_get_userbyid(p.proowner) from pg_proc p
      where p.oid = 'public.erase_account(uuid)'::regprocedure
    );
$$;

-- -----------------------------------------------------------------------------
-- 2. Erased stays erased
-- -----------------------------------------------------------------------------
-- Nobody sets erased_at but erase_account, and once set nobody clears or
-- moves it, the service role and administrators included. The name, email
-- and picture it cleared stay cleared, and an erased account is never made
-- staff, so there is no way back to a person through this row.
create or replace function public.guard_profile_erasure()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.erased_at := null;
    return new;
  end if;

  if old.erased_at is not null then
    if new.erased_at is distinct from old.erased_at then
      raise exception 'An erased account stays erased';
    end if;
    if new.display_name is distinct from old.display_name
       or new.email is distinct from old.email
       or new.avatar_url is distinct from old.avatar_url
       or new.avatar_style is distinct from old.avatar_style then
      raise exception 'An erased account''s name, email and picture stay cleared';
    end if;
    if (new.is_admin and not old.is_admin)
       or (new.is_coach and not old.is_coach)
       or (new.is_firm_admin and not old.is_firm_admin) then
      raise exception 'An erased account cannot be made staff';
    end if;
    return new;
  end if;

  if new.erased_at is not null and not public.erasing(old.id) then
    raise exception 'An account is erased only by erase_account';
  end if;
  return new;
end;
$$;

create or replace trigger profiles_guard_erasure
  before insert or update on public.profiles
  for each row execute function public.guard_profile_erasure();

-- -----------------------------------------------------------------------------
-- 3. The two frozen records erasure has to reach into
-- -----------------------------------------------------------------------------
-- A handed-in matter is frozen (0039, 0040). Erasure may empty its recording
-- and nothing else: every other column must come out exactly as it went in.
-- Otherwise redefined whole from its 0040 body.
create or replace function public.guard_matter_attempt()
returns trigger language plpgsql set search_path = public as $$
begin
  if public.erasing(old.user_id)
     and new.recording_path is null
     and (to_jsonb(new) - 'recording_path') = (to_jsonb(old) - 'recording_path') then
    return new;
  end if;

  if new.matter_id is distinct from old.matter_id
     or new.user_id is distinct from old.user_id
     or new.started_at is distinct from old.started_at
     or new.deadline_at is distinct from old.deadline_at
     or new.snapshot is distinct from old.snapshot then
    raise exception 'An attempt keeps the matter, the person and the clock it started with';
  end if;

  if old.submitted_at is not null then
    if new.procedure_answer is distinct from old.procedure_answer
       or new.draft_answer is distinct from old.draft_answer
       or new.recording_path is distinct from old.recording_path
       or new.recording_seconds is distinct from old.recording_seconds
       or new.recording_declared_clean is distinct from old.recording_declared_clean
       or new.followup_questions is distinct from old.followup_questions
       or new.followup_answers is distinct from old.followup_answers
       or new.followups_by_ai is distinct from old.followups_by_ai
       or new.followups_asked_at is distinct from old.followups_asked_at
       or new.submitted_at is distinct from old.submitted_at
       or new.submitted_late is distinct from old.submitted_late then
      raise exception 'What was handed in is not changed afterwards';
    end if;
  elsif new.submitted_at is not null then
    if new.procedure_answer !~ '\S'
       or new.draft_answer !~ '\S'
       or jsonb_typeof(new.followup_questions) is distinct from 'array'
       or jsonb_array_length(new.followup_questions) = 0
       or jsonb_typeof(new.followup_answers) is distinct from 'array'
       or exists (
         select 1
         from generate_series(0, jsonb_array_length(new.followup_questions) - 1) i
         where coalesce(new.followup_answers ->> i, '') !~ '\S'
       ) then
      raise exception 'A matter is handed in with the procedure, the advice and an answer to every follow-up question';
    end if;
    new.submitted_at := now();
    new.submitted_late := now() > old.deadline_at;
  end if;

  if new.verdict is distinct from old.verdict or new.feedback is distinct from old.feedback then
    if old.submitted_at is null then
      raise exception 'Only an attempt that has been handed in can be marked';
    end if;
    new.marked_at := now();
  end if;
  return new;
end;
$$;

-- A tutor conversation went only with the account (0031). The account now
-- stays, so erasure deletes the conversation itself; its messages still go
-- by cascade. Otherwise redefined whole from its 0031 body.
create or replace function public.stamp_tutor_row()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    return new;
  end if;
  if tg_op = 'DELETE' and (pg_trigger_depth() > 1 or public.erasing(old.user_id)) then
    return old;
  end if;
  raise exception 'tutor conversations are kept as they were said';
end;
$$;

-- -----------------------------------------------------------------------------
-- 4. Names
-- -----------------------------------------------------------------------------
-- On the work board an erased person reads "Deleted account", not "Deleted".
-- The address is set only by erase_account and a learner cannot change their
-- own (0024). Otherwise redefined whole from its 0026 body.
create or replace function public.shown_first_name(display_name text, email text)
returns text
language sql
immutable
set search_path = public
as $$
  select case
    when email like 'erased-%@invalid.invalid' then 'Deleted account'
    when nullif(trim(display_name), '') is null then 'Someone'
    when display_name like '%@%' then 'Someone'
    when lower(trim(display_name)) = lower(split_part(coalesce(email, ''), '@', 1)) then 'Someone'
    else split_part(trim(display_name), ' ', 1)
  end;
$$;

-- An erased account is not on the leaderboard, whatever its opt-out says.
-- Redefined whole from its 0037 body.
create or replace function public.weekly_leaderboard()
returns table (place integer, first_name text, xp integer, is_me boolean)
language sql
stable
security definer
set search_path = public
as $$
  with totals as (
    select
      p.id,
      -- A first name, or "Someone". A display name that is really the
      -- email's local part (what sign-up fills in when no name is given)
      -- is not a first name and would put the email on every dashboard.
      case
        when nullif(trim(p.display_name), '') is null then 'Someone'
        when p.display_name like '%@%' then 'Someone'
        when lower(trim(p.display_name)) = lower(split_part(coalesce(p.email, ''), '@', 1)) then 'Someone'
        else split_part(trim(p.display_name), ' ', 1)
      end as first_name,
      coalesce(sum(x.amount), 0)::integer as xp
    from public.profiles p
    left join public.xp_events x
      on x.user_id = p.id
     and x.created_at >= now() - interval '7 days'
    where not p.is_admin
      and not coalesce(p.is_coach, false)
      and not p.is_firm_admin
      and not p.leaderboard_opt_out
      and p.erased_at is null
    group by p.id, p.display_name
  ),
  ranked as (
    select id, first_name, xp,
           rank() over (order by xp desc, first_name asc, id asc)::integer as place
    from totals
    where xp > 0
  )
  select place, first_name, xp, id = auth.uid() as is_me
  from ranked
  where auth.uid() is not null
    and (select leaderboard_enabled from public.firm_settings where id)
    and (place <= 10 or id = auth.uid())
  order by place;
$$;


-- >>> 0044_publication_gate.sql -----------------------------------

-- =============================================================================
-- Nothing reaches a learner until a lawyer has signed it off
-- =============================================================================
-- Loading the content published the Australian questions and daily facts
-- straight away, still marked as needing review, so that a new install had a
-- working training loop. The Malaysian bank was always held back. That left
-- Australian learners answering questions no lawyer had checked, with
-- nothing on the screen to say so, which breaks the rule the product stands
-- on: legal content is published only once a named lawyer has signed it off.
--
-- The rule now holds in the database, for both countries:
--
-- 1. Anything published without a sign-off is taken back to review. It is
--    not marked as withdrawn, so "put everything back" cannot republish it.
-- 2. Learners receive questions and daily facts only when the current
--    wording carries a lawyer's sign-off, whatever the status says. The
--    delivery view and the daily brief's read policy both check it.
-- 3. Publishing something without a sign-off is refused. Content that loses
--    its sign-off while published (its wording or source changed) is taken
--    back to review in the same statement.
-- =============================================================================

-- 1. Take back what was published unsigned --------------------------------------

update public.questions q
   set status = 'requires_review'
 where q.status = 'published'
   and not exists (
     select 1 from public.question_versions v
      where v.question_id = q.id and v.is_current and v.verification_status = 'human_verified'
   );

update public.daily_facts
   set status = 'requires_review'
 where status = 'published'
   and verification_status is distinct from 'human_verified';

-- 2. Learners receive only signed-off content -----------------------------------
-- The view is redefined whole from its 0038 body, with the sign-off added.

create or replace view public.v_question_delivery
with (security_invoker = false) as
select
  q.id                as question_id,
  q.slug,
  q.country,
  q.domain_id,
  d.slug              as domain_slug,
  d.name              as domain_name,
  qv.id               as question_version_id,
  qv.version,
  qv.question_type,
  qv.scenario,
  qv.stem,
  qv.options,
  qv.difficulty,
  qv.jurisdiction,
  qv.court
from public.questions q
join public.question_versions qv
  on qv.question_id = q.id and qv.is_current
join public.domains d on d.id = q.domain_id
where q.status = 'published'
  and qv.verification_status = 'human_verified'
  and (
    current_user in ('service_role', 'postgres', 'supabase_admin')
    or public.is_coach()
    or q.country = public.caller_country()
  );

drop policy if exists daily_facts_read_published on public.daily_facts;
create policy daily_facts_read_published on public.daily_facts
  for select to authenticated using (
    status = 'published'
    and verification_status = 'human_verified'
    and (public.is_coach() or country = public.caller_country())
  );

-- 3. Publishing needs a sign-off ------------------------------------------------

create or replace function public.question_publish_gate()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.status = 'published'
     and (tg_op = 'INSERT' or old.status is distinct from 'published')
     and not exists (
       select 1 from public.question_versions v
        where v.question_id = new.id and v.is_current and v.verification_status = 'human_verified'
     ) then
    raise exception 'A question is published only once a lawyer has signed off its current wording';
  end if;
  return new;
end;
$$;

create or replace trigger questions_publish_gate
  before insert or update of status on public.questions
  for each row execute function public.question_publish_gate();

-- A question whose current wording is not signed off does not stay
-- published: a new version, or a sign-off cleared by a change of wording,
-- takes it back to review in the same statement.
create or replace function public.question_version_publish_gate()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.is_current and new.verification_status is distinct from 'human_verified' then
    update public.questions
       set status = 'requires_review'
     where id = new.question_id and status = 'published';
  end if;
  return null;
end;
$$;

revoke all on function public.question_version_publish_gate() from public;

-- Fires on every update, not only on updates that name these columns: a
-- sign-off cleared by guard_signoff (a corrected explanation) changes
-- verification_status without the statement naming it, and a trigger "of"
-- columns would never see it.
create or replace trigger question_versions_publish_gate
  after insert or update on public.question_versions
  for each row execute function public.question_version_publish_gate();

-- Named to sort after daily_facts_guard_signoff (0040), so it sees a sign-off
-- that a change of wording has just cleared.
create or replace function public.fact_publish_gate()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.status = 'published' and new.verification_status is distinct from 'human_verified' then
    if tg_op = 'UPDATE' and old.status = 'published' then
      new.status := 'requires_review';
    else
      raise exception 'A daily fact is published only once a lawyer has signed it off';
    end if;
  end if;
  return new;
end;
$$;

create or replace trigger daily_facts_publish_gate
  before insert or update on public.daily_facts
  for each row execute function public.fact_publish_gate();


-- >>> 0045_erasure_hardening.sql ----------------------------------

-- =============================================================================
-- Deleting an account, made safe to rely on
-- =============================================================================
-- 0043 let a person delete their account. The owner reviewed it and asked for
-- six things, all of which are here.
--
-- 1. Access ends in the database, whatever Supabase Auth does. 0043 relied on
--    the auth server banning the account. If that call failed after the
--    database had been cleared, a session already open, or an access token
--    still inside its hour, carried on working. Now:
--      * erase_account deletes the person's sessions and refresh tokens in the
--        same transaction, so no token can be refreshed;
--      * every request PostgREST serves first runs check_request(), which
--        refuses a caller whose profile is erased, so a token that is still
--        valid reaches nothing;
--      * every table with Row Level Security, and storage.objects, carries a
--        restrictive policy refusing an erased caller, in case the pre-request
--        check is ever not configured.
--
-- 2. Deletion is a recorded job (account_erasures) that can be resumed. Each
--    step records when it finished: the database, the sessions, sign-in (a new
--    address, a password nobody knows and a ban), and the stored files. The
--    server (src/lib/account/erasure.ts) runs whatever is not finished, a
--    daily job retries what failed, and administrators see every step at
--    Admin, Deletions. A job is complete only when every step is.
--
-- 3. What stays is not anonymous, and nothing here says it is. The name,
--    email and photo are removed. Written answers, messages, attachments and
--    certification records that the firm keeps may still identify the person,
--    which is why there is a review (5 and 6 below).
--
-- 4. Work-board messages and comments are kept only where supervision needs
--    them. On deletion the person's own messages and comments are replaced
--    with a short notice unless a coach or administrator marked one "kept for
--    supervision", with a reason. Messages and comments on a piece of work
--    that closed longer ago than the retention period (24 months by default,
--    WORK_BOARD_RETENTION_MONTHS in src/lib/account/retention.ts) are replaced
--    the same way by the daily job, unless kept for supervision.
--
-- 5. Finding what may still identify somebody. The job keeps the name the
--    person had (former_display_name) only while the review is open, so the
--    review can search coaches' messages and comments for it; closing the
--    review clears it. erasure_identifying_records() lists what remains.
--
-- 6. The certification register can now be linked to an account
--    (certification_trainees.profile_id, set by an administrator). Deleting a
--    linked account queues every linked trainee record and entry for a
--    decision: redact the identifying details (names and free text; grades,
--    dates and box numbers stay) or retain, with a reason. The review closes
--    only once every item is decided.
--
-- Everything here can be run again.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. The words that replace removed text
-- -----------------------------------------------------------------------------
-- The app shows the same words (src/lib/account/retention.ts), and a test
-- holds the two together.
create or replace function public.redacted_text(reason text)
returns text
language sql
immutable
set search_path = public
as $$
  select case reason
    when 'erasure' then 'Removed when the account was deleted.'
    when 'retention' then 'Removed at the end of the retention period.'
    when 'review' then 'Removed by an administrator to protect personal information.'
  end;
$$;

-- -----------------------------------------------------------------------------
-- 2. The job
-- -----------------------------------------------------------------------------
create table if not exists public.account_erasures (
  user_id             uuid primary key references auth.users (id) on delete cascade,
  requested_by        uuid references auth.users (id) on delete set null,
  requested_at        timestamptz not null default now(),
  former_display_name text,
  pending_files       text[] not null default '{}',
  database_done_at    timestamptz,
  sessions_done_at    timestamptz,
  auth_done_at        timestamptz,
  storage_done_at     timestamptz,
  attempts            integer not null default 0,
  last_attempt_at     timestamptz,
  last_error          text,
  completed_at        timestamptz,
  review_closed_at    timestamptz,
  review_closed_by    uuid references auth.users (id) on delete set null
);

alter table public.account_erasures drop constraint if exists account_erasures_complete_means_every_step;
alter table public.account_erasures add constraint account_erasures_complete_means_every_step check (
  completed_at is null
  or (database_done_at is not null and sessions_done_at is not null
      and auth_done_at is not null and storage_done_at is not null)
);
alter table public.account_erasures drop constraint if exists account_erasures_name_only_while_open;
alter table public.account_erasures add constraint account_erasures_name_only_while_open check (
  review_closed_at is null or former_display_name is null
);
alter table public.account_erasures drop constraint if exists account_erasures_error_length;
alter table public.account_erasures add constraint account_erasures_error_length check (
  last_error is null or length(last_error) <= 2000
);

create index if not exists account_erasures_incomplete_idx
  on public.account_erasures (last_attempt_at nulls first)
  where completed_at is null;

alter table public.account_erasures enable row level security;
-- No policy for anybody: the server reads and writes it with the service role.
revoke all on public.account_erasures from public, anon, authenticated;
grant select, insert, update on public.account_erasures to service_role;

-- A finished step stays finished, the request stays who and when it was, a
-- closed review stays closed, and the former name can only be cleared.
create or replace function public.guard_account_erasure()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.user_id is distinct from old.user_id
     or new.requested_at is distinct from old.requested_at
     or (new.requested_by is distinct from old.requested_by and new.requested_by is not null) then
    raise exception 'A deletion keeps who asked for it and when';
  end if;
  if (old.database_done_at is not null and new.database_done_at is distinct from old.database_done_at)
     or (old.sessions_done_at is not null and new.sessions_done_at is null)
     or (old.auth_done_at is not null and new.auth_done_at is null)
     or (old.storage_done_at is not null and new.storage_done_at is null)
     or (old.completed_at is not null and new.completed_at is distinct from old.completed_at) then
    raise exception 'A finished step of a deletion stays finished';
  end if;
  if new.attempts < old.attempts then
    raise exception 'The number of attempts only goes up';
  end if;
  if old.review_closed_at is not null and new.review_closed_at is distinct from old.review_closed_at then
    raise exception 'A closed review stays closed';
  end if;
  if new.former_display_name is not null
     and new.former_display_name is distinct from old.former_display_name then
    raise exception 'The former name is only ever cleared';
  end if;
  return new;
end;
$$;

create or replace trigger account_erasures_guard
  before update on public.account_erasures
  for each row execute function public.guard_account_erasure();

-- -----------------------------------------------------------------------------
-- 3. Linking the certification register to an account
-- -----------------------------------------------------------------------------
alter table public.certification_trainees
  add column if not exists profile_id uuid references public.profiles (id) on delete set null;

create index if not exists certification_trainees_profile_idx
  on public.certification_trainees (profile_id)
  where profile_id is not null;

-- Only the server sets the link (an administrator, through
-- link_certification_trainee). A coach can edit the register through RLS, so
-- without this a coach could attach a record to somebody's account.
create or replace function public.guard_certification_link()
returns trigger language plpgsql set search_path = public as $$
begin
  if current_user in ('service_role', 'postgres', 'supabase_admin') then
    return new;
  end if;
  if tg_op = 'INSERT' then
    if new.profile_id is not null then
      raise exception 'A register record is linked to an account by an administrator';
    end if;
  elsif new.profile_id is distinct from old.profile_id then
    raise exception 'A register record is linked to an account by an administrator';
  end if;
  return new;
end;
$$;

create or replace trigger certification_trainees_link_guard
  before insert or update on public.certification_trainees
  for each row execute function public.guard_certification_link();

-- -----------------------------------------------------------------------------
-- 4. The review queue for certification records
-- -----------------------------------------------------------------------------
create table if not exists public.erasure_review_items (
  id                       uuid primary key default gen_random_uuid(),
  user_id                  uuid not null references public.account_erasures (user_id) on delete cascade,
  certification_trainee_id uuid references public.certification_trainees (id) on delete cascade,
  certification_entry_id   uuid references public.certification_entries (id) on delete cascade,
  created_at               timestamptz not null default now(),
  decision                 text,
  reason                   text,
  decided_by               uuid references auth.users (id) on delete set null,
  decided_at               timestamptz
);

alter table public.erasure_review_items drop constraint if exists erasure_review_items_one_target;
alter table public.erasure_review_items add constraint erasure_review_items_one_target check (
  num_nonnulls(certification_trainee_id, certification_entry_id) = 1
);
alter table public.erasure_review_items drop constraint if exists erasure_review_items_decision_known;
alter table public.erasure_review_items add constraint erasure_review_items_decision_known check (
  decision is null or decision in ('redact', 'retain')
);
alter table public.erasure_review_items drop constraint if exists erasure_review_items_decided_fully;
alter table public.erasure_review_items add constraint erasure_review_items_decided_fully check (
  (decision is null and decided_at is null and reason is null)
  or (decision is not null and decided_at is not null
      and (decision = 'redact' or length(trim(coalesce(reason, ''))) >= 3))
);

create unique index if not exists erasure_review_items_trainee_once
  on public.erasure_review_items (user_id, certification_trainee_id)
  where certification_trainee_id is not null;
create unique index if not exists erasure_review_items_entry_once
  on public.erasure_review_items (user_id, certification_entry_id)
  where certification_entry_id is not null;

alter table public.erasure_review_items enable row level security;
revoke all on public.erasure_review_items from public, anon, authenticated;
grant select on public.erasure_review_items to service_role;

-- A decision is made once and stays as it was made.
create or replace function public.guard_erasure_review_item()
returns trigger language plpgsql set search_path = public as $$
begin
  if old.decision is not null then
    raise exception 'That review item has already been decided';
  end if;
  if new.user_id is distinct from old.user_id
     or new.certification_trainee_id is distinct from old.certification_trainee_id
     or new.certification_entry_id is distinct from old.certification_entry_id
     or new.created_at is distinct from old.created_at then
    raise exception 'A review item keeps what it is about';
  end if;
  if new.decision is not null then
    new.decided_at := now();
  end if;
  return new;
end;
$$;

create or replace trigger erasure_review_items_guard
  before update on public.erasure_review_items
  for each row execute function public.guard_erasure_review_item();

-- Every register record linked to this person, and every entry under one, that
-- is not already queued. Internal: called by erase_account and
-- link_certification_trainee.
create or replace function public.queue_certification_review(uid uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  added integer := 0;
  n integer;
begin
  insert into public.erasure_review_items (user_id, certification_trainee_id)
  select uid, t.id
    from public.certification_trainees t
   where t.profile_id = uid
     and not exists (
       select 1 from public.erasure_review_items r
        where r.user_id = uid and r.certification_trainee_id = t.id);
  get diagnostics n = row_count;
  added := added + n;

  insert into public.erasure_review_items (user_id, certification_entry_id)
  select uid, e.id
    from public.certification_entries e
    join public.certification_trainees t on t.id = e.trainee_id
   where t.profile_id = uid
     and not exists (
       select 1 from public.erasure_review_items r
        where r.user_id = uid and r.certification_entry_id = e.id);
  get diagnostics n = row_count;
  return added + n;
end;
$$;

revoke all on function public.queue_certification_review(uuid) from public, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 5. Work-board messages and comments: kept for supervision, or removed
-- -----------------------------------------------------------------------------
alter table public.work_messages add column if not exists kept_for_supervision boolean not null default false;
alter table public.work_messages add column if not exists kept_by uuid references auth.users (id) on delete set null;
alter table public.work_messages add column if not exists kept_reason text;
alter table public.work_messages add column if not exists kept_at timestamptz;
alter table public.work_messages add column if not exists redacted_at timestamptz;
alter table public.work_messages add column if not exists redacted_reason text;
alter table public.work_messages add column if not exists redacted_by uuid references auth.users (id) on delete set null;

alter table public.work_comments add column if not exists kept_for_supervision boolean not null default false;
alter table public.work_comments add column if not exists kept_by uuid references auth.users (id) on delete set null;
alter table public.work_comments add column if not exists kept_reason text;
alter table public.work_comments add column if not exists kept_at timestamptz;
alter table public.work_comments add column if not exists redacted_at timestamptz;
alter table public.work_comments add column if not exists redacted_reason text;
alter table public.work_comments add column if not exists redacted_by uuid references auth.users (id) on delete set null;

-- Whether this statement is one of the redaction functions below at work.
-- The same two-part test as erasing() in 0043: a transaction-local setting,
-- and the caller running as the functions' owner, which a client that sets
-- the same value is not.
create or replace function public.redacting()
returns boolean
language sql
stable
set search_path = public
as $$
  select coalesce(current_setting('app.redacting', true), '') = 'on'
    and current_user = (
      select pg_get_userbyid(p.proowner) from pg_proc p
      where p.oid = 'public.erase_account(uuid)'::regprocedure
    );
$$;

-- Replaces the "a record is not changed" trigger 0022 put on work_messages,
-- and gives work_comments the same protection, which until now rested on
-- there being no update policy. Three changes get through:
--   * a column becoming empty because the account it named was removed;
--   * the redaction functions replacing the text with the fixed notice (once,
--     and never a message kept for supervision except on an administrator's
--     review);
--   * a coach or administrator marking it kept for supervision, or no longer
--     kept, with their id and a reason.
create or replace function public.guard_work_board_text()
returns trigger language plpgsql set search_path = public as $$
declare
  was jsonb := to_jsonb(old);
  now_is jsonb := to_jsonb(new);
  k text;
  changed text[] := '{}';
begin
  for k in select jsonb_object_keys(was) loop
    if now_is -> k is distinct from was -> k then
      changed := changed || k;
    end if;
  end loop;
  if cardinality(changed) = 0 then
    return new;
  end if;

  if not exists (select 1 from unnest(changed) c where now_is -> c <> 'null'::jsonb) then
    return new;
  end if;

  if changed <@ array['body', 'redacted_at', 'redacted_reason', 'redacted_by'] then
    if not public.redacting() then
      raise exception '% text is removed only by the redaction functions', tg_table_name;
    end if;
    if old.redacted_at is not null then
      raise exception 'That text has already been removed';
    end if;
    if new.redacted_reason is null
       or public.redacted_text(new.redacted_reason) is null
       or new.body is distinct from public.redacted_text(new.redacted_reason) then
      raise exception 'Removed text is replaced with the fixed notice and nothing else';
    end if;
    if old.kept_for_supervision and new.redacted_reason <> 'review' then
      raise exception 'A message kept for supervision is removed only on an administrator''s review';
    end if;
    new.redacted_at := now();
    return new;
  end if;

  if changed <@ array['kept_for_supervision', 'kept_by', 'kept_reason', 'kept_at'] then
    if old.redacted_at is not null then
      raise exception 'That text has already been removed';
    end if;
    if new.kept_by is null or length(trim(coalesce(new.kept_reason, ''))) < 3 then
      raise exception 'Say who decided and why';
    end if;
    if not exists (
      select 1 from public.profiles p
       where p.id = new.kept_by and (p.is_admin or coalesce(p.is_coach, false)) and p.erased_at is null
    ) then
      raise exception 'Only a coach or administrator decides what is kept for supervision';
    end if;
    new.kept_at := now();
    return new;
  end if;

  raise exception '% is a record: add a correction, do not change what was recorded', tg_table_name;
end;
$$;

drop trigger if exists work_messages_no_update on public.work_messages;
create or replace trigger work_messages_guard_text
  before update on public.work_messages
  for each row execute function public.guard_work_board_text();
create or replace trigger work_comments_guard_text
  before update on public.work_comments
  for each row execute function public.guard_work_board_text();

revoke update, delete, truncate on public.work_messages from anon, authenticated;
revoke update, delete, truncate on public.work_comments from anon, authenticated;

-- When a piece of work closed: the latest of its due date and anything that
-- happened on it (published, a name put on it, a hand-in, a mark, a message,
-- a comment). A piece of work that is still being used is not closed.
create or replace function public.work_post_closed_at(post uuid)
returns timestamptz
language sql
stable
security definer
set search_path = public
as $$
  select greatest(
    p.created_at,
    p.published_at,
    (p.due_on + 1)::timestamptz,
    (select max(c.claimed_at) from public.work_claims c where c.post_id = p.id),
    (select max(s.submitted_at) from public.work_submissions s where s.post_id = p.id),
    (select max(s.marked_at) from public.work_submissions s where s.post_id = p.id),
    (select max(m.sent_at) from public.work_messages m where m.post_id = p.id),
    (select max(c.created_at) from public.work_comments c where c.post_id = p.id)
  )
  from public.work_posts p
  where p.id = post;
$$;

revoke all on function public.work_post_closed_at(uuid) from public, anon, authenticated;
grant execute on function public.work_post_closed_at(uuid) to service_role;

-- The retention period. The period is passed in, so the one number lives in
-- the app (WORK_BOARD_RETENTION_MONTHS) and nowhere here. Returns how many
-- messages and comments were replaced. The daily job runs it.
create or replace function public.redact_expired_work_board(months integer)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  cutoff timestamptz;
  n integer;
  total integer := 0;
begin
  if months is null or months < 1 then
    raise exception 'The retention period is at least one month';
  end if;
  cutoff := now() - make_interval(months => months);

  perform set_config('app.redacting', 'on', true);

  update public.work_messages m
     set body = public.redacted_text('retention'), redacted_at = now(), redacted_reason = 'retention'
   where m.redacted_at is null
     and not m.kept_for_supervision
     and public.work_post_closed_at(m.post_id) < cutoff;
  get diagnostics n = row_count;
  total := total + n;

  update public.work_comments c
     set body = public.redacted_text('retention'), redacted_at = now(), redacted_reason = 'retention'
   where c.redacted_at is null
     and not c.kept_for_supervision
     and public.work_post_closed_at(c.post_id) < cutoff;
  get diagnostics n = row_count;
  total := total + n;

  perform set_config('app.redacting', '', true);
  return total;
end;
$$;

revoke all on function public.redact_expired_work_board(integer) from public, anon, authenticated;
grant execute on function public.redact_expired_work_board(integer) to service_role;

-- An administrator removing one message or comment found in a deletion
-- review. Kind is 'message' or 'comment'. Returns whether anything changed.
create or replace function public.redact_work_board_record(kind text, record uuid, by_whom uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
begin
  if not exists (
    select 1 from public.profiles p where p.id = by_whom and p.is_admin and p.erased_at is null
  ) then
    raise exception 'Only an administrator removes text on review';
  end if;

  perform set_config('app.redacting', 'on', true);
  if kind = 'message' then
    update public.work_messages
       set body = public.redacted_text('review'), redacted_at = now(),
           redacted_reason = 'review', redacted_by = by_whom
     where id = record and redacted_at is null;
  elsif kind = 'comment' then
    update public.work_comments
       set body = public.redacted_text('review'), redacted_at = now(),
           redacted_reason = 'review', redacted_by = by_whom
     where id = record and redacted_at is null;
  else
    raise exception 'Unknown kind of record';
  end if;
  get diagnostics n = row_count;
  perform set_config('app.redacting', '', true);
  return n > 0;
end;
$$;

revoke all on function public.redact_work_board_record(text, uuid, uuid) from public, anon, authenticated;
grant execute on function public.redact_work_board_record(text, uuid, uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 6. Ending every session
-- -----------------------------------------------------------------------------
-- Supabase Auth keeps sessions and refresh tokens in the auth schema. Deleting
-- them means no refresh token can be exchanged for a new access token. Guarded
-- by to_regclass so a plain Postgres without the auth server's tables (the
-- schema-guarantee test bed) still runs. refresh_tokens.user_id is text in
-- Supabase, hence the cast. Only for an account that is already erased.
create or replace function public.revoke_account_sessions(uid uuid)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  n integer;
  total integer := 0;
begin
  if not exists (select 1 from public.profiles where id = uid and erased_at is not null) then
    raise exception 'Sessions are revoked here only for a deleted account';
  end if;
  if to_regclass('auth.refresh_tokens') is not null then
    execute 'delete from auth.refresh_tokens where user_id = $1' using uid::text;
    get diagnostics n = row_count;
    total := total + n;
  end if;
  if to_regclass('auth.sessions') is not null then
    execute 'delete from auth.sessions where user_id = $1' using uid;
    get diagnostics n = row_count;
    total := total + n;
  end if;
  return total;
end;
$$;

revoke all on function public.revoke_account_sessions(uuid) from public, anon, authenticated;
grant execute on function public.revoke_account_sessions(uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 7. The erasure, redefined
-- -----------------------------------------------------------------------------
-- 0043's erasure plus: the job row, the sessions, the person's own work-board
-- text, and the certification review. One transaction, so either all of the
-- database side happens or none of it. by_whom is who asked: the person
-- themselves or an administrator. Returns the recording paths it cleared
-- (also kept on the job as pending_files until the files are gone).
create or replace function public.erase_account(uid uuid, by_whom uuid)
returns text[]
language plpgsql
security definer
set search_path = public
as $$
declare
  who public.profiles%rowtype;
  recordings text[];
  erased_address text := 'erased-' || uid::text || '@invalid.invalid';
begin
  select * into who from public.profiles where id = uid for update;
  if not found then
    raise exception 'There is no such account';
  end if;
  if who.is_admin or who.is_coach or who.is_firm_admin then
    raise exception 'A staff account is not erased this way: take the staff role off first';
  end if;

  perform set_config('app.erasing', uid::text, true);

  select coalesce(array_agg(recording_path order by id), '{}') into recordings
    from public.matter_attempts
   where user_id = uid and recording_path is not null;
  update public.matter_attempts set recording_path = null
   where user_id = uid and recording_path is not null;

  -- Messages go with their conversation, by cascade.
  delete from public.tutor_conversations where user_id = uid;
  delete from public.code_attempts where user_id = uid;
  delete from public.access_grants where user_id = uid and decision is null;

  -- The invitation stays, so the firm still supervises the record (and
  -- counts its months); who it was addressed to does not.
  update public.joiner_invitations
     set email = erased_address, display_name = ''
   where accepted_by = uid;

  update public.profiles set
    display_name = 'Deleted account',
    email = erased_address,
    avatar_url = null,
    avatar_style = null,
    career_stage = null,
    improvement_goals = '{}',
    daily_goal_minutes = 10,
    timezone = case when country = 'MY' then 'Asia/Kuala_Lumpur' else 'Australia/Melbourne' end,
    leaderboard_opt_out = true,
    must_change_password = false,
    erased_at = coalesce(erased_at, now())
  where id = uid;

  perform set_config('app.erasing', '', true);

  -- The job. The former name is kept only on the first erasure (afterwards
  -- the profile already says "Deleted account") and only while the review is
  -- open.
  insert into public.account_erasures as j
    (user_id, requested_by, former_display_name, pending_files, database_done_at, sessions_done_at)
  values (
    uid,
    by_whom,
    case when who.erased_at is null then nullif(trim(who.display_name), '') end,
    recordings,
    now(),
    now()
  )
  on conflict (user_id) do update set
    pending_files = array(
      select distinct f from unnest(j.pending_files || excluded.pending_files) f order by f
    ),
    database_done_at = coalesce(j.database_done_at, excluded.database_done_at),
    sessions_done_at = excluded.sessions_done_at;

  -- Every session and refresh token, in this transaction.
  perform public.revoke_account_sessions(uid);

  -- Their own words on the work board, unless kept for supervision.
  perform set_config('app.redacting', 'on', true);
  update public.work_messages
     set body = public.redacted_text('erasure'), redacted_at = now(), redacted_reason = 'erasure'
   where sender_id = uid and redacted_at is null and not kept_for_supervision;
  update public.work_comments
     set body = public.redacted_text('erasure'), redacted_at = now(), redacted_reason = 'erasure'
   where author_id = uid and redacted_at is null and not kept_for_supervision;
  perform set_config('app.redacting', '', true);

  -- The certification register, for an administrator to decide.
  perform public.queue_certification_review(uid);

  return recordings;
end;
$$;

revoke all on function public.erase_account(uuid, uuid) from public, anon, authenticated;
grant execute on function public.erase_account(uuid, uuid) to service_role;

-- The one-argument form stays (erasing() and redacting() name it), and does
-- the same with nobody recorded as asking.
create or replace function public.erase_account(uid uuid)
returns text[]
language sql
security definer
set search_path = public
as $$
  select public.erase_account(uid, null::uuid);
$$;

revoke all on function public.erase_account(uuid) from public, anon, authenticated;
grant execute on function public.erase_account(uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 8. The review: linking, deciding, finding, closing
-- -----------------------------------------------------------------------------
-- An administrator links a register record to an account, or unlinks it
-- (account null). Linking a deleted account whose review is still open queues
-- the record for a decision straight away.
create or replace function public.link_certification_trainee(trainee uuid, account uuid, by_whom uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target public.profiles%rowtype;
  job public.account_erasures%rowtype;
begin
  if not exists (
    select 1 from public.profiles p where p.id = by_whom and p.is_admin and p.erased_at is null
  ) then
    raise exception 'Only an administrator links a register record to an account';
  end if;
  if not exists (select 1 from public.certification_trainees where id = trainee) then
    raise exception 'There is no such register record';
  end if;

  if account is null then
    update public.certification_trainees set profile_id = null where id = trainee;
    return;
  end if;

  select * into target from public.profiles where id = account;
  if not found then
    raise exception 'There is no such account';
  end if;
  if target.is_admin or coalesce(target.is_coach, false) or target.is_firm_admin then
    raise exception 'A register record is for a trainee, not a member of staff';
  end if;
  if target.erased_at is not null then
    select * into job from public.account_erasures where user_id = account;
    if not found or job.review_closed_at is not null then
      raise exception 'That account was deleted and its review is closed';
    end if;
  end if;

  update public.certification_trainees set profile_id = account where id = trainee;
  if target.erased_at is not null then
    perform public.queue_certification_review(account);
  end if;
end;
$$;

revoke all on function public.link_certification_trainee(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.link_certification_trainee(uuid, uuid, uuid) to service_role;

-- Deciding one review item. Redacting clears what may identify the person:
-- on the trainee record the name becomes "Deleted account" and the notes
-- empty; on an entry the matter reference becomes "Removed" and the court
-- reference, case type and note empty. Grades, dates, box numbers, the firm
-- and the screening tick stay. Retaining needs a reason.
create or replace function public.decide_erasure_review_item(item uuid, decision text, reason text, by_whom uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  target_item public.erasure_review_items%rowtype;
begin
  if not exists (
    select 1 from public.profiles p where p.id = by_whom and p.is_admin and p.erased_at is null
  ) then
    raise exception 'Only an administrator decides a review item';
  end if;
  select * into target_item from public.erasure_review_items where id = item for update;
  if not found then
    raise exception 'There is no such review item';
  end if;
  if target_item.decision is not null then
    raise exception 'That review item has already been decided';
  end if;
  if decision not in ('redact', 'retain') then
    raise exception 'Redact or retain';
  end if;
  if decision = 'retain' and length(trim(coalesce(reason, ''))) < 3 then
    raise exception 'Say why it is retained';
  end if;

  if decision = 'redact' then
    if target_item.certification_trainee_id is not null then
      update public.certification_trainees
         set full_name = 'Deleted account', notes = ''
       where id = target_item.certification_trainee_id;
    else
      update public.certification_entries
         set case_no = 'Removed', court_file_ref = '', case_type_stage = '', note = ''
       where id = target_item.certification_entry_id;
    end if;
  end if;

  update public.erasure_review_items
     set decision = decide_erasure_review_item.decision,
         reason = nullif(trim(coalesce(decide_erasure_review_item.reason, '')), ''),
         decided_by = by_whom
   where id = item;
end;
$$;

revoke all on function public.decide_erasure_review_item(uuid, text, text, uuid) from public, anon, authenticated;
grant execute on function public.decide_erasure_review_item(uuid, text, text, uuid) to service_role;

-- What may still identify a deleted person, for the review. Their own written
-- work stays as the firm's record and is listed so somebody looks at it; the
-- searches for their former name run only while the review is open, because
-- the name is cleared when it closes. can_redact says whether the page offers
-- "Redact" (work-board text only: everything else is a frozen record or is
-- decided in the certification queue).
create or replace function public.erasure_identifying_records(uid uuid)
returns table (kind text, record_id uuid, post_id uuid, excerpt text, happened_at timestamptz, can_redact boolean)
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  full_name text;
  first_name text;
  pattern_full text;
  pattern_first text;
begin
  select nullif(trim(j.former_display_name), '') into full_name
    from public.account_erasures j where j.user_id = uid and j.review_closed_at is null;
  if full_name is not null then
    pattern_full := '%' || replace(replace(replace(full_name, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    first_name := split_part(full_name, ' ', 1);
    if length(first_name) >= 3 and first_name <> full_name then
      pattern_first := '%' || replace(replace(replace(first_name, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    end if;
  end if;

  return query
  -- Their own messages and comments still showing: kept for supervision, or
  -- from a deletion before this migration.
  select 'own_message'::text, m.id, m.post_id, left(m.body, 200),
         m.sent_at, true
    from public.work_messages m
   where m.sender_id = uid and m.redacted_at is null
  union all
  select 'own_comment', c.id, c.post_id, left(c.body, 200), c.created_at, true
    from public.work_comments c
   where c.author_id = uid and c.redacted_at is null
  union all
  -- Somebody else's words that name them.
  select 'mention_message', m.id, m.post_id, left(m.body, 200), m.sent_at, true
    from public.work_messages m
   where full_name is not null
     and m.sender_id is distinct from uid and m.redacted_at is null
     and (m.body ilike pattern_full or (pattern_first is not null and m.body ilike pattern_first))
  union all
  select 'mention_comment', c.id, c.post_id, left(c.body, 200), c.created_at, true
    from public.work_comments c
   where full_name is not null
     and c.author_id is distinct from uid and c.redacted_at is null
     and (c.body ilike pattern_full or (pattern_first is not null and c.body ilike pattern_first))
  union all
  -- What they handed in on the work board: the file, its name and their note.
  select 'submission', s.id, s.post_id,
         left(trim(s.file_name || ' ' || coalesce(s.note, '')), 200), s.submitted_at, false
    from public.work_submissions s
   where s.user_id = uid
  union all
  -- A coach's feedback on anybody's hand-in that names them.
  select 'feedback_mention', s.id, s.post_id, left(s.feedback, 200), s.marked_at, false
    from public.work_submissions s
   where full_name is not null and s.feedback is not null
     and (s.feedback ilike pattern_full or (pattern_first is not null and s.feedback ilike pattern_first))
  union all
  -- Their written answers on matters, and the mark.
  select 'matter_answer', a.id, null::uuid,
         left(trim(coalesce(a.draft_answer, '') || ' ' || coalesce(a.procedure_answer, '')), 200),
         coalesce(a.submitted_at, a.started_at), false
    from public.matter_attempts a
   where a.user_id = uid
     and (coalesce(a.draft_answer, '') ~ '\S' or coalesce(a.procedure_answer, '') ~ '\S'
          or coalesce(a.feedback, '') ~ '\S')
  union all
  -- A supervisor's note on their joining decision.
  select 'onboarding_note', d.id, null::uuid, left(d.note, 200), d.decided_at, false
    from public.onboarding_decisions d
   where d.user_id = uid and coalesce(d.note, '') ~ '\S'
  union all
  -- The academy's certificate of completion.
  select 'certificate', c.id, null::uuid, 'Certificate of completion'::text, c.issued_at, false
    from public.certificates c
   where c.user_id = uid
  union all
  -- The certification register: decided in the review queue.
  select 'certification_trainee', t.id, null::uuid, left(t.full_name || ', ' || t.firm_name, 200),
         t.created_at, false
    from public.certification_trainees t
   where t.profile_id = uid
  union all
  select 'certification_entry', e.id, null::uuid,
         left('Box ' || e.box_number || ': ' || e.case_no, 200), e.created_at, false
    from public.certification_entries e
    join public.certification_trainees t on t.id = e.trainee_id
   where t.profile_id = uid;
end;
$$;

revoke all on function public.erasure_identifying_records(uuid) from public, anon, authenticated;
grant execute on function public.erasure_identifying_records(uuid) to service_role;

-- Closing the review: only once every certification item is decided. The
-- former name goes with it.
create or replace function public.close_erasure_review(uid uuid, by_whom uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1 from public.profiles p where p.id = by_whom and p.is_admin and p.erased_at is null
  ) then
    raise exception 'Only an administrator closes a review';
  end if;
  if not exists (select 1 from public.account_erasures where user_id = uid and database_done_at is not null) then
    raise exception 'There is no deletion to review';
  end if;
  if exists (select 1 from public.erasure_review_items where user_id = uid and decision is null) then
    raise exception 'Every certification record has to be decided before the review closes';
  end if;
  update public.account_erasures
     set review_closed_at = now(), review_closed_by = by_whom, former_display_name = null
   where user_id = uid and review_closed_at is null;
end;
$$;

revoke all on function public.close_erasure_review(uuid, uuid) from public, anon, authenticated;
grant execute on function public.close_erasure_review(uuid, uuid) to service_role;

-- -----------------------------------------------------------------------------
-- 9. Refusing a deleted account at the door
-- -----------------------------------------------------------------------------
-- Whether whoever is asking has a deleted account. A primary key lookup.
-- Security definer so it can read the profile past its own policies (and so a
-- policy on profiles can call it without going round in a circle). Nobody
-- signed in, or no profile, is not deleted.
create or replace function public.caller_erased()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select coalesce(
    (select p.erased_at is not null from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

revoke all on function public.caller_erased() from public;
grant execute on function public.caller_erased() to anon, authenticated, service_role;

-- Run by PostgREST before every request. It must never fail for any reason
-- other than a deleted account, or it would take the whole site down: a
-- missing profile, nobody signed in or anything unexpected lets the request
-- through, and the policies and the app's own checks still apply.
create or replace function public.check_request()
returns void
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  erased boolean := false;
begin
  begin
    erased := public.caller_erased();
  exception when others then
    erased := false;
  end;
  if erased then
    raise exception using
      errcode = '42501',
      message = 'This account has been deleted and can no longer be used.',
      hint = 'Sign out. A deleted account cannot be signed in to again.';
  end if;
end;
$$;

revoke all on function public.check_request() from public;
grant execute on function public.check_request() to anon, authenticated, service_role;

-- Tells PostgREST to run check_request before every request. Only where the
-- authenticator role exists (a Supabase project); a plain Postgres has none.
-- Kept as a function so the schema guarantees can prove it registers.
create or replace function public.register_request_check()
returns boolean
language plpgsql
set search_path = public
as $$
begin
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then
    return false;
  end if;
  execute 'alter role authenticator set pgrst.db_pre_request = ''public.check_request''';
  notify pgrst, 'reload config';
  return true;
end;
$$;

revoke all on function public.register_request_check() from public, anon, authenticated, service_role;

select public.register_request_check();

-- A restrictive policy on every table with Row Level Security, and on
-- storage.objects, refusing a deleted account whatever the other policies
-- allow. A function, so the end of SETUP.sql and UPDATE.sql can run it again
-- after every later migration and a table added after this one is covered
-- too. Returns how many tables it covered.
--
-- The check is a plain call, not wrapped in "(select ...)". Wrapped, it is a
-- subquery, and Postgres refuses ("infinite recursion detected in policy")
-- any table whose policies are reached from another table's policy, such as
-- work_claims from work_posts. Unwrapped, it runs once per row, which is a
-- primary key lookup on profiles each time.
create or replace function public.refuse_erased_callers()
returns integer
language plpgsql
set search_path = public
as $$
declare
  t record;
  covered integer := 0;
begin
  for t in
    select n.nspname as schema_name, c.relname as table_name
      from pg_class c
      join pg_namespace n on n.oid = c.relnamespace
     where c.relkind in ('r', 'p')
       and c.relrowsecurity
       and (n.nspname = 'public' or (n.nspname = 'storage' and c.relname = 'objects'))
  loop
    execute format('drop policy if exists erased_account_refused on %I.%I', t.schema_name, t.table_name);
    execute format(
      'create policy erased_account_refused on %I.%I as restrictive for all to authenticated using (not public.caller_erased()) with check (not public.caller_erased())',
      t.schema_name, t.table_name
    );
    covered := covered + 1;
  end loop;
  return covered;
end;
$$;

revoke all on function public.refuse_erased_callers() from public, anon, authenticated, service_role;

select public.refuse_erased_callers();

-- -----------------------------------------------------------------------------
-- 10. Deletions made before this migration
-- -----------------------------------------------------------------------------
-- An account deleted under 0043 has no job. It gets one, with the database
-- step dated when it happened and its sessions revoked now, so the daily job
-- makes sure sign-in is closed and the files are gone. Its former name was
-- never kept, so its review finds only what is linked to the account.
insert into public.account_erasures (user_id, requested_at, database_done_at)
select p.id, p.erased_at, p.erased_at
  from public.profiles p
 where p.erased_at is not null
   and not exists (select 1 from public.account_erasures j where j.user_id = p.id);

do $$
declare
  j record;
begin
  for j in select user_id from public.account_erasures where sessions_done_at is null loop
    perform public.revoke_account_sessions(j.user_id);
    update public.account_erasures set sessions_done_at = now() where user_id = j.user_id;
  end loop;
end
$$;


-- >>> 0046_content_gate.sql ---------------------------------------

-- =============================================================================
-- Lessons, court maps and other legal content reach learners only once signed
-- =============================================================================
-- The owner's decision: hide unverified lessons and legal court content until
-- a qualified lawyer approves them, in Australia and Malaysia alike. 0044 did
-- this for questions and daily facts. This does it for the rest.
--
-- Lessons, each country's court map and the comparison essay topics live in
-- the code, not the database, so the app decides what a learner is sent
-- (src/lib/content/gate.ts and service.ts). A sign-off is recorded here, and
-- it is pinned to a fingerprint (SHA-256) of every word a learner would see,
-- worked out from the code each time. Changing a word in the code changes
-- the fingerprint, so the old sign-off stops covering it: the change itself
-- withdraws it, and nobody has to remember to.
--
-- What this file does in the database:
--
-- 1. content_signoffs records sign-offs of court maps and essay topics, the
--    same way lesson_signoffs (0032) records lessons: written by the server
--    after it has checked who is asking, only for a coach or administrator,
--    stamped with the database's time, never changed or deleted.
-- 2. The lawyer's approach to a matter (matter_model_answer) is given to a
--    learner only while the matter's current wording is signed off. Editing
--    a matter clears its sign-off (0027), so a learner who handed in before a
--    rewrite does not receive the new, unchecked words.
-- 3. A learner reads a matter only when it is published, signed off and not
--    flagged. Published already implied signed (0027); this says it in the
--    read rule too, the way 0044 did for questions and facts.
-- 4. The legal sources table, which nobody has signed and no learner page
--    uses, is readable by staff only.
--
-- Staff (an administrator, a coach, a firm administrator) still read
-- everything, so they can review it; the app labels what is not yet checked.
-- Re-runnable: everything is guarded or replaced.
-- =============================================================================

-- 1. Sign-offs of court maps and essay topics ----------------------------------

create table if not exists public.content_signoffs (
  id           uuid primary key default gen_random_uuid(),
  content_key  text not null,
  content_hash text not null,
  signed_by    uuid not null references auth.users (id) on delete restrict,
  signed_at    timestamptz not null default now()
);

alter table public.content_signoffs drop constraint if exists content_signoffs_key_shape;
alter table public.content_signoffs
  add constraint content_signoffs_key_shape check (content_key ~ '^[a-z0-9-]{3,80}$');
alter table public.content_signoffs drop constraint if exists content_signoffs_hash_shape;
alter table public.content_signoffs
  add constraint content_signoffs_hash_shape check (content_hash ~ '^[0-9a-f]{64}$');

-- One sign-off per wording. Signing the same words twice adds nothing.
create unique index if not exists content_signoffs_one_per_wording
  on public.content_signoffs (content_key, content_hash);

-- Only a lawyer on the staff signs off: a coach or an administrator, never a
-- firm administrator on that flag alone (0037). Nobody signs in somebody
-- else's name. The time is the database's, and a sign-off, once given,
-- stays as it was.
create or replace function public.guard_content_signoff()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if not exists (
      select 1 from public.profiles p
      where p.id = new.signed_by and (p.is_coach or p.is_admin)
    ) then
      raise exception 'Court maps and essay topics are signed off by a coach or an administrator';
    end if;
    if auth.uid() is not null and new.signed_by is distinct from auth.uid() then
      raise exception 'Nobody signs off in somebody else''s name';
    end if;
    new.signed_at := now();
    return new;
  end if;
  raise exception 'A sign-off is kept as it was given';
end;
$$;

revoke all on function public.guard_content_signoff() from public;

create or replace trigger content_signoffs_guard
  before insert or update or delete on public.content_signoffs
  for each row execute function public.guard_content_signoff();

-- Read and written by the server only: no policy lets anybody at it through
-- the database directly, so a browser can neither add a sign-off nor learn
-- from one which content exists.
alter table public.content_signoffs enable row level security;
revoke all on public.content_signoffs from anon, authenticated;

-- 2. The lawyer's approach, only while it is signed off ------------------------
-- Redefined whole from its 0027 body. Staff read it as before.

create or replace function public.matter_model_answer(attempt uuid)
returns table (model_answer text, sources text)
language sql
stable
security definer
set search_path = public
as $$
  select m.model_answer, m.sources
  from public.matter_attempts a
  join public.matters m on m.id = a.matter_id
  where a.id = attempt
    and auth.uid() is not null
    and (
      public.is_coach()
      or (
        a.user_id = auth.uid()
        and a.submitted_at is not null
        and m.verified_by is not null
        and not m.review_flagged
      )
    );
$$;

revoke all on function public.matter_model_answer(uuid) from public;
revoke all on function public.matter_model_answer(uuid) from anon;
grant execute on function public.matter_model_answer(uuid) to authenticated;

-- 3. A learner reads a matter only when it is published and signed off --------
-- Redefined whole from its 0027 body, with the sign-off added.

drop policy if exists matters_read on public.matters;
create policy matters_read on public.matters
  for select to authenticated using (
    public.is_coach()
    or (
      published
      and verified_by is not null
      and not review_flagged
      and country = (select p.country from public.profiles p where p.id = auth.uid())
    )
  );

-- 4. Legal sources: staff only -------------------------------------------------
-- Nothing in this table has a sign-off, and no learner page reads it.

drop policy if exists legal_sources_read on public.legal_sources;
create policy legal_sources_read on public.legal_sources
  for select to authenticated using (public.is_coach());


-- >>> 0047_staff_two_step_in_database.sql -------------------------

-- =============================================================================
-- A staff role counts in the database only once the code has been typed
-- =============================================================================
-- The website asks staff for the six-digit code from their authenticator app
-- before any staff page opens. But the browser holds the public key and the
-- person's own sign-in token, so somebody with a staff member's password
-- alone could sign in through Supabase's own API and read the database
-- directly, never touching the website. The integration tests showed a coach
-- signed in with a password alone reading the certification register that
-- way.
--
-- Supabase writes how somebody signed in into every token it issues: `aal1`
-- for a password alone, `aal2` once the code has been typed. The three
-- functions every staff rule goes through (is_admin, is_coach,
-- is_firm_admin) now count the role only on an `aal2` token. On an `aal1`
-- token a member of staff is, to the database, a learner, which is also what
-- they are to the website until they type the code.
--
-- A token Supabase issued always carries the claim. When there is no claim
-- at all, nobody signed in through Supabase Auth (the SQL editor, the
-- service role, the schema tests), and nothing changes for them.
--
-- STAFF_TWO_STEP=off (local work only) does not reach the database: on a real
-- Supabase project a member of staff without the code reads only what a
-- learner reads, whatever the website is set to.
-- =============================================================================

create or replace function public.staff_session_checked()
returns boolean
language sql
stable
set search_path = public
as $$
  select coalesce(auth.jwt() ->> 'aal', 'aal2') = 'aal2';
$$;

revoke all on function public.staff_session_checked() from public;
grant execute on function public.staff_session_checked() to anon, authenticated, service_role;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.staff_session_checked() and coalesce(
    (select p.is_admin from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

create or replace function public.is_coach()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.staff_session_checked() and coalesce(
    (select p.is_coach or p.is_admin or p.is_firm_admin
       from public.profiles p where p.id = auth.uid()),
    false
  );
$$;

create or replace function public.is_firm_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.staff_session_checked() and coalesce(
    (select p.is_firm_admin or p.is_admin from public.profiles p where p.id = auth.uid()),
    false
  );
$$;


-- >>> 0048_signoff_guard_account_lookup.sql -----------------------

-- =============================================================================
-- The sign-off guard no longer reads the sign-in accounts table itself
-- =============================================================================
-- guard_signoff (0040) checks, when "who wrote this" is being emptied, whether
-- the writer's account still exists, by reading auth.users. The server's role
-- (service_role) may not read auth.users on Supabase. Postgres checks table
-- permissions for the whole statement when it plans it, whether or not that
-- part would run, and after a connection has run the guard about five times
-- it switches to a plan that keeps the lookup. From then on every update the
-- server makes to a daily fact, a question version or a matter on that
-- connection failed with "permission denied for table users": signing off,
-- and loading the content again. The integration tests against real
-- Supabase found it; the plain-Postgres tests could not, because there the
-- role may read the table.
--
-- The lookup now goes through a function that runs as its owner and says
-- only whether an account exists. guard_signoff is redefined whole from its
-- 0040 body with that one expression changed.
-- =============================================================================

create or replace function public.account_exists(uid uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (select 1 from auth.users u where u.id = uid);
$$;

-- Postgres checks the right to call a function when it prepares the
-- statement, not when the call is reached, so everybody who may update these
-- tables needs it, signed-in staff included. It says only whether an account
-- with a given id (a random 128-bit number) exists.
revoke all on function public.account_exists(uuid) from public, anon;
grant execute on function public.account_exists(uuid) to authenticated, service_role;

create or replace function public.guard_signoff()
returns trigger language plpgsql set search_path = public as $$
declare
  server boolean := current_user in ('service_role', 'postgres', 'supabase_admin');
  was jsonb;
  now_is jsonb;
  col text;
  reworded boolean := false;
  signing boolean;
begin
  if tg_op = 'UPDATE' then
    -- Who wrote it is what stops them signing it off. It empties only when
    -- the account itself is removed, which is the foreign key doing it.
    if old.created_by is not null and new.created_by is null
       and (not server or public.account_exists(old.created_by)) then
      raise exception 'Who wrote this is part of the record and cannot be cleared';
    end if;

    was := to_jsonb(old);
    now_is := to_jsonb(new);
    foreach col in array tg_argv loop
      if now_is -> col is distinct from was -> col then
        reworded := true;
      end if;
    end loop;

    -- A sign-off was a statement about the words that were there. New words
    -- have not been signed off by anybody, whatever the request said.
    if reworded then
      if new.verification_status = 'human_verified' then
        new.verification_status := 'requires_review';
      end if;
      new.verified_by := null;
      new.verified_at := null;
      new.review_due_on := null;
      if old.verification_status = 'human_verified' then
        if tg_table_name = 'daily_facts' then
          if new.status = 'verified' then
            new.status := 'requires_review';
          end if;
        elsif new.is_current then
          update public.questions set status = 'requires_review'
          where id = new.question_id and status = 'verified';
        end if;
      end if;
      return new;
    end if;
  end if;

  -- Giving a sign-off: a new name, or the status coming back to verified.
  signing := new.verified_by is not null and (
    tg_op = 'INSERT'
    or new.verified_by is distinct from old.verified_by
    or (new.verification_status = 'human_verified'
        and old.verification_status is distinct from 'human_verified')
  );

  if signing then
    -- Through the API the name on a sign-off is the person signed in. The
    -- server signs for the coach whose session it checked, and names them.
    if not server and new.verified_by is distinct from auth.uid() then
      raise exception 'A sign-off is in the name of the person giving it';
    end if;
    new.verified_at := now();
  elsif not server and new.verification_status = 'human_verified'
        and (tg_op = 'INSERT' or old.verification_status is distinct from 'human_verified') then
    raise exception 'A sign-off is in the name of the person giving it';
  elsif tg_op = 'UPDATE' then
    -- No new sign-off, so its date stays as it was, or goes with the name.
    new.verified_at := case when new.verified_by is null then null else old.verified_at end;
  elsif new.verified_by is null then
    new.verified_at := null;
  end if;
  return new;
end;
$$;


-- >>> 0049_erasure_monitoring.sql ---------------------------------

-- =============================================================================
-- A record of every nightly run, so an unfinished deletion cannot go unseen
-- =============================================================================
-- The owner's finding: "The nightly erasure endpoint can return HTTP 200
-- while deletion jobs remain incomplete." The route now reads back what is
-- still unfinished after it retries, answers 200 only when nothing is, and
-- keeps a row here for every run: when it ran, its level (ok, warning or
-- escalate), how many deletions were unfinished, tried, finished, still
-- failing, not attempted (the batch limit or the deadline stopped it) and
-- failing repeatedly, how long the oldest has waited, and whether the alert
-- went out. Admin, Deletions shows the last few, and every admin page warns
-- an administrator when the job has not run for thirty-six hours.
--
-- Counts, ages and levels only: nothing in a row names anybody, so no row
-- needs erasing when an account is deleted.
--
-- The server's alone: no table right and no policy for anybody signed in or
-- signed out. The service role may read and add rows; a row is never
-- changed or removed, by anybody (the trigger refuses it even for the
-- table's owner), because "the check ran and found this" is only worth
-- something if it cannot be rewritten afterwards. Re-runnable.
-- =============================================================================

create table if not exists public.operational_runs (
  id                       uuid primary key default gen_random_uuid(),
  job                      text not null,
  started_at               timestamptz not null,
  finished_at              timestamptz not null default now(),
  status                   text not null,
  outstanding              integer,
  tried                    integer,
  completed                integer,
  still_failing            integer,
  not_attempted            integer,
  repeatedly_failing       integer,
  oldest_outstanding_hours integer,
  alert_sent               boolean not null default false,
  alert_error              text
);

alter table public.operational_runs drop constraint if exists operational_runs_job_name;
alter table public.operational_runs add constraint operational_runs_job_name check (
  job ~ '^[a-z0-9][a-z0-9-]{0,62}$'
);
alter table public.operational_runs drop constraint if exists operational_runs_status;
alter table public.operational_runs add constraint operational_runs_status check (
  status in ('ok', 'warning', 'escalate')
);
alter table public.operational_runs drop constraint if exists operational_runs_counts;
alter table public.operational_runs add constraint operational_runs_counts check (
  coalesce(outstanding, 0) >= 0 and coalesce(tried, 0) >= 0 and coalesce(completed, 0) >= 0
  and coalesce(still_failing, 0) >= 0 and coalesce(not_attempted, 0) >= 0
  and coalesce(repeatedly_failing, 0) >= 0 and coalesce(oldest_outstanding_hours, 0) >= 0
  and coalesce(completed, 0) <= coalesce(tried, 0)
);
-- "ok" means nothing was left unfinished, and is recorded only when that was read.
alter table public.operational_runs drop constraint if exists operational_runs_ok_means_none_left;
alter table public.operational_runs add constraint operational_runs_ok_means_none_left check (
  status <> 'ok' or coalesce(outstanding = 0, false)
);
alter table public.operational_runs drop constraint if exists operational_runs_finished_after_start;
alter table public.operational_runs add constraint operational_runs_finished_after_start check (
  finished_at >= started_at
);
alter table public.operational_runs drop constraint if exists operational_runs_error_length;
alter table public.operational_runs add constraint operational_runs_error_length check (
  alert_error is null or length(alert_error) <= 500
);

create index if not exists operational_runs_job_started_idx
  on public.operational_runs (job, started_at desc);

alter table public.operational_runs enable row level security;
-- No policy for anybody: the server reads and writes it with the service role.
revoke all on public.operational_runs from public, anon, authenticated, service_role;
grant select, insert on public.operational_runs to service_role;

-- Kept as it was written. Update, delete and truncate are refused for
-- everybody, the table's owner included.
create or replace function public.guard_operational_run()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'A record of a nightly run is kept as it was written';
end;
$$;

revoke all on function public.guard_operational_run() from public, anon, authenticated, service_role;

create or replace trigger operational_runs_guard
  before update or delete on public.operational_runs
  for each row execute function public.guard_operational_run();

create or replace trigger operational_runs_no_truncate
  before truncate on public.operational_runs
  for each statement execute function public.guard_operational_run();

-- The restrictive policy refusing a deleted account (0045) on this table too.
-- SETUP.sql and UPDATE.sql run this again at the very end anyway.
do $$
begin
  if to_regprocedure('public.refuse_erased_callers()') is not null then
    perform public.refuse_erased_callers();
  end if;
end
$$;


-- >>> 0050_morning_notes.sql --------------------------------------

-- =============================================================================
-- Morning notes: a few lines from the coach at the top of Today
-- =============================================================================
-- The owner, October 2026: "make it more like a coach, and this is the
-- homework." The academy reads as homework a lawyer set, so the first thing on
-- Today is that lawyer, in their own words: what to do this morning and what
-- they will look at. A coach writes it at Admin, Morning notes, for one date,
-- for everyone or only for confirmed trainees, in one country or both.
--
-- It sits beside sessions (0012) and work posts (0019), for the same reason
-- and on the same terms. It is the coach's own teaching under their own name:
-- no version chain, no answer key, no sign-off, never the review queue, never
-- the training engine. It is not legal content we stand behind; it is a
-- supervisor speaking to the people they supervise, and it says whose words
-- they are.
--
-- Three rules, held here and not only in the form:
--
--   * A NOTE IS ALWAYS IN ITS AUTHOR'S NAME. Whoever is signed in writes as
--     themselves, and nobody moves a note to somebody else afterwards. Words
--     put in front of juniors under a lawyer's name have to be that lawyer's.
--
--   * ONLY ITS AUTHOR CORRECTS IT. A coach fixes their own typo the way they
--     fix a session; another coach writes their own note instead of editing a
--     colleague's words under the colleague's name.
--
--   * NOTHING IS DELETED. There is no delete policy for anybody. Somebody read
--     it and acted on it; "my coach told me to do the chronology first" has to
--     stay true afterwards. A coach who regrets one writes another.
-- =============================================================================

create table if not exists public.morning_notes (
  id            uuid primary key default gen_random_uuid(),
  body          text not null,
  -- The morning it is for, in the coach's own calendar. Today shows the
  -- latest note for the learner's date.
  for_date      date not null,
  -- Null means both countries: how to run a morning is rarely one country's.
  country       country,
  trainees_only boolean not null default false,
  -- The profile, so pages can show the name with the words.
  author_id     uuid not null default auth.uid() references public.profiles (id),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  constraint morning_notes_body_length check (char_length(btrim(body)) between 1 and 700)
);

create index if not exists morning_notes_for_date_idx
  on public.morning_notes (for_date desc, created_at desc);

-- The author is the caller, and stays who it was. The service role (the
-- server) has no auth.uid(), and names the coach it checked itself.
create or replace function public.guard_morning_note()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null and new.author_id is distinct from auth.uid() then
      raise exception 'A note is written in your own name.' using errcode = '42501';
    end if;
    new.created_at := now();
  else
    if new.author_id is distinct from old.author_id then
      raise exception 'A note stays in the name of whoever wrote it.' using errcode = '42501';
    end if;
    if auth.uid() is not null and old.author_id is distinct from auth.uid() then
      raise exception 'Only the coach who wrote a note may change it.' using errcode = '42501';
    end if;
    new.created_at := old.created_at;
  end if;
  new.updated_at := now();
  return new;
end;
$$;

create or replace trigger morning_notes_guard
  before insert or update on public.morning_notes
  for each row execute function public.guard_morning_note();

alter table public.morning_notes enable row level security;

-- A learner reads the notes meant for them: their country or both, and a
-- trainee-only note only once a coach has confirmed them (0023). Staff read
-- everything. The app reads through the server and applies the same rule.
drop policy if exists morning_notes_read on public.morning_notes;
create policy morning_notes_read on public.morning_notes
  for select to authenticated using (
    public.is_coach()
    or (
      (country is null or country = public.caller_country())
      and (not trainees_only or public.is_confirmed_trainee())
    )
  );

drop policy if exists morning_notes_insert on public.morning_notes;
create policy morning_notes_insert on public.morning_notes
  for insert to authenticated with check (public.is_coach());

drop policy if exists morning_notes_update on public.morning_notes;
create policy morning_notes_update on public.morning_notes
  for update to authenticated using (public.is_coach()) with check (public.is_coach());

-- No delete policy, for anybody, and the server cannot delete one either:
-- the service role passes RLS, so the refusal is a trigger. See the note at
-- the top.
create or replace function public.refuse_morning_note_delete()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'A morning note is never deleted. Write another one instead.' using errcode = '42501';
end;
$$;

create or replace trigger morning_notes_no_delete
  before delete on public.morning_notes
  for each row execute function public.refuse_morning_note_delete();

-- Emptying the table skips row triggers, so it is refused on its own, as
-- operational_runs does (0049). Found by the independent review.
create or replace trigger morning_notes_no_truncate
  before truncate on public.morning_notes
  for each statement execute function public.refuse_morning_note_delete();


-- >>> 0051_lapsed_signoffs_and_truncate.sql -----------------------

-- =============================================================================
-- A lapsed sign-off stops content; the server cannot empty or delete records
-- =============================================================================
-- Two findings of the independent review of October 2026.
--
-- 1. A SIGN-OFF THAT HAS RUN OUT IS NOT A SIGN-OFF. Since 0010 every
--    verification carries the date it runs out on (`review_due_on`, chosen by
--    the reviewer), and the tutor has always treated an item past that date as
--    no longer checked. Daily training and the daily brief did not: the
--    delivery view and the facts read policy asked for `human_verified` and
--    never for the date, and nothing moves a lapsed item back to the queue. So
--    a question a lawyer checked for six months kept being given out, with its
--    explanation, in month seven. The view and the policy now ask for the date
--    as the tutor does (none set, or still in the future), and the app asks
--    again before it shows an explanation for a version given out earlier.
--
-- 2. EMPTYING A TABLE IS REFUSED TO EVERY ROLE THE APP USES. Supabase grants
--    anon, authenticated and service_role every right on a new table,
--    TRUNCATE included, and TRUNCATE ignores Row Level Security and row
--    triggers. Neither the website nor the API can send one (PostgREST has no
--    such verb, and none of the three roles can sign in to the database), so
--    this closes a door nobody can reach today, for the day something can.
--    Nothing in the app empties a table. Future tables are covered by
--    changing the defaults, and a schema guarantee checks every table.
--
--    And the server's role no longer deletes the records that exist to prove
--    something was done: a deletion job and its review items (0045), whose
--    disappearing would make the nightly check report nothing outstanding
--    (0049), the sign-offs of lessons, court maps and essays (0032, 0046),
--    morning notes (0050), and the certification register, whose rows a
--    review item points at. The app never deletes from any of them.
--
--    Taking the right away is not the whole of it, because a cascade runs as
--    the table's owner. A deletion job cascades from its person in Supabase
--    Auth, and the server's key can delete a person there (the admin API).
--    So a job is refused deletion by trigger until it is finished and its
--    review closed, and a review item until it is decided. Deleting, in
--    Supabase Auth, somebody whose deletion is unfinished now fails, which is
--    the point. (Sign-offs and notes never cascaded: deleting their author in
--    Auth was already refused, by `on delete restrict` and their triggers.)
--
-- None of this protects anything from the database owner or a Supabase
-- administrator, who can change or drop any of it. It holds the line for the
-- roles the application runs as.
-- =============================================================================

-- 1. Lapsed sign-offs ----------------------------------------------------------
-- The view is redefined whole from its 0044 body, with the date added.

create or replace view public.v_question_delivery
with (security_invoker = false) as
select
  q.id                as question_id,
  q.slug,
  q.country,
  q.domain_id,
  d.slug              as domain_slug,
  d.name              as domain_name,
  qv.id               as question_version_id,
  qv.version,
  qv.question_type,
  qv.scenario,
  qv.stem,
  qv.options,
  qv.difficulty,
  qv.jurisdiction,
  qv.court
from public.questions q
join public.question_versions qv
  on qv.question_id = q.id and qv.is_current
join public.domains d on d.id = q.domain_id
where q.status = 'published'
  and qv.verification_status = 'human_verified'
  and (qv.review_due_on is null or qv.review_due_on > current_date)
  and (
    current_user in ('service_role', 'postgres', 'supabase_admin')
    or public.is_coach()
    or q.country = public.caller_country()
  );

drop policy if exists daily_facts_read_published on public.daily_facts;
create policy daily_facts_read_published on public.daily_facts
  for select to authenticated using (
    status = 'published'
    and verification_status = 'human_verified'
    and (review_due_on is null or review_due_on > current_date)
    and (public.is_coach() or country = public.caller_country())
  );

-- 2. No emptying, and no deleting the proof ------------------------------------

do $$
declare
  t record;
begin
  for t in
    select c.oid::regclass as rel
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind in ('r', 'p')
  loop
    execute format('revoke truncate on %s from public, anon, authenticated, service_role', t.rel);
  end loop;
end;
$$;

-- Tables made later by the same owner start without it.
alter default privileges in schema public
  revoke truncate on tables from public, anon, authenticated, service_role;

revoke delete on public.account_erasures from service_role;
revoke delete on public.erasure_review_items from service_role;
revoke delete on public.lesson_signoffs from service_role;
revoke delete on public.content_signoffs from service_role;
revoke delete on public.certification_trainees from service_role;
revoke delete on public.certification_entries from service_role;
-- Learners and staff had the right on these three but no policy that used
-- it, so Row Level Security refused every delete; the right goes too, so
-- the protection does not rest on a policy never being added.
revoke delete on public.lesson_signoffs from public, anon, authenticated;
revoke delete on public.certification_trainees from public, anon, authenticated;
revoke delete on public.certification_entries from public, anon, authenticated;

create or replace function public.keep_unfinished_erasure()
returns trigger language plpgsql set search_path = public as $$
begin
  if tg_table_name = 'account_erasures'
     and (old.completed_at is null or old.review_closed_at is null) then
    raise exception 'An unfinished deletion is kept until it is finished and its review closed.'
      using errcode = '42501';
  end if;
  if tg_table_name = 'erasure_review_items' and old.decision is null then
    raise exception 'A review item is kept until somebody decides it.' using errcode = '42501';
  end if;
  return old;
end;
$$;
revoke all on function public.keep_unfinished_erasure() from public;

create or replace trigger account_erasures_keep_unfinished
  before delete on public.account_erasures
  for each row execute function public.keep_unfinished_erasure();
create or replace trigger erasure_review_items_keep_undecided
  before delete on public.erasure_review_items
  for each row execute function public.keep_unfinished_erasure();

-- The firm half and the learner's own record (0007, 0008, 0017, 0019, 0027):
-- insert and select only, "for everybody including administrators". 0022 took
-- delete away from learners and staff; the server kept it, and deleting the
-- person in Supabase Auth cascaded through every one of them. Found by the
-- final independent review. The right goes, and a trigger refuses the row
-- even on a cascade, so deleting in Auth anybody who has acknowledged,
-- declared, been decided on, ticked homework, handed work in, started a
-- matter or been given a certificate now fails. The academy's own deletion
-- (0043, 0045) deletes none of these rows.
create or replace function public.refuse_record_delete()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'This record is kept: % rows are never deleted.', tg_table_name using errcode = '42501';
end;
$$;
revoke all on function public.refuse_record_delete() from public;

do $$
declare
  t text;
begin
  foreach t in array array[
    'firm_module_acknowledgements', 'firm_step_declarations', 'firm_step_confirmations',
    'onboarding_decisions', 'homework_declarations', 'work_submissions',
    'certificates', 'matter_attempts'
  ] loop
    execute format('revoke delete on public.%I from public, anon, authenticated, service_role', t);
    execute format(
      'create or replace trigger %I before delete on public.%I for each row execute function public.refuse_record_delete()',
      t || '_kept', t);
  end loop;
end;
$$;

-- Morning notes were refused by trigger alone (0050); the rights go as well.
revoke delete on public.morning_notes from anon, authenticated, service_role;


-- >>> 0052_content_expiry.sql -------------------------------------

-- =============================================================================
-- A sign-off that runs out goes back to the review queue, with a record of it
-- =============================================================================
-- The owner, October 2026, before staging: "Expired content should
-- automatically return to the appropriate review queue. Preserve historical
-- learner answers and audit records without making withdrawn content
-- available to new learners."
--
-- Since 0051 a question or daily fact past its `review_due_on` is no longer
-- given out, but it stayed marked `human_verified` and published until a
-- person noticed. `return_lapsed_content()` now takes every such item back:
--
--   * It first writes what the sign-off was to `content_lapses` (who signed,
--     when, the date it ran out), because clearing the sign-off clears those
--     columns on the item itself. The record is insert-only, for everybody.
--   * Then it clears the sign-off and leaves a note saying why. The
--     publication gates (0044) take the item out of publication in the same
--     statement, so it sits in the review queue as "requires review".
--   * Learners' answers to it are not touched: `user_question_attempts` keeps
--     every answer, pinned to the version answered (and is refused deletion
--     by its own trigger, 0001).
--
-- It runs nightly (`/api/cron/content-review`) and whenever a reviewer opens
-- the review queue or the daily brief list, so the queue is never behind.
-- The service role only. Re-running it is harmless: an item already taken
-- back is no longer signed off, so it is not picked up twice.
-- =============================================================================

create table if not exists public.content_lapses (
  id                  uuid primary key default gen_random_uuid(),
  kind                text not null check (kind in ('question', 'fact')),
  question_id         uuid references public.questions (id) on delete restrict,
  question_version_id uuid references public.question_versions (id) on delete restrict,
  fact_id             uuid references public.daily_facts (id) on delete restrict,
  signed_by           uuid,
  signed_at           timestamptz,
  review_due_on       date not null,
  -- The reviewer's note before the job replaced it with its own.
  previous_review_note text,
  returned_at         timestamptz not null default now(),
  constraint content_lapses_one_item check (
    (kind = 'question' and question_version_id is not null and fact_id is null)
    or (kind = 'fact' and fact_id is not null and question_version_id is null)
  )
);

-- Added after 0052 first ran on test databases; harmless where it exists.
alter table public.content_lapses add column if not exists previous_review_note text;

alter table public.content_lapses enable row level security;
-- No policy for anybody: the server reads it, and only the function writes.
revoke all on public.content_lapses from public, anon, authenticated, service_role;
grant select on public.content_lapses to service_role;

create or replace function public.refuse_lapse_change()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'A record of a lapsed sign-off is kept as it was written.' using errcode = '42501';
end;
$$;
revoke all on function public.refuse_lapse_change() from public;

create or replace trigger content_lapses_kept
  before update or delete on public.content_lapses
  for each row execute function public.refuse_lapse_change();
create or replace trigger content_lapses_no_truncate
  before truncate on public.content_lapses
  for each statement execute function public.refuse_lapse_change();

create or replace function public.return_lapsed_content()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  questions_returned integer;
  facts_returned integer;
begin
  -- Questions: the current version only, since only it is ever given out.
  with lapsed as (
    select qv.id, qv.question_id, qv.verified_by, qv.verified_at, qv.review_due_on, qv.review_note
      from public.question_versions qv
     where qv.is_current
       and qv.verification_status = 'human_verified'
       and qv.review_due_on is not null
       and qv.review_due_on <= current_date
       for update
  ), logged as (
    insert into public.content_lapses
      (kind, question_id, question_version_id, signed_by, signed_at, review_due_on, previous_review_note)
    select 'question', question_id, id, verified_by, verified_at, review_due_on, review_note from lapsed
    returning question_version_id, question_id
  ), unverified as (
    -- Signed off but not yet published: no longer "verified" either.
    update public.questions q set status = 'requires_review'
      from logged where q.id = logged.question_id and q.status = 'verified'
    returning q.id
  )
  update public.question_versions qv
     set verification_status = 'requires_review',
         verified_by = null,
         review_note = 'The sign-off ran out on ' || to_char(qv.review_due_on, 'DD Mon YYYY')
                       || '. Check it again before it goes back to learners.'
    from logged
   where qv.id = logged.question_version_id;
  get diagnostics questions_returned = row_count;

  with lapsed as (
    select f.id, f.verified_by, f.verified_at, f.review_due_on, f.review_note
      from public.daily_facts f
     where f.verification_status = 'human_verified'
       and f.review_due_on is not null
       and f.review_due_on <= current_date
       for update
  ), logged as (
    insert into public.content_lapses (kind, fact_id, signed_by, signed_at, review_due_on, previous_review_note)
    select 'fact', id, verified_by, verified_at, review_due_on, review_note from lapsed
    returning fact_id
  )
  update public.daily_facts f
     set verification_status = 'requires_review',
         status = case when f.status = 'verified' then 'requires_review' else f.status end,
         verified_by = null,
         review_note = 'The sign-off ran out on ' || to_char(f.review_due_on, 'DD Mon YYYY')
                       || '. Check it again before it goes back to learners.'
    from logged
   where f.id = logged.fact_id;
  get diagnostics facts_returned = row_count;

  return jsonb_build_object('questions', questions_returned, 'facts', facts_returned);
end;
$$;

revoke all on function public.return_lapsed_content() from public, anon, authenticated;
grant execute on function public.return_lapsed_content() to service_role;

-- -----------------------------------------------------------------------------
-- Answering: claimed only against content approved at that moment
-- -----------------------------------------------------------------------------
-- The server used to ask "is this still offered?" and then, separately, claim
-- the slot and read the answer key, so a withdrawal landing in between could
-- still see the key sent. Now one transaction locks the slot, holds the
-- question and its versions still (a withdrawal, an unpublish or a new
-- version waits for it, or it sees them), closes the slot, asks the delivery
-- view, and hands back the version as it was at that moment, the answer key
-- and explanation only when it is still offered. The caller is the server,
-- which names the learner whose session it checked.
create or replace function public.claim_answer(p_session uuid, p_version uuid, p_user uuid)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare
  slot_id uuid;
  question uuid;
  v public.question_versions%rowtype;
begin
  select tsq.id, tsq.question_id into slot_id, question
    from public.training_session_questions tsq
    join public.training_sessions s on s.id = tsq.session_id
   where tsq.session_id = p_session
     and tsq.question_version_id = p_version
     and s.user_id = p_user
     and s.status = 'in_progress'
     and tsq.answered_at is null
     for update of tsq;
  if slot_id is null then
    return jsonb_build_object('result', 'unavailable');
  end if;

  -- Versions first, then the question: the order every writer takes them in
  -- (flagging, a cleared sign-off, the lapse job), so the two cannot deadlock.
  perform 1 from public.question_versions where question_id = question for share;
  perform 1 from public.questions where id = question for share;
  update public.training_session_questions set answered_at = now() where id = slot_id;

  select * into v from public.question_versions where id = p_version;
  if not exists (select 1 from public.v_question_delivery where question_version_id = p_version) then
    return jsonb_build_object('result', 'withdrawn', 'slot_id', slot_id, 'jurisdiction', v.jurisdiction);
  end if;
  return jsonb_build_object(
    'result', 'offered',
    'slot_id', slot_id,
    'version', jsonb_build_object(
      'id', v.id, 'question_id', v.question_id, 'correct_option_ids', v.correct_option_ids,
      'explanation', v.explanation, 'why_it_matters', v.why_it_matters,
      'common_misconception', v.common_misconception, 'memory_trick', v.memory_trick,
      'difficulty', v.difficulty, 'jurisdiction', v.jurisdiction, 'court', v.court,
      'source_reference', v.source_reference, 'source_url', v.source_url,
      'verification_status', v.verification_status, 'review_due_on', v.review_due_on));
end;
$$;

revoke all on function public.claim_answer(uuid, uuid, uuid) from public, anon, authenticated;
grant execute on function public.claim_answer(uuid, uuid, uuid) to service_role;

-- Anything already past its date when this runs goes back now.
select public.return_lapsed_content();


-- >>> 0053_advocacy_studio.sql ------------------------------------

-- =============================================================================
-- The Advocacy Studio: record, review, refine
-- =============================================================================
-- The owner, October 2026: "Students should be able to record their own
-- advocacy submissions and receive an initial structured AI review." A
-- learner picks an exercise a lawyer has signed off, records themselves
-- (video, or sound alone), watches it back, and asks for feedback. The
-- recording is transcribed and the AI writes feedback against the exercise's
-- own rubric, quoting only words that are in the transcript. A coach can then
-- review it, under their own name, kept apart from what the AI said.
--
-- What holds here, in the database, and not only in the app:
--
--   * NOTHING IS RECORDED OR PROCESSED WITHOUT CONSENT, and consent is a
--     record, not a flag: every decision is a row (studio_consents), so what
--     somebody agreed to, and when, stays true afterwards.
--   * A RECORDING IS PRIVATE. Its bucket has no policy for anybody; the server
--     hands out a link to upload one file to one place, and short-lived links
--     to play it back, after checking who is asking.
--   * A COACH SEES AN ATTEMPT ONLY WHEN THE LEARNER SHARED IT, and every time
--     a coach opens one is written down (studio_access_log).
--   * A COACH'S REVIEW IS THEIRS, AND KEPT. Reviews are insert-only: a
--     correction is a new review. Nobody reviews their own attempt.
--   * THE LEARNER CAN DELETE THEIR RECORDING. The attempt stays as a dated
--     line in their history ("deleted"); the recording, transcript and AI
--     feedback go. Deleting the account does the same (see the end).
-- =============================================================================

-- 1. Consent ------------------------------------------------------------------

create table if not exists public.studio_consents (
  id              uuid primary key default gen_random_uuid(),
  user_id         uuid not null references auth.users (id) on delete cascade,
  -- Which wording of the notice they read (src/lib/studio/rules.ts).
  notice_version  text not null check (notice_version ~ '^[0-9]{4}-[0-9]{2}$'),
  recording       boolean not null,
  ai_processing   boolean not null,
  trainer_sharing boolean not null,
  decided_at      timestamptz not null default now(),
  -- AI feedback needs a recording to work from.
  constraint studio_consents_ai_needs_recording check (recording or not ai_processing),
  constraint studio_consents_sharing_needs_recording check (recording or not trainer_sharing)
);

create index if not exists studio_consents_user_idx
  on public.studio_consents (user_id, decided_at desc);

alter table public.studio_consents enable row level security;
revoke all on public.studio_consents from public, anon, authenticated;
grant select on public.studio_consents to authenticated;
revoke update, delete, truncate on public.studio_consents from service_role;

drop policy if exists studio_consents_own on public.studio_consents;
create policy studio_consents_own on public.studio_consents
  for select to authenticated using (user_id = auth.uid());

-- 2. Attempts ------------------------------------------------------------------

create table if not exists public.studio_attempts (
  id                    uuid primary key default gen_random_uuid(),
  user_id               uuid not null references auth.users (id) on delete cascade,
  -- The exercise and the exact wording (and rubric) it was given, as signed off.
  exercise_key          text not null check (exercise_key ~ '^[a-z0-9-]{3,80}$'),
  exercise_hash         text not null check (exercise_hash ~ '^[0-9a-f]{64}$'),
  started_at            timestamptz not null default now(),
  recording_kind        text check (recording_kind in ('video', 'audio')),
  recording_path        text,
  recording_mime        text check (recording_mime is null or recording_mime ~ '^(video|audio)/[a-z0-9.+-]{1,40}$'),
  recording_bytes       integer check (recording_bytes is null or recording_bytes between 1 and 52428800),
  recording_seconds     integer check (recording_seconds is null or recording_seconds between 1 and 600),
  uploaded_at           timestamptz,
  status                text not null default 'awaiting_upload' check (status in (
                          'awaiting_upload', 'uploaded', 'processing', 'feedback',
                          'failed', 'not_configured', 'deleted')),
  -- What the learner agreed to for this attempt, copied from their consent.
  ai_processing         boolean not null default false,
  shared_with_trainer   boolean not null default false,
  transcript            text check (transcript is null or char_length(transcript) <= 40000),
  transcript_segments   jsonb,
  transcript_model      text,
  feedback              jsonb,
  feedback_model        text,
  assessment_version    text,
  timings               jsonb,
  failure               text check (failure is null or char_length(failure) <= 500),
  processing_started_at timestamptz,
  feedback_at           timestamptz,
  deleted_at            timestamptz,
  -- The file lives in the learner's own folder, under this attempt.
  constraint studio_attempts_path_shape check (
    recording_path is null
    or recording_path ~ ('^' || user_id || '/' || id || '/recording\.(webm|mp4|m4a|ogg)$')),
  -- A deleted attempt keeps nothing of what was said.
  constraint studio_attempts_deleted_is_empty check (
    deleted_at is null
    or (status = 'deleted' and recording_path is null and transcript is null
        and transcript_segments is null and feedback is null)),
  constraint studio_attempts_feedback_needs_consent check (feedback is null or ai_processing)
);

create index if not exists studio_attempts_user_idx
  on public.studio_attempts (user_id, started_at desc);
create index if not exists studio_attempts_shared_idx
  on public.studio_attempts (started_at desc) where shared_with_trainer and deleted_at is null;

alter table public.studio_attempts enable row level security;
revoke all on public.studio_attempts from public, anon, authenticated;
grant select on public.studio_attempts to authenticated;
-- The server writes attempts; it never deletes one (a deletion empties it).
revoke delete, truncate on public.studio_attempts from service_role;

drop policy if exists studio_attempts_read on public.studio_attempts;
create policy studio_attempts_read on public.studio_attempts
  for select to authenticated using (
    user_id = auth.uid()
    or (public.is_coach() and shared_with_trainer and deleted_at is null)
  );

create or replace function public.guard_studio_attempt()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.user_id is distinct from old.user_id
     or new.exercise_key is distinct from old.exercise_key
     or new.exercise_hash is distinct from old.exercise_hash
     or new.started_at is distinct from old.started_at then
    raise exception 'An attempt keeps whose it is, and what exercise it was.' using errcode = '42501';
  end if;
  if old.deleted_at is not null then
    raise exception 'A deleted recording stays deleted.' using errcode = '42501';
  end if;
  if old.recording_path is not null and new.recording_path is distinct from old.recording_path
     and new.deleted_at is null then
    raise exception 'A recording is not swapped for another; record a new attempt.' using errcode = '42501';
  end if;
  if old.transcript is not null and new.transcript is distinct from old.transcript
     and new.deleted_at is null then
    raise exception 'A transcript is kept as it was made.' using errcode = '42501';
  end if;
  if old.feedback is not null and new.feedback is distinct from old.feedback
     and new.deleted_at is null then
    raise exception 'AI feedback is kept as it was given; a coach adds a review instead.' using errcode = '42501';
  end if;
  return new;
end;
$$;
revoke all on function public.guard_studio_attempt() from public;

create or replace trigger studio_attempts_guard
  before update on public.studio_attempts
  for each row execute function public.guard_studio_attempt();

-- 3. A coach's review ------------------------------------------------------------

create table if not exists public.studio_reviews (
  id                     uuid primary key default gen_random_uuid(),
  attempt_id             uuid not null references public.studio_attempts (id) on delete cascade,
  reviewer_id            uuid not null references public.profiles (id),
  feedback               text not null check (char_length(btrim(feedback)) between 1 and 6000),
  -- A coach's own marks, by dimension, where they differ from the AI's:
  -- a whole number 0 to 10, or "not_assessed".
  score_overrides        jsonb not null default '{}'::jsonb,
  -- The coach's view of each AI comment, by its id: "approved" or "rejected".
  ai_comment_decisions   jsonb not null default '{}'::jsonb,
  follow_up_exercise_key text check (follow_up_exercise_key is null
                                     or follow_up_exercise_key ~ '^[a-z0-9-]{3,80}$'),
  created_at             timestamptz not null default now(),
  constraint studio_reviews_overrides_object check (jsonb_typeof(score_overrides) = 'object'),
  constraint studio_reviews_decisions_object check (jsonb_typeof(ai_comment_decisions) = 'object')
);

create index if not exists studio_reviews_attempt_idx
  on public.studio_reviews (attempt_id, created_at desc);

alter table public.studio_reviews enable row level security;
revoke all on public.studio_reviews from public, anon, authenticated;
grant select on public.studio_reviews to authenticated;
revoke update, delete, truncate on public.studio_reviews from service_role;

drop policy if exists studio_reviews_read on public.studio_reviews;
create policy studio_reviews_read on public.studio_reviews
  for select to authenticated using (
    exists (select 1 from public.studio_attempts a
             where a.id = attempt_id and a.user_id = auth.uid())
    or public.is_coach()
  );

create or replace function public.guard_studio_review()
returns trigger language plpgsql set search_path = public as $$
declare
  a public.studio_attempts%rowtype;
begin
  if tg_op <> 'INSERT' then
    raise exception 'A review is kept as it was written; write another to correct it.' using errcode = '42501';
  end if;
  select * into a from public.studio_attempts where id = new.attempt_id;
  if a.user_id = new.reviewer_id then
    raise exception 'Nobody reviews their own attempt.' using errcode = '42501';
  end if;
  if not a.shared_with_trainer or a.deleted_at is not null then
    raise exception 'Only an attempt the learner shared, and has not deleted, is reviewed.' using errcode = '42501';
  end if;
  new.created_at := now();
  return new;
end;
$$;
revoke all on function public.guard_studio_review() from public;

create or replace trigger studio_reviews_guard
  before insert or update or delete on public.studio_reviews
  for each row execute function public.guard_studio_review();

-- 4. Who opened what --------------------------------------------------------------

create table if not exists public.studio_access_log (
  id         uuid primary key default gen_random_uuid(),
  attempt_id uuid not null references public.studio_attempts (id) on delete cascade,
  staff_id   uuid not null references public.profiles (id),
  action     text not null check (action in ('opened', 'reviewed')),
  at         timestamptz not null default now()
);

create index if not exists studio_access_log_attempt_idx
  on public.studio_access_log (attempt_id, at desc);

alter table public.studio_access_log enable row level security;
-- No policy for anybody: the server writes it and reads it.
revoke all on public.studio_access_log from public, anon, authenticated, service_role;
grant select, insert on public.studio_access_log to service_role;

create or replace function public.refuse_studio_log_change()
returns trigger language plpgsql set search_path = public as $$
begin
  raise exception 'The record of who opened a recording is kept as it was written.' using errcode = '42501';
end;
$$;
revoke all on function public.refuse_studio_log_change() from public;

create or replace trigger studio_access_log_kept
  before update or delete on public.studio_access_log
  for each row execute function public.refuse_studio_log_change();
create or replace trigger studio_access_log_no_truncate
  before truncate on public.studio_access_log
  for each statement execute function public.refuse_studio_log_change();
create or replace trigger studio_consents_kept
  before update or delete on public.studio_consents
  for each row execute function public.refuse_studio_log_change();

-- 5. The recordings bucket -----------------------------------------------------------
-- Private, with no policy for anybody: uploads arrive through a one-file
-- signed link the server makes, and playback through short-lived signed
-- links, after the server has checked who is asking. 50 MB holds two
-- minutes of video at the bit rate the recorder asks for, with room.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('studio-recordings', 'studio-recordings', false, 52428800, array[
  'video/webm',
  'video/mp4',
  'audio/webm',
  'audio/mp4',
  'audio/ogg'
])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- 6. Deleting the account empties the Studio too --------------------------------------
-- erase_account (0043, 0045) stamps profiles.erased_at in its own
-- transaction; this follows it there, so the attempts are emptied in the same
-- transaction. The files go with the rest of the person's files (the
-- storage step lists studio-recordings/<user id>).
create or replace function public.erase_studio_attempts()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.erased_at is null and new.erased_at is not null then
    update public.studio_attempts
       set status = 'deleted',
           deleted_at = now(),
           recording_path = null,
           transcript = null,
           transcript_segments = null,
           feedback = null,
           shared_with_trainer = false
     where user_id = new.id and deleted_at is null;
  end if;
  return new;
end;
$$;
revoke all on function public.erase_studio_attempts() from public, anon, authenticated;

create or replace trigger profiles_erase_studio
  after update of erased_at on public.profiles
  for each row execute function public.erase_studio_attempts();


-- >>> 0054_studio_reads_via_server.sql ----------------------------

-- =============================================================================
-- Advocacy Studio: a coach reads a recording only through the server
-- =============================================================================
-- The Studio tells a learner: "each time a coach opens it, that is recorded."
-- The coach pages do read through the server, which writes to
-- `studio_access_log` first. But 0053 also let any coach (is_coach(), which
-- includes a firm administrator) read `studio_attempts` and `studio_reviews`
-- directly with their own sign-in, past the server and so past the log.
--
-- Now a person reading these tables with their own sign-in sees only their
-- own attempts and the reviews of them. Coaches lose nothing in the app: the
-- coach pages use the server's key and log each view.
--
-- This does not protect against the database's owners or administrators,
-- who can read any table; it closes the route for people signed in to the
-- Academy.

drop policy if exists studio_attempts_read on public.studio_attempts;
create policy studio_attempts_read on public.studio_attempts
  for select to authenticated using (user_id = auth.uid());

drop policy if exists studio_reviews_read on public.studio_reviews;
create policy studio_reviews_read on public.studio_reviews
  for select to authenticated using (
    exists (select 1 from public.studio_attempts a
             where a.id = attempt_id and a.user_id = auth.uid())
  );


-- >>> 0055_diagnostic_questions.sql -------------------------------

-- =============================================================================
-- A separate set of diagnostic questions
-- =============================================================================
-- The owner, November 2026: "can the diagnostic questions be totally
-- different from the learning and other questions?" They shared one bank, so
-- the diagnostic asked the questions a module then counted as done, and an
-- easy bank made an easy diagnostic.
--
-- A question can now be for the diagnostic only. The app's training, modules
-- and reviews never serve one; the diagnostic draws on them alone once there
-- are enough published for a country, and on the whole bank until then.
-- Nothing else about a question changes: it is written, signed off and
-- published exactly as before, and the publication gate (0044) and the
-- content-expiry rules (0051, 0052) apply to it the same.
--
-- Who may set it is unchanged too: questions are written through the server
-- only (0040), and learners read them only through the view below.

alter table public.questions
  add column if not exists diagnostic_only boolean not null default false;

comment on column public.questions.diagnostic_only is
  'Asked only in the diagnostic; never in daily training, modules or reviews.';

-- The delivery view as 0051 left it, with the flag added at the end (a view
-- may gain columns only at the end).
create or replace view public.v_question_delivery
with (security_invoker = false) as
select
  q.id                as question_id,
  q.slug,
  q.country,
  q.domain_id,
  d.slug              as domain_slug,
  d.name              as domain_name,
  qv.id               as question_version_id,
  qv.version,
  qv.question_type,
  qv.scenario,
  qv.stem,
  qv.options,
  qv.difficulty,
  qv.jurisdiction,
  qv.court,
  q.diagnostic_only
from public.questions q
join public.question_versions qv
  on qv.question_id = q.id and qv.is_current
join public.domains d on d.id = q.domain_id
where q.status = 'published'
  and qv.verification_status = 'human_verified'
  and (qv.review_due_on is null or qv.review_due_on > current_date)
  and (
    current_user in ('service_role', 'postgres', 'supabase_admin')
    or public.is_coach()
    or q.country = public.caller_country()
  );


-- >>> 0056_exams.sql ----------------------------------------------

-- =============================================================================
-- Exams
-- =============================================================================
-- The owner, November 2026, from an exam app they liked: "this idea too.
-- like how it can help for law school". A learner sits a mock exam (every
-- area, a fixed paper, against the clock) or builds a drill (the areas,
-- difficulty, number of questions and which questions they choose), and sees
-- each attempt afterwards with its score and its answers.
--
-- An exam is a training session of its own kind, so everything that already
-- holds for a session holds for it: questions come only from the delivery
-- view (signed off, published, in date, the learner's country), the server
-- marks every answer, an answer is recorded once and never changed, and the
-- learner reads only their own sessions. Nothing new is written by a
-- browser. The time limit is the session's existing target_minutes, counted
-- from started_at by the server.
--
-- A new enum value cannot be used in the same transaction that adds it.
-- Nothing below uses it; the app does, afterwards.

alter type public.session_kind add value if not exists 'exam';

-- What the learner chose, so their history can say what each attempt was:
-- mock or drill, the areas, the difficulty, which questions, how many and how
-- long. Written by the server only, like every column of the session.
alter table public.training_sessions
  add column if not exists exam_settings jsonb;

comment on column public.training_sessions.exam_settings is
  'For an exam session: mode, areas, difficulty, pool, count and minutes as the learner chose them.';


-- >>> 0057_speech_cache.sql ---------------------------------------

-- =============================================================================
-- Reading lessons and the daily fact aloud
-- =============================================================================
-- The owner, November 2026, with an ElevenLabs key: a "Listen" button on a
-- lesson screen and on the daily fact. What is read is only text a lawyer has
-- signed off for the reader, found by the server itself; the page names the
-- thing and never sends words.
--
-- Each distinct text in a voice is made once and kept here, so the cost
-- follows the amount of content, not the number of times it is played. The
-- bucket is private with no policy for anybody (the server reads and writes
-- it with the service role, as it does for the Studio's recordings in 0053),
-- and holds nothing about any person: only audio of our own text.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('speech', 'speech', false, 10485760, array['audio/mpeg'])
on conflict (id) do update
  set public = excluded.public,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;


-- >>> 0058_ask_usage.sql ------------------------------------------

-- =============================================================================
-- A daily limit on the "Ask" box, without keeping what was asked
-- =============================================================================
-- The owner, November 2026: a box on Today where a learner asks a question and
-- gets an answer drawn only from the lessons a lawyer has signed off. Each
-- answer the AI writes costs money, so each person gets a daily number.
--
-- This records only that a question was asked, and when. Never the question,
-- never the answer: nothing a person typed is kept. Server only: no policy for
-- anybody, the server reads and writes it with the service role. Deleting an
-- account deletes its rows.

create table if not exists public.ask_usage (
  id        uuid primary key default gen_random_uuid(),
  user_id   uuid not null references auth.users (id) on delete cascade,
  asked_at  timestamptz not null default now()
);

create index if not exists ask_usage_user_idx on public.ask_usage (user_id, asked_at desc);

alter table public.ask_usage enable row level security;
revoke all on public.ask_usage from public, anon, authenticated;
grant select, insert on public.ask_usage to service_role;
revoke update, truncate on public.ask_usage from service_role;


-- >>> 0059_notice_version_letter.sql ------------------------------

-- =============================================================================
-- Consent notice versions may end in a letter (2026-11b)
-- =============================================================================
-- 0053 accepted only "YYYY-MM" for the Advocacy Studio's consent notice. The
-- notice later became "2026-11b" when the transcription companies changed, and
-- the database refused every consent saved with it, so the Studio said "Your
-- choice could not be saved". This only relaxes the rule: every value the old
-- rule allowed is still allowed, and no row is changed.

alter table public.studio_consents
  drop constraint if exists studio_consents_notice_version_check;

alter table public.studio_consents
  add constraint studio_consents_notice_version_check
  check (notice_version ~ '^[0-9]{4}-[0-9]{2}[a-z]?$');


-- >>> 0060_studio_self_review.sql ---------------------------------

-- =============================================================================
-- A switch to let a lawyer review their own Studio recording, for testing
-- =============================================================================
-- The owner, November 2026: "change it so I can review my own work on the
-- actual academy ... I just want to test something", and, told why the rule
-- exists, "remove it as I say". Kept as a switch rather than removed:
--
--   * Off unless somebody with the database owner's rights turns it on in the
--     Supabase SQL editor (studio_settings has no grant for anybody the app
--     runs as except a read by the server, so no account can flip it).
--   * A review written while it is on, by the person who made the recording,
--     is stamped self_review = true by the database, so it can never be read
--     later as somebody else's judgement. The pages say "self-review".
--   * Everything else about a review stands: insert only, only on a shared
--     attempt that has not been deleted.

create table if not exists public.studio_settings (
  id                   boolean primary key default true check (id),
  self_review_allowed  boolean not null default false,
  updated_at           timestamptz not null default now()
);
insert into public.studio_settings (id) values (true) on conflict (id) do nothing;

alter table public.studio_settings enable row level security;
revoke all on public.studio_settings from public, anon, authenticated;
grant select on public.studio_settings to service_role;
revoke insert, update, delete, truncate on public.studio_settings from service_role;

alter table public.studio_reviews
  add column if not exists self_review boolean not null default false;

create or replace function public.studio_self_review_allowed()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select self_review_allowed from public.studio_settings where id), false)
$$;
revoke all on function public.studio_self_review_allowed() from public, anon, authenticated;
grant execute on function public.studio_self_review_allowed() to service_role;

create or replace function public.guard_studio_review()
returns trigger language plpgsql set search_path = public as $$
declare
  a public.studio_attempts%rowtype;
begin
  if tg_op <> 'INSERT' then
    raise exception 'A review is kept as it was written; write another to correct it.' using errcode = '42501';
  end if;
  select * into a from public.studio_attempts where id = new.attempt_id;
  if a.user_id = new.reviewer_id then
    if not public.studio_self_review_allowed() then
      raise exception 'Nobody reviews their own attempt.' using errcode = '42501';
    end if;
    new.self_review := true;
  else
    new.self_review := false;
  end if;
  if not a.shared_with_trainer or a.deleted_at is not null then
    raise exception 'Only an attempt the learner shared, and has not deleted, is reviewed.' using errcode = '42501';
  end if;
  new.created_at := now();
  return new;
end;
$$;
revoke all on function public.guard_studio_review() from public;

-- >>> deleted accounts refused everywhere (generated) ------------------------
-- 0045 puts a restrictive policy refusing a deleted account on every table
-- with Row Level Security. Run again here, after every migration, so a table
-- a later migration adds is covered in the same run.

do $$
begin
  if to_regprocedure('public.refuse_erased_callers()') is not null then
    perform public.refuse_erased_callers();
  end if;
end
$$;

-- >>> schema version (generated) ---------------------------------------------

create or replace function public.schema_version()
returns text language sql immutable set search_path = public as $$ select '0060'::text $$;

revoke all on function public.schema_version() from public, anon, authenticated;
grant execute on function public.schema_version() to service_role;
