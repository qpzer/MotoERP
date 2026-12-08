#!/bin/bash
set -euo pipefail
umask 077
export PYTHONUNBUFFERED=1

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export P6R_ROOT_DIR="$ROOT_DIR"
export P6R_COMPOSE_FILE="${P6R_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
export P6R_ENV_FILE="${P6R_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
export P6R_PROJECT="${P6R_PROJECT:-moto-erp}"
export P6R_GATEWAY_URL="${P6R_GATEWAY_URL:-http://192.168.1.20:8080}"
export P6R_FRONTEND_URL="${P6R_FRONTEND_URL:-http://192.168.1.20:5173}"
export P6R_HEALTH_TIMEOUT="${P6R_HEALTH_TIMEOUT:-420}"
export P6R_ROUTE_TIMEOUT="${P6R_ROUTE_TIMEOUT:-120}"

python3 - <<'PY_P6R'
import json
import os
import re
import secrets
import subprocess
import sys
import time
import urllib.error
import urllib.request

ENV_FILE = os.environ["P6R_ENV_FILE"]
COMPOSE_FILE = os.environ["P6R_COMPOSE_FILE"]
PROJECT = os.environ["P6R_PROJECT"]
BASE = os.environ["P6R_GATEWAY_URL"].rstrip("/")
FRONT = os.environ["P6R_FRONTEND_URL"].rstrip("/")
HEALTH_TIMEOUT = int(os.environ["P6R_HEALTH_TIMEOUT"])
ROUTE_TIMEOUT = int(os.environ["P6R_ROUTE_TIMEOUT"])
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", PROJECT, "-f", COMPOSE_FILE]

TRACE_RE = re.compile(r"[0-9a-f]{32}")
ASSERTIONS = 0
REQUESTS = 0
LAST = {}
CURRENT_STOPPED = None
ADMIN_TOKEN = None

ROUNDS = [
    {"service": "erp-system", "health": "/api/system/actuator/health",
     "read": "/api/auth/me"},
    {"service": "erp-crm-sales", "health": "/api/sales/actuator/health",
     "read": "/api/crm/customers?page=1&size=1"},
    {"service": "erp-purchase", "health": "/api/purchase/actuator/health",
     "read": "/api/purchase/suppliers?page=1&size=1"},
    {"service": "erp-inventory-mes", "health": "/api/inventory/actuator/health",
     "read": "/api/inventory/stocks?page=1&size=1"},
    {"service": "erp-accounting", "health": "/api/accounting/actuator/health",
     "read": "/api/accounting/receivables?page=1&size=1"},
]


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


def compose(args, timeout=180, check_result=True):
    result = subprocess.run(COMPOSE + args, text=True, capture_output=True, timeout=timeout)
    if check_result and result.returncode != 0:
        raise Failure("docker compose " + " ".join(args) + " failed: "
                      + (result.stderr or result.stdout).strip()[:500])
    return result


def opener():
    return urllib.request.build_opener(urllib.request.ProxyHandler({}))


def traceparent(trace_id):
    return "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"


def raw(method, path, body=None, token=None, base=None, allow_unreachable=False, timeout=60):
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
    url = (base or BASE).rstrip("/") + path
    request = urllib.request.Request(url, data=data, headers=headers, method=method)
    started = time.monotonic()
    try:
        with opener().open(request, timeout=timeout) as response:
            status, body = response.status, response.read()
    except urllib.error.HTTPError as ex:
        status, body = ex.code, ex.read()
    except (urllib.error.URLError, TimeoutError):
        if allow_unreachable:
            LAST.clear()
            LAST.update({"method": method, "path": path, "status": 0, "payload": None})
            return 0, None, trace_id, time.monotonic() - started
        raise Failure(method + " " + url + ": unreachable") from None
    elapsed = time.monotonic() - started
    try:
        payload = json.loads(body.decode("utf-8")) if body else None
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


def login(base, label):
    status, payload, trace_id, _ = raw("POST", "/api/auth/login",
                                       {"username": "admin", "password": demo_password("admin")},
                                       base=base)
    check(status == 200, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("code") == "OK", label + " failed")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    token = (payload.get("data") or {}).get("accessToken")
    check(isinstance(token, str) and token.count(".") == 2, label + " token missing")
    return token


