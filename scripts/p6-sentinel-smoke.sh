#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export P6_ROOT_DIR="$ROOT_DIR"
export P6_COMPOSE_FILE="${P6_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
export P6_ENV_FILE="${P6_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
export P6_PROJECT="${P6_PROJECT:-moto-erp}"
export P6_GATEWAY_URL="${P6_GATEWAY_URL:-http://192.168.1.20:8080}"
export P6_RESTART_SERVICES="${P6_RESTART_SERVICES:-1}"
export P6_BUILD_IMAGES="${P6_BUILD_IMAGES:-0}"

python3 - <<'PY_P6'
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
import uuid
from collections import Counter
from concurrent.futures import ThreadPoolExecutor

ROOT = os.environ["P6_ROOT_DIR"]
COMPOSE_FILE = os.environ["P6_COMPOSE_FILE"]
ENV_FILE = os.environ["P6_ENV_FILE"]
PROJECT = os.environ["P6_PROJECT"]
BASE = os.environ["P6_GATEWAY_URL"].rstrip("/")
RESTART_SERVICES = os.environ["P6_RESTART_SERVICES"] == "1"
BUILD_IMAGES = os.environ["P6_BUILD_IMAGES"] == "1"
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", PROJECT, "-f", COMPOSE_FILE]

GROUP = "MOTO_ERP"
NAMESPACE = "erp-local"
GATEWAY_RULE_DATA_ID = "erp-gateway-sentinel-flow.json"
SALES_RULE_DATA_ID = "erp-crm-sales-sentinel-degrade.json"
SALES_CONFIG_DATA_ID = "erp-crm-sales.yaml"
QUERY_PATH = "/api/crm/customers?page=1&size=1"
TRACE_RE = re.compile(r"[0-9a-f]{32}")

ASSERTIONS = 0
REQUESTS = 0
LAST = {}


class Failure(RuntimeError):
    pass


def check(condition, label):
    global ASSERTIONS
    ASSERTIONS += 1
    if not condition:
        raise Failure(label)


def load_env():
    values = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\r\n")
            if line and not line.lstrip().startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value
    return values


ENV = load_env()


def demo_password(name):
    key = "ERP_DEMO_" + name.upper() + "_PASSWORD"
    value = os.environ.get(key) or ENV.get(key)
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise Failure("missing local demo password for " + name)
    return value


def compose(args, check_result=True):
    result = subprocess.run(COMPOSE + args, text=True, capture_output=True)
    if check_result and result.returncode != 0:
        raise Failure("docker compose " + " ".join(args) + " failed: "
                      + (result.stderr or result.stdout).strip()[:500])
    return result


def traceparent(trace_id):
    return "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"


def opener():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def request(method, path, body=None, token=None, idem=None, timeout=60):
    global REQUESTS
    REQUESTS += 1
    trace_id = secrets.token_hex(16)
    headers = {"Accept": "application/json", "traceparent": traceparent(trace_id)}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    if idem is not None:
        headers["Idempotency-Key"] = idem
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    started = time.monotonic()
    try:
        with opener().open(req, timeout=timeout) as response:
            status, raw = response.status, response.read()
    except urllib.error.HTTPError as ex:
        status, raw = ex.code, ex.read()
    except (urllib.error.URLError, TimeoutError):
        raise Failure(method + " " + path + ": gateway unreachable") from None
    elapsed = time.monotonic() - started
    try:
        payload = json.loads(raw.decode("utf-8")) if raw else None
    except (UnicodeDecodeError, json.JSONDecodeError):
        payload = None
    LAST.clear()
    LAST.update({"method": method, "path": path, "status": status, "payload": payload})
    return status, payload, trace_id, elapsed


def last_request():
    if not LAST:
        return ""
    payload = LAST["payload"]
    details = ""
    if isinstance(payload, dict):
        details = " code=" + repr(payload.get("code")) + " traceId=" + repr(payload.get("traceId"))
    return " last=" + LAST["method"] + " " + LAST["path"] + " HTTP " + str(LAST["status"]) + details


def valid_trace(trace_id):
    return isinstance(trace_id, str) and TRACE_RE.fullmatch(trace_id) and trace_id != "0" * 32


