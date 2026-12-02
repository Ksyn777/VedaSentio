#!/usr/bin/env python3
"""Real HTTP / PostgreSQL registry regression; same isolated server as API CI."""
from concurrent.futures import ThreadPoolExecutor
import json
import urllib.error
import urllib.request
import uuid

from test_api_access_http import BASE, login

checks = 0


def key():
    return str(uuid.uuid4())


def call(method, path, token=None, body=None, idem=None, rev=None):
    headers = {"Accept": "application/json", "Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    if idem is not None:
        headers["Idempotency-Key"] = idem
    if rev is not None:
        headers["If-Match"] = f'"{rev}"'
    req = urllib.request.Request(
        BASE + path, method=method, headers=headers,
        data=None if body is None else json.dumps(body).encode("utf-8"))
    try:
        with urllib.request.urlopen(req, timeout=15) as result:
            return result.status, json.loads(result.read())
    except urllib.error.HTTPError as error:
        return error.code, json.loads(error.read())


def expect(status, method, path, **kwargs):
    global checks
    actual, body = call(method, path, **kwargs)
    assert actual == status, f"{method} {path}: expected {status}, got {actual}"
    checks += 1
    return body


def main():
    owner = login("api-owner@example.invalid")
    caregiver = login("api-caregiver@example.invalid")
    viewer = login("api-viewer@example.invalid")
    outsider = login("api-outsider@example.invalid")
    base = "/api/homes/api_home_ci"
    devices = base + "/devices"
    payload = {"name": "Nowy czujnik", "room": "Kuchnia", "device_type": "door_contact"}

    expect(401, "POST", "/api/homes", body={"name": "QA"}, idem=key())
    expect(400, "POST", "/api/homes", token=owner, body={"name": "QA"})
    expect(400, "POST", "/api/homes", token=owner, body={"name": "QA", "role": "owner"}, idem=key())
    expect(400, "POST", "/api/homes", token=owner, body={"name": " "}, idem=key())

    # Concurrent identical creates return the same committed object.
    home_key = key()
    def create_home(_):
        return call("POST", "/api/homes", owner, {"name": "QA registry"}, home_key)
    with ThreadPoolExecutor(max_workers=2) as pool:
        first, second = list(pool.map(create_home, range(2)))
    assert first[0] == second[0] == 201 and first[1] == second[1]
    home = first[1]
    assert home["role"] == "owner" and home["revision"] == 1
    assert len([x for x in expect(200, "GET", "/api/homes", token=owner)
                if x["id"] == home["id"]]) == 1
    expect(409, "POST", "/api/homes", token=owner, body={"name": "Other"}, idem=home_key)
    new_home = "/api/homes/" + home["id"]
    expect(403, "PATCH", new_home, token=outsider, body={"name": "Other"}, rev=1)
    edited = expect(200, "PATCH", new_home, token=owner, body={"name": "QA edited"}, rev=1)
    assert edited["revision"] == 2 and edited["name"] == "QA edited"
    expect(409, "PATCH", new_home, token=owner, body={"name": "Stale"}, rev=1)

    for token in (caregiver, viewer, outsider):
        expect(403, "POST", devices, token=token, body=payload, idem=key())
    expect(401, "POST", devices, body=payload, idem=key())
    for bad in ({"name": "X", "device_type": "unknown"}, {**payload, "is_active": True},
                {**payload, "name": "x" * 101}, {**payload, "room": 5}):
        expect(400, "POST", devices, token=owner, body=bad, idem=key())

    dev_key = key()
    def create_device(_):
        return call("POST", devices, owner, payload, dev_key)
    with ThreadPoolExecutor(max_workers=2) as pool:
        first, second = list(pool.map(create_device, range(2)))
    assert first[0] == second[0] == 201 and first[1] == second[1]
    d = first[1]
    assert d["lifecycle"] == "pending" and d["connection"] == "unknown"
    assert not d["is_active"] and not d["is_online"] and d["last_seen_at"] is None
    assert d["test_status"] == "not_tested" and not d["legacy"]
    path = devices + "/" + d["id"]
    assert expect(200, "GET", path, token=viewer)["id"] == d["id"]
    expect(200, "GET", path, token=caregiver)
    expect(403, "GET", path, token=outsider)
    expect(404, "GET", devices + "/unknown", token=owner)
    expect(409, "POST", devices, token=owner, body={**payload, "room": "Other"}, idem=dev_key)
    expect(400, "PATCH", path, token=owner, body={"name": "No revision"})
    expect(403, "PATCH", path, token=caregiver, body={"name": "Denied"}, rev=1)
    expect(400, "PATCH", path, token=owner, body={"lifecycle": "active"}, rev=1)
    expect(400, "PATCH", path, token=owner, body={}, rev=1)
    def edit_device(name):
        return call("PATCH", path, owner, {"name": name}, rev=1)
    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(edit_device, ["First", "Second"]))
    assert sorted(status for status, _ in results) == [200, 409]
    edited = expect(200, "GET", path, token=owner)
    assert edited["revision"] == 2 and edited["name"] in ("First", "Second")
    expect(403, "POST", path + "/retire", token=viewer, body={"reason": "QA"}, idem=key(), rev=2)
    retire_key = key()
    retired = expect(202, "POST", path + "/retire", token=owner, body={"reason": "QA"}, idem=retire_key, rev=2)
    assert retired["lifecycle"] == "retired" and retired["connection"] == "not_applicable"
    assert not retired["is_active"] and not retired["is_online"] and not retired["revocation_pending"]
    assert retired == expect(202, "POST", path + "/retire", token=owner, body={"reason": "QA"}, idem=retire_key, rev=2)
    expect(409, "PATCH", path, token=owner, body={"name": "Retired"}, rev=3)

    # Legacy device with a real unresolved alarm. Retirement cannot resolve it.
    legacy = expect(200, "GET", devices + "/sos_one", token=owner)
    assert legacy["legacy"] and legacy["is_active"]
    before = expect(200, "GET", base + "/alarms?active=true", token=owner)
    retired = expect(202, "POST", devices + "/sos_one/retire", token=owner,
                     body={"reason": "Legacy QA"}, idem=key(), rev=legacy["revision"])
    assert retired["lifecycle"] == "retired" and retired["revocation_pending"]
    after = expect(200, "GET", base + "/alarms?active=true", token=owner)
    assert {a["id"]: a["status"] for a in before} == {a["id"]: a["status"] for a in after}
    events = expect(200, "GET", base + "/events", token=owner)
    assert any(e["device_id"] == "sos_one" for e in events)
    print(f"[REGISTRY-CI] PASS: {checks} HTTP checks plus concurrent creates and revisions.")


if __name__ == "__main__":
    main()
