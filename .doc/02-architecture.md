# MotoERP 架构设计规格

- 文档状态：已确认
- 需求依据：`01-requirements.md`
- 数据、接口和事务细节：`03-data-api-consistency.md`

## 1. 架构目标与原则

1. 服务数量受控，优先保证业务边界和演示价值，不按每张表拆服务。
2. 同步调用只用于需要立即知道结果的短操作；长流程使用事件驱动。
3. 数据库按服务隔离，禁止跨服务查表、共享实体或直接修改其他服务数据。
4. Seata AT 与 RocketMQ 用于不同一致性场景，不将所有调用包装成全局事务。
5. 所有异步业务均假设消息可能重复、延迟或乱序，不假设“恰好一次”。
6. 首版采用单节点中间件和单实例应用，保留未来扩展空间，但不提前实现集群复杂度。
7. 兼容性验证先于业务扩张，任何临时探测接口在阶段 1 结束前移除。

## 2. 应用服务边界

| 应用服务 | 默认容器端口 | 数据 Schema | 核心职责 |
| --- | ---: | --- | --- |
| `erp-gateway` | 8080 | 无 | 路由、JWT 初验、注销检查、跨域、网关限流 |
| `erp-system` | 8081 | `erp_system` | 登录、用户、角色、权限、菜单、JWT 签发 |
| `erp-crm-sales` | 8082 | `erp_sales` | 客户、联系人、商机、跟进、销售订单、发货指令 |
| `erp-purchase` | 8083 | `erp_purchase` | 供应商、采购订单、收货指令 |
| `erp-inventory-mes` | 8084 | `erp_inventory` | 产品、仓库、库存、预占、流水、BOM、生产订单 |
| `erp-accounting` | 8085 | `erp_accounting` | 应收、应付、收付款核销、财务查询 |

补充基础设施包括 MySQL、Redis、Nacos、Seata Server、RocketMQ、Sentinel Dashboard 和前端 Nginx。它们是部署组件，不计入上述 6 个应用服务。

### 边界规则

- 客户归 CRM 与销售服务，供应商归采购服务，不抽取泛化的“合作伙伴服务”。
- 产品、BOM、库存和生产归库存与轻量生产服务，避免首版再拆产品中心和 MES。
- 采购订单不直接写应付，销售订单不直接写应收；会计根据完成事件入账。
- 发货指令由销售服务管理，收货指令由采购服务管理；实际库存变更只能由库存服务执行。
- 网关不做订单编排，不调用多个业务服务拼接业务事务。
- 库存服务不通过 Feign 反向调用销售、采购或会计，避免同步循环依赖。

## 3. 总体调用视图

```mermaid
flowchart LR
    U[浏览器] --> F[Vue 3 前端 / Nginx]
    F --> G[erp-gateway]
    G --> SYS[erp-system]
    G --> SALES[erp-crm-sales]
    G --> PUR[erp-purchase]
    G --> INV[erp-inventory-mes]
    G --> FIN[erp-accounting]

    SALES -->|OpenFeign：预占/释放| INV
    SALES -->|Seata AT 分支| TC[Seata Server]
    INV -->|Seata AT 分支| TC

    SALES -->|本地消息表 / 中继| MQ[RocketMQ]
    PUR -->|本地消息表 / 中继| MQ
    INV -->|消费指令、发布结果| MQ
    MQ -->|完成/失败事件| SALES
    MQ -->|完成/失败事件| PUR
    MQ -->|完成事件| FIN

    SYS --> R[(Redis)]
    G --> R
    SYS --> DB[(独立业务 Schema)]
    SALES --> DB
    PUR --> DB
    INV --> DB
    FIN --> DB

    N[Nacos] -.注册与配置.-> G
    N -.注册与配置.-> SYS
    N -.注册与配置.-> SALES
    N -.注册与配置.-> PUR
    N -.注册与配置.-> INV
    N -.注册与配置.-> FIN
    TC -.注册.-> N
```

图中所有数据库连线均表示访问本服务自己的 Schema，不表示共享业务表。

## 4. 关键业务链路

### 4.1 短事务：销售确认与取消

```mermaid
sequenceDiagram
    participant C as 前端
    participant S as erp-crm-sales
    participant I as erp-inventory-mes
    participant T as Seata Server

    C->>S: 确认销售订单
    S->>T: 开启全局事务
    S->>S: 校验并更新订单状态
    S->>I: Feign 全量预占库存（透传 XID）
    I->>I: 本地事务：预占 + 流水
    I-->>S: 预占成功
    S->>T: 全局提交
    S-->>C: 确认成功
```

任一分支失败时全局回滚。该链路不写 outbox，不发送后续财务事件。已确认订单取消采用同一模式释放预占。

### 4.2 长流程：销售发货

