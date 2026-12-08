# MotoERP 分阶段实施待办清单

- 文档状态：已确认
- 执行原则：需求与设计先行、每阶段独立验收、失败后不进入下一阶段
- 状态标记：`[ ]` 未开始、`[~]` 进行中、`[x]` 完成、`[!]` 阻塞

## 1. 阶段完成定义

一个任务只有同时满足以下条件才能标记 `[x]`：

1. 交付物已落在约定位置，不是口头说明或临时本机状态。
2. 对应标准构建通过；涉及行为的任务完成真实 API/UI 或中间件验收。
3. 异常路径符合设计，不能只验证成功路径。
4. 相关需求、设计、端口、配置或命令变化已同步到文档。
5. 临时探测代码、测试输出、日志和密钥没有混入最终交付物。
6. 阶段 0 及 P1～P6 验收后，按已授权节奏在 `main` 分支提交并推送到 `git@github.com:qpzer/MotoERP.git`；Git 作者或 SSH 认证缺失时暂停并说明。

阶段出口未通过时保持当前阶段，不通过缩减已确认范围来宣告完成。确需调整范围必须先由用户确认。提交只包含本阶段相关交付物，不强制推送，不将未验收修改混入阶段基线。

## 2. 阶段 0：需求与设计基线

| 状态 | ID | 交付物 | 验收标准 |
| --- | --- | --- | --- |
| [x] | D0-01 | `01-requirements.md` | 目标、角色、业务边界、功能需求、非目标、AC-01～AC-08 及 Git/VM 交付要求完整 |
| [x] | D0-02 | `02-architecture.md` | 6 个服务边界、工程结构、版本基线、AT/MQ 分工、远程仓库和阶段 1 出口明确 |
| [x] | D0-03 | `03-data-api-consistency.md` | 5 张分服务 ER 图、跨服务逻辑引用图、技术表图完整；所有关联字段注明目标表.字段，跨 Schema/多态/当前指针含义明确；全库统一逻辑外键及完整性规则完整 |
| [x] | D0-04 | `04-deployment-and-security.md` | VMware/Ubuntu 基线、4 核 8 GiB 预算、双地址入口、SSH 控制台隧道、密钥和重置边界明确 |
| [x] | D0-05 | `05-todo.md` | 各阶段任务、依赖、Git 提交节点和验收出口可执行 |
| [x] | D0-06 | 用户最终评审 | 用户已确认修订后的文档基线 |
| [x] | D0-07 | 评审意见闭环 | 所有意见已处理；五份相关文档状态已改为“已确认” |
| [x] | D0-08 | Git 阶段 0 基线 | 已配置当前仓库 Git 作者、初始化 `main` 并设置 SSH `origin`；五份已确认文档以 `fa36de9` 提交并推送到空远端；未读取或提交私钥 |

**阶段出口：** D0-06～D0-08 已完成，阶段 0 基线 `fa36de9` 已推送；P1 已完成最终验收。

## 3. 阶段 1：兼容性与最小真实调用链

