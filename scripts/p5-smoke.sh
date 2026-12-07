#!/bin/bash
set -euo pipefail
umask 077

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export SMOKE_GATEWAY_URL="${SMOKE_GATEWAY_URL:-http://192.168.1.20:8080}"
export SMOKE_ENV_FILE="${SMOKE_ENV_FILE:-$ROOT_DIR/deploy/compose/.env}"
export SMOKE_COMPOSE_FILE="${SMOKE_COMPOSE_FILE:-$ROOT_DIR/deploy/compose/docker-compose.yml}"
export SMOKE_PROJECT="${SMOKE_PROJECT:-moto-erp}"
export SMOKE_P5_SUMMARY="${SMOKE_P5_SUMMARY:-}"

python3 - <<'PY_P5'
import json
import os
import secrets
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal, InvalidOperation

BASE = os.environ["SMOKE_GATEWAY_URL"].rstrip("/")
ENV_FILE = os.environ["SMOKE_ENV_FILE"]
COMPOSE = ["docker", "compose", "--env-file", ENV_FILE, "-p", os.environ["SMOKE_PROJECT"],
           "-f", os.environ["SMOKE_COMPOSE_FILE"]]
SUFFIX = uuid.uuid4().hex[:10].upper()
ASSERTIONS = 0
REQUESTS = 0
LOCK = threading.Lock()
LOCAL = threading.local()
LAST = {}


class Failure(RuntimeError):
    pass


def check(condition, label):
    global ASSERTIONS
    with LOCK:
        ASSERTIONS += 1
    if not condition:
        raise Failure(label)


def equal(actual, expected, label):
    check(actual == expected, label + ": actual=" + repr(actual) + " expected=" + repr(expected))


def decimal_value(value, label):
    try:
        return Decimal(str(value))
    except (InvalidOperation, TypeError, ValueError):
        raise Failure(label + ": value is not numeric") from None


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
    key = "ERP_DEMO_" + name.upper() + "_PASSWORD"
    value = os.environ.get(key) or ENV.get(key)
    if not value or len(value) < 8 or len(value) > 72 or value.startswith("replace-with"):
        raise Failure("missing local demo password for " + name)
    return value


def opener():
    if not hasattr(LOCAL, "opener"):
        LOCAL.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    return LOCAL.opener


def safe(payload):
    if not isinstance(payload, dict):
        return ""
    parts = []
    if payload.get("code") is not None:
        parts.append("code=" + repr(payload.get("code")))
    message = payload.get("message")
    if isinstance(message, str) and message:
        parts.append("message=" + message[:200].replace("\n", " "))
    if payload.get("traceId") is not None:
        parts.append("traceId=" + str(payload.get("traceId")))
    return (" " + " ".join(parts)) if parts else ""


