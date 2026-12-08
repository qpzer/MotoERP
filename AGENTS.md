# MotoERP 开发代理指南

本文件面向首次接触本仓库的编码代理。项目文档、业务注释和用户提示以中文为主；代码标识符使用英文，面向用户的后端/前端消息通常使用中文。修改本文涉及的命令、端口、模块边界或工作流时，应同步更新本文和对应的 `.doc/` 文档。

## 1. 项目概览与当前状态

MotoERP 是用于学习 Spring Cloud Alibaba、中间件部署和分布式业务一致性的轻量 ERP，也是可重复启动、初始化和故障演示的面试项目。它不是生产级 ERP：首版限定单公司、单租户、人民币单币种，不包含多语言、退货、部分出入库、多级 BOM、总账、成本核算、Kubernetes 或中间件高可用。

当前完成状态以 `.doc/05-todo.md` 为准：

- 阶段 0（需求与设计）、阶段 1（技术兼容性与真实中间件链路）、阶段 2（认证权限、基础资料、前端框架）、阶段 3（CRM、销售订单、Seata AT 库存预占）、阶段 4（采购、异步出入库、财务及 MQ 容错）、阶段 5（轻量生产、库存与会计看板）和阶段 6（Sentinel、运维脚本、演示手册与前端细节）均已完成。2026-12-08 根 `./scripts/smoke.sh` 退出码 0，P6-01～P6-06 通过；P6 完成只覆盖当前单节点学习/面试演示范围，不表示生产级 ERP 或高可用部署。
- 当前业务功能包括：登录/注销/当前用户、RS256 JWT、RBAC、用户与角色管理、客户、供应商、产品、仓库、单层 BOM、生产订单与 BOM 材料快照、下达/取消、整单领料/完工、联系人、商机、跟进、销售与采购订单、销售确认/取消、异步发货/收货、库存出入库及流水、库存汇总、应收应付、分次收付款核销、会计看板，以及对应 Vue 页面。
- 阶段 4 已具备业务 Outbox 中继、固定消费组、Inbox 幂等和故障演示脚本；阶段 5 的生产订单使用 Inventory 本地事务，不写 Outbox、RocketMQ 或财务记录。阶段 6 已落地并通过网关限流、客户查询慢调用熔断、版本化 Nacos 规则、只读完整性核对、重置脚本、P6 专项冒烟和 `06-demo-runbook.md`；验收记录见 `.doc/05-todo.md` 第 8 节、`.doc/04-deployment-and-security.md` 第 19 节和 `.doc/06-demo-runbook.md` 第 11 节。
- **建表不等于已有 Controller、Service、事件流程或 UI**；迁移和验收状态必须以实际运行结果为准。
- `erp-frontend/src/views/DemosView.vue` 是中间件学习说明页，不是实时健康面板，也不会伪造后续业务结果。

权威设计文档：

| 文件 | 内容 |
| --- | --- |
| `.doc/01-requirements.md` | 项目范围、角色、业务约束、验收场景和非目标 |
| `.doc/02-architecture.md` | 服务边界、技术版本、调用链、事务与部署拓扑 |
| `.doc/03-data-api-consistency.md` | ER、逻辑外键、状态机、API、事件、幂等和并发规则的权威定义 |
| `.doc/04-deployment-and-security.md` | VM 基线、Compose、启动顺序、安全边界和验收记录 |
| `.doc/05-todo.md` | 阶段 0 及 P1～P6 的实际完成状态、后续任务和阶段出口 |
| `.doc/06-demo-runbook.md` | 启动、演示、故障注入、重置、完整性核对和面试讲解手册；P6-06 验收记录在其末尾 |

变更服务边界、状态机、事务边界或事件契约时，先更新并评审设计文档，再修改实现与待办；不要凭代码中的依赖或已建表推断功能已完成。

## 2. 技术栈与关键配置

### 后端与中间件

