-- =============================================================================
-- Schema guarantee tests
-- =============================================================================
-- Exercises the promises the schema makes, against a real Postgres:
--
--   * a new auth user gets a profile and a streak row
--   * question content is immutable once written
--   * attempts are append-only
--   * a learner cannot make themselves an administrator
--   * a learner cannot read another learner's attempts
--   * the delivery view never exposes an answer key, and never exposes a
--     question that has not been published
--   * only one version of a question can be current
--
-- Run against a database that already has 0001_init.sql applied:
--
--   psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -f supabase/tests/schema-guarantees.sql
--
-- Any failure raises and aborts. Success prints a list of passing checks.
-- The script rolls itself back, so it leaves no data behind.
-- =============================================================================

begin;

\set QUIET on
\pset tuples_only on

create or replace function pg_temp.expect_failure(stmt text, label text)
returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    raise notice 'PASS  %  (blocked: %)', label, left(sqlerrm, 60);
    return;
  end;
  raise exception 'FAIL  %: the statement was allowed when it should have been blocked', label;
end;
$$;

create or replace function pg_temp.expect(condition boolean, label text)
returns void language plpgsql as $$
begin
  if condition then
    raise notice 'PASS  %', label;
  else
    raise exception 'FAIL  %', label;
  end if;
end;
$$;

-- -----------------------------------------------------------------------------
-- Fixtures
-- -----------------------------------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data)
values
  ('11111111-1111-1111-1111-111111111111', 'learner-a@example.test', '{"display_name":"A"}'),
  ('22222222-2222-2222-2222-222222222222', 'learner-b@example.test', '{}'),
  ('33333333-3333-3333-3333-333333333333', 'admin@example.test', '{}'),
  ('44444444-4444-4444-4444-444444444444', 'coach@example.test', '{}');

select pg_temp.expect(
  (select count(*) from public.profiles
   where id in ('11111111-1111-1111-1111-111111111111',
                '22222222-2222-2222-2222-222222222222',
                '33333333-3333-3333-3333-333333333333',
                '44444444-4444-4444-4444-444444444444')) = 4,
  'a profile is created for every new auth user');

select pg_temp.expect(
  (select count(*) from public.user_streaks) = 4,
  'a streak row is created for every new auth user');

update public.profiles set is_admin = true
where id = '33333333-3333-3333-3333-333333333333';

update public.profiles set is_coach = true
where id = '44444444-4444-4444-4444-444444444444';

select pg_temp.expect(
  exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'profiles'
      and column_name = 'is_coach'),
  'profiles carries a coach flag distinct from the administrator flag');

insert into public.domains (id, slug, name)
values ('aaaaaaaa-0000-0000-0000-000000000001', 'test-domain', 'Test Domain');

insert into public.concepts (id, domain_id, slug, name)
values ('bbbbbbbb-0000-0000-0000-000000000001',
        'aaaaaaaa-0000-0000-0000-000000000001', 'test-concept', 'Test Concept');

insert into public.questions (id, slug, domain_id, status)
values ('cccccccc-0000-0000-0000-000000000001', 'test-question',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review'),
       ('cccccccc-0000-0000-0000-000000000002', 'draft-question',
        'aaaaaaaa-0000-0000-0000-000000000001', 'draft');

insert into public.question_versions
  (id, question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction)
values
  ('dddddddd-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000001', 1,
   'multiple_choice', 'Published question?',
   '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]', array['a'],
   'Because yes.', 2, 'VIC'),
  ('dddddddd-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000002', 1,
   'multiple_choice', 'Draft question?',
   '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]', array['a'],
   'Because yes.', 2, 'NSW');

insert into public.daily_facts (slug, title, body, jurisdiction, status, verification_status)
values
  ('published-fact', 'A published fact.',
   'This one is visible to learners because it has been published, and it is long enough to be a real body.',
   'VIC', 'published', 'human_verified'),
  ('draft-fact', 'A draft fact.',
   'This one must stay invisible to learners because it is still a draft, and it is long enough to be a real body.',
   'NSW', 'draft', 'unverified');

-- -----------------------------------------------------------------------------
-- Content immutability
-- -----------------------------------------------------------------------------
select pg_temp.expect_failure(
  $$update public.question_versions set stem = 'Rewritten'
    where id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'the stem of a question version cannot be rewritten');

select pg_temp.expect_failure(
  $$update public.question_versions set correct_option_ids = array['b']
    where id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'the answer key of a question version cannot be rewritten');

select pg_temp.expect_failure(
  $$update public.question_versions set jurisdiction = 'NSW'
    where id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'the jurisdiction of a question version cannot be rewritten');

-- ...but explanatory text and verification metadata may be corrected in place.
update public.question_versions
set explanation = 'A clearer explanation.',
    verification_status = 'human_verified'
where id = 'dddddddd-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select explanation from public.question_versions
   where id = 'dddddddd-0000-0000-0000-000000000001') = 'A clearer explanation.',
  'explanation and verification status can still be corrected in place');

-- The fixture question is signed off and then published, the only order the
-- database allows (0044).
update public.question_versions set verification_status = 'human_verified'
where id = 'dddddddd-0000-0000-0000-000000000001';
update public.questions set status = 'published'
where id = 'cccccccc-0000-0000-0000-000000000001';

-- -----------------------------------------------------------------------------
-- One current version per question
-- -----------------------------------------------------------------------------
select pg_temp.expect_failure(
  $$insert into public.question_versions
      (question_id, version, is_current, question_type, stem, options,
       correct_option_ids, explanation, difficulty, jurisdiction)
    values ('cccccccc-0000-0000-0000-000000000001', 2, true, 'multiple_choice',
            'Second current version?',
            '[{"id":"a","text":"Yes"}]', array['a'], 'x', 2, 'VIC')$$,
  'a question cannot have two current versions');

-- -----------------------------------------------------------------------------
-- Attempts are append-only
-- -----------------------------------------------------------------------------
insert into public.user_question_attempts
  (id, user_id, question_id, question_version_id, selected_option_ids, is_correct)
values ('eeeeeeee-0000-0000-0000-000000000001',
        '11111111-1111-1111-1111-111111111111',
        'cccccccc-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-000000000001',
        array['a'], true);

select pg_temp.expect_failure(
  $$update public.user_question_attempts set is_correct = false
    where id = 'eeeeeeee-0000-0000-0000-000000000001'$$,
  'a recorded attempt cannot be altered');

select pg_temp.expect_failure(
  $$delete from public.user_question_attempts
    where id = 'eeeeeeee-0000-0000-0000-000000000001'$$,
  'a recorded attempt cannot be deleted');

-- -----------------------------------------------------------------------------
-- Delivery view
-- -----------------------------------------------------------------------------
select pg_temp.expect(
  not exists (
    select 1 from information_schema.columns
    where table_name = 'v_question_delivery'
      and column_name in ('correct_option_ids', 'explanation', 'why_it_matters',
                          'common_misconception', 'memory_trick')),
  'the delivery view exposes no answer key and no explanatory text');

select pg_temp.expect(
  (select count(*) from public.v_question_delivery) = 1,
  'the delivery view exposes published questions only');

-- -----------------------------------------------------------------------------
-- Row Level Security, as a signed-in learner
-- -----------------------------------------------------------------------------
grant select on public.v_question_delivery to authenticated;

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select pg_temp.expect(
  (select count(*) from public.profiles) = 1,
  'a learner sees only their own profile');

select pg_temp.expect_failure(
  $$update public.profiles set is_admin = true
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a learner cannot make themselves an administrator');

-- The same door, the other handle. A coach signs content off and records
-- decisions about people, so an account that could hand itself that flag could
-- verify the whole bank and clear anybody to start work. Guarded by the same
-- trigger as is_admin, and tested separately because widening a guard to cover
-- a second column is exactly the kind of edit that silently covers one.
select pg_temp.expect_failure(
  $$update public.profiles set is_coach = true
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a learner cannot make themselves a coach');

select pg_temp.expect(
  (select count(*) from public.questions) = 0,
  'a learner cannot read the questions table directly');

select pg_temp.expect(
  (select count(*) from public.question_versions) = 0,
  'a learner cannot read question versions directly; that is where the answers live');

select pg_temp.expect(
  (select count(*) from public.v_question_delivery) = 1,
  'a learner can read the delivery view');

select pg_temp.expect(
  (select count(*) from public.user_question_attempts) = 1,
  'a learner sees their own attempts');

-- Now as the other learner: the same attempt must be invisible.
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

select pg_temp.expect(
  (select count(*) from public.user_question_attempts) = 0,
  'a learner cannot see another learner’s attempts');

select pg_temp.expect(
  (select count(*) from public.profiles) = 1,
  'a learner cannot see another learner’s profile');

select pg_temp.expect_failure(
  $$insert into public.user_question_attempts
      (user_id, question_id, question_version_id, selected_option_ids, is_correct)
    values ('11111111-1111-1111-1111-111111111111',
            'cccccccc-0000-0000-0000-000000000001',
            'dddddddd-0000-0000-0000-000000000001', array['a'], true)$$,
  'a learner cannot record an attempt against another learner’s account');

-- -----------------------------------------------------------------------------
-- Row Level Security, as a coach
-- -----------------------------------------------------------------------------
-- A coach signs content off and records decisions about people, and does all of
-- it through server code using the service role. RLS was deliberately NOT
-- widened for them, so from the browser they are an ordinary learner. If that
-- ever stops being true it should be a decision somebody made, not something
-- that happened.
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

select pg_temp.expect(
  (select count(*) from public.question_versions) = 0,
  'a coach cannot read question versions from the browser; the answers live there');

select pg_temp.expect(
  (select count(*) from public.profiles) = 1,
  'a coach cannot read other people’s profiles from the browser');

select pg_temp.expect_failure(
  $$update public.profiles set is_admin = true
    where id = '44444444-4444-4444-4444-444444444444'$$,
  'a coach cannot promote themselves to administrator');

-- Not expect_failure, on purpose. The row above raises an exception because
-- id = auth.uid() satisfies the profiles UPDATE policy's USING clause, so the
-- statement reaches guard_profile_privileges and the trigger raises. Somebody
-- else's row fails the USING clause first: RLS filters it out of the update's
-- target set before the trigger is ever reached, so the statement runs to
-- completion having touched nothing. "Blocked with an error" and "silently
-- matched zero rows" are both a coach not being able to do this, but they are
-- different mechanisms, and asserting the wrong one here would report this as
-- broken forever while actually proving nothing about the real one.
update public.profiles set is_coach = true
  where id = '11111111-1111-1111-1111-111111111111';

-- Checked as the table owner, not as the coach: RLS already hides that row
-- from the coach's own SELECT, which would make this pass whether or not the
-- update actually failed. The point is not "the coach cannot see it changed",
-- it is "the coach did not change it".
reset role;

select pg_temp.expect(
  (select is_coach from public.profiles
   where id = '11111111-1111-1111-1111-111111111111') is distinct from true,
  'a coach cannot make somebody else a coach');

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

select pg_temp.expect_failure(
  $$insert into public.xp_events (user_id, kind, amount)
    values ('22222222-2222-2222-2222-222222222222', 'correct_answer', 999999)$$,
  'a learner cannot forge XP');

select pg_temp.expect_failure(
  $$insert into public.daily_facts (slug, title, body, jurisdiction, status)
    values ('smuggled', 'A fact a learner wrote themselves',
            'This should never be insertable by anyone other than an administrator.',
            'VIC', 'published')$$,
  'a learner cannot write to the daily brief');

select pg_temp.expect(
  (select count(*) from public.daily_facts) = 1,
  'a learner sees published facts only, not drafts');

-- As an administrator: the question bank and the full fact pool open up.
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';

select pg_temp.expect(
  (select count(*) from public.questions) = 2,
  'an administrator can read the whole question bank, drafts included');

select pg_temp.expect(
  (select count(*) from public.daily_facts) = 2,
  'an administrator can read draft facts too');

reset role;

-- -----------------------------------------------------------------------------
-- Review workflow: flagging withdraws content from learners
-- -----------------------------------------------------------------------------
-- The point of a flag is that a reviewer has found something wrong. That must
-- take the item out of circulation immediately, without relying on the UI to
-- remember -- so it is enforced by trigger, and asserted here.

select pg_temp.expect(
  (select status from public.questions
   where id = 'cccccccc-0000-0000-0000-000000000001') = 'published',
  'the test question starts out published');

update public.question_versions
set review_flagged = true, review_note = 'Rule number is wrong'
where id = 'dddddddd-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select status from public.questions
   where id = 'cccccccc-0000-0000-0000-000000000001') = 'requires_review',
  'flagging a question version withdraws the question from learners');

select pg_temp.expect(
  (select count(*) from public.v_question_delivery) = 0,
  'a flagged question no longer appears in the delivery view');

update public.daily_facts set review_flagged = true, review_note = 'Date is wrong'
where slug = 'published-fact';

select pg_temp.expect(
  (select status from public.daily_facts where slug = 'published-fact') = 'requires_review',
  'flagging a fact withdraws it from the daily brief');

select pg_temp.expect(
  (select review_note from public.daily_facts where slug = 'published-fact') = 'Date is wrong',
  'the reviewer''s note is recorded against the item, not lost in a side document');


-- -----------------------------------------------------------------------------
-- Country
-- -----------------------------------------------------------------------------
-- Australian and Malaysian civil procedure are different bodies of law, so a
-- question from the wrong country is not merely less useful, it is wrong. The
-- boundary has to be visible to the query that builds a session, which means
-- the delivery view has to carry country without joining back to a table
-- learners cannot read.

reset role;

select pg_temp.expect(
  exists (select 1 from information_schema.columns
          where table_name = 'v_question_delivery' and column_name = 'country'),
  'the delivery view carries country, so a session can be filtered without a join');

select pg_temp.expect(
  (select count(*) from pg_enum e join pg_type t on t.oid = e.enumtypid
   where t.typname = 'jurisdiction' and e.enumlabel like 'MY%') = 4,
  'the Malaysian jurisdictions exist');

select pg_temp.expect(
  (select country from public.questions where slug = 'test-question') = 'AU',
  'a question with no country stated is Australian, which is what every existing row is');

insert into public.questions (id, slug, domain_id, status, country)
values ('cccccccc-0000-0000-0000-000000000009', 'my-question',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review', 'MY');

insert into public.question_versions
  (question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status)
values ('cccccccc-0000-0000-0000-000000000009', 1, 'multiple_choice',
        'Which court is the apex court of Malaysia?',
        '[{"id":"a","text":"Federal Court"},{"id":"b","text":"Court of Appeal"}]'::jsonb,
        array['a'], 'The Federal Court.', 1, 'MY_FEDERAL', 'human_verified');
update public.questions set status = 'published' where id = 'cccccccc-0000-0000-0000-000000000009';

select pg_temp.expect(
  (select country from public.v_question_delivery
   where question_id = 'cccccccc-0000-0000-0000-000000000009') = 'MY',
  'a Malaysian question reaches the delivery view tagged MY');

select pg_temp.expect(
  (select count(*) from public.v_question_delivery where country = 'AU') = 0,
  'the Australian test question is still withdrawn, so country is not masking the flag');


-- -----------------------------------------------------------------------------
-- Country chosen at signup
-- -----------------------------------------------------------------------------
-- The country arrives in the auth user's metadata, written by the browser at
-- signup. It is therefore whatever the browser felt like sending, and the
-- trigger has to narrow it rather than trust it.

reset role;

insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000001', 'my@test',
        '{"country":"MY","display_name":"Aisha"}'::jsonb);

select pg_temp.expect(
  (select country from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000001') = 'MY',
  'a signup that says MY becomes a Malaysian profile');

insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000002', 'none@test', '{"display_name":"Sam"}'::jsonb);

select pg_temp.expect(
  (select country from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000002') = 'AU',
  'a signup that says nothing becomes Australian');

insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000003', 'junk@test', '{"country":"'' or 1=1 --"}'::jsonb),
       ('aaaa1111-0000-0000-0000-000000000004', 'sg@test', '{"country":"SG"}'::jsonb),
       ('aaaa1111-0000-0000-0000-000000000005', 'lower@test', '{"country":"my"}'::jsonb);

select pg_temp.expect(
  (select count(*) from public.profiles
   where id in ('aaaa1111-0000-0000-0000-000000000003',
                'aaaa1111-0000-0000-0000-000000000004',
                'aaaa1111-0000-0000-0000-000000000005')
     and country = 'AU') = 3,
  'anything that is not exactly MY is narrowed to Australian rather than trusted');

-- -----------------------------------------------------------------------------
-- The litigation trainee programme
-- -----------------------------------------------------------------------------
-- A third choice at signup. Chosen the same untrusted way as country, narrowed
-- the same way, and a trainee is Malaysian whatever the browser said.

insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000006', 'trainee@test',
        '{"country":"AU","track":"litigation_trainee"}'::jsonb);

select pg_temp.expect(
  (select track = 'litigation_trainee' and country = 'MY'
   from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000006'),
  'a signup as a litigation trainee is Malaysian even when the browser says otherwise');

insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000007', 'junktrack@test',
        '{"country":"MY","track":"admin"}'::jsonb);

select pg_temp.expect(
  (select track from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000007') = 'general',
  'anything that is not exactly the trainee track is general rather than trusted');

select pg_temp.expect(
  (select track from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000002') = 'general',
  'a signup that says nothing about a track is general');

select pg_temp.expect_failure(
  $$update public.profiles set track = 'litigation_trainee'
    where id = 'aaaa1111-0000-0000-0000-000000000002'$$,
  'an Australian profile cannot be put on the trainee programme');

select pg_temp.expect_failure(
  $$update public.profiles set country = 'AU'
    where id = 'aaaa1111-0000-0000-0000-000000000006'$$,
  'a trainee cannot be moved to Australia while still on the programme');

-- -----------------------------------------------------------------------------
-- Firm modules: the compliance record
-- -----------------------------------------------------------------------------
-- This is the part a firm pays for, so these are the promises that have to
-- hold in the database rather than in a page that could be changed later.

insert into public.firm_modules (id, slug, name, kind, published)
values ('bbbb2222-0000-0000-0000-000000000001', 'ai-policy', 'Our AI policy', 'policy', true);

select pg_temp.expect(
  (select country is null from public.firm_modules
   where id = 'bbbb2222-0000-0000-0000-000000000001'),
  'a firm module reaches every learner by default, whatever country their account says');

insert into public.firm_module_versions (id, firm_module_id, version, body)
values ('bbbb2222-0000-0000-0000-000000000011',
        'bbbb2222-0000-0000-0000-000000000001', 1, 'Do not put client material into a public tool.');

select pg_temp.expect_failure(
  $$insert into public.firm_module_versions (firm_module_id, version, body)
    values ('bbbb2222-0000-0000-0000-000000000001', 2, 'A second current version.')$$,
  'a module cannot have two current versions at once');

-- The acknowledgement names a date, so the date must not be the client's to
-- choose. This one is worth more than the rest put together: it is the whole
-- evidentiary value of the record.
insert into public.firm_module_acknowledgements (user_id, firm_module_version_id, acknowledged_at)
values ('aaaa1111-0000-0000-0000-000000000001',
        'bbbb2222-0000-0000-0000-000000000011', timestamptz '2019-01-01 00:00:00+00');

select pg_temp.expect(
  (select acknowledged_at > now() - interval '1 minute'
   from public.firm_module_acknowledgements
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'),
  'an acknowledgement is stamped by the database, not by whoever sent the request');

select pg_temp.expect_failure(
  $$insert into public.firm_module_acknowledgements (user_id, firm_module_version_id)
    values ('aaaa1111-0000-0000-0000-000000000001',
            'bbbb2222-0000-0000-0000-000000000011')$$,
  'the same person cannot acknowledge the same version twice');

select pg_temp.expect_failure(
  $$delete from public.firm_module_versions
    where id = 'bbbb2222-0000-0000-0000-000000000011'$$,
  'a policy version somebody has acknowledged cannot be deleted');

select pg_temp.expect_failure(
  $$delete from public.firm_modules where id = 'bbbb2222-0000-0000-0000-000000000001'$$,
  'and neither can the module it belongs to, so unpublishing is the only way out');

-- Only permissive policies grant anything. A restrictive one (0045 puts one
-- on every table, refusing a deleted account) can only take access away, so
-- the catalog checks for "no policy grants" count permissive policies.
select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public'
      and tablename = 'firm_module_acknowledgements'
      and cmd in ('UPDATE', 'DELETE', 'ALL')),
  'no policy grants update or delete on an acknowledgement, to anyone including an administrator');

-- The catalog check above says no policy exists. This one says what that means
-- in practice. Since 0022 the table rights are withdrawn as well, so both are
-- refused outright; before that, with no policy to permit them, they matched
-- no rows and reported success, which is the easiest kind of protection to
-- believe you have when you do not. The survival check below holds either way.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000001';

select pg_temp.expect_failure(
  $$delete from public.firm_module_acknowledgements
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'a learner cannot delete their acknowledgement');

select pg_temp.expect_failure(
  $$update public.firm_module_acknowledgements
    set acknowledged_at = timestamptz '2019-01-01 00:00:00+00'
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'a learner cannot backdate their acknowledgement');

reset role;

select pg_temp.expect(
  (select count(*) from public.firm_module_acknowledgements
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'
     and acknowledged_at > now() - interval '1 minute') = 1,
  'a learner cannot withdraw or backdate their own acknowledgement');


-- -----------------------------------------------------------------------------
-- Before you begin: the pre-start checklist and its oversight
-- -----------------------------------------------------------------------------
-- The promise being defended: when somebody is recorded as cleared to begin,
-- the record says who decided, when, and what was still outstanding, and none
-- of those three can be changed afterwards by anybody.

insert into public.firm_steps (id, slug, title, kind, needs_firm_check, published)
values ('cccc3333-0000-0000-0000-000000000001', 'nda', 'Sign the NDA', 'sign', true, true);

select pg_temp.expect(
  (select country is null and required from public.firm_steps
   where id = 'cccc3333-0000-0000-0000-000000000001'),
  'a checklist item reaches everyone and is required unless the firm says otherwise');

select pg_temp.expect_failure(
  $$insert into public.firm_steps (slug, title, kind, firm_module_id)
    values ('bad-read', 'Read something', 'read', null)$$,
  'a reading step must point at one of the firm''s documents');

select pg_temp.expect_failure(
  $$insert into public.firm_steps (slug, title, kind, firm_module_id, needs_firm_check)
    values ('bad-check', 'Read something', 'read',
            'bbbb2222-0000-0000-0000-000000000001', true)$$,
  'nobody at the firm confirms that somebody else read something');

select pg_temp.expect_failure(
  $$insert into public.firm_steps (slug, title, kind, firm_module_id)
    values ('bad-link', 'Sign something', 'sign',
            'bbbb2222-0000-0000-0000-000000000001')$$,
  'only a reading step points at a document');

-- The declaration and the confirmation are two different facts about the same
-- item, and both dates have to be the database's.
insert into public.firm_step_declarations (user_id, firm_step_id, declared_at)
values ('aaaa1111-0000-0000-0000-000000000001',
        'cccc3333-0000-0000-0000-000000000001', timestamptz '2019-01-01 00:00:00+00');

select pg_temp.expect(
  (select declared_at > now() - interval '1 minute'
   from public.firm_step_declarations
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'),
  'a declaration is stamped by the database, not by whoever sent the request');

insert into public.firm_step_confirmations (user_id, firm_step_id, confirmed_by, confirmed_at)
values ('aaaa1111-0000-0000-0000-000000000001',
        'cccc3333-0000-0000-0000-000000000001',
        '33333333-3333-3333-3333-333333333333', timestamptz '2019-01-01 00:00:00+00');

select pg_temp.expect(
  (select confirmed_at > now() - interval '1 minute'
   from public.firm_step_confirmations
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'),
  'and so is a confirmation');

select pg_temp.expect_failure(
  $$delete from public.firm_steps where id = 'cccc3333-0000-0000-0000-000000000001'$$,
  'an item somebody has acted on cannot be deleted out from under the record');

select pg_temp.expect_failure(
  $$insert into public.firm_step_confirmations (user_id, firm_step_id, confirmed_by)
    values ('aaaa1111-0000-0000-0000-000000000001',
            'cccc3333-0000-0000-0000-000000000001',
            '33333333-3333-3333-3333-333333333333')$$,
  'the same item cannot be confirmed twice for the same person');

-- The decision itself.
insert into public.onboarding_decisions (user_id, decision, decided_by, outstanding_count, decided_at)
values ('aaaa1111-0000-0000-0000-000000000001', 'cleared',
        '33333333-3333-3333-3333-333333333333', 2, timestamptz '2019-01-01 00:00:00+00');

select pg_temp.expect(
  (select decided_at > now() - interval '1 minute'
   from public.onboarding_decisions
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'),
  'a clearance is dated by the database');

select pg_temp.expect_failure(
  $$insert into public.onboarding_decisions (user_id, decision, decided_by, outstanding_count)
    values ('aaaa1111-0000-0000-0000-000000000001', 'cleared',
            '33333333-3333-3333-3333-333333333333', -1)$$,
  'a negative number of outstanding items is not a thing that can be recorded');

insert into public.onboarding_decisions (user_id, decision, decided_by, outstanding_count)
values ('aaaa1111-0000-0000-0000-000000000001', 'withdrawn',
        '33333333-3333-3333-3333-333333333333', 2);

select pg_temp.expect(
  (select count(*) from public.onboarding_decisions
   where user_id = 'aaaa1111-0000-0000-0000-000000000001') = 2,
  'withdrawing a clearance adds a decision rather than removing the one it undoes');

select pg_temp.expect_failure(
  $$delete from auth.users where id = '33333333-3333-3333-3333-333333333333'$$,
  'the person who cleared somebody cannot be deleted out of the record');

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public'
      and tablename in ('firm_step_declarations', 'firm_step_confirmations',
                        'onboarding_decisions')
      and cmd in ('UPDATE', 'DELETE', 'ALL')),
  'no policy grants update or delete on any of the three records, administrators included');

-- As with acknowledgements: refused outright since 0022, and the survival
-- check below holds either way.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';

select pg_temp.expect_failure(
  $$delete from public.onboarding_decisions
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'an administrator cannot delete a decision');

select pg_temp.expect_failure(
  $$update public.onboarding_decisions set outstanding_count = 0
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'an administrator cannot edit a decision');

select pg_temp.expect_failure(
  $$delete from public.firm_step_declarations
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'an administrator cannot delete a declaration');

reset role;

select pg_temp.expect(
  (select count(*) from public.onboarding_decisions
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'
     and outstanding_count = 2) = 2,
  'an administrator cannot delete a decision or edit how much was outstanding when it was made');

select pg_temp.expect(
  (select count(*) from public.firm_step_declarations
   where user_id = 'aaaa1111-0000-0000-0000-000000000001') = 1,
  'nor remove what somebody told the firm they had done');

-- A start date is the firm's fact about a person, not a setting they can move.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000001';

select pg_temp.expect_failure(
  $$update public.profiles set starts_on = current_date + 60
    where id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'a joiner cannot move their own start date, which would move their own deadline');

-- Its last day is the same fact, held by the same person.
select pg_temp.expect_failure(
  $$update public.profiles set ends_on = current_date + 90
    where id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'a joiner cannot move their own end date either');

reset role;


-- -----------------------------------------------------------------------------
-- Daily homework
-- -----------------------------------------------------------------------------
-- The promise: a person ticks off their own homework, nobody ticks it for
-- them, and nobody, administrators included, can quietly change or remove
-- what they said afterwards.

insert into public.homework_declarations (user_id, day, task_slug)
values ('aaaa1111-0000-0000-0000-000000000001', 1, 'find-your-way');

select pg_temp.expect(
  (select declared_at > now() - interval '1 minute'
   from public.homework_declarations
   where user_id = 'aaaa1111-0000-0000-0000-000000000001' and day = 1),
  'homework is dated by the database, not by whoever sent the request');

select pg_temp.expect_failure(
  $$insert into public.homework_declarations (user_id, day, task_slug)
    values ('aaaa1111-0000-0000-0000-000000000001', 0, 'find-your-way')$$,
  'there is no day zero of a placement');

select pg_temp.expect_failure(
  $$insert into public.homework_declarations (user_id, day, task_slug)
    values ('aaaa1111-0000-0000-0000-000000000001', 21, 'find-your-way')$$,
  'a day past the end of the four weeks is not a day that can be ticked off');

select pg_temp.expect_failure(
  $$insert into public.homework_declarations (user_id, day, task_slug)
    values ('aaaa1111-0000-0000-0000-000000000001', 1, 'find-your-way')$$,
  'the same day cannot be ticked off twice');

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public' and tablename = 'homework_declarations'
      and cmd in ('UPDATE', 'DELETE', 'ALL')),
  'no policy grants update or delete on a homework record, administrators included');

-- Somebody else's homework, as somebody else.
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';

select pg_temp.expect_failure(
  $$insert into public.homework_declarations (user_id, day, task_slug)
    values ('aaaa1111-0000-0000-0000-000000000001', 2, 'the-file-anatomy')$$,
  'nobody can tick off somebody else''s homework');

select pg_temp.expect(
  (select count(*) from public.homework_declarations) = 0,
  'and nobody can read it either');

-- Their own, as themselves: since 0040 only through the server, which checks
-- the day has come round first.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000001';

select pg_temp.expect_failure(
  $$insert into public.homework_declarations (user_id, day, task_slug)
    values ('aaaa1111-0000-0000-0000-000000000001', 20, 'handover')$$,
  'a person cannot write their own homework declaration past the server');

reset role;
set local role service_role;
insert into public.homework_declarations (user_id, day, task_slug)
values ('aaaa1111-0000-0000-0000-000000000001', 2, 'the-file-anatomy');
reset role;
set local role authenticated;

select pg_temp.expect(
  (select count(*) from public.homework_declarations) = 2,
  'a person can tick off their own homework');

-- Refused outright since 0022, as with the decisions above; the survival
-- check below holds either way.
select pg_temp.expect_failure(
  $$delete from public.homework_declarations where day = 1$$,
  'a person cannot untick their own homework');
select pg_temp.expect_failure(
  $$update public.homework_declarations set day = 20 where day = 2$$,
  'a person cannot move their own homework to another day');

set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect_failure(
  $$delete from public.homework_declarations
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'an administrator cannot delete somebody''s homework record');
select pg_temp.expect_failure(
  $$update public.homework_declarations set task_slug = 'handover'
    where user_id = 'aaaa1111-0000-0000-0000-000000000001'$$,
  'an administrator cannot edit somebody''s homework record');

reset role;

select pg_temp.expect(
  (select count(*) from public.homework_declarations
   where user_id = 'aaaa1111-0000-0000-0000-000000000001'
     and day in (1, 2) and task_slug in ('find-your-way', 'the-file-anatomy')) = 2,
  'neither the person nor an administrator can take back or rewrite what was said');


-- -----------------------------------------------------------------------------
-- The work board
-- -----------------------------------------------------------------------------
-- A coach posts work, the people it is for see it and nobody else does, one
-- name wins on a post that is for one person, what is handed in cannot be
-- taken back or rewritten by anybody, and marking is the only thing a coach
-- can change on it. The coach fixture (44444444...) posts; the Malaysian
-- trainee (aaaa1111-...-0006), the Malaysian general learner (...-0001) and
-- the Australian learner (11111111...) are the three audiences.

reset role;

-- A second trainee, to test that the first name wins.
insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000008', 'trainee2@test',
        '{"track":"litigation_trainee"}'::jsonb);

