-- =====================================================================
-- Chat voice calls: "Calls" becomes "Call", run by database functions
--
-- One row per call between the two people of a chat room:
--
--   ringing -> accepted -> ended
--           -> declined   (the receiver said no)
--           -> cancelled  (the caller hung up before an answer)
--           -> missed     (nobody answered within 45-60 s)
--
-- The app only reads its own calls. Every change goes through these
-- functions, which check the chat, blocks and "already on a call":
--   start_chat_call(room)   answer_chat_call(call)   decline_chat_call(call)
--   end_chat_call(call)     end_my_stale_calls()
--
-- When a call finishes, the database writes the call log into the chat
-- ("Voice call" + the length, "No answer", "Declined" or "Cancelled").
-- Ringing and "stop ringing" pushes go through send-push as before.
-- Both phones join the Agora voice channel "chat_call_<callID>".
--
-- Old rows are kept (status converted). Deploy the new app build and the
-- send-push function straight after this. Safe to run again.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. The table
-- ---------------------------------------------------------------------
do $$
begin
  if to_regclass('public."Calls"') is not null and to_regclass('public."Call"') is null then
    alter table public."Calls" rename to "Call";
  end if;
end $$;

create table if not exists public."Call" (
  "callID"     uuid primary key default gen_random_uuid(),
  "roomID"     uuid,
  "callerID"   uuid not null,
  "receiverID" uuid not null,
  "status"     text not null default 'ringing',
  "createdAt"  timestamptz not null default now(),
  "answeredAt" timestamptz,
  "endedAt"    timestamptz
);

-- The old call feature's triggers and rules (they moved with the rename)
drop trigger if exists trg_guard_blocked_call on public."Call";
drop trigger if exists trg_push_call_insert on public."Call";
drop trigger if exists trg_push_call_status on public."Call";
drop function if exists public.app_guard_blocked_call();
drop function if exists public.app_push_call_change();

-- Old table: rename / add columns and convert its rows (first run only)
do $$
begin
  if exists (select 1 from information_schema.columns
             where table_schema = 'public' and table_name = 'Call' and column_name = 'roomCode') then
    if exists (select 1 from information_schema.columns
               where table_schema = 'public' and table_name = 'Call' and column_name = 'startedAt') then
      alter table public."Call" rename column "startedAt" to "createdAt";
    end if;
    alter table public."Call" add column if not exists "roomID" uuid;
    alter table public."Call" add column if not exists "answeredAt" timestamptz;
    alter table public."Call" add column if not exists "endedAt" timestamptz;

    update public."Call" set "createdAt" = now() where "createdAt" is null;

    -- The chat each old call belongs to
    update public."Call" c
    set "roomID" = r."roomID"
    from public."ChatRoom" r
    where c."roomID" is null
      and ((r."user1ID" = c."callerID" and r."user2ID" = c."receiverID")
        or (r."user1ID" = c."receiverID" and r."user2ID" = c."callerID"));
    delete from public."Call" where "roomID" is null;

    -- Old calls are all over by now
    update public."Call"
    set "status" = case coalesce("status", '')
                     when 'ringing'  then 'missed'
                     when 'declined' then 'declined'
                     else 'ended'
                   end,
        "endedAt" = coalesce("endedAt", "createdAt");

    alter table public."Call" drop column "roomCode";
  end if;
end $$;

do $$
begin
  if exists (select 1 from pg_constraint
             where conrelid = 'public."Call"'::regclass and conname = 'Calls_pkey') then
    alter table public."Call" rename constraint "Calls_pkey" to "Call_pkey";
  end if;
end $$;

alter table public."Call" alter column "callID" set default gen_random_uuid();
alter table public."Call" alter column "roomID" set not null;
alter table public."Call" alter column "status" set default 'ringing';
alter table public."Call" alter column "status" set not null;
alter table public."Call" alter column "createdAt" set default now();
alter table public."Call" alter column "createdAt" set not null;

-- Keys: a call goes with its chat and its people
do $$
declare
  r record;
begin
  for r in
    select conname from pg_constraint
    where conrelid = 'public."Call"'::regclass and contype = 'f'
  loop
    execute format('alter table public."Call" drop constraint %I', r.conname);
  end loop;
end $$;

alter table public."Call"
  add constraint "Call_roomID_fkey" foreign key ("roomID")
    references public."ChatRoom"("roomID") on delete cascade,
  add constraint "Call_callerID_fkey" foreign key ("callerID")
    references public."User"("userID") on delete cascade,
  add constraint "Call_receiverID_fkey" foreign key ("receiverID")
    references public."User"("userID") on delete cascade;

-- Rules
alter table public."Call" drop constraint if exists "Call_status_check";
alter table public."Call" add constraint "Call_status_check"
  check ("status" in ('ringing', 'accepted', 'declined', 'cancelled', 'missed', 'ended'));

