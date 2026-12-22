-- FORGED: @everyone for admins (Dec 22, 2026)
--   * When Coach Paul (or any admin) writes @everyone in a post, every man's
--     phone buzzes. In a private chat (Discipleship) only the men in it.
--   * Members can't trigger it: the flag is cleared if a non-admin sets it.
--   * A scheduled post sends its @everyone alert when it goes live.
-- Safe to run more than once.

alter table public.messages add column if not exists mention_all boolean not null default false;

create or replace function public.guard_mention_all() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.mention_all and not public.is_admin() then new.mention_all := false; end if;
  return new;
end $$;
drop trigger if exists messages_guard_mention_all on public.messages;
create trigger messages_guard_mention_all before insert on public.messages
  for each row execute function public.guard_mention_all();

-- Live posts: send the @everyone alert (alongside the alerts already sent).
create or replace function private.on_message_insert() returns trigger
language plpgsql security definer set search_path = public, private as $$
declare inst boolean := false;
begin
  if not new.released then return new; end if;
  if new.channel_id is not null then select instant into inst from channels where id = new.channel_id; end if;
  if new.parent_id is null and new.channel_id is not null and coalesce(inst, false) then
    perform private.notify('prayer', jsonb_build_object('message_id', new.id));
  end if;
  if new.parent_id is null and new.channel_id is not null and not coalesce(inst, false) then
    perform private.notify('post', jsonb_build_object('message_id', new.id));
  end if;
  if new.parent_id is not null then
    perform private.notify('reply', jsonb_build_object('message_id', new.id));
  end if;
  if coalesce(array_length(new.mentions, 1), 0) > 0 then
    perform private.notify('mention', jsonb_build_object('message_id', new.id));
  end if;
  if new.mention_all then
    perform private.notify('everyone', jsonb_build_object('message_id', new.id));
  end if;
  return new;
end $$;

-- Scheduled posts: send it when the post goes live.
create or replace function private.release_scheduled() returns void
language plpgsql security definer set search_path = public, private as $$
declare r record;
begin
  for r in select * from messages where not released and created_at <= now() for update skip locked loop
    update messages set released = true where id = r.id;
    if r.parent_id is null and r.channel_id is not null
       and exists (select 1 from channels where id = r.channel_id and instant) then
      perform private.notify('prayer', jsonb_build_object('message_id', r.id));
    end if;
    if coalesce(array_length(r.mentions, 1), 0) > 0 then
      perform private.notify('mention', jsonb_build_object('message_id', r.id));
    end if;
    if r.mention_all then
      perform private.notify('everyone', jsonb_build_object('message_id', r.id));
    end if;
  end loop;
end $$;

select 'everyone ready' as status;