- JDK 25，Maven Wrapper 3.3.4 驱动 Maven 3.9.11；必须使用项目根目录的 `./mvnw`，核心版本集中由根 `pom.xml` 管理。
- Spring Boot 4.0.10、Spring Cloud 2025.1.5、Spring Cloud Alibaba 2025.1.0.0。
- Gateway 使用 Spring Cloud Gateway WebFlux；其余服务使用 Spring MVC，不要混用两种 Web 技术栈。
- MyBatis-Plus 3.5.17、Flyway 11.14.1、MySQL Connector/J 26.10.0。
- Nacos 3.1.1 负责注册发现和配置，Namespace 为 `erp-local`，Group 为 `MOTO_ERP`。
- Seata 2.5.0、RocketMQ 5.3.1、Sentinel 1.8.9、Redis 8.2.2、MySQL 9.7.4。
- 链路使用 Micrometer Tracing + OpenTelemetry 和 W3C `traceparent`；首版只要求日志关联，没有 APM 后端。
- Sentinel Dashboard 特意在独立 Java 8 容器运行；不要因此降低业务服务的 JDK 25 基线。

### 前端

- Vue 3.5.47、TypeScript 5.9.3、Vite 7.3.8、Element Plus 2.14.9、Pinia、Vue Router、Axios。
- 前端 Docker 构建使用 Node 26.13.0；`package-lock.json` 必须保留并与 `package.json` 同步。
- TypeScript 开启 `strict`、`noUnusedLocals`、`noUnusedParameters`、`noFallthroughCasesInSwitch` 和 `noEmit`。
- 生产环境由 Nginx 1.28.0 托管静态文件并反向代理 Gateway。

### 关键文件

| 路径 | 作用 |
| --- | --- |
| `pom.xml`、`.mvn/wrapper/maven-wrapper.properties`、`mvnw` | Maven 聚合模块、统一版本、Wrapper 与 JDK 25 编译基线 |
| `erp-*/pom.xml` | 各后端模块依赖、主类与 Boot 打包配置 |
| `erp-*/src/main/resources/application.yml` | 服务端口、Nacos、MySQL、Redis、Seata/RocketMQ、Actuator 和日志配置 |
| `deploy/nacos/config/` | 版本化的共享及各服务 Nacos 配置；Data ID 为 `moto-erp-common.yaml`、`${spring.application.name}.yaml`，以及网关/Sales 两个 Sentinel 规则 JSON |
| `deploy/mysql/checks/integrity.sql` | 只读完整性核对 SQL，当前 163 项检查；只报告异常，不补删数据 |
| `scripts/p6-*.sh`、`scripts/reset-demo.sh` | P6 专项冒烟、非法引用负例、恢复/状态/日志/完整性检查和业务数据重置；冒烟、负例、恢复和重置会写数据或停启服务，状态/日志/完整性核对只读，但也不应与停启脚本并发 |
| `erp-frontend/package.json`、`package-lock.json`、`tsconfig.json` | 前端脚本、锁定依赖和严格类型检查 |
| `erp-frontend/vite.config.ts` | 开发服务器及 `/api` 代理 |
| `erp-*/Dockerfile`、`erp-frontend/Dockerfile` | 应用镜像构建；后端复制已构建 jar，前端为 Node → Nginx 多阶段构建 |
| `deploy/compose/docker-compose.yml` | Compose 总入口，include 另外三个片段 |
| `deploy/compose/.env.example` | 本地秘密和部署变量模板；真实 `.env` 不得提交 |
| `deploy/nginx/default.conf` | 同源 `/api` 代理、`/api/health` 别名和 SPA fallback |

子模块不得自行覆盖 Spring Boot/Cloud/SCA 核心版本。MySQL 等部署镜像使用明确版本，MySQL 还固定了 RepoDigest；不要改成 `latest` 或漂浮的大版本标签。

## 3. 模块划分与运行时架构

| 模块 | 默认容器端口 | 自有 Schema | 职责与当前实现 |
| --- | ---: | --- | --- |
| `erp-common` | 无 | 无 | 统一响应/异常、分页、JWT 技术配置、链路、事件信封、请求幂等组件；不放业务实体或共享 Mapper |
| `erp-gateway` | 8080 | 无 | 路由、CORS、JWT 初验、Redis 注销 `jti` 检查、统一网关错误、Sentinel 网关限流 |
| `erp-system` | 8081 | `erp_system` | 登录、JWT 签发/注销、当前用户、动态菜单、用户/角色/权限 |
| `erp-crm-sales` | 8082 | `erp_sales` | 客户、联系人、商机、跟进、销售订单、AT 预占编排、异步发货结果处理、客户查询慢调用熔断 |
| `erp-purchase` | 8083 | `erp_purchase` | 供应商、采购订单、审批/取消、异步收货及结果处理 |
| `erp-inventory-mes` | 8084 | `erp_inventory` | 产品、仓库、单层 BOM、生产订单（BOM 快照、下达/取消、整单领料/完工）、库存、预占、出入库、流水、库存汇总及固定演示期初 |
| `erp-accounting` | 8085 | `erp_accounting` | 完成事件生成应收应付、分次收付款、核销、结算历史及会计看板汇总 |

