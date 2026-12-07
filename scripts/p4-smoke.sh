#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SMOKE_GATEWAY_URL="${SMOKE_GATEWAY_URL:-http://192.168.1.20:8080}"
export SMOKE_ENV_FILE="${SMOKE_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
export SMOKE_COMPOSE_FILE="${SMOKE_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
export SMOKE_PROJECT="${SMOKE_PROJECT:-moto-erp}"
export SMOKE_P4_SUMMARY="${SMOKE_P4_SUMMARY:-}"

python3 - <<'PY_P4'
import json
import os
import secrets
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal

BASE = os.environ["SMOKE_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["SMOKE_ENV_FILE"]
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", os.environ["SMOKE_PROJECT"],
           "-f", os.environ["SMOKE_COMPOSE_FILE"]]
SUFFIX = uuid.uuid4().hex[:10].upper()
ASSERTIONS = 0
REQUESTS = 0
LOCK = threading.Lock()
LOCAL = threading.local()
ACCOUNTING_STOPPED = False


class Failure(RuntimeError):
    pass


def check(condition, label):
    global ASSERTIONS
    ASSERTIONS += 1
    if not condition:
        raise Failure(label)


def equal(actual, expected, label):
    check(actual == expected, label + ": actual=" + repr(actual) + " expected=" + repr(expected))


def load_env():
    result = {}
    with open(ENV_FILE, encoding="utf-8") as handle:
        for raw in handle:
            line = raw.rstrip("\r\n")
            if line and not line.lstrip().startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                result[key.strip()] = value
    return result


ENV = load_env()


def password(name):
    value = os.environ.get("ERP_DEMO_" + name.upper() + "_PASSWORD") or ENV.get(
        "ERP_DEMO_" + name.upper() + "_PASSWORD")
    if not value or len(value) < 8 or value.startswith("replace-with"):
        raise Failure("missing local demo password for " + name)
    return value


def opener():
    if not hasattr(LOCAL, "opener"):
        LOCAL.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    return LOCAL.opener


def raw_request(method, path, body=None, token=None, idem=None):
    global REQUESTS
    with LOCK:
        REQUESTS += 1
    trace_id = secrets.token_hex(16)
    parent = "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"
    headers = {"Accept": "application/json", "traceparent": parent}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    if idem:
        headers["Idempotency-Key"] = idem
    request = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with opener().open(request, timeout=30) as response:
            status, raw = response.status, response.read()
    except urllib.error.HTTPError as ex:
        status, raw = ex.code, ex.read()
    except (urllib.error.URLError, TimeoutError):
        raise Failure(method + " " + path + ": gateway unreachable") from None
    try:
        payload = json.loads(raw.decode("utf-8")) if raw else None
    except (UnicodeDecodeError, json.JSONDecodeError):
        payload = None
    return status, payload, trace_id


def call(method, path, body=None, token=None, idem=None, expected=(200,), label=None):
    label = label or method + " " + path
    status, payload, trace_id = raw_request(method, path, body, token, idem)
    summary = "" if not isinstance(payload, dict) else " code=" + repr(payload.get("code")) + " message=" + repr(payload.get("message"))
    check(status in expected, label + ": HTTP " + str(status) + summary)
    check(isinstance(payload, dict), label + ": response is not an object")
    equal(payload.get("traceId"), trace_id, label + " trace propagation")
    if status not in expected:
        raise Failure(label)
    if payload.get("code") != "OK":
        raise Failure(label + summary)
    return payload.get("data")


def error(method, path, status, code, body=None, token=None, idem=None):
    actual_status, payload, trace_id = raw_request(method, path, body, token, idem)
    equal(actual_status, status, method + " " + path + " expected error HTTP")
    check(isinstance(payload, dict), method + " " + path + " error is not JSON")
    equal(payload.get("traceId"), trace_id, method + " " + path + " error trace")
    equal(payload.get("code"), code, method + " " + path + " error code")
    return payload


def login(name):
    data = call("POST", "/api/auth/login", {"username": name, "password": password(name)})
    check(isinstance(data.get("accessToken"), str) and data["accessToken"], name + " token")
    return data["accessToken"], data["user"]