def me(base, token, label):
    status, payload, trace_id, _ = raw("GET", "/api/auth/me", token=token, base=base)
    check(status == 200, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("code") == "OK", label + " failed")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    data = payload.get("data")
    check(isinstance(data, dict) and data.get("username") == "admin", label + " did not return admin")


def health_up(base, path, label):
    status, payload, trace_id, _ = raw("GET", path, base=base)
    check(status == 200, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("status") == "UP",
          label + " is not UP: " + repr(payload))
    return trace_id


def assert_unavailable(status, payload, trace_id, label):
    check(status == 503, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict), label + " did not return an ApiError")
    check(payload.get("code") == "DEPENDENCY_UNAVAILABLE", label + " code="
          + repr(payload.get("code")))
    check(payload.get("data") is None, label + " unexpectedly returned data")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    check(valid_trace(payload.get("traceId")), label + " returned an invalid traceId")


def wait_unavailable(probe, label, timeout=None):
    global ASSERTIONS
    deadline = time.time() + (timeout or ROUTE_TIMEOUT)
    latest = None
    while time.time() < deadline:
        status, payload, trace_id, _ = probe()
        latest = (status, payload, trace_id)
        if status == 503:
            assert_unavailable(status, payload, trace_id, label)
            time.sleep(1.5)
            status, payload, trace_id, _ = probe()
            assert_unavailable(status, payload, trace_id, label + " (second probe)")
            return trace_id
        time.sleep(2)
    raise Failure(label + " did not stay at HTTP 503 within " + str(timeout or ROUTE_TIMEOUT)
                  + "s; latest HTTP " + str(latest[0] if latest else "none") + last_request())


def container_id(service):
    result = compose(["ps", "-q", service], timeout=30, check_result=False)
    value = result.stdout.strip() if result.returncode == 0 else ""
    return value.splitlines()[0] if value else ""


def inspect_state(container):
    result = subprocess.run(
        ["docker", "inspect", "--format",
         "{{.State.Running}}|{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}",
         container],
        text=True, capture_output=True)
    return result.stdout.strip() if result.returncode == 0 else ""


def wait_stopped(service, container, timeout=120):
    deadline = time.time() + timeout
    while time.time() < deadline:
        state = inspect_state(container)
        if state == "" or state.startswith("false|"):
            return
        time.sleep(1)
    raise Failure(service + " did not stop within " + str(timeout) + "s")


def wait_healthy(service, timeout=None):
    deadline = time.time() + (timeout or HEALTH_TIMEOUT)
    while time.time() < deadline:
        container = container_id(service)
        if container:
            state = inspect_state(container)
            status = state.split("|", 1)[1] if "|" in state else ""
            if status == "healthy":
                return
            if status == "unhealthy":
                raise Failure(service + " became unhealthy")
        time.sleep(3)
    raise Failure(service + " did not become healthy within " + str(timeout or HEALTH_TIMEOUT) + "s")


def stop_service(service):
    global CURRENT_STOPPED
    container = container_id(service)
    if not container:
        raise Failure(service + " is not running before the failure drill")
    print("[p6-recovery] stopping " + service)
    CURRENT_STOPPED = service
    compose(["stop", service], timeout=180)
    wait_stopped(service, container)
    print("[p6-recovery] " + service + " container is stopped")


def start_service(service):
    global CURRENT_STOPPED
    print("[p6-recovery] starting " + service)
    compose(["up", "-d", "--no-deps", service], timeout=240)
    wait_healthy(service)
    CURRENT_STOPPED = None
    print("[p6-recovery] " + service + " is healthy again")


def wait_route_health(path, label, timeout=90):
    deadline = time.time() + timeout
    while time.time() < deadline:
        status, payload, trace_id, _ = raw("GET", path)
        if status == 200 and isinstance(payload, dict) and payload.get("status") == "UP":
            return
        time.sleep(2)
    raise Failure(label + " did not become UP within " + str(timeout) + "s" + last_request())