另外，`erp-frontend` 不是 Maven 模块，而是独立 Vue 工程。完整部署包含 6 个应用服务、前端 Nginx，以及 MySQL、Redis、Nacos、Seata TC/Console、RocketMQ NameServer/Broker/Proxy、Sentinel，共 16 个容器。

### 调用与路由

- 浏览器只访问前端同源 `/api`；Nginx 保留 `/api` 前缀并转发到 `erp-gateway:8080`。
- Gateway 通过 `lb://<服务名>` 和 Nacos 发现服务，不在代码中硬编码容器或 VM 下游地址。
- `/api/auth/**` 使用 `StripPrefix=1`；`/api/system/**`、`/api/crm/**`、`/api/sales/**`、`/api/purchase/**`、`/api/inventory/**`、`/api/mes/**`、`/api/accounting/**` 使用 `StripPrefix=2`。因此业务 Controller 的映射不包含外部 `/api/<域>` 前缀，例如客户 Controller 是 `/customers`。
- 服务间同步调用使用 OpenFeign；销售确认和已确认订单取消的库存预占/释放使用 Seata AT。`SalesOrderGlobalTransactionService` 的全局事务入口位于幂等组件及其本地事务外层，草稿取消只用本地事务。Feign 透传 JWT、traceparent 和 starter 自带的 Seata XID。
- 长流程采用“本地事务 + Outbox → RocketMQ → 消费者本地事务 + Inbox”。Sales、Purchase、Inventory 有 Outbox/Inbox，Accounting 只消费完成事件；发货/收货由库存结果事件驱动终态，重投使用持久化信封和 eventId。公共技术组件在 `erp-common/event`，业务载荷仍归属各服务。
- 生产订单在 `erp-inventory-mes` 本地事务内完成下达/取消、整单领料和整单完工，不写 Outbox 或 RocketMQ，也不生成财务记录。权限上 `PRODUCTION` 使用 `mes:order:menu/read/write`；`FINANCE` 的 `dashboard:read` 可调用库存汇总，但库存明细、预占和流水仍只允许 `inventory:stock:read`。看板由会计汇总与库存汇总 API 组合，不跨 Schema Join，不计算利润或成本。
- Sentinel 规则以 `deploy/nacos/config/erp-gateway-sentinel-flow.json` 和 `erp-crm-sales-sentinel-degrade.json` 为基线，分别限制 `GET /api/crm/customers/{id}` 每 10 秒 5 次（网关 429 `COMMON_RATE_LIMITED`）和 `erp-sales:customer:query` 慢调用熔断（Sales 503 `DEPENDENCY_UNAVAILABLE`）。业务写命令没有返回假成功的降级。Dashboard 只用于观察，不自动把修改持久化回 Nacos。
- 前端开发服务器监听 `127.0.0.1:5173`，`/api` 代理到 `http://127.0.0.1:8080`，`/api/health` 特判为 Gateway readiness。生产 Nginx 使用 Docker DNS `127.0.0.11 valid=5s ipv6=off` 和变量 `proxy_pass` 在请求时解析 `erp-gateway`，Gateway 容器被重建并更换 IP 后无需 reload Nginx；同源 `/api` 前缀不变。

### 数据所有权与一致性

