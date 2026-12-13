-- ABET Content OS update 8: every new sign-up waits for a super admin to approve it. Keeps all data; safe to run again.
begin;
-- Sign-up without email confirmation: every new account waits until a super admin approves it.
-- An invitation only pre-selects the role; it no longer lets someone in on its own (emails are not verified,
-- so anyone could sign up with an invited address).

create or replace function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
declare inv public.invitations;
begin
  select * into inv from public.invitations where email = lower(new.email) and accepted_at is null;
  if not exists (select 1 from public.profiles) then
    insert into public.profiles (id, full_name, role, active)
    values (new.id, coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)), 'super_admin', true);
  else
    insert into public.profiles (id, full_name, role, active)
    values (new.id, coalesce(new.raw_user_meta_data->>'full_name', split_part(new.email, '@', 1)), coalesce(inv.role, 'viewer'), false);
  end if;
  return new;
end $$;

-- Approving (switching an account on) is for super admins only. Admins can still change roles and remove people.
create or replace function public.enforce_profile_rules() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if (new.role is distinct from old.role or new.active is distinct from old.active) then
    if not public.has_perm('team.manage') then raise exception 'Only admins can change roles'; end if;
    if new.id = auth.uid() then raise exception 'You cannot change your own role'; end if;
    if new.role = 'super_admin' and public.current_role_name() <> 'super_admin' then raise exception 'Only a super admin can grant super admin'; end if;
    if new.active and not old.active and public.current_role_name() <> 'super_admin' then raise exception 'Only a super admin can approve new members'; end if;
  end if;
  return new;
end $$;

-- People waiting for approval, with the email they signed up with and the role their invitation asked for.
create or replace function public.pending_signups()
returns table (id uuid, full_name text, email text, role public.app_role, invited boolean, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  select p.id, p.full_name, u.email::text, p.role,
         exists (select 1 from public.invitations i where i.email = lower(u.email)) as invited, p.created_at
  from public.profiles p join auth.users u on u.id = p.id
  where not p.active and public.has_perm('team.manage')
  order by p.created_at desc
$$;

-- Super admin approves someone with a role.
create or replace function public.approve_member(p_id uuid, p_role public.app_role)
returns void language plpgsql security definer set search_path = public as $$
declare em text;
begin
  if public.current_role_name() is distinct from 'super_admin' then raise exception 'Only a super admin can approve new members'; end if;
  if p_id = auth.uid() then raise exception 'You cannot change your own role'; end if;
  update public.profiles set role = p_role, active = true where id = p_id and not active;
  if not found then raise exception 'This person is not waiting for approval'; end if;
  select email into em from auth.users where id = p_id;
  update public.invitations set accepted_at = now() where email = lower(em) and accepted_at is null;
  insert into public.activity (actor_id, via, kind, message)
  values (auth.uid(), 'app', 'team', format('approved %s as %s', (select full_name from public.profiles where id = p_id), replace(initcap(replace(p_role::text, '_', ' ')), 'Of', 'of')));
end $$;

-- Super admin declines a sign-up: the account is deleted so it can't sign in or try again with the same login.
create or replace function public.decline_member(p_id uuid)
returns void language plpgsql security definer set search_path = public, auth as $$
declare nm text;
begin
  if public.current_role_name() is distinct from 'super_admin' then raise exception 'Only a super admin can decline sign-ups'; end if;
  select full_name into nm from public.profiles where id = p_id and not active
    and not exists (select 1 from public.content_items c where c.owner_id = p_id or c.created_by = p_id);
  if nm is null then raise exception 'Only new sign-ups with no work can be declined. Use Remove instead.'; end if;
  insert into public.activity (actor_id, via, kind, message) values (auth.uid(), 'app', 'team', format('declined the sign-up from %s', nm));
  delete from public.activity where actor_id = p_id;
  delete from public.notifications where user_id = p_id;
  delete from auth.users where id = p_id;
end $$;

revoke all on function public.pending_signups(), public.approve_member(uuid, public.app_role), public.decline_member(uuid) from public, anon;
grant execute on function public.pending_signups(), public.approve_member(uuid, public.app_role), public.decline_member(uuid) to authenticated;

-- Sign-up alert in the bell now says it needs a super admin.
create or replace function public.on_profile_created() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.activity (actor_id, via, kind, message)
  values (new.id, 'system', 'signup', case when new.active
    then format('signed up and joined as %s', replace(initcap(replace(new.role::text, '_', ' ')), 'Of', 'of'))
    else 'signed up and is waiting for a super admin to approve (Admin Panel → Team)' end);
  return new;
end $$;
revoke all on function public.on_profile_created() from public, anon, authenticated;

commit;
