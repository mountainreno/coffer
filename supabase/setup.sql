-- Coffer: run once in a NEW Supabase project (SQL Editor). Safe to run again.
-- Safe on a database made by an earlier version too: it upgrades it and keeps every record.
-- Nobody can create a login without an invite code. People are in groups: a family is one group and
-- shares its records; a "new user" starts a group of their own. Nobody sees another group's records.
-- Members change only their own entries; the group's owner can change any in that group.
-- The admin (the first owner) can also invite new users, but does not see their records.

create table if not exists public.members (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete set null,
  name text not null check (char_length(name) between 1 and 40),
  role text not null default 'member' check (role in ('owner','member')),
  active boolean not null default true,
  code_hash text unique,
  code_expires timestamptz,
  created_at timestamptz not null default now()
);
create table if not exists public.groups (id uuid primary key default gen_random_uuid(), created_at timestamptz not null default now());
alter table public.members add column if not exists group_id uuid references public.groups(id);
alter table public.members add column if not exists admin boolean not null default false;
do $$ declare g uuid; begin
  if exists (select 1 from public.members where group_id is null) then
    insert into public.groups default values returning id into g;
    update public.members set group_id = g, admin = (role = 'owner') where group_id is null;
  end if;
end $$;
alter table public.members alter column group_id set not null;
drop index if exists public.one_owner;
create unique index if not exists one_owner_per_group on public.members (group_id) where role = 'owner';
create unique index if not exists one_admin on public.members ((true)) where admin;

create table if not exists public.entries (
  id uuid primary key default gen_random_uuid(),
  member_id uuid not null references public.members(id),
  data jsonb not null check (jsonb_typeof(data) = 'object' and pg_column_size(data) < 20000),
  updated_at timestamptz not null default now()
);

create or replace function public.my_member() returns uuid language sql stable security definer set search_path = '' as
$$ select id from public.members where user_id = (select auth.uid()) and active $$;
create or replace function public.is_owner() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.members where user_id = (select auth.uid()) and active and role = 'owner') $$;

create or replace function public.is_admin() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.members where user_id = (select auth.uid()) and active and admin) $$;
create or replace function public.my_group() returns uuid language sql stable security definer set search_path = '' as
$$ select group_id from public.members where user_id = (select auth.uid()) and active $$;
-- Everyone in my group, including people who have left, so their entries stay visible.
create or replace function public.group_members() returns uuid[] language sql stable security definer set search_path = '' as
$$ select coalesce(array_agg(id), '{}') from public.members where group_id = public.my_group() $$;

create or replace function public.touch_entry() returns trigger language plpgsql set search_path = '' as
$$ begin new.updated_at := now(); return new; end $$;
drop trigger if exists touch_entry on public.entries;
create trigger touch_entry before update on public.entries for each row execute function public.touch_entry();

alter table public.members enable row level security;
alter table public.entries enable row level security;
alter table public.groups enable row level security;
revoke all on public.members, public.entries, public.groups from anon, authenticated;
grant select (id, name, role, active, user_id, created_at, admin) on public.members to authenticated;
grant select, delete on public.entries to authenticated;
grant insert (id, member_id, data) on public.entries to authenticated;
grant update (data) on public.entries to authenticated;

drop policy if exists "members read" on public.members;
create policy "members read" on public.members for select to authenticated using (group_id = (select public.my_group()));
drop policy if exists "entries read" on public.entries;
create policy "entries read" on public.entries for select to authenticated using (member_id = any ((select public.group_members())::uuid[]));
drop policy if exists "entries add" on public.entries;
create policy "entries add" on public.entries for insert to authenticated with check (member_id = (select public.my_member()) or ((select public.is_owner()) and member_id = any ((select public.group_members())::uuid[])));
drop policy if exists "entries change" on public.entries;
create policy "entries change" on public.entries for update to authenticated
  using (member_id = (select public.my_member()) or ((select public.is_owner()) and member_id = any ((select public.group_members())::uuid[])))
  with check (member_id = (select public.my_member()) or ((select public.is_owner()) and member_id = any ((select public.group_members())::uuid[])));
drop policy if exists "entries delete" on public.entries;
create policy "entries delete" on public.entries for delete to authenticated using (member_id = (select public.my_member()) or ((select public.is_owner()) and member_id = any ((select public.group_members())::uuid[])));

-- Invites ---------------------------------------------------------------
create or replace function public.hash_code(c text) returns text language sql immutable set search_path = '' as
$$ select encode(sha256(convert_to(coalesce(c,''),'utf8')),'hex') $$;

create or replace function public.check_invite(code text) returns text language sql stable security definer set search_path = '' as
$$ select name from public.members where code_hash = public.hash_code(code) and user_id is null and active and code_expires > now() $$;

