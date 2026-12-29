-- Run once after setup.sql in a new project. It shows a one-time code for creating the admin login.
-- Do not save the code anywhere public. Running it again before you sign up makes a new code.
with c as (select replace(gen_random_uuid()::text,'-','') as code),
 u as (update public.members set code_hash = public.hash_code(code), code_expires = now() + interval '7 days' from c where admin and user_id is null returning 1),
 g as (insert into public.groups select where not exists (select 1 from public.members where admin) returning id),
 i as (insert into public.members (name, role, admin, group_id, code_hash, code_expires) select 'Owner', 'owner', true, g.id, public.hash_code(code), now() + interval '7 days' from c, g returning 1)
select case when exists (select 1 from u) or exists (select 1 from i) then c.code else 'The admin login already exists' end as owner_code from c;