```mermaid
sequenceDiagram
    participant S as erp-crm-sales
    participant O as Sales Outbox Relay
    participant M as RocketMQ
    participant I as erp-inventory-mes
    participant F as erp-accounting

    S->>S: 本地事务：发货指令 + 订单处理中 + Outbox
    O->>M: SalesShipmentRequestedV1
    M->>I: 投递指令
    I->>I: 本地事务：Inbox + 扣库存 + 流水 + 结果 Outbox
    I-->>M: SalesShipmentCompletedV1 / FailedV1
    M-->>S: 更新指令和订单状态
    M-->>F: 完成事件生成应收
```

采购收货采用同一模式，但不需要 Seata 和库存预占。生产领料/完工位于同一服务、同一 Schema，只使用本地事务。

### 4.3 为什么不在 AT 分支中直接发布消息

AT 分支本地事务可能先提交，而全局事务之后才决定提交或回滚。若中继此时读取并发送消息，下游就可能收到最终被回滚的业务事件。因此首版将“销售确认/释放预占”和“发货/收货消息流程”分开，不实现一个看似统一但存在提前投递风险的混合事务。

## 5. 工程结构

首版采用一个 Maven 多模块仓库和一个前端工程。代码与文档托管在 `git@github.com:qpzer/MotoERP.git`，默认使用 `main` 分支；阶段 0 和 P1～P6 验收后分别提交并通过 SSH 推送。本地目录名保持 `motoErp`，不要求与仓库大小写完全一致。

```text
motoErp/
├── pom.xml
├── .doc/
├── erp-common/
├── erp-gateway/
├── erp-system/
├── erp-crm-sales/
├── erp-purchase/
├── erp-inventory-mes/
├── erp-accounting/
├── erp-frontend/
├── deploy/
│   ├── compose/
│   ├── mysql/
│   ├── nacos/
│   ├── seata/
│   ├── rocketmq/
│   ├── sentinel/
│   ├── nginx/
│   └── security/
└── scripts/
```

### 模块约束

- `erp-common` 只放技术契约，例如统一错误结构、事件信封、通用常量；不得放业务实体、Mapper 或所有服务互相耦合的业务 DTO。
- 同步 API 的请求/响应结构以本文档和提供方接口为准，调用方维护自己的 Feign DTO，避免依赖提供方实现模块。
- 消息生产者与消费者分别定义符合版本化契约的 Payload；通过真实消息链路验收发现偏差。
- 业务服务使用 `controller`、`service`、`domain`、`mapper`、`client`、`messaging`、`config` 等清晰分包。
- Controller 负责协议和参数校验，事务与状态迁移由应用服务负责，库存和财务规则不能只在 SQL 或前端中实现。
- 每个业务服务维护自己的版本化数据库迁移，其他服务不得执行其迁移。

## 6. 技术基线与版本管理

| 类别 | 首版基线 |
| --- | --- |
| Java | 构建 JDK 25.0.5（Temurin 25.0.5+8）；运行镜像 Temurin 25.0.5.1+2 |
| 核心框架 | Spring Boot 4.0.10、Spring Cloud 2025.1.5 |
| SCA BOM | Spring Cloud Alibaba 2025.1.0.0 |
| 注册与配置 | Nacos Server 3.1.1，客户端 nacos-client 3.1.1，使用 `spring.config.import` |
| 服务调用 | Spring Cloud OpenFeign + LoadBalancer |
| 网关 | Spring Cloud Gateway，WebFlux 技术栈 |
| 业务 Web | Spring MVC；不与网关的响应式栈混用 |
| 分布式事务 | Apache Seata 2.5.0，AT + 独立 TC；Seata Server JDBC 为 mysql-connector-j 9.7.0 |
| 消息 | RocketMQ 5.3.1 + SCA Spring Cloud Stream RocketMQ 2025.1.0.0 |
| 容错 | Sentinel 1.8.9；Dashboard 运行于独立 Temurin 8 容器 |
| 数据库 | **MySQL 9.7.4 LTS**，`mysql:9.7.4`，RepoDigest `mysql@sha256:1f2ca53a9e94ff9f1f313099fa7dc7fb2f72e180ca5b2ef83574031e451bbbf1`，使用本项目独立命名卷 |
| JDBC | 业务服务 MySQL Connector/J 26.10.0；Seata Server 内置 Connector/J 9.7.0；Nacos 镜像内置 8.2.0 |
| 数据访问 | MyBatis-Plus 3.5.17（`mybatis-plus-spring-boot4-starter` + 同版本 `mybatis-plus-jsqlparser`，用于分页和乐观锁） |
| 数据库迁移 | Flyway 11.14.1（`flyway-core`/`flyway-mysql`）+ MySQL 9.7.4 |
| 安全 | Spring Security、RS256 JWT、Redis 8.2.2 注销记录 |
| 前端 | Vue 3.5.47、TypeScript 5.9.3、Vite 7.3.8、Element Plus 2.14.9、Pinia 3.0.4、Vue Router 4.6.5、Axios 1.22.0；Node 26.13.0、npm 11.20.0；Nginx 1.28.0 |
| 构建与运行 | Maven Wrapper 3.3.4 脚本驱动 Maven 3.9.11（宿主 Maven 3.10.0）、Docker Compose v2.40.3 |

