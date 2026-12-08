# MotoERP 演示与运维手册

- 文档状态：P6-04 交付稿；2026-12-08 根 `smoke.sh` 全量回归通过，P6-06 完成，最终 P6 出口已验收。
- 适用环境：`/home/moto/work/motoErp` 源码目录、已准备好的 MotoERP 演示 VM（Ubuntu 24.04、4 vCPU、约 10 GiB 内存、120 GiB 虚拟盘）。
- 本文不替代 `01-requirements.md`、`02-architecture.md`、`03-data-api-consistency.md` 和 `04-deployment-and-security.md`；状态机、事件契约和安全边界以这些文档为准。
- `scripts/p6-smoke.sh`、`p6-reference-smoke.sh`、`p6-recovery-smoke.sh`、`p6-state-check.sh`、`p6-log-check.sh`、`p6-sentinel-smoke.sh` 和 `p6-integrity-smoke.sh` 均已存在，根 `scripts/smoke.sh` 已串联 P6。本文只列出真实存在的脚本和参数，不把规划中的文件写成已交付。

## 0. 本文的验证状态

本文记录 2026-12-08 完成的 P6-06 全量回归。根 `./scripts/smoke.sh` 退出码 0（任务 `bash-dt6mp7a1`），P2～P6 均为本次执行；P6 由根脚本嵌套调用，恢复和 Sentinel 使用 `P6_RESTART_SERVICES=0`，不是另一次独立冷重建。

- **P2～P5**：P2 完成 181 个真实请求（accounts=6、masterdata=6、bom_creates=9、forbidden=4、logout=1、concurrent_bom_pairs=3、concurrent_idempotency=ok）；P3 完成 549 项断言（direct_orders_created=6、contacts=3、opportunities=4、followups=1），AC-03 真实 Seata AT 回滚通过，ac03_order=12、ac03_xid=present、fixed_trace=`82e3daea9cfd989cdd336c2a7e257176`；P4 完成 101 个真实请求、415 项断言（salesOrder=14、purchaseOrder=5、accountingRecovery=passed、replayConflictDlq=passed、failureRetry=passed）；P5 完成 150 个真实请求、1098 项断言（purchaseOrder=7、productionOrder=5、releasedCancelOrder=6、insufficientOrder=8、dashboard=matched、inventorySummary=matched），AC-06 通过。
- **P6**：摘要为 `integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services`。163 项完整性检查 0 异常，覆盖 5 个业务 Schema、41 张要求业务表；非法逻辑引用 20 请求、168 断言，七类负例均按预期失败且无相关业务行落库，临时 `P6REF` 产品恢复为 `COMPONENT`、BOM 保持 `ACTIVE`；六服务停启 77 请求、234 断言，Gateway 停止时明确为 Nginx 上游错误；Sentinel 41 请求、180 断言，动态 Nacos 延迟 4.186 秒生效，slowCalls=7、rateLimited=15，详情窗口 `{200:5,429:15}`，熔断、写命令真实失败、窗口后恢复和规则恢复均通过；终态探针 5 请求、23 断言；两次严格日志检查均为 `passwordAssignments=0 knownSecretHits=0 datasourceConfigLines=0`；RocketMQ 真实 CLI 收发和 Proxy 检查通过。
- **构建与重置（此前已验收，本次未重新单独执行）**：此前已验收的 `ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 退出码 0，Maven `BUILD SUCCESS`、无测试源码；宿主和镜像前端 `npm run build` 均成功（1775 模块）。真实 reset 的 dry-run 和确认重建通过：五业务 Schema、Seata 暂停/恢复、六服务健康、Flyway、init seed 和 163 项核对通过；`erp_nacos`/`erp_seata` 表数量和 9 个命名卷未变。重置后 6 账号、57 权限、130 条角色权限关系、1 客户、1 供应商、3 产品、2 仓库、1 生效 BOM、6 库存、6 期初流水，订单/财务/预占为 0。
- **UI 与视觉（此前已验收，本次未重新单独执行）**：Chrome 157 的 `p6ui-20261208072744` 为 79 PASS、0 SKIP、0 FAIL，角色分布 admin 29、sales 14、purchase 7、production 9、warehouse 11、finance 8；208 个 API 请求为 194×200、9×201、2×202、1×401、1×409、1×429，无 5xx，三个双击各只有 1 个 POST；无未处理 pageerror/console error，请求均同源 `/api`。`visual-20261208074009` 只读复核学习页、生产完成、应收结清和客户 429，32 个 API 请求为 31×200 加 1 个预期 429，无其他错误，429 后恢复；中文可读，CJK 字体仅在 `/tmp` 修正，未改系统或应用，临时报告、截图和字体配置已在验收后清理，不是仓库交付物。
- **基础设施与资源**：双入口、Gateway 路由、CORS、Nacos 7 YAML + 2 Sentinel JSON、六服务注册、MySQL 9.7.4 七 Schema、无物理外键、最小权限、回滚式 DML、注销 PTTL、Redis 故障关闭、JWT/BCrypt/PEM 日志检查、私钥仅 System、Seata/Sentinel 控制台和端口收敛均通过；16 容器 healthy。验收后快照（不是容量保证）：16 容器 running/healthy、`OOMKilled=false`；本次启动以来 `journalctl -k -b` 的 OOM 关键词无输出；`free -h` 为 9.7 GiB 总内存、5.9 GiB used、3.8 GiB available，Swap 4.0 GiB/used 411 MiB；`df -h /` 为 115G、已用 71G、可用 40G、65%。
- **边界**：仓库没有单元测试源码；合法验收历史和不物理删除约束保留；普通冒烟不自动执行 `reset-demo.sh`；这是单节点学习/面试演示，无高可用、集群或异地容灾。P6 完成不等于生产级 ERP。

## 1. 项目定位、服务边界与一致性取舍

### 1.1 学习与面试定位

MotoERP 是一个轻量 ERP 学习项目，不是生产级 ERP。它的价值不在“功能比 Odoo 多”，而在于把以下事情真实跑通并可重复演示：

- Spring Cloud Alibaba 服务注册、配置、网关、Feign、Sentinel 的真实部署和排错。
- Seata AT 在跨服务短事务中的真实提交与回滚，而不是 Mock。
- RocketMQ + 本地 Outbox/Inbox 的最终一致性、重复消费、重试和 DLQ。
- Vue 管理界面、六类角色权限、演示数据、重置脚本和故障注入。
- 在资源有限的单台 VM 上解释清楚每个取舍的代价。

首版限定单公司、单租户、人民币单币种；不支持退货、部分出入库、多级 BOM、总账、成本核算、中间件集群或 Kubernetes。

### 1.2 六个应用服务

| 应用服务 | 容器端口 | 自有 Schema | 主要职责 |
| --- | ---: | --- | --- |
| `erp-gateway` | 8080 | 无 | 路由、JWT 初验、Redis 注销检查、CORS、网关限流 |
| `erp-system` | 8081 | `erp_system` | 登录、注销、当前用户、JWT 签发、用户/角色/权限/菜单 |
| `erp-crm-sales` | 8082 | `erp_sales` | 客户、联系人、商机、跟进、销售订单、发货指令、发货结果处理 |
| `erp-purchase` | 8083 | `erp_purchase` | 供应商、采购订单、审批、收货指令、收货结果处理 |
| `erp-inventory-mes` | 8084 | `erp_inventory` | 产品、仓库、库存、预占、流水、单层 BOM、生产订单 |
| `erp-accounting` | 8085 | `erp_accounting` | 应收应付、分次收付款、核销、会计看板汇总 |

`erp-frontend` 是独立的 Vue 工程，不是 Maven 模块。完整栈共 16 个容器：上述 6 个应用、前端 Nginx，以及 MySQL、Redis、Nacos、Seata TC、Seata Console、RocketMQ NameServer、RocketMQ Broker、RocketMQ Proxy、Sentinel Dashboard。浏览器只访问前端同源 `/api`，由 Nginx 转发到 Gateway；业务服务 8081～8085 不向 VM 外部发布。

### 1.3 为什么短链用 Seata AT、长链用 Outbox + Inbox

销售确认和已确认订单取消是“短、必须立即一致”的操作：订单状态和库存预占必须在一次请求内同时成功或同时失败。因此：

- Sales 开启 Seata AT 全局事务。
- 通过 OpenFeign 调 Inventory 做整单预占/释放，透传 JWT、`traceparent` 和 Seata XID。
- 任一行库存不足或校验失败，整单全局回滚。
- 这条链路**不写 Outbox、不发消息**，避免 AT 分支先提交、消息先被下游看到、随后全局回滚的“提前投递”问题。

发货、收货、财务入账是“长、允许延迟、必须可恢复”的流程：销售只负责创建发货指令并进入 `SHIPPING`，库存服务异步执行出库，会计服务再根据完成事件入账。因此：

- 业务数据、Outbox 行、完整事件信封在同一个本地事务提交。
- 中继用持久化的 `eventId`、`traceId`、`traceparent` 和 `messageKey` 投递。
- 消费者在本地事务中写 Inbox 和业务效果；重复事件靠 `(consumer_name, event_id)` 和业务唯一约束防重。
- 系统异常回滚并由 MQ 重试，超过次数进入原消费组 DLQ；业务失败只回滚库存保存点并发布失败结果。
- 保证的是“可恢复的最终一致”，不是端到端恰好一次。

固定 Topic 和消费组：

| Topic | 生产者 | 消费者与固定消费组 | 事件 |
| --- | --- | --- | --- |
| `erp-sales-shipment-requested` | Sales | Inventory：`erp-inventory-sales-shipment` | `SalesShipmentRequestedV1` |
| `erp-purchase-receipt-requested` | Purchase | Inventory：`erp-inventory-purchase-receipt` | `PurchaseReceiptRequestedV1` |
| `erp-sales-shipment-completed` | Inventory | Sales：`erp-crm-sales-shipment-completed`；Accounting：`erp-accounting-sales-shipment-completed` | `SalesShipmentCompletedV1` |
| `erp-sales-shipment-failed` | Inventory | Sales：`erp-crm-sales-shipment-failed` | `SalesShipmentFailedV1` |
| `erp-purchase-receipt-completed` | Inventory | Purchase：`erp-purchase-receipt-completed-purchase`；Accounting：`erp-accounting-purchase-receipt-completed` | `PurchaseReceiptCompletedV1` |
| `erp-purchase-receipt-failed` | Inventory | Purchase：`erp-purchase-receipt-failed-purchase` | `PurchaseReceiptFailedV1` |

同一完成 Topic 的不同服务使用不同消费组，各自收到一份消息。消费组名称固定，不能启动时随机生成。

生产领料和完工在同一服务、同一 Schema 内，只需要一个本地事务，不引入 Seata 或 RocketMQ。

### 1.4 逻辑外键与数据所有权

- 5 个业务 Schema 加 `erp_nacos`、`erp_seata`，共 7 个 Schema。
- 每个服务只访问自己的 Schema，禁止跨 Schema Join、共享实体或直接写其他服务数据。
- 项目自建表的所有关系都使用**逻辑外键**，不创建数据库 `FOREIGN KEY`，同 Schema 关系也不例外。
- 主键、非空、唯一、CHECK 和显式索引仍保留；引用目标存在性、类型、归属和状态由服务在自己的事务中校验。
- 主数据只停用不物理删除，保证历史单据仍可追溯。
- 跨服务只保存 ID 和必要快照；看板通过各服务 API 组合，不跨 Schema Join。
- P6 的只读完整性脚本专门检查孤儿引用、跨行归属不一致和关键数量/金额不变量，但只报告，不自动补删。

面试时要主动说明：逻辑外键把完整性责任从数据库移到了服务事务，代价是直接 SQL 写入可以绕过校验；所以数据库账号仍要按 Schema 最小授权，并靠只读核对发现异常。

### 1.5 不计算利润和成本

首版没有成本核算、总账、凭证和库存估值，因此：

- 看板的“销售金额/采购金额”是**实际完成出库/入库后生成的应收/应付原始金额**，不是订单签订金额、现金收入或利润。
- “应收/应付余额”是 `original_amount - settled_amount`，未核销余额包含 `OPEN` 和 `PARTIALLY_SETTLED`。
- 库存看板是不同产品在手量、预占量和可用量的**算术合计**，不是金额，也不是库存估值。
- 生产完工只增加产成品在手量，不生成会计凭证，不计算材料成本或人工成本。

这是明确的范围限制，不是遗漏。生产环境要做成本，需要成本中心、计价方法、凭证和期末结转，属于另一个量级的设计。

### 1.6 关键取舍和限制

| 取舍 | 原因 | 面试时必须说明的限制 |
| --- | --- | --- |
| 6 个微服务而不是模块化单体 | 为了真实练习部署、跨服务事务和故障 | 运维成本明显更高；单体对这个小 ERP 本身更简单 |
| 单 MySQL 实例、每服务独立 Schema | 降低内存占用，仍能演示数据所有权和 AT 跨库分支 | 不是物理故障隔离；实例宕机影响全部服务 |
| 只有销售预占/释放使用 AT | 短操作、要求立即一致，适合教学 | 不把所有调用包成全局事务；长流程用事件 |
| 自管 Outbox/Inbox | 解决业务提交与消息发送的原子性 | 不宣称 MQ 恰好一次；依赖消费者幂等和人工处理冲突 |
| RocketMQ 单 Broker、无 ACL | 降低演示环境的部署和认证复杂度 | 只靠 Compose 内网隔离；生产要集群、ACL、TLS 和监控 |
| 单节点中间件、单实例应用 | 4 vCPU/10 GiB 的演示 VM 能跑起来 | 没有 HA、没有集群、没有异地容灾 |
| HTTP + 内网地址 | 受控演示网络，降低证书和域名复杂度 | 不是公网生产方案；生产要 TLS、域名、WAF、密钥托管 |
| 首版无刷新令牌、无密钥轮换 | 控制安全实现范围 | 已签发令牌在过期前仍有效；生产要重新设计 |

## 2. 环境、入口与启动

### 2.1 VM 基线

- Ubuntu 24.04.x，x86-64，4 vCPU，VMware 配置 10 GiB 内存，4 GiB Swap，120 GiB 虚拟盘。
- 局域网地址 `192.168.1.20/24`，WireGuard 地址 `10.13.13.5/32`。
- 时间使用 UTC，NTP 正常。
- JDK 25、Maven Wrapper、Docker 29.x、Docker Compose v2.40.x、Node.js 26.x。
- 根文件系统剩余空间低于 5 GiB 时 `scripts/preflight.sh` 会拒绝全量部署。

这不是“任意笔记本一键启动”的通用方案：启动脚本会检查两个固定地址、NTP、端口、镜像摘要、命名卷、密钥和磁盘。地址或资源变化后，必须重新执行启动和验收，不能只改文档。

### 2.2 外部入口与 SSH 隧道

| 入口 | 地址 | 访问方式 |
| --- | --- | --- |
| 前端 | `http://192.168.1.20:5173`、`http://10.13.13.5:5173` | 浏览器直接访问 |
| Gateway | `http://192.168.1.20:8080`、`http://10.13.13.5:8080` | API 调试、健康检查 |
| Nacos Console | 本机 `http://127.0.0.1:8848` | SSH 隧道 |
| Seata Console | 本机 `http://127.0.0.1:7091` | SSH 隧道 |
| Sentinel Dashboard | 本机 `http://127.0.0.1:8858` | SSH 隧道 |