def key(action):
    return "P4-" + action + "-" + SUFFIX + "-" + uuid.uuid4().hex[:12]


def find(path, field, value, token):
    data = call("GET", path, token=token)
    rows = data.get("content") if isinstance(data, dict) else data
    matches = [row for row in rows if row.get(field) == value]
    equal(len(matches), 1, path + " find " + field + "=" + str(value))
    return matches[0]


def wait_for(label, action, timeout=90):
    deadline = time.monotonic() + timeout
    latest = None
    while time.monotonic() < deadline:
        try:
            latest = action()
            if latest is not None:
                return latest
        except Failure:
            raise
        except Exception:
            pass
        time.sleep(1)
    raise Failure(label + ": timed out; latest=" + repr(latest))


def compose(*args, timeout=90):
    result = subprocess.run(COMPOSE + list(args), text=True, capture_output=True, timeout=timeout)
    if result.returncode != 0:
        raise Failure("compose " + " ".join(args) + " failed; inspect service logs")
    return result.stdout.strip()


def db_rows(sql):
    output = compose("exec", "-T", "mysql", "sh", "-c",
                     'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B --raw -e "$1"',
                     "sh", sql)
    if not output:
        return []
    return [line.split("\t") for line in output.splitlines()]


def outbox(schema, aggregate_type, aggregate_id, event_type):
    rows = db_rows("SELECT event_id, trace_id, traceparent, status, retry_count, message_key, CAST(payload AS CHAR), topic "
                   + "FROM " + schema + ".outbox_event WHERE aggregate_type='" + aggregate_type
                   + "' AND aggregate_id='" + str(aggregate_id) + "' AND event_type='" + event_type + "'")
    equal(len(rows), 1, schema + " outbox " + event_type)
    row = rows[0]
    return {"eventId": row[0], "traceId": row[1], "traceparent": row[2], "status": row[3],
            "retryCount": int(row[4]), "messageKey": row[5], "payload": row[6], "topic": row[7]}


def inventory_outbox(kind, instruction_id, event_type):
    return outbox("erp_inventory", kind, instruction_id, event_type)


def stock(item_id, warehouse_id, token):
    rows = call("GET", "/api/inventory/stocks?itemId=" + str(item_id) + "&warehouseId=" + str(warehouse_id)
                + "&page=1&size=100", token=token)["content"]
    equal(len(rows), 1, "stock row")
    return Decimal(str(rows[0]["onHandQty"])), Decimal(str(rows[0]["reservedQty"]))


def wait_order(path, order_id, status, token):
    return wait_for(path + " status " + status,
                    lambda: (lambda value: value if value.get("status") == status else None)(
                        call("GET", path + "/" + str(order_id), token=token)))


def wait_instruction(path, instruction_id, status, token):
    return wait_for(path + " status " + status,
                    lambda: (lambda value: value if value.get("status") == status else None)(
                        call("GET", path + "/" + str(instruction_id), token=token)))


def settle(path, target_id, amount, token, action, expected=(201,)):
    idem = key(action)
    data = call("POST", path + "/" + str(target_id) + "/settlements",
                {"amount": str(amount), "method": "BANK", "paidAt": None, "remark": "P4 " + action},
                token=token, idem=idem, expected=expected)
    return data, idem


def stop_accounting():
    global ACCOUNTING_STOPPED
    compose("stop", "erp-accounting")
    ACCOUNTING_STOPPED = True


def restore_accounting():
    global ACCOUNTING_STOPPED
    compose("up", "-d", "--no-deps", "erp-accounting", timeout=120)
    ACCOUNTING_STOPPED = False
    def ready():
        status = subprocess.run(["docker", "inspect", "--format", "{{if .State.Health}}{{.State.Health.Status}}{{end}}",
                                 "moto-erp-erp-accounting-1"], text=True, capture_output=True).stdout.strip()
        return status == "healthy" or None
    wait_for("accounting healthy after recovery", ready, timeout=240)