### 版本锁定规则

1. 只由根 POM 导入 Spring Boot、Spring Cloud 和 SCA BOM，子模块不得各自覆盖核心版本。
2. 阶段 1 以官方兼容矩阵为起点，检查实际依赖树，再锁定 Spring Boot/Cloud 的具体补丁版本；本次已锁定 Spring Boot 4.0.10、Spring Cloud 2025.1.5、SCA 2025.1.0.0。
3. 必须验证 Gateway、MyBatis-Plus、Seata、RocketMQ Binder 和前端构建在 JDK 25/Boot 4 下的真实运行，不能只依据“依赖能下载”。
4. Nacos、Seata、RocketMQ 服务端版本与 SCA 客户端基线保持一致；如需偏离，必须记录原因和验证结果。
5. MySQL 基线固定为 9.7.4 LTS，不使用漂浮标签。P1 已实测 Nacos、Seata DB 存储、AT 提交/回滚、Flyway 和代表性业务 SQL；Flyway 11.14.1 启动日志仍警告 MySQL 9.7 高于其 verified 版本（官方文档当前最高 verified 为 9.4，运行时日志更保守为 8.1），不能表述为官方认证支持。
6. 业务服务和中间件的 JDBC 驱动分别检查、统一记录实际版本；需要采用官方驱动补充方案时，不得夹带无关依赖变更。
7. 阶段 1 结束将最终版本、镜像标签、摘要、JDBC 驱动和必要限制回写本文档及 `04-deployment-and-security.md`。本次已回写最终实测值；P1-07 已使用全新 `moto-erp-mysql-data` 卷（2026-12-05T14:04:03Z 创建）和 `ERP_MAVEN_MODE=clean-verify` 从源码干净构建完成复验，版本与摘要未发生变化。

## 7. 通信与配置规范

### 7.1 同步通信

- OpenFeign 仅用于库存预占/释放及确有必要的即时查询。
- 调用方配置连接和读取超时；写命令默认不做透明自动重试。
- 调用方透传用户 JWT、W3C `traceparent` 和 Seata XID；`traceId` 从链路上下文取得，禁止硬编码服务 IP。
- 链路实现采用 Micrometer Tracing + OpenTelemetry 的 W3C Trace Context 传播，P1 验证 Gateway、MVC 和 Feign 的真实串联；首版只落地日志关联，不引入 APM 后端。
- 写命令不配置返回成功假象的 Fallback；查询降级必须明确标识数据不可用或已降级。
- 网关限流由 Sentinel `gw-flow` 规则执行，资源 `erp-crm-customer-detail` 只匹配 `GET /api/crm/customers/{id}`，每 10 秒最多 5 次；超限返回 429 `COMMON_RATE_LIMITED` 和有效 `traceId`，不进入业务服务。
- 客户列表查询资源 `erp-sales:customer:query` 使用慢调用熔断：慢调用比例超过 10%、至少 3 次请求且慢调用超过 3000 毫秒时打开 10 秒熔断，期间返回 503 `DEPENDENCY_UNAVAILABLE`。写命令不受该查询熔断降级影响，仍返回真实校验或资源错误。

### 7.2 异步通信

- 采用“本地事务 + Outbox → 中继投递 → 消费者本地事务 + Inbox”的模式。
- RocketMQ 只负责传输，不代替业务幂等、状态校验和对账。
- 中继使用同步发送结果确认 Broker 是否接收；发送成功但本地标记失败时允许重复投递。
- Outbox 同时持久化稳定的 `event_id`、`trace_id` 和创建时的 `traceparent`；重投复用同一事件身份、完整信封和 `traceId`，但 SCA RocketMQ Binder 每次实际发送会生成新的 `spanId`，wire `traceparent` 的 `spanId` 可以变化，不能把逐字节不变当作验收条件。消费端始终恢复同一 `traceId`，结果事件使用新 `eventId` 并沿用该 `traceId`。
- P1 验证 RocketMQ 的 `traceparent` 显式传递与消费端上下文恢复，不能假设 Binder 自动完成；具体规则见 `03-data-api-consistency.md` 第 6～7 节。
- 业务校验失败产生失败结果事件；库存消费把业务操作放在外层消息事务的嵌套保存点中，失败时只回滚库存操作，再提交 Inbox 与失败结果 Outbox；系统异常抛出并回滚整个消费事务，交由 MQ 重试，不能把系统异常吞掉后标记成功。

### 7.3 Nacos 配置