一次建立全部隧道：

```bash
ssh -N -o ExitOnForwardFailure=yes \
  -L 8848:127.0.0.1:8848 \
  -L 7091:127.0.0.1:7091 \
  -L 8858:127.0.0.1:8858 \
  <vm-user>@192.168.1.20
```

使用 WireGuard 地址时，把目标主机改为 `10.13.13.5`。控制台只绑定 VM 回环地址，不能通过两个外部地址直接打开。

注意 Nacos 3.x 的端口映射：宿主机 `127.0.0.1:8848` 映射的是容器内 Console 8080，不是 Nacos Server 的内部 8848。Seata Console 7091 与 Seata TC 8091 也是不同容器、不同端口。

为简洁，下文用 `dc` 表示完整的 Compose 前缀。它只是当前 shell 的便利函数，不是仓库脚本；新开终端需要重新定义：

```bash
dc() {
  docker compose --env-file deploy/compose/.env -p moto-erp \
    -f deploy/compose/docker-compose.yml "$@"
}
```

### 2.3 本地 `.env`、密钥和密码

首次准备：

```bash
cd /home/moto/work/motoErp
cp deploy/compose/.env.example deploy/compose/.env
```

然后用编辑器把所有 `replace-with*` 占位符替换为本地随机值。不要在终端用 `cat`、`echo` 或日志打印真实值，不要提交 `.env`。

`.env` 中的变量名（只列名称，不复制任何真实值）：

- MySQL：`MYSQL_ROOT_PASSWORD`、`MYSQL_SYSTEM_PASSWORD`、`MYSQL_SALES_PASSWORD`、`MYSQL_PURCHASE_PASSWORD`、`MYSQL_INVENTORY_PASSWORD`、`MYSQL_ACCOUNTING_PASSWORD`、`MYSQL_NACOS_PASSWORD`、`MYSQL_SEATA_PASSWORD`
- Redis：`REDIS_PASSWORD`
- Nacos：`NACOS_AUTH_TOKEN`、`NACOS_AUTH_IDENTITY_KEY`、`NACOS_AUTH_IDENTITY_VALUE`、`NACOS_ADMIN_USERNAME`、`NACOS_ADMIN_PASSWORD`
- Seata Console：`SEATA_CONSOLE_USERNAME`、`SEATA_CONSOLE_PASSWORD`、`SEATA_CONSOLE_SECRET`
- 前端与演示开关：`ERP_FRONTEND_ORIGINS`、`ERP_DEMO_ENABLED`、`ERP_DEMO_OPENING_STOCK_ENABLED`
- Sentinel Dashboard：`SENTINEL_DASHBOARD_USERNAME`、`SENTINEL_DASHBOARD_PASSWORD`
- 六个演示账号：`ERP_DEMO_ADMIN_PASSWORD`、`ERP_DEMO_SALES_PASSWORD`、`ERP_DEMO_PURCHASE_PASSWORD`、`ERP_DEMO_WAREHOUSE_PASSWORD`、`ERP_DEMO_PRODUCTION_PASSWORD`、`ERP_DEMO_FINANCE_PASSWORD`
- JWT 与 System 运行用户：`ERP_JWT_TTL_MINUTES`、`ERP_SYSTEM_UID`、`ERP_SYSTEM_GID`

密钥由 `scripts/prepare-security.sh` 处理：

```bash
./scripts/prepare-security.sh
```

规则：

- 只在私钥和公钥**同时不存在**时生成 3072 位 RSA 密钥对。
- 私钥 `deploy/security/keys/erp-jwt-private.pem` 权限 600，只读挂载给 `erp-system`。
- 公钥 `deploy/security/keys/erp-jwt-public.pem` 权限 644，挂载给 Gateway 和其他业务服务。
- 只有一个文件、密钥无效或公私钥不匹配时停止，不自动删除或重建。
- `deploy/security/keys/` 和 `.env` 都被 Git 忽略。

`scripts/start.sh` 会自动调用 `prepare-security.sh`，不需要在标准启动前单独执行；排错时可以单独运行。

### 2.4 从源码和本地配置启动

后端全量构建（仓库没有测试源码，Maven 的 “No tests to run” 不等于单元测试通过）：

```bash
cd /home/moto/work/motoErp
./mvnw -B clean verify
```

前端标准生产构建：

```bash
cd erp-frontend
npm ci
npm run build
```

标准启动：

```bash
cd /home/moto/work/motoErp
./scripts/start.sh
```

默认 `ERP_MAVEN_MODE=package`，即 `./mvnw -B -DskipTests package`。需要干净验证时：

```bash
ERP_MAVEN_MODE=clean-verify ./scripts/start.sh
```

`ERP_MAVEN_MODE` 只接受 `package`、`verify`、`clean-verify`。

`scripts/start.sh` 的顺序：

1. 检查 `.env`、Compose 文件、JDK 25、必需脚本和 `flock`。
2. 执行 `scripts/prepare-security.sh`。
3. 执行 `scripts/preflight.sh`。
4. Maven 构建 7 个模块并检查每个模块产出 jar。
5. 构建 Compose 镜像；BuildKit 不可用时回退旧构建器。
6. `scripts/start-infrastructure.sh` 启动 MySQL、Redis、Nacos、Seata，验证持久化、Schema、最小权限账号和 Nacos 配置。
7. 启动 RocketMQ 三个组件和 Sentinel，等待健康。
8. 按 gateway、system、crm-sales、purchase、inventory-mes、accounting、frontend 顺序逐个启动并等待健康。
9. 检查 5173/8080 同时绑定 `192.168.1.20` 和 `10.13.13.5`。
10. 执行 `scripts/init-demo.sh` 初始化固定演示数据。
11. 输出容器状态和后续命令提示。

首次启动可能持续较久，取决于 Maven 依赖、镜像构建和 JVM 冷启动。失败时脚本会指出具体组件和日志命令，不要跳过失败组件继续宣称启动成功。

AC-08 要求的可重复交付路径就是：准备 `.env` 和密钥 → 构建 → `./scripts/start.sh` → `./scripts/init-demo.sh` → 演示 → `./scripts/reset-demo.sh` → 只读核对。每一步的真实输出都应保留，而不是只记录“已成功”。

只初始化演示数据（栈已经在运行）：

```bash
./scripts/init-demo.sh
```

该脚本通过管理员认证 API 调用 Gateway，先按编码查询，再用固定幂等键创建；重复执行不会产生重复客户、供应商、产品、仓库或 BOM，也不会重复增加期初库存。它不会自动创建销售订单、采购订单、生产订单、预占、财务单据或业务事件。

### 2.5 停止与重启

正常停止并保留命名卷：

```bash
./scripts/stop.sh
```

`stop.sh` 只停止 Compose 项目 `moto-erp` 的容器，保留 `moto-erp-mysql-data`、`moto-erp-redis-data`、RocketMQ、Seata、Sentinel 等命名卷；不触碰本机旧的非项目 `mysql` 容器和卷。再次启动使用 `./scripts/start.sh`，数据保留，固定演示数据初始化是幂等的。

单个业务服务或 Gateway 的停启使用 `docker compose ... stop/up -d --no-deps`。业务服务停止时，经 Gateway 的请求返回 503 统一错误；Gateway 自身停止时，前端 Nginx 返回 502/503/504，不是 Gateway 返回 503。Nginx 使用 Docker DNS 在请求时解析 Gateway，Gateway 容器重建并更换 IP 后无需 reload，同源 `/api` 前缀不变。

VM 关机或快照前先执行 `./scripts/stop.sh`，避免 MySQL、Seata、RocketMQ 在写入过程中被强制断电。

### 2.6 现有验收脚本清单