def login(name):
    status, payload, trace_id, _ = request("POST", "/api/auth/login",
                                           {"username": name, "password": demo_password(name)})
    check(status == 200, "login " + name + " HTTP " + str(status))
    check(isinstance(payload, dict) and payload.get("code") == "OK", "login " + name + " failed")
    check(payload.get("traceId") == trace_id, "login " + name + " trace propagation")
    token = (payload.get("data") or {}).get("accessToken")
    check(isinstance(token, str) and token.count(".") == 2, "login " + name + " token missing")
    return token


def nacos_read(data_id):
    script = '''
base="http://127.0.0.1:8848/nacos"
curl -sS -H "$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE" --get "$base/v3/admin/cs/config" \
  --data-urlencode "dataId=$1" --data-urlencode "groupName=$2" --data-urlencode "namespaceId=$3"
'''
    result = compose(["exec", "-T", "nacos", "sh", "-c", script, "sh", data_id, GROUP, NAMESPACE])
    try:
        body = json.loads(result.stdout)
    except json.JSONDecodeError:
        raise Failure("Nacos config read for " + data_id + " did not return JSON") from None
    check(body.get("code") == 0, "Nacos config read for " + data_id + " failed")
    return body["data"]["content"]


def nacos_publish(data_id, content, config_type):
    descriptor, path = tempfile.mkstemp(prefix="p6-nacos-", suffix=".yaml")
    os.close(descriptor)
    destination = "/tmp/p6-nacos-" + uuid.uuid4().hex + ".yaml"
    try:
        with open(path, "w", encoding="utf-8") as handle:
            handle.write(content)
        compose(["cp", path, "nacos:" + destination])
        script = '''
base="http://127.0.0.1:8848/nacos"
curl -sS -X POST -H "$NACOS_AUTH_IDENTITY_KEY: $NACOS_AUTH_IDENTITY_VALUE" \
  "$base/v3/admin/cs/config" \
  --data-urlencode "dataId=$1" --data-urlencode "groupName=$2" \
  --data-urlencode "namespaceId=$3" --data-urlencode "type=$4" \
  --data-urlencode "content@$5"
'''
        result = compose(["exec", "-T", "nacos", "sh", "-c", script, "sh",
                          data_id, GROUP, NAMESPACE, config_type, destination])
        try:
            body = json.loads(result.stdout)
        except json.JSONDecodeError:
            raise Failure("Nacos config publish for " + data_id + " did not return JSON") from None
        check(body.get("code") == 0, "Nacos config publish for " + data_id + " failed")
    finally:
        compose(["exec", "-T", "nacos", "rm", "-f", destination], check_result=False)
        os.unlink(path)


def service_id(service):
    result = compose(["ps", "-q", service])
    value = result.stdout.strip()
    if not value:
        raise Failure("service " + service + " is not running")
    return value.splitlines()[0]


def health_status(service):
    result = subprocess.run(["docker", "inspect", "-f", "{{.State.Health.Status}}", service_id(service)],
                            text=True, capture_output=True)
    return result.stdout.strip() if result.returncode == 0 else "missing"


def wait_healthy(service, timeout=420):
    deadline = time.time() + timeout
    while time.time() < deadline:
        status = health_status(service)
        if status == "healthy":
            return
        if status == "unhealthy":
            raise Failure(service + " became unhealthy")
        time.sleep(5)
    raise Failure(service + " did not become healthy within " + str(timeout) + "s")


def customer_page(token):
    return request("GET", QUERY_PATH, token=token)


def expect_query_ok(token, label, maximum=None):
    status, payload, trace_id, elapsed = customer_page(token)
    check(status == 200, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("code") == "OK", label + " did not return OK")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    if maximum is not None:
        check(elapsed <= maximum, label + " took " + str(round(elapsed, 3)) + "s, expected <= "
              + str(maximum) + "s")
    return elapsed


def assert_unavailable(status, payload, trace_id, expected_status, expected_code, label):
    check(status == expected_status, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict), label + " did not return an ApiError")
    check(payload.get("code") == expected_code, label + " code=" + repr(payload.get("code")))
    check(payload.get("data") is None, label + " unexpectedly returned data")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    check(valid_trace(payload.get("traceId")), label + " returned an invalid traceId")