- 一个 MySQL 实例中有 5 个业务 Schema，加 `erp_nacos` 和 `erp_seata`，共 7 个。每个服务只能访问自己的 Schema，禁止跨 Schema Join、共享实体、直接写其他服务数据。
- 所有项目自建表关系使用**逻辑外键**，包括同 Schema 关联；不要添加数据库 `FOREIGN KEY`。保留主键、非空、唯一、CHECK 和显式索引，由服务事务校验目标存在、类型、归属和状态。
- 各服务独立维护自己的 `src/main/resources/db/migration`。当前最高版本为 System V1、Sales V4、Purchase V3、Inventory/MES V7、Accounting V2。已执行 migration 不原地修改，新增变更使用下一版本文件。V5 支持同订单多行预占，V6 增加持久化 `message_key`，V7 将库存指令唯一索引细化为包含行号的表达式索引。
- Sales 和 Inventory 的 `EarlyFlywayConfiguration` 在 Seata 包装 DataSource 前，通过原始 JDBC 连接执行本服务 migration，以确保 `undo_log` 已存在；不要删除这一启动顺序约束。
- 表名使用小写蛇形和服务前缀，如 `crm_customer`、`inv_stock`、`fin_receivable`；主键为 `id BIGINT`，业务编码单独唯一。状态使用大写字符串。
- 金额使用 `BigDecimal` / `DECIMAL(18,2)`，数量使用 `DECIMAL(18,3)`；金额由服务端计算。时间按 UTC 存储，接口按 ISO-8601 契约处理。
- 不提供主数据、单据和历史记录的物理删除；使用停用、取消或归档。状态迁移和更新必须处理 `version` 或等价条件更新，冲突返回 409。
- 库存设计的不变量为 `on_hand >= 0`、`reserved >= 0`、`on_hand - reserved >= 0`，库存变更使用带数量条件的 UPDATE 并检查影响行数，不能先查后无条件覆盖。

## 4. 代码组织与开发约定

### Java / Spring

典型包结构为：

```text
src/main/java/com/motoerp/<服务包>/
├── controller/   # HTTP 协议、参数校验、权限注解、响应包装
├── service/      # 业务规则、事务、状态迁移
├── domain/       # 本服务 MyBatis-Plus 实体
├── mapper/       # BaseMapper 或明确的自定义 SQL
├── api/          # 请求/响应 DTO，通常集中为 *Dtos 中的 record
├── config/       # MapperScan、安全、Feign、Flyway 等配置
└── messaging/    # 当前或后续消息技术组件
```

- 遵循现有代码风格：4 空格缩进、构造器注入、显式类型或局部 `var` 按周边代码选择、不使用 Lombok。实体是本服务的普通 Java Bean；DTO 多为 Java record。
- `erp-common` 通过 `META-INF/spring/org.springframework.boot.autoconfigure.AutoConfiguration.imports` 注册自动配置；新增公共自动配置时必须同步注册。不要把跨服务业务 DTO、实体或 Mapper 放进 common。
- Controller 使用 `@Validated`、Jakarta Validation 和 `@PreAuthorize`。类级读权限与方法级写权限是现有模式；前端隐藏按钮不能替代后端授权。
- 成功响应通过 `ApiResponses` / `ApiResponse<T>` 返回，业务失败使用 `BusinessException`，统一结构包含 `code`、`message`、`data`、`traceId`。参数错误 400、未认证 401、无权限 403、不存在 404、状态/幂等/库存冲突 409、依赖不可用 503；不要用 HTTP 200 包装业务失败。
- 列表页码从 1 开始，单页大小限制为 100，`sort` 使用服务端白名单。更新主数据需要当前 `version`。
- 当前创建主数据和 BOM 状态动作使用 `IdempotencyService`，身份为“认证用户 + operation + Idempotency-Key”。Key 允许 8～128 位字母、数字、点、冒号、下划线或连字符；同 Key 同请求返回首次快照，同 Key 不同请求冲突，处理中返回冲突。首次创建返回 201，完成后的重放返回 200。
- 不记录密码、BCrypt 哈希、Authorization/JWT、私钥、数据库连接串或完整敏感事件载荷。日志应保留 `traceId`，业务链按需补充业务单号、eventId、XID。
- 六个应用在各自本地 `application.yml` 的 `logging.pattern.console` 中把 `password=...` 通用替换为 `******`，同时保留 traceId、时间、线程和异常堆栈。选择本地而不是 Nacos 公共配置，是因为 Nacos 故障时远程配置不可用。该规则只覆盖 `password` 赋值，尚未扩展到 `secretKey` 等其他敏感键，不能据此宣称全部秘密都已脱敏。
- Sentinel 资源名和阻挡处理属于代码契约：网关 `BlockRequestHandler` 返回 429 `COMMON_RATE_LIMITED`；Sales 的 `@SentinelResource("erp-sales:customer:query")` 通过 `blockHandler` 抛出 503 `DEPENDENCY_UNAVAILABLE`。演示慢查询延迟由 `@RefreshScope` 属性控制，默认 0，非演示模式下强制为 0，不得把它接成写命令的降级。

### Vue / TypeScript