-- Both confirmed on the programme, as a coach would (0023). An unconfirmed
-- trainee is checked separately below.
update public.profiles set trainee_approved_at = now()
where id in ('aaaa1111-0000-0000-0000-000000000006', 'aaaa1111-0000-0000-0000-000000000008');

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

insert into public.work_posts (id, kind, title, max_claims, trainees_only, country, published, posted_by)
values
  ('bbbb0001-0000-0000-0000-000000000001', 'task', 'Draft the chronology', 1, true, 'MY', true,
   '44444444-4444-4444-4444-444444444444'),
  ('bbbb0001-0000-0000-0000-000000000002', 'task', 'Read the engagement letter', null, false, 'MY', true,
   '44444444-4444-4444-4444-444444444444'),
  ('bbbb0001-0000-0000-0000-000000000003', 'material', 'Sample affidavit', 1, false, 'MY', true,
   '44444444-4444-4444-4444-444444444444'),
  ('bbbb0001-0000-0000-0000-000000000004', 'task', 'Not yet published', 1, true, 'MY', false,
   '44444444-4444-4444-4444-444444444444');

select pg_temp.expect(
  (select count(*) from public.work_posts) = 4,
  'a coach can post work, and sees drafts');

select pg_temp.expect(
  (select published_at is not null from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000001'),
  'publishing a post stamps when, from the database clock');

select pg_temp.expect_failure(
  $$insert into public.work_posts (title, link_url, posted_by)
    values ('Elsewhere', 'https://dropbox.com/s/abc', '44444444-4444-4444-4444-444444444444')$$,
  'a post cannot link anywhere but the hosts we chose');

-- The Malaysian trainee: sees the trainees-only post, the widened one and the material.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';

select pg_temp.expect(
  (select count(*) from public.work_posts) = 3,
  'a trainee sees every published post for them, and no draft');

-- The Malaysian general learner: the trainees-only post is not for them.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select count(*) from public.work_posts) = 2
  and not exists (select 1 from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000001'),
  'a general learner sees only the posts a coach widened to everyone');

select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000001')$$,
  'nobody can put their name on a post they cannot see');

-- The Australian learner: nothing here is for them.
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select pg_temp.expect(
  (select count(*) from public.work_posts) = 0,
  'a post for one country is invisible in the other');

-- The first trainee claims the one-person post and the everyone post.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';

insert into public.work_claims (post_id, user_id)
values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000006'),
       ('bbbb0001-0000-0000-0000-000000000002', 'aaaa1111-0000-0000-0000-000000000006');

select pg_temp.expect(
  (select count(*) from public.work_claims
   where user_id = 'aaaa1111-0000-0000-0000-000000000006') = 2,
  'a trainee can put their name on work that is for them');

select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000003', 'aaaa1111-0000-0000-0000-000000000006')$$,
  'a material is for reading, not for claiming');

select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000002', 'aaaa1111-0000-0000-0000-000000000008')$$,
  'nobody can put somebody else''s name on a piece of work');

-- The second trainee: the one-person post is taken, the everyone post is not.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000008';

select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000008')$$,
  'on a post for one person, the first name wins');

insert into public.work_claims (post_id, user_id)
values ('bbbb0001-0000-0000-0000-000000000002', 'aaaa1111-0000-0000-0000-000000000008');

select pg_temp.expect(
  (select count(*) from public.work_claims
   where post_id = 'bbbb0001-0000-0000-0000-000000000002') = 1,
  'on a post for everyone each person sees their own name and nobody else''s');

select pg_temp.expect(
  (select claims from public.work_claim_counts
   where post_id = 'bbbb0001-0000-0000-0000-000000000001') = 1
  and (select count(*) from public.work_claims
       where post_id = 'bbbb0001-0000-0000-0000-000000000001') = 0,
  'an intern can see how many names a post has without seeing whose');

select pg_temp.expect_failure(
  $$insert into public.work_submissions (post_id, user_id, file_path, declared_clean)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000008',
            'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000001/1.pdf', true)$$,
  'work cannot be handed in on something without your name on it');

-- The first trainee hands work in.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';

select pg_temp.expect_failure(
  $$insert into public.work_submissions (post_id, user_id, file_path, declared_clean)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000006',
            'submissions/aaaa1111-0000-0000-0000-000000000006/bbbb0001-0000-0000-0000-000000000001/1.pdf', false)$$,
  'work that is not declared free of client-identifying information cannot be handed in');

insert into public.work_submissions (id, post_id, user_id, file_path, declared_clean, submitted_at)
values ('bbbb0002-0000-0000-0000-000000000001', 'bbbb0001-0000-0000-0000-000000000001',
        'aaaa1111-0000-0000-0000-000000000006',
        'submissions/aaaa1111-0000-0000-0000-000000000006/bbbb0001-0000-0000-0000-000000000001/1.pdf', true,
        timestamptz '2019-01-01 00:00:00+00');

select pg_temp.expect(
  (select submitted_at > now() - interval '1 minute' from public.work_submissions
   where id = 'bbbb0002-0000-0000-0000-000000000001'),
  'a submission is dated by the database, not by whoever sent the request');

-- No update policy for the intern means zero rows changed, not an error, so
-- the first is a survival check. Deleting is refused outright since 0022.
update public.work_submissions set note = 'rewritten'
where id = 'bbbb0002-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$delete from public.work_submissions where id = 'bbbb0002-0000-0000-0000-000000000001'$$,
  'an intern cannot withdraw what they handed in');
select pg_temp.expect_failure(
  $$delete from public.work_claims where user_id = 'aaaa1111-0000-0000-0000-000000000006'$$,
  'an intern cannot take their name off a piece of work');

select pg_temp.expect(
  (select count(*) from public.work_submissions
   where id = 'bbbb0002-0000-0000-0000-000000000001' and note = '') = 1
  and (select count(*) from public.work_claims
       where user_id = 'aaaa1111-0000-0000-0000-000000000006') = 2,
  'an intern cannot rewrite, take back or un-claim what they handed in');

-- The other trainee cannot see it.
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000008';

select pg_temp.expect(
  (select count(*) from public.work_submissions) = 0,
  'a trainee never sees another trainee''s work');

-- The coach marks it.
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

update public.work_submissions
set verdict = 'good', feedback = 'Clear and complete.', marked_by = '44444444-4444-4444-4444-444444444444'
where id = 'bbbb0002-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select verdict = 'good' and marked_at is not null from public.work_submissions
   where id = 'bbbb0002-0000-0000-0000-000000000001'),
  'a coach can mark a submission, and the mark is dated by the database');

select pg_temp.expect_failure(
  $$update public.work_submissions set file_path = 'submissions/elsewhere.pdf'
    where id = 'bbbb0002-0000-0000-0000-000000000001'$$,
  'marking cannot change what was handed in');

-- Unpublishing stops new claims without hiding the post from its claimant.
update public.work_posts set published = false
where id = 'bbbb0001-0000-0000-0000-000000000001';

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';

select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000001') = 1,
  'somebody who put their name on a post keeps seeing it after it is unpublished');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000008';

select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000001') = 0,
  'and somebody who did not, does not');

-- The bucket. An intern writes under their own folder of submissions and
-- nowhere else; a coach writes under posts; only a coach reads directly.
insert into storage.objects (bucket_id, name, owner)
values ('work', 'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000002/1.pdf', auth.uid());

select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('work', 'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000001/1.pdf', auth.uid())$$,
  'an intern cannot store a file for work they have not put their name on');

select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('work', 'submissions/aaaa1111-0000-0000-0000-000000000006/p/1.pdf', auth.uid())$$,
  'an intern cannot upload into another intern''s folder');

select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('work', 'posts/bbbb0001-0000-0000-0000-000000000001/a.pdf', auth.uid())$$,
  'an intern cannot upload where a coach''s files live');

select pg_temp.expect(
  (select count(*) from storage.objects where bucket_id = 'work') = 0,
  'an intern cannot read the work bucket directly, their own file included');

set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

insert into storage.objects (bucket_id, name, owner)
values ('work', 'posts/bbbb0001-0000-0000-0000-000000000001/a.pdf', auth.uid());

select pg_temp.expect(
  (select count(*) from storage.objects where bucket_id = 'work') = 2,
  'a coach can upload a post''s file and can read everything in the bucket');

reset role;

select pg_temp.expect_failure(
  $$delete from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000001'$$,
  'a post with a name on it cannot be deleted, by anybody');

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public' and tablename = 'work_claims'
      and cmd in ('UPDATE', 'DELETE', 'ALL')),
  'no policy grants update or delete on a claim, administrators included');

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public' and tablename = 'work_submissions'
      and cmd in ('DELETE', 'ALL')),
  'no policy grants delete on a submission, administrators included');


-- =============================================================================
-- The work board, second pass: how many may take it, and the message thread
-- =============================================================================
-- Three interns this time. A post that two people may take: the first two
-- names go on, the third is refused, and the refusal comes from the row
-- lock in the trigger rather than from anything the app remembered.
insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000009', 'trainee3@test',
        '{"track":"litigation_trainee"}'::jsonb);
update public.profiles set trainee_approved_at = now()
where id = 'aaaa1111-0000-0000-0000-000000000009';

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

insert into public.work_posts (id, kind, title, max_claims, trainees_only, country, published, posted_by,
                               expected_minutes)
values ('bbbb0001-0000-0000-0000-000000000005', 'task', 'Two of you', 2, true, 'MY', true,
        '44444444-4444-4444-4444-444444444444', 90);

select pg_temp.expect_failure(
  $$update public.work_posts set expected_minutes = 0
    where id = 'bbbb0001-0000-0000-0000-000000000005'$$,
  'an estimate of no time at all is not an estimate');

select pg_temp.expect_failure(
  $$update public.work_posts set max_claims = 0
    where id = 'bbbb0001-0000-0000-0000-000000000005'$$,
  'a task nobody may take is not a task');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';
insert into public.work_claims (post_id, user_id)
values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000006');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000008';
insert into public.work_claims (post_id, user_id)
values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000008');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000009';
select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009')$$,
  'on a post for two people, the third name is refused');

select pg_temp.expect(
  (select claims from public.work_claim_counts
   where post_id = 'bbbb0001-0000-0000-0000-000000000005') = 2,
  'the third person can see the post is full');

-- The message thread. The third intern, with no name on the post, may still
-- ask about it: the thread is for finding out whether to take something as
-- much as for doing it.
-- Sent with a date from years ago, which the database must overwrite.
insert into public.work_messages (post_id, thread_user_id, sender_id, body, sent_at)
values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009',
        'aaaa1111-0000-0000-0000-000000000009', 'Is there a third place?', '2001-01-01');

select pg_temp.expect(
  (select sent_at > now() - interval '1 minute' from public.work_messages
   where body = 'Is there a third place?'),
  'a message is dated by the database, not by whoever sent the request');

select pg_temp.expect_failure(
  $$insert into public.work_messages (post_id, thread_user_id, sender_id, body)
    values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000006',
            'aaaa1111-0000-0000-0000-000000000009', 'Hello')$$,
  'an intern cannot write into another intern''s thread');

select pg_temp.expect_failure(
  $$insert into public.work_messages (post_id, thread_user_id, sender_id, body)
    values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009',
            'aaaa1111-0000-0000-0000-000000000006', 'Hello')$$,
  'an intern cannot send a message under somebody else''s name');

select pg_temp.expect_failure(
  $$insert into public.work_messages (post_id, thread_user_id, sender_id, body)
    values ('bbbb0001-0000-0000-0000-000000000004', 'aaaa1111-0000-0000-0000-000000000009',
            'aaaa1111-0000-0000-0000-000000000009', 'Hello')$$,
  'an intern cannot message about a post they cannot see');

select pg_temp.expect_failure(
  $$insert into public.work_messages (post_id, thread_user_id, sender_id, body)
    values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009',
            'aaaa1111-0000-0000-0000-000000000009', '')$$,
  'an empty message is not a message');

-- Refused outright since 0022; the check is that the message survives.
select pg_temp.expect_failure(
  $$update public.work_messages set body = 'Changed' where body = 'Is there a third place?'$$,
  'a message cannot be edited');
select pg_temp.expect(
  (select count(*) from public.work_messages where body = 'Is there a third place?') = 1,
  'a message, once sent, cannot be reworded');

select pg_temp.expect_failure(
  $$delete from public.work_messages where body = 'Is there a third place?'$$,
  'a message cannot be deleted');
select pg_temp.expect(
  (select count(*) from public.work_messages where body = 'Is there a third place?') = 1,
  'a message, once sent, cannot be withdrawn');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';
select pg_temp.expect(
  (select count(*) from public.work_messages
   where thread_user_id = 'aaaa1111-0000-0000-0000-000000000009') = 0,
  'an intern cannot read another intern''s thread');

-- The coach answers in the intern's thread, and reads every thread.
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
insert into public.work_messages (post_id, thread_user_id, sender_id, body)
values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009',
        '44444444-4444-4444-4444-444444444444', 'No, but the chronology is still open.');

select pg_temp.expect(
  (select count(*) from public.work_messages
   where thread_user_id = 'aaaa1111-0000-0000-0000-000000000009') = 2,
  'a coach can reply in an intern''s thread and reads the whole of it');

select pg_temp.expect_failure(
  $$insert into public.work_messages (post_id, thread_user_id, sender_id, body)
    values ('bbbb0001-0000-0000-0000-000000000005', 'aaaa1111-0000-0000-0000-000000000009',
            'aaaa1111-0000-0000-0000-000000000009', 'Forged')$$,
  'a coach cannot send a message under an intern''s name');

set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000009';
select pg_temp.expect(
  (select count(*) from public.work_messages
   where thread_user_id = 'aaaa1111-0000-0000-0000-000000000009') = 2,
  'the intern reads the coach''s reply in their own thread');

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public' and tablename = 'work_messages'
      and cmd in ('UPDATE', 'DELETE')
  ),
  'no policy grants update or delete on a message, coaches included');

reset role;

-- -----------------------------------------------------------------------------
-- Joining: the invitation is a credential
-- -----------------------------------------------------------------------------
-- The link is the only way into this system without an existing account, so
-- these are the promises that matter most.

insert into public.joiner_invitations (token_hash, email, display_name, invited_by, starts_on)
values ('hash-of-a-token-aaaa', 'joiner@example.test', 'A Joiner',
        '33333333-3333-3333-3333-333333333333', current_date + 30);

select pg_temp.expect(
  (select expires_at > now() and expires_at < now() + interval '15 days'
   from public.joiner_invitations where email = 'joiner@example.test'),
  'an invitation expires by default rather than working forever');

-- A caller naming its own expiry is not an expiry.
insert into public.joiner_invitations (token_hash, email, invited_by, expires_at)
values ('hash-of-a-token-bbbb', 'forever@example.test',
        '33333333-3333-3333-3333-333333333333', now() + interval '40 years');

select pg_temp.expect(
  (select expires_at < now() + interval '15 days'
   from public.joiner_invitations where email = 'forever@example.test'),
  'an invitation cannot be created with an expiry of its own choosing');

select pg_temp.expect_failure(
  $$insert into public.joiner_invitations (token_hash, email, invited_by)
    values ('hash-of-a-token-cccc', 'joiner@example.test',
            '33333333-3333-3333-3333-333333333333')$$,
  'a second live invitation to the same person is refused, so calling one back closes the door');

-- Which programme the invitation is for, with the same rule as profiles.
select pg_temp.expect(
  (select track = 'general' from public.joiner_invitations where email = 'joiner@example.test'),
  'an invitation is for the general programme unless it says otherwise');

insert into public.joiner_invitations (token_hash, email, invited_by, country, track)
values ('hash-of-a-token-track', 'trainee-invite@example.test',
        '33333333-3333-3333-3333-333333333333', 'MY', 'litigation_trainee');

select pg_temp.expect_failure(
  $$insert into public.joiner_invitations (token_hash, email, invited_by, country, track)
    values ('hash-of-a-token-au-trainee', 'au-trainee@example.test',
            '33333333-3333-3333-3333-333333333333', 'AU', 'litigation_trainee')$$,
  'an invitation cannot put an Australian on the litigation trainee programme');

-- An account the administrator made starts with a password they have seen,
-- and the flag that says so is the person's own to clear once they have
-- chosen their own.
select pg_temp.expect(
  (select not must_change_password from public.profiles
   where id = 'aaaa1111-0000-0000-0000-000000000006'),
  'a person who set their own password is not asked to change it');

select pg_temp.expect(
  (select count(*) from public.joiner_invitations
   where lower(email) = 'joiner@example.test') = 1,
  'and the address is matched case-insensitively, because nobody types their own twice the same way');

-- Two separate mechanisms, and it is worth being precise about which does what.
-- On insert the trigger forces a new invitation to be pending, so a request
-- cannot create one that is already taken up or already called back.
insert into public.joiner_invitations (token_hash, email, invited_by, accepted_at, accepted_by, revoked_at)
values ('hash-of-a-token-dddd', 'both@example.test',
        '33333333-3333-3333-3333-333333333333', now(),
        '33333333-3333-3333-3333-333333333333', now());

select pg_temp.expect(
  (select accepted_at is null and accepted_by is null and revoked_at is null
   from public.joiner_invitations where email = 'both@example.test'),
  'an invitation cannot be created already taken up or already called back');

-- On update the check constraint is what bites, which is where it matters:
-- this is the state an invitation could otherwise be talked into afterwards.
select pg_temp.expect_failure(
  $$update public.joiner_invitations
    set accepted_at = now(),
        accepted_by = '33333333-3333-3333-3333-333333333333',
        revoked_at = now()
    where email = 'both@example.test'$$,
  'an invitation cannot be both taken up and called back');

select pg_temp.expect_failure(
  $$update public.joiner_invitations set accepted_at = now()
    where email = 'both@example.test'$$,
  'an invitation marked accepted must say by whom');

select pg_temp.expect(
  not exists (
    select 1 from information_schema.columns
    where table_schema = 'public' and table_name = 'joiner_invitations'
      and column_name in ('is_admin', 'is_coach', 'admin', 'role', 'password')),
  'there is no column on an invitation that could grant rights or carry a password');

-- Revoking is what closes a live invitation, and it frees the address again.
update public.joiner_invitations set revoked_at = now()
where email = 'joiner@example.test';

insert into public.joiner_invitations (token_hash, email, invited_by)
values ('hash-of-a-token-eeee', 'joiner@example.test',
        '33333333-3333-3333-3333-333333333333');

select pg_temp.expect(
  (select count(*) from public.joiner_invitations
   where lower(email) = 'joiner@example.test') = 2,
  'once called back, a fresh invitation to the same person is allowed');

-- A learner must not be able to read the list of who is joining and when.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select count(*) from public.joiner_invitations) = 0,
  'a signed-in learner cannot see any invitation, not even their own');

select pg_temp.expect_failure(
  $$insert into public.joiner_invitations (token_hash, email, invited_by)
    values ('forged', 'me@example.test', 'aaaa1111-0000-0000-0000-000000000001')$$,
  'nor invite anybody');

reset role;


-- -----------------------------------------------------------------------------
-- Verification expires
-- -----------------------------------------------------------------------------
-- The stamp has to stop being true on a date, or the longer the app runs the
-- more of its content is confidently wrong.

update public.question_versions
set verification_status = 'human_verified', review_due_on = null
where is_current
  and question_id = (select id from public.questions order by slug limit 1);

select pg_temp.expect(
  (select review_due_on is not null and review_due_on > current_date
   from public.question_versions
   where is_current
     and question_id = (select id from public.questions order by slug limit 1)),
  'a sign-off with no end date is given one rather than left open-ended');

-- Losing verification must clear the date. Otherwise a flagged item reads as
-- "verified until March", which is the opposite of what happened to it.
update public.question_versions
set verification_status = 'requires_review', review_flagged = true
where is_current
  and question_id = (select id from public.questions order by slug limit 1);

select pg_temp.expect(
  (select review_due_on is null
   from public.question_versions
   where is_current
     and question_id = (select id from public.questions order by slug limit 1)),
  'an item that loses its verification does not keep the expiry date it had');

-- And a caller cannot sign something off until the next century by naming its
-- own date... it can name one, but only within the application's choices; the
-- database's job here is only to refuse the open-ended case, which it does by
-- filling it in. Confirm a supplied date is honoured, so the reviewer's choice
-- is not quietly overwritten either.
update public.question_versions
set verification_status = 'human_verified', review_due_on = current_date + 180
where is_current
  and question_id = (select id from public.questions order by slug limit 1);

select pg_temp.expect(
  (select review_due_on = current_date + 180
   from public.question_versions
   where is_current
     and question_id = (select id from public.questions order by slug limit 1)),
  'a date the reviewer chose is kept, not replaced by the default');

select pg_temp.expect(
  (select count(*) from information_schema.columns
   where table_schema = 'public'
     and table_name in ('question_versions', 'daily_facts')
     and column_name = 'review_due_on') = 2,
  'both the question versions and the daily facts carry an expiry');

-- -----------------------------------------------------------------------------
-- Avatars
-- -----------------------------------------------------------------------------
-- The one place this schema touches storage.objects rather than a table of its
-- own. Learner A and learner B are the same two fixtures used above; B's photo
-- is seeded here, as the unrestricted role, before A's session ever begins.
insert into storage.objects (bucket_id, name, owner)
values ('avatars', '22222222-2222-2222-2222-222222222222/avatar.png',
        '22222222-2222-2222-2222-222222222222');

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

insert into storage.objects (bucket_id, name, owner)
values ('avatars', '11111111-1111-1111-1111-111111111111/avatar.png', auth.uid());

select pg_temp.expect(
  (select count(*) from storage.objects
   where bucket_id = 'avatars' and name = '11111111-1111-1111-1111-111111111111/avatar.png') = 1,
  'a learner can upload to their own avatar folder');

select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('avatars', '22222222-2222-2222-2222-222222222222/avatar2.png',
            '11111111-1111-1111-1111-111111111111')$$,
  'a learner cannot upload into another learner''s avatar folder');

-- An UPDATE or DELETE the USING clause hides the target row from is not an
-- error, it is zero rows changed, so the check is that the row survives
-- untouched rather than that the statement throws.
update storage.objects set name = '22222222-2222-2222-2222-222222222222/pwned.png'
where bucket_id = 'avatars' and name = '22222222-2222-2222-2222-222222222222/avatar.png';

select pg_temp.expect(
  (select count(*) from storage.objects
   where bucket_id = 'avatars' and name = '22222222-2222-2222-2222-222222222222/avatar.png') = 1,
  'a learner cannot rewrite another learner''s avatar object');

delete from storage.objects
where bucket_id = 'avatars' and name = '22222222-2222-2222-2222-222222222222/avatar.png';

select pg_temp.expect(
  (select count(*) from storage.objects
   where bucket_id = 'avatars' and name = '22222222-2222-2222-2222-222222222222/avatar.png') = 1,
  'a learner cannot delete another learner''s avatar object');

delete from storage.objects
where bucket_id = 'avatars' and name = '11111111-1111-1111-1111-111111111111/avatar.png';

select pg_temp.expect(
  (select count(*) from storage.objects
   where bucket_id = 'avatars' and name = '11111111-1111-1111-1111-111111111111/avatar.png') = 0,
  'a learner can delete their own avatar object');

reset role;

set local role anon;

select pg_temp.expect(
  (select count(*) from storage.objects where bucket_id = 'avatars') = 1,
  'a signed-out visitor can still read from the avatars bucket');

reset role;

-- -----------------------------------------------------------------------------
-- Certification register
-- -----------------------------------------------------------------------------
-- A coach's own trainees, on their own real cases: reachable by a coach or
-- administrator only. The coach fixture above (44444444...) already has
-- is_coach set; learner-a (11111111...) is a plain learner with neither flag.
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';

insert into public.certification_trainees (id, full_name, firm_name, created_by)
values ('aaaa2222-0000-0000-0000-000000000001', 'Test Trainee', 'Test Firm',
        '44444444-4444-4444-4444-444444444444');

insert into public.certification_entries (id, trainee_id, box_number, case_no, created_by)
values ('aaaa2222-0000-0000-0000-000000000002', 'aaaa2222-0000-0000-0000-000000000001',
        1, 'Case 1/2026', '44444444-4444-4444-4444-444444444444');

select pg_temp.expect(
  (select count(*) from public.certification_trainees
   where id = 'aaaa2222-0000-0000-0000-000000000001') = 1,
  'a coach can add a trainee to the certification register');

select pg_temp.expect(
  (select count(*) from public.certification_entries
   where id = 'aaaa2222-0000-0000-0000-000000000002') = 1,
  'a coach can log a certification entry against a trainee');

-- A mis-graded entry is corrected in place, unlike the append-only firm
-- records: this is a coach grading their own trainee's own work, not a
-- decision about a third party's rights.
update public.certification_entries set grade = 'l3_independent'
where id = 'aaaa2222-0000-0000-0000-000000000002';

select pg_temp.expect(
  (select grade::text from public.certification_entries
   where id = 'aaaa2222-0000-0000-0000-000000000002') = 'l3_independent',
  'a coach can correct a certification entry they logged');

select pg_temp.expect_failure(
  $$insert into public.certification_entries (trainee_id, box_number, case_no)
    values ('aaaa2222-0000-0000-0000-000000000001', 16, 'Case 2/2026')$$,
  'a box number outside 1 to 15 is rejected');

reset role;

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select pg_temp.expect(
  (select count(*) from public.certification_trainees) = 0,
  'a learner cannot see any trainee on the certification register');

select pg_temp.expect_failure(
  $$insert into public.certification_trainees (full_name, firm_name)
    values ('Sneaky', 'Nobody''s Firm')$$,
  'a learner cannot add themselves to the certification register');