alter table public."Call" drop constraint if exists "Call_not_self";
alter table public."Call" add constraint "Call_not_self"
  check ("callerID" <> "receiverID");

-- The times fit the status
alter table public."Call" drop constraint if exists "Call_times_check";
alter table public."Call" add constraint "Call_times_check"
  check (
       ("status" = 'ringing'  and "answeredAt" is null and "endedAt" is null)
    or ("status" = 'accepted' and "answeredAt" is not null and "endedAt" is null)
    or ("status" in ('declined', 'cancelled', 'missed') and "answeredAt" is null and "endedAt" is not null)
    or ("status" = 'ended' and "endedAt" is not null)
  );

-- One live call per person (as caller, and as receiver)
create unique index if not exists call_one_live_as_caller
  on public."Call" ("callerID") where "status" in ('ringing', 'accepted');
create unique index if not exists call_one_live_as_receiver
  on public."Call" ("receiverID") where "status" in ('ringing', 'accepted');
create index if not exists call_room_created_idx
  on public."Call" ("roomID", "createdAt" desc);

-- ---------------------------------------------------------------------
-- 2. Access: read your own calls; changes only through the functions
-- ---------------------------------------------------------------------
alter table public."Call" enable row level security;

do $$
declare
  r record;
begin
  for r in
    select policyname from pg_policies
    where schemaname = 'public' and tablename = 'Call' and policyname <> 'call_select_participant'
  loop
    execute format('drop policy %I on public."Call"', r.policyname);
  end loop;
end $$;

drop policy if exists "call_select_participant" on public."Call";
create policy "call_select_participant" on public."Call"
  for select to authenticated
  using ((select auth.uid()) in ("callerID", "receiverID"));

revoke insert, update, delete on public."Call" from anon, authenticated;
grant select on public."Call" to authenticated;

-- Live updates for both phones (ringing, answered, hung up)
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables
                     where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'Call') then
    alter publication supabase_realtime add table public."Call";
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 3. Helpers (not callable from the app)
-- ---------------------------------------------------------------------

-- Two people's calls are changed one transaction at a time (always
-- locked in the same order, so two calls can't wait on each other).
create or replace function public.app_lock_call_users(p_a uuid, p_b uuid)
returns void
language plpgsql
set search_path = public
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(least(p_a, p_b)::text, 0));
  perform pg_advisory_xact_lock(hashtextextended(greatest(p_a, p_b)::text, 0));
end;
$$;

-- Ringing for over 60 s -> missed. Accepted for over 4 hours (both
-- phones gone) -> ended.
create or replace function public.app_expire_stale_calls()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_missed integer;
  v_ended integer;
begin
  update "Call" set "status" = 'missed', "endedAt" = now()
  where "status" = 'ringing' and "createdAt" < now() - interval '60 seconds';
  get diagnostics v_missed = row_count;

  update "Call" set "status" = 'ended', "endedAt" = now()
  where "status" = 'accepted' and "answeredAt" < now() - interval '4 hours';
  get diagnostics v_ended = row_count;

  return v_missed + v_ended;
end;
$$;

-- Ends [p_user]'s live calls, except [p_keep]: a call they ring out on
-- is cancelled, one ringing them is declined, an answered one is ended.
create or replace function public.app_finish_live_calls(p_user uuid, p_keep uuid default null)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  update "Call"
  set "status" = case
                   when "status" = 'accepted' then 'ended'
                   when "callerID" = p_user then 'cancelled'
                   else 'declined'
                 end,
      "endedAt" = now()
  where "status" in ('ringing', 'accepted')
    and p_user in ("callerID", "receiverID")
    and "callID" is distinct from p_keep;
end;
$$;

-- "02:15", or "1:02:15" for an hour or more
create or replace function public.app_call_length(p_seconds integer)
returns text
language sql
immutable
as $$
  select case
           when p_seconds >= 3600 then
             (p_seconds / 3600)::text || ':' || lpad(((p_seconds % 3600) / 60)::text, 2, '0')
             || ':' || lpad((p_seconds % 60)::text, 2, '0')
           else lpad((p_seconds / 60)::text, 2, '0') || ':' || lpad((p_seconds % 60)::text, 2, '0')
         end;
$$;