| 脚本 | 作用 | 是否会写数据或停启服务 |
| --- | --- | --- |
| `scripts/smoke.sh` | 全量基础设施与业务冒烟，要求 16 个容器运行，内部调用 `p4-smoke.sh`、`p5-smoke.sh`、`rocketmq-smoke.sh`、`sentinel-smoke.sh`，并串联 `p6-state-check.sh`、`p6-log-check.sh` 和 `p6-smoke.sh` | 会写 `SMOKE-`/`UI-` 验收数据；会停启服务、暂停 MySQL；不是只读 |
| `scripts/p4-smoke.sh` | AC-02/04/05、会计停启、重放、DLQ 重驱、失败重试、迟到结果、并发核销 | 会写 `P4-` 关联历史，停止并恢复 Accounting，暂停/恢复 MySQL；只能在演示 VM 执行 |
| `scripts/p5-smoke.sh` | 生产订单、BOM 快照、下达/取消/领料/完工、库存回滚、看板对账、分页筛选 | 会写生产与库存历史数据；不物理删除 |
| `scripts/p6-smoke.sh` | P6 组合入口：只读完整性 → 非法逻辑引用负例 → 六服务停启恢复 → Sentinel 限流/熔断 → Nginx 恢复 → 日志脱敏 → Nacos 规则状态 → 终态探针 | 会创建临时 `P6REF` 产品和 BOM、停启六个应用服务、临时修改并恢复 `erp-crm-sales.yaml`、发送突发请求；不执行重置 |
| `scripts/p6-reference-smoke.sh` | 真实认证 API 的非法逻辑引用负例：采购不存在供应商/仓库/产品、生产原材料类型产品、联系人客户不存在、应收/应付结算目标不存在；断言错误码、`traceId` 和相关表行数不变 | 会创建临时 `COMPONENT` 产品和 `ACTIVE` BOM，并临时改类型后恢复；保留合法历史，不物理删除 |
| `scripts/p6-recovery-smoke.sh` | 依次停启 `erp-system`、`erp-crm-sales`、`erp-purchase`、`erp-inventory-mes`、`erp-accounting`、`erp-gateway`，断言 503 和 Nginx 上游错误 | 会真实停启六个服务；失败时在 `finally` 尝试恢复 |
| `scripts/p6-sentinel-smoke.sh` | AC-07：Nacos 动态慢查询、慢调用熔断、网关限流、写命令无假成功 | 独立运行默认重建 Gateway 和 Sales；临时修改并恢复 `erp-crm-sales.yaml`；提交 20 个详情请求（最多 8 个并发） |
| `scripts/p6-state-check.sh` | 读回两份规则 JSON 和 `erp-crm-sales.yaml`，断言资源、阈值和 `slow-query-delay-ms: 0` | 只读 Nacos 和仓库文件，不写业务数据 |
| `scripts/p6-log-check.sh` | 默认严格扫描 6 个应用、Nacos、Sentinel（8 个服务）保留日志中的密码赋值、已知秘密和 datasource INFO 配置；根 smoke 另查全体 Compose 日志 | 只读日志；发现旧泄漏直接失败 |
| `scripts/p6-integrity-smoke.sh` | 163 项只读完整性核对 | 只读；不修复、不删除 |
| `scripts/reset-demo.sh` | 重建五个业务 Schema 并重新迁移、播种、核对 | 会停启六个应用、暂停 Seata、删除业务 Schema；需确认短语 |
| `scripts/rocketmq-smoke.sh` | RocketMQ 真实 CLI 发送/消费、Proxy 检查 | 会向 MQ 写测试消息 |
| `scripts/sentinel-smoke.sh` | Dashboard 登录、默认密码拒绝、6 个应用可见、仅回环发布 | 只读检查为主 |
| `scripts/rocketmq-event-tool.sh` | 受控重投 Outbox 事件、从 DLQ 重驱原消息 | 会向 MQ 重新发送事件；只能在 VM 仓库根目录使用 |
| `scripts/preflight.sh` | 主机、地址、磁盘、镜像、密钥、端口及 Compose 日志/资源/健康检查 | 只读检查 |
| `scripts/prepare-security.sh` | 生成/校验 RSA 密钥、补齐缺失演示密码变量 | 会写本地密钥和 `.env` 缺失项 |
| `scripts/start-infrastructure.sh` | 启动 MySQL/Redis/Nacos/Seata 并验证持久化、Schema、账号和 Nacos 配置 | 会重启 MySQL/Nacos 验证持久化 |

`scripts/smoke.sh` 已串联 P6：它在 Nacos 检查后调用 `p6-state-check.sh`，在日志脱敏检查处调用 `p6-log-check.sh`，并在 Sentinel 基础检查后执行 `p6-smoke.sh`，最后复核 16 个容器健康。`p6-smoke.sh` 的顺序是：

1. `p6-integrity-smoke.sh` 只读核对。
2. `p6-reference-smoke.sh` 非法逻辑引用负例；它排在完整性之后、恢复之前，根 smoke 写出的 P6 摘要包含 `reference=pass`。
3. `p6-recovery-smoke.sh` 真实停启六个服务；这一步已经重启过 Gateway 和 Sales。
4. `p6-sentinel-smoke.sh`，由组合脚本设置 `P6_RESTART_SERVICES=0`，复用上一步的真实重启结果，再验证动态配置、熔断和限流。
5. 通过 Nginx `/api/health` 确认 Gateway 上游恢复。
6. `p6-log-check.sh`、`p6-state-check.sh` 和终态探针（快速客户列表/详情查询、traceId 和 Gateway 日志）。

因此普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关。需要重置时必须单独、显式执行。

执行边界汇总：

- `smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh`、`p6-smoke.sh`、`p6-reference-smoke.sh`、`p6-recovery-smoke.sh`、`p6-sentinel-smoke.sh` 会写入验收历史数据或停启服务；它们不是只读测试，只能在演示 VM 执行，且彼此不能并发。
- `p6-sentinel-smoke.sh` 独立运行默认重建 Gateway/Sales、临时修改并在 `finally` 恢复 Sales 配置、发送突发请求；执行期间不要并发做其他验收。
- `reset-demo.sh` 会删除并重建五个业务 Schema，但保留中间件 Schema、9 个命名卷、Redis、RocketMQ 和前端容器；它不构建镜像，并与 `start.sh` 共用启动锁。
- `p6-integrity-smoke.sh` 和 `p6-state-check.sh` 是只读核对；`p6-log-check.sh` 只读日志但会因历史泄漏失败。三者都不修复数据。

## 3. 演示数据与正常业务闭环

### 3.1 六个角色和账号来源

`erp-system` 的 `DemoAccountInitializer` 创建六个固定账号和六类固定角色：

| 登录名 | 角色 | 典型职责 |
| --- | --- | --- |
| `admin` | ADMIN | 用户、角色、权限、全部业务、演示故障开关 |
| `sales` | SALES | 客户、联系人、商机、跟进、销售订单；查看产品和库存 |
| `purchase` | PURCHASE | 供应商、采购订单；查看产品和库存 |
| `warehouse` | WAREHOUSE | 产品、仓库、库存、流水、预占查询；创建销售发货/采购收货指令 |
| `production` | PRODUCTION | BOM、生产订单、下达、领料、完工 |
| `finance` | FINANCE | 应收应付、收付款、核销、业务看板 |

密码来自本地 `.env` 的 `ERP_DEMO_*_PASSWORD`，只用于初始化**不存在**的账号，不覆盖已修改密码，也不会在日志或本文中打印。修改已有账号密码要通过 ADMIN 用户管理接口，不能只改 `.env` 后重启。

六个角色的权限由后端 `@PreAuthorize` 校验。前端隐藏按钮只是体验优化，不是授权边界。不同角色登录后菜单不同，直接访问无权限 URL 会进入 403 页面。

AC-01 的快速核对：

- 六个账号分别登录，菜单只显示各自权限对应的页面。
- `SALES` 调用采购订单接口、`WAREHOUSE` 调用用户管理接口等越权请求应返回 403。
- 管理员停用某个用户后，该用户不能重新登录，已存在的 `/me` 请求也被拒绝。
- 角色权限由初始化器补齐；对已存在的固定角色只增量授予新增权限，不回补管理员手动撤销的授权，也不改动自定义角色。

固定角色和权限的种子数据在 `erp-system` 启动时写入；演示密码只影响新建账号，修改已有密码必须走 ADMIN 用户管理接口。

### 3.2 固定演示数据

`scripts/init-demo.sh` 初始化：

- 客户 `CU-001` 演示客户有限公司。
- 供应商 `SU-001` 演示供应商有限公司。
- 仓库 `WH-001` 主仓库、`WH-002` 备用仓库。
- 产品 `MAT-001` 演示原材料 A、`MAT-002` 演示原材料 B、`FG-001` 演示产成品。
- `FG-001` 的 V1 单层 BOM，生效状态：`MAT-001` 每件 2、`MAT-002` 每件 1。
- 期初库存与 `OPENING_BALANCE` 流水：
  - `WH-001`：`MAT-001=100`、`MAT-002=100`、`FG-001=20`。
  - `WH-002`：三个产品各 10。
- 六个演示账号和六个角色。

幂等细节：

- 客户、供应商、产品、仓库创建使用 `DEMO-<编码>-CREATE` 形式的固定幂等键。
- BOM 创建使用 `DEMO-FG-001-BOM-V1-CREATE`，生效使用 `DEMO-FG-001-BOM-V1-ACTIVATE`。
- 期初库存使用 `DEMO-OPENING-STOCK-INITIALIZE`，由 Inventory 服务自己的固定初始化器写入，不接受任意产品、仓库或数量。
- 重复运行 `init-demo.sh` 会查询并复用已有数据，不会重复创建或重复加库存。
- 期初库存命令要求 `ERP_DEMO_OPENING_STOCK_ENABLED=true` 和管理员 `demo:stock:write`；非演示模式返回 404。

库存不变量始终是：

```text
available = on_hand - reserved >= 0
on_hand >= 0
reserved >= 0
```

库存变化只通过带数量条件的 UPDATE 和追加流水完成，不存在“先查再无条件覆盖”。

### 3.3 销售闭环：CRM → 销售 → 发货 → 应收 → 两次收款

建议按以下顺序操作。金额只是示例，实际以页面服务端计算为准。

1. 用 `sales` 登录前端。
2. 打开“客户管理”，确认 `CU-001` 存在且为启用状态。
3. 打开“联系人管理”，为 `CU-001` 新增一个联系人，可勾选主要联系人。同一客户至多一个主要联系人。
4. 打开“商机管理”，创建商机：客户 `CU-001`、名称、预计金额、负责人由当前用户决定，状态为 `OPEN`。
5. 打开“客户跟进”，为该客户或商机追加一条跟进记录。跟进只允许新增和查看，不提供修改或删除。
6. 在“商机管理”对开放商机点击“转订单”。在弹窗中选择：
   - 发货仓库 `WH-001`。
   - 行 1：`MAT-001`，数量 2，单价 10.00。
   - 行 2：`MAT-002`，数量 1，单价 5.00。
   - 服务端应计算总额 25.00。
7. 转单成功后，商机变为 `WON`，生成一张 `DRAFT` 销售订单。同一商机只能转一张订单，重复转单返回冲突。
8. 打开“销售订单”，找到该草稿单，点击“确认”。确认会开启 Seata AT 全局事务并整单预占：
   - 订单状态从 `DRAFT` 变为 `CONFIRMED`。
   - `MAT-001` 预占 +2，`MAT-002` 预占 +1。
   - 追加 `SALES_RESERVE` 流水，`requestId` 为 `SO-CONFIRM:{订单ID}`。