**目标：** 先证明 JDK 25、Boot 4、SCA 2025.1 和核心中间件可以在目标 VM 共同运行，再扩大业务代码。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P1-01 | D0-08 | Maven Wrapper、根 POM、`erp-common` 和 6 个应用模块骨架、完整 `.gitignore` | 使用 JDK 25 完成全量构建；核心版本只在根 POM 管理；依赖树无未解释冲突 |
| [x] | P1-02 | P1-01 | VM 预检、Node.js/npm 运行复验，Compose 中的 **MySQL 9.7.4 LTS**、Redis、Nacos、Seata、RocketMQ、Sentinel，以及实际 Flyway/Connector/J 的最小兼容探测 | Node/npm 可直接运行且前端生产构建通过；固定 `mysql:9.7.4`/摘要并复用本机镜像，以新命名卷完成初始化、健康检查和重启持久化；Nacos 官方 Schema、配置读写及重启保留通过；Seata DB 存储可用；Flyway 最小空 Schema 迁移和代表性 JDBC CRUD 通过；双 VM 地址、NTP、磁盘和资源检查通过；其余基础设施健康且 RocketMQ 可真实收发 |
| [x] | P1-03 | P1-02 | Gateway、Nacos 注册/配置、OpenFeign 最小真实链路及双地址前端/Gateway 绑定 | 通过 Gateway 和服务名完成一次 Sales → Inventory 调用；动态配置刷新可观察；外部只开放批准的 5173/8080 |
| [x] | P1-04 | P1-03 | 两个独立 Schema 的 Seata AT 最小提交/回滚链路及 MySQL 9.7.4/JDBC 兼容验证 | MySQL 9.7.4 上真实 AT 提交成功；强制异常后两端业务效果均回滚；日志可见同一 XID；`undo_log` 位于正确 Schema；Seata Server 和业务服务实际 JDBC 驱动版本已记录 |
| [x] | P1-05 | P1-03 | RocketMQ Binder 最小生产/消费、重试、重复消息及 `traceparent` 显式传播链路 | 实际收到消息；异常可重试；同一 eventId 重复投递被消费记录阻止重复业务效果；消费端恢复原 traceId |
| [x] | P1-06 | P1-03 | Sentinel 客户端和 Dashboard 接入、Actuator 健康端点、Micrometer Tracing + OpenTelemetry 日志、SSH 控制台隧道 | Dashboard 可见真实请求；Gateway/Feign 的 W3C `traceparent` 传播及响应/日志 traceId 一致；控制台不能经两个外部地址直接访问；健康与日志满足部署设计 |
| [x] | P1-07 | P1-01～P1-06 | 锁定 Boot/Cloud 补丁、MySQL 镜像摘要、业务及中间件 JDBC 驱动、其余镜像版本、Node 版本和资源参数，移除临时探测接口 | 从干净构建及 MySQL 9.7.4 新命名卷重新验证；记录 OOM/Swap/磁盘基线；版本和限制回写架构/部署文档，无临时兼容性代码残留 |

**阶段出口：** P1-01～P1-07 已全部完成。最终代码从源码执行 `ERP_MAVEN_MODE=clean-verify ./scripts/start.sh`，在全新 `moto-erp-mysql-data` 卷（2026-12-05T14:04:03Z 创建）上完成 MySQL 9.7.4 初始化；16 个容器全部 healthy，`scripts/smoke.sh` 全部通过。扩容前资源快照：`MemAvailable` 约 2227 MiB、Swap 已用约 264.6 MiB、`oom_kill` 0、根盘剩余约 7.8 GiB。随后 VM 扩容为 4 vCPU、10 GiB 内存和 120 GiB 虚拟盘，分区、LVM 根卷与 ext4 已扩展；扩容后根文件系统容量 115 GiB、剩余约 82 GiB、Swap 未使用、`oom_kill` 0，16 个容器健康且完整冒烟再次通过。Nacos 10 张官方表、Seata 5 张官方表，业务 Schema 无 P1 表/P1 Flyway 记录（其余 Schema 仅有空的 `flyway_schema_history`），全部项目 Schema 无物理外键。最终 jar、应用源码和运行日志无 P1 类、`/internal/p1` 或 binding 残留，数据库无 `p1_` 表/P1 Flyway 历史；业务请求默认 403，健康端点返回 200。若某核心组件与 JDK 25/Boot 4 或 MySQL 9.7.4 不兼容，先寻找官方兼容方案；仍无法解决时向用户说明证据和备选方案，不静默换版本。

## 4. 阶段 2：认证权限、基础资料与前端框架

