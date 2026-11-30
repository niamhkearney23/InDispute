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