9. 打开“库存查询”，核对 `WH-001` 的 `MAT-001`、`MAT-002` 在手量不变、预占量增加、可用量减少。按 `SO-CONFIRM:{订单ID}` 查询预占和流水。
10. 用 `warehouse` 登录。打开“销售订单”，找到 `CONFIRMED` 订单，点击“发货”。接口返回 202 和 `PROCESSING`，页面提示“已受理，等待库存完成事件”，不能把这一步当成已发货。
11. 等待异步完成，刷新订单：
    - 当前发货指令变为 `SUCCEEDED`。
    - 订单变为 `SHIPPED`。
    - 库存服务同时扣减在手量和预占量，追加 `SALES_SHIP` 流水，预占变为 `CONSUMED`。
    - 会计服务消费完成事件，生成一张应收单。
12. 用 `finance` 登录。打开“财务” → “应收账款”，找到来源销售订单对应的应收单：
    - 原始金额应为 25.00。
    - 状态初始为 `OPEN`。
13. 点击“收款”，金额填 10.00，结算方式按页面选项填写（如银行转账），提交：
    - 已核销 10.00，余额 15.00。
    - 状态变为 `PARTIALLY_SETTLED`。
14. 再次收款 15.00：
    - 已核销 25.00，余额 0.00。
    - 状态变为 `SETTLED`。
    - 两次结算记录都应出现在明细的“结算记录”中。
15. 观察“业务看板”：
    - 销售金额增加 25.00。
    - 应收余额在第一次收款后减少 10.00，第二次后不再包含这张应收。
    - 库存数量按产品数量合计变化，不是金额。

失败和并发观察点：

- 库存不足时，整张订单确认失败，订单保持 `DRAFT`，不产生部分预占。
- 重复点击确认或重复提交同一 `Idempotency-Key`，返回首次结果，不重复预占。
- 不同幂等键重复确认已确认订单，返回 409。
- 发货处理中不能取消；已发货和已取消是终态。
- 发货业务失败时，订单回到 `CONFIRMED`，预占仍保留，页面显示失败原因；可重新创建发货指令。
- 旧发货指令的迟到结果不会覆盖新指令状态。

### 3.4 采购闭环：采购 → 收货 → 应付 → 两次付款

1. 用 `purchase` 登录。
2. 打开“供应商管理”，确认 `SU-001` 存在且启用。
3. 打开“采购订单”，新建草稿：
   - 供应商 `SU-001`。
   - 收货仓库 `WH-001`。
   - 行：`MAT-001`，数量 3，单价 2.00，总额 6.00。
4. 保存后订单为 `DRAFT`，只有草稿可编辑。
5. 点击“审批”，订单变为 `APPROVED`。审批**只改变状态**，不增加库存，也不生成应付。
6. 用 `warehouse` 登录，打开“采购订单”，对已审批订单点击“收货”。接口返回 202 和 `PROCESSING`。
7. 等待异步完成并刷新：
   - 收货指令 `SUCCEEDED`。
   - 订单变为 `RECEIVED`。
   - `WH-001` 的 `MAT-001` 在手量 +3，追加 `PURCHASE_RECEIVE` 流水。
   - 会计生成一张应付单，原始金额 6.00。
8. 用 `finance` 登录，打开“财务” → “应付账款”：
   - 第一次付款 2.00，状态 `PARTIALLY_SETTLED`，余额 4.00。
   - 第二次付款 4.00，状态 `SETTLED`，余额 0.00。
9. 核对采购金额看板增加 6.00，应付余额随付款减少。

边界：

- 收货处理中不能取消。
- 收货失败回到 `APPROVED`，记录失败原因，可重新创建收货指令。
- 重复消息不会重复入库，也不会重复生成应付；来源唯一约束和 Inbox 共同防重。
- 审批不会提前入库，这是常见演示陷阱，面试时要强调。

### 3.5 生产闭环：BOM → 生产订单 → 领料 → 完工

1. 用 `production` 登录。
2. 打开“BOM 管理”，确认 `FG-001` 的 V1 BOM 为 `ACTIVE`，材料为 `MAT-001=2`、`MAT-002=1`。
3. 打开“生产订单”，新建草稿：
   - 产品 `FG-001`。
   - 生产仓库 `WH-001`。
   - 计划数量 1。
   - 选择生效 BOM V1。
4. 保存后订单为 `DRAFT`，此时还没有材料快照，详情中的材料行为空。
5. 点击“下达”：
   - 服务端重新校验 BOM 仍生效，复制材料快照。
   - 整单预占 `MAT-001=2`、`MAT-002=1`。
   - 追加 `PRODUCTION_RESERVE` 流水，`requestId` 为 `MO-RELEASE:{生产订单ID}`。
   - 订单变为 `RELEASED`。
   - 如果任一组件不足，整单下达失败，订单仍为草稿。
6. 在“库存查询”核对组件预占增加、在手量不变；生产订单详情应显示材料行和 BOM 版本。
7. 点击“领料”：
   - 组件在手量和预占量同时减少。
   - 预占状态变为 `CONSUMED`，`issued_qty = required_qty`。
   - 追加 `PRODUCTION_ISSUE` 流水。
   - 订单变为 `IN_PROGRESS`。
8. 点击“完工”：
   - `FG-001` 在 `WH-001` 的在手量 +1。
   - 追加一行 `PRODUCTION_COMPLETE` 流水。
   - 订单变为 `COMPLETED`。
9. 观察点：
   - 生产操作全部在 Inventory 本地事务内完成，不写 Outbox、不发 MQ、不生成财务记录。
   - 下达后 BOM 再改版或作废，不影响已下达订单的材料快照。
   - 重复领料/完工用同一幂等键返回首次结果；不同幂等键的重复操作被状态机拒绝。
   - `COMPLETED` 和 `CANCELLED` 是终态。
   - 草稿取消不操作库存；已下达未领料取消会释放全部预占并追加 `PRODUCTION_RELEASE` 流水。

## 4. AC-03：受控 Seata AT 回滚

故障开关只用于演示，默认关闭，服务重启后复位为关闭，并要求管理员 `demo:fault:write` 权限和 `ERP_DEMO_ENABLED=true`。普通销售账号看不到故障卡片。

操作步骤：

1. 用 `admin` 登录，打开“销售订单”页面。
2. 确认 AT 故障卡显示“已关闭”。阅读提示后开启“库存预占后、销售提交前”故障。
3. 用 `sales` 登录，新建一张至少两行的 `DRAFT` 订单，点击“确认”。
4. 预期结果：
   - 接口返回 HTTP 503。
   - 错误码 `DEMO_AT_ROLLBACK`。
   - 页面显示中文失败原因和可复制的 `traceId`。
   - 页面不能显示“确认成功”。
5. 刷新订单：
   - 订单仍为 `DRAFT`，版本不变。
   - 按 `SO-CONFIRM:{订单ID}` 查询不到预占和预占流水。
   - 两个服务的库存数量和版本恢复到操作前。
   - 不产生 Outbox、发货指令、应收或后续财务事件。
6. 根据响应中的 `traceId` 查日志：

```bash
dc logs --since 15m --no-color erp-crm-sales erp-inventory-mes seata | grep '<traceId>'
```

Sales 日志中应能定位 `demo AT rollback triggered` 和同一链路的 XID，Inventory/Seata 日志中应能看到同一 XID 的分支回滚。两端 `undo_log` 中本次记录应被清理。

7. 回到管理员页面显式关闭故障，并刷新确认状态为“已关闭”。
8. 在销售页面重试确认。原页面重试会复用原幂等键；全局回滚可能删除失败的幂等占位，这是允许行为，相同 Key 重试必须能成功。刷新整个前端页面会生成新幂等键，但库存稳定请求号仍防止重复预占。
9. 确认成功后取消订单，释放预占。演示结束必须再次确认故障开关为关闭；服务重启也会复位。

注意：

- 不要在正常业务演示中保持故障开关开启。
- 非演示模式下故障接口返回 403，固定期初库存命令返回 404。
- `./scripts/smoke.sh` 会自动创建带唯一后缀的 P3 验收订单并执行回滚、重试和清理，但它会写入并保留历史验收数据。

## 5. AC-05：会计停启、事件重放与 DLQ 原消息重驱

### 5.1 暂停会计，完成业务，再恢复

准备一张已确认销售订单和一张已审批采购订单。以下命令在仓库根目录执行：

```bash
dc stop erp-accounting
```

确认容器已停止（`-a` 才能看到已退出的容器）：

```bash
dc ps -a erp-accounting
```

此时：

- 销售订单仍可确认（预占在 Sales/Inventory 完成）。
- 仓库仍可创建发货指令，库存仍可完成出库。
- 采购仍可创建收货指令，库存仍可完成入库。
- 会计消费组暂时没有消费者，完成事件在 RocketMQ 中积压。
- 财务页面查询会因依赖不可用失败，这是预期，不是“假成功”。

用 `warehouse` 完成一张发货和一张收货。刷新销售/采购订单，应看到 `SHIPPED`/`RECEIVED`，库存流水已产生。此时应收/应付尚未生成。可以在会计停止期间用只读 SQL 观察（仅用于演示核对，不绕过服务写业务）：

```bash
dc exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B -e "SELECT COUNT(*) FROM erp_accounting.fin_receivable WHERE source_shipment_id=<SHIPMENT_ID>; SELECT COUNT(*) FROM erp_accounting.fin_payable WHERE source_receipt_id=<RECEIPT_ID>;"'
```

把 `<SHIPMENT_ID>`、`<RECEIPT_ID>` 替换为实际数字 ID；不要直接原样执行尖括号占位符。

恢复会计：

```bash
dc up -d --no-deps --no-build erp-accounting
```

等待健康：

```bash
dc ps erp-accounting
```

恢复后固定消费组继续消费完成事件，最终应生成且只生成一张应收、一张应付，金额等于完成事件快照。财务页面可以查到记录。

### 5.2 重放同一完成事件

先从库存 Outbox 找到完成事件的 `eventId`（只读查询）：

```bash
dc exec -T mysql sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql --protocol=socket -uroot --default-character-set=utf8mb4 -N -B -e "SELECT event_id, event_type FROM erp_inventory.outbox_event WHERE aggregate_type=\"SHIPMENT\" AND aggregate_id=<SHIPMENT_ID> ORDER BY id;"'
```

把 `<SHIPMENT_ID>` 替换为实际的发货指令 ID。

使用真实 `eventId` 替换占位符：

```bash
./scripts/rocketmq-event-tool.sh replay erp_inventory <completed-event-id>
```

预期：

- 消息被重新投递到原 Topic。
- Accounting 的 Inbox 识别相同 `eventId` 和相同 `payload_hash`，跳过重复业务效果。
- 应收记录数量和金额不变。
- 不得通过修改 `eventId` 或创建新事件来“绕过”幂等记录。

销售发货命令也可以从 Sales Outbox 重投：

```bash
./scripts/rocketmq-event-tool.sh replay erp_sales <command-event-id>
```

预期 Inventory 的 Inbox 阻止重复库存效果，库存数量不再次变化。

### 5.3 DLQ 原消息重驱

DLQ 演示需要一个已经进入 `%DLQ%<原消费组>` 的消息。`scripts/p4-smoke.sh` 会自动构造冲突消息和系统异常消息，验证 DLQ 和重驱；手工演示时可以复用脚本留下的消息。

查看并重驱采购收货消费组的原消息：

```bash
./scripts/rocketmq-event-tool.sh redrive erp-inventory-purchase-receipt <event-id>
```

工具会：

- 从 `%DLQ%erp-inventory-purchase-receipt` 读取仍保留的匹配消息。
- 保留原消息体、Key、`eventId` 和链路上下文。
- 重新投递到原 Topic，MQ 消息 ID 可以变化，事件身份不能变化。
- 不删除 DLQ 原记录；原记录仍受 Broker 保留时间限制。

注意：