**目标：** 建立后续业务共用的安全、数据迁移、错误处理和 UI 基础。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P2-01 | P1-07 | 各业务 Schema 在 MySQL 9.7.4 上的 Flyway 迁移、逻辑外键索引、最小权限数据库账号、统一错误结构与参数校验 | 实际 Flyway/Connector/J 已从空 Schema 完整建表并完成真实 CRUD；五个业务 Schema 的自建表无数据库外键约束且必要索引/唯一约束完整；应用无法访问其他业务 Schema；错误响应符合设计 |
| [x] | P2-02 | P2-01 | RSA JWT 登录/注销/当前用户、Redis `jti` 注销、Gateway 与业务服务鉴权 | 正确/错误密码、过期/注销令牌、无权限访问均符合设计；日志不泄露敏感信息 |
| [x] | P2-03 | P2-02 | 用户、角色、权限、分配关系及六类演示角色 | ADMIN 可管理权限；不同角色接口权限生效；停用用户不能登录 |
| [x] | P2-04 | P2-02 | Vue 3 + TypeScript 工程、登录、动态菜单、路由守卫、Axios、统一异常与状态页 | 前端生产构建通过；不同角色看到不同菜单；401/403/409/503 有可理解提示 |
| [x] | P2-05 | P2-01 | 客户、供应商、产品、仓库基础 CRUD 和逻辑引用/停用规则 | 编码唯一、参数校验和分页有效；不存在或归属错误的引用被拒绝；主数据无物理删除接口；跨服务只保存 ID/快照 |
| [x] | P2-06 | P2-05 | BOM 草稿、版本、生效、作废及物料行管理 | 生效 BOM 不可直接修改；产品和组件类型、数量及重复行校验生效 |
| [x] | P2-07 | P2-02～P2-06 | 幂等请求组件、演示账号/基础数据初始化 | 同 Key 同请求不重复创建，同 Key 不同请求返回冲突；重复初始化无重复数据 |

**阶段出口：** AC-01 通过；可在 UI 管理基础资料，且不同角色的前后端权限一致。

**P2 验收结果：** P2-01～P2-07 均已完成。`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 标准构建和启动通过，随后由四个所属服务应用幂等索引增量 migration，最终 Flyway 版本为 System `V1`、Sales `V3`、Purchase `V2`、Inventory/MES `V4`、Accounting `V2`；16 个容器全部 healthy。`scripts/smoke.sh` 全部通过：五个业务 Schema 的账号级 DML 探针均回滚且无残留，无物理外键，索引和账号隔离符合设计；完成 188 个业务 API 断言、三轮 BOM 并发激活及八路同 Key 并发创建，无重复数据。六类角色登录/菜单/接口权限、停用用户、错误/过期/注销令牌、主数据 CRUD、BOM 状态机均通过。真实 Chrome 完成管理员和销售登录、动态菜单、主数据编辑、BOM 生效/作废及 401/403 页面验证，控制台无未处理异常。重复初始化后六账号、六角色及约定基础资料无重复；Redis 故障返回 503，恢复后正常；冷启动首次供应商查询约 4.94 秒，低于 15 秒网关预算。最终应用无 OOM，当前重启次数为 0；临时浏览器驱动、截图和运行库未纳入交付物。阶段 3 尚未开始，销售/采购订单、库存、生产订单和财务业务未提前实现。

## 5. 阶段 3：CRM、销售订单与 Seata 库存预占

**目标：** 完成销售订单到库存预占的强一致链路。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P3-01 | P2-07 | 联系人、商机、跟进、赢单/输单和商机转草稿单 | 同一商机只能转一张订单；转单和 WON 原子完成；跟进只追加 |
| [x] | P3-02 | P2-07 | 销售草稿单、订单行、价格快照、金额计算、编辑和查询 | 服务端金额正确；只有 DRAFT 可编辑；重复产品和非法数量被拒绝 |
| [x] | P3-03 | P2-07 | 库存查询、预占、释放、库存流水及数量条件更新；由库存服务维护演示期初库存及对应流水 | 可用量公式正确；无负库存；重复 requestId 无重复预占/流水；不通过跨 Schema SQL 绕过库存服务初始化库存 |
| [x] | P3-04 | P3-02、P3-03 | 销售确认与取消的 Seata AT、Feign XID/JWT/traceId 透传 | 确认后订单和全部预占一致；取消后全部释放；任一行失败整单回滚 |
| [x] | P3-05 | P3-04 | 销售与库存 UI、状态/失败原因展示、受控 AT 故障开关 | 用户可完成确认/取消；故障开关默认关闭，非演示模式无法启用 |
| [x] | P3-06 | P3-05 | AC-03 固定演示数据和回滚操作步骤 | 强制失败后订单、库存、预占、流水和 outbox 均无本次效果，XID/traceId 可关联 |

**阶段出口：** AC-03 已通过；AC-02 中“商机 → 草稿单 → 确认 → 预占”部分已通过，尚未提前实现发货和应收。

**P3 验收结果：** P3-01～P3-06 均已完成。2026-12-07 在新固定局域网地址 `192.168.1.20` 下，`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 完整通过，16 个容器全部 healthy；`./scripts/smoke.sh` 完整通过，P2 完成 181 个真实请求，P3 完成 **552 项断言**，覆盖 CRM、订单金额与编辑、多行预占/释放、幂等重放、库存不足整单回滚、AC-03、同 Key 重试和 XID/traceId。真实 Chrome 已覆盖 CRM/订单/库存业务操作、角色权限、403 和 AT 故障提示；最终新地址只读复核确认订单号搜索提示、仓库编码、同源 `/api`、故障关闭且无未处理异常。非演示模式的故障接口 403、固定期初命令 404 已验证。System 容器已按内核 OOM 证据调整为 448 MiB，堆和 Metaspace 限制不变；最终 7 个应用重启计数均为 0，无新增 OOM，可用内存约 4027 MiB，Swap 使用 0，根盘余量约 58 GiB。P4 的发货、采购收货、财务和业务 MQ/Outbox 中继尚未实现。

