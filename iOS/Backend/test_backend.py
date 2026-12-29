"""Runs against a temporary socket-only PostgreSQL cluster. No external DSNs."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
from pathlib import Path
from subprocess import run
from tempfile import TemporaryDirectory
from threading import Barrier
from uuid import uuid4
import re
import sys

import psycopg
from psycopg.types.json import Jsonb

ROOT = Path(__file__).resolve().parent
UPPER = "ones twos threes fours fives sixes".split()
LOWER = "pair twoPairs set smallStraight largeStraight fullHouse fourKind poker chance".split()
ALL = list(range(5))


@contextmanager
def cluster():
    with TemporaryDirectory(prefix="dice-") as socket:
        db = str(Path(socket) / "pg")
        run(["initdb", "-D", db, "-U", "postgres", "-A", "trust",
             "-E", "UTF8", "--locale=C"], check=True, capture_output=True)
        run(["pg_ctl", "-D", db, "-l", str(Path(socket) / "log"),
             "-o", f"-k '{socket}' -c listen_addresses='' -p 59941", "-w", "start"], check=True)
        try:
            with psycopg.connect(host=socket, port=59941, user="postgres", dbname="postgres",
                                 autocommit=True) as admin:
                admin.execute((ROOT / "bootstrap-test.sql").read_text())
                for sql in sorted((ROOT / "supabase/migrations").glob("*.sql")):
                    admin.execute(sql.read_text())
                yield admin
        finally:
            run(["pg_ctl", "-D", db, "-m", "fast", "-w", "stop"], check=True)


def client(admin, uid=None, role="authenticated"):
    db = psycopg.connect(admin.info.dsn, autocommit=True)
    db.execute("set role " + role)
    if uid:
        db.execute("select set_config('request.jwt.claim.sub', %s, false)", (str(uid),))
    return db


def rpc(db, action, **payload):
    return db.execute("select public.dice_action(%s,%s)", (action, Jsonb(payload))).fetchone()[0]


def reject(message, call, *args, **kwargs):
    try:
        call(*args, **kwargs)
    except psycopg.Error as error:
        assert message in error.diag.message_primary, error
    else:
        raise AssertionError("Expected " + message)


def race(left, right, action, **payload):
    barrier = Barrier(2)

    def invoke(db):
        barrier.wait(timeout=5)
        try:
            return rpc(db, action, **payload)
        except psycopg.Error as error:
            return error.diag.message_primary

    with ThreadPoolExecutor(max_workers=2) as pool:
        return list(pool.map(invoke, [left, right]))


def access_and_turns(admin):
    uid = uuid4()
    a, a2 = client(admin, uid), client(admin, uid)
    b, c = client(admin, uuid4()), client(admin, uuid4())
    reject("permission denied", rpc, client(admin, role="anon"), "read")
    reject("authentication_required", rpc, client(admin), "create")
    reject("permission denied", a.execute, "select * from dice_private.rooms")
    reject("invalid_name", rpc, a, "create", name=" " * 3, rules="kuzma", capacity=2)
    reject("invalid_room", rpc, a, "create", name="A", rules="kuzma", capacity=7)
    room = rpc(a, "create", name="Аня", rules="kuzma", capacity=2)
    code = room["code"]
    assert re.fullmatch("[0-9A-F]{16}", code)
    assert room["game"]["names"] == ["Аня"] and room["seat"] == room["revision"] == 0
    with admin.transaction():
        admin.execute("grant select on dice_private.rooms to authenticated")
        admin.execute("set local role authenticated")
        assert admin.execute("select count(*) from dice_private.rooms").fetchone()[0] == 0
        admin.execute("reset role")
        admin.execute("revoke select on dice_private.rooms from authenticated")
    reject("waiting_for_players", rpc, a, "roll", code=code, revision=0, indices=ALL)
    reject("room_unavailable", rpc, b, "read", code=code)
    reject("room_unavailable", rpc, b, "roll", code=code, revision=0, indices=ALL)
    joins = race(b, c, "join", code=code.lower(), name="Guest")
    assert joins.count("room_full") == 1
    guest = [b, c][1 - joins.index("room_full")]
    again = rpc(guest, "join", code=code, name="Guest")
    assert again["seat"] == again["revision"] == 1 and len(again["game"]["names"]) == 2
    reject("not_your_turn", rpc, guest, "roll", code=code, revision=1, indices=ALL)
    reject("invalid_category", rpc, a, "record", code=code, revision=1, category="chance")
    for indices in [[], [1], [0, 1, 1, 3, 4], [0, 1, 2, 3, 5], ["0", 1, 2, 3, 4], None]:
        reject("invalid_indices", rpc, a, "roll", code=code, revision=1, indices=indices)
    results = race(a, a2, "roll", code=code, revision=1, indices=ALL)
    assert results.count("stale_revision") == 1
    state = rpc(a2, "read", code=code)
    assert state in results and state["revision"] == 2
    hand = state["game"]["dice"]
    assert all(1 <= d <= 6 for d in hand) and state["game"]["first"] == [True] * 5
    reject("invalid_category", rpc, a, "record", code=code, revision=2, category="pair")
    reject("reopen_forbidden", rpc, a, "reopen", code=code, revision=2)
    second = rpc(a, "roll", code=code, revision=2, indices=[1, 3], dice=[6] * 5)
    assert second["game"]["dice"][::2] == hand[::2]
    assert second["game"]["first"] == [True, False, True, False, True]
    third = rpc(a, "roll", code=code, revision=3, indices=[0])
    assert third["game"]["first"] == [False, False, True, False, True]
    assert rpc(guest, "read", code=code)["game"] == third["game"]
    reject("roll_limit", rpc, a, "roll", code=code, revision=4, indices=[1])
    reject("reopen_forbidden", rpc, a, "reopen", code=code, revision=4)
    reject("invalid_category", rpc, a, "record", code=code, revision=4, category="other")
    missing = next(face for face in range(1, 7) if face not in third["game"]["dice"])
    reject("invalid_category", rpc, a, "record", code=code, revision=4, category=UPPER[missing - 1])
    writes = race(a, a2, "record", code=code, revision=4, category="chance", score=999)
    assert writes.count("stale_revision") == 1
    final = rpc(guest, "read", code=code)
    assert final["revision"] == 5 and final["game"]["current"] == 1
    assert final["game"]["scores"] == [{"chance": sum(third["game"]["dice"])}, {}]
    assert final["game"]["rolls"] == 0 and final["game"]["dice"] == [0] * 5
    # Fixture for the edge case where the only free cell requires a missing face.
    fixture = final["game"]
    fixture.update(dice=[1, 2, 3, 4, 5], first=[False] * 5, rolls=3)
    fixture["scores"][1] = dict.fromkeys(LOWER + UPPER[:-1], 0)
    admin.execute("update dice_private.rooms set game=%s where code=%s", (Jsonb(fixture), code))
    reopened = rpc(guest, "reopen", code=code, revision=5)
    assert reopened["game"]["current"] == 1 and reopened["game"]["rolls"] == 0
    assert reopened["game"]["scores"] == fixture["scores"]
    print("PASS  RLS, room membership, reconnect, turn locks, simultaneous joins/rolls/writes")


def device_access(admin):
    def guest(db, action, **payload):
        return db.execute("select public.dice_guest(%s,%s)", (action, Jsonb(payload))).fetchone()[0]

    a, b = client(admin, role="anon"), client(admin, role="anon")
    reject("authentication_required", guest, a, "create")
    for db, token in [(a, "ab"*32), (b, "cd"*32)]:
        db.execute("select set_config('request.headers',%s,false)", ('{"x-dice-device":"' + token + '"}',))
    code = guest(a, "create", name="Host", capacity=2, rules="kuzma")["code"]
    reject("room_unavailable", guest, b, "read", code=code)
    assert guest(b, "join", code=code, name="Guest")["seat"] == 1
    reject("not_your_turn", guest, b, "roll", code=code, revision=1, indices=ALL)
    turn = guest(a, "roll", code=code, revision=1, indices=ALL)
    assert guest(b, "read", code=code)["game"] == turn["game"]
    print("PASS  Device-bound guest seats, missing or invalid identity, sync and turns")


def full_round(admin):
    players = [client(admin, uuid4()) for _ in range(6)]
    state = rpc(players[0], "create", name="Host", capacity=6, rules="koro")
    code = state["code"]
    for i in range(1, 6):
        state = rpc(players[i], "join", code=code, name=f"Guest {i}")
    for round_index in range(15):
        for seat, db in enumerate(players):
            assert state["game"]["current"] == seat
            for attempt in range(100):
                for _ in range(3):
                    state = rpc(db, "roll", code=code, revision=state["revision"], indices=ALL)
                    available = [UPPER[d - 1] for d in state["game"]["dice"]
                                 if UPPER[d - 1] not in state["game"]["scores"][seat]]
                    if round_index >= len(LOWER) and available:
                        break
                if round_index == 1:
                    reject("invalid_category", rpc, db, "record", code=code,
                           revision=state["revision"], category=LOWER[0])
                if round_index < len(LOWER) or available:
                    state = rpc(db, "record", code=code, revision=state["revision"],
                                category=LOWER[round_index] if round_index < len(LOWER) else available[0])
                    break
                state = rpc(db, "reopen", code=code, revision=state["revision"])
                assert state["game"]["current"] == seat and state["game"]["rolls"] == 0
            else:
                raise AssertionError("No eligible score for 100 hands")
    assert all(len(row) == 15 for row in state["game"]["scores"])
    reject("game_finished", rpc, players[0], "roll", code=code, revision=state["revision"], indices=ALL)
    print("PASS  Koro, 6 players, 90 turns, 15 categories per player, game over")


def parity(admin):
    # Reuse the same original-JS fixture as the Swift parity test.
    fixture = run(["node", str(ROOT.parent / "Tools/parity.mjs")],
                  check=True, capture_output=True).stdout
    assert len(fixture) == 7776 * 32 * 54
    cases = [(n, n % 32) for n in range(7776)]
    for dice in ([1, 1, 1, 2, 2], [1, 2, 3, 4, 5], [6] * 5, [1, 3, 2, 1, 4], [3, 3, 6, 6, 6]):
        n = sum((d - 1) * 6**i for i, d in enumerate(dice))
        cases.extend((n, mask) for mask in range(32))
    hands = [[n // (6**i) % 6 + 1 for i in ALL] for n, _ in cases]
    flags = [[bool(mask & (1 << i)) for i in ALL] for _, mask in cases]
    rows = admin.execute("""
        with input as (select %s::int[][] as hands, %s::bool[][] as flags)
        select i, array(
            select dice_private.score(category,array(select unnest(hands[i:i])),array(select unnest(flags[i:i])))
            from unnest(%s::text[]) category
        ) from input, generate_subscripts(hands,1) i
    """, (hands, flags, UPPER + LOWER)).fetchall()
    assert len(rows) == len(cases)
    for index, actual in rows:
        n, mask = cases[index - 1]
        start = (n * 32 + mask) * 54 + 1
        expected = [None if fixture[p+2] == 2 else int.from_bytes(fixture[p+1:p+2], "little", signed=True)
                    for p in range(start, start + 45, 3)]
        assert actual == expected, (hands[index - 1], flags[index - 1], actual, expected)
    print(f"PASS  SQL vs script.js, {len(cases)*15} scores including all 7776 ordered hands")


if __name__ == "__main__":
    if not __debug__:
        raise RuntimeError("Run tests without -O")
    with cluster() as connection:
        access_and_turns(connection)
        device_access(connection)
        full_round(connection)
        if "--parity" in sys.argv:
            parity(connection)
