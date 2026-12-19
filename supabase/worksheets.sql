-- FORGED: Worksheets chat (Dec 19, 2026)
--   * A new "Worksheets" chat in Community. Only admins can start a post there;
--     every man can open the PDF and reply under it.
--   * Admins can attach a PDF to a post (stored in the private "teachings" bucket).
--   * A new worksheet buzzes every approved man's phone (handled in forged-notify).
-- Safe to run more than once.

alter table public.channels add column if not exists admin_only boolean not null default false;
alter table public.messages add column if not exists attach_key text;
alter table public.messages add column if not exists attach_name text;

-- Only admins start posts in an admin-only chat, and only admins attach PDFs.
create or replace function public.guard_message_admin_only() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.attach_key is not null and not is_admin() then
    raise exception 'Only Coach Paul can attach a PDF.';
  end if;
  if new.parent_id is null and new.channel_id is not null
     and exists (select 1 from channels where id = new.channel_id and admin_only)
     and not is_admin() then
    raise exception 'Only Coach Paul posts in this chat. You can reply under any worksheet.';
  end if;
  return new;
end $$;
drop trigger if exists messages_guard_admin_only on public.messages;
create trigger messages_guard_admin_only before insert on public.messages
  for each row execute function public.guard_message_admin_only();

-- Editing: a post with a PDF can have its words cleared.
create or replace function public.edit_message(p_id bigint, p_body text) returns void
language plpgsql security definer set search_path = public as $$
declare me bigint := my_member_id(); b text := btrim(coalesce(p_body, '')); img text; att text;
begin
  if me is null or not is_approved() then raise exception 'Only approved members can edit posts.'; end if;
  select image_key, attach_key into img, att from messages where id = p_id and member_id = me;
  if not found then raise exception 'You can only edit your own posts.'; end if;
  if b = '' and img is null and att is null then raise exception 'A post can''t be empty. Delete it instead.'; end if;
  if char_length(b) > 5000 then raise exception 'Keep it under 5,000 characters.'; end if;
  update messages set body = b, edited_at = now() where id = p_id and member_id = me and body is distinct from b;
end $$;
revoke all on function public.edit_message(bigint, text) from public, anon;
grant execute on function public.edit_message(bigint, text) to authenticated;

-- The chat itself (added once, after the existing chats).
insert into public.channels (name, description, sort_order, admin_only)
select 'Worksheets', 'This week''s worksheet from Coach Paul. Open it, work it, bring it Tuesday.',
       coalesce((select max(sort_order) from public.channels), 0) + 1, true
where not exists (select 1 from public.channels where lower(name) = 'worksheets');
update public.channels set admin_only = true where lower(name) = 'worksheets';

select id, name, admin_only, sort_order from public.channels order by sort_order, id;