- 使用 Vue Composition API 和 `<script setup lang="ts">`。现有风格为 2 空格缩进、单引号、无分号、必要的尾随逗号；Element Plus 组件显式导入。
- `src/api/` 封装 HTTP 与类型，`src/stores/` 放 Pinia 状态，`src/router/` 放静态页面映射和权限守卫，`src/views/`、`src/layouts/`、`src/components/` 放页面与复用组件，`src/auth/` 和 `src/utils/` 放会话及通用工具。
- Axios 实例的 `baseURL` 固定为同源 `/api`，超时 15 秒。不要在浏览器代码保存各微服务地址或中间件凭据。
- JWT 存在当前标签页的 `sessionStorage`，键为 `moto-erp.access-token`；请求拦截器添加 Bearer Token，401 统一清理会话并回登录页。
- 菜单来自 `/auth/me` 返回的后端数据，静态路由只负责页面映射；路由、按钮和数据下拉都需按权限加载，不能向无权限接口主动发请求，后端仍是最终授权方。
- 创建/状态操作通过 `src/utils/idempotency.ts` 生成并复用幂等键，错误提示保留可追踪的 `traceId`。客户、供应商、产品和仓库共用 `components/masterdata/MasterDataPage.vue` 的配置驱动模式。
- P6 前端细节：保存/核销等提交入口在请求进行中直接返回，防止重复提交；无权限的页面或下拉不主动发请求；异步发货/收货提示“最多约 2 分钟自动刷新”，实际由 `utils/polling.ts` 每 3 秒、最多 40 次控制；列表区分加载中、空数据和加载失败；429/503 统一展示可重试提示和 `traceId`；`AppLayout` 在路由变化时清理上一页错误。财务写权限仍为 `finance:write`，这些细节不改变任何 API 或权限契约。

### Shell 与部署脚本

- 脚本使用 Bash，通常启用 `set -euo pipefail`，通过 `BASH_SOURCE` 定位仓库根目录；`preflight.sh` 为汇总所有检查而有意使用 `set -uo pipefail`。
- 集成脚本内嵌 Python 只使用标准库，不要无必要引入新的 Python 包。
- 修改脚本后至少执行 `bash -n scripts/*.sh`；涉及启动、数据或网络的行为还需在目标 VM 做真实验证。

项目没有配置 Checkstyle、Spotless、ESLint 或 Prettier，也没有自动格式化命令；以相邻源码为准，不要自行引入一套新风格。

## 5. 构建与本地开发命令

### 后端

需要 JDK 25；Wrapper 会按 `.mvn/wrapper/maven-wrapper.properties` 下载/使用 Maven 3.9.11。

```bash
# 全量干净构建、测试阶段与打包
./mvnw -B clean verify

# 部署脚本的默认快速构建方式（跳过测试）
./mvnw -B -DskipTests package

# 单模块及其依赖模块，例如 CRM/Sales
./mvnw -B -pl erp-crm-sales -am verify
```

Boot 应用 jar 位于各模块 `target/`。后端镜像构建依赖这些已生成的 jar，因此先完成 Maven 构建，再构建应用镜像。

### 前端

```bash
cd erp-frontend
npm ci                 # 按锁文件安装依赖
npm run dev            # Vite 开发服务器
npm run build          # vue-tsc --noEmit && vite build
npm run preview        # 预览生产构建
```

`npm run build` 是现有唯一的标准前端验收构建；产物写入 `erp-frontend/dist/`。开发代理只解决浏览器到 Gateway 的转发，不会启动 Nacos、MySQL 或任何后端服务。

## 6. 测试与验收策略

当前仓库**没有** `src/test` 测试源码、JUnit/Mockito 测试依赖、前端单元测试或浏览器测试工程，`package.json` 也没有 `test`/`lint` 脚本。因此 Maven 显示 “No tests to run” 不代表业务行为已经由单元测试覆盖，不能声称存在 `npm test`。

行为验收以真实环境和脚本为主：

```bash
# 完整栈启动后执行；内部会调用 RocketMQ、Sentinel 以及 P6 的完整性/恢复/限流/日志脚本
./scripts/smoke.sh

# 也可分别做业务或基础设施专项验收
./scripts/p4-smoke.sh
./scripts/p5-smoke.sh
./scripts/rocketmq-smoke.sh
./scripts/sentinel-smoke.sh

# P6 专项：组合运行、非法引用负例、六服务停启恢复、Sentinel 实际断言、规则状态、日志和只读完整性
./scripts/p6-smoke.sh
./scripts/p6-reference-smoke.sh
./scripts/p6-recovery-smoke.sh
./scripts/p6-sentinel-smoke.sh
./scripts/p6-state-check.sh
./scripts/p6-log-check.sh
./scripts/p6-integrity-smoke.sh
```