revoke all on function public.app_lock_call_users(uuid, uuid) from public, anon, authenticated;
revoke all on function public.app_expire_stale_calls() from public, anon, authenticated;
revoke all on function public.app_finish_live_calls(uuid, uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- 4. After a change: pushes and the call log in the chat
-- ---------------------------------------------------------------------
create or replace function public.app_chat_call_after_change()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_text text;
begin
  -- Ring the receiver's phone / stop it ringing (failures are only logged)
  if tg_op = 'INSERT' then
    if new."status" = 'ringing' then
      perform public.app_send_push_request(
        jsonb_build_object('type', 'call', 'callID', new."callID"));
    end if;
    return new;
  end if;

  if old."status" = 'ringing' and new."status" <> 'ringing' then
    perform public.app_send_push_request(
      jsonb_build_object('type', 'call_cancel', 'callID', new."callID"));
  end if;

  -- The call is over: one log message in the chat, from the caller
  if old."status" in ('ringing', 'accepted')
     and new."status" in ('declined', 'cancelled', 'missed', 'ended') then
    v_text := 'Voice call' || chr(10) || case new."status"
      when 'ended' then
        case when new."answeredAt" is null then 'Call ended'
             else public.app_call_length(
                    greatest(0, extract(epoch from new."endedAt" - new."answeredAt"))::integer)
        end
      when 'missed'    then 'No answer'
      when 'declined'  then 'Declined'
      else 'Cancelled'
    end;

    begin
      insert into "Message" ("roomID", "senderID", "content", "mediaType")
      values (new."roomID", new."callerID", v_text, 'call_log');
    exception when others then
      raise warning 'Call log for % not saved: %', new."callID", sqlerrm;
    end;
  end if;
  return new;
end;
$$;

revoke all on function public.app_chat_call_after_change() from public, anon, authenticated;

drop trigger if exists trg_chat_call_insert on public."Call";
create trigger trg_chat_call_insert
  after insert on public."Call"
  for each row execute function public.app_chat_call_after_change();

drop trigger if exists trg_chat_call_status on public."Call";
create trigger trg_chat_call_status
  after update of "status" on public."Call"
  for each row execute function public.app_chat_call_after_change();

-- ---------------------------------------------------------------------
-- 5. What the app calls
-- ---------------------------------------------------------------------

-- Rings the other person of the chat. Errors: not_member, user_blocked
-- (either one blocked the other), busy (they are on another call).
-- A call the caller was still in is finished first.
create or replace function public.start_chat_call(p_room_id uuid)
returns "Call"
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_room "ChatRoom"%rowtype;
  v_other uuid;
  v_call "Call"%rowtype;
begin
  if v_me is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;

  select * into v_room from "ChatRoom" where "roomID" = p_room_id;
  if not found or v_me not in (v_room."user1ID", v_room."user2ID") then
    raise exception 'not_member' using errcode = '42501';
  end if;
  v_other := case when v_room."user1ID" = v_me then v_room."user2ID" else v_room."user1ID" end;

  if public.app_room_is_blocked(p_room_id) then
    raise exception 'user_blocked' using errcode = '42501';
  end if;

  perform public.app_lock_call_users(v_me, v_other);
  perform public.app_expire_stale_calls();
  perform public.app_finish_live_calls(v_me);

  if exists (select 1 from "Call"
             where "status" in ('ringing', 'accepted')
               and v_other in ("callerID", "receiverID")) then
    raise exception 'busy' using errcode = 'P0001';
  end if;

  insert into "Call" ("roomID", "callerID", "receiverID")
  values (p_room_id, v_me, v_other)
  returning * into v_call;
  return v_call;
end;
$$;

-- Picks up a ringing call (the receiver only). Returns the call: its
-- status says if it was too late (cancelled / missed). Any other call the
-- receiver was in is ended.
create or replace function public.answer_chat_call(p_call_id uuid)
returns "Call"
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_call "Call"%rowtype;
begin
  select * into v_call from "Call" where "callID" = p_call_id;
  if v_me is null or not found or v_call."receiverID" <> v_me then
    raise exception 'call_not_found' using errcode = 'P0002';
  end if;

  perform public.app_lock_call_users(v_call."callerID", v_call."receiverID");
  perform public.app_expire_stale_calls();

  select * into v_call from "Call" where "callID" = p_call_id for update;
  if v_call."status" = 'ringing' then
    perform public.app_finish_live_calls(v_me, p_call_id);
    update "Call" set "status" = 'accepted', "answeredAt" = now()
    where "callID" = p_call_id
    returning * into v_call;
  end if;
  return v_call;
end;
$$;

-- Turns down a ringing call (the receiver only). Returns the call.
create or replace function public.decline_chat_call(p_call_id uuid)
returns "Call"
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_call "Call"%rowtype;
begin
  select * into v_call from "Call" where "callID" = p_call_id for update;
  if v_me is null or not found or v_call."receiverID" <> v_me then
    raise exception 'call_not_found' using errcode = 'P0002';
  end if;

  if v_call."status" = 'ringing' then
    update "Call" set "status" = 'declined', "endedAt" = now()
    where "callID" = p_call_id
    returning * into v_call;
  end if;
  return v_call;
end;
$$;

-- Hangs up (either person). Ringing: the caller cancels it (missed after
-- 40 s without an answer), the receiver declines it. Answered: ended.
-- A call that is already over is returned as it is.
create or replace function public.end_chat_call(p_call_id uuid)
returns "Call"
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_call "Call"%rowtype;
begin
  select * into v_call from "Call" where "callID" = p_call_id for update;
  if v_me is null or not found or v_me not in (v_call."callerID", v_call."receiverID") then
    raise exception 'call_not_found' using errcode = 'P0002';
  end if;

  if v_call."status" = 'ringing' then
    update "Call"
    set "status" = case
                     when v_me = "receiverID" then 'declined'
                     when "createdAt" <= now() - interval '40 seconds' then 'missed'
                     else 'cancelled'
                   end,
        "endedAt" = now()
    where "callID" = p_call_id
    returning * into v_call;
  elsif v_call."status" = 'accepted' then
    update "Call" set "status" = 'ended', "endedAt" = now()
    where "callID" = p_call_id
    returning * into v_call;
  end if;
  return v_call;
end;
$$;

-- When the app starts: no call can still be going on from this phone, so
-- answered calls and calls it was ringing out on are ended. Calls ringing
-- this user are kept (they may be answering from the notification).
create or replace function public.end_my_stale_calls()
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_me uuid := auth.uid();
  v_count integer;
begin
  if v_me is null then
    return 0;
  end if;
  update "Call"
  set "status" = case when "status" = 'accepted' then 'ended' else 'cancelled' end,
      "endedAt" = now()
  where ("status" = 'accepted' and v_me in ("callerID", "receiverID"))
     or ("status" = 'ringing' and "callerID" = v_me);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.start_chat_call(uuid) from public, anon;
revoke all on function public.answer_chat_call(uuid) from public, anon;
revoke all on function public.decline_chat_call(uuid) from public, anon;
revoke all on function public.end_chat_call(uuid) from public, anon;
revoke all on function public.end_my_stale_calls() from public, anon;
grant execute on function public.start_chat_call(uuid) to authenticated;
grant execute on function public.answer_chat_call(uuid) to authenticated;
grant execute on function public.decline_chat_call(uuid) to authenticated;
grant execute on function public.end_chat_call(uuid) to authenticated;
grant execute on function public.end_my_stale_calls() to authenticated;

-- ---------------------------------------------------------------------
-- 6. Missed calls when the caller's phone went away (every minute)
-- ---------------------------------------------------------------------
do $$
begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.unschedule(jobid) from cron.job where jobname = 'expire-stale-chat-calls';
    perform cron.schedule('expire-stale-chat-calls', '* * * * *',
                          'select public.app_expire_stale_calls();');
  else
    raise notice 'pg_cron is not enabled: stale calls are only expired when someone calls';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 7. Deleting a job seeker's account: the table's new name
-- ---------------------------------------------------------------------
create or replace function public.app_before_auth_user_delete()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Job seekers only. Also a sign-up that stopped before the JobSeeker
  -- row was made ("User" says job_seeker, no employer / admin row).
  if not exists (select 1 from "JobSeeker" where "seekerID" = old.id)
     and not (
       exists (select 1 from "User" where "userID" = old.id and lower("role") = 'job_seeker')
       and not exists (select 1 from "Employer" where "employerID" = old.id)
       and not exists (select 1 from "Admin" where "adminID" = old.id)
     ) then
    return old;
  end if;

  delete from "Notification" where "userID" = old.id;
  delete from "UserDevice"   where "userID" = old.id;
  delete from "Call"         where "callerID" = old.id or "receiverID" = old.id;
  if old.email is not null then
    delete from "LoginAttempt" where lower("email") = lower(old.email);
  end if;

  delete from "User" where "userID" = old.id;
  return old;
end;
$$;

-- ---------------------------------------------------------------------
-- 8. Anything else still using "Calls" (e.g. made in the dashboard)
-- ---------------------------------------------------------------------
do $$
declare
  r record;
begin
  for r in
    select p.proname from pg_proc p
    where p.pronamespace = 'public'::regnamespace and p.prosrc ~ '"Calls"'
  loop
    raise notice 'Function % still uses "Calls", please check it', r.proname;
  end loop;
end $$;

notify pgrst, 'reload schema';

-- Result in the SQL editor (one row, all true)
select
  to_regclass('public."Calls"') is null                                    as "Calls renamed",
  to_regclass('public."Call"') is not null                                 as "Call table",
  not exists (select 1 from pg_proc where pronamespace = 'public'::regnamespace
                and prosrc ~ '"Calls"')                                     as "no function uses Calls",
  exists (select 1 from pg_proc where proname = 'start_chat_call')         as "call functions";