reset role;


-- -----------------------------------------------------------------------------
-- Doors the app never uses (0022)
-- -----------------------------------------------------------------------------
-- The promise being defended: a learner's training record, a mark on their
-- work and the words of a policy they acknowledged are written by the server
-- or by the right person, never by whoever holds a sign-in token and calls
-- the API directly.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

select pg_temp.expect_failure(
  $$insert into public.user_question_attempts
      (user_id, question_id, question_version_id, selected_option_ids, is_correct)
    values ('11111111-1111-1111-1111-111111111111',
            'cccccccc-0000-0000-0000-000000000001',
            'dddddddd-0000-0000-0000-000000000001', array['a'], true)$$,
  'a learner cannot record their own answer as correct');

select pg_temp.expect_failure(
  $$insert into public.training_sessions (user_id, kind, planned_question_count)
    values ('11111111-1111-1111-1111-111111111111', 'daily', 1)$$,
  'a learner cannot make their own training session');

select pg_temp.expect_failure(
  $$insert into public.user_concept_mastery (user_id, concept_id, mastery, attempts)
    values ('11111111-1111-1111-1111-111111111111',
            'bbbbbbbb-0000-0000-0000-000000000001', 1, 50)$$,
  'a learner cannot set their own mastery');

update public.user_streaks set current_streak = 365
where user_id = '11111111-1111-1111-1111-111111111111';
reset role;
select pg_temp.expect(
  (select current_streak from public.user_streaks
   where user_id = '11111111-1111-1111-1111-111111111111') < 365,
  'a learner cannot give themselves a streak');

select pg_temp.expect_failure(
  $$update public.firm_module_versions set body = 'Something nobody acknowledged'
    where id = 'bbbb2222-0000-0000-0000-000000000011'$$,
  'the words of a policy version cannot change, even for the database owner');

update public.firm_module_versions set is_current = is_current
where id = 'bbbb2222-0000-0000-0000-000000000011';
select pg_temp.expect(true, 'a policy version can still be marked current or superseded');

select pg_temp.expect_failure(
  $$update public.onboarding_decisions set outstanding_count = 0$$,
  'a supervisor decision cannot be edited, even with the service role');

-- A submission arrives unmarked, whatever the request said.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';

insert into public.work_submissions
  (id, post_id, user_id, file_path, declared_clean, verdict, feedback, marked_by, marked_at)
values ('bbbb0002-0000-0000-0000-000000000099', 'bbbb0001-0000-0000-0000-000000000001',
        'aaaa1111-0000-0000-0000-000000000006',
        'submissions/aaaa1111-0000-0000-0000-000000000006/bbbb0001-0000-0000-0000-000000000001/9.pdf',
        true, 'good', 'Excellent, signed the coach', '44444444-4444-4444-4444-444444444444', now());

select pg_temp.expect_failure(
  $$insert into public.work_submissions (post_id, user_id, file_path, declared_clean)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000006',
            'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000001/1.pdf',
            true)$$,
  'a submission cannot name a file in somebody else''s folder');
reset role;

select pg_temp.expect(
  (select verdict is null and feedback = '' and marked_by is null and marked_at is null
   from public.work_submissions where id = 'bbbb0002-0000-0000-0000-000000000099'),
  'work cannot be handed in already marked');

-- A mark carries the name of whoever made it.
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
update public.work_submissions
set verdict = 'good', feedback = 'Well done', marked_by = '33333333-3333-3333-3333-333333333333'
where id = 'bbbb0002-0000-0000-0000-000000000099';
update public.work_submissions
set marked_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'bbbb0002-0000-0000-0000-000000000099';
reset role;

select pg_temp.expect(
  (select marked_by = '44444444-4444-4444-4444-444444444444'
          and marked_at > now() - interval '1 minute'
   from public.work_submissions where id = 'bbbb0002-0000-0000-0000-000000000099'),
  'a mark is in the name of the coach who made it, dated when they made it');

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$insert into public.profiles (id, is_admin) values ('22222222-2222-2222-2222-222222222222', true)
    on conflict do nothing$$,
  'nobody can make their own profile with administrator rights');
reset role;

set local role anon;
select pg_temp.expect_failure(
  $$select * from public.work_claim_counts$$,
  'the count of names on work is not readable without signing in');
reset role;


select pg_temp.expect_failure(
  $$insert into public.question_versions
      (question_id, version, question_type, stem, options, correct_option_ids,
       explanation, difficulty, jurisdiction, is_current, created_by, verified_by,
       verification_status)
    select question_id, 99, question_type, stem, options, correct_option_ids,
           explanation, difficulty, jurisdiction, false,
           '33333333-3333-3333-3333-333333333333', '33333333-3333-3333-3333-333333333333',
           'human_verified'
    from public.question_versions where id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'nobody can be recorded as signing off a version they wrote');


-- -----------------------------------------------------------------------------
-- Trainees are confirmed by the firm (0023)
-- -----------------------------------------------------------------------------
-- The promise: saying you are a trainee does not open the firm's trainee
-- work. A coach or administrator confirming it does, and nobody confirms
-- themselves.
insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa1111-0000-0000-0000-000000000010', 'selfsigned@test',
        '{"track":"litigation_trainee"}'::jsonb);

insert into public.work_posts (id, kind, title, max_claims, trainees_only, country, published, posted_by)
values ('bbbb0001-0000-0000-0000-000000000010', 'task', 'For trainees only', null, true, 'MY', true,
        '44444444-4444-4444-4444-444444444444');

select pg_temp.expect(
  (select trainee_approved_at is null from public.profiles
   where id = 'aaaa1111-0000-0000-0000-000000000010'),
  'a trainee who signed themselves up starts unconfirmed');

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000010';

select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000010') = 0,
  'an unconfirmed trainee does not see work posted for trainees');

select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000002') = 1,
  'an unconfirmed trainee still sees work posted for everyone in their country');

select pg_temp.expect_failure(
  $$insert into public.work_claims (post_id, user_id)
    values ('bbbb0001-0000-0000-0000-000000000010', 'aaaa1111-0000-0000-0000-000000000010')$$,
  'an unconfirmed trainee cannot take a place on trainee work');

update public.profiles set trainee_approved_at = now(),
  trainee_approved_by = 'aaaa1111-0000-0000-0000-000000000010'
where id = 'aaaa1111-0000-0000-0000-000000000010';
reset role;

select pg_temp.expect(
  (select trainee_approved_at is null from public.profiles
   where id = 'aaaa1111-0000-0000-0000-000000000010'),
  'nobody can confirm themselves as a trainee');

update public.profiles set trainee_approved_at = now(),
  trainee_approved_by = '44444444-4444-4444-4444-444444444444'
where id = 'aaaa1111-0000-0000-0000-000000000010';

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000010';
select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000010') = 1,
  'once the firm confirms them, a trainee sees the trainee work');

update public.profiles set track = 'general'
where id = 'aaaa1111-0000-0000-0000-000000000010';
update public.profiles set track = 'litigation_trainee'
where id = 'aaaa1111-0000-0000-0000-000000000010';
reset role;

select pg_temp.expect(
  (select trainee_approved_at is null from public.profiles
   where id = 'aaaa1111-0000-0000-0000-000000000010'),
  'leaving the programme and saying you are back on it needs confirming again');


-- -----------------------------------------------------------------------------
-- What the second audit found (0024)
-- -----------------------------------------------------------------------------
-- A hand-in path cannot climb out of its folder.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';
select pg_temp.expect_failure(
  $$insert into public.work_submissions (post_id, user_id, file_path, declared_clean)
    values ('bbbb0001-0000-0000-0000-000000000001', 'aaaa1111-0000-0000-0000-000000000006',
            'submissions/aaaa1111-0000-0000-0000-000000000006/bbbb0001-0000-0000-0000-000000000001/../../../posts/x/1.pdf',
            true)$$,
  'a hand-in path cannot climb out of its folder');

-- Nobody changes the email staff know them by.
update public.profiles set email = 'partner@firm.test'
where id = 'aaaa1111-0000-0000-0000-000000000006';
reset role;
select pg_temp.expect(
  (select email from public.profiles where id = 'aaaa1111-0000-0000-0000-000000000006')
    is distinct from 'partner@firm.test',
  'a learner cannot change the email address staff identify them by');

-- A published session keeps the name and date it was published under.
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
insert into public.coach_sessions (id, title, url, published, published_by)
values ('dddd4444-0000-0000-0000-000000000001', 'Morning', 'https://www.youtube.com/watch?v=aqz-KE-bpKQ', true,
        '33333333-3333-3333-3333-333333333333');
update public.coach_sessions
set published_by = '33333333-3333-3333-3333-333333333333',
    published_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'dddd4444-0000-0000-0000-000000000001';
reset role;
select pg_temp.expect(
  (select published_by = '44444444-4444-4444-4444-444444444444'
          and published_at > now() - interval '1 minute'
   from public.coach_sessions where id = 'dddd4444-0000-0000-0000-000000000001'),
  'a published session carries the coach who published it and when, whatever is sent later');

-- An acknowledgement is of the policy in force.
insert into public.firm_module_versions (id, firm_module_id, version, body, is_current)
values ('bbbb2222-0000-0000-0000-000000000019',
        'bbbb2222-0000-0000-0000-000000000001', 19, 'An old wording.', false);
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$insert into public.firm_module_acknowledgements (user_id, firm_module_version_id)
    values ('22222222-2222-2222-2222-222222222222', 'bbbb2222-0000-0000-0000-000000000019')$$,
  'nobody can acknowledge a version of a policy that is not the one in force');

-- An administrator cannot confirm or clear themselves.
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect_failure(
  $$insert into public.firm_step_confirmations (user_id, step_id, confirmed_by)
    values ('33333333-3333-3333-3333-333333333333', 'cccc3333-0000-0000-0000-000000000001',
            '33333333-3333-3333-3333-333333333333')$$,
  'an administrator cannot confirm their own checklist item');
select pg_temp.expect_failure(
  $$insert into public.onboarding_decisions (user_id, decision, decided_by)
    values ('33333333-3333-3333-3333-333333333333', 'cleared',
            '33333333-3333-3333-3333-333333333333')$$,
  'an administrator cannot clear themselves to begin');
reset role;

-- Somebody moved off the programme loses trainee work they had taken.
update public.profiles set track = 'general'
where id = 'aaaa1111-0000-0000-0000-000000000006';
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000006';
select pg_temp.expect(
  (select count(*) from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000001') = 0,
  'somebody moved off the programme no longer sees trainee work they had taken');
reset role;

-- A sign-off on your own writing cannot exist, and the rule is checked.
select pg_temp.expect(
  (select convalidated from pg_constraint where conname = 'question_versions_not_self_verified')
  and (select convalidated from pg_constraint where conname = 'daily_facts_not_self_verified'),
  'the no-self-sign-off rule has been checked against every existing row');


-- -----------------------------------------------------------------------------
-- The weekly leaderboard (0025)
-- -----------------------------------------------------------------------------
-- The promise: nothing shows until the firm turns it on; then first names and
-- numbers, nobody who opted out, no staff, and never to somebody signed out.
insert into public.xp_events (user_id, kind, amount) values
  ('11111111-1111-1111-1111-111111111111', 'correct_answer', 50),
  ('22222222-2222-2222-2222-222222222222', 'correct_answer', 30),
  ('33333333-3333-3333-3333-333333333333', 'correct_answer', 999),
  ('44444444-4444-4444-4444-444444444444', 'correct_answer', 999);
update public.profiles set display_name = 'Amira Binti Hassan'
where id = '11111111-1111-1111-1111-111111111111';

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select count(*) from public.weekly_leaderboard()) = 0,
  'the leaderboard shows nothing while the firm has it off');

update public.firm_settings set leaderboard_enabled = true where id;
reset role;
select pg_temp.expect(
  (select leaderboard_enabled from public.firm_settings where id) = false,
  'a learner cannot switch the leaderboard on');

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
update public.firm_settings set leaderboard_enabled = true where id;
reset role;
select pg_temp.expect(
  (select leaderboard_enabled and updated_by = '33333333-3333-3333-3333-333333333333'
   from public.firm_settings where id),
  'an administrator switches the leaderboard on, and the record says who');

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
-- Learner B's display name is the local part of their email, which is what
-- sign-up fills in when nobody types a name. That is not a first name.
select pg_temp.expect(
  (select string_agg(first_name || ':' || xp || ':' || is_me::text, ',' order by place)
   from public.weekly_leaderboard()) = 'Amira:50:false,Someone:30:true',
  'the leaderboard is first names and numbers, staff left out, the reader marked');
select pg_temp.expect(
  not exists (select 1 from public.weekly_leaderboard() where first_name like '%@%' or first_name = 'learner-b'),
  'an email, or a name that is really an email, never reaches the leaderboard');
select pg_temp.expect_failure(
  $$select updated_by from public.firm_settings$$,
  'a learner cannot read who switched the leaderboard on');

update public.profiles set leaderboard_opt_out = true
where id = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect(
  (select count(*) from public.weekly_leaderboard() where is_me) = 0,
  'somebody who opts out is off the leaderboard, for themselves too');
reset role;

set local role anon;
select pg_temp.expect_failure(
  $$select * from public.weekly_leaderboard()$$,
  'the leaderboard is not readable signed out');
reset role;


-- -----------------------------------------------------------------------------
-- Trainee-only videos, and comments on the work board (0026)
-- -----------------------------------------------------------------------------
-- The promise: a video marked for trainees reaches confirmed trainees and
-- staff and nobody else. Everybody who can see a post sees who is on it, by
-- first name, and can comment under it as themselves; nobody else can, and
-- nobody edits or deletes a comment.
set local request.jwt.claim.sub = '';
insert into auth.users (id, email, raw_user_meta_data)
values
  ('cccc0026-0000-0000-0000-000000000001', 'wei@example.test',
   '{"country":"MY","track":"litigation_trainee","display_name":"Wei Ling Tan"}'::jsonb),
  ('cccc0026-0000-0000-0000-000000000002', 'hafiz@example.test',
   '{"country":"MY","display_name":"Hafiz Rahman"}'::jsonb),
  ('cccc0026-0000-0000-0000-000000000003', 'pending@example.test',
   '{"country":"MY","track":"litigation_trainee","display_name":"pending"}'::jsonb),
  ('cccc0026-0000-0000-0000-000000000004', 'sam@example.test',
   '{"country":"AU","display_name":"Sam Jones"}'::jsonb);
update public.profiles set trainee_approved_at = now()
where id = 'cccc0026-0000-0000-0000-000000000001';
update public.profiles set display_name = 'Priya Nair'
where id = '44444444-4444-4444-4444-444444444444';

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
insert into public.coach_sessions (id, title, url, country, published, trainees_only)
values
  ('dddd0026-0000-0000-0000-000000000001', 'Day 1: How a file is organised',
   'https://www.youtube.com/watch?v=aqz-KE-bpKQ', 'MY', true, true),
  ('dddd0026-0000-0000-0000-000000000002', 'For everyone',
   'https://www.youtube.com/watch?v=aqz-KE-bpKQ', 'MY', true, false),
  ('dddd0026-0000-0000-0000-000000000003', 'Day 2, not up yet',
   'https://www.youtube.com/watch?v=aqz-KE-bpKQ', 'MY', false, true);
select pg_temp.expect(
  (select count(*) from public.coach_sessions where id::text like 'dddd0026%') = 3,
  'a coach sees every session, trainee-only and drafts included');

insert into public.work_posts (id, kind, title, max_claims, trainees_only, country, published, posted_by)
values
  ('eeee0026-0000-0000-0000-000000000001', 'task', 'Everyone: summarise a judgment', null, false,
   'MY', true, '44444444-4444-4444-4444-444444444444'),
  ('eeee0026-0000-0000-0000-000000000002', 'task', 'Trainees: chronology', null, true,
   'MY', true, '44444444-4444-4444-4444-444444444444'),
  ('eeee0026-0000-0000-0000-000000000003', 'task', 'Draft, not up yet', null, false,
   'MY', false, '44444444-4444-4444-4444-444444444444');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select count(*) from public.coach_sessions where id::text like 'dddd0026%') = 2,
  'a confirmed trainee sees the trainee-only video and the one for everyone, not the draft');
insert into public.work_claims (post_id, user_id) values
  ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000001'),
  ('eeee0026-0000-0000-0000-000000000002', 'cccc0026-0000-0000-0000-000000000001');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000003';
select pg_temp.expect(
  (select string_agg(title, ',') from public.coach_sessions where id::text like 'dddd0026%') = 'For everyone',
  'saying you are a trainee is not enough to see trainee-only videos; a coach has to confirm you');
insert into public.work_claims (post_id, user_id)
values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000003');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select string_agg(title, ',') from public.coach_sessions where id::text like 'dddd0026%') = 'For everyone',
  'an intern who is not a trainee does not see trainee-only videos');
update public.coach_sessions set trainees_only = false
where id = 'dddd0026-0000-0000-0000-000000000001';
insert into public.work_claims (post_id, user_id)
values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000002');

-- Who is on it: first names, the reader marked, "Someone" for a name that
-- is really the email's local part.
select pg_temp.expect(
  (select string_agg(first_name || ':' || is_me::text, ',' order by first_name)
   from public.work_board_people()
   where post_id = 'eeee0026-0000-0000-0000-000000000001') = 'Hafiz:true,Someone:false,Wei:false',
  'everybody who can see a post sees who is on it, by first name, never an email');
select pg_temp.expect(
  not exists (select 1 from public.work_board_people()
              where post_id = 'eeee0026-0000-0000-0000-000000000002'),
  'nobody sees who is on a post they cannot see');

-- Comments.
insert into public.work_comments (post_id, author_id, body, created_at)
values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000002',
        'Is this the Federal Court one?', timestamptz '2001-01-01 00:00:00+00');
select pg_temp.expect(
  (select created_at > timestamptz '2020-01-01' from public.work_comments
   where body = 'Is this the Federal Court one?'),
  'a comment carries the time it was actually written, not one the request supplied');
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000002', 'cccc0026-0000-0000-0000-000000000002', 'Hello')$$,
  'nobody comments on a post they cannot see');
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000001', 'Not me')$$,
  'nobody comments under somebody else''s name');
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000003', 'cccc0026-0000-0000-0000-000000000002', 'Early')$$,
  'a learner cannot comment on a post that is not up yet');
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000002', '   ')$$,
  'an empty comment is refused');
-- Since 0045 the table rights are withdrawn as well, so both are refused
-- outright rather than matching no row.
select pg_temp.expect_failure(
  $$update public.work_comments set body = 'Something else'
    where body = 'Is this the Federal Court one?'$$,
  'a comment cannot be edited, even by the person who wrote it');
select pg_temp.expect_failure(
  $$delete from public.work_comments where body = 'Is this the Federal Court one?'$$,
  'nor deleted');
select pg_temp.expect(
  (select count(*) from public.work_comments where body = 'Is this the Federal Court one?') = 1,
  'a comment is not edited or deleted afterwards, even by the person who wrote it');
select pg_temp.expect(
  (select count(*) from public.work_post_comments('eeee0026-0000-0000-0000-000000000002')) = 0,
  'the comments under a post nobody showed you come back empty');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000003';
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000002', 'cccc0026-0000-0000-0000-000000000003', 'Me too')$$,
  'an unconfirmed trainee cannot comment on trainee-only work');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000004';
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000004', 'G''day')$$,
  'a learner in the other country cannot comment on a Malaysian post');
select pg_temp.expect(
  not exists (select 1 from public.work_board_people()
              where post_id = 'eeee0026-0000-0000-0000-000000000001')
  and not exists (select 1 from public.work_comments
                  where post_id = 'eeee0026-0000-0000-0000-000000000001'),
  'a learner in the other country sees neither the names nor the comments');

set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
insert into public.work_comments (post_id, author_id, body) values
  ('eeee0026-0000-0000-0000-000000000001', '44444444-4444-4444-4444-444444444444', 'Yes, that one.'),
  ('eeee0026-0000-0000-0000-000000000003', '44444444-4444-4444-4444-444444444444', 'Note to self');
select pg_temp.expect(
  (select count(*) from public.work_comments where post_id = 'eeee0026-0000-0000-0000-000000000003') = 1,
  'a coach can leave a note on a draft before it goes up');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000001';
insert into public.work_comments (post_id, author_id, body)
values ('eeee0026-0000-0000-0000-000000000002', 'cccc0026-0000-0000-0000-000000000001', 'Done mine.');
select pg_temp.expect(
  (select string_agg(first_name || ':' || is_me::text || ':' || is_staff::text, ',' order by first_name)
   from public.work_post_comments('eeee0026-0000-0000-0000-000000000001'))
    = 'Hafiz:false:false,Priya:false:true',
  'everybody who can see a post reads its comments, with first names and the lawyer marked');
select pg_temp.expect(
  (select count(*) from public.work_post_comments('eeee0026-0000-0000-0000-000000000003')) = 0,
  'a staff note on a draft is not shown to learners');
reset role;

select pg_temp.expect(
  (select trainees_only from public.coach_sessions where id = 'dddd0026-0000-0000-0000-000000000001'),
  'a learner cannot take the trainees-only mark off a video');


-- -----------------------------------------------------------------------------
-- Matters (0027)
-- -----------------------------------------------------------------------------
-- The promise: a matter reaches learners only once somebody other than its
-- writer has signed it off; changing it takes it down; the lawyer's approach
-- is hidden until the learner has handed in their own; what was handed in
-- is frozen, and marking adds a verdict and nothing else.
set local request.jwt.claim.sub = '';
insert into public.matters (id, slug, number, title, country, area, brief, model_answer, created_by)
values
  ('ffff0027-0000-0000-0000-000000000001', 'test-statutory-demand', 4, 'Shareholder dispute', 'MY',
   'Company', 'Your client has received a statutory demand and wants to know what to do next.',
   'MODEL ANSWER TEXT', '33333333-3333-3333-3333-333333333333'),
  ('ffff0027-0000-0000-0000-000000000002', 'test-au-matter', 1, 'An Australian matter', 'AU',
   'Procedure', 'An Australian client needs advice about a default judgment entered against it.',
   'AU MODEL', '33333333-3333-3333-3333-333333333333');

select pg_temp.expect_failure(
  $$update public.matters set published = true where slug = 'test-statutory-demand'$$,
  'a matter cannot be published before it is signed off');
select pg_temp.expect_failure(
  $$update public.matters set verified_by = '33333333-3333-3333-3333-333333333333'
    where slug = 'test-statutory-demand'$$,
  'nobody signs off a matter they wrote');
update public.matters set verified_by = '44444444-4444-4444-4444-444444444444'
where slug in ('test-statutory-demand', 'test-au-matter');
update public.matters set published = true
where slug in ('test-statutory-demand', 'test-au-matter');
select pg_temp.expect(
  (select verified_at is not null and published_at is not null from public.matters
   where slug = 'test-statutory-demand'),
  'a coach signs a matter off, and it goes up with both dates stamped');

set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select string_agg(slug, ',') from public.matters) = 'test-statutory-demand',
  'a learner sees published matters for their own country only');
select pg_temp.expect_failure(
  $$select model_answer from public.matters$$,
  'a learner cannot read the lawyer''s approach from the table');

insert into public.matter_attempts (id, matter_id, user_id, deadline_at, snapshot)
values ('aaaa0027-0000-0000-0000-000000000001', 'ffff0027-0000-0000-0000-000000000001',
        'cccc0026-0000-0000-0000-000000000002', timestamptz '2100-01-01 00:00:00+00',
        '{"title":"forged"}'::jsonb);
select pg_temp.expect(
  (select deadline_at = started_at + interval '45 minutes'
      and snapshot ->> 'title' = 'Shareholder dispute'
      and not (snapshot ? 'model_answer')
   from public.matter_attempts where id = 'aaaa0027-0000-0000-0000-000000000001'),
  'starting a matter stamps the clock and a copy of the matter, without the lawyer''s approach');
select pg_temp.expect(
  (select count(*) from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001')) = 0,
  'the lawyer''s approach is not given before the learner hands in');
select pg_temp.expect_failure(
  $$insert into public.matter_attempts (matter_id, user_id)
    values ('ffff0027-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000002')$$,
  'one open attempt per person per matter');
select pg_temp.expect_failure(
  $$update public.matter_attempts set followup_questions = '["Easy one?"]'::jsonb
    where id = 'aaaa0027-0000-0000-0000-000000000001'$$,
  'a learner cannot write their own follow-up questions');
select pg_temp.expect_failure(
  $$update public.matter_attempts set verdict = 'good'
    where id = 'aaaa0027-0000-0000-0000-000000000001'$$,
  'a learner cannot mark their own attempt');
-- The server asks the follow-up questions; since 0040 a hand-in needs them
-- answered.
reset role;
update public.matter_attempts set followup_questions = '["What happens next?"]'::jsonb
where id = 'aaaa0027-0000-0000-0000-000000000001';
set local role authenticated;
update public.matter_attempts
set draft_answer = 'My advice is to apply to set the demand aside.',
    procedure_answer = 'Set aside the statutory demand.',
    followup_answers = '["The creditor may petition."]'::jsonb
where id = 'aaaa0027-0000-0000-0000-000000000001';
insert into storage.objects (bucket_id, name, owner)
values ('matter-recordings',
        'cccc0026-0000-0000-0000-000000000002/aaaa0027-0000-0000-0000-000000000001/1.webm', auth.uid());
select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('matter-recordings',
            'cccc0026-0000-0000-0000-000000000001/aaaa0027-0000-0000-0000-000000000001/1.webm', auth.uid())$$,
  'a learner cannot put a recording in somebody else''s folder');
update public.matter_attempts set submitted_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'aaaa0027-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select submitted_at > timestamptz '2020-01-01' and submitted_late = false
   from public.matter_attempts where id = 'aaaa0027-0000-0000-0000-000000000001'),
  'handing in stamps its own time, and whether it was late');
select pg_temp.expect(
  (select model_answer from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001'))
    = 'MODEL ANSWER TEXT',
  'once handed in, the learner sees the lawyer''s approach');
update public.matter_attempts set draft_answer = 'Changed my mind'
where id = 'aaaa0027-0000-0000-0000-000000000001';

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000004';
select pg_temp.expect_failure(
  $$insert into public.matter_attempts (matter_id, user_id)
    values ('ffff0027-0000-0000-0000-000000000001', 'cccc0026-0000-0000-0000-000000000004')$$,
  'a learner cannot start a matter from the other country');
select pg_temp.expect(
  (select count(*) from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001')) = 0
  and (select count(*) from public.matter_attempts) = 0,
  'nobody else sees an attempt or its lawyer''s approach');
select pg_temp.expect_failure(
  $$insert into public.certificates (user_id, country, matters)
    values ('cccc0026-0000-0000-0000-000000000004', 'AU', 5)$$,
  'a learner cannot issue themselves a certificate');
reset role;

select pg_temp.expect(
  (select draft_answer from public.matter_attempts where id = 'aaaa0027-0000-0000-0000-000000000001')
    = 'My advice is to apply to set the demand aside.',
  'a learner cannot change an attempt after handing it in');
select pg_temp.expect_failure(
  $$update public.matter_attempts set draft_answer = 'Rewritten by somebody else'
    where id = 'aaaa0027-0000-0000-0000-000000000001'$$,
  'nobody, not even the server, rewrites what was handed in');

update public.matter_attempts
set verdict = 'good', feedback = 'Right procedure, well explained.',
    marked_by = '44444444-4444-4444-4444-444444444444'
where id = 'aaaa0027-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select marked_at is not null from public.matter_attempts
   where id = 'aaaa0027-0000-0000-0000-000000000001'),
  'a coach marks a handed-in attempt, and the time is stamped');

insert into public.matter_attempts (id, matter_id, user_id)
values ('aaaa0027-0000-0000-0000-000000000002', 'ffff0027-0000-0000-0000-000000000001',
        'cccc0026-0000-0000-0000-000000000002');
select pg_temp.expect_failure(
  $$update public.matter_attempts set verdict = 'good'
    where id = 'aaaa0027-0000-0000-0000-000000000002'$$,
  'an attempt that has not been handed in cannot be marked');

update public.matters set brief = 'Your client has received a statutory demand, and now a winding-up petition too.'
where slug = 'test-statutory-demand';
select pg_temp.expect(
  (select verified_by is null and not published from public.matters where slug = 'test-statutory-demand'),
  'changing what a matter says clears its sign-off and takes it down');
select pg_temp.expect(
  (select snapshot ->> 'brief' like '%wants to know what to do next.' from public.matter_attempts
   where id = 'aaaa0027-0000-0000-0000-000000000001'),
  'an attempt keeps the matter as it was when it was started');

