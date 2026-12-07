alter table public.service_requests
  add column if not exists quote_amount numeric(12, 2),
  add column if not exists quote_note text,
  add column if not exists quote_status text not null default 'none',
  add column if not exists scheduled_at timestamptz;

do $$
declare
  constraint_row record;
begin
  for constraint_row in
    select conname
    from pg_constraint
    where conrelid = 'public.service_requests'::regclass
      and contype = 'c'
      and pg_get_constraintdef(oid) ilike '%status%'
  loop
    execute format(
      'alter table public.service_requests drop constraint %I',
      constraint_row.conname
    );
  end loop;
end;
$$;

alter table public.service_requests
  add constraint service_requests_status_check
  check (status in (
    'pending', 'accepted', 'scheduled', 'in_progress',
    'completed', 'declined', 'cancelled'
  ));

alter table public.service_requests
  add constraint service_requests_quote_status_check
  check (quote_status in ('none', 'proposed', 'approved', 'declined'));

alter table public.service_requests
  add constraint service_requests_quote_amount_check
  check (quote_amount is null or quote_amount > 0);

create table if not exists public.technician_presence (
  user_id uuid primary key references auth.users(id) on delete cascade,
  is_online boolean not null default false,
  is_available boolean not null default true,
  is_busy boolean not null default false,
  last_seen_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

alter table public.technician_presence enable row level security;
grant select on public.technician_presence to authenticated;
grant insert (user_id, is_online, is_available, last_seen_at)
  on public.technician_presence to authenticated;
grant update (is_online, is_available, last_seen_at)
  on public.technician_presence to authenticated;
grant all on public.technician_presence to service_role;

drop policy if exists "Authenticated users read technician presence"
  on public.technician_presence;
create policy "Authenticated users read technician presence"
  on public.technician_presence
  for select to authenticated
  using (true);

drop policy if exists "Technicians create their own presence"
  on public.technician_presence;
create policy "Technicians create their own presence"
  on public.technician_presence
  for insert to authenticated
  with check (
    auth.uid() = user_id
    and exists (
      select 1 from public.profiles
      where id = auth.uid() and role = 'Technician'
    )
  );

drop policy if exists "Technicians update their own presence"
  on public.technician_presence;
create policy "Technicians update their own presence"
  on public.technician_presence
  for update to authenticated
  using (
    auth.uid() = user_id
    and exists (
      select 1 from public.profiles
      where id = auth.uid() and role = 'Technician'
    )
  )
  with check (
    auth.uid() = user_id
    and exists (
      select 1 from public.profiles
      where id = auth.uid() and role = 'Technician'
    )
  );

create or replace function public.update_service_request_status(
  p_request_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  acting_user uuid := auth.uid();
  acting_role text;
  request_row public.service_requests%rowtype;
begin
  if acting_user is null then
    raise exception 'Sign in to update this service request';
  end if;

  select role into acting_role
  from public.profiles
  where id = acting_user;

  select * into request_row
  from public.service_requests
  where id = p_request_id
  for update;

  if not found then
    raise exception 'Service request not found';
  end if;

  if acting_role = 'Technician' and request_row.technician_id = acting_user then
    if not exists (
      select 1 from public.subscriptions
      where user_id = acting_user
        and role = 'Technician'
        and status = 'active'
        and expires_at > now()
    ) then
      raise exception 'An active technician subscription is required';
    end if;

    if not (
      (request_row.status = 'pending' and p_status in ('accepted', 'declined'))
      or (
        request_row.status in ('accepted', 'scheduled')
        and p_status = 'in_progress'
        and request_row.quote_status <> 'proposed'
      )
      or (request_row.status = 'in_progress' and p_status = 'completed')
    ) then
      raise exception 'Invalid technician request status transition';
    end if;
  elsif acting_role = 'Customer'
    and request_row.customer_id = acting_user
    and request_row.status in ('pending', 'accepted', 'scheduled')
    and p_status = 'cancelled'
  then
    null;
  else
    raise exception 'You cannot update this service request';
  end if;

  update public.service_requests
  set status = p_status
  where id = p_request_id;
end;
$$;

create or replace function public.propose_service_request_details(
  p_request_id uuid,
  p_quote_amount numeric,
  p_scheduled_at timestamptz,
  p_quote_note text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  acting_user uuid := auth.uid();
  request_row public.service_requests%rowtype;
begin
  if acting_user is null then
    raise exception 'Sign in to propose service details';
  end if;
  if p_quote_amount is null or p_quote_amount <= 0 then
    raise exception 'Enter a quote greater than zero';
  end if;
  if p_scheduled_at is null or p_scheduled_at <= now() then
    raise exception 'Choose a future appointment time';
  end if;
  if p_quote_note is not null and char_length(p_quote_note) > 1000 then
    raise exception 'The quote note is too long';
  end if;

  select * into request_row
  from public.service_requests
  where id = p_request_id
  for update;

  if not found
    or request_row.technician_id <> acting_user
    or request_row.status not in ('accepted', 'scheduled')
    or request_row.quote_status = 'proposed'
  then
    raise exception 'This request cannot receive a quote right now';
  end if;

  if not exists (
    select 1 from public.profiles
    where id = acting_user and role = 'Technician'
  ) or not exists (
    select 1 from public.subscriptions
    where user_id = acting_user
      and role = 'Technician'
      and status = 'active'
      and expires_at > now()
  ) then
    raise exception 'An active technician subscription is required';
  end if;

  update public.service_requests
  set quote_amount = p_quote_amount,
      quote_note = nullif(btrim(p_quote_note), ''),
      quote_status = 'proposed',
      scheduled_at = p_scheduled_at
  where id = p_request_id;
end;
$$;

create or replace function public.respond_to_service_quote(
  p_request_id uuid,
  p_accept boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  acting_user uuid := auth.uid();
  request_row public.service_requests%rowtype;
begin
  if acting_user is null then
    raise exception 'Sign in to respond to this quote';
  end if;

  select * into request_row
  from public.service_requests
  where id = p_request_id
  for update;

  if not found
    or request_row.customer_id <> acting_user
    or request_row.quote_status <> 'proposed'
  then
    raise exception 'This quote is no longer awaiting a response';
  end if;

  update public.service_requests
  set quote_status = case when p_accept then 'approved' else 'declined' end,
      status = case when p_accept then 'scheduled' else 'cancelled' end
  where id = p_request_id;
end;
$$;

create or replace function public.refresh_technician_busy_state()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  technician uuid;
begin
  technician := case when tg_op = 'DELETE'
    then old.technician_id else new.technician_id end;

  insert into public.technician_presence (user_id, is_busy)
  values (
    technician,
    exists (
      select 1 from public.service_requests
      where technician_id = technician and status = 'in_progress'
    )
  )
  on conflict (user_id) do update
  set is_busy = excluded.is_busy,
      updated_at = now();

  return null;
end;
$$;

drop trigger if exists refresh_technician_busy_state
  on public.service_requests;
create trigger refresh_technician_busy_state
after insert or update of status or delete on public.service_requests
for each row execute function public.refresh_technician_busy_state();

create or replace function public.notify_service_request_activity()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.user_notifications (
      user_id, notification_type, title, body, entity_id
    ) values (
      new.technician_id,
      'service_request',
      'New service request',
      'A customer sent you a service request.',
      new.id
    );
    return new;
  end if;

  if old.status is distinct from new.status then
    if new.status = 'accepted' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Request accepted',
          'The technician accepted your request.', new.id);
    elsif new.status = 'declined' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Request declined',
          'The technician cannot take this request.', new.id);
    elsif new.status = 'scheduled' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Service scheduled',
          'Your appointment has been scheduled.', new.id);
    elsif new.status = 'in_progress' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Service started',
          'Your technician has started the service.', new.id);
    elsif new.status = 'completed' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Service completed',
          'Your service request is complete.', new.id),
        (new.technician_id, 'service_request', 'Job completed',
          'The service request has been marked complete.', new.id);
    elsif new.status = 'cancelled' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (case when auth.uid() = new.customer_id
          then new.technician_id else new.customer_id end,
          'service_request', 'Request cancelled',
          'A service request was cancelled.', new.id);
    end if;
  end if;

  if old.quote_status is distinct from new.quote_status then
    if new.quote_status = 'proposed' then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.customer_id, 'service_request', 'Quote and time proposed',
          'Review the technician quote and proposed appointment.', new.id);
    elsif new.quote_status in ('approved', 'declined') then
      insert into public.user_notifications
        (user_id, notification_type, title, body, entity_id)
      values
        (new.technician_id, 'service_request',
          case when new.quote_status = 'approved'
            then 'Quote accepted' else 'Quote declined' end,
          case when new.quote_status = 'approved'
            then 'The customer accepted your quote.'
            else 'The customer declined your quote.' end,
          new.id);
    end if;
  end if;

  return new;
end;
$$;

drop trigger if exists notify_service_request_activity
  on public.service_requests;
create trigger notify_service_request_activity
after insert or update of status, quote_status on public.service_requests
for each row execute function public.notify_service_request_activity();

revoke all on function public.update_service_request_status(uuid, text)
  from public, anon;
revoke all on function public.propose_service_request_details(uuid, numeric, timestamptz, text)
  from public, anon;
revoke all on function public.respond_to_service_quote(uuid, boolean)
  from public, anon;
grant execute on function public.update_service_request_status(uuid, text)
  to authenticated;
grant execute on function public.propose_service_request_details(uuid, numeric, timestamptz, text)
  to authenticated;
grant execute on function public.respond_to_service_quote(uuid, boolean)
  to authenticated;

do $$
begin
  if exists (
    select 1 from pg_publication where pubname = 'supabase_realtime'
  ) and not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'technician_presence'
  ) then
    alter publication supabase_realtime add table public.technician_presence;
  end if;
end;
$$;