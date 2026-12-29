-- Run once after setup.sql. It shows a one-time code for creating the owner login.
-- Do not save the code anywhere public. Running it again before you sign up makes a new code.
with c as (select replace(gen_random_uuid()::text,'-','') as code),
 i as (insert into public.members (name, role, code_hash, code_expires) select 'Owner','owner',public.hash_code(code), now() + interval '7 days' from c
  on conflict ((true)) where role = 'owner' do update set code_hash = case when members.user_id is null then excluded.code_hash end, code_expires = excluded.code_expires returning user_id)
select case when i.user_id is null then c.code else 'The owner login already exists' end as owner_code from c, i;
