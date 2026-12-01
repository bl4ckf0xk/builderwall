-- create shoutouts
create table public.shoutouts (
  id bigint generated always as identity primary key,
  owner_id text not null default auth.uid() references auth."user"(id) on delete cascade,
  display_name text not null default '',
  message text not null,
  created_at timestamptz not null default now(),
  constraint shoutouts_display_name_len check (char_length(btrim(display_name)) between 1 and 80),
  constraint shoutouts_message_len check (char_length(btrim(message)) between 1 and 500)
);

create index shoutouts_owner_idx on public.shoutouts (owner_id);
create index shoutouts_created_at_idx on public.shoutouts (created_at desc);

-- Derive owner_id and display_name server-side from the authenticated Better Auth user
-- so clients cannot spoof another user's display_name or email via PostgREST.
create or replace function public.set_shoutout_identity()
returns trigger
language plpgsql
security definer
set search_path = public, auth, pg_temp
as $$
declare
  v_uid text := auth.uid();
  v_name text;
  v_email text;
begin
  if v_uid is null then
    raise exception 'Authentication required';
  end if;

  select nullif(btrim(u.name), ''), nullif(btrim(u.email), '')
    into v_name, v_email
    from auth."user" u
   where u.id = v_uid;

  new.owner_id := v_uid;
  new.display_name := left(coalesce(v_name, v_email, 'Builder'), 80);
  new.message := btrim(coalesce(new.message, ''));
  return new;
end;
$$;

revoke all on function public.set_shoutout_identity() from public;
grant execute on function public.set_shoutout_identity() to authenticated;

create trigger shoutouts_set_identity
  before insert on public.shoutouts
  for each row
  execute function public.set_shoutout_identity();

alter table public.shoutouts enable row level security;

-- Everyone (including signed-out visitors) can read BuilderWall
create policy "shoutouts_select_all"
  on public.shoutouts
  for select
  to anon, authenticated
  using (true);

-- Only signed-in users can post, and only as themselves
create policy "shoutouts_insert_own"
  on public.shoutouts
  for insert
  to authenticated
  with check ((select auth.uid()) = owner_id);

-- Only the row owner can delete their own shoutout
create policy "shoutouts_delete_own"
  on public.shoutouts
  for delete
  to authenticated
  using ((select auth.uid()) = owner_id);

-- Expose only public columns to unauthenticated visitors (hide internal owner_id)
grant select (id, display_name, message, created_at) on public.shoutouts to anon;
grant select, insert, delete on public.shoutouts to authenticated;