- 本地环境使用独立 Namespace：`erp-local`，Group：`MOTO_ERP`。
- 共享配置 Data ID：`moto-erp-common.yaml`；服务配置 Data ID：`${spring.application.name}.yaml`。
- Sentinel 规则 Data ID 为 `erp-gateway-sentinel-flow.json`（`gw-flow`）和 `erp-crm-sales-sentinel-degrade.json`（`degrade`），以 JSON 类型发布。仓库中的 7 个 YAML 和 2 个 JSON 由 bootstrap 发布并读回，是规则基线；Dashboard 只用于观察。
- 注册发现和配置使用相同环境隔离，禁止连接默认 Public 空间中的无关实例。
- 只有显式标注为可刷新的演示配置允许动态刷新；数据库密码、JWT 私钥等不设计为运行时热更新。`erp.demo.sentinel.slow-query-delay-ms` 默认 0，通过 `@RefreshScope` 动态刷新，非演示模式强制为 0。
- 密码和密钥通过本地环境变量或挂载文件提供，不写入公共 Nacos 配置。

## 8. 数据与事务架构

- 一个 MySQL 实例中建立 `erp_system`、`erp_sales`、`erp_purchase`、`erp_inventory`、`erp_accounting` 五个业务 Schema。
- `erp_nacos` 和 `erp_seata` 分别供 Nacos 与 Seata Server 使用，不放业务数据。
- `erp_sales` 和 `erp_inventory` 建 AT 所需 `undo_log`；其他 Schema 仅在后续实际加入 AT 时添加。
- 销售确认/取消采用 Seata AT；其他业务只使用本地事务和事件，不扩大全局事务范围。
- 每个需要发布事件的服务拥有自己的 outbox；每个消费者拥有自己的 inbox 消费记录。
- 本项目五个业务 Schema 及其自建技术表的所有关系统一采用逻辑外键，包括同 Schema 主从、关联、自引用和库存主数据关系，均不创建数据库 `FOREIGN KEY` 约束；中间件自身 Schema 仍使用对应官方初始化 SQL。
- 引用完整性由服务的本地事务校验、主数据停用/单据取消、唯一约束、条件更新和显式索引共同保证；P6 以只读 SQL 核对孤儿引用和归属异常，详细规则见 `03-data-api-consistency.md`。
- 所有跨服务关联使用 ID/业务单号，禁止跨 Schema 外键和报表 Join。看板通过各服务 API 汇总或本服务已有数据计算。

## 9. 前端信息架构

- 登录与当前用户：登录、退出、个人信息、动态菜单。
- CRM：客户、联系人、商机、跟进记录。
- 销售：订单列表/编辑/详情、确认、取消、发货及处理状态。
- 采购：供应商、订单列表/编辑/详情、审批、取消、收货及处理状态。
- 库存：产品、仓库、实时库存、预占、库存流水。
- 生产：BOM、生产订单、下达、领料、完工和取消。
- 财务：应收、应付、收付款核销和余额。
- 看板：销售/采购金额、库存数量、应收应付余额及异步处理异常提示。

前端只调用网关，不保存服务地址，不在浏览器中存放数据库或中间件凭据。

## 10. 安全、可观测性与容错

详细安全设计见 `04-deployment-and-security.md`，架构约束如下：

- System 使用 RSA 私钥签发 JWT；Gateway 和业务服务使用公钥验证。
- 业务服务自身执行权限校验，不能只依赖网关或前端。
- Feign 透传当前用户令牌；MQ 消费者没有用户令牌，按受信任的系统事件处理并记录操作主体为 `SYSTEM`。
- Actuator 只开放必要健康端点，管理端口和中间件控制台不暴露到非本机地址。
- 日志使用统一格式并携带 traceId；业务操作补充订单号、指令号、eventId，AT 场景补充 XID。
- 六个应用在本地 `application.yml` 中定义 Logback `logging.pattern.console`，对 `password=...` 做通用脱敏，同时保留时间、traceId、线程和异常堆栈。放在本地而非 Nacos，是因为 Nacos 故障时远程配置不可用，日志本身仍须安全。该规则不覆盖 `secretKey` 等其他键，不能据此宣称全部敏感字段已自动脱敏。
- 首版提供 Actuator、日志和 Sentinel 指标；SkyWalking、Prometheus、Grafana 和日志中心不进入首版必做范围。

## 11. 主要取舍

### 微服务而不是模块化单体

单体更适合精简 ERP 本身，但本项目的重要目标是学习真实部署和分布式故障，因此接受额外运维成本，并将服务数限制为 6。

### 单 MySQL 实例而不是每服务独立实例

独立 Schema 已能演示数据所有权和 AT 跨库分支，同时显著降低内存占用。它不代表物理故障隔离，面试时必须主动说明。

### AT 只覆盖库存预占

预占是短操作且要求立即一致，适合作为 AT 教学案例。出入库和财务是较长流程，采用事件驱动更能展示实际工程取舍。

### 自管 Outbox 而不是宣称 MQ 恰好一次

