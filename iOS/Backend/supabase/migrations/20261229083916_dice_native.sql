-- Only install in a fresh test project. No legacy Telegram tables are used.
create schema dice_private;
revoke all on schema dice_private from public, anon, authenticated;
grant usage on schema dice_private to authenticated;

create table dice_private.rooms (
  code text primary key,
  capacity integer not null check (capacity between 2 and 6),
  members uuid[] not null,
  revision integer not null default 0,
  game jsonb not null,
  updated_at timestamptz not null default now(),
  check (cardinality(members) between 1 and capacity)
);
alter table dice_private.rooms enable row level security;
revoke all on dice_private.rooms from public, anon, authenticated;
-- All reads and writes go through command(). Even an accidental SELECT grant
-- must not expose invitation codes, member UUIDs or other players' games.
create policy no_direct_access on dice_private.rooms as restrictive for all
  to anon, authenticated using (false) with check (false);

-- Return the raw cell value. A missing upper face or an unknown category
-- is NULL. Zero is a legal entry for an unmatched lower category.
-- The fixed 10..50 bonuses belong only in getGrandTotal, after doubling.
create function dice_private.score(category text, dice integer[], first_flags boolean[])
returns integer language plpgsql immutable strict set search_path = '' as $$
declare
  face integer := array_position(array['ones','twos','threes','fours','fives','sixes'], category);
  matches integer;
  points integer;
begin
  if face is not null then
    matches := cardinality(array_positions(dice,face));
    if matches = 0 then return null; end if;
    return face * (matches - 3);
  end if;
  if category not in ('pair','twoPairs','set','smallStraight','largeStraight',
                      'fullHouse','fourKind','poker','chance') then return null; end if;

  -- Enumerate the 31 nonempty subsets. This selects the highest final value,
  -- including when a smaller doubled group beats a larger ordinary group.
  with positions as (
    select i, dice[i] as val, first_flags[i] as kept,
           row_number() over (partition by dice[i] order by i) as occurrence
    from generate_series(1,5) i
  ), hands as (
    select count(*) n, count(distinct val) kinds, max(val)-min(val) span,
           max(occurrence) last_occurrence, sum(val) subtotal,
           case when bool_and(kept) then 2 else 1 end multiplier
    from generate_series(1,31) mask
    join positions on (mask & (1 << (i-1))) <> 0
    group by mask
  )
  select coalesce(max(subtotal * multiplier),0) into points
  from hands where case category
    when 'pair' then n=2 and kinds=1
    -- JS pickDiceIndices takes the first two indices per face in this case.
    when 'twoPairs' then n=4 and kinds=2 and last_occurrence=2
    when 'set' then n=3 and kinds=1
    when 'smallStraight' then n=4 and kinds=4 and span=3
    when 'largeStraight' then n=5 and kinds=5 and span=4
    when 'fullHouse' then n=5 and kinds=2 and last_occurrence=3
    when 'fourKind' then n=4 and kinds=1
    when 'poker' then n=5 and kinds=1
    when 'chance' then n=5
  end;
  return points;
end
$$;

-- Sampling the first byte avoids the version and variant fields of a v4 UUID.
create function dice_private.die() returns integer
language plpgsql volatile set search_path = '' as $$
declare sample integer;
begin
  loop
    sample := get_byte(uuid_send(gen_random_uuid()),0);
    exit when sample < 252;
  end loop;
  return 1 + sample % 6;
end
$$;