def raw_request(method, path, body=None, token=None, idem=None):
    global REQUESTS
    with LOCK:
        REQUESTS += 1
    trace_id = secrets.token_hex(16)
    headers = {"Accept": "application/json",
               "traceparent": "00-" + trace_id + "-" + secrets.token_hex(8) + "-01"}
    data = None
    if body is not None:
        data = json.dumps(body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        headers["Content-Type"] = "application/json"
    if token:
        headers["Authorization"] = "Bearer " + token
    if idem is not None:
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
    with LOCK:
        LAST.clear()
        LAST.update({"method": method, "path": path, "status": status,
                     "payload": payload, "traceId": trace_id})
    return status, payload, trace_id


def last_request():
    with LOCK:
        value = dict(LAST)
    if not value:
        return ""
    return (" last=" + value["method"] + " " + value["path"] + " HTTP "
            + str(value["status"]) + safe(value["payload"]))


def call(method, path, body=None, token=None, idem=None, expected=(200,), label=None):
    label = label or (method + " " + path)
    status, payload, trace_id = raw_request(method, path, body, token, idem)
    check(status in expected, label + ": HTTP " + str(status) + safe(payload))
    check(isinstance(payload, dict), label + ": response is not a JSON object" + safe(payload))
    equal(payload.get("traceId"), trace_id, label + " trace propagation")
    if payload.get("code") != "OK":
        raise Failure(label + ": code=" + repr(payload.get("code")) + safe(payload))
    return payload.get("data")


def _values(value):
    if isinstance(value, (tuple, list, set, frozenset)):
        return set(value)
    return {value}


def error(method, path, statuses, codes, body=None, token=None, idem=None, label=None):
    label = label or (method + " " + path)
    status, payload, trace_id = raw_request(method, path, body, token, idem)
    check(status in _values(statuses), label + ": HTTP " + str(status) + safe(payload))
    check(isinstance(payload, dict), label + ": response is not a JSON error object" + safe(payload))
    equal(payload.get("traceId"), trace_id, label + " error trace propagation")
    check(payload.get("code") in _values(codes), label + ": code=" + repr(payload.get("code"))
          + ", expected " + repr(sorted(_values(codes))) + safe(payload))
    check(payload.get("data") is None, label + ": error response unexpectedly contains data")
    return payload


def login(name):
    data = call("POST", "/api/auth/login", {"username": name, "password": password(name)},
                label="login " + name)
    check(isinstance(data, dict), name + " login response data is missing")
    token = data.get("accessToken")
    check(isinstance(token, str) and token.count(".") == 2, name + " login returned no usable token")
    check(isinstance(data.get("user"), dict), name + " login returned no profile")
    return token, data["user"]


def node_codes(nodes):
    result = set()
    stack = list(nodes or [])
    while stack:
        node = stack.pop()
        if not isinstance(node, dict):
            continue
        if node.get("code"):
            result.add(node["code"])
        stack.extend(node.get("children") or [])
    return result


def key(action):
    return "P5-" + action + "-" + SUFFIX + "-" + uuid.uuid4().hex[:12]


def page_data(path, token, params, label):
    data = call("GET", path + "?" + urllib.parse.urlencode(params), token=token, label=label)
    check(isinstance(data, dict), label + ": page response is not an object" + safe(data))
    check(isinstance(data.get("content"), list), label + ": page content is missing")
    return data


def find_master(path, code, token):
    data = page_data(path, token, {"page": 1, "size": 100, "keyword": code, "sort": "code,asc"},
                     "find " + code)
    matches = [row for row in data["content"] if row.get("code") == code]
    equal(len(matches), 1, "find " + code + " count")
    return matches[0]


def stock_snapshot(item_id, warehouse_id, token, required=True):
    data = page_data("/api/inventory/stocks", token,
                     {"itemId": item_id, "warehouseId": warehouse_id, "page": 1, "size": 100,
                      "sort": "id,asc"}, "stock item=" + str(item_id))
    rows = [row for row in data["content"]
            if row.get("itemId") == item_id and row.get("warehouseId") == warehouse_id]
    if not rows and not required:
        return {"onHand": Decimal("0"), "reserved": Decimal("0"), "available": Decimal("0"),
                "version": None, "exists": False}
    equal(len(rows), 1, "stock row item=" + str(item_id) + " warehouse=" + str(warehouse_id))
    row = rows[0]
    on_hand = decimal_value(row.get("onHandQty"), "stock onHand")
    reserved = decimal_value(row.get("reservedQty"), "stock reserved")
    available = decimal_value(row.get("availableQty"), "stock available")
    equal(available, on_hand - reserved,
          "stock available formula item=" + str(item_id) + " warehouse=" + str(warehouse_id))
    return {"onHand": on_hand, "reserved": reserved, "available": available,
            "version": row.get("version"), "exists": True}


def check_stock(item_id, warehouse_id, token, on_hand, reserved, label, required=True):
    snapshot = stock_snapshot(item_id, warehouse_id, token, required=required)
    equal(snapshot["onHand"], Decimal(str(on_hand)), label + " onHand")
    equal(snapshot["reserved"], Decimal(str(reserved)), label + " reserved")
    return snapshot


def reservations_for(order_id, token, request_id=None, status=None):
    params = {"ownerType": "MANUFACTURING_ORDER", "ownerId": order_id, "page": 1, "size": 100,
              "sort": "createdAt,asc"}
    if request_id:
        params["requestId"] = request_id
    if status:
        params["status"] = status
    data = page_data("/api/inventory/reservations", token, params,
                     "reservations for production order " + str(order_id))
    return data["content"]


def ledgers_for(order_id, token, movement_type=None, request_id=None):
    params = {"bizType": "MANUFACTURING_ORDER", "bizId": order_id, "page": 1, "size": 100,
              "sort": "lineNo,asc"}
    if movement_type:
        params["movementType"] = movement_type
    if request_id:
        params["requestId"] = request_id
    data = page_data("/api/inventory/ledgers", token, params,
                     "ledgers for production order " + str(order_id))
    return data["content"]


def production_order(order_id, token):
    return call("GET", "/api/mes/production-orders/" + str(order_id), token=token,
                label="read production order " + str(order_id))


def production_orders(token, params, label):
    return page_data("/api/mes/production-orders", token, params, label)


def wait_for(label, action, timeout=120):
    deadline = time.monotonic() + timeout
    latest = None
    while time.monotonic() < deadline:
        try:
            value = action()
            if value is not None:
                return value
        except Exception as ex:
            latest = ex
        time.sleep(1)
    raise Failure(label + ": timed out" + ("; latest=" + str(latest)[:300] if latest else ""))


def wait_order(path, order_id, status, token):
    return wait_for(path + " status " + status,
                    lambda: (lambda value: value if value.get("status") == status else None)(
                        call("GET", path + "/" + str(order_id), token=token,
                             label="poll " + path + " " + str(order_id))))


def wait_instruction(path, instruction_id, status, token):
    return wait_for(path + " status " + status,
                    lambda: (lambda value: value if value.get("status") == status else None)(
                        call("GET", path + "/" + str(instruction_id), token=token,
                             label="poll " + path + " " + str(instruction_id))))


def payable_for(order_no, token):
    data = page_data("/api/accounting/payables", token,
                     {"keyword": order_no, "page": 1, "size": 100}, "find payable " + order_no)
    rows = [row for row in data["content"] if row.get("purchaseOrderNo") == order_no]
    if len(rows) > 1:
        raise Failure("duplicate payable for purchase order " + order_no)
    return rows[0] if rows else None


def dashboard(token):
    data = call("GET", "/api/accounting/dashboard/summary", token=token,
                label="accounting dashboard summary")
    check(isinstance(data, dict), "accounting dashboard data is missing")
    return data


def inventory_summary(token):
    data = call("GET", "/api/inventory/stocks/summary", token=token,
                label="inventory stock summary")
    check(isinstance(data, dict), "inventory summary data is missing")
    return data


def db_rows(sql):
    result = subprocess.run(COMPOSE + [
        "exec", "-T", "mysql", "sh", "-c",
        'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot '
        '--default-character-set=utf8mb4 -N -B --raw -e "$1"', "sh", sql],
        text=True, capture_output=True, timeout=90)
    if result.returncode != 0:
        raise Failure("read-only database query failed; inspect the mysql service")
    output = result.stdout.strip()
    if not output:
        return []
    return [line.split("\t") for line in output.splitlines()]


def accounting_sql():
    rows = db_rows("SELECT "
                   "(SELECT COALESCE(SUM(original_amount),0) FROM erp_accounting.fin_receivable), "
                   "(SELECT COALESCE(SUM(original_amount-settled_amount),0) FROM erp_accounting.fin_receivable), "
                   "(SELECT COALESCE(SUM(original_amount),0) FROM erp_accounting.fin_payable), "
                   "(SELECT COALESCE(SUM(original_amount-settled_amount),0) FROM erp_accounting.fin_payable)")
    equal(len(rows), 1, "accounting SQL row count")
    equal(len(rows[0]), 4, "accounting SQL column count")
    return {"salesOriginal": decimal_value(rows[0][0], "SQL sales original"),
            "receivableBalance": decimal_value(rows[0][1], "SQL receivable balance"),
            "purchaseOriginal": decimal_value(rows[0][2], "SQL purchase original"),
            "payableBalance": decimal_value(rows[0][3], "SQL payable balance")}


def inventory_sql():
    rows = db_rows("SELECT COALESCE(SUM(on_hand_qty),0), COALESCE(SUM(reserved_qty),0) "
                   "FROM erp_inventory.inv_stock")
    equal(len(rows), 1, "inventory SQL row count")
    equal(len(rows[0]), 2, "inventory SQL column count")
    return {"onHand": decimal_value(rows[0][0], "SQL inventory onHand"),
            "reserved": decimal_value(rows[0][1], "SQL inventory reserved")}


def record_counts():
    rows = db_rows("SELECT "
                   "(SELECT COUNT(*) FROM erp_inventory.outbox_event), "
                   "(SELECT COUNT(*) FROM erp_accounting.fin_receivable), "
                   "(SELECT COUNT(*) FROM erp_accounting.fin_payable), "
                   "(SELECT COUNT(*) FROM erp_accounting.inbox_message)")
    equal(len(rows), 1, "record count row count")
    equal(len(rows[0]), 4, "record count column count")
    return {"inventoryOutbox": int(rows[0][0]), "receivables": int(rows[0][1]),
            "payables": int(rows[0][2]), "accountingInbox": int(rows[0][3])}


def production_record_state(counts):
    return {name: counts[name] for name in ("inventoryOutbox", "receivables", "payables")}


def wait_accounting_quiet(label, timeout=90, quiet_seconds=5):
    deadline = time.monotonic() + timeout
    last_signature = None
    last_change = time.monotonic()
    while time.monotonic() < deadline:
        signature = (accounting_sql(), record_counts())
        now = time.monotonic()
        if signature != last_signature:
            last_signature = signature
            last_change = now
        elif now - last_change >= quiet_seconds:
            return signature
        time.sleep(1)
    raise Failure(label + ": accounting did not become quiet")


def assert_dashboard_matches_sql(label, token):
    api = dashboard(token)
    sql = accounting_sql()
    equal(decimal_value(api.get("salesAmount"), label + " salesAmount"),
          sql["salesOriginal"], label + " salesAmount equals SQL SUM(original_amount)")
    equal(decimal_value(api.get("receivableBalance"), label + " receivableBalance"),
          sql["receivableBalance"], label + " receivableBalance equals SQL balance")
    equal(decimal_value(api.get("purchaseAmount"), label + " purchaseAmount"),
          sql["purchaseOriginal"], label + " purchaseAmount equals SQL SUM(original_amount)")
    equal(decimal_value(api.get("payableBalance"), label + " payableBalance"),
          sql["payableBalance"], label + " payableBalance equals SQL balance")
    return api, sql


def assert_inventory_summary_matches_sql(label, token):
    api = inventory_summary(token)
    sql = inventory_sql()
    on_hand = decimal_value(api.get("onHandQty"), label + " onHandQty")
    reserved = decimal_value(api.get("reservedQty"), label + " reservedQty")
    available = decimal_value(api.get("availableQty"), label + " availableQty")
    equal(on_hand, sql["onHand"], label + " onHandQty equals SQL SUM(on_hand_qty)")
    equal(reserved, sql["reserved"], label + " reservedQty equals SQL SUM(reserved_qty)")
    equal(available, on_hand - reserved, label + " availableQty formula")
    return api, sql


def create_item(code, name, item_type, token):
    body = {"code": code, "name": name, "itemType": item_type, "unit": "PCS", "status": "ACTIVE"}
    data = call("POST", "/api/inventory/items", body, token=token,
                idem=key("item-" + item_type.lower()), expected=(201,), label="create item " + code)
    equal(data.get("code"), code, "created item code " + code)
    equal(data.get("itemType"), item_type, "created item type " + code)
    equal(data.get("status"), "ACTIVE", "created item status " + code)
    return data


def create_bom(product_id, version, lines, token, action):
    body = {"productItemId": product_id, "bomVersion": version, "remark": "P5 " + SUFFIX,
            "lines": lines}
    bom = call("POST", "/api/mes/boms", body, token=token, idem=key(action), expected=(201,),
               label="create " + action)
    equal(bom.get("status"), "DRAFT", action + " starts draft")
    return bom


def activate_bom(bom, token):
    data = call("POST", "/api/mes/boms/" + str(bom["id"]) + "/activate", {"version": bom["version"]},
                token=token, idem=key("bom-activate-" + str(bom["id"])), label="activate BOM " + str(bom["id"]))
    equal(data.get("status"), "ACTIVE", "BOM " + str(bom["id"]) + " active")
    return data


def obsolete_bom(bom, token):
    data = call("POST", "/api/mes/boms/" + str(bom["id"]) + "/obsolete", {"version": bom["version"]},
                token=token, idem=key("bom-obsolete-" + str(bom["id"])), label="obsolete BOM " + str(bom["id"]))
    equal(data.get("status"), "OBSOLETE", "BOM " + str(bom["id"]) + " obsolete")
    return data


def create_production(body, token, action, expected=(201,)):
    data = call("POST", "/api/mes/production-orders", body, token=token, idem=key(action),
                expected=expected, label=action)
    check(isinstance(data, dict), action + ": no production order data")
    return data


def update_production(order_id, body, token, action):
    data = call("PUT", "/api/mes/production-orders/" + str(order_id), body, token=token,
                idem=key(action), label=action)
    check(isinstance(data, dict), action + ": no production order data")
    return data


def production_action(order_id, action, version, token, idem=None, expected=(200,)):
    return call("POST", "/api/mes/production-orders/" + str(order_id) + "/" + action,
                {"version": version}, token=token, idem=idem or key("production-" + action),
                expected=expected, label=action + " production order " + str(order_id))


def production_error(order_id, action, version, token, statuses, codes, idem=None, label=None):
    return error("POST", "/api/mes/production-orders/" + str(order_id) + "/" + action,
                 statuses, codes, {"version": version}, token=token,
                 idem=idem or key("production-error-" + action),
                 label=label or (action + " error production order " + str(order_id)))


def material_map(order):
    return {material["componentItemId"]: material for material in order.get("materials") or []}


def verify_reservation(row, order_id, request_id, material, item_id, warehouse_id, quantity, status):
    equal(row.get("requestId"), request_id, "reservation requestId")
    equal(row.get("ownerType"), "MANUFACTURING_ORDER", "reservation ownerType")
    equal(row.get("ownerId"), order_id, "reservation ownerId")
    equal(row.get("ownerLineId"), material["id"], "reservation ownerLineId")
    equal(row.get("itemId"), item_id, "reservation itemId")
    equal(row.get("warehouseId"), warehouse_id, "reservation warehouseId")
    equal(decimal_value(row.get("quantity"), "reservation quantity"), Decimal(str(quantity)),
          "reservation quantity")
    equal(row.get("status"), status, "reservation status")


def verify_ledger(row, order_id, request_id, movement_type, material, item_id, warehouse_id,
                  on_hand_delta, reserved_delta):
    equal(row.get("requestId"), request_id, "ledger requestId")
    equal(row.get("movementType"), movement_type, "ledger movementType")
    equal(row.get("bizType"), "MANUFACTURING_ORDER", "ledger bizType")
    equal(row.get("bizId"), order_id, "ledger bizId")
    if material is None:
        equal(row.get("lineNo"), 1, "completion ledger lineNo")
        equal(row.get("bizLineId"), None, "ledger bizLineId is null")
    else:
        equal(row.get("lineNo"), material["lineNo"], "ledger lineNo")
        equal(row.get("bizLineId"), material["id"], "ledger bizLineId")
    equal(row.get("itemId"), item_id, "ledger itemId")
    equal(row.get("warehouseId"), warehouse_id, "ledger warehouseId")
    equal(decimal_value(row.get("onHandDelta"), "ledger onHandDelta"), Decimal(str(on_hand_delta)),
          "ledger onHandDelta")
    equal(decimal_value(row.get("reservedDelta"), "ledger reservedDelta"), Decimal(str(reserved_delta)),
          "ledger reservedDelta")


def run():
    tokens = {}
    profiles = {}
    for name in ("admin", "sales", "purchase", "warehouse", "production", "finance"):
        tokens[name], profiles[name] = login(name)

    production_auth = set(profiles["production"].get("authorities") or [])
    production_menus = node_codes(profiles["production"].get("menus"))
    finance_auth = set(profiles["finance"].get("authorities") or [])
    finance_menus = node_codes(profiles["finance"].get("menus"))
    for code in ("mes:order:read", "mes:order:write"):
        check(code in production_auth, "production profile is missing " + code)
    check("mes:order:menu" in production_menus, "production menu is missing mes:order:menu")
    check("dashboard:read" in finance_auth, "finance profile is missing dashboard:read")
    check("dashboard:menu" in finance_menus, "finance menu is missing dashboard:menu")
    check("dashboard:read" not in production_auth, "production must not have dashboard:read")
    check("dashboard:menu" not in production_menus, "production must not see dashboard:menu")
    check("mes:order:read" not in finance_auth, "finance must not have mes:order:read")
    check("mes:order:menu" not in finance_menus, "finance must not see mes:order:menu")
    check("inventory:stock:read" not in finance_auth,
          "finance must use dashboard:read for summary, not inventory:stock:read")

    error("GET", "/api/mes/production-orders?page=1&size=1", 403, "AUTH_FORBIDDEN",
          token=tokens["sales"], label="sales must not read production orders")
    error("GET", "/api/accounting/dashboard/summary", 403, "AUTH_FORBIDDEN",
          token=tokens["production"], label="production must not read the dashboard")

    wait_accounting_quiet("accounting before P5 purchase")
    pre_purchase, _ = assert_dashboard_matches_sql("dashboard before purchase", tokens["finance"])

    supplier = find_master("/api/purchase/suppliers", "SU-001", tokens["purchase"])
    warehouse1 = find_master("/api/inventory/warehouses", "WH-001", tokens["admin"])
    warehouse2 = find_master("/api/inventory/warehouses", "WH-002", tokens["admin"])
    equal(warehouse1.get("status"), "ACTIVE", "WH-001 is active")
    equal(warehouse2.get("status"), "ACTIVE", "WH-002 is active")
    equal(supplier.get("status"), "ACTIVE", "SU-001 is active")

    raw = create_item("P5RM-" + SUFFIX, "P5 原材料 " + SUFFIX, "RAW_MATERIAL", tokens["admin"])
    component = create_item("P5CP-" + SUFFIX, "P5 组件 " + SUFFIX, "COMPONENT", tokens["admin"])
    finished = create_item("P5FG-" + SUFFIX, "P5 产成品 " + SUFFIX, "FINISHED_GOOD", tokens["admin"])

    purchase_body = {
        "supplierId": supplier["id"], "warehouseId": warehouse1["id"],
        "lines": [{"itemId": raw["id"], "quantity": "20", "unitPrice": "5.25"},
                  {"itemId": component["id"], "quantity": "10", "unitPrice": "8.50"}],
    }
    purchase = call("POST", "/api/purchase/orders", purchase_body, token=tokens["purchase"],
                    idem=key("purchase-create"), expected=(201,), label="create purchase order")
    equal(decimal_value(purchase.get("totalAmount"), "purchase total"), Decimal("190.00"),
          "purchase total amount")
    purchase = call("POST", "/api/purchase/orders/" + str(purchase["id"]) + "/approve",
                    {"version": purchase["version"]}, token=tokens["purchase"],
                    idem=key("purchase-approve"), label="approve purchase order")
    equal(purchase.get("status"), "APPROVED", "purchase approved")
    receipt = call("POST", "/api/purchase/orders/" + str(purchase["id"]) + "/receipts",
                   {"version": purchase["version"]}, token=tokens["warehouse"],
                   idem=key("purchase-receipt"), expected=(202,), label="create purchase receipt")
    equal(receipt.get("status"), "PROCESSING", "receipt starts processing")
    wait_order("/api/purchase/orders", purchase["id"], "RECEIVED", tokens["warehouse"])
    wait_instruction("/api/purchase/receipts", receipt["id"], "SUCCEEDED", tokens["warehouse"])
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "0",
                "purchase raw stock")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "0",
                "purchase component stock")
    check_stock(finished["id"], warehouse1["id"], tokens["warehouse"], "0", "0",
                "finished good has no stock before completion", required=False)
    payable = wait_for("payable for " + purchase["orderNo"],
                       lambda: payable_for(purchase["orderNo"], tokens["finance"]))
    equal(payable.get("purchaseOrderNo"), purchase["orderNo"], "payable purchase order")
    equal(decimal_value(payable.get("originalAmount"), "payable amount"), Decimal("190.00"),
          "payable original amount")
    equal(payable.get("status"), "OPEN", "payable starts open")

    wait_accounting_quiet("accounting after P5 purchase")
    post_purchase, _ = assert_dashboard_matches_sql("dashboard after purchase", tokens["finance"])
    equal(decimal_value(post_purchase.get("purchaseAmount"), "purchaseAmount after purchase")
          - decimal_value(pre_purchase.get("purchaseAmount"), "purchaseAmount before purchase"),
          Decimal("190.00"), "purchaseAmount increases by this purchase")
    equal(decimal_value(post_purchase.get("payableBalance"), "payableBalance after purchase")
          - decimal_value(pre_purchase.get("payableBalance"), "payableBalance before purchase"),
          Decimal("190.00"), "payableBalance increases by this purchase")
    equal(decimal_value(post_purchase.get("salesAmount"), "salesAmount after purchase"),
          decimal_value(pre_purchase.get("salesAmount"), "salesAmount before purchase"),
          "purchase must not change salesAmount")
    equal(decimal_value(post_purchase.get("receivableBalance"), "receivableBalance after purchase"),
          decimal_value(pre_purchase.get("receivableBalance"), "receivableBalance before purchase"),
          "purchase must not change receivableBalance")

    bom1 = create_bom(finished["id"], 1,
                      [{"componentItemId": raw["id"], "quantity": "2"},
                       {"componentItemId": component["id"], "quantity": "1"}],
                      tokens["production"], "bom-v1")
    bom1 = activate_bom(bom1, tokens["production"])
    mismatch_bom = create_bom(component["id"], 1,
                              [{"componentItemId": raw["id"], "quantity": "1"}],
                              tokens["production"], "bom-mismatch")
    mismatch_bom = activate_bom(mismatch_bom, tokens["production"])

    finance_order_body = {"productItemId": finished["id"], "warehouseId": warehouse1["id"],
                          "plannedQty": "2", "bomId": bom1["id"]}
    error("POST", "/api/mes/production-orders", 403, "AUTH_FORBIDDEN",
          finance_order_body, tokens["finance"], key("finance-production-deny"),
          "finance must not create production orders")

    production_counts = record_counts()

    main_body = {"productItemId": finished["id"], "warehouseId": warehouse1["id"],
                 "plannedQty": "2", "bomId": bom1["id"]}
    main_key = key("main-create")
    main = call("POST", "/api/mes/production-orders", main_body, token=tokens["production"],
                idem=main_key, expected=(201,), label="create main production order")
    main_id = main["id"]
    equal(main.get("status"), "DRAFT", "main production order draft")
    equal(main.get("bomVersion"), 1, "main order BOM version")
    equal(main.get("materials"), [], "draft materials are empty")
    equal(decimal_value(main.get("plannedQty"), "main plannedQty"), Decimal("2"),
          "main planned quantity")
    replay = call("POST", "/api/mes/production-orders", main_body, token=tokens["production"],
                  idem=main_key, expected=(200,), label="replay main production create")
    equal(replay.get("id"), main_id, "create replay returns the same id")
    equal(replay.get("version"), main.get("version"), "create replay keeps version")
    equal(replay.get("status"), "DRAFT", "create replay keeps status")
    error("POST", "/api/mes/production-orders/" + str(main_id) + "/release", 403,
          "AUTH_FORBIDDEN", {"version": main["version"]}, tokens["finance"],
          key("finance-release-deny"), "finance must not release production orders")
    different = dict(main_body)
    different["plannedQty"] = "3"
    error("POST", "/api/mes/production-orders", 409, "IDEMPOTENCY_CONFLICT",
          different, tokens["production"], main_key,
          "same create key with different body")
    error("POST", "/api/mes/production-orders", 400, "MES_PRODUCTION_BOM_MISMATCH",
          {"productItemId": finished["id"], "warehouseId": warehouse1["id"],
           "plannedQty": "2", "bomId": mismatch_bom["id"]},
          tokens["production"], key("create-bom-mismatch"),
          "production product and BOM mismatch")
    error("POST", "/api/mes/production-orders", 400, "COMMON_VALIDATION_FAILED",
          {"productItemId": finished["id"], "warehouseId": warehouse1["id"],
           "plannedQty": "0", "bomId": bom1["id"]},
          tokens["production"], key("create-zero-qty"), "illegal production quantity")
    error("POST", "/api/mes/production-orders", 400, "COMMON_VALIDATION_FAILED",
          main_body, tokens["production"], None, "missing Idempotency-Key")
    error("POST", "/api/mes/production-orders", 400, "COMMON_VALIDATION_FAILED",
          main_body, tokens["production"], "short", "illegal Idempotency-Key")
    error("GET", "/api/mes/production-orders/999999999", 404, "COMMON_RESOURCE_NOT_FOUND",
          token=tokens["production"], label="missing production order")

    update_body = dict(main_body)
    update_body.update({"plannedQty": "3", "warehouseId": warehouse2["id"],
                        "version": main["version"]})
    main = update_production(main_id, update_body, tokens["production"], "main-update-1")
    equal(main.get("version"), update_body["version"] + 1, "draft update increments version")
    equal(decimal_value(main.get("plannedQty"), "updated plannedQty"), Decimal("3"),
          "draft update changes planned quantity")
    equal(main.get("warehouseId"), warehouse2["id"], "draft update changes warehouse")
    equal(main.get("materials"), [], "updated draft materials remain empty")
    error("PUT", "/api/mes/production-orders/" + str(main_id), 409, "MES_PRODUCTION_VERSION_CONFLICT",
          update_body, tokens["production"], key("main-update-stale"), "stale draft update")
    restore_body = dict(main_body)
    restore_body["version"] = main["version"]
    main = update_production(main_id, restore_body, tokens["production"], "main-update-2")
    equal(main.get("version"), restore_body["version"] + 1, "restore update increments version")
    equal(decimal_value(main.get("plannedQty"), "restored plannedQty"), Decimal("2"),
          "restore update planned quantity")
    equal(main.get("warehouseId"), warehouse1["id"], "restore update warehouse")
    bad_bom_update = dict(restore_body)
    bad_bom_update.update({"version": main["version"], "bomId": mismatch_bom["id"]})
    error("PUT", "/api/mes/production-orders/" + str(main_id), 400, "MES_PRODUCTION_BOM_MISMATCH",
          bad_bom_update, tokens["production"], key("main-update-bom-mismatch"),
          "update with mismatched BOM")

    before_release_raw = stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])
    before_release_component = stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])
    production_error(main_id, "release", main["version"] + 1, tokens["production"], 409,
                     "MES_PRODUCTION_VERSION_CONFLICT", label="stale production release")
    unchanged = production_order(main_id, tokens["production"])
    equal(unchanged.get("status"), "DRAFT", "stale release keeps draft")
    equal(unchanged.get("materials"), [], "stale release writes no materials")
    equal(len(reservations_for(main_id, tokens["production"])), 0, "stale release writes no reservations")
    equal(len(ledgers_for(main_id, tokens["production"])), 0, "stale release writes no ledgers")
    equal(stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])["reserved"],
          before_release_raw["reserved"], "stale release does not reserve raw material")
    equal(stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])["reserved"],
          before_release_component["reserved"], "stale release does not reserve component")

    main_release_key = key("main-release")
    main = production_action(main_id, "release", main["version"], tokens["production"],
                             idem=main_release_key)
    equal(main.get("status"), "RELEASED", "main order released")
    materials = material_map(main)
    equal(len(main.get("materials") or []), 2, "release creates two material snapshots")
    raw_material = materials[raw["id"]]
    component_material = materials[component["id"]]
    equal(raw_material.get("lineNo"), 1, "raw material line number")
    equal(component_material.get("lineNo"), 2, "component material line number")
    equal(decimal_value(raw_material.get("requiredQty"), "raw required"), Decimal("4"),
          "raw required quantity")
    equal(decimal_value(component_material.get("requiredQty"), "component required"), Decimal("2"),
          "component required quantity")
    equal(decimal_value(raw_material.get("issuedQty"), "raw issued"), Decimal("0"),
          "raw issued quantity starts zero")
    equal(decimal_value(component_material.get("issuedQty"), "component issued"), Decimal("0"),
          "component issued quantity starts zero")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "4",
                "raw stock after release")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "2",
                "component stock after release")

    release_request = "MO-RELEASE:" + str(main_id)
    reservations = reservations_for(main_id, tokens["production"], request_id=release_request)
    equal(len(reservations), 2, "release creates two reservations")
    reservations_by_line = {row.get("ownerLineId"): row for row in reservations}
    verify_reservation(reservations_by_line[raw_material["id"]], main_id, release_request,
                       raw_material, raw["id"], warehouse1["id"], "4", "RESERVED")
    verify_reservation(reservations_by_line[component_material["id"]], main_id, release_request,
                       component_material, component["id"], warehouse1["id"], "2", "RESERVED")
    release_ledgers = ledgers_for(main_id, tokens["production"], movement_type="PRODUCTION_RESERVE")
    equal(len(release_ledgers), 2, "release creates two PRODUCTION_RESERVE ledgers")
    release_ledgers_by_line = {row.get("bizLineId"): row for row in release_ledgers}
    verify_ledger(release_ledgers_by_line[raw_material["id"]], main_id, release_request,
                  "PRODUCTION_RESERVE", raw_material, raw["id"], warehouse1["id"], "0", "4")
    verify_ledger(release_ledgers_by_line[component_material["id"]], main_id, release_request,
                  "PRODUCTION_RESERVE", component_material, component["id"], warehouse1["id"], "0", "2")

    release_replay = production_action(main_id, "release", main["version"] - 1, tokens["production"],
                                       idem=main_release_key)
    equal(release_replay.get("id"), main_id, "release replay keeps id")
    equal(release_replay.get("status"), "RELEASED", "release replay keeps status")
    equal(release_replay.get("version"), main.get("version"), "release replay keeps version")
    equal(len(reservations_for(main_id, tokens["production"])), 2,
          "release replay writes no extra reservations")
    equal(len(ledgers_for(main_id, tokens["production"], movement_type="PRODUCTION_RESERVE")), 2,
          "release replay writes no extra ledgers")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "4",
                "raw stock after release replay")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "2",
                "component stock after release replay")
    production_error(main_id, "release", main["version"] - 1, tokens["production"], 409,
                     "MES_PRODUCTION_NOT_RELEASABLE", label="new key duplicate release")
    error("POST", "/api/mes/production-orders/" + str(main_id) + "/release", 409,
          "IDEMPOTENCY_CONFLICT", {"version": 0}, tokens["production"], main_release_key,
          "same release key with different request")

    concurrent_body = dict(main_body)
    concurrent = create_production(concurrent_body, tokens["production"], "concurrent-create")
    concurrent_id = concurrent["id"]
    equal(concurrent.get("materials"), [], "concurrent draft materials empty")
    concurrent_before_raw = stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])
    concurrent_before_component = stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])

    def attempt_release(action):
        status, payload, trace_id = raw_request(
            "POST", "/api/mes/production-orders/" + str(concurrent_id) + "/release",
            {"version": 0}, tokens["production"], action)
        equal(payload.get("traceId") if isinstance(payload, dict) else None, trace_id,
              "concurrent release trace propagation")
        check(isinstance(payload, dict), "concurrent release response is not JSON" + safe(payload))
        if status == 200:
            check(payload.get("code") == "OK",
                  "concurrent release winner code=" + repr(payload.get("code")) + safe(payload))
            data = payload.get("data")
            check(isinstance(data, dict), "concurrent release winner has no data")
            equal(data.get("id"), concurrent_id, "concurrent release winner id")
            equal(data.get("status"), "RELEASED", "concurrent release winner status")
            return ("ok", data)
        if status == 409:
            check(payload.get("code") in ("MES_PRODUCTION_NOT_RELEASABLE",
                                          "MES_PRODUCTION_VERSION_CONFLICT"),
                  "concurrent release loser code=" + repr(payload.get("code")) + safe(payload))
            check(payload.get("data") is None, "concurrent release loser contains data")
            return ("conflict", payload.get("code"))
        raise Failure("concurrent release returned HTTP " + str(status) + safe(payload))

    with ThreadPoolExecutor(max_workers=2) as pool:
        concurrent_results = list(pool.map(attempt_release,
                                           (key("concurrent-release-a"), key("concurrent-release-b"))))
    winners = [value for value in concurrent_results if value[0] == "ok"]
    losers = [value for value in concurrent_results if value[0] == "conflict"]
    equal(len(winners), 1, "exactly one concurrent release succeeds")
    equal(len(losers), 1, "exactly one concurrent release conflicts")
    concurrent = winners[0][1]
    equal(concurrent.get("version"), 1, "concurrent release version")
    concurrent_materials = material_map(concurrent)
    equal(len(concurrent.get("materials") or []), 2, "concurrent release creates two material snapshots")
    concurrent_raw_material = concurrent_materials[raw["id"]]
    concurrent_component_material = concurrent_materials[component["id"]]
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "8",
                "raw stock after concurrent release")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "4",
                "component stock after concurrent release")
    concurrent_reservations = reservations_for(concurrent_id, tokens["production"])
    equal(len(concurrent_reservations), 2, "concurrent release creates only two reservations")
    equal(len(ledgers_for(concurrent_id, tokens["production"], movement_type="PRODUCTION_RESERVE")), 2,
          "concurrent release creates only two ledgers")

    cancel_request = "MO-CANCEL:" + str(concurrent_id)
    concurrent_release_request = "MO-RELEASE:" + str(concurrent_id)
    concurrent_cancel_key = key("concurrent-cancel")
    cancelled = production_action(concurrent_id, "cancel", concurrent["version"], tokens["production"],
                                  idem=concurrent_cancel_key)
    equal(cancelled.get("status"), "CANCELLED", "released order cancelled")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "4",
                "raw stock after released order cancel")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "2",
                "component stock after released order cancel")
    cancelled_reservations = reservations_for(concurrent_id, tokens["production"],
                                               request_id=concurrent_release_request)
    equal(len(cancelled_reservations), 2, "cancel keeps two released reservations")
    check(all(row.get("status") == "RELEASED" for row in cancelled_reservations),
          "cancel marks all reservations RELEASED")
    cancel_ledgers = ledgers_for(concurrent_id, tokens["production"], movement_type="PRODUCTION_RELEASE")
    equal(len(cancel_ledgers), 2, "cancel creates two PRODUCTION_RELEASE ledgers")
    cancel_ledgers_by_line = {row.get("bizLineId"): row for row in cancel_ledgers}
    verify_ledger(cancel_ledgers_by_line[concurrent_raw_material["id"]], concurrent_id,
                  cancel_request, "PRODUCTION_RELEASE", concurrent_raw_material,
                  raw["id"], warehouse1["id"], "0", "-4")
    verify_ledger(cancel_ledgers_by_line[concurrent_component_material["id"]], concurrent_id,
                  cancel_request, "PRODUCTION_RELEASE", concurrent_component_material,
                  component["id"], warehouse1["id"], "0", "-2")
    cancel_replay = production_action(concurrent_id, "cancel", concurrent["version"],
                                      tokens["production"], idem=concurrent_cancel_key)
    equal(cancel_replay.get("status"), "CANCELLED", "cancel replay keeps status")
    equal(len(ledgers_for(concurrent_id, tokens["production"], movement_type="PRODUCTION_RELEASE")), 2,
          "cancel replay writes no extra ledgers")
    production_error(concurrent_id, "cancel", concurrent["version"], tokens["production"], 409,
                     "MES_PRODUCTION_NOT_CANCELLABLE", label="new key duplicate released cancel")

    draft_cancel = create_production(dict(main_body), tokens["production"], "draft-cancel-create")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "4",
                "raw stock before draft cancel")
    draft_cancel_key = key("draft-cancel")
    draft_cancel = production_action(draft_cancel["id"], "cancel", draft_cancel["version"],
                                     tokens["production"], idem=draft_cancel_key)
    equal(draft_cancel.get("status"), "CANCELLED", "draft order cancelled")
    equal(len(reservations_for(draft_cancel["id"], tokens["production"])), 0,
          "draft cancel writes no reservations")
    equal(len(ledgers_for(draft_cancel["id"], tokens["production"])), 0,
          "draft cancel writes no ledgers")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "20", "4",
                "raw stock after draft cancel")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "10", "2",
                "component stock after draft cancel")
    draft_cancel_replay = production_action(draft_cancel["id"], "cancel", 0, tokens["production"],
                                            idem=draft_cancel_key)
    equal(draft_cancel_replay.get("status"), "CANCELLED", "draft cancel replay keeps status")
    production_error(draft_cancel["id"], "cancel", 0, tokens["production"], 409,
                     "MES_PRODUCTION_NOT_CANCELLABLE", label="new key duplicate draft cancel")

    bom1 = obsolete_bom(bom1, tokens["production"])
    bom2 = create_bom(finished["id"], 2,
                      [{"componentItemId": raw["id"], "quantity": "3"},
                       {"componentItemId": component["id"], "quantity": "2"}],
                      tokens["production"], "bom-v2")
    bom2 = activate_bom(bom2, tokens["production"])
    snapshot = production_order(main_id, tokens["production"])
    snapshot_materials = material_map(snapshot)
    equal(decimal_value(snapshot_materials[raw["id"]].get("requiredQty"), "snapshot raw required"),
          Decimal("4"), "released snapshot keeps old BOM raw quantity")
    equal(decimal_value(snapshot_materials[component["id"]].get("requiredQty"),
                        "snapshot component required"), Decimal("2"),
          "released snapshot keeps old BOM component quantity")
    equal(snapshot.get("bomVersion"), 1, "released snapshot keeps old BOM version")

    before_issue_raw = stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])
    before_issue_component = stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])
    issue_key = key("main-issue")
    main = production_action(main_id, "issue", main["version"], tokens["production"], idem=issue_key)
    equal(main.get("status"), "IN_PROGRESS", "main order in progress")
    issued_materials = material_map(main)
    equal(decimal_value(issued_materials[raw["id"]].get("issuedQty"), "issued raw"), Decimal("4"),
          "raw fully issued")
    equal(decimal_value(issued_materials[component["id"]].get("issuedQty"), "issued component"),
          Decimal("2"), "component fully issued")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "16", "0",
                "raw stock after issue")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "8", "0",
                "component stock after issue")
    equal(stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])["onHand"],
          before_issue_raw["onHand"] - 4, "issue reduces raw onHand")
    equal(stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])["onHand"],
          before_issue_component["onHand"] - 2, "issue reduces component onHand")
    issue_reservations = reservations_for(main_id, tokens["production"])
    equal(len(issue_reservations), 2, "issue keeps two reservations")
    check(all(row.get("status") == "CONSUMED" for row in issue_reservations),
          "issue marks all reservations CONSUMED")
    issue_ledgers = ledgers_for(main_id, tokens["production"], movement_type="PRODUCTION_ISSUE")
    equal(len(issue_ledgers), 2, "issue creates two PRODUCTION_ISSUE ledgers")
    issue_ledgers_by_line = {row.get("bizLineId"): row for row in issue_ledgers}
    verify_ledger(issue_ledgers_by_line[raw_material["id"]], main_id,
                  "MO-ISSUE:" + str(main_id), "PRODUCTION_ISSUE", raw_material,
                  raw["id"], warehouse1["id"], "-4", "-4")
    verify_ledger(issue_ledgers_by_line[component_material["id"]], main_id,
                  "MO-ISSUE:" + str(main_id), "PRODUCTION_ISSUE", component_material,
                  component["id"], warehouse1["id"], "-2", "-2")
    issue_replay = production_action(main_id, "issue", main["version"] - 1, tokens["production"],
                                     idem=issue_key)
    equal(issue_replay.get("status"), "IN_PROGRESS", "issue replay keeps status")
    equal(len(ledgers_for(main_id, tokens["production"], movement_type="PRODUCTION_ISSUE")), 2,
          "issue replay writes no extra ledgers")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "16", "0",
                "raw stock after issue replay")
    production_error(main_id, "issue", main["version"] - 1, tokens["production"], 409,
                     "MES_PRODUCTION_NOT_ISSUABLE", label="new key duplicate issue")
    production_error(main_id, "cancel", main["version"], tokens["production"], 409,
                     "MES_PRODUCTION_NOT_CANCELLABLE", label="cancel in-progress order")

    check_stock(finished["id"], warehouse1["id"], tokens["warehouse"], "0", "0",
                "finished good before completion", required=False)
    complete_key = key("main-complete")
    main = production_action(main_id, "complete", main["version"], tokens["production"],
                             idem=complete_key)
    equal(main.get("status"), "COMPLETED", "main order completed")
    check_stock(finished["id"], warehouse1["id"], tokens["warehouse"], "2", "0",
                "finished good after completion")
    check_stock(raw["id"], warehouse1["id"], tokens["warehouse"], "16", "0",
                "raw stock after completion")
    check_stock(component["id"], warehouse1["id"], tokens["warehouse"], "8", "0",
                "component stock after completion")
    complete_ledgers = ledgers_for(main_id, tokens["production"], movement_type="PRODUCTION_COMPLETE")
    equal(len(complete_ledgers), 1, "completion creates one PRODUCTION_COMPLETE ledger")
    complete_ledger = complete_ledgers[0]
    equal(complete_ledger.get("requestId"), "MO-COMPLETE:" + str(main_id),
          "completion requestId")
    equal(complete_ledger.get("lineNo"), 1, "completion line number")
    equal(complete_ledger.get("bizType"), "MANUFACTURING_ORDER", "completion bizType")
    equal(complete_ledger.get("bizId"), main_id, "completion bizId")
    equal(complete_ledger.get("bizLineId"), None, "completion bizLineId is null")
    equal(decimal_value(complete_ledger.get("onHandDelta"), "completion onHandDelta"),
          Decimal("2"), "completion onHandDelta")
    equal(decimal_value(complete_ledger.get("reservedDelta"), "completion reservedDelta"),
          Decimal("0"), "completion reservedDelta")
    complete_replay = production_action(main_id, "complete", main["version"] - 1,
                                        tokens["production"], idem=complete_key)
    equal(complete_replay.get("status"), "COMPLETED", "complete replay keeps status")
    check_stock(finished["id"], warehouse1["id"], tokens["warehouse"], "2", "0",
                "finished good after complete replay")
    production_error(main_id, "complete", main["version"] - 1, tokens["production"], 409,
                     "MES_PRODUCTION_NOT_COMPLETABLE", label="new key duplicate completion")
    production_error(main_id, "cancel", main["version"], tokens["production"], 409,
                     "MES_PRODUCTION_NOT_CANCELLABLE", label="cancel completed order")

    production_counts_after = record_counts()
    equal(production_record_state(production_counts_after), production_record_state(production_counts),
          "production writes no outbox or accounting records")

    insufficient_body = {"productItemId": finished["id"], "warehouseId": warehouse1["id"],
                         "plannedQty": "5", "bomId": bom2["id"]}
    insufficient = create_production(insufficient_body, tokens["production"], "insufficient-create")
    insufficient_id = insufficient["id"]
    equal(insufficient.get("bomVersion"), 2, "insufficient order uses BOM v2")
    equal(insufficient.get("materials"), [], "insufficient draft materials empty")
    insufficient_before_raw = stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"])
    insufficient_before_component = stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"])
    check(insufficient_before_raw["available"] >= Decimal("15"),
          "insufficient case leaves raw requirement 15 available")
    check(insufficient_before_component["available"] < Decimal("10"),
          "insufficient case has component requirement 10 above available stock")
    insufficient_key = key("insufficient-release")
    production_error(insufficient_id, "release", insufficient["version"], tokens["production"],
                     409, "INV_STOCK_NOT_ENOUGH", idem=insufficient_key,
                     label="insufficient component release")
    insufficient_after = production_order(insufficient_id, tokens["production"])
    equal(insufficient_after.get("status"), "DRAFT", "failed release keeps draft")
    equal(insufficient_after.get("version"), insufficient["version"],
          "failed release keeps version")
    equal(insufficient_after.get("materials"), [], "failed release rolls back materials")
    equal(len(reservations_for(insufficient_id, tokens["production"])), 0,
          "failed release rolls back reservations")
    equal(len(ledgers_for(insufficient_id, tokens["production"])), 0,
          "failed release rolls back ledgers")
    equal(stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"]),
          insufficient_before_raw, "failed release rolls back raw stock")
    equal(stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"]),
          insufficient_before_component, "failed release rolls back component stock")
    production_error(insufficient_id, "release", insufficient["version"], tokens["production"],
                     409, "INV_STOCK_NOT_ENOUGH", idem=insufficient_key,
                     label="same key retry after insufficient release")
    equal(production_order(insufficient_id, tokens["production"]).get("status"), "DRAFT",
          "insufficient retry keeps draft")
    equal(len(reservations_for(insufficient_id, tokens["production"])), 0,
          "insufficient retry writes no reservations")
    equal(len(ledgers_for(insufficient_id, tokens["production"])), 0,
          "insufficient retry writes no ledgers")
    equal(stock_snapshot(raw["id"], warehouse1["id"], tokens["warehouse"]),
          insufficient_before_raw, "insufficient retry keeps raw stock")
    equal(stock_snapshot(component["id"], warehouse1["id"], tokens["warehouse"]),
          insufficient_before_component, "insufficient retry keeps component stock")
    equal(production_record_state(record_counts()), production_record_state(production_counts_after),
          "failed production release writes no outbox or accounting records")

    drafts = production_orders(tokens["production"],
                               {"status": "DRAFT", "productItemId": finished["id"],
                                "page": 1, "size": 100, "sort": "createdAt,asc"},
                               "filter draft production orders")
    check(all(row.get("status") == "DRAFT" for row in drafts["content"]),
          "status filter returns only drafts")
    check(all(row.get("productItemId") == finished["id"] for row in drafts["content"]),
          "product filter returns only the production product")
    check(insufficient_id in [row.get("id") for row in drafts["content"]],
          "status and product filter include the insufficient draft")
    completed = production_orders(tokens["production"],
                                  {"status": "COMPLETED", "productItemId": finished["id"],
                                   "page": 1, "size": 100, "sort": "createdAt,asc"},
                                  "filter completed production orders")
    check(all(row.get("status") == "COMPLETED" for row in completed["content"]),
          "completed filter returns only completed orders")
    check(main_id in [row.get("id") for row in completed["content"]],
          "completed filter includes the main order")
    by_warehouse = production_orders(tokens["production"],
                                     {"warehouseId": warehouse1["id"], "page": 1, "size": 100,
                                      "sort": "createdAt,asc"},
                                     "filter production orders by warehouse")
    check(all(row.get("warehouseId") == warehouse1["id"] for row in by_warehouse["content"]),
          "warehouse filter returns only WH-001 orders")
    by_keyword = production_orders(tokens["production"],
                                   {"keyword": main["orderNo"], "page": 1, "size": 100,
                                    "sort": "createdAt,asc"},
                                   "filter production orders by order number")
    equal([row.get("id") for row in by_keyword["content"]], [main_id],
          "keyword filter finds exactly the main order")
    by_planned = production_orders(tokens["production"],
                                   {"page": 1, "size": 100, "sort": "plannedQty,desc"},
                                   "sort production orders by plannedQty")
    planned_values = [decimal_value(row.get("plannedQty"), "plannedQty sort")
                      for row in by_planned["content"]]
    equal(planned_values, sorted(planned_values, reverse=True),
          "sort=plannedQty,desc is ordered")
    by_order_no = production_orders(tokens["production"],
                                     {"page": 1, "size": 100, "sort": "orderNo,asc"},
                                     "sort production orders by orderNo")
    order_numbers = [row.get("orderNo") for row in by_order_no["content"]]
    equal(order_numbers, sorted(order_numbers), "sort=orderNo,asc is ordered")
    first_page = production_orders(tokens["production"],
                                   {"page": 1, "size": 1, "sort": "orderNo,asc"},
                                   "first production page")
    second_page = production_orders(tokens["production"],
                                    {"page": 2, "size": 1, "sort": "orderNo,asc"},
                                    "second production page")
    equal(first_page.get("page"), 1, "first page metadata")
    equal(first_page.get("size"), 1, "first page size metadata")
    equal(len(first_page["content"]), 1, "first page content length")
    equal(len(second_page["content"]), 1, "second page content length")
    check(first_page.get("total") >= 2, "production pagination total")
    check(first_page["content"][0].get("id") != second_page["content"][0].get("id"),
          "production pagination returns different orders")
    for query, label in (("sort=id,asc", "invalid production sort"),
                         ("status=DONE", "invalid production status"),
                         ("size=101", "production page size above maximum"),
                         ("size=0", "production page size zero"),
                         ("page=0", "production page zero")):
        error("GET", "/api/mes/production-orders?" + query, 400, "COMMON_VALIDATION_FAILED",
              token=tokens["production"], label=label)

    post_production, _ = assert_dashboard_matches_sql("dashboard after production", tokens["finance"])
    equal(decimal_value(post_production.get("salesAmount"), "salesAmount after production"),
          decimal_value(pre_purchase.get("salesAmount"), "salesAmount before purchase"),
          "production must not change salesAmount")
    equal(decimal_value(post_production.get("receivableBalance"), "receivableBalance after production"),
          decimal_value(pre_purchase.get("receivableBalance"), "receivableBalance before purchase"),
          "production must not change receivableBalance")
    equal(decimal_value(post_production.get("purchaseAmount"), "purchaseAmount after production"),
          decimal_value(post_purchase.get("purchaseAmount"), "purchaseAmount after purchase"),
          "production must not change purchaseAmount")
    equal(decimal_value(post_production.get("payableBalance"), "payableBalance after production"),
          decimal_value(post_purchase.get("payableBalance"), "payableBalance after purchase"),
          "production must not change payableBalance")
    inventory_api, inventory_sql_values = assert_inventory_summary_matches_sql(
        "inventory summary after production", tokens["finance"])
    equal(decimal_value(inventory_api.get("onHandQty"), "inventory summary onHand"),
          inventory_sql_values["onHand"], "inventory summary matches SQL onHand")
    equal(decimal_value(inventory_api.get("reservedQty"), "inventory summary reserved"),
          inventory_sql_values["reserved"], "inventory summary matches SQL reserved")
    error("GET", "/api/inventory/stocks?page=1&size=1", 403, "AUTH_FORBIDDEN",
          token=tokens["finance"], label="finance still cannot list raw stock rows")

    summary = ("assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
               + " suffix=" + SUFFIX + " purchaseOrder=" + str(purchase["id"])
               + " productionOrder=" + str(main_id)
               + " releasedCancelOrder=" + str(concurrent_id)
               + " insufficientOrder=" + str(insufficient_id)
               + " dashboard=matched inventorySummary=matched")
    print("[smoke-p5] " + summary)
    if os.environ.get("SMOKE_P5_SUMMARY"):
        descriptor = os.open(os.environ["SMOKE_P5_SUMMARY"],
                             os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            handle.write(summary + "\n")
        os.chmod(os.environ["SMOKE_P5_SUMMARY"], 0o600)


try:
    run()
except Failure as ex:
    print("[smoke-p5] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " " + str(ex) + last_request(), file=sys.stderr)
    raise SystemExit(1)
except Exception as ex:
    print("[smoke-p5] ERROR assertions=" + str(ASSERTIONS) + " requests=" + str(REQUESTS)
          + " unexpected " + type(ex).__name__ + ": " + str(ex)[:300] + last_request(),
          file=sys.stderr)
    raise SystemExit(1)
PY_P5