Outbox 解决业务提交与消息发送之间的原子性，Inbox 和业务唯一约束解决重复消费。系统保证的是可恢复的最终一致，而不是端到端恰好一次。

## 12. 阶段 1 架构验证出口

阶段 1 必须完成并记录：

1. 根 POM 依赖树无未解释的核心版本冲突，所有应用可构建。
2. 网关通过 Nacos 服务发现调用真实 Feign 链路。
3. Nacos 配置加载和允许范围内的动态刷新可观察。
4. Seata AT 在两个真实 Schema 中完成提交与强制回滚。
5. RocketMQ 完成真实生产、消费、重试及重复投递验证。
6. Sentinel 与网关/业务应用建立真实连接。
7. 临时兼容性探测代码已移除，最终版本和限制已回写文档。

截至最终验收，第 1～7 项均已完成。第 1～5 项已在 P1 全链验收中实际跑通：全量构建、Gateway → Nacos → Sales → Inventory Feign 调用、Nacos 配置刷新、Seata AT 提交/强制回滚、RocketMQ 生产/消费/重试/重复/冲突；最终清理只移除了临时探测接口，未改变版本和链路配置。第 6 项 Sentinel 1.8.9 使用本地非默认密码登录成功，6 个业务应用全部可见；SSH 隧道已真实验证，临时密钥已清理。第 7 项临时探测源码和 `scripts/p1-verify.sh` 已移除；应用 jar/源码无 P1 类或 `/internal/p1`，运行日志无 P1 调用或 binding 残留，数据库无 `p1_` 表/P1 Flyway 历史（`scripts/smoke.sh` 仅保留断言这些条件的校验 SQL）；业务请求默认 403，健康端点保持 200，日志无默认生成密码。最终代码已在全新 `moto-erp-mysql-data` 卷上以 `ERP_MAVEN_MODE=clean-verify` 构建，`scripts/smoke.sh` 全部通过，本节出口完成。

## 13. 阶段 2 实现约束

- 业务表由各服务 Flyway 独立迁移：System `V1`、Sales `V3`、Purchase `V2`、Inventory/MES `V4`、Accounting `V2`。早期 `undo_log`、Inbox migration 保持原样；初始完整业务表之后追加 `(operation, resource_id)` 索引，不修改已执行 SQL。迁移覆盖已确认 ER 图的全部首版表，不等于提前开放后续业务接口。
- 数据库账号只有本 Schema 的 `SELECT/INSERT/UPDATE/DELETE/CREATE/ALTER/INDEX/DROP`，没有跨 Schema、表级扩展授权或 `GRANT OPTION`。同一账号承担该服务迁移和运行期 DML；`DROP` 仅用于本服务未来版本化迁移，不授权清理其他 Schema。
- Gateway 对 `/api/auth/**` 使用 `StripPrefix=1`，其余已确认业务 API 使用 `StripPrefix=2`，因此 `/api/crm/**` 与 `/api/mes/**` 也分别进入 CRM/Sales 和 Inventory/MES 服务。业务服务在 JWT 验证后使用 `@PreAuthorize` 独立鉴权，前端菜单不能替代服务端权限。
- System 独占 RSA 私钥并签发 RS256 JWT，其他应用只读挂载公钥。System 以宿主私钥所有者的 UID/GID 运行，保持私钥权限 `600`，应用用户目录为 `/tmp`；Gateway 额外检查 Redis 注销 `jti`，失败时关闭受保护请求。
- `erp-common` 只提供统一响应、错误处理、JWT 技术配置、链路信息和通用幂等技术组件。幂等记录归各业务 Schema 所有，不包含跨服务业务实体或共享 Mapper。
- P2 主数据包括客户、供应商、产品、仓库和单层 BOM。销售/采购订单、库存预占、生产订单、财务及事件消费者仍属于后续阶段，完整建表不能表述为这些功能已实现。
- Vue 使用真实后端菜单和权限集合渲染导航，静态路由表仅作页面映射并由路由守卫检查权限。Axios 使用同源 `/api` 和当前标签 `sessionStorage`，浏览器不保存服务地址或中间件凭据。
- Gateway 连接超时保持 2 秒，下游响应超时调整为 15 秒，覆盖 JVM 冷启动后的首次 MyBatis/Security 初始化；写接口仍不自动重试，超时不等于业务未执行，客户端必须携带幂等键并查询实际结果。

## 14. 阶段 3 实现约束