## 6. 阶段 4：异步出入库、采购与会计

**目标：** 完成销售/采购闭环及 RocketMQ 最终一致性。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P4-01 | P3-06 | 各服务 Outbox、Inbox、中继、固定消费组、事件/链路上下文、重试和失败结果机制 | 业务与完整事件信封原子提交；发送失败保留 NEW；重投的 eventId/traceId/traceparent 不变；结果事件使用新 eventId 和原 traceId；重复投递无重复业务效果，同 eventId 不同内容触发冲突 |
| [x] | P4-02 | P4-01 | 销售发货指令、6 个 Topic 中销售相关 3 个、库存出库、订单结果处理 | 只有库存完成事件能标记 SHIPPED；业务失败回到 CONFIRMED 并保留预占；迟到结果不覆盖新指令 |
| [x] | P4-03 | P4-01 | 采购草稿/审批/取消、收货指令、采购相关 3 个 Topic、库存入库与结果处理 | 审批不提前入库；完成事件后订单 RECEIVED；失败回到 APPROVED；重复事件不重复入库 |
| [x] | P4-04 | P4-02、P4-03 | 应收应付生成、来源唯一约束、收付款及部分核销 | 完成事件金额准确；重复事件不重复入账；累计核销不超原始金额 |
| [x] | P4-05 | P4-02～P4-04 | 发货、收货、应收应付和核销 UI | 处理中、成功、失败和失败原因清晰可见；异步接口返回 202，不伪造即时成功 |
| [x] | P4-06 | P4-05 | AC-05 故障恢复、重复消息和 DLQ 演示步骤 | 停止/恢复 Accounting 后最终入账；重放 eventId 无重复效果；系统异常可重试，DLQ 不静默丢弃 |

**阶段出口：** AC-02、AC-04、AC-05 全部通过；销售和采购从建单到核销形成真实闭环。