`smoke.sh` 要求 16 个项目容器都在运行，并检查两个 VM 入口、Gateway 路由、认证/注销、RBAC、CORS、Nacos 注册配置与两份 Sentinel JSON 规则、7 个 Schema、migration、无物理外键、索引、最小权限账号、回滚式 DML 探针、主数据/BOM、并发幂等、日志脱敏、私钥隔离及端口收敛，最后运行 P6 组合冒烟并复核 16 个容器健康。

注意：

- 冒烟不是只读测试。它会通过真实 API 创建或更新固定 `SMOKE-` 数据、用户/角色与 BOM，发送真实 RocketMQ 消息，停止并重启六个应用服务，并保留必要的停用记录；不要在非演示环境随意执行。
- `smoke.sh` 还覆盖 CRM、销售/采购订单、生产订单、BOM 快照、库存期初/预占/释放/出入库流水、取消与确认重放、库存不足整单回滚、AC-03 的真实 Seata AT 回滚、XID/traceId 日志关联，以及 AC-02、AC-04、AC-05 的发货收货、应收应付、分次核销、事件重放、服务停启和 DLQ 恢复；P5 的权限边界、看板对账和 AC-06 由 `p5-smoke.sh` 及完整冒烟覆盖。`p4-smoke.sh` 会停启 Accounting 并暂停/恢复 MySQL，只能在演示 VM 执行；`rocketmq-event-tool.sh` 用于受控的 Outbox 重投和 DLQ 原消息重驱。
- `p6-reference-smoke.sh` 用真实认证 API 验证非法逻辑引用被拒绝：采购不存在供应商/仓库/产品、生产订单使用原材料类型产品、联系人客户不存在、应收/应付结算目标不存在；断言错误码、`traceId` 和相关表行数前后不变。生产负例会创建临时 `COMPONENT` 产品和 `ACTIVE` BOM，再临时改为 `RAW_MATERIAL`，并在 `finally` 恢复 `COMPONENT`；合法的产品/BOM 历史保留，不物理删除。脚本被强杀时需要检查 `P6REF-PRODUCT-*` 是否仍为 `RAW_MATERIAL` 并手工恢复。
- P6 脚本的执行边界：`p6-smoke.sh` 先做只读完整性核对，再运行非法逻辑引用写入负例（根 smoke 的 P6 摘要包含 `reference=pass`），然后停启六个服务并真实断言 503（gateway 停止时是 Nginx 502/503/504，不是 gateway 自己返回 503），随后以 `P6_RESTART_SERVICES=0` 执行 Sentinel 场景（恢复演练已经真实重启过 Gateway/Sales），最后做状态、日志和终态探针。`p6-sentinel-smoke.sh` 独立运行默认重建 Gateway/Sales。普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关；`reset-demo.sh` 会重建五个业务 Schema，必须显式确认。
- P6 的冒烟、非法引用负例、恢复和 Sentinel 脚本会写验收数据或停启服务，不能与 `smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh`、`reset-demo.sh` 或其他压测并发执行；状态、日志和完整性核对本身只读，但也不要在停启或重置期间运行。
- 前端变更除 `npm run build` 外，还应通过真实浏览器和 Gateway 验证登录、动态菜单、403、表单/状态操作、401/409/429/503 提示，并检查浏览器控制台和网络请求。仓库没有可重复运行的 UI 自动化测试文件。
- 异常路径、重复请求、并发冲突和故障恢复是明确验收内容，不能只验证成功路径。完成标准见 `.doc/05-todo.md`。

## 7. 部署与运维流程

目标环境是特定 VMware/Ubuntu 24.04 x86-64 演示 VM，基线为 4 vCPU、约 10 GiB 内存、Docker Compose。System 容器限额经 P3 内核 OOM 证据调整为 448 MiB，JVM 堆仍为 128 MiB、Metaspace 128 MiB；不要降回 320 MiB。Purchase/Accounting 经 P4 内核 OOM 和临界用量证据调整为 512 MiB，JVM 堆与 Metaspace 不变。部署不是通用的任意本机一键启动：脚本要求本机存在 `192.168.1.20` 和 `10.13.13.5`，检查固定 MySQL 镜像摘要、命名卷、端口、NTP、密钥和至少 5 GiB 根盘剩余空间。