- CRM/Sales 负责联系人、商机、只追加的跟进和销售草稿；商机转单在同一 Schema 本地事务内创建订单并设置 `WON`，唯一来源字段与条件更新共同阻止重复转单。销售确认和已确认订单的取消开启 Seata AT 全局事务，草稿取消不需要全局事务。全局入口必须位于幂等组件及其本地事务外层，业务分支和成功快照先本地提交，再由 TC 驱动全局提交。
- Sales 通过 OpenFeign 校验库存服务的产品和仓库并保存订单行快照。Feign 透传当前用户 JWT、W3C `traceparent` 和 Seata XID；Inventory 仍执行独立的 JWT 签名、用户权限及业务校验，内部接口不匿名开放。
- 库存预占按 `(requestId, ownerLineId)` 和 `(ownerType, ownerId, ownerLineId)` 防重。同一整单的全部行共享 `requestId`；预占/释放均整组校验、固定顺序更新并追加流水，任何一行失败整单回滚。库存可用量始终由在手量减预占量计算。
- 期初库存只能由 Inventory 服务自己的固定演示初始化器写入，不使用跨 Schema SQL 或通用公开加库存接口。固定数据以稳定请求号和流水唯一约束防重，显式配置 `ERP_DEMO_OPENING_STOCK_ENABLED=true` 才执行。
- AC-03 故障开关只接受管理员 `demo:fault:write` 权限，并要求 `ERP_DEMO_ENABLED=true`。开关默认关闭、重启复位，在库存预占完成后和销售本地提交前抛出异常；确认链路不写 Outbox。正常业务路径不依赖故障开关，也不返回模拟成功。
- 本阶段交付商机 → 草稿 → 确认预占/取消释放；后续发货、采购收货、财务和 MQ 消费的实际实现见第 15 节。

## 15. 阶段 4 实现约束

- `erp-common` 只承载事件信封校验、Outbox/Inbox JDBC 技术组件、W3C 上下文恢复与定时中继，不共享业务实体或跨服务 Mapper。每个服务仍使用自己的 Schema 和业务 DTO。
- Outbox 在业务本地事务内保存完整信封、UUID `eventId`、当前 `traceId/traceparent` 和 `message_key`。中继每 2 秒同步投递到期 `NEW` 记录，失败保留并退避；`message_key` 固定为发货/收货业务单号。重投不重新生成事件或信封。
- Sales、Purchase、Inventory 各有 Outbox/Inbox；Accounting 只有 Inbox。固定函数和组名写入各服务 Nacos 配置，销售/采购结果与会计完成事件使用不同消费组。Broker 侧异常重试最多 2 次，随后进入原消费组 DLQ；业务失败不进入无效重试。
- 库存业务操作使用消费外层事务中的嵌套保存点：可预期业务失败只回滚库存操作，失败结果与 Inbox 正常提交；未知异常回滚整个消费事务。流水以命令 `eventId` 为 `requestId`，并以“业务类型 + 指令 ID + 动作 + 行号”的表达式唯一索引兜底，支持多行整单。
- 发货/收货 API 返回 202 和 `PROCESSING`；最终结果只由事件更新。旧指令结果通过当前指令指针识别，不覆盖新指令终态。会计按完成事件金额快照入账，核销使用行锁、版本和余额条件更新。
- P4 权限细分：`sales:shipment:write` 和 `purchase:receipt:write` 授予 WAREHOUSE；SALES/PURCHASE 保留各自订单维护权限，FINANCE 使用 `finance:read/write` 和 `/finance` 菜单。Gateway 对无实例、超时等异常也输出统一错误和有效 traceId。
- `scripts/rocketmq-event-tool.sh` 是受控 VM 内的演示工具，读取所属 Schema 的 Outbox 或 DLQ 原消息，不提供公开库存写入接口。`scripts/p4-smoke.sh` 覆盖 AC-02、AC-04、AC-05 及失败/重投/DLQ，但会写入验收数据、停启会计并短暂暂停 MySQL，只能在演示 VM 执行。

## 16. 阶段 5 实现约束

- 生产订单、BOM 数量快照、预占、库存和流水均归 `erp-inventory-mes`，下达、取消、领料和完工各自只使用一个本地事务，不引入 Seata AT 或 RocketMQ。订单行锁、库存条件更新和流水唯一约束共同保证状态与数量一致。
- 创建草稿时保存所选生效 BOM 的版本；下达时重新校验 BOM 生效状态并复制材料数量。后续领料和完工只使用材料快照，不随 BOM 变更重算。领料为整单，完工数量等于订单计划数量，首版不支持部分领料、部分完工或成本核算。
- `PRODUCTION` 角色新增 `mes:order:menu/read/write`；库存查询继续复用 `inventory:stock:read`，不新增公开库存增减接口。前端生产页通过 `/api/mes/**`，库存页通过分页流水和预占查询追踪生产结果。
- `FINANCE` 角色新增 `dashboard:menu/read`；管理员仍由权限服务获得完整目录。会计服务的 `GET /api/accounting/dashboard/summary` 只聚合本 Schema 的应收/应付原始金额和未核销余额，不跨 Schema Join。前端另行调用已存在的 `GET /api/inventory/stocks/summary` 取得库存数量，该汇总端点允许 `inventory:stock:read` 或 `dashboard:read`，而库存明细、预占和流水仍要求 `inventory:stock:read`。任一数据块失败必须显示错误，不能用零或其他模块的缓存冒充最新值。
- 看板销售/采购金额口径分别为已实际完成销售出库/采购入库并生成的应收/应付原始金额，不表示订单签订金额、现金收入/支出或利润。库存量是不同产品数量的算术合计，不是库存估值；页面明确展示口径。