def ensure_nginx_gateway_up(label, timeout=45):
    deadline = time.time() + timeout
    latest = None
    while time.time() < deadline:
        status, payload, trace_id, _ = raw("GET", "/api/health", base=FRONT,
                                          allow_unreachable=True)
        latest = status
        if status == 200 and isinstance(payload, dict) and payload.get("status") == "UP":
            return
        time.sleep(1)
    raise Failure(label + " did not become UP through Docker DNS within " + str(timeout)
                  + "s; last HTTP " + str(latest))


def read_only(service, path, token, label):
    status, payload, trace_id, _ = raw("GET", path, token=token)
    check(status == 200, label + " HTTP " + str(status) + last_request())
    check(isinstance(payload, dict) and payload.get("code") == "OK", label + " did not return OK")
    check(payload.get("traceId") == trace_id, label + " trace propagation")
    data = payload.get("data")
    if path == "/api/auth/me":
        check(isinstance(data, dict) and data.get("username") == "admin", label + " did not return admin")
    else:
        check(isinstance(data, dict) and isinstance(data.get("content"), list),
              label + " did not return a page of rows")


def wait_gateway_trace(trace_id, label, timeout=30):
    deadline = time.time() + timeout
    while time.time() < deadline:
        result = compose(["logs", "--no-color", "--since", "10m", "erp-gateway"],
                         timeout=30, check_result=False)
        if trace_id in result.stdout:
            return
        time.sleep(2)
    raise Failure(label + ": traceId was not found in the gateway log")


def frontend_up():
    status, payload, trace_id, _ = raw("GET", "/", base=FRONT)
    check(status == 200, "frontend page HTTP " + str(status))
    return status


def wait_gateway_down_via_nginx(label):
    deadline = time.time() + ROUTE_TIMEOUT
    latest = None
    while time.time() < deadline:
        status, payload, trace_id, _ = raw("GET", "/api/health", base=FRONT, allow_unreachable=True)
        latest = status
        if status in (502, 503, 504):
            time.sleep(1.5)
            status, payload, trace_id, _ = raw("GET", "/api/health", base=FRONT, allow_unreachable=True)
            check(status in (502, 503, 504), label + " second probe HTTP " + str(status))
            return
        if status == 0:
            check(False, label + ": Nginx itself is unreachable")
        time.sleep(2)
    raise Failure(label + " did not return an upstream error within " + str(ROUTE_TIMEOUT)
                  + "s; latest HTTP " + str(latest))


def drill(round_config):
    service = round_config["service"]
    health_path = round_config["health"]
    wait_healthy(service)
    health_up(BASE, health_path, service + " baseline health")
    frontend_up()

    if service == "erp-system":
        token = login(BASE, "system baseline login")
        me(BASE, token, "system baseline /auth/me")
    else:
        token = ADMIN_TOKEN
        me(BASE, token, service + " round baseline /auth/me")

    control_path = "/api/sales/actuator/health" if service == "erp-system" \
        else "/api/system/actuator/health"
    failure_trace = None
    stop_service(service)
    try:
        failure_trace = wait_unavailable(
            lambda: raw("GET", health_path), service + " route while stopped")
        if service == "erp-system":
            login_trace = wait_unavailable(
                lambda: raw("POST", "/api/auth/login",
                            {"username": "admin", "password": demo_password("admin")}),
                "login while erp-system is stopped")
            me_trace = wait_unavailable(
                lambda: raw("GET", "/api/auth/me", token=token),
                "/auth/me while erp-system is stopped")
            check(failure_trace != login_trace and login_trace != me_trace,
                  "each failed request must carry its own traceId")
        health_up(BASE, control_path, "unrelated route while " + service + " is stopped")
        wait_gateway_trace(failure_trace, service + " stopped trace")
    finally:
        if CURRENT_STOPPED:
            start_service(service)

    wait_route_health(health_path, service + " route after recovery")
    if service == "erp-system":
        recovered = login(BASE, "login after erp-system recovery")
        me(BASE, recovered, "/auth/me after erp-system recovery")
    else:
        read_only(service, round_config["read"], token, service + " read-only call after recovery")
        me(BASE, token, service + " round /auth/me after recovery")
    print("[p6-recovery] round PASS: " + service + " stopped -> HTTP 503 -> healthy -> real read/login")