- 系统异常造成的 DLQ，必须先恢复依赖（数据库、网络、下游服务），再重驱。
- 同一 `eventId` 不同内容会触发 `EVENT_ID_PAYLOAD_CONFLICT`，不得覆盖原 Inbox，也不得产生新业务效果；这类冲突必须人工核查。
- 不要通过删除记录、修改 `eventId` 或新建另一条业务事件来绕过冲突。
- `scripts/p4-smoke.sh` 会停启 Accounting、暂停/恢复 MySQL，只能在演示 VM 执行，不能与其他验收并发。

## 6. AC-07：Nacos 动态配置、慢调用熔断与网关限流

### 6.1 版本化规则和资源名称

所有 Sentinel 规则以版本化 Nacos 配置为准，位于 `deploy/nacos/config/`，Namespace `erp-local`，Group `MOTO_ERP`：

| Data ID | 规则类型 | resource | 关键参数 | 作用 |
| --- | --- | --- | --- | --- |
| `erp-gateway-sentinel-flow.json` | 网关流控 `gw-flow` | `erp-crm-customer-detail` | `grade=1`、`count=5`、`intervalSec=10`、`controlBehavior=0`、`burst=0` | 对 `GET /api/crm/customers/{id}` 每 10 秒最多 5 次，快速失败 |
| `erp-crm-sales-sentinel-degrade.json` | 慢调用熔断 `degrade` | `erp-sales:customer:query` | `grade=0`、`count=3000` 毫秒、`timeWindow=10` 秒、`minRequestAmount=3`、`slowRatioThreshold=0.1`、`statIntervalMs=10000` | 客户查询慢调用比例超阈值时打开熔断 |
| `erp-crm-sales.yaml` | 普通服务配置 | 无 | `erp.demo.sentinel.slow-query-delay-ms`，正常为 0 | 演示时临时改为 4000，让查询变慢，验证动态刷新 |

Gateway 路由 `erp-crm-customer-detail` 只匹配 `GET /api/crm/customers/*`，`order: -1`，优先于普通 CRM 路由。慢查询资源在 `CustomerService.list` 上通过 `@SentinelResource("erp-sales:customer:query")` 标注，阻塞处理返回 503 `DEPENDENCY_UNAVAILABLE`。网关限流阻塞返回 429 `COMMON_RATE_LIMITED`。

`start-infrastructure.sh` 每次启动会执行 Nacos bootstrap，把仓库中的 YAML/JSON 重新发布到 Nacos。因此仓库文件是规则基线；只改 Dashboard 或只改运行中的 Nacos 而不回写仓库，下一次启动可能被覆盖。

### 6.2 自动演示：`scripts/p6-sentinel-smoke.sh`

标准执行：

```bash
./scripts/p6-sentinel-smoke.sh
```

该命令是独立运行，默认 `P6_RESTART_SERVICES=1`，会先重建 Gateway 和 Sales。由 `scripts/p6-smoke.sh` 调用时会显式传入 `P6_RESTART_SERVICES=0`，因为恢复演练已经真实重启过这两个服务，避免二次冷启动。两种方式都会验证规则从版本化 Nacos 加载，只是重启动作由谁完成不同。

前提：

- 16 个容器或至少 Gateway、Sales、Nacos、MySQL、Redis 正常运行。
- Nacos 中存在两份规则 Data ID，且内容与 `deploy/nacos/config/` 一致；规则被改坏时脚本会在断言阶段失败。
- `ERP_DEMO_ENABLED=true`，否则 Sales 会把慢查询延迟强制为 0，动态慢查询无法演示。
- 使用管理员账号读取 `.env` 中的本地密码；脚本不会在输出中打印密码或令牌。
- 不要与其他冒烟、重置或压测并发执行。

默认行为（与脚本一致）：

1. 检查 `erp-gateway`、`erp-crm-sales` 健康。
2. 从 Nacos 读取两个规则 Data ID，断言：
   - 网关 resource 为 `erp-crm-customer-detail`，`count=5`，`intervalSec=10`。
   - 熔断 resource 为 `erp-sales:customer:query`，`grade=0`，`count=3000`。
3. 独立运行时默认 `P6_RESTART_SERVICES=1`，用 `docker compose up -d --no-deps --force-recreate` 重建 Gateway 和 Sales 容器（不是重新构建镜像），并等待健康，验证版本化 Nacos 规则在重启后仍能加载；由 `p6-smoke.sh` 调用时该变量为 0，改用恢复演练的真实重启结果。
4. 管理员登录，执行一次冷查询（允许 10 秒内）和一次热查询（要求 2 秒内）。
5. 读取当前 `erp-crm-sales.yaml`，把 `slow-query-delay-ms` 临时改为 4000，发布到 Nacos，并读回确认。
6. 不重启 Sales，轮询客户列表查询，直到观察到耗时 ≥3 秒，证明动态配置已刷新。
7. 继续发起慢查询，累计慢调用；当熔断打开后，预期返回 HTTP 503、`DEPENDENCY_UNAVAILABLE`、`data=null`、有效 `traceId`。
8. 在熔断打开期间验证写命令没有假成功：
   - `POST /api/sales/orders/999999999/confirm` 返回 404 `COMMON_RESOURCE_NOT_FOUND`。
   - `POST /api/crm/customers` 传空对象返回 400 `COMMON_VALIDATION_FAILED`。
9. `finally` 中把 `erp-crm-sales.yaml` 恢复为执行前内容，并读回比对；若不能逐字节恢复会打印 WARN。
10. 轮询恢复，直到客户查询在 1 秒内返回 200。
11. 等待 11 秒，向客户详情路径提交 20 个请求（线程池最多 8 个并发），预期同时出现 200 和 429；所有 429 响应必须是 `COMMON_RATE_LIMITED`、`data=null`、有效 `traceId`。
12. 再等待 11 秒，单次详情请求恢复 200。
13. 输出 PASS 及 `assertions`、`requests`、`slowCalls`、`rateLimited` 计数。计数以当次输出为准，不固定为某个数字。

脚本的临时修改和恢复：

- 只临时修改 `erp-crm-sales.yaml` 的 `slow-query-delay-ms`，不修改两个规则 JSON。
- 恢复在 `finally` 中执行；如果脚本被强制杀死，配置可能停留在 4000。
- 手工恢复方法：在 Nacos Console 把 `erp-crm-sales.yaml` 的 `erp.demo.sentinel.slow-query-delay-ms` 改回 0，或重新执行完整启动让 bootstrap 从仓库重新发布。恢复后确认客户查询耗时回到 1 秒内。
- 运行前先确认 live 配置的 `slow-query-delay-ms` 为 0。若上次中断留下 4000，脚本会把 4000 当成“原始值”并在结束时恢复为 4000；应先手工恢复再重新执行脚本。
- 脚本默认会重建 Gateway 和 Sales 容器，短暂中断请求；不要与 `smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh` 或其他验收并发执行。

可用环境变量：

- `P6_GATEWAY_URL`：默认 `http://192.168.1.20:8080`。
- `P6_RESTART_SERVICES=0`：跳过重建 Gateway/Sales，只验证动态配置和限流；不能单独验证“重启后规则仍加载”。`p6-smoke.sh` 会自动这样设置。
- `P6_BUILD_IMAGES=1`：先构建 Gateway 和 Sales 镜像，适用于刚改过代码。
- `P6_COMPOSE_FILE`、`P6_ENV_FILE`、`P6_PROJECT`：覆盖 Compose 路径和项目名，一般不需要。

### 6.3 手工观察与 Dashboard 的边界

建立 SSH 隧道后打开 `http://127.0.0.1:8858`，用本地 `.env` 中的 `SENTINEL_DASHBOARD_USERNAME` / `SENTINEL_DASHBOARD_PASSWORD` 登录。不要在终端、截图或文档中输出密码。

- Dashboard 只绑定 `127.0.0.1:8858`，不能通过 `192.168.1.20:8858` 或 `10.13.13.5:8858` 打开。
- 默认 `sentinel/sentinel` 登录会被拒绝；密码为默认值或 `.env.example` 占位符时容器拒绝启动。

Dashboard 适合观察：

- 6 个应用是否在线。
- 实时 QPS、响应时间、异常和阻塞数。
- 规则是否加载到客户端内存。
- 熔断器状态和恢复。

Dashboard 不是规则的事实来源：

- 在 Dashboard 手工改规则，默认不会自动持久化到 Nacos。
- 客户端重启后可能重新从 Nacos 加载版本化规则，手工修改丢失。
- 演示和验收应以 `deploy/nacos/config/` 与 Nacos 中的 Data ID 为准。
- 需要长期变更时，修改仓库文件、重新发布，并重新执行验收。

限流和熔断的恢复窗口：

- 网关流控间隔 `intervalSec=10`，被限流后等待约 10 秒再重试。脚本等待 11 秒。
- 慢调用熔断 `timeWindow=10` 秒，`statIntervalMs=10000`，脚本最多等待 45 秒恢复，避免把 JVM 冷启动或统计窗口边界误判为失败。
- 恢复后应看到 200 和正常 `traceId`；如果一直 429/503，先检查规则是否仍加载、配置是否恢复、是否有其他脚本并发压测。

### 6.4 组合验收与六服务恢复

```bash
./scripts/p6-smoke.sh
```

该脚本是 P6 的推荐验收入口，按顺序执行：

1. `p6-integrity-smoke.sh`：只读完整性核对。
2. `p6-reference-smoke.sh`：非法逻辑引用负例，覆盖采购不存在供应商/仓库/产品、生产订单使用 `RAW_MATERIAL` 类型产品、联系人客户不存在、应收/应付结算目标不存在，并断言错误码、`traceId` 和相关表行数不变。
3. `p6-recovery-smoke.sh`：依次真实停止并启动 `erp-system`、`erp-crm-sales`、`erp-purchase`、`erp-inventory-mes`、`erp-accounting`、`erp-gateway`。业务服务停止时，经 Gateway 的请求返回 503；Gateway 停止时由 Nginx 返回 502/503/504，前端静态页保持可用。
4. `p6-sentinel-smoke.sh`：组合脚本设置 `P6_RESTART_SERVICES=0`，复用上一步的真实重启，验证慢查询动态刷新、熔断 503、网关 429 和写命令无假成功。
5. 通过 Nginx `/api/health` 确认 Gateway 上游恢复。
6. `p6-log-check.sh`、`p6-state-check.sh` 和终态探针。

`p6-reference-smoke.sh` 可以单独运行：

```bash
./scripts/p6-reference-smoke.sh
```

它会创建 `P6REF-PRODUCT-*` 临时 `COMPONENT` 产品和 `ACTIVE` BOM，临时把产品改为 `RAW_MATERIAL` 触发生产订单负例，并在 `finally` 恢复为 `COMPONENT`。合法的产品/BOM 历史保留，不物理删除。脚本被强制杀死时，`finally` 不会执行，需要检查该产品是否仍为 `RAW_MATERIAL` 并手工恢复；不要删除历史数据来“清理”。

也可以单独执行 `./scripts/p6-recovery-smoke.sh`，它只做六服务停启恢复，不修改 Nacos 配置；失败中断时会在 `finally` 中尝试恢复被停止的服务。停止 Gateway 时不要期待 Gateway 返回自己的 503，这是 Nginx 的上游错误，前端仍能打开静态页面。

普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关；重置必须按第 7 节单独确认。`p6-smoke.sh`、`p6-reference-smoke.sh`、`p6-recovery-smoke.sh`、`p6-sentinel-smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh`、`smoke.sh` 和 `reset-demo.sh` 都不能并发运行，因为它们会写验收数据、停启服务或修改 Nacos 配置。

## 7. 重置演示数据：`scripts/reset-demo.sh`

### 7.1 先看范围，再决定是否重置

```bash
./scripts/reset-demo.sh --dry-run
```

`--dry-run` 会：

