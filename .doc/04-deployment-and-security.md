# MotoERP 虚拟机部署与安全设计规格

- 文档状态：已确认
- 目标环境：VMware 中的 Ubuntu 24.04 虚拟机、单机 Docker Compose、学习与面试演示
- 外部访问：前端与 Gateway 绑定指定 VM 地址；中间件控制台只通过 SSH 隧道访问
- 本文不描述生产高可用、公网部署或中间件集群方案

## 1. 虚拟机环境基线

以下为迁移后实际检测到的环境，不再沿用原 WSL2 的硬件和工具版本：

| 项目 | 当前实测情况 |
| --- | --- |
| 虚拟化 | VMware，虚拟机 |
| 操作系统 | Ubuntu 24.04.5 LTS，x86-64，内核 6.8.0-151-generic |
| CPU | 4 vCPU |
| 内存 | 总计约 7.8 GiB，检查时约 6.5 GiB 可用 |
| Swap | 4 GiB，检查时未使用 |
| 磁盘 | 根文件系统共 38 GiB，约 25 GiB 可用 |
| Docker 数据 | `/var/lib/docker`，overlayfs |
| 局域网接口 | `ens160=192.168.1.2/24`，当前由 DHCP 分配 |
| WireGuard 接口 | `wg0=10.13.13.5/32` |
| 时间 | `Etc/UTC`，系统时钟已同步，NTP 服务 active |
| Java | Eclipse Temurin OpenJDK 25.0.5 |
| Maven | Apache Maven 3.10.0 |
| Docker | 29.1.3，服务 active/enabled |
| Docker Compose | v2.40.3 |
| Node.js | v26.13.0、npm 11.20.0；`libatomic.so.1` 已修复，可直接运行 |
| SSH | 服务 active，用于远程管理和控制台隧道 |
| Git | 已初始化 `main`，已配置当前仓库作者；`main` 跟踪 `origin/main` |
| GitHub | `git@github.com:qpzer/MotoERP.git`，SSH 认证及推送已验证；阶段 0 文档基线已推送 |

首版按 **4 vCPU + 8 GiB 内存**设计。若虚拟硬件再次调整，P1 必须重新执行资源和启动验证，不能只修改本表。

Node.js 运行故障已由用户修复；实测 `node --version`、`npm --version` 可直接执行，`libatomic.so.1` 解析到 `/lib/x86_64-linux-gnu/libatomic.so.1`，不再需要临时动态库路径。P1 仍须在前端工程建立后验证标准生产构建，不能以版本命令成功代替构建验收，也不静默降级 Node 或绕过构建。

## 2. 部署组件与版本基线

| 组件 | 基线 | 首版部署方式 | 主要用途 |
| --- | --- | --- | --- |
| MySQL | **9.7.4 LTS**，`mysql:9.7.4` | 单容器、本项目独立命名卷 | 业务、Nacos、Seata 数据 |
| Redis | P1 锁定稳定版本 | 单容器、命名卷 | JWT 注销、必要缓存 |
| Nacos | 3.1.1 | 单节点、MySQL 存储、开启认证 | 注册发现、配置中心 |
| Seata Server | 2.5.0 | 单 TC、DB 存储、注册到 Nacos | AT 全局事务协调 |
| RocketMQ | 5.3.1 | 单 NameServer、Broker 及所需 Proxy | 异步命令与事件 |
| Sentinel Dashboard | 1.8.9 | 单实例，仅 VM 回环地址 | 规则演示与运行观察 |
| 6 个应用服务 | 项目构建 | 各一个容器实例 | ERP 业务与接入 |
| 前端 Nginx | P1 锁定稳定镜像 | 单容器 | 托管 Vue 构建产物、反代 Gateway |

约束：

1. 不使用 `latest`、`mysql:9`、`mysql:9.7` 等可能改变实际版本的标签；MySQL 固定为 `mysql:9.7.4`，其余组件由 P1 锁定确切版本，并记录镜像架构和摘要。
2. Nacos、Seata、RocketMQ 的服务端和客户端组合必须通过真实调用验证。MySQL 镜像可执行不等于 Nacos、Seata、Flyway 与 9.7.4 已兼容。
3. 首版不启动 Elasticsearch、SkyWalking、Prometheus、Grafana、Kubernetes 或中间件集群。
4. 若 Sentinel Dashboard 与 JDK 25 不兼容，可使用其官方支持的独立 JDK 容器运行，不能因此降低业务服务的 JDK 25 基线。
5. 所有中间件均为单节点，控制台可访问不代表服务具备高可用能力。