update public.matters set verified_by = '44444444-4444-4444-4444-444444444444', published = true
where slug = 'test-au-matter';
update public.matters set review_flagged = true, review_note = 'Wrong court.'
where slug = 'test-au-matter';
select pg_temp.expect(
  (select not published from public.matters where slug = 'test-au-matter'),
  'flagging a matter takes it down');

insert into public.certificates (user_id, country, matters, issued_at)
values ('cccc0026-0000-0000-0000-000000000002', 'MY', 5, timestamptz '2001-01-01 00:00:00+00');
select pg_temp.expect(
  (select issued_at > timestamptz '2020-01-01' from public.certificates
   where user_id = 'cccc0026-0000-0000-0000-000000000002'),
  'a certificate carries the day it was actually issued');
select pg_temp.expect_failure(
  $$insert into public.certificates (user_id, country, matters)
    values ('cccc0026-0000-0000-0000-000000000002', 'MY', 5)$$,
  'a certificate is issued once');

set local role anon;
select pg_temp.expect_failure(
  $$select * from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001')$$,
  'the lawyer''s approach is not readable signed out');
reset role;

set local role anon;
select pg_temp.expect_failure(
  $$select * from public.work_post_comments('eeee0026-0000-0000-0000-000000000001')$$,
  'comments are not readable signed out');
select pg_temp.expect_failure(
  $$select * from public.work_board_people()$$,
  'who is on a post is not readable signed out');
reset role;



-- -----------------------------------------------------------------------------
-- Work that arrives by email (0029)
-- -----------------------------------------------------------------------------
-- The promise: an email makes one draft however many times it is delivered,
-- and the draft is not published by arriving.
reset role;
set local request.jwt.claim.sub = '';
insert into public.work_posts (id, kind, title, country, posted_by, source, inbound_message_id, inbound_from, inbound_verified)
values ('eeee0029-0000-0000-0000-000000000001', 'task', 'From email', 'MY',
        '44444444-4444-4444-4444-444444444444', 'email', 'msg-1', 'coach@example.test', true);
select pg_temp.expect(
  (select not published and source = 'email' from public.work_posts
   where id = 'eeee0029-0000-0000-0000-000000000001'),
  'a post made from an email starts as an unpublished draft');
select pg_temp.expect_failure(
  $$insert into public.work_posts (kind, title, country, source, inbound_message_id)
    values ('task', 'Same email again', 'MY', 'email', 'msg-1')$$,
  'the same email delivered twice makes one draft');
select pg_temp.expect_failure(
  $$insert into public.work_posts (kind, title, country, source) values ('task', 'Odd', 'MY', 'fax')$$,
  'a post says where it came from, from a known list');
select pg_temp.expect(
  (select source = 'form' from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000001'),
  'posts written in the form are marked as such');

-- -----------------------------------------------------------------------------
-- Who pays (0030)
-- -----------------------------------------------------------------------------
-- The promise: nobody marks themselves as paid or as with a firm. Codes are
-- not listable by learners, a request is only ever written by the server, a
-- decision is somebody else's, and a new code starts a new request.
reset role;
set local request.jwt.claim.sub = '';
insert into public.access_codes (id, code, label)
values ('acce0030-0000-0000-0000-000000000001', 'TEST-FIRM', 'Test Firm'),
       ('acce0030-0000-0000-0000-000000000002', 'OTHER-FIRM', 'Other Firm');
select pg_temp.expect_failure(
  $$insert into public.access_codes (code, label) values ('lower case', 'Bad')$$,
  'a code is capitals, digits and hyphens only');
insert into public.access_grants (user_id, code_id)
values ('11111111-1111-1111-1111-111111111111', 'acce0030-0000-0000-0000-000000000001'),
       ('22222222-2222-2222-2222-222222222222', 'acce0030-0000-0000-0000-000000000001');
insert into public.subscriptions (user_id, stripe_customer_id, status)
values ('22222222-2222-2222-2222-222222222222', 'cus_test_b', 'active');

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select count(*) = 0 from public.access_codes),
  'a learner cannot list the codes');
select pg_temp.expect(
  (select count(*) = 1 from public.access_grants),
  'a learner sees their own request and nobody else''s');
select pg_temp.expect_failure(
  $$insert into public.access_grants (user_id, code_id)
    values ('22222222-2222-2222-2222-222222222222', 'acce0030-0000-0000-0000-000000000001')$$,
  'a learner cannot write a request');
update public.access_grants set decision = 'confirmed'
where user_id = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select decision is null from public.access_grants
   where user_id = '11111111-1111-1111-1111-111111111111'),
  'a learner cannot confirm themselves');
select pg_temp.expect(
  (select count(*) = 0 from public.subscriptions),
  'a learner cannot see somebody else''s payment');
select pg_temp.expect_failure(
  $$insert into public.subscriptions (user_id, status)
    values ('11111111-1111-1111-1111-111111111111', 'active')$$,
  'a learner cannot record a payment for themselves');

set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect(
  (select count(*) = 1 from public.subscriptions),
  'a learner sees their own payment');
update public.subscriptions set current_period_end = now() + interval '10 years';
select pg_temp.expect(
  (select current_period_end is null from public.subscriptions),
  'a learner cannot extend their own payment');

set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  (select count(*) = 2 from public.access_grants),
  'a coach sees who is waiting to be confirmed');
select pg_temp.expect(
  (select count(*) = 0 from public.access_codes),
  'a coach does not see the codes, which are an administrator''s');

reset role;
set local request.jwt.claim.sub = '';
select pg_temp.expect_failure(
  $$update public.access_grants set decision = 'confirmed',
      decided_by = '11111111-1111-1111-1111-111111111111'
    where user_id = '11111111-1111-1111-1111-111111111111'$$,
  'nobody confirms their own access');
update public.access_grants set decision = 'confirmed',
  decided_by = '44444444-4444-4444-4444-444444444444',
  decided_at = timestamptz '2001-01-01 00:00:00+00'
where user_id = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select decided_at > timestamptz '2020-01-01' from public.access_grants
   where user_id = '11111111-1111-1111-1111-111111111111'),
  'a confirmation carries the day it was actually made');
update public.access_grants set code_id = 'acce0030-0000-0000-0000-000000000002'
where user_id = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select decision is null and decided_by is null from public.access_grants
   where user_id = '11111111-1111-1111-1111-111111111111'),
  'a different code is a new request, not the old confirmation');
select pg_temp.expect_failure(
  $$delete from public.access_codes where id = 'acce0030-0000-0000-0000-000000000002'$$,
  'a code somebody used cannot be deleted, only turned off');

set local role anon;
select pg_temp.expect(
  (select count(*) = 0 from public.access_grants) and (select count(*) = 0 from public.subscriptions),
  'nothing about access or payment is readable signed out');
reset role;

-- -----------------------------------------------------------------------------
-- The tutor (0031)
-- -----------------------------------------------------------------------------
-- The promise: a learner reads their own conversations and nobody else's;
-- staff read them only through the server, never through the database;
-- nothing is written by a learner directly; a test question is answered
-- once and asked once; and a message, once written, stays as it was said,
-- except that it can be blanked once, with who and when kept. Nothing is
-- deleted except by the account it belongs to going.
reset role;
set local request.jwt.claim.sub = '';
insert into public.tutor_conversations (id, user_id, mode, topic, created_at)
values ('77770031-0000-0000-0000-000000000001', '11111111-1111-1111-1111-111111111111',
        'explain', 'Service of a writ', timestamptz '2001-01-01 00:00:00+00'),
       ('77770031-0000-0000-0000-000000000002', '22222222-2222-2222-2222-222222222222',
        'test', 'Finding the right court', now());
insert into public.tutor_messages (id, conversation_id, role, body, redacted_at, redacted_by)
values ('77770031-0000-0000-0000-0000000000a1', '77770031-0000-0000-0000-000000000001', 'learner',
        'You give the papers to the person.', now(), '44444444-4444-4444-4444-444444444444');
insert into public.tutor_messages (conversation_id, role, body, question_version_id)
values ('77770031-0000-0000-0000-000000000002', 'tutor', 'Question one.',
        'dddddddd-0000-0000-0000-000000000001');
insert into public.tutor_messages (conversation_id, role, body, question_version_id, chosen_option, correct)
values ('77770031-0000-0000-0000-000000000002', 'learner', 'Chose a.',
        'dddddddd-0000-0000-0000-000000000001', 'a', true);
select pg_temp.expect(
  (select created_at > timestamptz '2020-01-01' from public.tutor_conversations
   where id = '77770031-0000-0000-0000-000000000001'),
  'a tutor conversation carries the time it actually started');
select pg_temp.expect(
  (select redacted_at is null and redacted_by is null from public.tutor_messages
   where id = '77770031-0000-0000-0000-0000000000a1'),
  'a tutor message cannot arrive already marked as removed');
select pg_temp.expect_failure(
  $$insert into public.tutor_conversations (user_id, mode, topic)
    values ('11111111-1111-1111-1111-111111111111', 'chat', 'Anything')$$,
  'a tutor conversation is one of the known modes');
select pg_temp.expect_failure(
  $$insert into public.tutor_conversations (user_id, mode, topic, test_length)
    values ('11111111-1111-1111-1111-111111111111', 'test', 'Anything', 9)$$,
  'a test is set at five questions at most');
select pg_temp.expect_failure(
  $$insert into public.tutor_messages (conversation_id, role, body, question_version_id, chosen_option, correct)
    values ('77770031-0000-0000-0000-000000000002', 'learner', 'Chose b.',
            'dddddddd-0000-0000-0000-000000000001', 'b', false)$$,
  'a test question is answered once, however many times the button is pressed');
select pg_temp.expect_failure(
  $$insert into public.tutor_messages (conversation_id, role, body, question_version_id)
    values ('77770031-0000-0000-0000-000000000002', 'tutor', 'Question one again.',
            'dddddddd-0000-0000-0000-000000000001')$$,
  'a test question is asked once');
select pg_temp.expect_failure(
  $$update public.tutor_messages set body = 'Something else entirely.'
    where conversation_id = '77770031-0000-0000-0000-000000000001'$$,
  'a tutor message cannot be rewritten, even by the server');
select pg_temp.expect_failure(
  $$update public.tutor_messages set body = 'Something else entirely.',
      redacted_by = '44444444-4444-4444-4444-444444444444'
    where conversation_id = '77770031-0000-0000-0000-000000000001'$$,
  'removing a message means the fixed words, nothing of anyone''s choosing');
select pg_temp.expect_failure(
  $$update public.tutor_messages set body = '[Removed by an administrator]'
    where conversation_id = '77770031-0000-0000-0000-000000000001'$$,
  'a message is not removed without saying who removed it');
select pg_temp.expect_failure(
  $$update public.tutor_messages set body = '[Removed by an administrator]',
      redacted_by = '44444444-4444-4444-4444-444444444444', correct = false
    where conversation_id = '77770031-0000-0000-0000-000000000002' and role = 'learner'$$,
  'removing a message changes its words and nothing else');
update public.tutor_messages set body = '[Removed by an administrator]',
  redacted_by = '44444444-4444-4444-4444-444444444444',
  redacted_at = timestamptz '2001-01-01 00:00:00+00'
where id = '77770031-0000-0000-0000-0000000000a1';
select pg_temp.expect(
  (select redacted_at > timestamptz '2020-01-01' and body = '[Removed by an administrator]'
   from public.tutor_messages where id = '77770031-0000-0000-0000-0000000000a1'),
  'a removed message keeps when it was removed, by the database''s clock');
select pg_temp.expect_failure(
  $$update public.tutor_messages set body = '[Removed by an administrator]',
      redacted_by = '22222222-2222-2222-2222-222222222222'
    where id = '77770031-0000-0000-0000-0000000000a1'$$,
  'a message is removed once, and who removed it stays on the record');
select pg_temp.expect_failure(
  $$delete from public.tutor_messages where conversation_id = '77770031-0000-0000-0000-000000000002'$$,
  'a tutor message cannot be deleted, even by the server');
select pg_temp.expect_failure(
  $$delete from public.tutor_conversations where id = '77770031-0000-0000-0000-000000000002'$$,
  'a tutor conversation cannot be deleted, even by the server');
select pg_temp.expect_failure(
  $$delete from public.question_versions where id = 'dddddddd-0000-0000-0000-000000000001'$$,
  'a question a tutor asked cannot be deleted from under the conversation');

set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select count(*) = 1 from public.tutor_conversations)
    and (select count(*) = 1 from public.tutor_messages),
  'a learner reads their own tutor conversations and nobody else''s');
select pg_temp.expect_failure(
  $$insert into public.tutor_messages (conversation_id, role, body)
    values ('77770031-0000-0000-0000-000000000001', 'tutor', 'Well done, all correct.')$$,
  'a learner cannot write a tutor message, as themselves or as the tutor');
select pg_temp.expect_failure(
  $$insert into public.tutor_conversations (user_id, mode, topic)
    values ('11111111-1111-1111-1111-111111111111', 'explain', 'Mine')$$,
  'a learner cannot start a conversation except through the server');
update public.tutor_messages set body = '[Removed by an administrator]',
  redacted_by = '11111111-1111-1111-1111-111111111111';
delete from public.tutor_messages;
reset role;
select pg_temp.expect(
  (select count(*) = 3 from public.tutor_messages)
    and (select redacted_by = '44444444-4444-4444-4444-444444444444' from public.tutor_messages
         where id = '77770031-0000-0000-0000-0000000000a1'),
  'a learner cannot delete or blank tutor messages');

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  (select count(*) = 0 from public.tutor_conversations)
    and (select count(*) = 0 from public.tutor_messages),
  'a coach cannot read tutor conversations through the database');

set local role anon;
select pg_temp.expect(
  (select count(*) = 0 from public.tutor_conversations) and (select count(*) = 0 from public.tutor_messages),
  'no tutor conversation is readable signed out');
reset role;

-- An account going takes its conversations with it: the one delete the
-- record allows, because it arrives by cascade.
insert into auth.users (id, email, raw_user_meta_data)
values ('77770031-0000-0000-0000-0000000000ff', 'leaving@example.test', '{}'::jsonb);
insert into public.tutor_conversations (id, user_id, mode, topic)
values ('77770031-0000-0000-0000-0000000000fe', '77770031-0000-0000-0000-0000000000ff',
        'explain', 'Leaving');
insert into public.tutor_messages (conversation_id, role, body)
values ('77770031-0000-0000-0000-0000000000fe', 'learner', 'Something said before leaving.');
delete from auth.users where id = '77770031-0000-0000-0000-0000000000ff';
select pg_temp.expect(
  not exists (select 1 from public.tutor_conversations
              where id = '77770031-0000-0000-0000-0000000000fe')
    and not exists (select 1 from public.tutor_messages
                    where conversation_id = '77770031-0000-0000-0000-0000000000fe'),
  'an account going takes its tutor conversations with it');

-- -----------------------------------------------------------------------------
-- Lesson sign-offs (0032)
-- -----------------------------------------------------------------------------
-- The promise: only a coach or administrator signs a lesson off, the time is
-- the database's, one sign-off per wording, and a sign-off is never changed
-- or removed. Nobody reads or writes them through the database directly.
reset role;
set local request.jwt.claim.sub = '';
insert into public.lesson_signoffs (lesson_slug, content_hash, signed_by, signed_at)
values ('ai-ethics-my-story', repeat('a', 64), '44444444-4444-4444-4444-444444444444',
        timestamptz '2001-01-01 00:00:00+00');
select pg_temp.expect(
  (select signed_at > timestamptz '2020-01-01' from public.lesson_signoffs
   where lesson_slug = 'ai-ethics-my-story'),
  'a lesson sign-off carries the time it was actually given');
select pg_temp.expect_failure(
  $$insert into public.lesson_signoffs (lesson_slug, content_hash, signed_by)
    values ('ai-ethics-my-story', repeat('b', 64), '11111111-1111-1111-1111-111111111111')$$,
  'a learner cannot sign a lesson off, even through the server');
select pg_temp.expect_failure(
  $$insert into public.lesson_signoffs (lesson_slug, content_hash, signed_by)
    values ('ai-ethics-my-story', repeat('a', 64), '44444444-4444-4444-4444-444444444444')$$,
  'one sign-off per wording of a lesson');
select pg_temp.expect_failure(
  $$insert into public.lesson_signoffs (lesson_slug, content_hash, signed_by)
    values ('ai-ethics-my-story', 'not-a-hash', '44444444-4444-4444-4444-444444444444')$$,
  'a sign-off is pinned to a real fingerprint of the wording');
select pg_temp.expect_failure(
  $$update public.lesson_signoffs set content_hash = repeat('c', 64)$$,
  'a lesson sign-off cannot be moved to other wording');
select pg_temp.expect_failure(
  $$delete from public.lesson_signoffs$$,
  'a lesson sign-off cannot be deleted, even by the server');

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  (select count(*) = 0 from public.lesson_signoffs),
  'lesson sign-offs are read through the server, not the database');
select pg_temp.expect_failure(
  $$insert into public.lesson_signoffs (lesson_slug, content_hash, signed_by)
    values ('courts-my-intro', repeat('d', 64), '44444444-4444-4444-4444-444444444444')$$,
  'nobody signs a lesson off from the browser, coaches included');
reset role;

-- -----------------------------------------------------------------------------
-- A cartoon of yourself (0033)
-- -----------------------------------------------------------------------------
-- The promise: a person sets and clears their own cartoon and nobody else's,
-- and what is stored is a short list of plain words, never markup.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
update public.profiles
set avatar_style = '{"skin":"edb98a","hair":"bob","eyes":"happy"}'::jsonb
where id = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select avatar_style->>'hair' = 'bob' from public.profiles
   where id = '11111111-1111-1111-1111-111111111111'),
  'a person can save their own cartoon');
update public.profiles
set avatar_style = '{"hair":"fro"}'::jsonb
where id = '22222222-2222-2222-2222-222222222222';
reset role;
select pg_temp.expect(
  (select avatar_style is null from public.profiles
   where id = '22222222-2222-2222-2222-222222222222'),
  'nobody can set somebody else''s cartoon');
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style = '{"hair":"<svg onload=alert(1)>"}'::jsonb
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a cartoon choice is a plain word, never markup');
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style = '{"hair":{"nested":"bob"}}'::jsonb
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a cartoon choice is a word, not an object');
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style = '["bob"]'::jsonb
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a cartoon is a set of named choices, not a list');
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style =
      (select jsonb_object_agg('k' || g, 'v') from generate_series(1, 200) g)
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a cartoon stays small');
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style = '{"hair":["bob","fro"]}'::jsonb
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'a cartoon choice is one word, not a list of them');
select pg_temp.expect_failure(
  $$update public.profiles set avatar_style = '{"<svg onload=alert(1)>":"bob"}'::jsonb
    where id = '11111111-1111-1111-1111-111111111111'$$,
  'the name of a cartoon part is a plain word too');
update public.profiles set avatar_style = null
where id = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  (select avatar_style is null from public.profiles
   where id = '11111111-1111-1111-1111-111111111111'),
  'a person can take their cartoon away');
reset role;

-- -----------------------------------------------------------------------------
-- How each learner is getting on, counted in the database (0034)
-- -----------------------------------------------------------------------------
-- The promise: the figures on Admin, Trainees are every answer in the
-- window, not the first thousand rows of them, and only the server can ask.
insert into public.concepts (id, domain_id, slug, name)
values ('bbbbbbbb-0000-0000-0000-000000000034',
        'aaaaaaaa-0000-0000-0000-000000000001', 'weak-concept-0034', 'A weak concept');
insert into public.user_question_attempts
  (user_id, question_id, question_version_id, selected_option_ids, is_correct, answered_at)
select '22222222-2222-2222-2222-222222222222',
       'cccccccc-0000-0000-0000-000000000001',
       'dddddddd-0000-0000-0000-000000000001',
       array['a'], g % 3 = 0, now() - interval '1 hour'
from generate_series(1, 1500) g;
insert into public.user_question_attempts
  (user_id, question_id, question_version_id, selected_option_ids, is_correct, answered_at)
values ('22222222-2222-2222-2222-222222222222',
        'cccccccc-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-000000000001',
        array['a'], true, now() - interval '60 days');
insert into public.user_concept_mastery (user_id, concept_id, mastery, attempts)
values ('22222222-2222-2222-2222-222222222222', 'bbbbbbbb-0000-0000-0000-000000000034', 0, 4),
       ('22222222-2222-2222-2222-222222222222', 'bbbbbbbb-0000-0000-0000-000000000001', 80, 4)
on conflict (user_id, concept_id) do update set mastery = excluded.mastery, attempts = excluded.attempts;

set local role service_role;
select pg_temp.expect(
  (select answered = 1500 and right_answers = 500 and weakest = 'A weak concept'
   from public.learner_answer_summary(
     array['22222222-2222-2222-2222-222222222222']::uuid[], now() - interval '30 days')),
  'the trainee figures count every answer in the window, past a thousand');
select pg_temp.expect(
  (select answered = 0 and right_answers = 0 and last_answered is null and weakest is null
   from public.learner_answer_summary(
     array['cccc0034-0000-0000-0000-000000000099']::uuid[], now() - interval '30 days')),
  'somebody with no answers is shown as none, not left out');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$select * from public.learner_answer_summary(
      array['11111111-1111-1111-1111-111111111111']::uuid[], now() - interval '30 days')$$,
  'a learner cannot read anybody''s answer figures through the database');
reset role;
set local role anon;
select pg_temp.expect_failure(
  $$select * from public.learner_answer_summary(
      array['11111111-1111-1111-1111-111111111111']::uuid[], now() - interval '30 days')$$,
  'the answer figures are not readable signed out');
reset role;

-- -----------------------------------------------------------------------------
-- The third audit (0036)
-- -----------------------------------------------------------------------------
-- The promises: a coach edits but never deletes sessions, register entries
-- or work posts; a post's files stay in its own folder; a recording and a
-- photo are the learner's own; area scores count each answer once.
insert into public.coach_sessions (id, title, url, published, published_by)
values ('dddd0036-0000-0000-0000-000000000001', 'Audit session', 'https://www.youtube.com/watch?v=abc', false,
        '44444444-4444-4444-4444-444444444444');
insert into public.certification_trainees (id, full_name, firm_name, created_by)
values ('aaaa0036-0000-0000-0000-000000000001', 'Audit Trainee', 'Test Firm',
        '44444444-4444-4444-4444-444444444444');

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
update public.coach_sessions set title = 'Audit session, edited'
  where id = 'dddd0036-0000-0000-0000-000000000001';
delete from public.coach_sessions where id = 'dddd0036-0000-0000-0000-000000000001';
-- Refused outright since 0051 took the right away; before, RLS found no row.
select pg_temp.expect_failure(
  $$delete from public.certification_trainees where id = 'aaaa0036-0000-0000-0000-000000000001'$$,
  'a coach''s delete of a certification trainee is refused');
delete from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000002';
reset role;
select pg_temp.expect(
  (select title = 'Audit session, edited' from public.coach_sessions
   where id = 'dddd0036-0000-0000-0000-000000000001'),
  'a coach can still edit their session');
select pg_temp.expect(
  (select count(*) = 1 from public.coach_sessions where id = 'dddd0036-0000-0000-0000-000000000001')
  and (select count(*) = 1 from public.certification_trainees where id = 'aaaa0036-0000-0000-0000-000000000001')
  and (select count(*) = 1 from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000002'),
  'a coach cannot delete a session, a register trainee or a work post');

select pg_temp.expect_failure(
  $$update public.work_posts set file_path = 'submissions/cccc0026-0000-0000-0000-000000000002/x.pdf', declared_clean = true
    where id = 'bbbb0001-0000-0000-0000-000000000002'$$,
  'a work post cannot point at a file outside its own folder');
update public.work_posts set file_path = 'posts/bbbb0001-0000-0000-0000-000000000002/a.pdf', declared_clean = true where id = 'bbbb0001-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select file_path = 'posts/bbbb0001-0000-0000-0000-000000000002/a.pdf' from public.work_posts where id = 'bbbb0001-0000-0000-0000-000000000002'),
  'a work post can point at a file in its own folder');

insert into public.matter_attempts (id, matter_id, user_id, deadline_at, snapshot)
values ('aaaa0036-0000-0000-0000-000000000003', 'ffff0027-0000-0000-0000-000000000001',
        '22222222-2222-2222-2222-222222222222', timestamptz '2100-01-01 00:00:00+00', '{}'::jsonb);
select pg_temp.expect_failure(
  $$update public.matter_attempts set recording_path = '11111111-1111-1111-1111-111111111111/x/1.webm', recording_declared_clean = true
    where id = 'aaaa0036-0000-0000-0000-000000000003'$$,
  'a recording cannot point at somebody else''s file');
update public.matter_attempts set recording_path = '22222222-2222-2222-2222-222222222222/aaaa0036-0000-0000-0000-000000000003/1700000000.webm', recording_declared_clean = true where id = 'aaaa0036-0000-0000-0000-000000000003';
select pg_temp.expect(
  (select recording_path = '22222222-2222-2222-2222-222222222222/aaaa0036-0000-0000-0000-000000000003/1700000000.webm' from public.matter_attempts where id = 'aaaa0036-0000-0000-0000-000000000003'),
  'a recording can be the learner''s own, under that attempt');

select pg_temp.expect_failure(
  $$update public.profiles set avatar_url = 'https://tracker.example/pixel.png'
    where id = '22222222-2222-2222-2222-222222222222'$$,
  'a photo cannot be an address on another server');
update public.profiles set avatar_url = 'https://x.supabase.co/storage/v1/object/public/avatars/22222222-2222-2222-2222-222222222222/avatar.png?v=1' where id = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect(
  (select avatar_url = 'https://x.supabase.co/storage/v1/object/public/avatars/22222222-2222-2222-2222-222222222222/avatar.png?v=1' from public.profiles where id = '22222222-2222-2222-2222-222222222222'),
  'a photo can be the learner''s own file');

-- Area scores: one answer, counted once, whatever concepts its question has.
set local role service_role;
select pg_temp.expect(
  (select sum(answered) = (select count(*) from public.user_question_attempts
                           where user_id = '22222222-2222-2222-2222-222222222222')
   from public.area_scores('22222222-2222-2222-2222-222222222222')),
  'area scores count every answer exactly once');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$select * from public.area_scores('11111111-1111-1111-1111-111111111111')$$,
  'a learner cannot read anybody''s area scores through the database');
reset role;

-- The firm administrator (0037) -----------------------------------------------
insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa0037-0000-0000-0000-000000000001', 'firmadmin@example.test', '{}');
update public.profiles set is_firm_admin = true
  where id = 'aaaa0037-0000-0000-0000-000000000001';

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$update public.profiles set is_firm_admin = true
    where id = '22222222-2222-2222-2222-222222222222'$$,
  'a learner cannot make themselves a firm administrator');
select pg_temp.expect(not public.is_firm_admin(), 'a learner is not a firm administrator');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0037-0000-0000-0000-000000000001';
select pg_temp.expect(public.is_coach(), 'a firm administrator is a coach in the database');
select pg_temp.expect(public.is_firm_admin(), 'a firm administrator is a firm administrator');
select pg_temp.expect(not public.is_admin(), 'a firm administrator is not an administrator');
select pg_temp.expect_failure(
  $$update public.profiles set is_admin = true
    where id = 'aaaa0037-0000-0000-0000-000000000001'$$,
  'a firm administrator cannot promote themselves to administrator');
select pg_temp.expect_failure(
  $$update public.profiles set is_coach = true
    where id = 'aaaa0037-0000-0000-0000-000000000001'$$,
  'a firm administrator cannot make themselves a coach');
update public.firm_settings set leaderboard_enabled = false where id;
reset role;
select pg_temp.expect(
  (select not leaderboard_enabled and updated_by = 'aaaa0037-0000-0000-0000-000000000001'
   from public.firm_settings where id),
  'a firm administrator switches the leaderboard, and the record says who');

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect(public.is_firm_admin(), 'an administrator answers as a firm administrator too');
reset role;

-- A firm administrator with XP this week is still not on the leaderboard.
update public.firm_settings set leaderboard_enabled = true where id;
insert into public.xp_events (user_id, amount, kind)
values ('aaaa0037-0000-0000-0000-000000000001', 500, (select (enum_range(null::xp_kind))[1]));
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect(
  not exists (select 1 from public.weekly_leaderboard() where xp = 500),
  'a firm administrator is not on the learners'' leaderboard');
reset role;