**P4 验收结果：** P4-01～P4-06 均已完成。`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 的标准干净构建、迁移和启动通过；发货历史分页增量通过 `./mvnw -B -pl erp-crm-sales -am verify`，最新前端通过宿主与镜像内 `npm run build`。最终 `./scripts/smoke.sh` 退出码为 0：P2 完成 181 个真实请求，P3 完成 546 项断言，P4 完成 **97 个真实请求、403 项断言**，覆盖 AC-02、AC-04、AC-05、业务失败重试、迟到结果、原消息重驱和并发核销。真实 Chrome 由销售、采购、仓库和财务四类角色完成建单、确认/审批、发货/收货、收付款直至结清，页面无未处理异常或 HTTP 错误。16 个容器全部 healthy，资源调整与异常关机恢复记录见 `.doc/04-deployment-and-security.md` 第 17 节。P5 尚未开始。

## 7. 阶段 5：轻量生产与业务看板

**目标：** 完成库存服务内的生产本地事务和统计展示。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P5-01 | P4-06 | 生产订单、BOM 快照、下达预占和取消释放 | 组件不足整单失败；下达后不受 BOM 后续变更影响；取消释放全部预占 |
| [x] | P5-02 | P5-01 | 整单领料、整单完工及库存流水 | 组件在手/预占同步减少，产成品增加；重复请求和非法状态无重复效果 |
| [x] | P5-03 | P4-06 | 销售/采购金额、库存数量、应收应付余额看板 | 统计口径与文档一致，不展示无成本依据的利润；跨服务数据通过 API 组合 |
| [x] | P5-04 | P5-01～P5-03 | 生产、库存流水和看板 UI | AC-06 可在界面完整操作，异常原因和库存变化可追踪 |

**阶段出口：** AC-06 已通过；所有已承诺业务模块均有可操作 UI 和可追踪流水。

**P5 验收结果：** P5-01～P5-04 均已完成。生产订单支持创建、编辑、下达、取消、整单领料和整单完工，下达时保存 BOM 材料快照，预占、释放、消耗与完整库存流水均在 Inventory 本地事务内完成，不写 Outbox、RocketMQ 或财务记录；会计看板只按本 Schema 汇总应收应付原始金额和未核销余额，库存看板通过库存服务汇总 API 组合，不计算利润或成本。权限方面，`PRODUCTION` 新增 `mes:order:menu/read/write`，`FINANCE` 新增 `dashboard:menu/read`；库存汇总允许 `inventory:stock:read` 或 `dashboard:read`，库存明细、预占和流水仍只允许 `inventory:stock:read`。`DemoAccountInitializer` 对已有固定角色只增量授权本次新插入的权限，新角色获得完整目录；不回补管理员手动撤销的 grant，也不改动自定义角色。

构建与专项验收：`./mvnw -B clean verify` 全反应堆成功（仓库没有测试源码，Maven 的 “No tests to run” 不代表单元测试通过）；`ERP_MAVEN_MODE=verify ./scripts/start.sh` 退出码 0；修正前端过期阶段文案后 `npm run build` 成功（1775 模块），前端镜像内构建也通过。首次独立执行 `./scripts/p5-smoke.sh` 退出码 0，完成 153 个真实请求和 1107 项断言，覆盖权限、创建/编辑、幂等、版本冲突、并发下达、BOM 换版快照、取消、领料、完工、库存不足整单回滚、Outbox/财务无新增、看板对账以及分页筛选排序。真实 Chrome 157 完成 122 项 UI 断言、0 失败：主订单 `MO-20261207-3AF7201E`（id 8）使用 FG-001/WH-001、数量 1、BOM V1，经页面创建→下达→领料→完工；材料 MAT-001=2、MAT-002=1，下达预占 +2/+1，领料在手及预占各 -2/-1，完工 FG-001 在手 +1，形成 5 条流水和两条 CONSUMED 预占。FINANCE 看板四项财务和三项库存均与同源 API 一致，FINANCE 库存明细 API 返回 403、summary 返回 200，FINANCE 与 SALES 的生产页面/API 越权均返回 403；无 pageerror、console error 或意外 HTTP 错误，仅有两次预期 403 探测。中文、横向滚动和固定操作列已截图复核；临时运行库、驱动、profile、截图和报告均已清理，未纳入 Git；UI 验收产生的完成/取消记录按不物理删除约束保留，无残留未释放预占。

**最终回归与资源：** `./scripts/smoke.sh` 退出码 0：P2=181 请求、P3=549 断言、P4=103 请求/421 断言、P5=150 请求/1090 断言；AC-02/03/04/05/06、会计停启恢复、MySQL 暂停恢复、事件重放/DLQ、RocketMQ 实际收发、Seata/Sentinel 控制台、双地址、CORS、7 Schema、无物理外键、最小权限、日志脱敏、私钥隔离和端口收敛均通过。16 个容器全部 healthy，当前所有容器 `OOMKilled=false`；13:30 部署以来内核无新增 OOM，`MemAvailable` 为 3654148 kB（约 3569 MiB），Swap 已用 73380 kB（约 71.7 MiB），根盘 115 GiB、剩余约 49 GiB；Seata `RestartCount=2` 为历史保留，其他历史重启计数不应概括为全程为零。migration 最高版本仍为 System V1、Sales V4、Purchase V3、Inventory V7、Accounting V2，无新增 migration。以上只记录 P5 阶段验收当时的结果；P6 的 reset 脚本和 `06-demo-runbook.md` 由后续阶段补齐并通过验收，见第 8 节。

## 8. 阶段 6：容错、运维脚本与面试交付

**目标：** 将已完成系统整理为可重复演示、可解释取舍的交付物。

| 状态 | ID | 依赖 | 任务与交付物 | 验收标准 |
| --- | --- | --- | --- | --- |
| [x] | P6-01 | P5-04 | Sentinel 网关限流、查询慢调用熔断、Nacos 版本化规则 | AC-07 通过；写命令无假成功 Fallback；重启后规则仍可加载 |
| [x] | P6-02 | P5-04 | 启动、停止、初始化、重置、冒烟脚本、只读数据完整性核对 SQL 及 Compose 资源/日志限制 | 从干净环境按文档可启动；失败有明确提示；重置需确认且只影响本项目数据；核对 SQL 只报告异常，不自动补删数据 |
| [x] | P6-03 | P6-01、P6-02 | 全链路日志上下文、健康检查和单服务故障恢复检查 | 可用 traceId/订单号/eventId/XID 定位关键链路；敏感信息不泄露 |
| [x] | P6-04 | P6-02 | `06-demo-runbook.md`、演示数据说明、故障注入和面试讲解提纲 | 包含正常业务、AT 回滚、MQ 恢复/幂等、Sentinel、重置和常见排错；命令与真实文件一致 |
| [x] | P6-05 | P6-01～P6-04 | 前端细节、空状态/加载/错误处理、构建与启动体验整理 | 无阻断演示的前端错误；生产构建通过；浏览器只访问 Gateway |
| [x] | P6-06 | P6-01～P6-05 | AC-01～AC-08 全量回归及文档回写 | 标准后端/前端构建及真实业务/故障场景通过；数据库无外键约束、非法逻辑引用被服务拒绝且核对无异常；文档无过期描述 |

**P6 验收结果（2026-12-08）：** P6-01～P6-06 均已完成。根 `./scripts/smoke.sh` 退出码 0（任务 `bash-dt6mp7a1`），本次为完整 P2～P6 回归，不是只跑 P6。P2 完成 181 个真实请求（accounts=6、masterdata=6、bom_creates=9、forbidden=4、logout=1、concurrent_bom_pairs=3、concurrent_idempotency=ok）；P3 完成 549 项断言（direct_orders_created=6、contacts=3、opportunities=4、followups=1），AC-03 真实 Seata AT 回滚通过，ac03_order=12、ac03_xid=present、fixed_trace=82e3daea9cfd989cdd336c2a7e257176；P4 完成 101 个真实请求、415 项断言（salesOrder=14、purchaseOrder=5、accountingRecovery=passed、replayConflictDlq=passed、failureRetry=passed），AC-02/04/05 既有路径通过；P5 完成 150 个真实请求、1098 项断言（purchaseOrder=7、productionOrder=5、releasedCancelOrder=6、insufficientOrder=8、dashboard=matched、inventorySummary=matched），AC-06 通过；P6 摘要为 integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services。

P6 细节：163 项完整性检查 0 异常，覆盖 5 个业务 Schema、41 张要求业务表；非法逻辑引用 20 请求/168 断言，缺失供应商/仓库/产品、联系人客户不存在、应收应付目标不存在、生产产品类型非法均按预期失败，无相关业务行落库，临时 P6REF 产品恢复为 COMPONENT、BOM 保持 ACTIVE；六服务停启 77 请求/234 断言，Gateway 停止时明确为 Nginx 上游错误；Sentinel 41 请求/180 断言，动态 Nacos 延迟 4.186 秒生效，slowCalls=7、rateLimited=15，详情窗口 {200:5,429:15}，慢调用熔断、写命令真实失败、窗口后恢复和规则恢复均通过；终态探针 5 请求/23 断言；两次严格日志检查均 `passwordAssignments=0 knownSecretHits=0 datasourceConfigLines=0`；RocketMQ 真实 CLI 收发和 Proxy 检查通过。根 smoke 中的 P6 恢复/Sentinel 使用 `P6_RESTART_SERVICES=0`，因为恢复演练已真实重启，不声称另有独立冷重建。

构建、重置与 UI：此前已验收的 `ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 退出码 0，Maven BUILD SUCCESS、无测试源码；宿主和镜像前端 `npm run build` 均成功（1775 模块）。真实 reset dry-run/确认重建及完整性复核通过。Chrome 157 的 `p6ui-20261208072744` 为 79 PASS、0 SKIP、0 FAIL，角色分布 admin 29、sales 14、purchase 7、production 9、warehouse 11、finance 8；208 个 API 请求为 194×200、9×201、2×202、1×401、1×409、1×429，无 5xx，三个双击各只有 1 个 POST；无未处理 pageerror/console error，请求均同源 `/api`。临时 UI 文件、截图和字体配置已在验收后从本地临时目录清理，不纳入仓库。

