-- FORGED: private chats, starting with "Discipleship" (Dec 22, 2026)
--   * A private chat is seen only by the men Coach Paul adds to it, plus admins.
--   * Coach Paul adds or removes a man from a man's profile (Admin section).
--   * Posts, replies, unread counts and @tags all stay inside the chat.
--     Private posts are left out of the 6 PM email digest (handled in forged-notify).
-- The orange "destructive" warning is expected: it swaps in tighter read rules.
-- Safe to run more than once.

alter table public.channels add column if not exists private boolean not null default false;

create table if not exists public.channel_members (
  channel_id bigint not null references public.channels(id) on delete cascade,
  member_id bigint not null references public.members(id) on delete cascade,
  added_at timestamptz not null default now(),
  primary key (channel_id, member_id)
);
alter table public.channel_members enable row level security;
drop policy if exists "see own or admin" on public.channel_members;
create policy "see own or admin" on public.channel_members for select
  using (member_id = public.my_member_id() or public.is_admin());

-- Can the signed-in man see this chat?
create or replace function public.can_see_channel(cid bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_approved() and (
    cid is null
    or public.is_admin()
    or not coalesce((select private from channels where id = cid), false)
    or exists (select 1 from channel_members where channel_id = cid and member_id = public.my_member_id()))
$$;
grant execute on function public.can_see_channel(bigint) to authenticated;

-- Read rules: private chats and their posts are hidden from men who aren't in them.
drop policy if exists "members read" on public.channels;
create policy "members read" on public.channels for select using (public.can_see_channel(id));
drop policy if exists "members read" on public.messages;
create policy "members read" on public.messages for select
  using (public.is_approved() and (released or public.is_admin()) and public.can_see_channel(channel_id));

-- Posting: only men in the chat can post or reply there; @tags only reach men in the chat.
create or replace function public.guard_message_private() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.channel_id is not null and coalesce((select private from channels where id = new.channel_id), false) then
    if not public.can_see_channel(new.channel_id) then
      raise exception 'This chat is private.';
    end if;
    new.mentions := coalesce(array(select x from unnest(new.mentions) x
                       where exists (select 1 from channel_members where channel_id = new.channel_id and member_id = x)
                          or exists (select 1 from members where id = x and role = 'admin')), '{}');
  end if;
  return new;
end $$;
drop trigger if exists messages_guard_private on public.messages;
create trigger messages_guard_private before insert on public.messages
  for each row execute function public.guard_message_private();

-- Unread badges only count chats the man can see.
create or replace function public.unread_counts() returns json
language sql stable security definer set search_path = public as $$
  with me as (select id, created_at from members where user_id = auth.uid() and status = 'approved'),
  m as (
    select msg.channel_id, msg.teaching_id, msg.created_at,
           coalesce((select r.read_at from reads r, me
                      where r.member_id = me.id
                        and r.scope = case when msg.channel_id is not null
                                           then 'channel:' || msg.channel_id
                                           else 'teaching:' || msg.teaching_id end),
                    (select created_at from me)) as seen
      from messages msg, me
     where msg.member_id <> me.id and msg.released and public.can_see_channel(msg.channel_id)
  )
  select json_build_object(
    'channels',  coalesce((select json_object_agg(channel_id, c) from (select channel_id, count(*) c from m where channel_id is not null and created_at > seen group by channel_id) x), '{}'::json),
    'teachings', coalesce((select json_object_agg(teaching_id, c) from (select teaching_id, count(*) c from m where teaching_id is not null and created_at > seen group by teaching_id) y), '{}'::json))
$$;

-- Admins add or remove a man from a private chat.
create or replace function public.set_channel_member(p_channel bigint, p_member bigint, p_on boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'Only Coach Paul can change who is in a private chat.'; end if;
  if not exists (select 1 from channels where id = p_channel and private) then raise exception 'That chat isn''t private.'; end if;
  if p_on then
    insert into channel_members (channel_id, member_id) values (p_channel, p_member) on conflict do nothing;
  else
    delete from channel_members where channel_id = p_channel and member_id = p_member;
  end if;
end $$;
revoke all on function public.set_channel_member(bigint, bigint, boolean) from public, anon;
grant execute on function public.set_channel_member(bigint, bigint, boolean) to authenticated;

-- The Discipleship chat (added once, after the existing chats).
insert into public.channels (name, description, sort_order, private)
select 'Discipleship', 'Private: the discipleship class only. What''s said here stays here.',
       coalesce((select max(sort_order) from public.channels), 0) + 1, true
where not exists (select 1 from public.channels where lower(name) = 'discipleship');
update public.channels set private = true where lower(name) = 'discipleship';

select id, name, private, admin_only, sort_order from public.channels order by sort_order, id;