-- -----------------------------------------------------------------------------
-- 0038: each country's law reaches only that country's learners
-- -----------------------------------------------------------------------------
-- The app filters by country with the service role, but a learner calling the
-- database directly read both banks through the delivery view, and both
-- countries' daily facts. A Malaysian learner must not be able to read
-- Australian law, or the other way round; staff read both.
insert into auth.users (id, email, raw_user_meta_data)
values ('aaaa0038-0000-0000-0000-000000000001', 'my-0038@example.test', '{"country":"MY"}'::jsonb),
       ('aaaa0038-0000-0000-0000-000000000002', 'au-0038@example.test', '{"country":"AU"}'::jsonb);

insert into public.questions (id, slug, domain_id, status, country)
values ('cccc0038-0000-0000-0000-000000000001', 'au-question-0038',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review', 'AU'),
       ('cccc0038-0000-0000-0000-000000000002', 'my-question-0038',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review', 'MY');
insert into public.question_versions
  (question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status)
values ('cccc0038-0000-0000-0000-000000000001', 1, 'multiple_choice', 'An Australian question?',
        '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]'::jsonb, array['a'], 'Because yes.', 1, 'VIC', 'human_verified'),
       ('cccc0038-0000-0000-0000-000000000002', 1, 'multiple_choice', 'A Malaysian question?',
        '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]'::jsonb, array['a'], 'Because yes.', 1, 'MY_FEDERAL', 'human_verified');
update public.questions set status = 'published'
 where id in ('cccc0038-0000-0000-0000-000000000001', 'cccc0038-0000-0000-0000-000000000002');

insert into public.daily_facts (slug, title, body, jurisdiction, status, country, verification_status)
values ('au-fact-0038', 'An Australian fact.',
        'This one is Australian law, published, and long enough to be a real body of a daily fact.',
        'VIC', 'published', 'AU', 'human_verified'),
       ('my-fact-0038', 'A Malaysian fact.',
        'This one is Malaysian law, published, and long enough to be a real body of a daily fact.',
        'MY_FEDERAL', 'published', 'MY', 'human_verified');

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000001';
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery where country = 'AU'),
  'a Malaysian learner cannot read an Australian question through the delivery view');
select pg_temp.expect(
  exists (select 1 from public.v_question_delivery
          where question_id = 'cccc0038-0000-0000-0000-000000000002'),
  'a Malaysian learner still reads Malaysian questions through the delivery view');
select pg_temp.expect(
  not exists (select 1 from public.daily_facts where country = 'AU'),
  'a Malaysian learner cannot read an Australian daily fact');
select pg_temp.expect(
  exists (select 1 from public.daily_facts where slug = 'my-fact-0038'),
  'a Malaysian learner still reads Malaysian daily facts');

set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery where country = 'MY')
  and not exists (select 1 from public.daily_facts where country = 'MY'),
  'an Australian learner cannot read Malaysian questions or facts');

set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  (select count(distinct country) from public.v_question_delivery
   where question_id in ('cccc0038-0000-0000-0000-000000000001',
                         'cccc0038-0000-0000-0000-000000000002')) = 2
  and (select count(distinct country) from public.daily_facts
       where slug in ('au-fact-0038', 'my-fact-0038')) = 2,
  'a coach reads both countries'' questions and facts, to review them');
reset role;

set local role service_role;
select pg_temp.expect(
  (select count(distinct country) from public.v_question_delivery
   where question_id in ('cccc0038-0000-0000-0000-000000000001',
                         'cccc0038-0000-0000-0000-000000000002')) = 2,
  'the server reads both countries through the delivery view, and filters by the learner itself');
reset role;
-- -----------------------------------------------------------------------------
-- Uploads, email and names (0039)
-- -----------------------------------------------------------------------------
-- The promises: a coach's file or memo, and a learner's matter recording,
-- carry the declaration that nothing in them identifies a client; a post with
-- no file stays editable without one; one form makes one submission; wrong
-- codes are counted where no learner can reach them; a display name is one to
-- eighty characters, and signing up with a longer one still makes a profile.
select pg_temp.expect_failure(
  $$insert into public.work_posts (id, kind, title, posted_by, file_path)
    values ('bbbb0039-0000-0000-0000-000000000001', 'task', 'Undeclared file',
            '44444444-4444-4444-4444-444444444444',
            'posts/bbbb0039-0000-0000-0000-000000000001/a.pdf')$$,
  'a work post with a file and no declaration is refused');
select pg_temp.expect_failure(
  $$insert into public.work_posts (id, kind, title, posted_by, memo_path, memo_type)
    values ('bbbb0039-0000-0000-0000-000000000002', 'task', 'Undeclared memo',
            '44444444-4444-4444-4444-444444444444',
            'posts/bbbb0039-0000-0000-0000-000000000002/memo-1.webm', 'audio/webm')$$,
  'a work post with a voice memo and no declaration is refused');
insert into public.work_posts (id, kind, title, posted_by, file_path, declared_clean)
values ('bbbb0039-0000-0000-0000-000000000003', 'task', 'Declared file',
        '44444444-4444-4444-4444-444444444444',
        'posts/bbbb0039-0000-0000-0000-000000000003/a.pdf', true);
select pg_temp.expect_failure(
  $$update public.work_posts set declared_clean = false
    where id = 'bbbb0039-0000-0000-0000-000000000003'$$,
  'the declaration cannot be taken off a post while its file is there');
update public.work_posts set title = 'Read the engagement letter, again', file_path = null, declared_clean = false
  where id = 'bbbb0001-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select title = 'Read the engagement letter, again' from public.work_posts
   where id = 'bbbb0001-0000-0000-0000-000000000002'),
  'a post with no file is still edited without any declaration');

-- A recording, through the learner's own client.
update public.matter_attempts set recording_path = null, recording_declared_clean = false
  where id = 'aaaa0036-0000-0000-0000-000000000003';
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$update public.matter_attempts
       set recording_path = '22222222-2222-2222-2222-222222222222/aaaa0036-0000-0000-0000-000000000003/1700000001.webm'
     where id = 'aaaa0036-0000-0000-0000-000000000003'$$,
  'a matter recording without the declaration is refused');
update public.matter_attempts
   set recording_path = '22222222-2222-2222-2222-222222222222/aaaa0036-0000-0000-0000-000000000003/1700000001.webm',
       recording_declared_clean = true
 where id = 'aaaa0036-0000-0000-0000-000000000003';
reset role;
select pg_temp.expect(
  (select recording_declared_clean and recording_path like '%/1700000001.webm' from public.matter_attempts
   where id = 'aaaa0036-0000-0000-0000-000000000003'),
  'a learner saves their own recording with the declaration');
update public.matter_attempts
   set procedure_answer = 'Set it aside.', draft_answer = 'Apply within time.',
       followup_questions = '["Why?"]'::jsonb, followup_answers = '["Because."]'::jsonb,
       submitted_at = now()
 where id = 'aaaa0036-0000-0000-0000-000000000003';
select pg_temp.expect_failure(
  $$update public.matter_attempts set recording_path = null, recording_declared_clean = false
    where id = 'aaaa0036-0000-0000-0000-000000000003'$$,
  'the declaration on a recording is frozen at hand-in with the rest');

-- One form, one submission.
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa1111-0000-0000-0000-000000000008';
insert into public.work_submissions (post_id, user_id, file_path, declared_clean, client_nonce)
values ('bbbb0001-0000-0000-0000-000000000002', 'aaaa1111-0000-0000-0000-000000000008',
        'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000002/1.pdf', true,
        'cccc0039-0000-0000-0000-000000000001');
select pg_temp.expect_failure(
  $$insert into public.work_submissions (post_id, user_id, file_path, declared_clean, client_nonce)
    values ('bbbb0001-0000-0000-0000-000000000002', 'aaaa1111-0000-0000-0000-000000000008',
            'submissions/aaaa1111-0000-0000-0000-000000000008/bbbb0001-0000-0000-0000-000000000002/2.pdf', true,
            'cccc0039-0000-0000-0000-000000000001')$$,
  'the same form cannot hand in twice');
reset role;
select pg_temp.expect_failure(
  $$update public.work_submissions set client_nonce = null
    where client_nonce = 'cccc0039-0000-0000-0000-000000000001'$$,
  'a submission keeps the nonce it was handed in with');

-- Wrong codes: server-written, out of every learner's reach.
insert into public.code_attempts (user_id) values ('22222222-2222-2222-2222-222222222222');
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$select count(*) from public.code_attempts$$,
  'a learner cannot read the count of wrong codes');
select pg_temp.expect_failure(
  $$delete from public.code_attempts where user_id = '22222222-2222-2222-2222-222222222222'$$,
  'a learner cannot clear their wrong codes');
reset role;
select pg_temp.expect(
  (select relrowsecurity from pg_class where oid = 'public.code_attempts'::regclass),
  'wrong codes are a table with row level security on');

-- Names.
select pg_temp.expect_failure(
  $$update public.profiles set display_name = '' where id = '22222222-2222-2222-2222-222222222222'$$,
  'a display name cannot be empty');
select pg_temp.expect_failure(
  $$update public.profiles set display_name = repeat('a', 81) where id = '22222222-2222-2222-2222-222222222222'$$,
  'a display name cannot be longer than eighty characters');
update public.profiles set display_name = repeat('a', 80) where id = '22222222-2222-2222-2222-222222222222';
insert into auth.users (id, email, raw_user_meta_data)
values
  ('aaaa0039-0000-0000-0000-000000000001', 'long-name@test', jsonb_build_object('display_name', repeat('b', 200))),
  ('aaaa0039-0000-0000-0000-000000000002', 'blank-name@test', '{"display_name":"   "}'::jsonb);
select pg_temp.expect(
  (select display_name = repeat('b', 80) from public.profiles where id = 'aaaa0039-0000-0000-0000-000000000001')
  and (select display_name = 'blank-name' from public.profiles where id = 'aaaa0039-0000-0000-0000-000000000002'),
  'signing up with a long or blank name still makes a profile, with a name inside the rule');

-- What vouched for an email.
select pg_temp.expect_failure(
  $$update public.work_posts set inbound_auth = 'spf' where id = 'bbbb0001-0000-0000-0000-000000000002'$$,
  'a draft from email cannot record SPF as what vouched for it');
-- -----------------------------------------------------------------------------
-- A sign-off, a mark and a hand-in mean what they say (0040)
-- -----------------------------------------------------------------------------
-- The promises: content and invitations are written by the server only; new
-- words clear a sign-off; the writer cannot be emptied; a sign-off is dated
-- by the database and named for the person signed in; nobody marks their own
-- work; a matter is handed in whole; the first administrator is made once;
-- and "choose your own password" comes off only through the server.
set local request.jwt.claim.sub = '';

insert into public.questions (id, slug, domain_id, status, created_by)
values ('cccc0040-0000-0000-0000-000000000001', 'signoff-question-0040',
        'aaaaaaaa-0000-0000-0000-000000000001'::uuid, 'draft',
        '33333333-3333-3333-3333-333333333333');
insert into public.question_versions
  (id, question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status, created_by)
values ('dddd0040-0000-0000-0000-000000000001', 'cccc0040-0000-0000-0000-000000000001', 1,
        'multiple_choice', 'Signed off?', '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]',
        array['a'], 'The words the coach read.', 2, 'MY_GENERAL', 'requires_review',
        '33333333-3333-3333-3333-333333333333');
insert into public.daily_facts (id, slug, title, body, jurisdiction, status, created_by)
values ('eeee0040-0000-0000-0000-000000000001', 'signoff-fact-0040', 'A fact to sign off.',
        'The words the coach read, long enough to stand as the body of a daily fact.',
        'MY_GENERAL', 'draft', '33333333-3333-3333-3333-333333333333');

-- Through the API an administrator reads content and invitations, and
-- writes none of it.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect(
  (select count(*) from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001') = 1
  and (select count(*) from public.daily_facts where id = 'eeee0040-0000-0000-0000-000000000001') = 1,
  'an administrator still reads question versions and facts through the API');
select pg_temp.expect_failure(
  $$update public.question_versions
    set verification_status = 'human_verified',
        verified_by = '44444444-4444-4444-4444-444444444444',
        verified_at = timestamptz '2001-01-01 00:00:00+00'
    where id = 'dddd0040-0000-0000-0000-000000000001'$$,
  'an administrator cannot put a coach''s name and an old date on a sign-off through the API');
select pg_temp.expect_failure(
  $$update public.question_versions set created_by = null
    where id = 'dddd0040-0000-0000-0000-000000000001'$$,
  'an administrator cannot empty who wrote a version through the API');
select pg_temp.expect_failure(
  $$update public.daily_facts set body = 'Rewritten after sign-off by the API.'
    where id = 'eeee0040-0000-0000-0000-000000000001'$$,
  'an administrator cannot rewrite a fact through the API');
select pg_temp.expect_failure(
  $$delete from public.daily_facts where id = 'eeee0040-0000-0000-0000-000000000001'$$,
  'an administrator cannot delete a fact through the API');
select pg_temp.expect_failure(
  $$insert into public.questions (slug, domain_id) values ('api-question-0040', 'aaaaaaaa-0000-0000-0000-000000000001')$$,
  'an administrator cannot add a question through the API');
select pg_temp.expect_failure(
  $$insert into public.joiner_invitations (token_hash, email, invited_by, country, track)
    values ('hash-0040', 'api-0040@example.test', '33333333-3333-3333-3333-333333333333', 'MY', 'general')$$,
  'an administrator cannot write an invitation through the API');
reset role;

select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public'
      and tablename in ('questions', 'question_versions', 'daily_facts', 'joiner_invitations')
      and cmd <> 'SELECT'),
  'no policy lets anybody write content or invitations through the API');

-- The server signs off for the coach it checked; the date is the database's.
set local role service_role;
update public.question_versions
set verification_status = 'human_verified',
    verified_by = '44444444-4444-4444-4444-444444444444',
    verified_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'dddd0040-0000-0000-0000-000000000001';
update public.questions set status = 'verified' where id = 'cccc0040-0000-0000-0000-000000000001';
reset role;
select pg_temp.expect(
  (select verification_status = 'human_verified'
          and verified_by = '44444444-4444-4444-4444-444444444444'
          and verified_at > now() - interval '1 minute'
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001'),
  'the server signs off in the coach''s name, and the date is now, not the one sent');

update public.question_versions set verified_at = timestamptz '2001-01-01 00:00:00+00', review_note = 'Read.'
where id = 'dddd0040-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select verified_at > now() - interval '1 minute'
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001'),
  'a sign-off already given cannot be backdated');

update public.question_versions set updated_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'dddd0040-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select updated_at > now() - interval '1 minute'
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001'),
  'a version''s updated-at is the database''s, so a sign-off can be made conditional on it');

select pg_temp.expect_failure(
  $$update public.question_versions set verified_by = created_by
    where id = 'dddd0040-0000-0000-0000-000000000001'$$,
  'nobody signs off a version they wrote, still (0022, 0024)');

-- New words clear the sign-off, even from the server.
set local role service_role;
update public.question_versions set explanation = 'Different words nobody has read.'
where id = 'dddd0040-0000-0000-0000-000000000001';
reset role;
select pg_temp.expect(
  (select verification_status = 'requires_review' and verified_by is null
          and verified_at is null and review_due_on is null
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001')
  and (select status = 'requires_review' from public.questions
       where id = 'cccc0040-0000-0000-0000-000000000001'),
  'rewording a signed-off explanation clears the sign-off and the question''s verified status');

update public.question_versions
set verification_status = 'human_verified', verified_by = '44444444-4444-4444-4444-444444444444'
where id = 'dddd0040-0000-0000-0000-000000000001';
update public.question_versions set source_reference = 'A different rule'
where id = 'dddd0040-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select verification_status = 'requires_review' and verified_by is null
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001'),
  'changing the source of a signed-off version clears the sign-off');

set local role service_role;
update public.daily_facts
set verification_status = 'human_verified', status = 'verified',
    verified_by = '44444444-4444-4444-4444-444444444444'
where id = 'eeee0040-0000-0000-0000-000000000001';
update public.daily_facts set body = 'New words for the fact, which the coach has not read yet at all.'
where id = 'eeee0040-0000-0000-0000-000000000001';
reset role;
select pg_temp.expect(
  (select verification_status = 'requires_review' and verified_by is null
          and verified_at is null and status = 'requires_review'
   from public.daily_facts where id = 'eeee0040-0000-0000-0000-000000000001'),
  'rewording a signed-off fact clears the sign-off and its verified status');

select pg_temp.expect_failure(
  $$update public.daily_facts set created_by = null
    where id = 'eeee0040-0000-0000-0000-000000000001'$$,
  'who wrote a fact cannot be emptied, even by the server');
select pg_temp.expect_failure(
  $$update public.question_versions set created_by = null
    where id = 'dddd0040-0000-0000-0000-000000000001'$$,
  'who wrote a version cannot be emptied, even by the server');

insert into auth.users (id, email) values ('aaaa0040-0000-0000-0000-000000000009', 'leaver@example.test');
insert into public.daily_facts (slug, title, body, jurisdiction, created_by)
values ('leaver-fact-0040', 'A leaver''s fact.',
        'Written by somebody whose account is later removed, long enough to be a body.',
        'MY_GENERAL', 'aaaa0040-0000-0000-0000-000000000009');
delete from auth.users where id = 'aaaa0040-0000-0000-0000-000000000009';
select pg_temp.expect(
  (select created_by is null from public.daily_facts where slug = 'leaver-fact-0040'),
  'removing an account still empties who wrote what, as the foreign key says');

-- Behind the policies, the trigger holds for a signed-in caller as well: a
-- write policy is opened for this check alone and closed again.
create policy question_versions_test_0040 on public.question_versions
  for all to authenticated using (true) with check (true);
grant update on public.question_versions to authenticated;
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect_failure(
  $$update public.question_versions
    set verification_status = 'human_verified', verified_by = '11111111-1111-1111-1111-111111111111'
    where id = 'dddd0040-0000-0000-0000-000000000001'$$,
  'a signed-in caller can only sign off in their own name');
update public.question_versions
set verification_status = 'human_verified', verified_by = '44444444-4444-4444-4444-444444444444',
    verified_at = timestamptz '2001-01-01 00:00:00+00'
where id = 'dddd0040-0000-0000-0000-000000000001';
reset role;
select pg_temp.expect(
  (select verified_by = '44444444-4444-4444-4444-444444444444' and verified_at > now() - interval '1 minute'
   from public.question_versions where id = 'dddd0040-0000-0000-0000-000000000001'),
  'a signed-in caller''s own sign-off is dated now');
drop policy question_versions_test_0040 on public.question_versions;
revoke update on public.question_versions from authenticated;
set local request.jwt.claim.sub = '';

-- Nobody marks their own work.
select pg_temp.expect_failure(
  $$update public.work_submissions
    set verdict = 'again', marked_by = 'aaaa1111-0000-0000-0000-000000000006'
    where id = 'bbbb0002-0000-0000-0000-000000000001'$$,
  'a coach cannot mark their own hand-in on the work board');
select pg_temp.expect_failure(
  $$update public.matter_attempts
    set verdict = 'again', marked_by = 'cccc0026-0000-0000-0000-000000000002'
    where id = 'aaaa0027-0000-0000-0000-000000000001'$$,
  'a coach cannot mark their own matter');
select pg_temp.expect(
  (select count(*) from pg_constraint
   where conname in ('work_submissions_not_self_marked', 'matter_attempts_not_self_marked')
     and convalidated) = 2,
  'the no-self-marking rules hold for every row, not only new ones');

-- Homework is written by the server.
select pg_temp.expect(
  not exists (
    select 1 from pg_policies
    where permissive = 'PERMISSIVE' and schemaname = 'public' and tablename = 'homework_declarations' and cmd <> 'SELECT'),
  'no policy lets a learner write a homework declaration');

-- A matter is handed in whole.
insert into public.matter_attempts (id, matter_id, user_id, deadline_at, snapshot)
values ('aaaa0040-0000-0000-0000-000000000004', 'ffff0027-0000-0000-0000-000000000001',
        '22222222-2222-2222-2222-222222222222', timestamptz '2100-01-01 00:00:00+00', '{}'::jsonb);
select pg_temp.expect_failure(
  $$update public.matter_attempts set submitted_at = now()
    where id = 'aaaa0040-0000-0000-0000-000000000004'$$,
  'an empty matter cannot be handed in');
update public.matter_attempts
set procedure_answer = 'Order 5.', draft_answer = 'Apply to set it aside.',
    followup_questions = '["Why?", "When?"]'::jsonb, followup_answers = '["Because.", "  "]'::jsonb
where id = 'aaaa0040-0000-0000-0000-000000000004';
select pg_temp.expect_failure(
  $$update public.matter_attempts set submitted_at = now()
    where id = 'aaaa0040-0000-0000-0000-000000000004'$$,
  'a matter cannot be handed in with a follow-up question unanswered');
update public.matter_attempts set followup_answers = '["Because.", "Within 14 days."]'::jsonb,
    submitted_at = now()
where id = 'aaaa0040-0000-0000-0000-000000000004';
select pg_temp.expect(
  (select submitted_at is not null from public.matter_attempts
   where id = 'aaaa0040-0000-0000-0000-000000000004'),
  'a matter with every part done can be handed in');

-- The first administrator is made once, by the server.
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect_failure(
  $$select public.claim_first_admin('11111111-1111-1111-1111-111111111111')$$,
  'a signed-in person cannot call the first-administrator grant');
reset role;
set local request.jwt.claim.sub = '';
set local role service_role;
select pg_temp.expect(
  not public.claim_first_admin('11111111-1111-1111-1111-111111111111'),
  'the first-administrator grant does nothing once an administrator exists');
reset role;
update public.profiles set is_admin = false where is_admin;
set local role service_role;
select pg_temp.expect(
  public.claim_first_admin('11111111-1111-1111-1111-111111111111')
  and not public.claim_first_admin('22222222-2222-2222-2222-222222222222'),
  'the first-administrator grant makes exactly one administrator');
reset role;
select pg_temp.expect(
  (select array_agg(id) from public.profiles where is_admin)
    = array['11111111-1111-1111-1111-111111111111'::uuid],
  'and only the person it was called for');
update public.profiles set is_admin = (id = '33333333-3333-3333-3333-333333333333')
where is_admin or id = '33333333-3333-3333-3333-333333333333';

-- "Choose your own password" comes off through the server only.
update public.profiles set must_change_password = true
where id in ('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222');
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
update public.profiles set must_change_password = false
where id = '11111111-1111-1111-1111-111111111111';
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
update public.profiles set must_change_password = false
where id = '22222222-2222-2222-2222-222222222222';
reset role;
select pg_temp.expect(
  (select bool_and(must_change_password) from public.profiles
   where id in ('11111111-1111-1111-1111-111111111111', '22222222-2222-2222-2222-222222222222')),
  'neither the person nor an administrator can clear "choose your own password" through the API');
set local request.jwt.claim.sub = '';
set local role service_role;
update public.profiles set must_change_password = false
where id = '11111111-1111-1111-1111-111111111111';
reset role;
select pg_temp.expect(
  (select not must_change_password from public.profiles
   where id = '11111111-1111-1111-1111-111111111111'),
  'the server clears "choose your own password" once the new one is saved');

-- -----------------------------------------------------------------------------
-- 0041: cohorts are the firm's, and nobody moves themselves between them
-- -----------------------------------------------------------------------------
insert into public.cohorts (id, name, starts_on, ends_on, timezone, round_hours, holidays)
values ('cccc0041-0000-0000-0000-000000000001', 'November 2026', '2026-11-02', '2026-11-30',
        'Asia/Kuala_Lumpur', '{7,8,9,10}', '[{"date":"2026-11-09","name":"Deepavali"}]');

select pg_temp.expect_failure(
  $$insert into public.cohorts (name, starts_on, ends_on, timezone, round_hours)
    values ('Backwards', '2026-11-30', '2026-11-02', 'Asia/Kuala_Lumpur', '{7}')$$,
  'a cohort cannot end before it starts');
select pg_temp.expect_failure(
  $$insert into public.cohorts (name, starts_on, ends_on, timezone, round_hours)
    values ('Night shift', '2026-11-02', '2026-11-30', 'Asia/Kuala_Lumpur', '{2}')$$,
  'a round cannot open in the middle of the night');
select pg_temp.expect_failure(
  $$insert into public.cohorts (name, starts_on, ends_on, timezone, round_hours)
    values ('No rounds', '2026-11-02', '2026-11-30', 'Asia/Kuala_Lumpur', '{}')$$,
  'a cohort has at least one round');

set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect(
  (select count(*) from public.cohorts where id = 'cccc0041-0000-0000-0000-000000000001') = 1,
  'a learner can read a cohort, for their own mornings');
select pg_temp.expect_failure(
  $$insert into public.cohorts (name, starts_on, ends_on, timezone, round_hours)
    values ('Mine', '2026-11-02', '2026-11-30', 'Asia/Kuala_Lumpur', '{7}')$$,
  'a learner cannot make a cohort');
select pg_temp.expect_failure(
  $$update public.cohorts set round_hours = '{12}' where id = 'cccc0041-0000-0000-0000-000000000001'$$,
  'a learner cannot change a cohort''s round times');
select pg_temp.expect_failure(
  $$update public.profiles set cohort_id = 'cccc0041-0000-0000-0000-000000000001'
    where id = '22222222-2222-2222-2222-222222222222'$$,
  'a learner cannot put themselves in a cohort');
reset role;

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0037-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$update public.cohorts set name = 'Renamed' where id = 'cccc0041-0000-0000-0000-000000000001'$$,
  'a cohort is changed through the server, not a firm administrator''s own login');
reset role;

update public.profiles set cohort_id = 'cccc0041-0000-0000-0000-000000000001'
  where id = '22222222-2222-2222-2222-222222222222';
delete from public.cohorts where id = 'cccc0041-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select cohort_id is null from public.profiles where id = '22222222-2222-2222-2222-222222222222'),
  'removing a cohort leaves its people on the programme''s own clock');

-- -----------------------------------------------------------------------------
-- 0042: active people by month, once each, for the server only
-- -----------------------------------------------------------------------------
set local role service_role;
select pg_temp.expect(
  (select count(*) >= 1 and count(*) = count(distinct (user_id, month))
   from public.firm_activity(array['22222222-2222-2222-2222-222222222222'::uuid],
                             now() - interval '5 years', now() + interval '1 day')),
  'a person counts once a month however much they did');
select pg_temp.expect(
  (select count(*) = 0
   from public.firm_activity(array['22222222-2222-2222-2222-222222222222'::uuid],
                             now() + interval '1 day', now() + interval '2 days')),
  'nobody counts for a month they did nothing in');
select pg_temp.expect(
  not exists (select 1
   from public.firm_activity(array['11111111-1111-1111-1111-111111111111'::uuid],
                             now() - interval '5 years', now() + interval '1 day')
   where user_id <> '11111111-1111-1111-1111-111111111111'),
  'only the people asked about are counted');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
select pg_temp.expect_failure(
  $$select * from public.firm_activity(array['11111111-1111-1111-1111-111111111111'::uuid], now() - interval '1 year', now())$$,
  'a learner cannot read who was active');
reset role;

-- -----------------------------------------------------------------------------
-- 0043: erasing an account keeps the firm's record without the person's name
-- -----------------------------------------------------------------------------
-- The promise: only the server erases, and it clears who somebody was while
-- their answers and work stay; erased stays erased; and the path erasure
-- takes through the frozen records cannot be taken by anybody else.
reset role;
set local request.jwt.claim.sub = '';
insert into auth.users (id, email, raw_user_meta_data)
values ('eeee0043-0000-0000-0000-000000000001', 'leaving@example.test', '{"display_name":"Leah Leaving","country":"MY"}');
update public.profiles
set avatar_url = 'https://x.supabase.co/storage/v1/object/public/avatars/eeee0043-0000-0000-0000-000000000001/avatar.png',
    avatar_style = '{"skin":"light","top":"bob"}',
    improvement_goals = '{procedure}',
    career_stage = 'graduate',
    timezone = 'Asia/Kuching'
where id = 'eeee0043-0000-0000-0000-000000000001';

insert into public.user_question_attempts
  (user_id, question_id, question_version_id, selected_option_ids, is_correct)
values ('eeee0043-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-000000000001', array['a'], true);
insert into public.homework_declarations (user_id, day, task_slug)
values ('eeee0043-0000-0000-0000-000000000001', 1, 'find-your-way');
insert into public.xp_events (user_id, kind, amount)
values ('eeee0043-0000-0000-0000-000000000001', 'correct_answer', 7043);
insert into public.tutor_conversations (id, user_id, mode, topic)
values ('77770043-0000-0000-0000-000000000001', 'eeee0043-0000-0000-0000-000000000001',
        'explain', 'Something personal');