## 17. 阶段 6 实现约束（已验收）

本节记录 P6 的实现约束和操作边界。2026-12-08 根 `./scripts/smoke.sh` 退出码 0，P6 摘要为 integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services；完整验收结果见 `.doc/04-deployment-and-security.md` 第 19 节和 `.doc/06-demo-runbook.md` 第 11 节。

### 17.1 Sentinel 规则与失败语义

- 规则文件：`deploy/nacos/config/erp-gateway-sentinel-flow.json`（`gw-flow`）和 `erp-crm-sales-sentinel-degrade.json`（`degrade`）。Namespace `erp-local`，Group `MOTO_ERP`，以 JSON 类型发布。
- 网关流控资源 `erp-crm-customer-detail` 对应 `GET /api/crm/customers/*` 的专用路由（`order: -1`），阈值 `count=5`、`intervalSec=10`、`grade=1`、`controlBehavior=0`、`burst=0`；快速失败返回 429 `COMMON_RATE_LIMITED`、`data=null` 和有效 `traceId`。
- Sales 熔断资源 `erp-sales:customer:query` 标注在 `CustomerService.list`，阈值 `grade=0`、`count=3000` 毫秒、`timeWindow=10` 秒、`minRequestAmount=3`、`slowRatioThreshold=0.1`、`statIntervalMs=10000`；打开期间 `blockHandler` 抛出 503 `DEPENDENCY_UNAVAILABLE`。
- 演示慢查询由 `erp.demo.sentinel.slow-query-delay-ms` 控制，默认 0，限制在 0～5000 毫秒，通过 `@RefreshScope` 动态刷新；`ERP_DEMO_ENABLED=false` 时强制为 0。配置发布后不重启 Sales 即可观察慢查询。
- 写命令没有返回假成功的 fallback：熔断打开或限流期间，确认不存在的销售订单仍返回 404 `COMMON_RESOURCE_NOT_FOUND`，非法客户创建仍返回 400 `COMMON_VALIDATION_FAILED`。
- `bootstrap.sh` 每次启动发布 7 个 YAML 和 2 个 JSON，并逐项读回；Sentinel JSON 读回必须包含 `resource`。Dashboard 只用于观察，手工修改不自动持久化到 Nacos，版本化文件才是基线。

### 17.2 运维与验收脚本

- `scripts/p6-smoke.sh` 是 P6 组合入口：只读完整性 → 非法逻辑引用写入负例 → 六服务停启恢复 → Sentinel 实际场景 → Nginx 上游恢复 → 日志脱敏 → Nacos 规则/配置状态 → 终态探针。它先由恢复演练真实重启 Gateway 和 Sales，再以 `P6_RESTART_SERVICES=0` 运行 Sentinel 阶段，避免重复冷启动；根 `smoke.sh` 写出的 P6 摘要包含 `reference=pass`。
- `scripts/p6-reference-smoke.sh` 用真实认证 API 执行非法引用负例：采购订单使用不存在的供应商、仓库或产品；联系人引用不存在的客户；应收/应付结算目标不存在；生产订单使用 `RAW_MATERIAL` 类型产品。每个用例断言预期 HTTP 状态、错误码、有效且匹配请求的 `traceId`，以及相关表行数前后不变。生产负例在同一用例内创建临时 `COMPONENT` 产品和 `ACTIVE` BOM，临时改为 `RAW_MATERIAL`，并在 `finally` 恢复 `COMPONENT`；合法的产品和 BOM 历史保留，不物理删除。脚本被强杀后需检查 `P6REF-PRODUCT-*` 是否仍为 `RAW_MATERIAL` 并手工恢复。
- `scripts/p6-recovery-smoke.sh` 依次停止并启动 `erp-system`、`erp-crm-sales`、`erp-purchase`、`erp-inventory-mes`、`erp-accounting` 和 `erp-gateway`。业务服务停止时经 Gateway 返回 503 统一错误；Gateway 自身停止时由 Nginx 返回 502/503/504，不能伪造 Gateway 的 503，前端页面保持可用。
- `scripts/p6-sentinel-smoke.sh` 独立运行时默认 `P6_RESTART_SERVICES=1`，重建 Gateway/Sales 以验证重启后规则仍从 Nacos 加载；`P6_BUILD_IMAGES=1` 时先构建镜像。它临时把慢查询延迟改为 4000 毫秒并在 `finally` 恢复，运行前应确认原值为 0。
- `scripts/p6-state-check.sh` 读回两份规则并断言资源、阈值和 Sales 配置的 `slow-query-delay-ms: 0`；`scripts/p6-log-check.sh` 默认扫描六个应用、Nacos 和 Sentinel 共 8 个服务的保留日志。根 `smoke.sh` 另外对全体 Compose 日志做 JWT/BCrypt/PEM 检查。
- 其中 `p6-smoke.sh`、`p6-reference-smoke.sh`、`p6-recovery-smoke.sh` 和 `p6-sentinel-smoke.sh` 会写验收数据或停启服务，不能与彼此、`smoke.sh`、`p4-smoke.sh`、`p5-smoke.sh`、`reset-demo.sh` 或压测并发执行；`p6-state-check.sh`、`p6-log-check.sh` 和 `p6-integrity-smoke.sh` 只读，但也不应在停启或重置期间运行。普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关。

