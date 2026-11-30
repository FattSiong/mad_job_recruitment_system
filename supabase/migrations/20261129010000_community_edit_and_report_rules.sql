-- =====================================================================
-- Community Hub: who can edit, and rules for reports
-- Run AFTER 20261129000000_chat_call.sql
--
--  1. Editing: authors can edit their own posts only while they are a
--     draft or live ('active'), and their own comments only while the
--     comment and its post are live. A post or comment an admin removed
--     ('deleted'), or one the author deleted while it was reported
--     ('author_deleted'), can no longer be changed through the API.
--     (The app already hides Edit on these; this closes the API.)
--
--  2. Reports on posts and comments ("ReportedPost" / "ReportedComment"),
--     like "ReportedJob" already has:
--       - status is pending / dismissed / deleted (the values the admin
--         functions use);
--       - the reason is one of the 5 on the Report screen;
--       - extra details up to 1000 characters;
--       - one open (pending) report per person per post / comment.
--         Older duplicates: the first report stays open, the later
--         copies are closed as 'dismissed' with a note (not deleted);
--       - you can't report your own post or comment, or one that is no
--         longer live (a draft, removed, or deleted).
--
-- Old rows that break a rule: the rule is NOT added and a NOTICE says
-- which rows to look at. Fix them and run this file again.
-- Admin functions, delete_my_post / delete_my_comment and the SQL editor
-- are not affected. Safe to run again.
-- =====================================================================

-- Adds check rule p_name (p_expr) to p_table when every row passes it.
-- Otherwise the rule is skipped and the rows that break it are counted.
create or replace function pg_temp.add_check(p_table text, p_name text, p_expr text)
returns boolean language plpgsql as $$
declare
  v_bad bigint;
begin
  if to_regclass(format('public.%I', p_table)) is null then
    return false;
  end if;
  if exists (select 1 from pg_constraint
             where conrelid = format('public.%I', p_table)::regclass and conname = p_name) then
    execute format('alter table public.%I drop constraint %I', p_table, p_name);
  end if;
  execute format('select count(*) from public.%I where not coalesce((%s), true)', p_table, p_expr)
    into v_bad;
  if v_bad > 0 then
    raise notice '% rule "%" not added: % row(s) break it. Find them with: select * from public."%" where not (%);',
      p_table, p_name, v_bad, p_table, p_expr;
    return false;
  end if;
  execute format('alter table public.%I add constraint %I check (%s)', p_table, p_name, p_expr);
  return true;
end;
$$;

-- ---------------------------------------------------------------------
-- 1. Editing only while live
-- ---------------------------------------------------------------------
drop policy if exists "community_post_update_own" on public."CommunityPost";
create policy "community_post_update_own" on public."CommunityPost"
  for update to authenticated
  using ("authorID"::text = (select auth.uid())::text
         and "status" in ('draft', 'active'))
  with check ("authorID"::text = (select auth.uid())::text
              and "status" in ('draft', 'active'));

drop policy if exists "post_comment_update_own" on public."PostComment";
create policy "post_comment_update_own" on public."PostComment"
  for update to authenticated
  using ("authorID"::text = (select auth.uid())::text
         and "status" = 'active'
         and exists (select 1 from public."CommunityPost" p
                     where p."postID" = "PostComment"."postID" and p."status" = 'active'))
  with check ("authorID"::text = (select auth.uid())::text
              and "status" = 'active');

-- ---------------------------------------------------------------------
-- 2a. Status, reason and details length
-- ---------------------------------------------------------------------
do $$
begin
  perform pg_temp.add_check('ReportedPost', 'reported_post_status_check',
    $c$"status" in ('pending', 'dismissed', 'deleted')$c$);
  perform pg_temp.add_check('ReportedComment', 'reported_comment_status_check',
    $c$"status" in ('pending', 'dismissed', 'deleted')$c$);

  perform pg_temp.add_check('ReportedPost', 'reported_post_category_check',
    $c$"reportCategory" in ('Spam', 'Inappropriate Content', 'Harassment', 'False Information', 'Other')$c$);
  perform pg_temp.add_check('ReportedComment', 'reported_comment_category_check',
    $c$"reportCategory" in ('Spam', 'Inappropriate Content', 'Harassment', 'False Information', 'Other')$c$);

  perform pg_temp.add_check('ReportedPost', 'reported_post_details_length',
    $c$char_length("additionalDetails") <= 1000$c$);
  perform pg_temp.add_check('ReportedComment', 'reported_comment_details_length',
    $c$char_length("additionalDetails") <= 1000$c$);
end $$;

-- ---------------------------------------------------------------------
-- 2b. One open report per person per post / comment
-- ---------------------------------------------------------------------
do $$
declare
  v_closed bigint;