def replay_event(schema, event_id, body=None, cached=None, wire_event_id=None, offline=False):
    with tempfile.TemporaryDirectory(prefix="moto-erp-p4-replay-") as directory:
        environment = os.environ.copy()
        if body is not None:
            body_file = os.path.join(directory, "event.json")
            with open(body_file, "w", encoding="utf-8") as handle:
                handle.write(body)
            environment["ERP_REPLAY_BODY_FILE"] = body_file
        if wire_event_id:
            environment["ERP_REPLAY_EVENT_ID"] = wire_event_id
        if offline:
            check(cached is not None, "offline replay requires cached event")
            environment["ERP_REPLAY_OFFLINE"] = "true"
            environment["ERP_REPLAY_TOPIC"] = cached["topic"]
            environment["ERP_REPLAY_KEY"] = cached["messageKey"]
            environment["ERP_REPLAY_TRACEPARENT"] = cached["traceparent"]
        tool = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(
            os.path.abspath(os.environ["SMOKE_COMPOSE_FILE"])))), "scripts", "rocketmq-event-tool.sh")
        result = subprocess.run([tool, "replay", schema, event_id], env=environment,
                                text=True, capture_output=True, timeout=120)
        check(result.returncode == 0 and "REPLAY_SEND_OK" in result.stdout,
              "replay failed: " + result.stderr[-300:])


def redrive_dlq(group, event_id):
    tool = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(
        os.path.abspath(os.environ["SMOKE_COMPOSE_FILE"])))), "scripts", "rocketmq-event-tool.sh")
    result = subprocess.run([tool, "redrive", group, event_id], text=True, capture_output=True, timeout=120)
    check(result.returncode == 0 and "DLQ_REDRIVE_OK" in result.stdout,
          "DLQ redrive failed: " + result.stderr[-300:])


def logs_since(service, since):
    return compose("logs", "--no-color", "--since", since, service)


def wait_log(service, phrase, event_id, since):
    return wait_for(service + " log " + phrase,
                    lambda: True if phrase in logs_since(service, since) and event_id in logs_since(service, since)
                    else None, timeout=60)


def mqadmin(*args):
    return compose("exec", "-T", "rocketmq-broker", "sh", "-c",
                   'exec java -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -Xshare:auto '
                   + '-Drmq.logback.configurationFile=${ROCKETMQ_HOME}/conf/rmq.logback.xml '
                   + '-Xms32m -Xmx96m -XX:MaxMetaspaceSize=64m '
                   + '-cp ".:${ROCKETMQ_HOME}/conf:${ROCKETMQ_HOME}/lib/*" '
                   + 'org.apache.rocketmq.tools.command.MQAdminStartup "$@"' , "sh", *args, timeout=120)


def dlq_contains(group, event_id):
    try:
        output = mqadmin("consumeMessage", "-n", "rocketmq-nameserver:9876", "-t", "%DLQ%" + group,
                         "-g", "MOTO_ERP_P4_DLQ_INSPECT_" + SUFFIX, "-c", "256")
        return event_id in output or None
    except Failure:
        return None


def ensure_item_active(item_id, token):
    item = call("GET", "/api/inventory/items/" + str(item_id), token=token)
    if item.get("status") != "ACTIVE":
        call("PUT", "/api/inventory/items/" + str(item_id), {
            "code": item["code"], "name": item["name"], "itemType": item["itemType"], "unit": item["unit"],
            "status": "ACTIVE", "version": item["version"],
        }, token, key("restore-item"))