### 2.1 MySQL 9.7.4 镜像复用与兼容边界

MySQL 9.7 属于官方 LTS 系列，不再使用“9.x 都是短期 Innovation 版本”的旧判断。版本依据见 [MySQL 发布模型](https://dev.mysql.com/doc/refman/9.7/en/mysql-releases.html) 和 [9.7.4 发布说明](https://dev.mysql.com/doc/relnotes/mysql/9.7/en/news-9-7-4.html)。

本机已实际检查并执行 `mysql:9.7.4`：

```text
RepoTags:    mysql:9.7.4
Platform:    linux/amd64
RepoDigest:  mysql@sha256:1f2ca53a9e94ff9f1f313099fa7dc7fb2f72e180ca5b2ef83574031e451bbbf1
Version:     mysqld Ver 9.7.4 for Linux on x86_64 (MySQL Community Server - GPL)
```

实施规则：

1. Compose 使用精确标签 `mysql:9.7.4` 和 `pull_policy: if_not_present` 复用本机镜像，避免不必要的重复拉取；P1 核对实际摘要仍与上述记录一致，发生镜像变化时重新验收。
2. **只复用镜像，不直接复用旧数据目录。** 本项目使用新的独立命名卷，不挂载 MySQL 8.x 或其他项目的既有数据卷；升级、迁移或复用旧数据不属于首版隐式启动流程。
3. 根 POM 统一检查并锁定业务服务实际使用的 MySQL Connector/J 版本，优先采用 Spring Boot 4.0.x 管理且经实测支持 MySQL 9.7.4 的版本。不得要求业务驱动仅因历史习惯停留在 8.x。
4. P1 检查 Nacos 3.1.1 和 Seata 2.5.0 镜像内的实际 JDBC 驱动。Seata 如需补充驱动，按其官方“2.5 及以上版本放入 `lib`”的方式实施并固定版本，不盲目替换其他运行库。
5. P1 必须依次通过：MySQL 空卷初始化和重启持久化、Nacos 官方 Schema 初始化及配置读写/重启保留、Seata DB 存储及真实 AT 提交/强制回滚，以及使用实际 Flyway/Connector/J 版本完成最小空 Schema 迁移和代表性 JDBC CRUD 探测。五个业务 Schema 的完整 Flyway 迁移及业务 CRUD 由 P2-01 继续验收。
6. 若兼容验证失败，先采用对应组件的官方兼容方案并记录证据；仍无法通过时向用户报告，另行确认是否回退到 MySQL 8.4 LTS，不静默改版本或删减中间件。

上述检查目前只证明本机镜像身份及 `mysqld` 可执行，**尚未启动本项目完整数据库和中间件链路**。

## 3. 目标文件布局

以下是实施阶段需要形成的部署文件，当前尚未创建：

```text
deploy/
├── compose/
│   ├── docker-compose.yml
│   └── .env.example
├── mysql/
│   ├── init/
│   └── conf/
├── nacos/
│   ├── config/
│   └── init/
├── seata/
│   └── init/
├── rocketmq/
└── security/
    └── README.md
scripts/
├── start.sh
├── stop.sh
├── init-demo.sh
├── reset-demo.sh
├── smoke.sh
└── demo/
    ├── seata-rollback.sh
    ├── mq-recovery.sh
    └── sentinel.sh
```

脚本名称是规划契约；若实施中更名，必须同步更新待办和演示手册。`deploy/security/README.md` 只说明本地密钥生成和挂载方法，不保存私钥。

## 4. VM 与 Compose 网络

### 4.1 地址管理

- VM 局域网地址为 `192.168.1.2`，WireGuard 地址为 `10.13.13.5`。
- 为 `ens160` 配置静态地址或在 DHCP 服务器上设置地址保留，避免重启后 IP 改变导致 Compose 绑定、CORS 和演示书签失效。
- `wg0` 地址和路由由用户现有 WireGuard 配置管理；项目不修改私钥、Peer 或路由配置。
- P1 启动前检查两个地址仍存在于本机接口；地址缺失时启动失败并给出明确提示，不回退到 `0.0.0.0`。

### 4.2 容器网络

- 应用和中间件加入独立的 `moto-erp-net` 桥接网络。
- 服务间使用容器服务名，不写入 VM IP、宿主机 IP 或容器动态 IP。
- Nacos 中注册的应用地址只服务于容器网络内调用，不把容器 IP 暴露给浏览器。
- 前端 Nginx 使用内部服务名反向代理 Gateway；浏览器 API 使用同源 `/api` 路径。
- 业务服务默认不发布 8081～8085 到 VM，外部流量只经 Gateway；调试端口通过显式 dev override 开启。

### 4.3 外部入口与绑定地址

| 入口 | VM 端口 | 绑定地址 | 允许范围 |
| --- | ---: | --- | --- |
| 前端 Nginx | 5173 | `192.168.1.2`、`10.13.13.5` | 局域网和 WireGuard 访问端 |
| Gateway | 8080 | `192.168.1.2`、`10.13.13.5` | 局域网和 WireGuard 访问端 |
| Nacos Console | 8848 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道 |
| Seata Console | 7091 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道 |
| Sentinel Dashboard | 8858 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道 |

前端和 Gateway 的 Compose 端口映射采用以下形式，不能只绑定 `0.0.0.0`：

```yaml
services:
  erp-frontend:
    ports:
      - "192.168.1.2:5173:80"
      - "10.13.13.5:5173:80"
  erp-gateway:
    ports:
      - "192.168.1.2:8080:8080"
      - "10.13.13.5:8080:8080"
```

最终服务名和容器端口以 P1 实际 Compose 为准，但双地址绑定原则不得省略。

Nacos Client gRPC、Seata TC、RocketMQ NameServer/Broker/Proxy、MySQL 和 Redis 的端口只在容器内部网络开放。确需 VM 调试时必须单独评审并绑定 `127.0.0.1`，不能为了方便直接开放整个端口段。

### 4.4 浏览器入口与 CORS

首版演示入口：

- `http://192.168.1.2:5173`
- `http://10.13.13.5:5173`
- Gateway 对应使用两个地址的 `8080` 端口。

CORS 允许上述两个前端 Origin，通过本地环境变量注入；不使用 `*`，不把数据库或中间件地址暴露给前端。Nginx 同源代理是默认调用方式，直接访问 Gateway 主要用于 API 和故障演示。

### 4.5 防火墙与 SSH 隧道

- P1 先检查现有防火墙和 WireGuard 策略，不重置用户现有规则。
- 只开放 5173、8080 及现有 SSH 所需端口；按 `ens160/wg0` 接口和实际访问来源收敛规则，其他入站端口默认拒绝。
- 不在未确认现有 SSH 访问的情况下启用可能断开远程会话的防火墙规则。
- MySQL 3306、Redis 6379、RocketMQ 9876/109xx、Seata 8091 和业务服务 8081～8085 不得通过两个外部地址访问。
- 中间件控制台通过 SSH 隧道访问，例如将本地 8848、7091、8858 转发到 VM 回环地址；使用局域网或 WireGuard 地址建立 SSH 会话均可。

## 5. 初始化与启动顺序

### 5.1 启动前检查

1. 检查 Ubuntu、4 vCPU、约 8 GiB 内存、Swap、可用磁盘和 Docker 状态。
2. 检查 `192.168.1.2`、`10.13.13.5`、SSH、NTP 和 5173/8080 等端口占用。
3. 复验 `node --version`、`npm --version` 及 `libatomic.so.1` 的系统解析；前端工程建立后执行真实生产构建，不再安排临时动态库绕过方案。
4. 使用 `docker image inspect mysql:9.7.4` 核对本机镜像、`linux/amd64` 架构和记录摘要；Compose 必须固定 `mysql:9.7.4` 及 `pull_policy: if_not_present`，不得改用漂浮标签。
5. 检查 Git 作者信息和 `git ls-remote git@github.com:qpzer/MotoERP.git`，但不读取私钥或输出认证材料。
6. 根文件系统可用空间低于 5 GiB 时停止全量部署并报告，不使用全局 Docker 清理释放空间。

### 5.2 启动顺序

1. 使用本项目新的独立命名卷启动 `mysql:9.7.4` 和 Redis，等待真实健康检查通过；不得自动挂载或升级旧项目数据卷。
2. 执行基础设施初始化：创建独立 Schema 和最小权限账号，在 MySQL 9.7.4 上执行 Nacos 3.1.1、Seata 2.5.0 各自版本的官方 SQL。
3. 启动 Nacos，等待控制台和客户端所需端口可用，导入版本化配置，并实际验证配置写入、读取和重启后保留。
4. 启动 Seata Server、RocketMQ 和 Sentinel Dashboard，验证 Seata DB 存储和 TC 注册、Broker 集群状态及 Topic 自动创建策略；随后由 P1-04 验证真实 AT 提交和强制回滚。
5. 启动业务服务；确认实际 Flyway 与 Connector/J 版本支持 MySQL 9.7.4 后，由各服务执行自己的 Schema 迁移和 AT `undo_log` 初始化。
6. 启动 Gateway 和前端，检查所有服务注册、健康状态和双地址绑定。
7. 执行幂等演示数据初始化，再通过两个 VM 地址运行真实 API/UI 冒烟链路。

`depends_on` 只能表达顺序，不能代替健康检查和失败提示。启动脚本应在失败时指出具体组件和日志位置，不能无限等待。任一 MySQL 兼容检查失败时停止后续扩链并报告，不能跳过失败组件后继续宣称 P1 通过。

### 5.3 数据库初始化分工

- MySQL 初始化脚本：只负责 Schema、服务账号和权限，不承载业务表。
- Nacos/Seata：使用与所锁定版本匹配的官方 SQL，保存于各自版本化初始化目录；官方 SQL 能在 MySQL 9.7.4 完整执行才算通过，不能只检查建库成功。
- 业务表：由各服务自己的 Flyway migration 创建，必须从空 Schema 全量执行成功。
- `undo_log`：由 `erp-crm-sales` 和 `erp-inventory-mes` 的迁移分别创建在 `erp_sales`、`erp_inventory`。
- 演示数据：独立于 Schema migration，使用显式 `demo` 初始化流程；不得让常规启动隐式插入演示订单。

每个应用使用只能访问自身 Schema 的数据库账号，不能使用 MySQL root 连接业务库。

### 5.4 演示账号与数据

- 预置 `admin`、`sales`、`purchase`、`warehouse`、`production`、`finance` 等登录名。
- 演示密码由本地 `ERP_DEMO_*` 环境变量提供；仓库只保存变量名和占位符。
- System 的演示初始化器在启动时生成密码哈希，日志不得输出密码或哈希。
- 业务演示数据包含产品、两个仓库、期初库存、客户、供应商和单层 BOM；AT/MQ 故障演示使用独立单据。
- 初始化可重复执行，业务唯一键用于识别已存在数据。

## 6. 配置与密钥管理

### 6.1 配置来源

1. 根 POM/Compose 锁定版本与部署参数。
2. Nacos 保存非敏感公共配置和服务配置。
3. 本地 `.env` 保存数据库密码、Nacos/Seata 控制台凭据、演示密码和允许的前端 Origin。
4. RSA 私钥/公钥通过本地文件挂载，私钥只挂载给 `erp-system`。
5. GitHub 使用用户已配置的 SSH 认证；仓库、日志和文档不保存 SSH 私钥或 GitHub Token。

提供 `deploy/compose/.env.example` 作为变量清单，真实 `.env` 必须被 `.gitignore` 排除。工具、日志、文档和命令输出不得读取或展示真实秘密文件内容。

### 6.2 Nacos 配置

- Namespace：`erp-local`；Group：`MOTO_ERP`。
- Data ID：`moto-erp-common.yaml` 和 `${spring.application.name}.yaml`。
- 使用 Spring Boot 4 / SCA 2025.1 支持的 `spring.config.import`。
- 应用缺失必需配置时启动失败，不静默回退到公共默认密码或错误地址。
- Sentinel 规则由版本化 Nacos 配置加载；Dashboard 用于观察和演示，不假定开源 Dashboard 会自动把修改持久化到 Nacos。

### 6.3 JWT 密钥

- 本地初始化脚本生成 RSA 密钥对到未跟踪目录，已有密钥时不覆盖。
- `erp-system` 只读挂载私钥和公钥；Gateway 及其他业务服务只挂载公钥。
- 密钥文件权限限制为当前用户可读，不能打入前端、公共镜像或 Nacos 公共配置。
- 首版不实现密钥轮换；文档明确说明这是演示限制。

## 7. 认证与授权

### 7.1 JWT

- 算法：RS256。
- Claims：`iss=moto-erp`、`aud=moto-erp`、`sub`、`username`、`authorities`、`jti`、`iat`、`exp`。
- 访问令牌有效期默认 120 分钟；首版不实现刷新令牌。
- Gateway 和每个业务服务验证签名、issuer、audience 和有效期。
- Gateway 对注销 `jti` 查询 Redis，Key 为 `erp:auth:revoked:{jti}`，TTL 不超过令牌剩余有效期。
- Redis 注销状态查询失败时，受保护请求失败关闭并返回 503，不能跳过安全检查。
- 业务服务默认无法从 VM 外部直接访问；Feign 透传当前用户 JWT，业务服务再次鉴权。
- MQ 消费不伪造用户身份，审计主体记录 `SYSTEM` 和原始事件中的 `createdBy/traceId`。

### 7.2 密码与前端令牌

- 密码使用 Spring Security 支持的 BCrypt 哈希，强度使用当前默认或明确更高配置。
- 登录失败信息不区分“用户不存在”和“密码错误”，避免账号枚举。
- 前端使用 Authorization Bearer，令牌保存在当前标签会话中；首版不引入 Cookie 认证和 CSRF 体系。
- 文档明确说明前端存储仍需防范 XSS，生产系统应进一步评估 HttpOnly Cookie、CSRF、刷新令牌和内容安全策略。
- 两个 VM 地址均为内网地址，不代表传输已加密；首版 HTTP 仅限受控演示网络，公网部署必须重新设计 TLS、域名和安全策略。

## 8. 中间件与管理端安全

- Nacos 开启认证并替换所有公开默认密钥，不使用官方文档中的示例 SecretKey。
- Seata 控制台设置本地凭据，TC 仅在内部网络开放。
- MySQL、Redis 不暴露到 VM 外部；Redis 设置本地密码并仅开放必要命令面。
- RocketMQ 首版通过容器内部网络隔离，不向局域网或 WireGuard 发布端口；ACL 不列入首版必做范围。
- Sentinel、Nacos、Seata 控制台只绑定 `127.0.0.1`，通过 SSH 隧道访问。
- Actuator 只开放 `health/readiness`、`health/liveness` 和经过评审的指标端点，不开放 `env`、`configprops`、`heapdump`。
- 日志统一脱敏密码、Authorization、JWT、私钥、数据库连接串和密钥材料。

以上是受控虚拟机演示的安全边界，不宣称达到零信任、密钥托管或生产审计要求。

## 9. 健康、日志与资源控制

### 9.1 健康检查

- 每个应用提供 readiness 和 liveness；readiness 失败时不视为可接业务流量。
- MySQL 使用真实连接检查，Redis 使用带认证 ping，Nacos/Seata/RocketMQ 使用对应版本的实际管理或客户端检查。
- `smoke.sh` 必须通过 Gateway 和业务链路检查，并分别验证两个 VM 入口，不能只检查端口打开。

### 9.2 日志

- 应用输出结构化或键值一致的日志，包含时间、级别、服务名、traceId 和必要业务 ID。
- AT 演示记录 XID，MQ 演示记录 eventId、Topic、消费组和业务单号。
- 不记录完整 Outbox 敏感载荷、密码、令牌或数据库凭据。
- Compose 设置日志大小和文件数上限，避免重复故障演示占满有限的 VM 磁盘。

### 9.3 4 核 8 GiB 资源预算

以下为 P1 的初始预算范围，不是未经实测的性能承诺；最终限制以全组件启动结果为准：

| 资源组 | 初始内存预算 | 说明 |
| --- | ---: | --- |
| Ubuntu、SSH、Docker 及突发余量 | 约 1.5 GiB | 不把 Swap 当作可持续内存使用 |
| MySQL 9.7.4 | 640～768 MiB | 单实例、小缓冲池，仅学习演示；P1 按 9.7.4 实测调整，不套用 8.x 内存结论 |
| Nacos | 640～768 MiB | 单节点，JVM 堆小于容器上限 |
| Seata Server | 512～640 MiB | 单 TC 演示配置，不照搬生产容量建议 |
| RocketMQ 全组件 | 约 1～1.25 GiB | NameServer、Broker、Proxy 合计 |
| 6 个应用服务 | 合计约 1.5～2 GiB | 单实例、小堆，按实际负载分别调整 |
| Redis、Sentinel、Nginx | 合计约 384～512 MiB | 不启用额外监控组件 |

执行规则：

1. 为每个 Java 容器设置合理的 `Xmx` 和 Compose 内存限制，堆、元空间、直接内存和线程栈都要纳入容器上限。
2. 全量 Maven/Node 构建尽量与全业务运行错峰，避免 4 vCPU 和内存同时打满。
3. P1 记录全组件启动后的内存、Swap、OOM 和磁盘基线；若频繁换页或 OOM，先报告实测数据，再与用户协商调整 VM 资源或非必要控制台。
4. 不减少已承诺的 6 个应用和核心中间件来掩盖容量问题，不通过 Swap 持续增长宣称运行成功。
5. Maven 本地仓库、npm 缓存、Docker 镜像和命名卷纳入磁盘监控；只能清理由本项目明确产生且确认不需要的文件。

## 10. 数据持久化、停机与重置

- MySQL 9.7.4、Redis、Nacos/Seata 所需数据使用明确命名卷；MySQL 卷必须专用于本项目并在 P1 记录实际名称。
- 复用本机 `mysql:9.7.4` 镜像不等于复用数据卷；不得直接挂载 MySQL 8.x 或其他项目的数据目录，也不得未经确认执行数据库升级或迁移。
- `stop.sh` 默认保留数据；`reset-demo.sh` 才是显式破坏性操作。
- 重置脚本必须打印将删除的演示 Schema/数据范围，并要求输入指定确认文本。
- 重置优先停止业务容器，仅重建五个业务 Schema 并重新迁移/播种；不默认删除其他 Docker 资源。
- 虚拟机关机或快照前先正常停止应用和中间件，避免 Seata/RocketMQ/MySQL 在写入过程中被强制断电。
- Docker 已设置开机启用；应用容器使用经评审的 restart policy，但自动重启不能代替健康检查和启动顺序控制。
- VM 快照由用户控制，不将快照视为仓库、数据库备份或密钥管理的替代品。
- 不得使用 `docker system prune`、删除用户其他卷或全局清理命令解决本项目问题。

## 11. Git 交付约定

- 远程仓库：`git@github.com:qpzer/MotoERP.git`。
- 默认分支：`main`，在空仓库上初始化，不与无关历史强行合并。
- 阶段 0 文档已确认，并以 `fa36de9` 提交推送；D0-08 和 Git 状态通过随后的小提交回写。P1～P6 每阶段验收后提交并推送，用户已授权该提交节奏。
- 当前仓库已配置 Git `user.name`、`user.email`；新环境或新克隆首次提交前仍需检查作者信息，不得从 SSH 公钥注释猜测作者身份。
- 推送只使用用户已配置的 SSH 认证；不读取、复制或打印私钥，不切换到 Token 或在 URL 中嵌入凭据。
- 不强制推送，不自动创建 PR，不提交 `.env`、私钥、构建产物、日志或本地缓存。
- 认证或作者信息缺失时暂停 Git 操作并说明，代码和文档验收不因此伪装完成。

## 12. 部署验收

P1 和最终交付分别执行适用部分：

1. 从只有源码、文档和本地环境变量的状态开始，按命令完成构建和启动。
2. Node.js/npm 无需临时动态库路径即可直接运行，后端和前端标准生产构建通过。
3. 所有必需容器健康，6 个应用注册到正确 Nacos Namespace。
4. 前端和 Gateway 可通过 `192.168.1.2`、`10.13.13.5` 访问，且只发布 5173/8080 等已批准入口。
5. Nacos、Seata、Sentinel 控制台不能经两个外部地址直接访问，但可通过 SSH 隧道打开。
6. MySQL、Redis、RocketMQ 和业务服务不能从 VM 外部绕过 Gateway 访问。
7. 前端只通过 Gateway 完成登录和真实 API 调用，CORS 与两个 Origin 一致。
8. 业务服务未使用 root 数据库账号；系统时间同步正常。
9. 重启单个业务服务后能够恢复；停止 Accounting 后消息可积压并在恢复后继续。
10. 全组件运行无明显 OOM、持续 Swap 增长或磁盘失控，实测资源已回写文档。
11. 重启环境后数据保留，重置脚本经确认后只清理本项目演示数据。
12. 文档、Compose、脚本中的版本、地址、端口、路径、变量名和健康检查完全一致。