create or replace function public.claim_invite() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  update public.members set user_id = new.id, code_hash = null, code_expires = null
   where code_hash = public.hash_code(new.raw_user_meta_data ->> 'invite') and user_id is null and active and code_expires > now();
  if not found then raise exception 'A valid Coffer invite is required'; end if;
  return new;
end $$;
drop trigger if exists claim_invite on auth.users;
create trigger claim_invite after insert on auth.users for each row execute function public.claim_invite();

drop function if exists public.invite_member(text);
create or replace function public.invite_member(member_name text, kind text default 'family') returns text language plpgsql security definer set search_path = '' as $$
declare c text := replace(gen_random_uuid()::text, '-', ''); g uuid;
begin
  if kind = 'family' then
    if not public.is_owner() then raise exception 'Only the owner can invite'; end if;
    insert into public.members (name, group_id, code_hash, code_expires) values (trim(member_name), public.my_group(), public.hash_code(c), now() + interval '7 days');
  elsif kind = 'new' then
    if not public.is_admin() then raise exception 'Only the admin can invite new users'; end if;
    insert into public.groups default values returning id into g;
    insert into public.members (name, role, group_id, code_hash, code_expires) values (trim(member_name), 'owner', g, public.hash_code(c), now() + interval '7 days');
  else raise exception 'Unknown kind of invite'; end if;
  return c;
end $$;

-- May I manage this person? A group's owner manages its members; the admin also manages the owners of other groups.
create or replace function public.can_manage(member uuid) returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.members m where m.id = member and not m.admin and
     ((m.role = 'member' and m.group_id = public.my_group() and public.is_owner()) or (m.role = 'owner' and public.is_admin()))) $$;

-- Names only, so the admin can resend a link or remove someone. No records.
create or replace function public.other_users() returns table (id uuid, name text, joined boolean) language sql stable security definer set search_path = '' as
$$ select m.id, m.name, m.user_id is not null from public.members m where m.role = 'owner' and not m.admin and m.active and public.is_admin() order by m.created_at $$;

-- New link for someone who forgot their password: their old login ends, their entries stay theirs.
create or replace function public.reset_member(member uuid) returns text language plpgsql security definer set search_path = '' as $$
declare c text := replace(gen_random_uuid()::text, '-', ''); u uuid;
begin
  if not public.can_manage(member) then raise exception 'Not allowed'; end if;
  select user_id into u from public.members where id = member for update;
  update public.members set user_id = null, active = true, code_hash = public.hash_code(c), code_expires = now() + interval '7 days' where id = member;
  delete from auth.users where id = u;
  return c;
end $$;

-- Ends access and keeps the entries. Removing a new user also ends access for anyone they invited.
create or replace function public.remove_member(member uuid) returns void language plpgsql security definer set search_path = '' as $$
declare gone uuid[]; logins uuid[];
begin
  if not public.can_manage(member) then raise exception 'Not allowed'; end if;
  select array_agg(m.id), array_agg(m.user_id) into gone, logins from public.members m join public.members t on t.id = member
   where m.id = t.id or (t.role = 'owner' and m.group_id = t.group_id);
  update public.members set user_id = null, active = false, code_hash = null, code_expires = null where id = any (gone);
  delete from auth.users where id = any (logins);
end $$;

revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function public.my_member(), public.is_owner(), public.is_admin(), public.my_group(), public.group_members(), public.other_users(), public.invite_member(text, text), public.reset_member(uuid), public.remove_member(uuid) to authenticated;
grant execute on function public.check_invite(text) to anon, authenticated;

-- Receipts --------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('receipts', 'receipts', false, 10485760, array['image/jpeg','image/png','image/webp','application/pdf'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;
drop policy if exists "coffer receipts read" on storage.objects;
create policy "coffer receipts read" on storage.objects for select to authenticated using (bucket_id = 'receipts' and (storage.foldername(name))[1] = any ((select public.group_members())::text[]));
drop policy if exists "coffer receipts add" on storage.objects;
create policy "coffer receipts add" on storage.objects for insert to authenticated with check (bucket_id = 'receipts' and (storage.foldername(name))[1] = (select public.my_member())::text);
drop policy if exists "coffer receipts delete" on storage.objects;
create policy "coffer receipts delete" on storage.objects for delete to authenticated using (bucket_id = 'receipts' and ((storage.foldername(name))[1] = (select public.my_member())::text or ((select public.is_owner()) and (storage.foldername(name))[1] = any ((select public.group_members())::text[]))));

-- Live updates between devices
do $$ begin alter publication supabase_realtime add table public.entries; exception when duplicate_object then null; end $$;