基础设施：双入口、Gateway 路由、CORS、Nacos 7 YAML + 2 Sentinel JSON、六服务注册、MySQL 9.7.4 七 Schema、无物理外键、最小权限、回滚式 DML、注销 PTTL、Redis 故障关闭、JWT/BCrypt/PEM 日志检查、私钥仅 System、Seata/Sentinel 控制台和端口收敛均通过；最终 16 个容器 healthy。验收后资源快照（不是容量保证）：16 容器均 running/healthy、`OOMKilled=false`；本次启动以来 `journalctl -k -b` 的 OOM 关键词检索无输出；`free -h` 为 9.7 GiB 总内存、5.9 GiB used、3.8 GiB available，Swap 4.0 GiB、used 411 MiB；`df -h /` 为 115G、已用 71G、可用 40G、65%。边界：仓库没有单元测试源码；合法验收历史按不物理删除约束保留；普通冒烟不自动执行 reset；单节点演示无高可用；P6 完成不等于生产级 ERP。

**最终出口：** 2026-12-08 根回归退出码 0，AC-01～AC-08 既有路径全部通过，P6-01～P6-06 完成；演示手册可独立指导另一位开发者启动和讲解项目。该结论只覆盖当前单节点演示范围，不代表生产级 ERP 或高可用部署。