insert into public.tutor_messages (conversation_id, role, body)
values ('77770043-0000-0000-0000-000000000001', 'learner', 'My name is Leah and I live in Kuching.');
insert into public.code_attempts (user_id) values ('eeee0043-0000-0000-0000-000000000001');
insert into public.access_grants (user_id, code_id)
values ('eeee0043-0000-0000-0000-000000000001', 'acce0030-0000-0000-0000-000000000001');
-- Made unaccepted, as every invitation is, then taken up.
insert into public.joiner_invitations (token_hash, email, display_name, invited_by)
values ('hash-0043', 'leaving@example.test', 'Leah Leaving', '33333333-3333-3333-3333-333333333333');
update public.joiner_invitations
set accepted_at = now(), accepted_by = 'eeee0043-0000-0000-0000-000000000001'
where token_hash = 'hash-0043';
insert into public.matter_attempts (id, matter_id, user_id, deadline_at, snapshot)
values ('aaaa0043-0000-0000-0000-000000000001', 'ffff0027-0000-0000-0000-000000000001',
        'eeee0043-0000-0000-0000-000000000001', now(), '{}'::jsonb);
update public.matter_attempts
set procedure_answer = 'Order 5.', draft_answer = 'My advice, in my words.',
    recording_path = 'eeee0043-0000-0000-0000-000000000001/aaaa0043-0000-0000-0000-000000000001/1.webm',
    recording_seconds = 90, recording_declared_clean = true,
    followup_questions = '["Why?"]'::jsonb, followup_answers = '["Because."]'::jsonb,
    submitted_at = now()
where id = 'aaaa0043-0000-0000-0000-000000000001';

select pg_temp.expect(
  (select prosecdef from pg_proc where oid = 'public.erase_account(uuid)'::regprocedure)
  and has_function_privilege('service_role', 'public.erase_account(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.erase_account(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.erase_account(uuid)', 'execute'),
  'erasing an account is one security definer function, and only the server may run it');

-- Nobody signed in can erase, themselves or anybody else.
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0043-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$select public.erase_account('eeee0043-0000-0000-0000-000000000001')$$,
  'a learner cannot run the erasure, even on their own account');
select pg_temp.expect_failure(
  $$update public.profiles set erased_at = now() where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'a learner cannot mark their own account erased');
reset role;
set local role anon;
select pg_temp.expect_failure(
  $$select public.erase_account('eeee0043-0000-0000-0000-000000000001')$$,
  'nobody signed out can run the erasure');
reset role;
set local request.jwt.claim.sub = '';

-- The way erasure gets through the frozen records is closed to a client
-- that names itself as the one being erased. A write policy is opened for
-- the signed-in check alone, so it is the trigger that refuses, not RLS.
create policy matter_attempts_test_0043 on public.matter_attempts
  for update to authenticated using (true) with check (true);
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0043-0000-0000-0000-000000000001';
select set_config('app.erasing', 'eeee0043-0000-0000-0000-000000000001', true);
select pg_temp.expect(
  not public.erasing('eeee0043-0000-0000-0000-000000000001'),
  'a signed-in client that sets the erasing setting is still not erasing');
select pg_temp.expect_failure(
  $$update public.matter_attempts set recording_path = null
    where id = 'aaaa0043-0000-0000-0000-000000000001'$$,
  'a signed-in client cannot use the erasing setting to empty a handed-in recording');
select pg_temp.expect_failure(
  $$update public.profiles set erased_at = now() where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'nor to mark itself erased');
reset role;
drop policy matter_attempts_test_0043 on public.matter_attempts;
set local role service_role;
select pg_temp.expect(
  not public.erasing('eeee0043-0000-0000-0000-000000000001'),
  'the server setting it directly is not erasing either');
select pg_temp.expect_failure(
  $$update public.matter_attempts set recording_path = null
    where id = 'aaaa0043-0000-0000-0000-000000000001'$$,
  'the server cannot empty a handed-in recording except through the erasure');
select pg_temp.expect_failure(
  $$delete from public.tutor_conversations where id = '77770043-0000-0000-0000-000000000001'$$,
  'nor delete a tutor conversation except through the erasure');
select pg_temp.expect_failure(
  $$update public.profiles set erased_at = now() where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'nor mark an account erased except through the erasure');
select set_config('app.erasing', '', true);
reset role;
select pg_temp.expect(
  (select recording_path is not null from public.matter_attempts
   where id = 'aaaa0043-0000-0000-0000-000000000001')
  and (select erased_at is null from public.profiles
       where id = 'eeee0043-0000-0000-0000-000000000001'),
  'and so the recording and the account are as they were');

-- Staff are taken off staff first.
set local role service_role;
select pg_temp.expect_failure(
  $$select public.erase_account('44444444-4444-4444-4444-444444444444')$$,
  'a staff account is not erased this way');
select pg_temp.expect_failure(
  $$select public.erase_account('eeee0043-0000-0000-0000-0000000000ff')$$,
  'an account that does not exist is not erased');

select pg_temp.expect(
  public.erase_account('eeee0043-0000-0000-0000-000000000001')
    = array['eeee0043-0000-0000-0000-000000000001/aaaa0043-0000-0000-0000-000000000001/1.webm'],
  'the server erases an account, and is told which recordings to delete from storage');
select pg_temp.expect(
  coalesce(current_setting('app.erasing', true), '') = '',
  'the erasing setting does not outlive the erasure');
reset role;

select pg_temp.expect(
  (select display_name = 'Deleted account'
          and email = 'erased-eeee0043-0000-0000-0000-000000000001@invalid.invalid'
          and avatar_url is null and avatar_style is null
          and improvement_goals = '{}' and career_stage is null
          and timezone = 'Asia/Kuala_Lumpur'
          and leaderboard_opt_out
          and erased_at > now() - interval '1 minute'
   from public.profiles where id = 'eeee0043-0000-0000-0000-000000000001'),
  'erasure clears the name, email, picture, goals and timezone, and records when');
select pg_temp.expect(
  not exists (select 1 from public.tutor_conversations where user_id = 'eeee0043-0000-0000-0000-000000000001')
  and not exists (select 1 from public.tutor_messages where conversation_id = '77770043-0000-0000-0000-000000000001')
  and not exists (select 1 from public.code_attempts where user_id = 'eeee0043-0000-0000-0000-000000000001')
  and not exists (select 1 from public.access_grants where user_id = 'eeee0043-0000-0000-0000-000000000001'),
  'erasure deletes the tutor conversations, wrong-code attempts and an undecided code request');
select pg_temp.expect(
  (select email = 'erased-eeee0043-0000-0000-0000-000000000001@invalid.invalid' and display_name = ''
   from public.joiner_invitations where token_hash = 'hash-0043'),
  'the invitation they accepted stays, without their name or address');
select pg_temp.expect(
  (select count(*) = 1 from public.user_question_attempts
   where user_id = 'eeee0043-0000-0000-0000-000000000001')
  and (select count(*) = 1 from public.homework_declarations
       where user_id = 'eeee0043-0000-0000-0000-000000000001'),
  'their answers and homework stay, as the firm''s training record');
select pg_temp.expect(
  (select recording_path is null and draft_answer = 'My advice, in my words.'
          and submitted_at is not null and recording_seconds = 90
   from public.matter_attempts where id = 'aaaa0043-0000-0000-0000-000000000001'),
  'a handed-in matter keeps its written work and loses only the recording');

set local role service_role;
select pg_temp.expect(
  public.erase_account('eeee0043-0000-0000-0000-000000000001') = '{}'::text[],
  'erasing again is safe and finds nothing left to clear');
reset role;

-- Erased stays erased, for everybody.
select pg_temp.expect_failure(
  $$update public.profiles set erased_at = null where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'an erased account cannot be un-erased, even by the database owner');
select pg_temp.expect_failure(
  $$update public.profiles set erased_at = now() - interval '1 year'
    where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'nor its erasure moved');
set local role service_role;
select pg_temp.expect_failure(
  $$update public.profiles set display_name = 'Leah Leaving' where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'an erased account''s name cannot be put back');
select pg_temp.expect_failure(
  $$update public.profiles set email = 'leaving@example.test' where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'nor its email');
select pg_temp.expect_failure(
  $$update public.profiles set is_coach = true where id = 'eeee0043-0000-0000-0000-000000000001'$$,
  'an erased account cannot be made staff');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0043-0000-0000-0000-000000000001';
-- Refused by the trigger, or (since 0045) not even reached: an erased caller
-- matches no row of any table. Either way the erasure stands.
do $$
begin
  update public.profiles set erased_at = null where id = 'eeee0043-0000-0000-0000-000000000001';
exception when others then
  null;
end
$$;
reset role;
select pg_temp.expect(
  (select erased_at is not null from public.profiles where id = 'eeee0043-0000-0000-0000-000000000001'),
  'a learner cannot clear their own erasure');

-- An erased account is on no leaderboard, opted out or not.
update public.profiles set leaderboard_opt_out = false
where id = 'eeee0043-0000-0000-0000-000000000001';
update public.firm_settings set leaderboard_enabled = true where id;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
select pg_temp.expect(
  not exists (select 1 from public.weekly_leaderboard() where xp = 7043 or first_name like 'Deleted%'),
  'an erased account is not on the leaderboard');
reset role;
set local request.jwt.claim.sub = '';
select pg_temp.expect(
  public.shown_first_name('Deleted account', 'erased-eeee0043-0000-0000-0000-000000000001@invalid.invalid')
    = 'Deleted account',
  'on the work board an erased person reads as a deleted account');

-- -----------------------------------------------------------------------------
-- 0044: nothing reaches a learner until a lawyer has signed it off
-- -----------------------------------------------------------------------------
insert into public.questions (id, slug, domain_id, status, country)
values ('cccc0044-0000-0000-0000-000000000001', 'unsigned-0044',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review', 'AU');
insert into public.question_versions
  (id, question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status)
values ('dddd0044-0000-0000-0000-000000000001', 'cccc0044-0000-0000-0000-000000000001', 1,
        'multiple_choice', 'Unsigned question?',
        '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]'::jsonb, array['a'], 'Because yes.', 1,
        'VIC', 'requires_review');

select pg_temp.expect_failure(
  $$update public.questions set status = 'published' where id = 'cccc0044-0000-0000-0000-000000000001'$$,
  'a question cannot be published before a lawyer signs it off');
select pg_temp.expect_failure(
  $$insert into public.questions (slug, domain_id, status, country)
    values ('born-published-0044', 'aaaaaaaa-0000-0000-0000-000000000001', 'published', 'AU')$$,
  'a question cannot be loaded already published');
select pg_temp.expect_failure(
  $$insert into public.daily_facts (slug, title, body, jurisdiction, status, country)
    values ('unsigned-fact-0044', 'An unsigned fact.',
            'This fact has no sign-off and must not be loaded straight into the daily brief for learners.',
            'VIC', 'published', 'AU')$$,
  'a daily fact cannot be published before a lawyer signs it off');

-- Signed off, then published: allowed. Then the sign-off is cleared, and the
-- question leaves learners in the same statement.
update public.question_versions set verification_status = 'human_verified'
 where id = 'dddd0044-0000-0000-0000-000000000001';
update public.questions set status = 'published' where id = 'cccc0044-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select status = 'published' from public.questions where id = 'cccc0044-0000-0000-0000-000000000001'),
  'a signed-off question can be published');
update public.question_versions set verification_status = 'requires_review'
 where id = 'dddd0044-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select status = 'requires_review' from public.questions where id = 'cccc0044-0000-0000-0000-000000000001'),
  'a published question that loses its sign-off goes back to review');

-- The same when the sign-off is cleared by a corrected explanation, which
-- never names verification_status in the statement (found by the
-- integration tests against real Supabase).
update public.question_versions set verification_status = 'human_verified'
 where id = 'dddd0044-0000-0000-0000-000000000001';
update public.questions set status = 'published' where id = 'cccc0044-0000-0000-0000-000000000001';
update public.question_versions set explanation = 'A corrected explanation nobody has signed off yet.'
 where id = 'dddd0044-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select status = 'requires_review' from public.questions where id = 'cccc0044-0000-0000-0000-000000000001'),
  'a published question whose explanation is corrected goes back to review');

-- A published fact whose wording changes loses its sign-off and leaves learners.
insert into public.daily_facts (slug, title, body, jurisdiction, status, country, verification_status)
values ('signed-fact-0044', 'A signed fact.',
        'This fact was signed off by a lawyer and published, and it is long enough to be a real body.',
        'VIC', 'published', 'AU', 'human_verified');
update public.daily_facts
   set body = 'Reworded after the sign-off, so the sign-off no longer covers what a learner would read here.'
 where slug = 'signed-fact-0044';
select pg_temp.expect(
  (select status = 'requires_review' and verification_status <> 'human_verified'
     from public.daily_facts where slug = 'signed-fact-0044'),
  'a published fact that is reworded goes back to review');

-- Defence in depth: even a row forced to published past the triggers (a
-- restore from an old backup, say) does not reach a learner unsigned.
set local session_replication_role = replica;
insert into public.questions (id, slug, domain_id, status, country)
values ('cccc0044-0000-0000-0000-000000000002', 'forced-0044',
        'aaaaaaaa-0000-0000-0000-000000000001', 'published', 'AU');
insert into public.question_versions
  (question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status)
values ('cccc0044-0000-0000-0000-000000000002', 1, 'multiple_choice', 'Forced question?',
        '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]'::jsonb, array['a'], 'Because yes.', 1,
        'VIC', 'requires_review');
insert into public.daily_facts (slug, title, body, jurisdiction, status, country, verification_status)
values ('forced-fact-0044', 'A forced fact.',
        'This fact was forced to published without a sign-off and must never reach a learner at all.',
        'VIC', 'published', 'AU', 'requires_review');
set local session_replication_role = origin;

select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
              where question_id = 'cccc0044-0000-0000-0000-000000000002'),
  'the delivery view gives out only signed-off questions, whatever the status says');
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.daily_facts where slug = 'forced-fact-0044'),
  'a learner reads only signed-off daily facts, whatever the status says');
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
              where question_id = 'cccc0044-0000-0000-0000-000000000002'),
  'a learner never receives an unsigned question');
reset role;

-- -----------------------------------------------------------------------------
-- 0045: a deleted account loses access in the database, whatever Auth does
-- -----------------------------------------------------------------------------
-- The promises: the erasure ends every session in its own transaction; a
-- deleted caller is refused by the pre-request check and by a restrictive
-- policy on every table; the deletion is a recorded job nobody signed in can
-- read; the person's own work-board text goes unless kept for supervision;
-- old work-board text goes after the retention period; and linked
-- certification records wait for an administrator's decision.
reset role;
set local request.jwt.claim.sub = '';

-- Supabase Auth's own tables are not in the plain test bed. Stand-ins with
-- the columns the erasure touches (refresh_tokens.user_id is text there).
create table if not exists auth.sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null,
  created_at timestamptz default now()
);
create table if not exists auth.refresh_tokens (
  id bigserial primary key,
  token varchar(255),
  user_id varchar(255),
  session_id uuid,
  revoked boolean default false
);

insert into auth.users (id, email, raw_user_meta_data)
values ('eeee0045-0000-0000-0000-000000000001', 'rosa@example.test', '{"display_name":"Rosa Rivera","country":"MY"}'),
       ('eeee0045-0000-0000-0000-000000000002', 'stays@example.test', '{"display_name":"Sam Stays","country":"MY"}');

insert into auth.sessions (id, user_id)
values ('5e550045-0000-0000-0000-000000000001', 'eeee0045-0000-0000-0000-000000000001'),
       ('5e550045-0000-0000-0000-000000000002', 'eeee0045-0000-0000-0000-000000000002');
insert into auth.refresh_tokens (token, user_id, session_id)
values ('rt-rosa', 'eeee0045-0000-0000-0000-000000000001', '5e550045-0000-0000-0000-000000000001'),
       ('rt-sam', 'eeee0045-0000-0000-0000-000000000002', '5e550045-0000-0000-0000-000000000002');

insert into public.user_question_attempts
  (user_id, question_id, question_version_id, selected_option_ids, is_correct)
values ('eeee0045-0000-0000-0000-000000000001', 'cccccccc-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-000000000001', array['a'], true),
       ('eeee0045-0000-0000-0000-000000000002', 'cccccccc-0000-0000-0000-000000000001',
        'dddddddd-0000-0000-0000-000000000001', array['a'], true);

-- A piece of work with a thread: two messages from Rosa, a coach's reply that
-- names her, and a comment from each of them.
insert into public.work_posts (id, kind, title, published, posted_by)
values ('bbbb0045-0000-0000-0000-000000000001', 'task', 'Draft a letter 0045', false,
        '44444444-4444-4444-4444-444444444444');
insert into public.work_messages (id, post_id, thread_user_id, sender_id, body)
values ('a5500045-0000-0000-0000-000000000001', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000001', 'eeee0045-0000-0000-0000-000000000001',
        'I live at 4 Jalan Example and I am stuck.'),
       ('a5500045-0000-0000-0000-000000000002', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000001', 'eeee0045-0000-0000-0000-000000000001',
        'I filed it without checking the limitation date.'),
       ('a5500045-0000-0000-0000-000000000003', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000001', '44444444-4444-4444-4444-444444444444',
        'Thanks Rosa, see me before you file anything else.');
insert into public.work_comments (id, post_id, author_id, body)
values ('c5500045-0000-0000-0000-000000000001', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000001', 'Rosa here, is this due Friday?'),
       ('c5500045-0000-0000-0000-000000000002', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000002', 'Same question as Rosa.');

-- A register record for her, with two entries.
insert into public.certification_trainees (id, full_name, firm_name, notes)
values ('ce570045-0000-0000-0000-000000000001', 'Rosa Rivera', 'Other Firm', 'Rosa is quick on affidavits.');
insert into public.certification_entries (id, trainee_id, box_number, case_no, court_file_ref, note, grade)
values ('ce5e0045-0000-0000-0000-000000000001', 'ce570045-0000-0000-0000-000000000001', 3,
        'OF/2026/017', 'WA-22NCvC-1-01/2026', 'Rosa drafted the whole bundle.', 'l2_assisted'),
       ('ce5e0045-0000-0000-0000-000000000002', 'ce570045-0000-0000-0000-000000000001', 4,
        'OF/2026/018', '', 'Second draft needed.', 'l3_independent');

-- The structure ---------------------------------------------------------------

select pg_temp.expect(
  (select relrowsecurity from pg_class where oid = 'public.account_erasures'::regclass)
  and (select relrowsecurity from pg_class where oid = 'public.erasure_review_items'::regclass)
  and not has_table_privilege('authenticated', 'public.account_erasures', 'select')
  and not has_table_privilege('anon', 'public.account_erasures', 'select')
  and not has_table_privilege('authenticated', 'public.erasure_review_items', 'select')
  and not has_table_privilege('anon', 'public.erasure_review_items', 'select')
  and not exists (select 1 from pg_policies
                  where schemaname = 'public'
                    and tablename in ('account_erasures', 'erasure_review_items')
                    and permissive = 'PERMISSIVE'),
  'deletion jobs and review items are for the server only: no table right and no policy for anybody signed in');

select pg_temp.expect(
  not exists (
    select 1
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'p') and c.relrowsecurity
       and not exists (
         select 1 from pg_policies p
          where p.schemaname = 'public' and p.tablename = c.relname
            and p.policyname = 'erased_account_refused'
            and p.permissive = 'RESTRICTIVE' and p.cmd = 'ALL'
            and p.roles = '{authenticated}'))
  and (select count(*) >= 40
         from pg_policies
        where schemaname = 'public' and policyname = 'erased_account_refused'),
  'every table with row level security refuses a deleted account, with a restrictive policy');
select pg_temp.expect(
  exists (select 1 from pg_policies
          where schemaname = 'storage' and tablename = 'objects'
            and policyname = 'erased_account_refused' and permissive = 'RESTRICTIVE' and cmd = 'ALL'),
  'and so do stored files');

select pg_temp.expect(
  has_function_privilege('anon', 'public.check_request()', 'execute')
  and has_function_privilege('authenticated', 'public.check_request()', 'execute')
  and has_function_privilege('authenticated', 'public.caller_erased()', 'execute')
  and (select prosecdef from pg_proc where oid = 'public.caller_erased()'::regprocedure)
  and has_function_privilege('service_role', 'public.erase_account(uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.erase_account(uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.revoke_account_sessions(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.redact_expired_work_board(integer)', 'execute')
  and not has_function_privilege('authenticated', 'public.redact_work_board_record(text, uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.decide_erasure_review_item(uuid, text, text, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.close_erasure_review(uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.erasure_identifying_records(uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.link_certification_trainee(uuid, uuid, uuid)', 'execute')
  and not has_function_privilege('anon', 'public.redact_expired_work_board(integer)', 'execute')
  and not has_function_privilege('service_role', 'public.refuse_erased_callers()', 'execute')
  and not has_function_privilege('service_role', 'public.register_request_check()', 'execute'),
  'everybody can be checked at the door; only the server deletes, redacts, links and reviews');

-- On a Supabase project PostgREST runs check_request before every request.
do $$
begin
  if not exists (select 1 from pg_roles where rolname = 'authenticator') then
    create role authenticator nologin noinherit;
  end if;
end
$$;
select pg_temp.expect(public.register_request_check(),
  'where the authenticator role exists, the check is registered');
select pg_temp.expect(
  exists (
    select 1 from pg_db_role_setting s join pg_roles r on r.oid = s.setrole
     where r.rolname = 'authenticator'
       and 'pgrst.db_pre_request=public.check_request' = any (s.setconfig)),
  'PostgREST is told to run the deleted-account check before every request');

-- Before anybody is deleted, the door lets everybody through.
set local role anon;
set local request.jwt.claim.sub = '';
select pg_temp.expect((select true from (select public.check_request()) passed) and not public.caller_erased(),
  'somebody signed out passes the check');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0045-0000-0000-0000-000000000001';
select pg_temp.expect((select true from (select public.check_request()) passed) and not public.caller_erased(),
  'an ordinary signed-in learner passes the check');
set local request.jwt.claim.sub = 'eeee0045-0000-0000-0000-0000000000ff';
select pg_temp.expect((select true from (select public.check_request()) passed),
  'a signed-in caller with no profile passes the check rather than taking the site down');
set local request.jwt.claim.sub = 'not-a-uuid';
select pg_temp.expect((select true from (select public.check_request()) passed),
  'a malformed claim does not take the site down either');
set local request.jwt.claim.sub = 'eeee0045-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select count(*) = 1 from public.profiles where id = 'eeee0045-0000-0000-0000-000000000002'),
  'the restrictive policy leaves an ordinary learner their own profile');
insert into storage.objects (bucket_id, name, owner)
values ('avatars', 'eeee0045-0000-0000-0000-000000000002/avatar.png', 'eeee0045-0000-0000-0000-000000000002');
select pg_temp.expect(true, 'and lets them put a photo in their own folder');
reset role;
set local request.jwt.claim.sub = '';

-- Kept for supervision: a coach or administrator, with a reason -----------------

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect_failure(
  $$update public.work_messages set kept_for_supervision = true,
      kept_by = '44444444-4444-4444-4444-444444444444', kept_reason = 'Needed for her file review'
    where id = 'a5500045-0000-0000-0000-000000000002'$$,
  'not even a coach marks a message kept through the API: the server does, after its check');
reset role;
set local role service_role;
select pg_temp.expect_failure(
  $$update public.work_messages set kept_for_supervision = true,
      kept_by = '44444444-4444-4444-4444-444444444444', kept_reason = ''
    where id = 'a5500045-0000-0000-0000-000000000002'$$,
  'a message is kept for supervision only with a reason');
select pg_temp.expect_failure(
  $$update public.work_messages set kept_for_supervision = true,
      kept_by = 'eeee0045-0000-0000-0000-000000000002', kept_reason = 'I want it kept'
    where id = 'a5500045-0000-0000-0000-000000000002'$$,
  'and only a coach or administrator decides it');
update public.work_messages
   set kept_for_supervision = true,
       kept_by = '44444444-4444-4444-4444-444444444444',
       kept_reason = 'The limitation slip is a supervision matter on her file'
 where id = 'a5500045-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select kept_for_supervision and kept_at is not null and body like 'I filed it%'
     from public.work_messages where id = 'a5500045-0000-0000-0000-000000000002'),
  'a coach marks a message kept for supervision, and when is recorded');
select pg_temp.expect_failure(
  $$update public.work_messages set body = 'Rewritten'
    where id = 'a5500045-0000-0000-0000-000000000001'$$,
  'the server cannot rewrite a message');
select set_config('app.redacting', 'on', true);
select pg_temp.expect_failure(
  $$update public.work_messages set body = public.redacted_text('review'),
      redacted_at = now(), redacted_reason = 'review'
    where id = 'a5500045-0000-0000-0000-000000000001'$$,
  'nor remove its text by setting the redacting flag itself');
select set_config('app.redacting', '', true);
reset role;

-- Linking the register to her account: an administrator, through the server.
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect_failure(
  $$update public.certification_trainees set profile_id = 'eeee0045-0000-0000-0000-000000000001'
    where id = 'ce570045-0000-0000-0000-000000000001'$$,
  'a coach cannot link a register record to an account');
reset role;
set local role service_role;
select pg_temp.expect_failure(
  $$select public.link_certification_trainee('ce570045-0000-0000-0000-000000000001',
      'eeee0045-0000-0000-0000-000000000001', '44444444-4444-4444-4444-444444444444')$$,
  'linking is an administrator''s, not a coach''s');
select pg_temp.expect_failure(
  $$select public.link_certification_trainee('ce570045-0000-0000-0000-000000000001',
      '44444444-4444-4444-4444-444444444444', '33333333-3333-3333-3333-333333333333')$$,
  'a register record is never linked to a member of staff');
select public.link_certification_trainee('ce570045-0000-0000-0000-000000000001',
  'eeee0045-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333');
select pg_temp.expect(
  (select profile_id = 'eeee0045-0000-0000-0000-000000000001'
     from public.certification_trainees where id = 'ce570045-0000-0000-0000-000000000001'),
  'an administrator links a register record to the trainee''s account');

-- The erasure ------------------------------------------------------------------

select pg_temp.expect(
  public.erase_account('eeee0045-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333')
    = '{}'::text[],
  'the server erases the account, naming who asked');
reset role;

