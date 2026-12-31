"""Isolated synthetic OpenBao storage/auth acceptance; never print key material."""
import base64
import http.client
import json
import os
from pathlib import Path
import secrets
import sys
import time

phase = sys.argv[1]
fixture = Path("/fixture/synthetic.json")
def request(method, route, token=None, payload=None, wanted=None, log=True):
    headers = {"Content-Type": "application/json"}
    if token:
        headers["X-Vault-Token"] = token
    client = http.client.HTTPConnection("bao", 8200, timeout=15)
    try:
        client.request(method, "/v1" + route, body=None if payload is None else json.dumps(payload).encode(), headers=headers)
        response = client.getresponse()
        status = response.status
        data = response.read()
    finally:
        client.close()
    if wanted is not None and status not in wanted:
        raise AssertionError(f"{method} {route}: expected {wanted}, got {status}")
    if wanted is not None and log:
        print(f"PASS {method} {route}: {status}")
    try:
        parsed = json.loads(data) if data else {}
    except ValueError:
        parsed = {}
    return status, parsed

def wait_health(expected):
    for i in range(50):
        try:
            status, result = request("GET", "/sys/health", log=False)
            if status == expected:
                print(f"PASS health expected state: {status}")
                return result
        except OSError:
            pass
        time.sleep(1)
    raise AssertionError(f"health did not reach {expected}")

def persist(data):
    os.umask(0o077)
    fixture.write_text(json.dumps(data))
    os.chmod(fixture, 0o600)

def unseal(key):
    _, result = request("PUT", "/sys/unseal", payload={"key":key}, wanted=(200,))
    assert result.get("sealed") is False
    assert wait_health(200).get("sealed") is False

def get_marker(root):
    _, payload = request("GET", "/hhf-synthetic/data/marker", token=root, wanted=(200,))
    return payload["data"]["data"]["marker"]

if phase == "create":
    health = wait_health(501)
    assert health.get("initialized") is False and health.get("sealed") is True
    _, init = request("PUT", "/sys/init", payload={"secret_shares":1,"secret_threshold":1}, wanted=(200,))
    key = init["keys_base64"][0]
    token = init["root_token"]
    marker = "hhf-synthetic-"+secrets.token_hex(16)
    updated = "hhf-updated-"+secrets.token_hex(16)
    state={"key":key,"root":token,"value":updated}
    persist(state)
    assert wait_health(503).get("sealed") is True
    unseal(key)
    request("POST", "/sys/mounts/hhf-synthetic", token=token, payload={"type":"kv","options":{"version":"2"}}, wanted=(204,))
    request("POST", "/hhf-synthetic/data/marker", token=token, payload={"data":{"marker":marker}}, wanted=(200,204))
    assert get_marker(token)==marker
    request("GET", "/hhf-synthetic/data/marker", wanted=(403,))
    request("GET", "/hhf-synthetic/data/marker", token="hvs.invalid-synthetic", wanted=(403,))
    request("PUT", "/sys/policies/acl/hhf-test-reader", token=token, payload={"policy":'path "hhf-synthetic/data/marker" { capabilities = ["read"] }'}, wanted=(204,))
    _, minted=request("POST","/auth/token/create",token=token,payload={"policies":["hhf-test-reader"],"ttl":"10m","no_default_policy":True},wanted=(200,))
    reader=minted["auth"]["client_token"]
    state["reader"]=reader; persist(state)
    assert get_marker(reader)==marker
    request("POST","/hhf-synthetic/data/marker",token=reader,payload={"data":{"marker":"forbidden"}},wanted=(403,))
    request("DELETE","/hhf-synthetic/metadata/marker",token=reader,wanted=(403,))
    assert get_marker(token)==marker
    request("POST","/hhf-synthetic/data/marker",token=token,payload={"data":{"marker":updated},"options":{"cas":1}},wanted=(200,204))
    assert get_marker(token)==updated
    request("POST","/hhf-synthetic/data/marker",token=token,payload={"data":{"marker":"stale"},"options":{"cas":1}},wanted=(400,))
    assert get_marker(token)==updated
    request("POST","/auth/token/revoke",token=token,payload={"token":reader},wanted=(204,))
    request("GET","/hhf-synthetic/data/marker",token=reader,wanted=(403,))
elif phase=="restart":
    state=json.loads(fixture.read_text())
    assert wait_health(503).get("initialized") is True
    request("GET","/hhf-synthetic/data/marker",token=state["root"],wanted=(503,))
    # Wrong synthetic unseal key cannot release the sealed store.
    _, result=request("PUT","/sys/unseal",payload={"key":base64.b64encode(secrets.token_bytes(32)).decode()},wanted=(400,200))
    assert wait_health(503).get("sealed") is True
    unseal(state["key"])
    assert get_marker(state["root"])==state["value"]
    request("GET","/hhf-synthetic/data/marker",token=state["reader"],wanted=(403,))
    request("DELETE","/hhf-synthetic/metadata/marker",token=state["root"],wanted=(204,))
    request("GET","/hhf-synthetic/data/marker",token=state["root"],wanted=(404,))
elif phase=="deleted":
    state=json.loads(fixture.read_text())
    assert wait_health(503).get("sealed") is True
    unseal(state["key"])
    request("GET","/hhf-synthetic/data/marker",token=state["root"],wanted=(404,))
else:
    raise SystemExit("unexpected phase")
print("PASS isolated synthetic OpenBao phase", phase)