begin
  -- Later copies of an open report by the same person: close them
  with ranked as (
    select "reportID",
           row_number() over (partition by "postID", "reporterID"
                              order by "reportedAt", "reportID") as n
    from public."ReportedPost" where "status" = 'pending'
  )
  update public."ReportedPost" r
  set "status" = 'dismissed', "resolvedAt" = now(),
      "adminNotes" = 'Closed automatically: the same person already reported this post.'
  from ranked
  where r."reportID" = ranked."reportID" and ranked.n > 1;
  get diagnostics v_closed = row_count;
  if v_closed > 0 then
    raise notice 'ReportedPost: closed % duplicate open report(s) (the first one of each stays open).', v_closed;
  end if;

  with ranked as (
    select "reportID",
           row_number() over (partition by "commentID", "reporterID"
                              order by "reportedAt", "reportID") as n
    from public."ReportedComment" where "status" = 'pending'
  )
  update public."ReportedComment" r
  set "status" = 'dismissed', "resolvedAt" = now(),
      "adminNotes" = 'Closed automatically: the same person already reported this comment.'
  from ranked
  where r."reportID" = ranked."reportID" and ranked.n > 1;
  get diagnostics v_closed = row_count;
  if v_closed > 0 then
    raise notice 'ReportedComment: closed % duplicate open report(s) (the first one of each stays open).', v_closed;
  end if;
end $$;

do $$
begin
  if to_regclass('public.reportedpost_open_uq') is null then
    create unique index reportedpost_open_uq
      on public."ReportedPost" ("postID", "reporterID") where "status" = 'pending';
  end if;
  if to_regclass('public.reportedcomment_open_uq') is null then
    create unique index reportedcomment_open_uq
      on public."ReportedComment" ("commentID", "reporterID") where "status" = 'pending';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 2c. Not your own, and only live posts / comments
-- (runs with the database's rights so it can see the post / comment;
--  reports made without a logged-in user, e.g. the SQL editor, pass)
-- ---------------------------------------------------------------------
create or replace function public.app_reported_post_before_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_author uuid;
  v_status text;
begin
  if auth.uid() is null then
    return new;
  end if;
  select "authorID", "status" into v_author, v_status
  from "CommunityPost" where "postID" = new."postID";
  if not found or v_status <> 'active' then
    raise exception 'not_found: this post is no longer available';
  end if;
  if v_author::text = new."reporterID"::text then
    raise exception 'own_content: you cannot report your own post';
  end if;
  return new;
end;
$$;

create or replace trigger trg_reported_post_before_insert
  before insert on public."ReportedPost"
  for each row execute function public.app_reported_post_before_insert();

create or replace function public.app_reported_comment_before_insert()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_author uuid;
  v_status text;
  v_post_status text;
begin
  if auth.uid() is null then
    return new;
  end if;
  select c."authorID", c."status", p."status" into v_author, v_status, v_post_status
  from "PostComment" c
  join "CommunityPost" p on p."postID" = c."postID"
  where c."commentID" = new."commentID";
  if not found or v_status <> 'active' or v_post_status <> 'active' then
    raise exception 'not_found: this comment is no longer available';
  end if;
  if v_author::text = new."reporterID"::text then
    raise exception 'own_content: you cannot report your own comment';
  end if;
  return new;
end;
$$;

create or replace trigger trg_reported_comment_before_insert
  before insert on public."ReportedComment"
  for each row execute function public.app_reported_comment_before_insert();

revoke all on function public.app_reported_post_before_insert() from public, anon, authenticated;
revoke all on function public.app_reported_comment_before_insert() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Result: every value should be true
-- ---------------------------------------------------------------------
select
  exists (select 1 from pg_policies where tablename = 'CommunityPost'
          and policyname = 'community_post_update_own' and qual like '%status%') as post_edit_rule,
  exists (select 1 from pg_policies where tablename = 'PostComment'
          and policyname = 'post_comment_update_own' and qual like '%status%') as comment_edit_rule,
  (select count(*) = 6 from pg_constraint
   where conname in ('reported_post_status_check', 'reported_comment_status_check',
                     'reported_post_category_check', 'reported_comment_category_check',
                     'reported_post_details_length', 'reported_comment_details_length')) as report_checks,
  (to_regclass('public.reportedpost_open_uq') is not null
   and to_regclass('public.reportedcomment_open_uq') is not null) as one_open_report,
  (exists (select 1 from pg_trigger where tgname = 'trg_reported_post_before_insert')
   and exists (select 1 from pg_trigger where tgname = 'trg_reported_comment_before_insert')) as no_own_reports;