def verify_failure_recovery(kind, ids, tokens):
    item_id = ids["itemId"]
    order_path = "/api/sales/orders" if kind == "sales" else "/api/purchase/orders"
    instruction_path = "/api/sales/shipments" if kind == "sales" else "/api/purchase/receipts"
    action = "shipments" if kind == "sales" else "receipts"
    try:
        if kind == "sales":
            order = call("POST", order_path, {"customerId": ids["customerId"], "warehouseId": ids["warehouseId"],
                "lines": [{"itemId": item_id, "quantity": 1, "unitPrice": 3.00}]},
                tokens["sales"], key("failure-sales-create"), expected=(201,))
            order = call("POST", order_path + "/" + str(order["id"]) + "/confirm", {},
                         tokens["sales"], key("failure-sales-confirm"))
        else:
            order = call("POST", order_path, {"supplierId": ids["supplierId"], "warehouseId": ids["warehouseId"],
                "lines": [{"itemId": item_id, "quantity": 1, "unitPrice": 3.00}]},
                tokens["purchase"], key("failure-purchase-create"), expected=(201,))
            order = call("POST", order_path + "/" + str(order["id"]) + "/approve", {"version": order["version"]},
                         tokens["purchase"], key("failure-purchase-approve"))
        before = stock(item_id, ids["warehouseId"], tokens["warehouse"])
        item = call("GET", "/api/inventory/items/" + str(item_id), token=tokens["admin"])
        call("PUT", "/api/inventory/items/" + str(item_id), {"code": item["code"], "name": item["name"],
            "itemType": item["itemType"], "unit": item["unit"], "status": "DISABLED", "version": item["version"]},
            tokens["admin"], key("disable-" + kind))
        first = call("POST", order_path + "/" + str(order["id"]) + "/" + action, {},
                     tokens["warehouse"], key("failure-" + kind), expected=(202,))
        wait_instruction(instruction_path, first["id"], "FAILED", tokens["warehouse"])
        order = call("GET", order_path + "/" + str(order["id"]), token=tokens["warehouse"])
        equal(order["status"], "CONFIRMED" if kind == "sales" else "APPROVED", kind + " business failure state")
        check(order.get("lastError"), kind + " failure reason visible")
        equal(stock(item_id, ids["warehouseId"], tokens["warehouse"]), before, kind + " failure stock rollback")
        failed_event = inventory_outbox("SHIPMENT" if kind == "sales" else "RECEIPT", first["id"],
                                        "SalesShipmentFailedV1" if kind == "sales" else "PurchaseReceiptFailedV1")
        equal(failed_event["status"], "PUBLISHED", kind + " failed result published")
        ensure_item_active(item_id, tokens["admin"])
        second = call("POST", order_path + "/" + str(order["id"]) + "/" + action, {},
                      tokens["warehouse"], key("retry-" + kind), expected=(202,))
        check(second["id"] != first["id"] and second["eventId"] != first["eventId"], kind + " retry uses new instruction")
        wait_instruction(instruction_path, second["id"], "SUCCEEDED", tokens["warehouse"])
        order = call("GET", order_path + "/" + str(order["id"]), token=tokens["warehouse"])
        equal(order["status"], "SHIPPED" if kind == "sales" else "RECEIVED", kind + " retry final state")
        late = json.loads(failed_event["payload"])
        late_id = str(uuid.uuid4())
        late["eventId"] = late_id
        since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
        replay_event("erp_inventory", failed_event["eventId"], json.dumps(late, ensure_ascii=False),
                     wire_event_id=late_id)
        wait_log("erp-crm-sales" if kind == "sales" else "erp-purchase",
                 "SALES_STALE_SHIPMENT_RESULT" if kind == "sales" else "late failed result ignored",
                 str(first["id"]), since)
        equal(call("GET", order_path + "/" + str(order["id"]), token=tokens["warehouse"])["status"],
              "SHIPPED" if kind == "sales" else "RECEIVED", kind + " stale result cannot overwrite")
        equal(call("GET", instruction_path + "/" + str(first["id"]), token=tokens["warehouse"])["status"],
              "FAILED", kind + " historical failure remains")
    finally:
        ensure_item_active(item_id, tokens["admin"])