### 17.3 重置与完整性核对

- `scripts/reset-demo.sh` 只重建 `erp_system`、`erp_sales`、`erp_purchase`、`erp_inventory`、`erp_accounting`：停止六个业务容器、暂停 Seata TC、删除并重建 Schema、对每个业务账号执行 `SELECT 1` 验证能连接重建后的本 Schema、恢复 Seata、由各服务 Flyway 迁移、执行 `init-demo.sh`，最后运行只读完整性核对。`SELECT 1` 不测试跨 Schema 连接失败，跨 Schema 授权元数据由以 root 执行的 `smoke.sh` 检查。交互执行必须逐字输入 `RESET MOTO-ERP BUSINESS DATA`，非交互使用 `ERP_RESET_CONFIRM`。
- 保留 `erp_nacos`、`erp_seata`、9 个项目命名卷、Redis、RocketMQ、Nginx 前端和其他 Docker 项目；不删除卷，不执行 `docker system prune`。它与 `start.sh` 共用 `/tmp/moto-erp-start.lock`。重置本身不重新读取 Nacos 配置，也不逐项健康检查 Redis/RocketMQ/Nacos；需要在重置完成后运行 `p6-state-check.sh` 和根 `smoke.sh` 复核。
- RocketMQ Broker 存储保留，重置前已发布但未消费的消息可能在服务重启后重投；应在队列相对安静时重置，不能承诺“整栈绝对零残留”。
- `deploy/mysql/checks/integrity.sql` 当前 163 项只读检查，在 `START TRANSACTION READ ONLY` 中执行，覆盖同 Schema 与跨 Schema 的逻辑引用、归属、库存数量、财务金额、Outbox/Inbox 和幂等记录；只报告异常，不自动补删。
- Sales Inbox 检查对“没有生产方 Outbox 行的故意迟到事件”只校验 UUID 格式和 `payload_hash`，因为 `p4-smoke.sh` 会构造这类验收事件；一旦同一 `eventId` 存在于生产 Schema，消费者和事件类型必须严格匹配。这是受控例外，不是放宽正常消息校验。
- API 对不存在、类型不匹配或归属错误的引用必须整体失败并回滚。2026-12-08 根回归中 `p6-reference-smoke.sh` 完成 20 请求、168 断言，采购缺失供应商/仓库/产品、联系人客户不存在、应收应付目标不存在、生产产品类型非法均按预期失败，无相关业务行落库；临时 `P6REF` 产品恢复为 `COMPONENT`，BOM 保持 `ACTIVE`，合法产品/BOM 历史保留，随后 163 项完整性核对 0 异常。

### 17.4 Nginx、日志与前端

- 生产 Nginx 使用 Docker 内嵌 DNS `resolver 127.0.0.11 valid=5s ipv6=off`，并通过变量 `proxy_pass` 在请求时解析 `erp-gateway:8080`。Gateway 容器被重建、IP 变化后无需 reload Nginx；同源 `/api` 前缀和 `/api/health` 别名保持不变。
- 六个应用在本地 `application.yml` 的 Logback 控制台格式中把 `password=...` 替换为 `******`，保留 traceId、线程和异常堆栈。选择本地是因为 Nacos 故障时远程配置不可用。`p6-log-check.sh` 默认严格扫描六个应用、Nacos 和 Sentinel 共 8 个服务的保留日志，不允许把旧泄漏降级为 WARN；根 `smoke.sh` 另外对全体 Compose 日志做 JWT/BCrypt/PEM 检查。当前尚未扩展到 `secretKey` 等其他敏感键。
- 前端只调整交互细节：提交进行中防重复点击、无权限不主动请求、异步轮询每 3 秒且最多 40 次（约 2 分钟）、空状态与 429/503 提示、路由切换清理上一页错误。财务写权限仍为 `finance:write`，API 和权限契约不变。
- Compose 的 16 个服务已具备日志轮转、`mem_limit`/`cpus` 和 healthcheck；`preflight.sh` 渲染配置并逐项检查。P6 未新增内存额度，历史 P3/P4 的 System 448 MiB 与 Purchase/Accounting 512 MiB 仍然是有效基线。
