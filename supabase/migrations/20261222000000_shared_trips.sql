-- Shared trips: people on a trip see the shared costs, who paid, and who owes whom.
-- The app calls only the functions below. The tables have row-level security and no policy,
-- so nobody reads or writes them directly.

create table public.shared_trips (
  id uuid primary key,  -- the trip id of the owner's phone
  name text not null check (char_length(btrim(name)) between 1 and 60),
  start_day date not null,
  end_day date not null,
  rates jsonb not null default '{}',
  owner_id uuid references public.profiles (user_id) on delete set null,
  code text not null unique,
  created_at timestamptz not null default now(),
  check (end_day >= start_day)
);

-- A person on a trip. [user_id] null is a person with only a name: no Koban, or no longer a member.
create table public.trip_people (
  id uuid primary key,
  trip_id uuid not null references public.shared_trips on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 30),
  user_id uuid references public.profiles (user_id) on delete set null,
  added_at timestamptz not null default now(),
  unique (trip_id, user_id)
);
create index on public.trip_people (user_id);

create table public.trip_requests (
  trip_id uuid not null references public.shared_trips on delete cascade,
  user_id uuid not null references public.profiles (user_id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (trip_id, user_id)
);
create index on public.trip_requests (user_id);

-- A shared cost, or money that one person paid back to another ([is_payback], one id in [people]).
-- The cost is split evenly between [people].
create table public.trip_costs (
  id uuid primary key,
  trip_id uuid not null references public.shared_trips on delete cascade,
  title text not null check (char_length(btrim(title)) between 1 and 60),
  amount numeric(14, 2) not null check (amount > 0),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  paid_by uuid not null references public.trip_people on delete cascade,
  people uuid[] not null check (cardinality(people) between 1 and 20),
  is_payback boolean not null default false,
  paid_at timestamptz not null,
  changed_by uuid references public.trip_people on delete set null,
  changed_at timestamptz not null default now(),
  deleted boolean not null default false
);
create index on public.trip_costs (trip_id);

alter table public.shared_trips enable row level security;
alter table public.trip_people enable row level security;
alter table public.trip_requests enable row level security;
alter table public.trip_costs enable row level security;
revoke all on public.shared_trips, public.trip_people, public.trip_requests, public.trip_costs from anon, authenticated;

-- ---- Helpers ----

/** The caller's person on the trip, or null when the caller is not on it. */
create function private.my_trip_person(p_trip uuid) returns uuid
language sql security definer set search_path = '' stable as $$
  select id from public.trip_people where trip_id = p_trip and user_id = (select auth.uid())
$$;

create function private.owns_trip(p_trip uuid) returns boolean
language sql security definer set search_path = '' stable as $$
  select exists (select 1 from public.shared_trips where id = p_trip and owner_id = (select auth.uid()))
$$;

/** True for an object of at most 20 currencies, each with a number above 0 as text. */
create function private.good_rates(p_rates jsonb) returns boolean
language plpgsql immutable set search_path = '' as $$
begin
  if p_rates is null or jsonb_typeof(p_rates) <> 'object' then return false; end if;
  return (select count(*) <= 20 and coalesce(bool_and(
            key ~ '^[A-Z]{3}$' and value ~ '^[0-9]{1,9}(\.[0-9]{1,9})?$' and value ~ '[1-9]'), true)
          from jsonb_each_text(p_rates));
end $$;

create function private.new_trip_code() returns text
language plpgsql set search_path = '' as $$
declare
  v_alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';  -- no 0/O or 1/I, as group codes
  v_code text;
begin
  loop
    v_code := 'TRP-';
    for i in 1..6 loop
      v_code := v_code || substr(v_alphabet, 1 + floor(random() * length(v_alphabet))::int, 1);
    end loop;
    exit when not exists (select 1 from public.shared_trips where code = v_code);
  end loop;
  return v_code;
end $$;

/** After a member leaves or deletes the account: pass the owner role on, or delete a trip with no member. */
create function private.after_trip_person_left() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if not exists (select 1 from public.trip_people where trip_id = old.trip_id and user_id is not null) then
    delete from public.shared_trips where id = old.trip_id;
  else
    update public.shared_trips t set owner_id = (
      select user_id from public.trip_people where trip_id = old.trip_id and user_id is not null
      order by added_at, id limit 1)
    where t.id = old.trip_id and (t.owner_id is null or t.owner_id = old.user_id);
  end if;
  return null;
end $$;
create trigger trip_person_unlinked after update of user_id on public.trip_people
  for each row when (old.user_id is not null and new.user_id is null) execute function private.after_trip_person_left();
create trigger trip_person_deleted after delete on public.trip_people
  for each row when (old.user_id is not null) execute function private.after_trip_person_left();

-- ---- Reads ----

/** Everything the caller may see: each trip the caller is on, with its people, costs and (for the owner) requests. */
create function public.read_trips() returns jsonb
language sql security definer set search_path = '' stable as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', t.id, 'name', t.name, 'start_day', t.start_day, 'end_day', t.end_day, 'rates', t.rates,
    'code', t.code, 'is_owner', t.owner_id = me.user_id, 'me', me.id,
    'people', (select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name, 'member', p.user_id is not null)
                                order by p.added_at, p.id)
               from public.trip_people p where p.trip_id = t.id),
    'costs', (select coalesce(jsonb_agg(jsonb_build_object(
                'id', c.id, 'title', c.title, 'amount', c.amount::text, 'currency', c.currency, 'paid_by', c.paid_by,
                'people', c.people, 'is_payback', c.is_payback,
                'paid_at', (extract(epoch from c.paid_at) * 1000)::bigint, 'changed_by', c.changed_by)
                order by c.paid_at desc, c.id), '[]')
              from public.trip_costs c where c.trip_id = t.id and not c.deleted),
    'requests', case when t.owner_id = me.user_id then
                  (select coalesce(jsonb_agg(jsonb_build_object('user_id', r.user_id, 'name', f.alias) order by r.created_at), '[]')
                   from public.trip_requests r join public.profiles f on f.user_id = r.user_id
                   where r.trip_id = t.id and r.created_at > now() - interval '7 days')
                else '[]' end)), '[]')
  from public.trip_people me join public.shared_trips t on t.id = me.trip_id
  where me.user_id = (select auth.uid())
