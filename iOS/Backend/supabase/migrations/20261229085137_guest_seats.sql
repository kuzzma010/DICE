-- Device capability for the private test build. The 256-bit secret is passed
-- over HTTPS in a header, never in invitation URLs, RPC arguments or rows.
create function dice_private.seat_identity() returns uuid
language plpgsql stable security invoker set search_path = '' as $$
declare
  uid uuid := auth.uid();
  token text;
begin
  if uid is not null then return uid; end if;
  token := nullif(current_setting('request.headers',true),'')::jsonb->>'x-dice-device';
  if token is null or token !~ '^[0-9a-f]{64}$' then
    raise exception 'authentication_required';
  end if;
  return encode(substring(sha256(decode(token,'hex')) from 1 for 16),'hex')::uuid;
end
$$;
revoke all on function dice_private.seat_identity() from public, anon, authenticated;

-- Preserve the tested command body, changing only how the seat is resolved.
-- Abort on schema drift rather than installing a partially functional API.
do $$
declare
  ddl text := pg_get_functiondef('dice_private.command(text,jsonb)'::regprocedure);
begin
  if strpos(ddl,'actor uuid := auth.uid();')=0 then raise exception 'unexpected_command_version'; end if;
  execute replace(ddl,'actor uuid := auth.uid();','actor uuid := dice_private.seat_identity();');
end
$$;
grant usage on schema dice_private to anon;
grant execute on function dice_private.command(text,jsonb) to anon;
create function public.dice_guest(action text, payload jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select dice_private.command(action,payload);
$$;
revoke all on function public.dice_guest(text,jsonb) from public,authenticated;
grant execute on function public.dice_guest(text,jsonb) to anon;