def drill_gateway():
    service = "erp-gateway"
    wait_healthy(service)
    health_up(BASE, "/actuator/health/readiness", "gateway baseline readiness")
    login(BASE, "gateway baseline login")
    ensure_nginx_gateway_up("Nginx /api/health baseline")
    frontend_up()
    stop_service(service)
    try:
        wait_gateway_down_via_nginx("Nginx /api/health while erp-gateway is stopped")
        status, payload, trace_id, _ = raw("GET", "/api/auth/me", token=ADMIN_TOKEN,
                                           base=FRONT, allow_unreachable=True)
        check(status in (502, 503, 504),
              "Nginx /api/auth/me while gateway is stopped HTTP " + str(status))
        status, payload, trace_id, _ = raw("GET", "/actuator/health/readiness",
                                           base=BASE, allow_unreachable=True)
        check(status == 0, "gateway must be unreachable while stopped; HTTP " + str(status))
        frontend_up()
        print("[p6-recovery] erp-gateway is the stopped component, so no Gateway ApiError 503 "
              "can exist; Nginx returned an upstream error and the frontend stayed up")
    finally:
        if CURRENT_STOPPED:
            start_service(service)

    ensure_nginx_gateway_up("Nginx /api/health after gateway recovery")
    recovered = login(FRONT, "login through Nginx after gateway recovery")
    me(FRONT, recovered, "/api/auth/me through Nginx after gateway recovery")
    health_up(BASE, "/actuator/health/readiness", "gateway readiness after recovery")
    print("[p6-recovery] round PASS: erp-gateway stopped -> Nginx upstream error -> healthy -> "
          "real login/current-user call")


def final_state():
    for service in ["erp-gateway", "erp-system", "erp-crm-sales", "erp-purchase",
                    "erp-inventory-mes", "erp-accounting"]:
        wait_healthy(service)
    for path, label in (("/api/system/actuator/health", "system health"),
                        ("/api/sales/actuator/health", "sales health"),
                        ("/api/purchase/actuator/health", "purchase health"),
                        ("/api/inventory/actuator/health", "inventory health"),
                        ("/api/accounting/actuator/health", "accounting health")):
        health_up(BASE, path, label)
    health_up(BASE, "/actuator/health/readiness", "gateway readiness")
    health_up(FRONT, "/api/health", "Nginx /api/health")
    direct = login(BASE, "final gateway login")
    me(BASE, direct, "final gateway /auth/me")
    through_nginx = login(FRONT, "final Nginx login")
    me(FRONT, through_nginx, "final Nginx /auth/me")
    frontend_up()


def main():
    global ADMIN_TOKEN
    print("[p6-recovery] gateway " + BASE + " frontend " + FRONT)
    if not os.path.isfile(ENV_FILE):
        raise Failure("missing " + ENV_FILE)
    for service in ["erp-gateway", "erp-system", "erp-crm-sales", "erp-purchase",
                    "erp-inventory-mes", "erp-accounting"]:
        wait_healthy(service)
    ADMIN_TOKEN = login(BASE, "initial admin login")
    me(BASE, ADMIN_TOKEN, "initial /auth/me")
    for round_config in ROUNDS:
        drill(round_config)
    drill_gateway()
    final_state()
    print("[p6-recovery] PASS assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " services=6")


try:
    main()
except Failure as ex:
    print("[p6-recovery] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " " + str(ex) + last_request(), file=sys.stderr)
    raise SystemExit(1)
except Exception as ex:
    print("[p6-recovery] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " unexpected " + type(ex).__name__ + ": " + str(ex)[:300] + last_request(),
          file=sys.stderr)
    raise SystemExit(1)
finally:
    if CURRENT_STOPPED:
        print("[p6-recovery] restoring " + CURRENT_STOPPED + " after an interrupted drill",
              file=sys.stderr)
        try:
            compose(["up", "-d", "--no-deps", CURRENT_STOPPED], timeout=240)
            wait_healthy(CURRENT_STOPPED)
            print("[p6-recovery] " + CURRENT_STOPPED + " restored", file=sys.stderr)
        except Exception as ex:
            print("[p6-recovery] WARN: could not restore " + CURRENT_STOPPED + ": "
                  + type(ex).__name__, file=sys.stderr)
PY_P6R