def set_delay(content, delay_ms):
    modified, count = re.subn(r"(?m)^(\s*slow-query-delay-ms:\s*)\d+\s*$",
                              lambda match: match.group(1) + str(delay_ms), content, count=1)
    if count != 1:
        raise Failure("could not update slow-query-delay-ms in " + SALES_CONFIG_DATA_ID)
    return modified


def main():
    print("[p6-sentinel] gateway " + BASE)
    if BUILD_IMAGES:
        print("[p6-sentinel] building gateway and sales images")
        compose(["build", "erp-gateway", "erp-crm-sales"])
    wait_healthy("erp-gateway")
    wait_healthy("erp-crm-sales")

    gateway_rule_body = nacos_read(GATEWAY_RULE_DATA_ID)
    sales_rule_body = nacos_read(SALES_RULE_DATA_ID)
    gateway_rules = json.loads(gateway_rule_body)
    sales_rules = json.loads(sales_rule_body)
    check(isinstance(gateway_rules, list) and gateway_rules, "gateway rule list is empty")
    check(isinstance(sales_rules, list) and sales_rules, "degrade rule list is empty")
    check(gateway_rules[0].get("resource") == "erp-crm-customer-detail",
          "unexpected gateway rule resource")
    check(gateway_rules[0].get("count") == 5 and gateway_rules[0].get("intervalSec") == 10,
          "unexpected gateway flow rule threshold")
    check(sales_rules[0].get("resource") == "erp-sales:customer:query",
          "unexpected degrade rule resource")
    check(sales_rules[0].get("grade") == 0 and sales_rules[0].get("count") == 3000,
          "unexpected slow-call threshold")

    if RESTART_SERVICES:
        print("[p6-sentinel] restarting gateway and sales to verify versioned Nacos rules reload")
        compose(["up", "-d", "--no-deps", "--force-recreate", "erp-gateway", "erp-crm-sales"])
        wait_healthy("erp-gateway")
        wait_healthy("erp-crm-sales")

    admin = login("admin")
    expect_query_ok(admin, "first customer query after restart", maximum=10.0)
    expect_query_ok(admin, "warm customer query", maximum=2.0)

    original_config = nacos_read(SALES_CONFIG_DATA_ID)
    try:
        nacos_publish(SALES_CONFIG_DATA_ID, set_delay(original_config, 4000), "yaml")
        check(nacos_read(SALES_CONFIG_DATA_ID) == set_delay(original_config, 4000),
              "dynamic delay config was not published")

        slow_elapsed = None
        deadline = time.time() + 45
        while time.time() < deadline:
            status, payload, trace_id, elapsed = customer_page(admin)
            if status == 200 and isinstance(payload, dict) and payload.get("code") == "OK" and elapsed >= 3.0:
                slow_elapsed = elapsed
                break
            if status not in (429, 503):
                check(status == 200, "waiting for dynamic refresh HTTP " + str(status) + last_request())
                check(isinstance(payload, dict) and payload.get("traceId") == trace_id,
                      "dynamic refresh response trace propagation")
            time.sleep(1.5)
        check(slow_elapsed is not None, "dynamic Nacos delay was not applied to the query without restart")
        print("[p6-sentinel] dynamic Nacos delay observed without restart: " + str(round(slow_elapsed, 3)) + "s")

        slow_calls = 1
        blocked = None
        for _ in range(6):
            status, payload, trace_id, elapsed = customer_page(admin)
            if status == 503:
                blocked = (status, payload, trace_id)
                break
            check(status == 200, "slow-call warmup HTTP " + str(status) + last_request())
            check(isinstance(payload, dict) and payload.get("code") == "OK", "slow-call warmup failed")
            if elapsed >= 3.0:
                slow_calls += 1
            time.sleep(0.2)
        if blocked is None:
            status, payload, trace_id, elapsed = customer_page(admin)
            if status == 503:
                blocked = (status, payload, trace_id)
        check(slow_calls >= 1, "slow calls observed before circuit opened: " + str(slow_calls))
        check(blocked is not None, "slow-call circuit did not open after " + str(slow_calls) + " slow calls")
        assert_unavailable(blocked[0], blocked[1], blocked[2], 503,
                          "DEPENDENCY_UNAVAILABLE", "slow-call circuit breaker")

        status, payload, trace_id, _ = request("POST", "/api/sales/orders/999999999/confirm",
                                               {}, token=admin,
                                               idem="p6-confirm-" + uuid.uuid4().hex)
        check(status != 200, "missing sales order confirm returned HTTP 200")
        assert_unavailable(status, payload, trace_id, 404,
                           "COMMON_RESOURCE_NOT_FOUND", "write command without fake success")

        status, payload, trace_id, _ = request("POST", "/api/crm/customers", {},
                                               token=admin, idem="p6-customer-" + uuid.uuid4().hex)
        check(status != 200, "invalid customer create returned HTTP 200")
        assert_unavailable(status, payload, trace_id, 400,
                           "COMMON_VALIDATION_FAILED", "write validation without fake success")
        print("[p6-sentinel] write commands still return real failures while the query circuit is open")
    finally:
        nacos_publish(SALES_CONFIG_DATA_ID, original_config, "yaml")
        if nacos_read(SALES_CONFIG_DATA_ID) != original_config:
            print("[p6-sentinel] WARN: live erp-crm-sales.yaml was not restored byte-for-byte",
                  file=sys.stderr)

    recovered = False
    deadline = time.time() + 45
    while time.time() < deadline:
        status, payload, trace_id, elapsed = customer_page(admin)
        if status == 200 and isinstance(payload, dict) and payload.get("code") == "OK" and elapsed < 1.0:
            recovered = True
            break
        time.sleep(2)
    check(recovered, "slow-call circuit did not recover after the configured time window")
    print("[p6-sentinel] slow-call circuit recovered after the time window")

    status, payload, trace_id, _ = customer_page(admin)
    check(status == 200, "customer lookup for detail rate limit HTTP " + str(status))
    content = (payload.get("data") or {}).get("content") if isinstance(payload, dict) else None
    check(isinstance(content, list) and content and isinstance(content[0].get("id"), int),
          "customer lookup for detail rate limit returned no id")
    detail_path = "/api/crm/customers/" + str(content[0]["id"])

    time.sleep(11)
    payloads = []
    with ThreadPoolExecutor(max_workers=8) as pool:
        futures = [pool.submit(request, "GET", detail_path, None, admin)
                   for _ in range(20)]
        for future in futures:
            payloads.append(future.result())
    statuses = Counter(item[0] for item in payloads)
    check(statuses[429] > 0, "gateway did not rate limit any request: " + repr(dict(statuses)))
    check(statuses[200] > 0, "gateway blocked every request: " + repr(dict(statuses)))
    for status, payload, trace_id, _ in payloads:
        if status == 429:
            assert_unavailable(status, payload, trace_id, 429, "COMMON_RATE_LIMITED",
                               "gateway rate limit")
        else:
            check(status == 200, "rate-limit probe HTTP " + str(status) + last_request())
            check(isinstance(payload, dict) and payload.get("code") == "OK",
                  "rate-limit allowed request did not return OK")
            check(payload.get("traceId") == trace_id, "rate-limit allowed request trace propagation")
    print("[p6-sentinel] gateway rate limit statuses: " + repr(dict(statuses)))

    time.sleep(11)
    status, payload, trace_id, elapsed = request("GET", detail_path, token=admin)
    check(status == 200, "gateway rate-limit recovery HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("code") == "OK",
          "gateway rate-limit recovery did not return OK")
    check(payload.get("traceId") == trace_id, "gateway rate-limit recovery trace propagation")
    print("[p6-sentinel] gateway rate limit recovered after the interval")
    print("[p6-sentinel] rules gateway=" + json.dumps(gateway_rules, separators=(",", ":"))
          + " degrade=" + json.dumps(sales_rules, separators=(",", ":")))
    print("[p6-sentinel] PASS assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " slowCalls=" + str(slow_calls) + " rateLimited=" + str(statuses[429]))


try:
    main()
except Failure as ex:
    print("[p6-sentinel] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " " + str(ex) + last_request(), file=sys.stderr)
    raise SystemExit(1)
except Exception as ex:
    print("[p6-sentinel] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " unexpected " + type(ex).__name__ + ": " + str(ex)[:300] + last_request(),
          file=sys.stderr)
    raise SystemExit(1)
PY_P6