def verify_replays_and_dlq(command_event, completed_event, purchase_command, tokens, item_id, warehouse_id):
    before = stock(item_id, warehouse_id, tokens["warehouse"])
    since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    replay_event("erp_sales", command_event["eventId"])
    wait_log("erp-inventory-mes", "duplicate event acknowledged", command_event["eventId"], since)
    equal(stock(item_id, warehouse_id, tokens["warehouse"]), before, "duplicate command no stock effect")
    equal(db_rows("SELECT COUNT(*) FROM erp_inventory.outbox_event WHERE aggregate_type='SHIPMENT' AND aggregate_id='"
                  + str(json.loads(command_event["payload"])["payload"]["shipmentId"])
                  + "' AND event_type='SalesShipmentCompletedV1'")[0][0], "1", "duplicate produces no second result")
    replay_event("erp_inventory", completed_event["eventId"])
    replay_event("erp_inventory", completed_event["eventId"])
    equal(db_rows("SELECT COUNT(*) FROM erp_accounting.fin_receivable WHERE source_event_id='"
                  + completed_event["eventId"] + "'")[0][0], "1", "duplicate accounting event remains unique")
    conflict = json.loads(command_event["payload"])
    conflict["payload"]["contractProbe"] = "same-event-id-different-content"
    conflict_since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    replay_event("erp_sales", command_event["eventId"], json.dumps(conflict, ensure_ascii=False))
    wait_for("contract conflict log", lambda: True if "EVENT_ID_PAYLOAD_CONFLICT" in logs_since(
        "erp-inventory-mes", conflict_since) and command_event["eventId"] in logs_since(
        "erp-inventory-mes", conflict_since) else None, timeout=60)
    wait_for("conflict DLQ", lambda: dlq_contains("erp-inventory-sales-shipment", command_event["eventId"]), timeout=90)
    equal(stock(item_id, warehouse_id, tokens["warehouse"]), before, "conflict has no stock effect")

    system_since = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    compose("pause", "mysql")
    try:
        replay_event("erp_purchase", purchase_command["eventId"], purchase_command["payload"],
                     cached=purchase_command, offline=True)
        wait_log("erp-inventory-mes", "event consume failed", purchase_command["eventId"], system_since)
        wait_for("system failure DLQ", lambda: dlq_contains("erp-inventory-purchase-receipt",
                 purchase_command["eventId"]), timeout=90)
    finally:
        compose("unpause", "mysql")
    wait_for("inventory healthy after DB pause", lambda: (lambda value: value == "healthy" or None)(
        subprocess.run(["docker", "inspect", "--format", "{{if .State.Health}}{{.State.Health.Status}}{{end}}",
                        "moto-erp-erp-inventory-mes-1"], text=True, capture_output=True).stdout.strip()), timeout=120)
    redrive_dlq("erp-inventory-purchase-receipt", purchase_command["eventId"])
    wait_log("erp-inventory-mes", "duplicate event acknowledged", purchase_command["eventId"], system_since)
    equal(stock(item_id, warehouse_id, tokens["warehouse"]), before, "DLQ redrive no duplicate business effect")