首次准备与完整启动：

```bash
cp deploy/compose/.env.example deploy/compose/.env
# 在本地 .env 中替换所有 replace-with* 占位符；不要提交、打印或传输真实值

ERP_MAVEN_MODE=clean-verify ./scripts/start.sh
./scripts/smoke.sh
```

`start.sh` 会依次执行安全准备和 preflight、Maven 构建、镜像构建、基础设施与应用健康检查、演示数据初始化。`scripts/prepare-security.sh` 和 `scripts/preflight.sh` 已被入口调用，无需重复执行；也可在排错时单独运行。`preflight.sh` 还会渲染 Compose 配置，检查全部 16 个服务都定义了日志轮转（`max-size`/`max-file`）、内存/CPU 限额和 healthcheck；这些限额是现有基线，不要杜撰新的内存额度。

- `ERP_MAVEN_MODE` 仅接受 `package`（默认，`-DskipTests package`）、`verify` 或 `clean-verify`。
- 启动会重启本项目的 MySQL/Nacos 以验证持久化，会构建镜像、启动容器并写入演示账号和基础资料；只应在确认的项目 VM 中运行。
- `deploy/nacos/init/bootstrap.sh` 每次启动发布 7 个 YAML 和 2 个 Sentinel 规则 JSON，并逐个读回检查；仓库中的 `deploy/nacos/config/` 是规则基线，Dashboard 手工修改不构成持久化。
- `scripts/init-demo.sh` 通过管理员认证 API 幂等创建 `CU-001`、`SU-001`、3 个产品、2 个仓库、一个 FG-001 生效 BOM，再调用 Inventory 的固定演示命令创建 6 条期初库存及流水。期初命令要求 `ERP_DEMO_OPENING_STOCK_ENABLED=true` 和管理员 `demo:stock:write`，不接受任意产品/仓库/数量；不创建后续订单或财务事件。
- 演示账号为 `admin`、`sales`、`purchase`、`warehouse`、`production`、`finance`，密码来自本地 `ERP_DEMO_*` 变量。变量只初始化不存在的账号；已有账号改密须通过 ADMIN 用户管理接口。

外部入口：

| 组件 | 地址 |
| --- | --- |
| 前端 | `http://192.168.1.20:5173`、`http://10.13.13.5:5173` |
| Gateway | 同两个地址的 `8080` 端口 |
| Nacos Console | VM `127.0.0.1:8848`，SSH 隧道访问 |
| Seata Console | VM `127.0.0.1:7091`，SSH 隧道访问 |
| Sentinel Dashboard | VM `127.0.0.1:8858`，SSH 隧道访问 |

MySQL、Redis、RocketMQ、Seata TC 和业务服务 8081～8085 不向两个 VM 外部地址发布。隧道命令见 `deploy/security/README.md`。Nacos 宿主 8848 映射的是容器 Console 8080，不是内部 Server 8848；Seata Console 与 TC 也是不同容器和端口。

停止但保留数据：

```bash
./scripts/stop.sh
```

该脚本只停止 Compose 项目 `moto-erp` 的容器，保留项目命名卷，不触碰旧的非项目 `mysql` 容器或卷。

重建演示业务数据：

```bash
./scripts/reset-demo.sh --dry-run
ERP_RESET_CONFIRM="RESET MOTO-ERP BUSINESS DATA" ./scripts/reset-demo.sh
```

`reset-demo.sh` 只停止六个业务容器、暂停 Seata TC、删除并重建五个业务 Schema，然后由标准服务 Flyway 迁移、`init-demo.sh` 播种并运行只读完整性核对。它保留 `erp_nacos`、`erp_seata`、9 个项目命名卷、Redis、RocketMQ、Nginx 前端和其他 Docker 项目，不使用 `docker system prune`。账号检查只是对每个业务账号执行 `SELECT 1`，证明能连接重建后的本 Schema，不是跨 Schema 连接失败测试；跨 Schema 授权元数据由以 root 执行的 `smoke.sh` 检查。Nacos 配置和中间件健康需要在重置完成后运行 `p6-state-check.sh` 和 `smoke.sh` 复核。Broker 存储保留意味着重置前未消费的消息可能在服务重启后重投，应在消息队列相对安静时重置。`reset-demo.sh` 与 `start.sh` 共用 `/tmp/moto-erp-start.lock`，不能并发执行；普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关。

## 8. 安全注意事项

