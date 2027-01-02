-- Spoken payments: Claude checks what the phone heard. These reads have their own daily limits.
-- Receipts: 10 a day per device, 15 per invite code, 150 for all. Speech: 30, 45 and 150. Each kind counts only its own.
alter table public.reads add column kind text not null default 'receipt' check (kind in ('receipt', 'speech'));

-- Dropped, not overloaded: two versions would make a one-argument call ambiguous.
-- p_kind has a default because the deployed Edge Function passes only the token until it is redeployed.
drop function public.reserve_read(text);

create function public.reserve_read(p_token_hash text, p_kind text default 'receipt') returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_device bigint;
  v_invite bigint;
  v_unlimited boolean;
  v_day date := public.koban_today();
  v_dev_max int := case p_kind when 'speech' then 30 else 10 end;
  v_code_max int := case p_kind when 'speech' then 45 else 15 end;
  v_dev_used int;
  v_read bigint;
begin
  perform pg_advisory_xact_lock(4242);  -- one reservation at a time keeps the counts exact
  select d.id, d.invite_id, i.unlimited into v_device, v_invite, v_unlimited
  from public.devices d join public.invite_codes i on i.id = d.invite_id
  where d.token_hash = p_token_hash and i.cancelled_at is null;
  if v_device is null then return jsonb_build_object('ok', false, 'reason', 'unknown'); end if;
  if v_unlimited then
    insert into public.reads (device_id, day, kind) values (v_device, v_day, p_kind) returning id into v_read;
    return jsonb_build_object('ok', true, 'read_id', v_read, 'reads_left', null);
  end if;
  select count(*) into v_dev_used from public.reads where day = v_day and kind = p_kind and device_id = v_device;
  if v_dev_used >= v_dev_max then return jsonb_build_object('ok', false, 'reason', 'device'); end if;
  if (select count(*) from public.reads r join public.devices d on d.id = r.device_id
      where r.day = v_day and r.kind = p_kind and d.invite_id = v_invite) >= v_code_max then
    return jsonb_build_object('ok', false, 'reason', 'code');
  end if;
  if (select count(*) from public.reads r join public.devices d on d.id = r.device_id
      join public.invite_codes i on i.id = d.invite_id
      where r.day = v_day and r.kind = p_kind and not i.unlimited) >= 150 then
    return jsonb_build_object('ok', false, 'reason', 'all');
  end if;
  insert into public.reads (device_id, day, kind) values (v_device, v_day, p_kind) returning id into v_read;
  return jsonb_build_object('ok', true, 'read_id', v_read, 'reads_left', v_dev_max - v_dev_used - 1);
end $$;

revoke execute on function public.reserve_read(text, text) from public, anon, authenticated;
grant execute on function public.reserve_read(text, text) to service_role;