$$;

-- ---- Actions. Each returns a short status word the app maps to a message. ----

/** Shares a trip of this phone, or changes a shared trip of the caller. */
create function public.save_shared_trip(p_id uuid, p_name text, p_start date, p_end date, p_rates jsonb) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not private.active_account() then return 'no_account'; end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 60 or p_start is null or p_end is null
     or p_end < p_start or not private.good_rates(p_rates) then return 'bad_trip'; end if;
  if exists (select 1 from public.shared_trips where id = p_id) then
    if not private.owns_trip(p_id) then return 'not_owner'; end if;
    if exists (select 1 from public.trip_costs where trip_id = p_id and not deleted
               and currency <> 'MYR' and not p_rates ? currency) then return 'rate_in_use'; end if;
    update public.shared_trips set name = btrim(p_name), start_day = p_start, end_day = p_end, rates = p_rates
    where id = p_id;
    return 'ok';
  end if;
  if (select count(*) from public.trip_people where user_id = (select auth.uid())) >= 20 then return 'too_many_trips'; end if;
  insert into public.shared_trips (id, name, start_day, end_day, rates, owner_id, code)
  values (p_id, btrim(p_name), p_start, p_end, p_rates, (select auth.uid()), private.new_trip_code());
  insert into public.trip_people (id, trip_id, name, user_id)
  select gen_random_uuid(), p_id, alias, user_id from public.profiles where user_id = (select auth.uid());
  return 'ok';
end $$;

create function public.delete_shared_trip(p_trip uuid) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if not private.owns_trip(p_trip) then return 'not_owner'; end if;
  delete from public.shared_trips where id = p_trip;
  return 'ok';
end $$;

create function public.join_trip(p_code text) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_trip uuid;
begin
  if not private.active_account() then return 'no_account'; end if;
  -- Counted before the code is looked up, so a person cannot try many codes.
  if (select count(*) from public.trip_requests where user_id = (select auth.uid()) and created_at > now() - interval '7 days') >= 5 then
    return 'too_many_requests';
  end if;
  select id into v_trip from public.shared_trips where code = upper(btrim(coalesce(p_code, '')));
  if v_trip is null then return 'unknown'; end if;
  if private.my_trip_person(v_trip) is not null then return 'already'; end if;
  if (select count(*) from public.trip_people where user_id = (select auth.uid())) >= 20 then return 'too_many_trips'; end if;
  insert into public.trip_requests (trip_id, user_id) values (v_trip, (select auth.uid()))
  on conflict (trip_id, user_id) do update set created_at = now();
  return 'ok';
end $$;

create function public.answer_trip_request(p_trip uuid, p_user uuid, p_approve boolean) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_fresh boolean;
begin
  if not private.owns_trip(p_trip) then return 'not_owner'; end if;
  if p_approve and (select count(*) from public.trip_people where trip_id = p_trip) >= 20 then return 'full'; end if;
  delete from public.trip_requests where trip_id = p_trip and user_id = p_user
  returning created_at > now() - interval '7 days' into v_fresh;
  if v_fresh is null or not v_fresh then return 'expired'; end if;
  if not p_approve then return 'declined'; end if;
  insert into public.trip_people (id, trip_id, name, user_id)
  select gen_random_uuid(), p_trip, alias, user_id from public.profiles where user_id = p_user
  on conflict (trip_id, user_id) do nothing;
  return 'ok';
end $$;

/** Adds a person with only a name. */
create function public.add_trip_person(p_trip uuid, p_name text) returns text
language plpgsql security definer set search_path = '' as $$
begin
  if private.my_trip_person(p_trip) is null then return 'not_member'; end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 30 then return 'bad_name'; end if;
  if (select count(*) from public.trip_people where trip_id = p_trip) >= 20 then return 'full'; end if;
  insert into public.trip_people (id, trip_id, name) values (gen_random_uuid(), p_trip, btrim(p_name));
  return 'ok';