- 真实秘密仅放在被忽略的 `deploy/compose/.env`；RSA 密钥仅放在被忽略的 `deploy/security/keys/`。不要读取后打印、复制到前端、写入 Nacos 公共配置、提交到 Git 或嵌入镜像。
- `prepare-security.sh` 只在密钥对同时不存在时生成 3072 位 RSA 密钥，私钥权限 600、公钥 644；只有一个文件或配对失败时停止，不擅自删除重建。脚本只把精确匹配旧组合的演示前端 Origin 迁移到 `192.168.1.20`，不输出或覆盖自定义 Origin。
- 只有 `erp-system` 挂载 JWT 私钥并签发 RS256 Token；Gateway 和其他业务服务只挂载公钥。System 容器 UID/GID 必须与宿主私钥所有者一致。
- JWT 校验 issuer `moto-erp`、audience `moto-erp`、签名和有效期，默认 120 分钟。Gateway 用 Redis `erp:auth:revoked:{jti}` 检查注销，Redis 故障时对受保护请求失败关闭并返回 503。
- 每个业务服务独立执行权限校验。已签发 Token 中的权限可沿用至过期；首版没有刷新 Token、全用户强制失效或密钥轮换。
- CORS 只允许配置的两个前端 Origin，不使用 `*`。首版 HTTP 仅限受控内网演示，不是 TLS/公网生产方案；`sessionStorage` 方案仍需防范 XSS。
- Actuator 仅暴露 `health,info`，健康详情关闭；不要开放 `env`、`configprops`、`heapdump`。
- 每个 MySQL 应用账号只有本 Schema 的必要 migration/DML 权限，无跨 Schema 或 `GRANT OPTION`；业务连接不得使用 root。
- Nacos、Seata、Sentinel 使用本地非默认凭据。Sentinel 密码为上游默认值或占位符时拒绝启动。RocketMQ 首版没有 ACL，仅依靠 Compose 内网隔离。
- Sentinel 的网关限流和 Sales 慢调用熔断规则保存在版本化 Nacos JSON 中；Dashboard 只用于观察。写命令没有假成功 fallback，限流返回 429 `COMMON_RATE_LIMITED`，熔断返回 503 `DEPENDENCY_UNAVAILABLE`，两者都带有效 `traceId`。
- 六个应用在本地 Logback 配置中对 `password=` 赋值做通用脱敏并保留异常堆栈；`scripts/p6-log-check.sh` 默认严格扫描六个应用、Nacos 和 Sentinel 共 8 个服务的全部保留日志，不允许把旧泄漏降级为 WARN。`smoke.sh` 另行对全体 Compose 日志做 JWT/BCrypt/PEM 检查。该规则尚未覆盖 `secretKey` 等其他敏感键，新增日志时仍须主动避免输出秘密。
- `deploy/seata/lib/mysql-connector-j-9.7.0.jar` 和 `deploy/sentinel/sentinel-dashboard-1.8.9.jar` 是有意跟踪的构建输入，并有 `.sha256` 文件；不要被全局 `*.jar` 忽略规则误删，更新时必须同步校验值并真实验收。

## 9. 修改与交付检查清单

1. 先查 `.doc/05-todo.md` 判断功能是否属于当前阶段，再查 `03-data-api-consistency.md` 的状态机和契约。
2. 后端至少运行相关模块及依赖的 `./mvnw -B -pl <模块> -am verify`；共享代码或多模块变更运行 `./mvnw -B clean verify`。
3. 前端运行 `npm run build`；脚本运行 `bash -n scripts/*.sh`；涉及运行行为时在目标 VM 做真实 API/UI/中间件验收，并覆盖失败与重复场景。P6 脚本还会写验收数据或停启服务，不能在普通开发机上随意执行。
4. 不为了减少失败而删除已承诺服务、绕过安全检查、伪造写操作成功、跳过必要 migration 或静默降低 JDK/中间件版本。
5. 不提交 `.env`、PEM/私钥、`target/`、`dist/`、`node_modules/`、日志、临时截图或本地缓存。
6. 默认分支为 `main`，远端使用 `git@github.com:qpzer/MotoERP.git` 的 SSH 认证。只在用户明确授权的交付节点提交/推送，不强制推送，不自动创建 PR，不读取 SSH 私钥。
7. 若实现改变了设计、命令、端口、版本、权限或完成状态，同步更新 `.doc/` 和本文件，避免把规划记录为已验收结果。