select pg_temp.expect(
  not exists (select 1 from auth.sessions where user_id = 'eeee0045-0000-0000-0000-000000000001')
  and not exists (select 1 from auth.refresh_tokens where user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'every session and refresh token of the deleted account is gone, in the same transaction');
select pg_temp.expect(
  exists (select 1 from auth.sessions where user_id = 'eeee0045-0000-0000-0000-000000000002')
  and exists (select 1 from auth.refresh_tokens where user_id = 'eeee0045-0000-0000-0000-000000000002'),
  'and nobody else''s');

select pg_temp.expect(
  (select requested_by = '33333333-3333-3333-3333-333333333333'
          and former_display_name = 'Rosa Rivera'
          and database_done_at is not null and sessions_done_at is not null
          and auth_done_at is null and storage_done_at is null and completed_at is null
          and review_closed_at is null
     from public.account_erasures where user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'the deletion is recorded as a job: who asked, the database and sessions done, sign-in and files still to do');

select pg_temp.expect(
  (select body = 'Removed when the account was deleted.' and redacted_reason = 'erasure' and redacted_at is not null
     from public.work_messages where id = 'a5500045-0000-0000-0000-000000000001')
  and (select body = 'Removed when the account was deleted.'
         from public.work_comments where id = 'c5500045-0000-0000-0000-000000000001'),
  'her own work-board messages and comments are replaced with a notice');
select pg_temp.expect(
  (select body like 'I filed it%' and redacted_at is null
     from public.work_messages where id = 'a5500045-0000-0000-0000-000000000002'),
  'except a message a coach kept for supervision');
select pg_temp.expect(
  (select body like 'Thanks Rosa%' from public.work_messages where id = 'a5500045-0000-0000-0000-000000000003')
  and (select body = 'Same question as Rosa.' from public.work_comments where id = 'c5500045-0000-0000-0000-000000000002'),
  'other people''s words are left for the review, not removed blindly');

select pg_temp.expect(
  (select count(*) = 3 and count(*) filter (where decision is null) = 3
     from public.erasure_review_items where user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'the linked register record and each of its entries wait for an administrator''s decision');

-- The deleted account at the door ------------------------------------------------

set local role authenticated;
set local request.jwt.claim.sub = 'eeee0045-0000-0000-0000-000000000001';
select pg_temp.expect(public.caller_erased(), 'the database knows the caller is a deleted account');
do $$
begin
  perform public.check_request();
  raise exception 'FAIL  the pre-request check let a deleted account through';
exception when insufficient_privilege then
  raise notice 'PASS  the pre-request check refuses a deleted account, as permission denied (42501)';
end
$$;
select pg_temp.expect(
  not exists (select 1 from public.profiles where id = 'eeee0045-0000-0000-0000-000000000001')
  and not exists (select 1 from public.user_question_attempts where user_id = 'eeee0045-0000-0000-0000-000000000001')
  and not exists (select 1 from public.work_messages where thread_user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'a deleted account with a still-valid token reads nothing, not even its own rows');
select pg_temp.expect_failure(
  $$insert into public.work_comments (post_id, author_id, body)
    values ('eeee0026-0000-0000-0000-000000000001', 'eeee0045-0000-0000-0000-000000000001', 'Still here')$$,
  'nor writes anything');
select pg_temp.expect_failure(
  $$insert into storage.objects (bucket_id, name, owner)
    values ('avatars', 'eeee0045-0000-0000-0000-000000000001/avatar.png', 'eeee0045-0000-0000-0000-000000000001')$$,
  'nor puts a file in storage, even in its own folder');
select pg_temp.expect(
  not exists (select 1 from storage.objects where bucket_id = 'avatars'),
  'nor reads anybody''s stored photo');
set local request.jwt.claim.sub = 'eeee0045-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select true from (select public.check_request()) passed)
  and (select count(*) = 1 from public.profiles where id = 'eeee0045-0000-0000-0000-000000000002')
  and exists (select 1 from storage.objects where bucket_id = 'avatars'),
  'while everybody else carries on as before');
reset role;
set local request.jwt.claim.sub = '';

-- The job is the server's alone, and holds to its own rules.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect_failure($$select * from public.account_erasures$$,
  'not even an administrator reads deletion jobs through the API');
select pg_temp.expect_failure($$select * from public.erasure_review_items$$,
  'nor review items');
reset role;
set local role anon;
select pg_temp.expect_failure($$select * from public.account_erasures$$,
  'nor anybody signed out');
reset role;
set local role service_role;
select pg_temp.expect_failure(
  $$update public.account_erasures set completed_at = now()
    where user_id = 'eeee0045-0000-0000-0000-000000000001'$$,
  'a deletion cannot be marked complete while a step is unfinished');
update public.account_erasures set auth_done_at = now(), storage_done_at = now(), attempts = 1
 where user_id = 'eeee0045-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$update public.account_erasures set storage_done_at = null
    where user_id = 'eeee0045-0000-0000-0000-000000000001'$$,
  'a finished step stays finished');
select pg_temp.expect_failure(
  $$update public.account_erasures set former_display_name = 'Somebody Else'
    where user_id = 'eeee0045-0000-0000-0000-000000000001'$$,
  'the former name is never rewritten');
update public.account_erasures set completed_at = now()
 where user_id = 'eeee0045-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select completed_at is not null from public.account_erasures
    where user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'once every step is done the deletion is complete');

-- Erasing again changes nothing it already did.
select public.erase_account('eeee0045-0000-0000-0000-000000000001', null);
select pg_temp.expect(
  (select count(*) = 3 from public.erasure_review_items where user_id = 'eeee0045-0000-0000-0000-000000000001')
  and (select former_display_name = 'Rosa Rivera' and requested_by = '33333333-3333-3333-3333-333333333333'
         from public.account_erasures where user_id = 'eeee0045-0000-0000-0000-000000000001')
  and (select body like 'I filed it%' from public.work_messages where id = 'a5500045-0000-0000-0000-000000000002'),
  'erasing again queues nothing twice and keeps the name, the requester and the kept message');

-- The review --------------------------------------------------------------------

select pg_temp.expect(
  exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
           where kind = 'own_message' and record_id = 'a5500045-0000-0000-0000-000000000002' and can_redact)
  and exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
               where kind = 'mention_message' and record_id = 'a5500045-0000-0000-0000-000000000003')
  and exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
               where kind = 'mention_comment' and record_id = 'c5500045-0000-0000-0000-000000000002')
  and exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
               where kind = 'certification_entry' and not can_redact)
  and not exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
                   where record_id = 'a5500045-0000-0000-0000-000000000001'),
  'the review lists what may still identify her: the kept message, words naming her, the register');

select pg_temp.expect_failure(
  $$select public.redact_work_board_record('message', 'a5500045-0000-0000-0000-000000000003',
      '44444444-4444-4444-4444-444444444444')$$,
  'only an administrator removes text on review');
select pg_temp.expect(
  public.redact_work_board_record('message', 'a5500045-0000-0000-0000-000000000003',
    '33333333-3333-3333-3333-333333333333'),
  'an administrator removes a message that names her');
select pg_temp.expect(
  (select body = 'Removed by an administrator to protect personal information.'
              and redacted_by = '33333333-3333-3333-3333-333333333333'
         from public.work_messages where id = 'a5500045-0000-0000-0000-000000000003'),
  'the notice replaces it, and who removed it is recorded');
select pg_temp.expect(
  public.redact_work_board_record('message', 'a5500045-0000-0000-0000-000000000002',
    '33333333-3333-3333-3333-333333333333'),
  'on review an administrator may remove even a message kept for supervision');

select pg_temp.expect_failure(
  $$select public.close_erasure_review('eeee0045-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333')$$,
  'the review does not close while a register record is undecided');
select pg_temp.expect_failure(
  $$select public.decide_erasure_review_item(
      (select id from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000002'),
      'retain', '', '33333333-3333-3333-3333-333333333333')$$,
  'retaining a record needs a reason');
select pg_temp.expect_failure(
  $$select public.decide_erasure_review_item(
      (select id from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000002'),
      'redact', null, '44444444-4444-4444-4444-444444444444')$$,
  'a coach does not decide a review item');
select public.decide_erasure_review_item(
  (select id from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000002'),
  'retain', 'Regulatory record of supervised work', '33333333-3333-3333-3333-333333333333');
select public.decide_erasure_review_item(
  (select id from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000001'),
  'redact', null, '33333333-3333-3333-3333-333333333333');
select pg_temp.expect(
  (select case_no = 'Removed' and court_file_ref = '' and note = ''
          and box_number = 3 and grade = 'l2_assisted' and date_in is not null
     from public.certification_entries where id = 'ce5e0045-0000-0000-0000-000000000001')
  and (select case_no = 'OF/2026/018' and note = 'Second draft needed.'
         from public.certification_entries where id = 'ce5e0045-0000-0000-0000-000000000002'),
  'redacting an entry clears its free text and keeps the grade, box and dates; a retained one is untouched');
select pg_temp.expect(
  (select decision = 'retain' and reason = 'Regulatory record of supervised work'
          and decided_by = '33333333-3333-3333-3333-333333333333' and decided_at is not null
     from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000002'),
  'the decision, who made it, when and why are recorded');
select pg_temp.expect_failure(
  $$select public.decide_erasure_review_item(
      (select id from public.erasure_review_items where certification_entry_id = 'ce5e0045-0000-0000-0000-000000000002'),
      'redact', null, '33333333-3333-3333-3333-333333333333')$$,
  'a decision is made once');
select public.decide_erasure_review_item(
  (select id from public.erasure_review_items where certification_trainee_id = 'ce570045-0000-0000-0000-000000000001'),
  'redact', null, '33333333-3333-3333-3333-333333333333');
select pg_temp.expect(
  (select full_name = 'Deleted account' and notes = '' and firm_name = 'Other Firm'
     from public.certification_trainees where id = 'ce570045-0000-0000-0000-000000000001'),
  'redacting the register record removes her name and the notes about her');

select public.close_erasure_review('eeee0045-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333');
select pg_temp.expect(
  (select review_closed_at is not null and former_display_name is null
          and review_closed_by = '33333333-3333-3333-3333-333333333333'
     from public.account_erasures where user_id = 'eeee0045-0000-0000-0000-000000000001'),
  'once every record is decided the review closes, and her former name is cleared');
select pg_temp.expect(
  not exists (select 1 from public.erasure_identifying_records('eeee0045-0000-0000-0000-000000000001')
               where kind like 'mention%'),
  'with the name gone, nothing searches for it any more');
select pg_temp.expect_failure(
  $$update public.account_erasures set review_closed_at = null
    where user_id = 'eeee0045-0000-0000-0000-000000000001'$$,
  'a closed review stays closed');
select pg_temp.expect_failure(
  $$select public.link_certification_trainee('ce570045-0000-0000-0000-000000000001',
      'eeee0045-0000-0000-0000-000000000001', '33333333-3333-3333-3333-333333333333')$$,
  'nothing new is linked to a deleted account once its review is closed');
reset role;

-- The retention period ----------------------------------------------------------
-- A piece of work that closed thirty months ago, and its thread, backdated
-- past the triggers that stamp the dates.
set local session_replication_role = replica;
insert into public.work_posts (id, kind, title, published, created_at)
values ('bbbb0045-0000-0000-0000-000000000002', 'task', 'An old piece of work 0045', false,
        now() - interval '30 months');
insert into public.work_messages (id, post_id, thread_user_id, sender_id, body, sent_at)
values ('a5500045-0000-0000-0000-000000000011', 'bbbb0045-0000-0000-0000-000000000002',
        'eeee0045-0000-0000-0000-000000000002', 'eeee0045-0000-0000-0000-000000000002',
        'An old question about my own family.', now() - interval '30 months'),
       ('a5500045-0000-0000-0000-000000000012', 'bbbb0045-0000-0000-0000-000000000002',
        'eeee0045-0000-0000-0000-000000000002', '44444444-4444-4444-4444-444444444444',
        'Kept: the supervision note on this file.', now() - interval '30 months');
insert into public.work_comments (id, post_id, author_id, body, created_at)
values ('c5500045-0000-0000-0000-000000000011', 'bbbb0045-0000-0000-0000-000000000002',
        'eeee0045-0000-0000-0000-000000000002', 'An old comment.', now() - interval '30 months');
set local session_replication_role = origin;
update public.work_messages
   set kept_for_supervision = true, kept_by = '33333333-3333-3333-3333-333333333333',
       kept_reason = 'Needed for the supervision record'
 where id = 'a5500045-0000-0000-0000-000000000012';
-- A recent message on the current piece of work, which must stay.
insert into public.work_messages (id, post_id, thread_user_id, sender_id, body)
values ('a5500045-0000-0000-0000-000000000013', 'bbbb0045-0000-0000-0000-000000000001',
        'eeee0045-0000-0000-0000-000000000002', 'eeee0045-0000-0000-0000-000000000002',
        'A question from this week.');

select pg_temp.expect(
  public.work_post_closed_at('bbbb0045-0000-0000-0000-000000000002') < now() - interval '29 months'
  and public.work_post_closed_at('bbbb0045-0000-0000-0000-000000000001') > now() - interval '1 day',
  'a piece of work closes at its last activity');

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect_failure($$select public.redact_expired_work_board(24)$$,
  'only the server applies the retention period');
reset role;
set local role service_role;
select pg_temp.expect_failure($$select public.redact_expired_work_board(0)$$,
  'the retention period is at least a month');
select pg_temp.expect(public.redact_expired_work_board(24) = 2,
  'the server applies the retention period');
reset role;
select pg_temp.expect(
  (select body = 'Removed at the end of the retention period.' and redacted_reason = 'retention'
     from public.work_messages where id = 'a5500045-0000-0000-0000-000000000011')
  and (select body = 'Removed at the end of the retention period.'
         from public.work_comments where id = 'c5500045-0000-0000-0000-000000000011'),
  'messages and comments on work that closed more than the period ago are replaced with a notice');
select pg_temp.expect(
  (select body like 'Kept:%' and redacted_at is null
     from public.work_messages where id = 'a5500045-0000-0000-0000-000000000012')
  and (select body = 'A question from this week.'
         from public.work_messages where id = 'a5500045-0000-0000-0000-000000000013'),
  'a message kept for supervision, and anything on current work, stays');
set local role service_role;
select pg_temp.expect(public.redact_expired_work_board(24) = 0,
  'running it again changes nothing');
reset role;
set local request.jwt.claim.sub = '';

-- -----------------------------------------------------------------------------
-- 0046: lessons, court maps and the rest reach learners only once signed off
-- -----------------------------------------------------------------------------
-- The promise: a court map or essay topic is signed off only by a coach or an
-- administrator, in their own name, at the database's time, once per wording,
-- and the record is never changed or removed; nobody reaches the records
-- through the database. A learner receives the lawyer's approach to a matter
-- only while the matter's current wording is signed off, reads a matter only
-- when it is published and signed off, and reads no unsigned legal sources.
reset role;
set local request.jwt.claim.sub = '';
insert into public.content_signoffs (content_key, content_hash, signed_by, signed_at)
values ('courts-my', repeat('a', 64), '44444444-4444-4444-4444-444444444444',
        timestamptz '2001-01-01 00:00:00+00');
select pg_temp.expect(
  (select signed_at > timestamptz '2020-01-01' from public.content_signoffs
   where content_key = 'courts-my'),
  'a court map sign-off carries the time it was actually given');
insert into public.content_signoffs (content_key, content_hash, signed_by)
values ('courts-au', repeat('a', 64), '33333333-3333-3333-3333-333333333333');
select pg_temp.expect(
  (select count(*) = 2 from public.content_signoffs),
  'a coach or an administrator signs off a court map');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('courts-my', repeat('b', 64), '11111111-1111-1111-1111-111111111111')$$,
  'a learner cannot sign off a court map, even through the server');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('courts-my', repeat('b', 64), 'aaaa0037-0000-0000-0000-000000000001')$$,
  'a firm administrator who is not a lawyer signs off no court map');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('courts-my', repeat('a', 64), '44444444-4444-4444-4444-444444444444')$$,
  'one sign-off per wording of a court map');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('courts-my', 'not-a-hash', '44444444-4444-4444-4444-444444444444')$$,
  'a court map sign-off is pinned to a real fingerprint of the wording');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('Courts MY!', repeat('c', 64), '44444444-4444-4444-4444-444444444444')$$,
  'a sign-off names its content in the agreed form');
select pg_temp.expect_failure(
  $$update public.content_signoffs set content_hash = repeat('c', 64) where content_key = 'courts-my'$$,
  'a court map sign-off cannot be moved to other wording');
select pg_temp.expect_failure(
  $$delete from public.content_signoffs$$,
  'a court map sign-off cannot be deleted, even by the server');
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('essay-pleadings-au-my', repeat('d', 64), '44444444-4444-4444-4444-444444444444')$$,
  'nobody signs off a court map or essay topic in somebody else''s name');
set local request.jwt.claim.sub = '';

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect_failure(
  $$select count(*) from public.content_signoffs$$,
  'court map sign-offs are read through the server, not the database');
select pg_temp.expect_failure(
  $$insert into public.content_signoffs (content_key, content_hash, signed_by)
    values ('courts-my', repeat('e', 64), '44444444-4444-4444-4444-444444444444')$$,
  'nobody signs off a court map from the browser, coaches included');
reset role;

-- The lawyer's approach to a matter. At this point test-statutory-demand has
-- been reworded since hafiz handed in (its sign-off was cleared above).
set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select count(*) from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001')) = 0,
  'a learner does not receive the lawyer''s approach once the matter''s wording has lost its sign-off');
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  (select model_answer from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001'))
    = 'MODEL ANSWER TEXT',
  'staff still read an unsigned lawyer''s approach, to review it');
reset role;

update public.matters set verified_by = '44444444-4444-4444-4444-444444444444'
 where slug = 'test-statutory-demand';
set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select model_answer from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001'))
    = 'MODEL ANSWER TEXT',
  'signed off again, the learner who handed in sees the lawyer''s approach');
reset role;

update public.matters set review_flagged = true, review_note = 'Check the time limit.'
 where slug = 'test-statutory-demand';
set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  (select count(*) from public.matter_model_answer('aaaa0027-0000-0000-0000-000000000001')) = 0,
  'a flagged matter''s lawyer''s approach is not given to learners');
reset role;

-- Defence in depth: even a matter forced to published without a sign-off
-- (the check that normally refuses it taken away for the test) is not read
-- by a learner.
alter table public.matters drop constraint matters_published_only_when_verified;
update public.matters set review_flagged = false, verified_by = null, published = true
 where slug = 'test-statutory-demand';
set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.matters where slug = 'test-statutory-demand'),
  'a learner never reads a matter that is not signed off, whatever it says about publishing');
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  exists (select 1 from public.matters where slug = 'test-statutory-demand'),
  'staff still read a matter that is not signed off, to review it');
reset role;
update public.matters set published = false where slug = 'test-statutory-demand';
alter table public.matters
  add constraint matters_published_only_when_verified check (
    not published or (verified_by is not null and not review_flagged)
  );

-- Legal sources carry no sign-off: staff only.
insert into public.legal_sources (id, title, citation, jurisdiction)
values ('5ce50046-0000-0000-0000-000000000001', 'Rules of Court 2012', 'P.U.(A) 205/2012', 'MY_GENERAL');
set local role authenticated;
set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.legal_sources),
  'a learner reads no unsigned legal sources');
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  exists (select 1 from public.legal_sources where id = '5ce50046-0000-0000-0000-000000000001'),
  'staff read the legal sources');
reset role;

-- 0047: a staff role counts only once the code has been typed ------------------
-- Supabase puts aal1 (password alone) or aal2 (code typed) in every token.

reset role;
set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","aal":"aal1","role":"authenticated"}';
select pg_temp.expect(not public.is_coach(), 'a coach with a password alone is not staff to the database');
select pg_temp.expect(
  not exists (select 1 from public.certification_trainees),
  'a coach with a password alone cannot read the certification register');
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","aal":"aal1","role":"authenticated"}';
select pg_temp.expect(not public.is_admin() and not public.is_firm_admin(),
  'an administrator with a password alone is not an administrator to the database');
select pg_temp.expect(
  (select count(*) from public.profiles) = 1,
  'an administrator with a password alone reads only their own profile');
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","aal":"aal2","role":"authenticated"}';
select pg_temp.expect(public.is_admin() and public.is_coach() and public.is_firm_admin(),
  'once the code is typed the administrator counts as one');
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","aal":"aal2","role":"authenticated"}';
select pg_temp.expect(public.is_coach(), 'once the code is typed the coach counts as one');
set local request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
set local request.jwt.claims = '{"sub":"22222222-2222-2222-2222-222222222222","aal":"aal2","role":"authenticated"}';
select pg_temp.expect(not public.is_coach() and not public.is_admin(),
  'typing a code makes nobody staff who is not');
reset role;
set local request.jwt.claims = '';

-- 0048: the sign-off guard does not read auth.users itself ---------------------
-- Real Supabase does not let the server's role read auth.users, and Postgres
-- checks that when it plans the guard, whether or not the lookup runs.
select pg_temp.expect(
  (select prosrc from pg_proc where proname = 'guard_signoff') not like '%auth.users%',
  'the sign-off guard looks accounts up through account_exists, never auth.users directly');
select pg_temp.expect(
  has_function_privilege('service_role', 'public.account_exists(uuid)', 'execute')
  and has_function_privilege('authenticated', 'public.account_exists(uuid)', 'execute')
  and not has_function_privilege('anon', 'public.account_exists(uuid)', 'execute'),
  'everybody who may update signed content may run the account lookup, and nobody signed out');
select pg_temp.expect(
  (select prosecdef from pg_proc where proname = 'account_exists'),
  'the account lookup runs as its owner, who may read auth.users');

-- 0049: a record of every nightly deletion check ------------------------------
-- The route answers 200 only when nothing is unfinished and writes a row for
-- every run. The rows are the server's alone and are never rewritten.

reset role;
set local request.jwt.claim.sub = '';
set local request.jwt.claims = '';
select pg_temp.expect(
  (select relrowsecurity from pg_class where oid = 'public.operational_runs'::regclass)
  and not has_table_privilege('authenticated', 'public.operational_runs', 'select')
  and not has_table_privilege('authenticated', 'public.operational_runs', 'insert')
  and not has_table_privilege('authenticated', 'public.operational_runs', 'update')
  and not has_table_privilege('authenticated', 'public.operational_runs', 'delete')
  and not has_table_privilege('anon', 'public.operational_runs', 'select')
  and not has_table_privilege('anon', 'public.operational_runs', 'insert')
  and not has_table_privilege('anon', 'public.operational_runs', 'update')
  and not has_table_privilege('anon', 'public.operational_runs', 'delete')
  and not exists (select 1 from pg_policies
                  where schemaname = 'public' and tablename = 'operational_runs'
                    and permissive = 'PERMISSIVE'),
  'nightly run records are for the server only: no table right and no policy for anybody signed in or out');
select pg_temp.expect(
  exists (select 1 from pg_policies
           where schemaname = 'public' and tablename = 'operational_runs'
             and policyname = 'erased_account_refused' and permissive = 'RESTRICTIVE'),
  'run records carry the rule refusing a deleted account, like every other table');
select pg_temp.expect(
  has_table_privilege('service_role', 'public.operational_runs', 'select')
  and has_table_privilege('service_role', 'public.operational_runs', 'insert')
  and not has_table_privilege('service_role', 'public.operational_runs', 'update')
  and not has_table_privilege('service_role', 'public.operational_runs', 'delete')
  and not has_table_privilege('service_role', 'public.operational_runs', 'truncate'),
  'the server may read and add run records, and nothing else');

set local role service_role;
insert into public.operational_runs
  (job, started_at, finished_at, status, outstanding, tried, completed, still_failing,
   not_attempted, repeatedly_failing, oldest_outstanding_hours, alert_sent, alert_error)
values
  ('erasure-retry', now() - interval '2 minutes', now(), 'escalate', 3, 1, 0, 1, 2, 1, 80, false,
   'The webhook answered 500.'),
  ('erasure-retry', now() - interval '1 minute', now(), 'ok', 0, 3, 3, 0, 0, 0, null, true, null);
select pg_temp.expect(
  (select count(*) from public.operational_runs where job = 'erasure-retry') = 2,
  'the server records each nightly run');
select pg_temp.expect_failure(
  $$update public.operational_runs set status = 'ok', outstanding = 0 where status = 'escalate'$$,
  'a run record cannot be changed afterwards, even by the server');
select pg_temp.expect_failure(
  $$delete from public.operational_runs$$,
  'a run record cannot be deleted, even by the server');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), 'ok', 2, 0, 0)$$,
  'a run is recorded as ok only when nothing was left unfinished');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), 'ok', null, 0, 0)$$,
  'a run whose unfinished deletions could not be read is never recorded as ok');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), 'fine', 0, 0, 0)$$,
  'a run''s level is ok, warning or escalate and nothing else');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed, not_attempted)
    values ('erasure-retry', now(), 'escalate', 1, 0, 0, -1)$$,
  'a run''s counts are never negative');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), 'warning', 1, 1, 2)$$,
  'a run never finishes more deletions than it tried');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, finished_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), now() - interval '1 hour', 'ok', 0, 0, 0)$$,
  'a run never finishes before it started');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('Erasure Retry!', now(), 'ok', 0, 0, 0)$$,
  'a run names its job in the agreed form');
reset role;
select pg_temp.expect_failure(
  $$update public.operational_runs set alert_sent = true$$,
  'nor can the table''s owner change a run record');
select pg_temp.expect_failure(
  $$delete from public.operational_runs$$,
  'nor delete one');
select pg_temp.expect_failure(
  $$truncate public.operational_runs$$,
  'nor empty the table');

set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","aal":"aal2","role":"authenticated"}';
select pg_temp.expect_failure(
  $$select count(*) from public.operational_runs$$,
  'not even an administrator reads run records through the API');
select pg_temp.expect_failure(
  $$insert into public.operational_runs (job, started_at, status, outstanding, tried, completed)
    values ('erasure-retry', now(), 'ok', 0, 0, 0)$$,
  'nobody signed in can add a run record, so "the check ran" cannot be forged from a browser');
reset role;
set local role anon;
select pg_temp.expect_failure(
  $$select count(*) from public.operational_runs$$,
  'nor anybody signed out');
reset role;
set local request.jwt.claim.sub = '';
set local request.jwt.claims = '';

-- Morning notes (0050) -----------------------------------------------------------
-- A few lines from the coach at the top of Today: in the coach's own name,
-- corrected only by them, never deleted, and shown only to the people meant.

set local role authenticated;
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
insert into public.morning_notes (id, body, for_date, country, trainees_only)
values
  ('ffff0050-0000-0000-0000-000000000001', 'Round 2 before nine, please.', current_date, 'MY', true),
  ('ffff0050-0000-0000-0000-000000000002', 'Everyone in Malaysia: read lesson 7.', current_date, 'MY', false),
  ('ffff0050-0000-0000-0000-000000000003', 'For both countries.', current_date, null, false);
select pg_temp.expect(
  (select count(*) from public.morning_notes where id::text like 'ffff0050%'
     and author_id = '44444444-4444-4444-4444-444444444444') = 3,
  'a coach''s morning note is in the coach''s own name');
select pg_temp.expect_failure(
  $$insert into public.morning_notes (body, for_date, author_id)
    values ('Not mine', current_date, '33333333-3333-3333-3333-333333333333')$$,
  'nobody writes a morning note in somebody else''s name');
select pg_temp.expect_failure(
  $$insert into public.morning_notes (body, for_date) values ('   ', current_date)$$,
  'a morning note has words in it');
update public.morning_notes set body = 'Round 2 before nine, please. Thank you.'
where id = 'ffff0050-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select body from public.morning_notes where id = 'ffff0050-0000-0000-0000-000000000001')
    = 'Round 2 before nine, please. Thank you.',
  'a coach can correct their own note');
select pg_temp.expect_failure(
  $$update public.morning_notes set author_id = '33333333-3333-3333-3333-333333333333'
    where id = 'ffff0050-0000-0000-0000-000000000001'$$,
  'a note cannot be moved into somebody else''s name');
-- Refused outright since 0051 took the right away; before, RLS found no row.
select pg_temp.expect_failure(
  $$delete from public.morning_notes where id = 'ffff0050-0000-0000-0000-000000000002'$$,
  'a coach''s delete of a morning note is refused');
select pg_temp.expect(
  exists (select 1 from public.morning_notes where id = 'ffff0050-0000-0000-0000-000000000002'),
  'a coach cannot delete a morning note');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select count(*) from public.morning_notes where id::text like 'ffff0050%') = 3,
  'a confirmed trainee in Malaysia reads the trainee note, the Malaysian one and the one for both');
select pg_temp.expect_failure(
  $$insert into public.morning_notes (body, for_date) values ('I am the coach now', current_date)$$,
  'a learner cannot write a morning note');
update public.morning_notes set body = 'Changed by a learner'
where id = 'ffff0050-0000-0000-0000-000000000003';
select pg_temp.expect(
  (select body from public.morning_notes where id = 'ffff0050-0000-0000-0000-000000000003') = 'For both countries.',
  'a learner cannot change a morning note');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000003';
select pg_temp.expect(
  (select string_agg(body, ',' order by body) from public.morning_notes where id::text like 'ffff0050%')
    = 'Everyone in Malaysia: read lesson 7.,For both countries.',
  'saying you are a trainee does not open a trainee-only note; a coach has to confirm you');

set local request.jwt.claim.sub = 'cccc0026-0000-0000-0000-000000000004';
select pg_temp.expect(
  (select string_agg(body, ',') from public.morning_notes where id::text like 'ffff0050%') = 'For both countries.',
  'an Australian learner sees no Malaysian note');
reset role;
set local request.jwt.claim.sub = '';

select pg_temp.expect_failure(
  $$delete from public.morning_notes where id = 'ffff0050-0000-0000-0000-000000000003'$$,
  'not even the server can delete a morning note');
select pg_temp.expect_failure(
  $$update public.morning_notes set author_id = '33333333-3333-3333-3333-333333333333'
    where id = 'ffff0050-0000-0000-0000-000000000003'$$,
  'nor move one into another name');
select pg_temp.expect_failure(
  $$truncate public.morning_notes$$,
  'nor empty the table of them');

-- Another member of staff, with the code typed, cannot rewrite a coach's note.
set local role authenticated;
set local request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
set local request.jwt.claims = '{"sub":"33333333-3333-3333-3333-333333333333","aal":"aal2","role":"authenticated"}';
select pg_temp.expect_failure(
  $$update public.morning_notes set body = 'Rewritten by a colleague'
    where id = 'ffff0050-0000-0000-0000-000000000003'$$,
  'another member of staff cannot rewrite a coach''s note, even with the code typed');