def run():
    global ACCOUNTING_STOPPED
    for service in ("erp-gateway", "erp-system", "erp-crm-sales", "erp-purchase", "erp-inventory-mes",
                    "erp-accounting", "erp-frontend"):
        def healthy():
            result = subprocess.run(["docker", "inspect", "--format",
                                     "{{if .State.Health}}{{.State.Health.Status}}{{end}}",
                                     "moto-erp-" + service + "-1"], text=True, capture_output=True)
            return result.stdout.strip() == "healthy" or None
        wait_for(service + " initial health", healthy, timeout=240)
    tokens = {}
    profiles = {}
    for name in ("admin", "sales", "purchase", "warehouse", "finance"):
        tokens[name], profiles[name] = login(name)
    check("sales:shipment:write" not in profiles["sales"]["authorities"], "sales must not create shipment")
    check("purchase:receipt:write" not in profiles["purchase"]["authorities"], "purchase must not create receipt by default")
    check("sales:shipment:write" in profiles["warehouse"]["authorities"], "warehouse shipment permission")
    check("purchase:receipt:write" in profiles["warehouse"]["authorities"], "warehouse receipt permission")
    check("finance:write" in profiles["finance"]["authorities"], "finance write permission")

    customer = find("/api/crm/customers?page=1&size=100&keyword=CU-001", "code", "CU-001", tokens["sales"])
    supplier = find("/api/purchase/suppliers?page=1&size=100&keyword=SU-001", "code", "SU-001", tokens["purchase"])
    mat1 = find("/api/inventory/items?page=1&size=100&keyword=MAT-001", "code", "MAT-001", tokens["admin"])
    mat2 = find("/api/inventory/items?page=1&size=100&keyword=MAT-002", "code", "MAT-002", tokens["admin"])
    warehouse = find("/api/inventory/warehouses?page=1&size=100&keyword=WH-001", "code", "WH-001", tokens["admin"])
    item1, item2, warehouse_id = mat1["id"], mat2["id"], warehouse["id"]
    sales_before = [stock(item1, warehouse_id, tokens["sales"]), stock(item2, warehouse_id, tokens["sales"])]
    purchase_before = stock(item1, warehouse_id, tokens["purchase"])

    sales_order = call("POST", "/api/sales/orders", {
        "customerId": customer["id"], "warehouseId": warehouse_id,
        "lines": [{"itemId": item1, "quantity": 1, "unitPrice": 10.50},
                  {"itemId": item2, "quantity": 2, "unitPrice": 20}],
    }, tokens["sales"], key("sales-create"), expected=(201,))
    equal(Decimal(str(sales_order["totalAmount"])), Decimal("50.50"), "sales server total")
    sales_order = call("POST", "/api/sales/orders/" + str(sales_order["id"]) + "/confirm", {},
                       tokens["sales"], key("sales-confirm"))
    equal(sales_order["status"], "CONFIRMED", "sales confirmed")
    purchase_order = call("POST", "/api/purchase/orders", {
        "supplierId": supplier["id"], "warehouseId": warehouse_id,
        "lines": [{"itemId": item1, "quantity": 3, "unitPrice": 7.25}],
    }, tokens["purchase"], key("purchase-create"), expected=(201,))
    purchase_order = call("POST", "/api/purchase/orders/" + str(purchase_order["id"]) + "/approve",
                          {"version": purchase_order["version"]}, tokens["purchase"], key("purchase-approve"))
    equal(purchase_order["status"], "APPROVED", "purchase approved")
    equal(stock(item1, warehouse_id, tokens["purchase"])[0], purchase_before[0], "approval must not add stock")

    error("POST", "/api/sales/orders/" + str(sales_order["id"]) + "/shipments", 403, "AUTH_FORBIDDEN",
          {}, tokens["sales"], key("sales-forbidden"))
    error("POST", "/api/purchase/orders/" + str(purchase_order["id"]) + "/receipts", 403, "AUTH_FORBIDDEN",
          {}, tokens["purchase"], key("purchase-forbidden"))
    error("GET", "/api/accounting/receivables", 403, "AUTH_FORBIDDEN", token=tokens["sales"])

    stop_accounting()
    shipment_key = key("shipment")
    status, payload, trace_id = raw_request("POST", "/api/sales/orders/" + str(sales_order["id"]) + "/shipments",
                                           {}, tokens["warehouse"], shipment_key)
    equal(status, 202, "shipment accepted HTTP")
    equal(payload.get("traceId"), trace_id, "shipment response trace")
    shipment = payload["data"]
    equal(shipment["status"], "PROCESSING", "shipment starts processing")
    replayed = call("POST", "/api/sales/orders/" + str(sales_order["id"]) + "/shipments", {},
                    tokens["warehouse"], shipment_key, expected=(202,))
    equal(replayed["id"], shipment["id"], "shipment idempotent replay")
    equal(replayed["eventId"], shipment["eventId"], "shipment replay keeps command eventId")

    wait_order("/api/sales/orders", sales_order["id"], "SHIPPED", tokens["warehouse"])
    wait_instruction("/api/sales/shipments", shipment["id"], "SUCCEEDED", tokens["warehouse"])
    shipment_page = call("GET", "/api/sales/orders/" + str(sales_order["id"])
                         + "/shipments?page=1&size=1&sort=shipmentNo,desc", token=tokens["warehouse"])
    equal(shipment_page["page"], 1, "shipment history page")
    equal(shipment_page["size"], 1, "shipment history size")
    equal(shipment_page["total"], 1, "shipment history total")
    equal([item["id"] for item in shipment_page["content"]], [shipment["id"]], "shipment history content")
    sales_after = [stock(item1, warehouse_id, tokens["warehouse"]), stock(item2, warehouse_id, tokens["warehouse"])]
    equal(sales_after[0][0], sales_before[0][0] - 1, "sales item1 on hand")
    equal(sales_after[0][1], sales_before[0][1], "sales item1 reservation consumed without aggregate drift")
    equal(sales_after[1][0], sales_before[1][0] - 2, "sales item2 on hand")
    receipt = call("POST", "/api/purchase/orders/" + str(purchase_order["id"]) + "/receipts", {},
                   tokens["warehouse"], key("receipt"), expected=(202,))
    equal(receipt["status"], "PROCESSING", "receipt starts processing")
    wait_order("/api/purchase/orders", purchase_order["id"], "RECEIVED", tokens["warehouse"])
    wait_instruction("/api/purchase/receipts", receipt["id"], "SUCCEEDED", tokens["warehouse"])
    receipt_page = call("GET", "/api/purchase/orders/" + str(purchase_order["id"])
                        + "/receipts?page=1&size=1&sort=receiptNo,desc", token=tokens["warehouse"])
    equal(receipt_page["page"], 1, "receipt history page")
    equal(receipt_page["size"], 1, "receipt history size")
    equal(receipt_page["total"], 1, "receipt history total")
    equal([item["id"] for item in receipt_page["content"]], [receipt["id"]], "receipt history content")
    equal(stock(item1, warehouse_id, tokens["warehouse"])[0], sales_after[0][0] + 3, "purchase on hand")
    command_event = outbox("erp_sales", "SHIPMENT", shipment["id"], "SalesShipmentRequestedV1")
    equal(command_event["status"], "PUBLISHED", "shipment command published")
    equal(command_event["traceId"], trace_id, "outbox uses HTTP traceId")
    equal(command_event["messageKey"], shipment["shipmentNo"], "persistent business message key")
    completed_event = inventory_outbox("SHIPMENT", shipment["id"], "SalesShipmentCompletedV1")
    check(completed_event["eventId"] != command_event["eventId"], "result event gets new eventId")
    equal(completed_event["traceId"], command_event["traceId"], "result retains traceId")
    check(completed_event["traceparent"] != command_event["traceparent"], "result has current consume span")
    purchase_completed = inventory_outbox("RECEIPT", receipt["id"], "PurchaseReceiptCompletedV1")
    equal(purchase_completed["status"], "PUBLISHED", "purchase result published")
    ledger = db_rows("SELECT COUNT(*) FROM erp_inventory.inv_stock_ledger WHERE request_id='"
                     + command_event["eventId"] + "' AND movement_type='SALES_SHIP'")
    equal(ledger[0][0], "2", "command eventId identifies both sales ledger lines")
    equal(db_rows("SELECT COUNT(*) FROM erp_accounting.fin_receivable WHERE source_event_id='"
                  + completed_event["eventId"] + "'")[0][0], "0", "accounting stopped: receivable absent")
    equal(db_rows("SELECT COUNT(*) FROM erp_accounting.fin_payable WHERE source_event_id='"
                  + purchase_completed["eventId"] + "'")[0][0], "0", "accounting stopped: payable absent")
    error("GET", "/api/accounting/receivables", 503, "DEPENDENCY_UNAVAILABLE", token=tokens["finance"])

    restore_accounting()
    receivable = wait_for("receivable after accounting recovery", lambda: (lambda rows: rows[0] if rows else None)(
        call("GET", "/api/accounting/receivables?keyword=" + urllib.parse.quote(sales_order["orderNo"])
             + "&page=1&size=100", token=tokens["finance"])["content"]), timeout=120)
    payable = wait_for("payable after accounting recovery", lambda: (lambda rows: rows[0] if rows else None)(
        call("GET", "/api/accounting/payables?keyword=" + urllib.parse.quote(purchase_order["orderNo"])
             + "&page=1&size=100", token=tokens["finance"])["content"]), timeout=120)
    equal(receivable["sourceEventId"], completed_event["eventId"], "receivable result eventId")
    equal(Decimal(str(receivable["originalAmount"])), Decimal("50.50"), "receivable amount")
    equal(Decimal(str(payable["originalAmount"])), Decimal("21.75"), "payable amount")
    equal(receivable["status"], "OPEN", "receivable initially open")
    equal(payable["status"], "OPEN", "payable initially open")

    def concurrent_receipt(value):
        try:
            data, idem = settle("/api/accounting/receivables", receivable["id"], value,
                                tokens["finance"], "concurrent-" + value)
            return data, idem, None
        except Failure as ex:
            return None, None, ex
    with ThreadPoolExecutor(max_workers=2) as pool:
        results = list(pool.map(concurrent_receipt, ("40.00", "40.00")))
    winners = [value for value in results if value[0] is not None]
    equal(len(winners), 1, "only one over-balance concurrent receipt succeeds")
    check(all(value[2] is None or "409" in str(value[2]) for value in results), "losing concurrent receipt returns 409")
    first, first_key, _ = winners[0]
    replay = call("POST", "/api/accounting/receivables/" + str(receivable["id"]) + "/settlements",
                  {"amount": "40.00", "method": "BANK", "paidAt": None, "remark": "P4 concurrent-40.00"},
                  tokens["finance"], first_key, expected=(200,))
    equal(replay["id"], first["id"], "settlement replay returns original record")
    settle("/api/accounting/receivables", receivable["id"], "10.50", tokens["finance"], "receivable-final")
    receivable = call("GET", "/api/accounting/receivables/" + str(receivable["id"]), token=tokens["finance"])
    equal(Decimal(str(receivable["settledAmount"])), Decimal("50.50"), "receivable fully settled amount")
    equal(Decimal(str(receivable["balance"])), Decimal("0.00"), "receivable zero balance")
    equal(receivable["status"], "SETTLED", "receivable settled status")
    error("POST", "/api/accounting/receivables/" + str(receivable["id"]) + "/settlements", 409,
          "FIN_SETTLEMENT_EXCEEDS_BALANCE", {"amount": "0.01", "method": "BANK"}, tokens["finance"], key("over-settled"))
    settlements = call("GET", "/api/accounting/settlements?settlementType=RECEIPT&targetId="
                       + str(receivable["id"]) + "&page=1&size=100", token=tokens["finance"])["content"]
    equal(len(settlements), 2, "two actual receipts after concurrent conflict and replay")
    settle("/api/accounting/payables", payable["id"], "7.75", tokens["finance"], "payable-part")
    payable = call("GET", "/api/accounting/payables/" + str(payable["id"]), token=tokens["finance"])
    equal(payable["status"], "PARTIALLY_SETTLED", "payable partially settled")
    settle("/api/accounting/payables", payable["id"], "14.00", tokens["finance"], "payable-final")
    payable = call("GET", "/api/accounting/payables/" + str(payable["id"]), token=tokens["finance"])
    equal(payable["status"], "SETTLED", "payable fully settled")

    purchase_command = outbox("erp_purchase", "RECEIPT", receipt["id"], "PurchaseReceiptRequestedV1")
    verify_replays_and_dlq(command_event, completed_event, purchase_command, tokens, item1, warehouse_id)
    failure_ids = {"customerId": customer["id"], "supplierId": supplier["id"], "warehouseId": warehouse_id}
    verify_failure_recovery("sales", dict(failure_ids, itemId=item2), tokens)
    verify_failure_recovery("purchase", dict(failure_ids, itemId=item1), tokens)

    summary = ("assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS) + " salesOrder=" + str(sales_order["id"])
               + " purchaseOrder=" + str(purchase_order["id"])
               + " accountingRecovery=passed replayConflictDlq=passed failureRetry=passed")
    print("[smoke-p4] " + summary)
    if os.environ.get("SMOKE_P4_SUMMARY"):
        descriptor = os.open(os.environ["SMOKE_P4_SUMMARY"], os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(summary + "\n")


try:
    run()
except Exception as ex:
    print("[smoke-p4] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS) + " " + str(ex), file=sys.stderr)
    raise SystemExit(1)
finally:
    if ACCOUNTING_STOPPED:
        try:
            restore_accounting()
        except Exception:
            print("[smoke-p4] ERROR accounting recovery failed; restore it before continuing", file=sys.stderr)
PY_P4