-- The only privileged entry point. Clients never supply scores, user IDs,
-- seat indices, dice values or first-roll flags.
create function dice_private.command(action text, payload jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  actor uuid := auth.uid();
  room dice_private.rooms%rowtype;
  invite text := upper(btrim(payload->>'code'));
  nickname text := btrim(payload->>'name');
  seat integer;
  is_changed boolean := false;
  hand integer[];
  flags boolean[];
  selected integer[] := '{}';
  item jsonb;
  pos integer;
  thrown integer;
  category text := payload->>'category';
  cell integer;
  sheet jsonb;
  blank constant jsonb := '{"dice":[0,0,0,0,0],"first":[false,false,false,false,false],"rolls":0}';
  upper_keys constant text[] := array['ones','twos','threes','fours','fives','sixes'];
  lower_keys constant text[] := array['pair','twoPairs','set','smallStraight','largeStraight',
                                      'fullHouse','fourKind','poker','chance'];
begin
  if actor is null then raise exception 'authentication_required'; end if;
  if jsonb_typeof(payload) is distinct from 'object' or action is null
     or action not in ('create','join','read','roll','record','reopen') then
    raise exception 'invalid_action';
  end if;
  if action in ('create','join') and (
    jsonb_typeof(payload->'name') is distinct from 'string'
    or length(nickname) not between 1 and 24 or nickname ~ '[[:cntrl:]]'
  ) then raise exception 'invalid_name'; end if;

  if action = 'create' then
    if (payload->>'rules') is null or (payload->>'rules') not in ('kuzma','koro')
       or jsonb_typeof(payload->'capacity') is distinct from 'number'
       or (payload->>'capacity') !~ '^[2-6]$' then
      raise exception 'invalid_room';
    end if;
    insert into dice_private.rooms(code,capacity,members,game) values (
      upper(left(gen_random_uuid()::text,8) || right(gen_random_uuid()::text,8)),
      (payload->>'capacity')::int, array[actor],
      blank || jsonb_build_object('rules',payload->>'rules','names',jsonb_build_array(nickname),
                                  'scores','[{}]'::jsonb,'current',0)
    ) returning * into room;
    seat := 0;
  else
    if action = 'read' then
      select * into room from dice_private.rooms
        where code=invite and actor=any(members);
    else
      -- Lock before comparing the revision. Only a join can add a member.
      select * into room from dice_private.rooms
        where code=invite and (action='join' or actor=any(members)) for update;
    end if;
    if not found then raise exception 'room_unavailable'; end if;
    seat := array_position(room.members,actor)-1;
    if action = 'join' and seat is null then
      seat := cardinality(room.members);
      if seat >= room.capacity then raise exception 'room_full'; end if;
      room.members := array_append(room.members,actor);
      room.game := room.game || jsonb_build_object(
        'names', (room.game->'names') || jsonb_build_array(nickname),
        'scores', (room.game->'scores') || '[{}]'::jsonb
      );
      is_changed := true;
    elsif action in ('roll','record','reopen') then
      if (payload->'revision') is distinct from to_jsonb(room.revision) then
        raise exception 'stale_revision';
      end if;
      if cardinality(room.members) <> room.capacity then raise exception 'waiting_for_players'; end if;
      if seat <> (room.game->>'current')::int then raise exception 'not_your_turn'; end if;
      sheet := room.game->'scores'->seat;
      if sheet ?& (upper_keys || lower_keys) then raise exception 'game_finished'; end if;

      thrown := (room.game->>'rolls')::int;
      hand := array(select jsonb_array_elements_text(room.game->'dice')::int);
      flags := array(select jsonb_array_elements_text(room.game->'first')::boolean);
      if action = 'roll' then
        if thrown >= 3 then raise exception 'roll_limit'; end if;
        if jsonb_typeof(payload->'indices') is distinct from 'array' then
          raise exception 'invalid_indices';
        end if;
        if jsonb_array_length(payload->'indices') not between 1 and 5 then
          raise exception 'invalid_indices';
        end if;
        for item in select jsonb_array_elements(payload->'indices') loop
          if item::text !~ '^[0-4]$' then raise exception 'invalid_indices'; end if;
          pos := item::int + 1;
          if pos=any(selected) then raise exception 'invalid_indices'; end if;
          selected := array_append(selected,pos);
          hand[pos] := dice_private.die();
          flags[pos] := thrown=0;
        end loop;
        if thrown=0 and cardinality(selected)<>5 then raise exception 'invalid_indices'; end if;
        room.game := room.game || jsonb_build_object('dice',hand,'first',flags,'rolls',thrown+1);
      elsif action = 'record' then
        if thrown=0 or category is null or sheet ? category
           or (thrown<3 and category=any(lower_keys)) then raise exception 'invalid_category'; end if;
        cell := dice_private.score(category,hand,flags);
        if cell is null then raise exception 'invalid_category'; end if;
        room.game := jsonb_set(room.game, array['scores',seat::text,category], to_jsonb(cell))
          || blank || jsonb_build_object('current',(seat+1)%room.capacity);
      else
        -- Only exhausted hands with no legal cell can be reopened.
        if thrown<>3 or not (sheet ?& lower_keys) or exists(
          select 1 from unnest(hand) face where not (sheet ? upper_keys[face])
        ) then raise exception 'reopen_forbidden'; end if;
        room.game := room.game || blank;
      end if;
      is_changed := true;
    end if;
  end if;
  if is_changed then
    update dice_private.rooms set members=room.members,game=room.game,
      revision=room.revision+1,updated_at=now()
      where code=room.code returning * into room;
  end if;
  return jsonb_build_object('code',room.code,'seat',seat,'revision',room.revision,
                            'capacity',room.capacity,'game',room.game);
end
$$;

revoke all on all functions in schema dice_private from public, anon, authenticated;
grant execute on function dice_private.command(text,jsonb) to authenticated;

create function public.dice_action(action text, payload jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select dice_private.command(action,payload);
$$;
revoke all on function public.dice_action(text,jsonb) from public, anon;
grant execute on function public.dice_action(text,jsonb) to authenticated;