- 检查 `.env`、Compose 文件、`init-demo.sh`、`p6-integrity-smoke.sh`、JWT 密钥对、Docker 和 `flock`。
- 检查 6 个应用镜像存在、MySQL 容器健康、9 个项目命名卷存在。
- 打印五个业务 Schema 的表数量和近似行数。
- 打印将重建的五个 Schema、将保留的 `erp_nacos`/`erp_seata`/命名卷/其他项目范围。
- `--dry-run` 不进入交互确认，也不会打印后续真正的删除提示；真正的删除范围会在去掉 `--dry-run` 后、输入确认短语前再次打印。
- 不停止容器、不删除 Schema、不删除卷。

`--dry-run` 也会执行上述前置检查；缺少镜像、MySQL 不健康或卷缺失时会直接失败，不会“只打印计划”。重置脚本不会构建镜像；镜像缺失时先用 `./scripts/start.sh` 完成标准构建和启动。

### 7.2 确认短语与执行

交互执行：

```bash
./scripts/reset-demo.sh
```

脚本会打印范围，要求逐字输入：

```text
RESET MOTO-ERP BUSINESS DATA
```

非交互执行（例如自动化终端）：

```bash
ERP_RESET_CONFIRM="RESET MOTO-ERP BUSINESS DATA" ./scripts/reset-demo.sh
```

短语不匹配时脚本在修改任何数据前退出。

`reset-demo.sh` 和 `start.sh` 共用 `/tmp/moto-erp-start.lock`，不能并发执行；另一个启动或重置正在进行时，脚本会在修改数据前失败。`p6-sentinel-smoke.sh` 不使用这个锁，因此更要避免与重置/启动同时运行。

### 7.3 脚本实际做什么

1. 停止六个业务容器：`erp-gateway`、`erp-system`、`erp-crm-sales`、`erp-purchase`、`erp-inventory-mes`、`erp-accounting`。前端容器不在停止列表。
2. 如果 Seata TC 正在运行，暂停 Seata TC；`erp_seata` 数据保留。
3. 记录 `erp_nacos`、`erp_seata` 的表数量。
4. 逐个 `DROP DATABASE` 并重建五个业务 Schema：
   - `erp_system`
   - `erp_sales`
   - `erp_purchase`
   - `erp_inventory`
   - `erp_accounting`
5. 校验五个 Schema 已存在且为空。
6. 对每个业务账号执行 `SELECT 1`，只证明它能连接重建后的本 Schema；这一步不测试跨 Schema 连接失败，跨 Schema 授权元数据由以 root 执行的 `smoke.sh` 检查。
7. 校验 `erp_nacos`、`erp_seata` 表数量未变化，9 个命名卷仍存在。
8. 启动 Seata TC 并等待健康。
9. 逐个启动六个业务服务；Flyway 在启动时重新建表。
10. 执行 `scripts/init-demo.sh`，重建固定客户、供应商、产品、仓库、BOM 和期初库存；六个演示账号由重新启动的 System 服务在启动时创建。
11. 执行 `scripts/p6-integrity-smoke.sh`，做只读完整性核对。
12. 打印 PASS 和下一步建议。

重置脚本本身不重新读取 Nacos 配置，也不逐项健康检查 Redis、RocketMQ 或 Nacos；需要在重置完成后由操作者运行 `scripts/p6-state-check.sh` 和根 `scripts/smoke.sh` 复核。Seata TC 健康由脚本等待，其余中间件没有在本脚本内重启。

脚本明确保留：

- `erp_nacos` 和 `erp_seata` 两个中间件 Schema。
- 9 个项目命名卷：MySQL、Redis、RocketMQ Broker 存储、三个 RocketMQ 日志卷、Seata 日志、Seata Console 日志、Sentinel 日志。
- Redis 数据、RocketMQ Broker 存储、Seata 日志、Sentinel 日志。
- 前端容器和其他 Docker 项目。
- 本机旧的非项目 `mysql` 容器和卷。

脚本明确不做：

- 不删除 Docker 命名卷。
- 不执行 `docker system prune` 或删除其他项目。
- 不修改 Nacos 配置。
- 不清理 Redis 键。
- 不清理 RocketMQ 已发布消息或 DLQ。
- 不提供“整栈绝对零残留”的承诺。

### 7.4 重置的现实边界

- **只重建五个业务 Schema**。Nacos 配置、Sentinel 规则、Seata 日志、Redis 键、RocketMQ 消息和 Docker 日志都不在重置范围内。
- **普通冒烟不执行重置**。`smoke.sh` 和 `p6-smoke.sh` 只做验收和故障演练，不会调用 `reset-demo.sh`，也没有隐式重置开关；重置必须显式运行本脚本并输入确认短语。
- **未消费消息可能重投**。Broker 存储保留，重置前已发布但未消费的消息，可能在业务服务重启后被新消费者再次投递。若这些消息引用的业务数据已被删除，可能产生失败事件、DLQ 或异常记录。因此应在消息队列相对安静时重置，不要在刚完成大量发货/收货后立即重置。
- **不要依赖旧会话**。用户和角色表被重建，账号 ID 和权限关系可能变化；浏览器 `sessionStorage` 里的旧令牌应清理，重新登录。旧令牌在密码和签名密钥未变时可能仍能通过部分校验，但这不能作为演示前提。Redis 中旧的注销 `jti` 可能保留到 TTL，但不影响新登录。
- **前端在重置期间会报错**。Gateway 和业务服务停止时，前端容器仍在运行，但 `/api` 请求会失败；这是预期，不是前端 bug。
- **历史验收数据会消失**。五个业务 Schema 中的所有订单、库存、流水、财务和幂等记录都会删除；外部日志、DLQ、截图和浏览器历史仍可能存在。
- **不能承诺绝对零残留**。重置是“业务数据重建”，不是“整机恢复出厂”。需要完全干净的环境时，应使用新的 MySQL 命名卷和新的 VM 快照，并按部署文档重新初始化，而不是反复依赖 reset。
- **耗时取决于启动和迁移**。脚本逐个等待服务健康，通常比普通重启慢；失败时会打印 `[reset] ERROR` 和恢复建议，不会静默继续。它还会在重建后运行 `init-demo.sh` 和 163 项只读完整性核对；核对异常会使脚本以失败退出，但不会自动修复数据。

重置后建议：

```bash
./scripts/p6-integrity-smoke.sh
./scripts/p6-state-check.sh
./scripts/smoke.sh
```

`p6-state-check.sh` 复核 Nacos 中的两份 Sentinel 规则和 Sales 配置；`smoke.sh` 复核 Nacos 配置、中间件健康和全链路。`smoke.sh` 会写入新的 `SMOKE-`/`UI-` 历史数据，并停启会计、暂停 MySQL；只在演示环境执行。

## 8. 只读完整性核对：`scripts/p6-integrity-smoke.sh`

### 8.1 用途和用法

```bash
./scripts/p6-integrity-smoke.sh
```

只列出检查项，不连接数据库：

```bash
./scripts/p6-integrity-smoke.sh --list-checks
```

脚本从 `deploy/mysql/checks/integrity.sql` 读取检查，使用 MySQL 容器内的本地 root 账号执行。SQL 以 `START TRANSACTION READ ONLY;` 开始，以 `COMMIT;` 结束；脚本还会扫描 SQL，发现 `INSERT/UPDATE/DELETE/DROP/ALTER/CREATE/TRUNCATE/REPLACE/GRANT/REVOKE` 等写语句就拒绝执行。

当前共 **163 项检查**。数量会随 SQL 文件变化，文档中的 163 是当前快照；以后以 `--list-checks` 和脚本输出为准，不把固定数字当作永远不变的断言。

### 8.2 检查覆盖什么

163 项检查按业务域大致覆盖：

- 系统权限：用户角色、角色权限、权限父节点、孤儿引用、自引用。
- CRM：联系人客户归属、主要联系人唯一、商机客户归属、跟进客户/商机归属和一致性。
- 销售：订单客户/商机归属、商机必须已赢单、当前发货指令归属/仓库、订单状态与指令状态一致、至多一张处理中指令、订单行数量、行金额和总额、发货与流水对账。
- 采购：订单行数量、当前收货指令归属、状态一致、收货与流水对账。
- 库存：`on_hand >= 0`、`reserved >= 0`、`available >= 0`、预占数量与来源行一致、预占状态、流水唯一键和数量变化。
- 生产：BOM 版本和状态、材料快照、计划数量与需求数量、领料/完工数量、预占与流水对账。
- 会计：应收/应付来源事件唯一、来源指令唯一、金额 `0 <= settled <= original`、结算类型与目标匹配、余额状态一致。
- Outbox/Inbox：事件身份格式、Topic 与事件类型匹配、`messageKey`、信封与列一致、`traceId/traceparent` 格式、发布状态与时间、重复事件身份、Inbox 消费者和 `payload_hash`。
- Sales Inbox 有一个受控例外：如果某条 Sales Inbox 事件在任何生产方 Schema 中都没有对应 Outbox 行，它被视为运维或验收脚本注入的故意迟到事件（例如 `p4-smoke.sh` 的迟到结果），此时只校验 `eventId` 的 UUID 格式和 `payload_hash` 的 64 位十六进制格式；一旦同一 `eventId` 出现在生产方 Outbox，消费者名称和事件类型必须严格匹配。这不是放宽正常消息校验。
- 幂等：状态与响应快照一致、请求哈希格式、用户引用存在。
- 跨服务逻辑引用：客户负责人、订单仓库、订单行产品、发货/收货仓库、财务来源快照等孤儿检查。

### 8.3 结果解释

- 所有检查返回 0 行：打印 `PASS: 5 business schemas, 163 checks, 0 anomalies; READ ONLY, no data changed`，退出码 0。
- 有任何异常行：打印检查名和详情（最多 50 行，超出省略），退出码 1；**不自动修复、不删除、不补写**。
- SQL 执行失败：打印 MySQL 错误尾部，退出码 1。
- 必需业务表缺失：先列出缺失表并退出 1，不继续执行检查。

发现异常时的处理原则：

1. 先读检查名和详情，定位具体表、ID、来源单据。
2. 通过服务日志、Outbox/Inbox、预占和流水追查根因。
3. 修根因：代码、配置、消息重驱或经评审的 migration。
4. 不要手工 `DELETE` 或 `UPDATE` 业务表来“让核对通过”。
5. 修复后重新执行核对；若异常来自刻意保留的历史验收数据，要在结论中说明，而不是隐藏。

`p6-integrity-smoke.sh` 由 `reset-demo.sh` 在重置后调用，也由 `p6-smoke.sh` 和根 `smoke.sh` 自动调用；在 `p6-smoke.sh` 中，它之后会运行 `p6-reference-smoke.sh` 的非法引用负例，再进入六服务恢复。单独执行仍适合快速核对。发现异常时先记录检查名、表、ID 和来源单据，再修根因；不要为了“通过”而手工删除或修改业务行。

## 9. 常见排错

### 9.1 先看健康，不要先猜

```bash
dc ps
```

查看容器状态和健康：

```bash
docker inspect --format '{{.Name}} {{.State.Status}} health={{if .State.Health}}{{.State.Health.Status}}{{else}}none{{end}} OOMKilled={{.State.OOMKilled}} RestartCount={{.RestartCount}}' $(dc ps -q)
```

Gateway 健康：

```bash
curl --noproxy '*' -fsS http://192.168.1.20:8080/actuator/health
```

前端同源健康别名：

```bash
curl --noproxy '*' -fsS http://192.168.1.20:5173/api/health
```

readiness 与 liveness：

```bash
curl --noproxy '*' -fsS http://192.168.1.20:8080/actuator/health/readiness
curl --noproxy '*' -fsS http://192.168.1.20:8080/actuator/health/liveness
```