## 9. 需求到阶段追踪

| 需求范围 | 对应任务 |
| --- | --- |
| IAM、UI 登录与权限 | P2-02～P2-04 |
| CRM | P2-05、P3-01 |
| SAL、Seata AT | P3-02～P3-06、P4-02 |
| PUR | P4-03 |
| INV | P2-05、P3-03、P4-02～P4-03、P5-01～P5-02 |
| MES | P2-06、P5-01～P5-02、P5-04 |
| FIN | P4-04～P4-06、P5-03 |
| Nacos、OpenFeign、RocketMQ | P1-02～P1-05、P4-01～P4-06 |
| Sentinel、日志与健康 | P1-06、P6-01～P6-03 |
| UI、Compose 与演示 | P2-04、P6-02～P6-06 |

## 10. 执行规则

1. 当前内部任务清单只标记实际完成的编码/验收工作，不能以“代码已写”替代验收。
2. 每个阶段结束后汇报：完成项、实际验收结果、发现的问题、文档变化和下一阶段准备情况。
3. 发现设计缺陷时，先记录证据并更新相关文档；涉及范围或关键取舍变化时由用户决定。
4. 不修复与当前任务无关的问题，不额外引入 Elasticsearch、XXL-Job、TCC、Kubernetes 等未确认技术。
5. Git 提交和推送只执行用户已授权的阶段节点，使用 SSH 和 `main` 分支；不强制推送，不超出阶段范围提交，不执行全局 Docker 清理或删除用户其他数据。
6. 每阶段检查新增文件，临时探测、构建输出、日志和本地密钥不进入交付物。
7. Git 作者信息必须由用户配置或明确提供，不从 SSH 公钥注释猜测；认证失败时保留本地工作并报告，不切换到其他凭据方式。

## 11. 后续候选，不属于首版承诺

- Seata TCC、Saga 的补充案例和 Outbox 多实例调度。
- 多级 BOM、部分出入库、退货、调拨、盘点、批次/序列号。
- 总账、成本、发票和更完整财务流程。
- 刷新令牌、密钥轮换、数据权限和更完整安全加固。
- Kubernetes、中间件高可用、SkyWalking/Prometheus/Grafana。
- 自动化部署流水线和大规模性能压测。