reset role;
set local request.jwt.claim.sub = '';
set local request.jwt.claims = '';

-- 0051: a lapsed sign-off stops content --------------------------------------
-- The 0038 Malaysian question and fact, signed off, published and readable by
-- the Malaysian learner above. On the day the sign-off runs out they go.
update public.question_versions set review_due_on = current_date
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;
update public.daily_facts set review_due_on = current_date where slug = 'my-fact-0038';

set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000001';
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
              where question_id = 'cccc0038-0000-0000-0000-000000000002'),
  'a question whose sign-off ran out today is no longer given to a learner');
select pg_temp.expect(
  not exists (select 1 from public.daily_facts where slug = 'my-fact-0038'),
  'nor a daily fact whose sign-off ran out today');
reset role;
set local role service_role;
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
              where question_id = 'cccc0038-0000-0000-0000-000000000002'),
  'nor does the server find it through the delivery view, which training reads');
reset role;

update public.question_versions set review_due_on = current_date + 1
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;
update public.daily_facts set review_due_on = current_date + 1 where slug = 'my-fact-0038';
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000001';
select pg_temp.expect(
  exists (select 1 from public.v_question_delivery
          where question_id = 'cccc0038-0000-0000-0000-000000000002')
  and exists (select 1 from public.daily_facts where slug = 'my-fact-0038'),
  'the day before it runs out, the question and the fact are still given out');
reset role;
set local request.jwt.claim.sub = '';

-- 0051: nobody the app runs as can empty a table, or delete the proof --------
select pg_temp.expect(
  not exists (
    select 1
    from pg_class c
    join pg_namespace n on n.oid = c.relnamespace,
         unnest(array['anon', 'authenticated', 'service_role']) as r(role)
    where n.nspname = 'public' and c.relkind in ('r', 'p')
      and has_table_privilege(r.role, c.oid, 'TRUNCATE')),
  'no table can be emptied by the website, a learner, a coach or the server');
select pg_temp.expect(
  not has_table_privilege('service_role', 'public.account_erasures', 'DELETE')
  and not has_table_privilege('service_role', 'public.erasure_review_items', 'DELETE')
  and not has_table_privilege('service_role', 'public.lesson_signoffs', 'DELETE')
  and not has_table_privilege('service_role', 'public.content_signoffs', 'DELETE')
  and not has_table_privilege('service_role', 'public.morning_notes', 'DELETE')
  and not has_table_privilege('authenticated', 'public.morning_notes', 'DELETE'),
  'the server cannot delete a deletion job, its review items, a sign-off or a morning note');
set local role service_role;
select pg_temp.expect_failure(
  $$delete from public.account_erasures$$,
  'the server cannot remove deletion jobs so the nightly check reports nothing outstanding');
select pg_temp.expect_failure(
  $$delete from public.content_signoffs$$,
  'nor wipe the record of who signed off a court map or essay');
reset role;

-- A deletion job cascades from its person in Supabase Auth, as the owner, so
-- the right alone is not enough: an unfinished one is refused by trigger.
insert into auth.users (id, email) values ('eeee0051-0000-0000-0000-000000000001', 'gone-0051@example.test');
insert into public.account_erasures (user_id) values ('eeee0051-0000-0000-0000-000000000001');
select pg_temp.expect_failure(
  $$delete from auth.users where id = 'eeee0051-0000-0000-0000-000000000001'$$,
  'deleting a person in Supabase Auth does not take their unfinished deletion job with them');
select pg_temp.expect(
  exists (select 1 from public.account_erasures where user_id = 'eeee0051-0000-0000-0000-000000000001'),
  'the unfinished job is still there to be finished and reported');
select pg_temp.expect(
  not has_table_privilege('service_role', 'public.certification_trainees', 'DELETE')
  and not has_table_privilege('service_role', 'public.certification_entries', 'DELETE'),
  'nor can the server delete a register record and so a review item about it');

-- The firm half and the learner's own record are kept, even from the server
-- and even when the person is deleted in Supabase Auth.
select pg_temp.expect(
  not exists (
    select 1 from unnest(array[
      'firm_module_acknowledgements', 'firm_step_declarations', 'firm_step_confirmations',
      'onboarding_decisions', 'homework_declarations', 'work_submissions',
      'certificates', 'matter_attempts']) as t(name),
      unnest(array['anon', 'authenticated', 'service_role']) as r(role)
    where has_table_privilege(r.role, 'public.' || t.name, 'DELETE')),
  'nobody the app runs as can delete an acknowledgement, declaration, decision, homework, hand-in, matter attempt or certificate');
insert into auth.users (id, email) values ('eeee0051-0000-0000-0000-000000000002', 'intern-0051@example.test');
insert into public.homework_declarations (user_id, day, task_slug)
values ('eeee0051-0000-0000-0000-000000000002', 1, 'day-1-0051');
do $$
begin
  delete from auth.users where id = 'eeee0051-0000-0000-0000-000000000002';
  raise exception 'FAIL  deleting an intern in Supabase Auth took their ticked homework with them';
exception when others then
  if sqlerrm not like 'This record is kept%' then
    raise exception 'FAIL  deleting an intern in Supabase Auth was refused, but not by the record trigger: %', sqlerrm;
  end if;
  raise notice 'PASS  deleting an intern in Supabase Auth does not take their ticked homework with them (the record trigger refused it)';
end;
$$;
select pg_temp.expect(
  (select count(distinct c.relname)
     from pg_trigger t
     join pg_class c on c.oid = t.tgrelid
     join pg_proc p on p.oid = t.tgfoid
    where p.proname = 'refuse_record_delete'
      and t.tgenabled = 'O'
      and (t.tgtype & 8) <> 0 and (t.tgtype & 1) = 1
      and c.relname in ('firm_module_acknowledgements', 'firm_step_declarations', 'firm_step_confirmations',
                        'onboarding_decisions', 'homework_declarations', 'work_submissions',
                        'certificates', 'matter_attempts')) = 8,
  'each of the eight kept tables refuses a deleted row by trigger, enabled, row by row');
select pg_temp.expect(
  exists (select 1 from public.homework_declarations where user_id = 'eeee0051-0000-0000-0000-000000000002'),
  'the homework record is still there');
set local role service_role;
select pg_temp.expect_failure(
  $$delete from public.homework_declarations where user_id = 'eeee0051-0000-0000-0000-000000000002'$$,
  'nor can the server delete it directly');
reset role;

-- 0052: a sign-off that runs out goes back to the queue, with a record --------
-- The 0038 Malaysian question and fact are signed, published and due
-- tomorrow (0051 above). A learner has answered the question.
update public.question_versions set verified_by = '44444444-4444-4444-4444-444444444444'
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;
insert into public.user_question_attempts
  (user_id, question_id, question_version_id, selected_option_ids, is_correct)
select 'aaaa0038-0000-0000-0000-000000000001', question_id, id, array['a'], true
  from public.question_versions
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;

-- Answering is claimed in one transaction against the content as it is at
-- that moment (claim_answer).
insert into public.training_sessions (id, user_id, kind)
values ('5e550052-0000-0000-0000-000000000001', 'aaaa0038-0000-0000-0000-000000000001', 'daily'),
       ('5e550052-0000-0000-0000-000000000002', 'aaaa0038-0000-0000-0000-000000000001', 'daily');
insert into public.training_session_questions (session_id, question_id, question_version_id, position)
select s.id, qv.question_id, qv.id, 0
  from public.question_versions qv,
       (values ('5e550052-0000-0000-0000-000000000001'::uuid), ('5e550052-0000-0000-0000-000000000002'::uuid)) as s(id)
 where qv.question_id = 'cccc0038-0000-0000-0000-000000000002' and qv.is_current;

select pg_temp.expect(
  not has_function_privilege('anon', 'public.claim_answer(uuid, uuid, uuid)', 'execute')
  and not has_function_privilege('authenticated', 'public.claim_answer(uuid, uuid, uuid)', 'execute')
  and has_function_privilege('service_role', 'public.claim_answer(uuid, uuid, uuid)', 'execute'),
  'only the server claims an answer');
set local role service_role;
select pg_temp.expect(
  (select public.claim_answer('5e550052-0000-0000-0000-000000000001', qv.id, 'aaaa0038-0000-0000-0000-000000000002') ->> 'result'
     from public.question_versions qv where qv.question_id = 'cccc0038-0000-0000-0000-000000000002' and qv.is_current)
  = 'unavailable',
  'nobody claims an answer in somebody else''s session');
select pg_temp.expect(
  (select (r ->> 'result') = 'offered' and (r -> 'version' -> 'correct_option_ids') is not null
     from (select public.claim_answer('5e550052-0000-0000-0000-000000000001', qv.id, 'aaaa0038-0000-0000-0000-000000000001') as r
             from public.question_versions qv
            where qv.question_id = 'cccc0038-0000-0000-0000-000000000002' and qv.is_current) x),
  'a question still offered is claimed, with its answer key, for marking');
select pg_temp.expect(
  (select public.claim_answer('5e550052-0000-0000-0000-000000000001', qv.id, 'aaaa0038-0000-0000-0000-000000000001') ->> 'result'
     from public.question_versions qv where qv.question_id = 'cccc0038-0000-0000-0000-000000000002' and qv.is_current)
  = 'unavailable',
  'and only once');
reset role;
update public.question_versions set review_due_on = current_date
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;
set local role service_role;
select pg_temp.expect(
  (select (r ->> 'result') = 'withdrawn' and not (r ? 'version') and (r::text not like '%correct_option_ids%')
     from (select public.claim_answer('5e550052-0000-0000-0000-000000000002', qv.id, 'aaaa0038-0000-0000-0000-000000000001') as r
             from public.question_versions qv
            where qv.question_id = 'cccc0038-0000-0000-0000-000000000002' and qv.is_current) x),
  'a question whose sign-off ran out is claimed as withdrawn, with no answer key or explanation');
select pg_temp.expect(
  (select answered_at is not null from public.training_session_questions
    where session_id = '5e550052-0000-0000-0000-000000000002'),
  'and its slot is closed, so the session moves on');
reset role;
update public.question_versions set review_due_on = current_date + 1
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;

select pg_temp.expect(
  not has_function_privilege('anon', 'public.return_lapsed_content()', 'execute')
  and not has_function_privilege('authenticated', 'public.return_lapsed_content()', 'execute')
  and has_function_privilege('service_role', 'public.return_lapsed_content()', 'execute'),
  'only the server can run the job that takes lapsed content back');
select pg_temp.expect(
  not has_table_privilege('authenticated', 'public.content_lapses', 'select')
  and not has_table_privilege('anon', 'public.content_lapses', 'select')
  and not has_table_privilege('service_role', 'public.content_lapses', 'insert')
  and not has_table_privilege('service_role', 'public.content_lapses', 'update')
  and not has_table_privilege('service_role', 'public.content_lapses', 'delete'),
  'the record of lapsed sign-offs is read by the server only, and written only by the job');

-- Not yet due: the job leaves it alone.
set local role service_role;
select pg_temp.expect(
  not exists (select 1 from public.content_lapses
              where question_id = 'cccc0038-0000-0000-0000-000000000002')
  and (public.return_lapsed_content() is not null)
  and not exists (select 1 from public.content_lapses
                  where question_id = 'cccc0038-0000-0000-0000-000000000002'),
  'a sign-off that has not run out is left as it is');
reset role;

update public.question_versions set review_due_on = current_date
 where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current;
update public.daily_facts set review_due_on = current_date where slug = 'my-fact-0038';

set local role service_role;
create temporary table lapse_run_0052 on commit drop as
  select public.return_lapsed_content() as result;
reset role;
select pg_temp.expect(
  (select (result ->> 'questions')::int >= 1 and (result ->> 'facts')::int >= 1 from lapse_run_0052),
  'the job takes a lapsed question and a lapsed fact back');
select pg_temp.expect(
  (select status from public.questions where id = 'cccc0038-0000-0000-0000-000000000002') = 'requires_review'
  and (select verification_status from public.question_versions
       where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current) = 'requires_review'
  and (select review_note from public.question_versions
       where question_id = 'cccc0038-0000-0000-0000-000000000002' and is_current) like 'The sign-off ran out on %',
  'the lapsed question is unpublished and back in the review queue, saying why');
select pg_temp.expect(
  (select status from public.daily_facts where slug = 'my-fact-0038') = 'requires_review'
  and (select verification_status from public.daily_facts where slug = 'my-fact-0038') = 'requires_review',
  'the lapsed daily fact is unpublished and back in the review queue');
select pg_temp.expect(
  exists (select 1 from public.content_lapses l
          join public.question_versions qv on qv.id = l.question_version_id
          where l.kind = 'question' and qv.question_id = 'cccc0038-0000-0000-0000-000000000002'
            and l.signed_by = '44444444-4444-4444-4444-444444444444'
            and l.review_due_on = current_date)
  and exists (select 1 from public.content_lapses l
              join public.daily_facts f on f.id = l.fact_id
              where l.kind = 'fact' and f.slug = 'my-fact-0038' and l.review_due_on = current_date),
  'what the sign-off was (who, and the date it ran out) is kept in the record');
select pg_temp.expect(
  exists (select 1 from public.user_question_attempts
          where user_id = 'aaaa0038-0000-0000-0000-000000000001'
            and question_id = 'cccc0038-0000-0000-0000-000000000002'),
  'the learner''s earlier answer to it is kept');
set local role authenticated;
set local request.jwt.claim.sub = 'aaaa0038-0000-0000-0000-000000000001';
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
              where question_id = 'cccc0038-0000-0000-0000-000000000002')
  and not exists (select 1 from public.daily_facts where slug = 'my-fact-0038'),
  'and neither reaches a learner');
reset role;
set local request.jwt.claim.sub = '';
set local role service_role;
select pg_temp.expect(
  (select (r ->> 'questions')::int = 0 and (r ->> 'facts')::int = 0
     from (select public.return_lapsed_content() as r) x),
  'running the job again takes nothing back twice');
reset role;
select pg_temp.expect_failure(
  $$update public.content_lapses set signed_by = null$$,
  'nobody, not even the owner, rewrites the record of a lapsed sign-off');
select pg_temp.expect_failure(
  $$delete from public.content_lapses$$,
  'nor deletes it');

-- 0053: the Advocacy Studio ----------------------------------------------------
insert into auth.users (id, email, raw_user_meta_data)
values ('eeee0053-0000-0000-0000-000000000001', 'studio-a@example.test', '{"country":"MY"}'::jsonb),
       ('eeee0053-0000-0000-0000-000000000002', 'studio-b@example.test', '{"country":"MY"}'::jsonb);
insert into public.studio_attempts (id, user_id, exercise_key, exercise_hash, recording_kind,
                                    recording_path, recording_mime, recording_seconds, status,
                                    ai_processing, shared_with_trainer)
values ('a0530000-0000-0000-0000-000000000001', 'eeee0053-0000-0000-0000-000000000001', 'studio-free-practice',
        repeat('a', 64), 'video',
        'eeee0053-0000-0000-0000-000000000001/a0530000-0000-0000-0000-000000000001/recording.webm',
        'video/webm', 45, 'uploaded', true, true),
       ('a0530000-0000-0000-0000-000000000002', 'eeee0053-0000-0000-0000-000000000001', 'studio-free-practice',
        repeat('a', 64), 'audio', null, null, null, 'awaiting_upload', false, false);

select pg_temp.expect(
  (select bool_and(relrowsecurity) from pg_class
    where oid in ('public.studio_consents'::regclass, 'public.studio_attempts'::regclass,
                  'public.studio_reviews'::regclass, 'public.studio_access_log'::regclass)),
  'every Studio table has row level security');
select pg_temp.expect(
  not exists (select 1 from unnest(array['studio_consents', 'studio_attempts', 'studio_reviews', 'studio_access_log']) t(name),
                            unnest(array['anon', 'authenticated']) r(role),
                            unnest(array['INSERT', 'UPDATE', 'DELETE', 'TRUNCATE']) p(priv)
               where has_table_privilege(r.role, 'public.' || t.name, p.priv)),
  'nobody signed in writes to the Studio tables directly: the server does, after its checks');
select pg_temp.expect(
  not has_table_privilege('authenticated', 'public.studio_access_log', 'SELECT')
  and not has_table_privilege('service_role', 'public.studio_attempts', 'DELETE')
  and not has_table_privilege('service_role', 'public.studio_reviews', 'DELETE')
  and not has_table_privilege('service_role', 'public.studio_consents', 'UPDATE'),
  'the access log is the server''s alone, and the server deletes no attempt, review or consent');
select pg_temp.expect(
  (select public from storage.buckets where id = 'studio-recordings') = false
  and not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                   and policyname not like 'erased%' and qual like '%studio-recordings%')
  and not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                   and with_check like '%studio-recordings%'),
  'the recordings bucket is private, with no policy letting anybody at it directly');
select pg_temp.expect(
  (select public from storage.buckets where id = 'speech') = false
  and not exists (select 1 from pg_policies where schemaname = 'storage' and tablename = 'objects'
                   and policyname not like 'erased%'
                   and coalesce(qual, '') || coalesce(with_check, '') like '%speech%'),
  'the spoken-audio bucket is private, with no policy letting anybody at it directly');
select pg_temp.expect(
  not has_table_privilege('authenticated', 'public.ask_usage', 'SELECT')
  and not has_table_privilege('anon', 'public.ask_usage', 'INSERT')
  and not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'ask_usage'
                      and policyname not like 'erased%')
  and not exists (select 1 from information_schema.columns where table_schema = 'public'
                   and table_name = 'ask_usage' and column_name in ('question', 'answer', 'body', 'text')),
  'the question counter is the server''s alone and keeps nothing anybody typed');
select pg_temp.expect(
  not has_table_privilege('authenticated', 'public.studio_settings', 'SELECT')
  and not has_table_privilege('service_role', 'public.studio_settings', 'UPDATE')
  and (select self_review_allowed from public.studio_settings where id) = false,
  'Studio self-review is off, and no account the app runs as can turn it on');

select pg_temp.expect_failure(
  $$insert into public.studio_attempts (user_id, exercise_key, exercise_hash, recording_path)
    values ('eeee0053-0000-0000-0000-000000000001', 'studio-free-practice', repeat('a', 64),
            'eeee0053-0000-0000-0000-000000000002/x/recording.webm')$$,
  'a recording sits in its own learner''s folder, under its own attempt');
select pg_temp.expect_failure(
  $$insert into public.studio_consents (user_id, notice_version, recording, ai_processing, trainer_sharing)
    values ('eeee0053-0000-0000-0000-000000000001', '2026-10', false, true, false)$$,
  'consent to AI feedback needs consent to recording');
insert into public.studio_consents (user_id, notice_version, recording, ai_processing, trainer_sharing)
values ('eeee0053-0000-0000-0000-000000000001', '2026-10', true, true, true);
select pg_temp.expect_failure(
  $$update public.studio_consents set ai_processing = false where user_id = 'eeee0053-0000-0000-0000-000000000001'$$,
  'a consent decision is kept as it was made; a change is a new decision');
select pg_temp.expect_failure(
  $$delete from public.studio_consents where user_id = 'eeee0053-0000-0000-0000-000000000001'$$,
  'nor deleted');

-- Who sees what.
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0053-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select count(*) from public.studio_attempts where user_id = 'eeee0053-0000-0000-0000-000000000001') = 2
  and (select count(*) from public.studio_consents) = 1,
  'a learner reads their own attempts and consent');
set local request.jwt.claim.sub = 'eeee0053-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.studio_attempts where user_id = 'eeee0053-0000-0000-0000-000000000001')
  and not exists (select 1 from public.studio_consents where user_id = 'eeee0053-0000-0000-0000-000000000001'),
  'another learner reads none of them');
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","aal":"aal2","role":"authenticated"}';
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  not exists (select 1 from public.studio_attempts where user_id = 'eeee0053-0000-0000-0000-000000000001'),
  'a coach, even with the code typed, reads no attempt directly: only through the server, which logs it (0054)');
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","aal":"aal1","role":"authenticated"}';
select pg_temp.expect(
  not exists (select 1 from public.studio_attempts where id = 'a0530000-0000-0000-0000-000000000001'),
  'a coach with a password alone reads none');
reset role;
set local request.jwt.claim.sub = '';
set local request.jwt.claims = '';

-- What an attempt keeps.
select pg_temp.expect_failure(
  $$update public.studio_attempts set exercise_key = 'studio-other' where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'an attempt keeps the exercise it was');
select pg_temp.expect_failure(
  $$update public.studio_attempts
       set recording_path = 'eeee0053-0000-0000-0000-000000000001/a0530000-0000-0000-0000-000000000001/recording.mp4'
     where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'a recording is not swapped for another');
update public.studio_attempts
   set transcript = 'May it please the court.', feedback = '{"overall_summary":"x"}'::jsonb, status = 'feedback'
 where id = 'a0530000-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$update public.studio_attempts set transcript = 'Something else said.' where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'a transcript is kept as it was made');
select pg_temp.expect_failure(
  $$update public.studio_attempts set feedback = '{"overall_summary":"kinder"}'::jsonb where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'AI feedback is kept as it was given');
select pg_temp.expect_failure(
  $$update public.studio_attempts set feedback = '{"overall_summary":"x"}'::jsonb, ai_processing = false
     where id = 'a0530000-0000-0000-0000-000000000002'$$,
  'there is no AI feedback on an attempt without consent to it');

-- A coach's review.
select pg_temp.expect_failure(
  $$insert into public.studio_reviews (attempt_id, reviewer_id, feedback)
    values ('a0530000-0000-0000-0000-000000000002', '44444444-4444-4444-4444-444444444444', 'Good.')$$,
  'an attempt the learner did not share is not reviewed');
select pg_temp.expect_failure(
  $$insert into public.studio_reviews (attempt_id, reviewer_id, feedback)
    values ('a0530000-0000-0000-0000-000000000001', 'eeee0053-0000-0000-0000-000000000001', 'Mine is great.')$$,
  'nobody reviews their own attempt');
insert into public.studio_reviews (id, attempt_id, reviewer_id, feedback, score_overrides)
values ('b0530000-0000-0000-0000-000000000001', 'a0530000-0000-0000-0000-000000000001',
        '44444444-4444-4444-4444-444444444444', 'Clear structure; slow down at the relief.', '{"clarity": 6}'::jsonb);
select pg_temp.expect_failure(
  $$update public.studio_reviews set feedback = 'Changed my mind.' where id = 'b0530000-0000-0000-0000-000000000001'$$,
  'a coach''s review is kept as written; a correction is a new review');
select pg_temp.expect_failure(
  $$delete from public.studio_reviews where id = 'b0530000-0000-0000-0000-000000000001'$$,
  'nor deleted');
set local role authenticated;
set local request.jwt.claim.sub = 'eeee0053-0000-0000-0000-000000000001';
select pg_temp.expect(
  exists (select 1 from public.studio_reviews where id = 'b0530000-0000-0000-0000-000000000001'),
  'the learner reads the review of their attempt');
set local request.jwt.claim.sub = 'eeee0053-0000-0000-0000-000000000002';
select pg_temp.expect(
  not exists (select 1 from public.studio_reviews where id = 'b0530000-0000-0000-0000-000000000001'),
  'another learner does not');
set local request.jwt.claims = '{"sub":"44444444-4444-4444-4444-444444444444","aal":"aal2","role":"authenticated"}';
set local request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
select pg_temp.expect(
  not exists (select 1 from public.studio_reviews where id = 'b0530000-0000-0000-0000-000000000001'),
  'nor does a coach directly, even the one who wrote it (0054)');
set local request.jwt.claims = '';
reset role;
set local request.jwt.claim.sub = '';

-- The access log.
insert into public.studio_access_log (attempt_id, staff_id, action)
values ('a0530000-0000-0000-0000-000000000001', '44444444-4444-4444-4444-444444444444', 'opened');
select pg_temp.expect_failure(
  $$update public.studio_access_log set action = 'reviewed'$$,
  'the record of who opened a recording is kept as written');
select pg_temp.expect_failure(
  $$delete from public.studio_access_log$$,
  'and not deleted, even by the owner');

-- Deleting a recording empties the attempt and it stays empty.
select pg_temp.expect_failure(
  $$update public.studio_attempts set deleted_at = now(), status = 'deleted'
     where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'an attempt is not marked deleted while it still holds what was said');
update public.studio_attempts
   set deleted_at = now(), status = 'deleted', recording_path = null, transcript = null,
       transcript_segments = null, feedback = null, shared_with_trainer = false
 where id = 'a0530000-0000-0000-0000-000000000001';
select pg_temp.expect_failure(
  $$update public.studio_attempts set status = 'uploaded', deleted_at = null
     where id = 'a0530000-0000-0000-0000-000000000001'$$,
  'a deleted recording stays deleted');

-- Deleting the account empties every attempt in the same transaction.
insert into public.studio_attempts (id, user_id, exercise_key, exercise_hash, recording_kind,
                                    recording_path, recording_mime, status, transcript, ai_processing)
values ('a0530000-0000-0000-0000-000000000003', 'eeee0053-0000-0000-0000-000000000002', 'studio-free-practice',
        repeat('b', 64), 'audio',
        'eeee0053-0000-0000-0000-000000000002/a0530000-0000-0000-0000-000000000003/recording.m4a',
        'audio/mp4', 'uploaded', 'What I said in practice.', true);
select public.erase_account('eeee0053-0000-0000-0000-000000000002');
select pg_temp.expect(
  (select status = 'deleted' and recording_path is null and transcript is null and deleted_at is not null
     from public.studio_attempts where id = 'a0530000-0000-0000-0000-000000000003'),
  'deleting the account empties the person''s Studio attempts');

-- 0055: the diagnostic's own questions ------------------------------------------
-- A question can be for the diagnostic only. It is gated exactly like any
-- other: no sign-off, no publishing; published, it shows in the delivery view
-- with its flag; its sign-off cleared, it leaves the view.

select pg_temp.expect(
  exists (select 1 from information_schema.columns
           where table_schema = 'public' and table_name = 'questions'
             and column_name = 'diagnostic_only' and is_nullable = 'NO'
             and column_default = 'false'),
  'a question is not for the diagnostic only unless it says so');
insert into public.questions (id, slug, domain_id, status, country, diagnostic_only)
values ('cccc0055-0000-0000-0000-000000000001', 'diagnostic-only-0055',
        'aaaaaaaa-0000-0000-0000-000000000001', 'requires_review', 'AU', true);
insert into public.question_versions
  (id, question_id, version, question_type, stem, options, correct_option_ids,
   explanation, difficulty, jurisdiction, verification_status)
values ('dddd0055-0000-0000-0000-000000000001', 'cccc0055-0000-0000-0000-000000000001', 1,
        'multiple_choice', 'Diagnostic only?',
        '[{"id":"a","text":"Yes"},{"id":"b","text":"No"}]'::jsonb, array['a'], 'Because yes.', 4,
        'VIC', 'requires_review');
select pg_temp.expect_failure(
  $$update public.questions set status = 'published' where id = 'cccc0055-0000-0000-0000-000000000001'$$,
  'a diagnostic question cannot be published before a lawyer signs it off');
update public.question_versions set verification_status = 'human_verified'
 where id = 'dddd0055-0000-0000-0000-000000000001';
update public.questions set status = 'published' where id = 'cccc0055-0000-0000-0000-000000000001';
select pg_temp.expect(
  (select diagnostic_only from public.v_question_delivery
    where question_id = 'cccc0055-0000-0000-0000-000000000001'),
  'a published diagnostic question reaches the delivery view with its flag');
select pg_temp.expect(
  (select count(*) = 0 from public.v_question_delivery
    where diagnostic_only and question_id <> 'cccc0055-0000-0000-0000-000000000001'),
  'no other question is taken for a diagnostic one');
update public.question_versions set verification_status = 'requires_review'
 where id = 'dddd0055-0000-0000-0000-000000000001';
select pg_temp.expect(
  not exists (select 1 from public.v_question_delivery
               where question_id = 'cccc0055-0000-0000-0000-000000000001'),
  'a diagnostic question that loses its sign-off leaves learners like any other');

-- Schema version ---------------------------------------------------------------
-- The admin pages compare this with the version the code expects.

select pg_temp.expect(
  public.schema_version() ~ '^[0-9]{4}$' and public.schema_version() >= '0046',
  'the database records which version it is at');
select pg_temp.expect(
  not has_function_privilege('authenticated', 'public.schema_version()', 'execute')
  and not has_function_privilege('anon', 'public.schema_version()', 'execute'),
  'only the server can ask the database its version');

\echo ''
\echo 'All schema guarantees hold.'

rollback;