end $$;

/** Takes a person off the trip: the owner takes anyone, and each member takes only themselves (leaves).
    A person with costs stays as a name, so the sums stay right. */
create function public.remove_trip_person(p_person uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_trip uuid;
  v_user uuid;
begin
  select trip_id, user_id into v_trip, v_user from public.trip_people where id = p_person;
  if v_trip is null then return 'gone'; end if;
  if not private.owns_trip(v_trip) and v_user is distinct from (select auth.uid()) then return 'not_owner'; end if;
  if exists (select 1 from public.trip_costs where trip_id = v_trip and (paid_by = p_person or p_person = any (people))) then
    if v_user is null then return 'has_costs'; end if;
    update public.trip_people set user_id = null where id = p_person;
  else
    delete from public.trip_people where id = p_person;
  end if;
  return 'ok';
end $$;

/** Adds a cost, or changes the cost [p_id]. Any member can change any cost. The last change wins.
    A deleted cost comes back, which is the Undo of a delete. */
create function public.save_trip_cost(
  p_trip uuid, p_id uuid, p_title text, p_amount numeric, p_currency text, p_paid_by uuid, p_people uuid[],
  p_is_payback boolean, p_paid_at timestamptz) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid := private.my_trip_person(p_trip);
  v_people uuid[];
begin
  if v_me is null then return 'not_member'; end if;
  select array_agg(distinct x order by x) into v_people from unnest(p_people) x;
  if char_length(btrim(coalesce(p_title, ''))) not between 1 and 60 or p_amount is null or p_amount < 0.01
     or p_amount >= 1000000000000 or p_paid_at is null or p_is_payback is null then return 'bad_cost'; end if;
  if v_people is null or p_paid_by is null
     or (select count(*) from public.trip_people where trip_id = p_trip and id = any (v_people)) <> cardinality(v_people)
     or not exists (select 1 from public.trip_people where trip_id = p_trip and id = p_paid_by) then return 'bad_people'; end if;
  if p_is_payback and (cardinality(v_people) <> 1 or v_people[1] = p_paid_by or p_currency is distinct from 'MYR') then
    return 'bad_people';
  end if;
  if p_currency is null or (p_currency <> 'MYR' and not (select rates ? p_currency from public.shared_trips where id = p_trip)) then
    return 'no_rate';
  end if;
  if exists (select 1 from public.trip_costs where id = p_id and trip_id <> p_trip) then return 'bad_cost'; end if;
  if not exists (select 1 from public.trip_costs where id = p_id)
     and (select count(*) from public.trip_costs where trip_id = p_trip) >= 1000 then return 'full'; end if;
  insert into public.trip_costs (id, trip_id, title, amount, currency, paid_by, people, is_payback, paid_at, changed_by)
  values (p_id, p_trip, btrim(p_title), p_amount, p_currency, p_paid_by, v_people, p_is_payback, p_paid_at, v_me)
  on conflict (id) do update set title = excluded.title, amount = excluded.amount, currency = excluded.currency,
    paid_by = excluded.paid_by, people = excluded.people, is_payback = excluded.is_payback, paid_at = excluded.paid_at,
    changed_by = excluded.changed_by, changed_at = now(), deleted = false;
  return 'ok';
end $$;

create function public.delete_trip_cost(p_id uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare
  v_me uuid;
begin
  select private.my_trip_person(trip_id) into v_me from public.trip_costs where id = p_id;
  if v_me is null then return 'gone'; end if;
  update public.trip_costs set deleted = true, changed_by = v_me, changed_at = now() where id = p_id;
  return 'ok';
end $$;

-- Only signed-in people call the actions. The helpers are not callable at all.
revoke execute on function private.my_trip_person(uuid), private.owns_trip(uuid), private.good_rates(jsonb),
  private.new_trip_code(), private.after_trip_person_left() from public, anon, authenticated;
revoke execute on function public.read_trips(), public.save_shared_trip(uuid, text, date, date, jsonb),
  public.delete_shared_trip(uuid), public.join_trip(text), public.answer_trip_request(uuid, uuid, boolean),
  public.add_trip_person(uuid, text), public.remove_trip_person(uuid),
  public.save_trip_cost(uuid, uuid, text, numeric, text, uuid, uuid[], boolean, timestamptz),
  public.delete_trip_cost(uuid) from public, anon;
grant execute on function public.read_trips(), public.save_shared_trip(uuid, text, date, date, jsonb),
  public.delete_shared_trip(uuid), public.join_trip(text), public.answer_trip_request(uuid, uuid, boolean),
  public.add_trip_person(uuid, text), public.remove_trip_person(uuid),
  public.save_trip_cost(uuid, uuid, text, numeric, text, uuid, uuid[], boolean, timestamptz),
  public.delete_trip_cost(uuid) to authenticated;