`readiness` 包含数据库和 Redis 等依赖；依赖未就绪时不应接业务流量。`liveness` 只表示进程是否存活，不能替代 readiness。

单个服务日志：

```bash
dc logs --since 15m --tail=200 --no-color erp-crm-sales
```

启动脚本失败时会给出具体服务和建议的日志命令，按提示执行，不要跳过失败组件。

### 9.2 资源、OOM 和 Swap

```bash
free -m
docker stats --no-stream
df -h /
docker system df
```

检查内核 OOM：

```bash
dmesg -T | grep -i -E 'oom|killed process' || true
```

如果 `dmesg` 权限不足，使用 `journalctl -k` 或请 VM 管理员协助；不要为了排错擅自修改系统安全设置。

当前关键内存限额（来自 `04-deployment-and-security.md`）：

- 6 个应用合计约 2880 MiB：Gateway 384、System 448、Sales 512、Purchase 512、Inventory 512、Accounting 512。
- MySQL 768 MiB、Nacos 768 MiB、Seata TC 640 MiB + Console 320 MiB、RocketMQ 全组件 1280 MiB、Redis 160 MiB、Sentinel 288 MiB、Nginx 96 MiB。
- 合计约 7200 MiB，另需给 Ubuntu、SSH、Docker 预留主机内存。

System 的 448 MiB 和 Purchase/Accounting 的 512 MiB 是内核 OOM 证据后调整过的值，不要为了“省内存”降回 320/384 MiB。JVM 堆和 Metaspace 参数保持不变，增加的是进程原生内存余量。

如果频繁换页、`MemAvailable` 持续走低或出现 cgroup OOM：

1. 先记录实测数据：`free -m`、`docker stats`、`OOMKilled`、`RestartCount`。
2. 检查是否有并发构建、冒烟或浏览器占用。
3. 不要通过减少已承诺的服务或中间件来掩盖容量问题。
4. 需要调整 VM 资源或容器限额时，先报告证据并与用户确认。

### 9.3 磁盘

```bash
df -h /
```

RocketMQ Broker 默认在根盘使用率超过 90% 时拒绝写入。构建镜像、Maven 仓库、npm 缓存、日志和命名卷都会占用磁盘。

处理原则：

- 先看 `docker system df` 和 `docker image ls`，确认是本项目产生的悬空镜像或旧构建。
- 只清理明确属于本项目且确认不需要的镜像/构建缓存。
- 不使用 `docker system prune`、`docker volume prune` 或全局删除来解决空间问题。
- 不删除 `moto-erp-*` 命名卷，除非明确要销毁演示数据。
- Compose 已设置日志大小和文件数上限；不要用无限增长的日志排错。

### 9.4 Nacos、Seata 和 RocketMQ

Nacos：

- 控制台通过 SSH 隧道 `127.0.0.1:8848` 访问；Namespace `erp-local`，Group `MOTO_ERP`。
- 6 个应用应注册在同一 Namespace/Group。
- 配置 Data ID 为 `moto-erp-common.yaml` 和 `${spring.application.name}.yaml`，另有 `erp-gateway-sentinel-flow.json` 和 `erp-crm-sales-sentinel-degrade.json` 两份 Sentinel 规则。
- 配置缺失时应用启动失败，不会静默回退到公共默认密码。
- `start-infrastructure.sh` 会重启 Nacos 验证配置持久化，并执行 bootstrap 重新发布仓库中的 7 个 YAML 和 2 个 JSON，逐项读回；只改 Dashboard 不写回仓库会在下次启动被覆盖。

Seata：

- TC 在容器内 8091，不对外发布；Console 通过 `127.0.0.1:7091` 访问。
- 检查 `dc logs --since 15m --no-color seata`。
- AT 参与方是 `erp_sales` 和 `erp_inventory`，两个 Schema 都有 `undo_log`。
- Sales/Inventory 的 `EarlyFlywayConfiguration` 在 Seata 包装 DataSource 前执行本服务 migration，确保 `undo_log` 存在；不要删除这个启动顺序约束。
- 重置脚本会暂停 TC 再删 Schema，避免 TC 在 Schema 不存在时处理回滚。

RocketMQ：

- NameServer、Broker、Proxy 不对外发布端口。
- 先看 Broker 健康，再看 Proxy 和业务消费组。
- 真实收发检查：

```bash
./scripts/rocketmq-smoke.sh
```

- 消费失败会按配置重试，超过次数进入 `%DLQ%<原消费组>`。不要通过删除 DLQ 或改 `eventId` 绕过幂等。
- 重投和重驱使用 `scripts/rocketmq-event-tool.sh`，只在 VM 仓库根目录使用。

### 9.5 动态配置没有刷新

现象：改了 Nacos 的 `slow-query-delay-ms`，但客户查询仍然很快。

检查：

1. Data ID 是否为 `erp-crm-sales.yaml`，Group 是否为 `MOTO_ERP`，Namespace 是否为 `erp-local`。
2. 属性名是否为 `erp.demo.sentinel.slow-query-delay-ms`，值是否为整数毫秒；代码会把值限制在 0～5000 毫秒。
3. Sales 是否仍在运行，日志是否有配置刷新或连接 Nacos 的错误。
4. 配置是否被 `start-infrastructure.sh` 的 bootstrap 覆盖回仓库值。
5. 应用是否使用了 `@RefreshScope`；当前 `SentinelDemoQueryProperties` 已标注。
6. 演示开关 `ERP_DEMO_ENABLED` 是否为 true；为 false 时慢查询延迟会被强制为 0。

需要让版本化配置重新生效时，可以重新执行完整启动，或在 Nacos Console 用仓库文件内容覆盖对应 Data ID。只重启单个 Sales 不能替代配置发布。

### 9.6 限流或熔断没有恢复

- 网关限流窗口是 10 秒，等待 11 秒再试。
- 慢调用熔断 `timeWindow` 是 10 秒，脚本最多等 45 秒；不要在第 11 秒就断言失败。
- 确认没有其他脚本或浏览器在持续压测同一路径。
- 确认 `erp-crm-sales.yaml` 的 `slow-query-delay-ms` 已恢复为 0。
- 确认 Dashboard 没有手工添加与 Nacos 冲突的规则。
- 如果规则 JSON 被改坏，恢复仓库文件并重新发布；不要靠重启“碰运气”。

### 9.7 用 traceId、订单号、eventId、XID 定位

错误响应统一包含：

```json
{
  "code": "DEPENDENCY_UNAVAILABLE",
  "message": "客户查询暂不可用，请稍后重试",
  "data": null,
  "traceId": "32 位小写十六进制"
}
```

`traceId` 只用于诊断，不参与认证、授权或幂等。定位顺序：

1. 复制响应 `traceId`。
2. 在 Gateway、相关业务服务和中间件日志中搜索：

```bash
dc logs --since 30m --no-color erp-gateway erp-crm-sales erp-inventory-mes erp-accounting | grep '<traceId>'
```

命令中的尖括号内容是占位符，执行前替换为真实值；不要原样执行。

3. 如果是同步 AT 链路，再搜 XID；如果是异步链路，再搜 `eventId`、订单号、发货/收货单号。
4. Sales 的结果处理日志应包含原 `traceId`；完成/失败结果事件使用新 `eventId`，不要混用。
5. 如果日志中没有 traceId，先检查请求是否经过 Gateway、`traceparent` 是否合法、服务是否使用了统一链路配置。

常见 HTTP 语义：

- 400：参数校验失败。
- 401：未认证、令牌过期或已注销。
- 403：无权限，或非演示模式访问演示接口。
- 404：资源不存在。
- 409：状态冲突、库存冲突、幂等冲突、版本冲突。
- 429：网关限流。
- 503：依赖不可用，包括 Redis 故障、熔断、下游不可用。

### 9.8 前端和会话

- 浏览器只访问同源 `/api`，不直接访问 8081～8085。
- 令牌保存在当前标签页 `sessionStorage`，键为 `moto-erp.access-token`；关闭标签页后需要重新登录。
- 401 会清理会话并回登录页；403 进入无权限页面。无权限的页面和下拉不应主动发请求，发现请求被提前发出时先检查权限判断，而不是放宽后端。
- 保存、核销等提交按钮在请求进行中会直接返回，防止重复提交；这些只是前端保护，后端幂等和权限仍是最终边界。
- 发货/收货处理中页面每 3 秒刷新，最多约 2 分钟（40 次），也可以手动刷新；202 只表示受理，不是完成。
- 列表区分“正在加载”“暂无数据”和“加载失败”；429/503 会显示可重试提示和 `traceId`。路由切换会清理上一页错误，旧错误不应残留到新页面。
- 财务写权限仍为 `finance:write`；前端细节改动不改变 API 或权限契约。
- 重置后应清空旧会话并重新登录；不要假设旧令牌仍然有效。
- 前端构建失败先看 `npm run build` 的 TypeScript 错误；不要用 `dist/` 旧产物冒充新构建。
- 浏览器控制台出现 CORS 错误时，检查 `ERP_FRONTEND_ORIGINS` 是否包含当前地址，以及是否通过 5173 前端而不是直接打开 8080。

### 9.9 安全排错边界

- 不读取、打印、复制 `.env`、PEM、SSH 私钥或数据库连接串。
- 不在截图、日志、聊天记录中暴露密码、JWT、BCrypt 哈希或完整事件载荷。
- 不把私钥复制到前端、公共 Nacos 配置或镜像。
- 不使用 root 连接业务库；业务账号只应访问自己的 Schema。
- 不为了排错关闭鉴权、放开 8081～8085 或把控制台绑定到 `0.0.0.0`。
- 不执行全局 Docker 清理或删除其他项目数据。

### 9.10 日志脱敏检查失败

`./scripts/p6-log-check.sh` 失败时不会打印秘密值，只给出日志行号类别。默认扫描范围是六个应用、Nacos 和 Sentinel 共 8 个服务；根 `smoke.sh` 另行对全体 Compose 日志做 JWT/BCrypt/PEM 检查：

- `unredacted password assignment`：某行仍是 `password=真实值` 形式。检查对应服务本地的 `logging.pattern.console`，不要把旧泄漏改日志级别掩盖。
- `known secret`：`.env` 中某个 PASSWORD/SECRET 值出现在保留日志里。立即定位来源并清理日志，不要只删当前容器。
- `Sentinel/Nacos datasource INFO configuration`：日志输出了 datasource 的地址、namespace、dataId 或凭据字段。调整日志级别或代码，不要保留该输出。

本地 Logback 规则只对 `password=` 赋值做通用脱敏，保留 traceId 和异常堆栈；它尚未覆盖 `secretKey` 等其他敏感键。修复后重新执行脚本和 `smoke.sh`，不要通过删除历史日志文件来“通过”检查。

## 10. 15～20 分钟面试路线和可讲解问题

### 10.1 时间分配

| 时间 | 内容 | 展示什么 |
| --- | --- | --- |
| 0～2 分钟 | 定位和边界 | 学习型 ERP、6 个服务、单 VM、单节点、非生产 |
| 2～4 分钟 | 架构图 | 浏览器 → Nginx → Gateway → 服务；Nacos、Seata、RocketMQ、Redis |
| 4～7 分钟 | 销售确认 | 草稿 → 确认 → Seata AT 预占 → 订单 `CONFIRMED`；库存预占和流水 |
| 7～10 分钟 | 异步发货和应收 | 202 `PROCESSING` → 库存完成事件 → 订单 `SHIPPED` → 应收 → 两次收款 |
| 10～13 分钟 | 采购或生产 | 采购审批不提前入库；或 BOM 快照、下达、领料、完工 |
| 13～16 分钟 | Sentinel | Nacos 动态慢查询、熔断 503、网关 429、写命令无假成功 |
| 16～18 分钟 | 重置和完整性 | 只重建五个业务 Schema、保留中间件；只读核对 163 项 |
| 18～20 分钟 | 取舍和限制 | 为什么不用单体、不宣称恰好一次、不做利润、生产化还要什么 |

如果时间只有 10 分钟，压缩采购/生产，保留“销售确认 AT + 发货异步 + Sentinel + 取舍”。

### 10.2 可讲解问题

**为什么不是模块化单体？**

单体更适合这个小 ERP，但项目的目标是练习真实部署、跨服务事务和故障，所以接受 6 个服务的运维成本；不再继续拆更多服务。

**为什么只有销售确认用 Seata AT？**

预占是短操作，要求立即一致；发货/收货/财务是长流程，允许延迟，用事件驱动更符合实际。把所有调用包成全局事务会增加锁持有时间、降低可用性，也会让消息和全局提交的边界更难解释。

**为什么不在 AT 分支里直接发 MQ？**

AT 分支本地事务可能先提交，全局事务之后才决定回滚；中继若此时发送，下游可能收到最终被回滚的事件。因此确认/释放预占不写 Outbox，发货/收货单独走本地事务 + Outbox。

**Outbox 解决什么，Inbox 解决什么？**

Outbox 解决“业务提交了但消息没发出去”或“消息发了但业务没提交”的原子性；Inbox 解决重复消费。两者加上业务唯一约束，保证可恢复的最终一致，但不等于端到端恰好一次。

**eventId 和 traceId 有什么区别？**

`eventId` 是一条事件的稳定身份，用于幂等和冲突检测；`traceId` 是一条业务链路的关联标识，用于日志串联，不作为幂等键。一个 `traceId` 可以对应多个 `eventId`；重投保持 `eventId` 不变，结果事件使用新 `eventId` 但沿用 `traceId`。

**如何防止重复预占/重复出库？**

预占用 `(requestId, ownerLineId)` 和 `(ownerType, ownerId, ownerLineId)` 唯一约束；库存流水用表达式唯一索引；库存更新带数量条件和受影响行数检查；消费者用 Inbox 和业务唯一约束。不是“先查再写”。

**为什么不用数据库外键？**

服务边界要求每个服务只访问自己的 Schema，跨 Schema 不能建外键；同 Schema 也统一用逻辑外键，保持迁移和服务自治。完整性由服务事务、唯一约束、条件更新和只读核对保证。代价是直接 SQL 可以绕过校验，所以数据库账号要最小授权。

**为什么没有利润？**

没有成本核算、总账和凭证。看板的销售/采购金额是应收/应付原始金额，库存是数量合计，不是估值。生产环境要做利润，需要成本中心、计价、凭证和期末结转。

**单节点怎么解释高可用？**

不解释成高可用：这是单节点演示，没有 HA、没有集群、没有异地容灾。生产化需要多实例、Outbox 抢锁/分片、中间件集群、TLS、密钥托管、刷新令牌、数据权限和可观测性后端。

**如果消息一直失败怎么办？**

系统异常回滚并重试，超过次数进入 DLQ；先恢复依赖，再用 `rocketmq-event-tool.sh redrive` 重驱原消息，保持 `eventId` 和链路上下文。同 `eventId` 不同内容进入冲突处理，人工核查，不能改 ID 绕过。

**重置脚本能保证干净吗？**

不能承诺“整栈绝对零残留”。它只重建五个业务 Schema，保留 Nacos、Seata、Redis、RocketMQ、命名卷和日志；未消费消息可能重投。需要完全干净环境时用新卷和新 VM 快照。

## 11. P6-06 验收记录（2026-12-08）

- [x] 根 `./scripts/smoke.sh` 退出码 0（任务 `bash-dt6mp7a1`）；本次为完整 P2～P6 回归，不是只跑 P6。
- [x] P2：181 个真实请求（accounts=6、masterdata=6、bom_creates=9、forbidden=4、logout=1、concurrent_bom_pairs=3、concurrent_idempotency=ok）。P3：549 项断言（direct_orders_created=6、contacts=3、opportunities=4、followups=1）；AC-03 真实 Seata AT 回滚通过，ac03_order=12、ac03_xid=present、fixed_trace=`82e3daea9cfd989cdd336c2a7e257176`。
- [x] P4：101 个真实请求、415 项断言（salesOrder=14、purchaseOrder=5、accountingRecovery=passed、replayConflictDlq=passed、failureRetry=passed），AC-02/04/05 既有路径通过。P5：150 个真实请求、1098 项断言（purchaseOrder=7、productionOrder=5、releasedCancelOrder=6、insufficientOrder=8、dashboard=matched、inventorySummary=matched），AC-06 通过。
- [x] P6 摘要：`integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services`。163 项完整性检查 0 异常，覆盖 5 个业务 Schema、41 张要求业务表；非法逻辑引用 20 请求、168 断言，七类负例均按预期失败且无相关业务行落库，临时 `P6REF` 产品恢复为 `COMPONENT`、BOM 保持 `ACTIVE`。
- [x] P6 恢复与 Sentinel：六服务停启 77 请求、234 断言，Gateway 停止时明确为 Nginx 上游错误；Sentinel 41 请求、180 断言，动态 Nacos 延迟 4.186 秒生效，slowCalls=7、rateLimited=15，详情窗口 `{200:5,429:15}`，熔断、写命令真实失败、窗口后恢复和规则恢复均通过；终态探针 5 请求、23 断言。
- [x] 日志与 MQ：两次严格日志检查均为 `passwordAssignments=0 knownSecretHits=0 datasourceConfigLines=0`；RocketMQ 真实 CLI 收发和 Proxy 检查通过。故障注入附近出现过预期的 Proxy heartbeat WARN，最终检查通过，不将其当作业务失败。
- [x] 根 smoke 中的 P6 恢复/Sentinel 使用 `P6_RESTART_SERVICES=0`，因为恢复演练已经真实重启 Gateway/Sales；未另跑独立冷重建，不把该结果描述为第二次独立启动验证。
- [x] 构建与重置：`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 退出 0，Maven `BUILD SUCCESS`、无测试源码；宿主和镜像前端 `npm run build` 均成功（1775 模块）。reset 的 dry-run 和确认重建通过：五业务 Schema、Seata 暂停/恢复、六服务健康、Flyway、init seed 和 163 项核对通过；`erp_nacos`/`erp_seata` 表数量和 9 个命名卷未变；重置后 6 账号、57 权限、130 条角色权限关系、1 客户、1 供应商、3 产品、2 仓库、1 生效 BOM、6 库存、6 期初流水，订单/财务/预占为 0。
- [x] UI 与视觉：`p6ui-20261208072744` 为 79 PASS、0 SKIP、0 FAIL，角色分布 admin 29、sales 14、purchase 7、production 9、warehouse 11、finance 8；208 个 API 请求为 194×200、9×201、2×202、1×401、1×409、1×429，无 5xx，三个双击各只有 1 个 POST；无未处理 pageerror/console error，请求均同源 `/api`。`visual-20261208074009` 的 32 个 API 请求为 31×200 加 1 个预期 429，无其他错误，429 后恢复；中文可读，CJK 字体仅在 `/tmp` 修正，未改系统或应用，临时报告和截图不是仓库交付物。
- [x] 基础设施与终态：双入口、Gateway 路由、CORS、Nacos 7 YAML + 2 Sentinel JSON、六服务注册、MySQL 9.7.4 七 Schema、无物理外键、最小权限、回滚式 DML、注销 PTTL、Redis 故障关闭、JWT/BCrypt/PEM 日志检查、私钥仅 System、Seata/Sentinel 控制台和端口收敛均通过；16 容器 healthy。验收后快照（不是容量保证）：16 容器 running/healthy、`OOMKilled=false`；本次启动以来 `journalctl -k -b` 的 OOM 关键词无输出；`free -h` 为 9.7 GiB 总内存、5.9 GiB used、3.8 GiB available，Swap 4.0 GiB/used 411 MiB；`df -h /` 为 115G、已用 71G、可用 40G、65%。
- [x] AC-01～AC-08 的既有验收路径在本次 P2～P6 回归中通过，P6-01～P6-06 完成。边界：仓库没有单元测试源码，Maven 的 “No tests to run” 不代表单元测试通过；合法验收历史和不物理删除约束保留；普通冒烟不自动执行 `reset-demo.sh`；这是单节点学习/面试演示，无高可用、集群或异地容灾，P6 完成不等于生产级 ERP。

## 附录 A：常用命令速查

以下命令都在仓库根目录执行。`dc` 是本文为简洁定义的 Compose 函数，不是仓库脚本：

```bash
dc() {
  docker compose --env-file deploy/compose/.env -p moto-erp \
    -f deploy/compose/docker-compose.yml "$@"
}
```

```bash
# 构建
./mvnw -B clean verify
cd erp-frontend && npm ci && npm run build && cd ..

# 启动 / 停止 / 初始化
./scripts/start.sh
ERP_MAVEN_MODE=clean-verify ./scripts/start.sh
./scripts/stop.sh
./scripts/init-demo.sh

# 验收
./scripts/smoke.sh
./scripts/p4-smoke.sh
./scripts/p5-smoke.sh
./scripts/p6-smoke.sh
./scripts/p6-reference-smoke.sh
./scripts/p6-recovery-smoke.sh
./scripts/p6-sentinel-smoke.sh
./scripts/p6-state-check.sh
./scripts/p6-log-check.sh
./scripts/p6-integrity-smoke.sh
./scripts/p6-integrity-smoke.sh --list-checks
./scripts/rocketmq-smoke.sh
./scripts/sentinel-smoke.sh

# 重置
./scripts/reset-demo.sh --dry-run
./scripts/reset-demo.sh
ERP_RESET_CONFIRM="RESET MOTO-ERP BUSINESS DATA" ./scripts/reset-demo.sh

# 状态和日志
dc ps
dc logs --since 15m --tail=200 --no-color erp-gateway erp-crm-sales
dc logs --since 15m --no-color seata
curl --noproxy '*' -fsS http://192.168.1.20:8080/actuator/health
curl --noproxy '*' -fsS http://192.168.1.20:5173/api/health

# 事件工具
./scripts/rocketmq-event-tool.sh replay erp_sales <command-event-id>
./scripts/rocketmq-event-tool.sh replay erp_inventory <completed-event-id>
./scripts/rocketmq-event-tool.sh redrive erp-inventory-purchase-receipt <event-id>
```

## 附录 B：演示前检查清单

- [ ] `dc ps` 显示 16 个容器运行，关键服务健康。
- [ ] `curl --noproxy '*' http://192.168.1.20:8080/actuator/health` 返回 UP。
- [ ] 前端 5173 和 Gateway 8080 同时绑定 `192.168.1.20` 与 `10.13.13.5`。
- [ ] `./scripts/init-demo.sh` 已执行，`CU-001`、`SU-001`、`MAT-001`、`MAT-002`、`FG-001`、`WH-001`、`WH-002`、`FG-001` V1 BOM 存在。
- [ ] 六个演示账号可以登录，密码来自本地 `.env`，没有在屏幕或文档中打印。
- [ ] AT 故障开关为关闭。
- [ ] Nacos 动态配置中的 `slow-query-delay-ms` 为 0。
- [ ] 没有正在运行的 `smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh`、`p6-smoke.sh`、`p6-recovery-smoke.sh`、`p6-sentinel-smoke.sh` 或 `reset-demo.sh`。
- [ ] `./scripts/p6-integrity-smoke.sh` 通过，或已记录并解释历史异常；`p6-state-check.sh` 与 `p6-log-check.sh` 通过。
- [ ] 演示环境是受控 VM，不使用真实客户数据，不把 `.env`、密钥或数据库凭据投屏。
