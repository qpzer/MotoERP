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
| 内存 | VMware 配置 10 GiB，Ubuntu 识别约 9.7 GiB；全栈运行快照见 9.3 |
| Swap | 4 GiB；扩容后全栈运行及冒烟复验时未使用 |
| 磁盘 | 虚拟盘 120 GiB；`/dev/sda3` 与 LVM 根卷均为 116.9 GiB，ext4 根文件系统容量 115 GiB，扩容后约 82 GiB 可用 |
| Docker 数据 | `/var/lib/docker`，overlayfs |
| 局域网接口 | `ens160=192.168.1.20/24`，用户已固定局域网地址 |
| WireGuard 接口 | `wg0=10.13.13.5/32` |
| 时间 | `Etc/UTC`，系统时钟已同步，NTP 服务 active |
| Java | 构建 Eclipse Temurin OpenJDK 25.0.5+8；容器运行 Temurin 25.0.5.1+2 |
| Maven | 宿主 Apache Maven 3.10.0；项目 `./mvnw` 使用 Maven 3.9.11（wrapper 脚本 3.3.4） |
| Docker | 29.1.3，服务 active/enabled |
| Docker Compose | v2.40.3 |
| Node.js | v26.13.0、npm 11.20.0；`libatomic.so.1` 已修复，可直接运行 |
| SSH | 服务 active，用于远程管理和控制台隧道 |
| Git | 已初始化 `main`，已配置当前仓库作者；`main` 跟踪 `origin/main` |
| GitHub | `git@github.com:qpzer/MotoERP.git`，SSH 认证及推送已验证；阶段 0 文档基线已推送 |

当前按 **4 vCPU + 10 GiB 内存 + 120 GiB 虚拟盘**运行。扩容后已重新检查容器健康并执行完整冒烟；若虚拟硬件再次调整，仍需重新执行资源和启动验证，不能只修改本表。

Node.js 运行故障已由用户修复；实测 `node --version`、`npm --version` 可直接执行，`libatomic.so.1` 解析到 `/lib/x86_64-linux-gnu/libatomic.so.1`，不再需要临时动态库路径。前端已在 Node 26.13.0 下完成标准生产构建并生成 Nginx 运行镜像；不以版本命令成功代替构建验收，也不静默降级 Node 或绕过构建。

## 2. 部署组件与版本基线

| 组件 | 基线 | 首版部署方式 | 主要用途 |
| --- | --- | --- | --- |
| MySQL | **9.7.4 LTS**，`mysql:9.7.4` | 单容器、本项目独立命名卷 `moto-erp-mysql-data` | 业务、Nacos、Seata 数据 |
| Redis | 8.2.2，`redis:8.2.2` | 单容器、命名卷 `moto-erp-redis-data` | JWT 注销、必要缓存 |
| Nacos | 3.1.1，`nacos/nacos-server:v3.1.1`；镜像内 Connector/J 8.2.0 | 单节点、MySQL 存储、开启认证 | 注册发现、配置中心 |
| Seata Server | 2.5.0，`apache/seata-server:2.5.0`；JDBC Connector/J 9.7.0 | 单 TC、DB 存储、注册到 Nacos | AT 全局事务协调 |
| Seata Console | 2.5.0，`apache/seata-naming-server:2.5.0` | 独立容器，仅回环发布 7091 | 控制台观察（官方标记 experimental） |
| RocketMQ | 5.3.1，`moto-erp/rocketmq:5.3.1`（基于 `apache/rocketmq:5.3.1`） | 单 NameServer、Broker 及 Proxy | 异步命令与事件 |
| Sentinel Dashboard | 1.8.9，独立 Temurin 8 容器 | 单实例，仅 VM 回环地址 8858 | 规则演示与运行观察 |
| 应用框架 | Spring Boot 4.0.10、Spring Cloud 2025.1.5、SCA 2025.1.0.0 | 构建进各应用镜像 | 业务服务基础框架 |
| 应用数据访问与迁移 | MyBatis-Plus 3.5.17、Flyway 11.14.1、Connector/J 26.10.0 | 构建进各应用镜像 | ORM、Schema 迁移、JDBC |
| 6 个应用服务 | 项目构建，Temurin 25.0.5.1 运行 | 各一个容器实例 | ERP 业务与接入 |
| 前端 Nginx | 1.28.0，`nginx:1.28.0-alpine` | 单容器 | 托管 Vue 构建产物、反代 Gateway |
| 前端构建 | Node 26.13.0、npm 11.20.0 | 多阶段构建 | 生成静态产物 |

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

1. Compose 使用精确标签 `mysql:9.7.4` 和 `pull_policy: if_not_present` 复用本机镜像，避免不必要的重复拉取；本次已核对实际 RepoDigest 与 2.2 节记录一致，发生镜像变化时重新验收。
2. **只复用镜像，不直接复用旧数据目录。** 本项目使用新的独立命名卷，不挂载 MySQL 8.x 或其他项目的既有数据卷；升级、迁移或复用旧数据不属于首版隐式启动流程。
3. 根 POM 已锁定业务服务使用 MySQL Connector/J **26.10.0**，并在 MySQL 9.7.4 上完成迁移与代表性 JDBC CRUD。不得要求业务驱动仅因历史习惯停留在 8.x。
4. Nacos 3.1.1 镜像内实际为 Connector/J **8.2.0**，沿用镜像自带驱动，不替换。Seata 2.5.0 官方 FAQ 写“2.5 及以上版本放入 `lib`”，实际镜像目录为 `/seata-server/libs`；本项目把固定版本 `mysql-connector-j-9.7.0.jar` 挂载到该目录，并用 SHA-256 校验，不盲目替换其他运行库。
5. P1 最终验收已在全新 `moto-erp-mysql-data` 卷（2026-12-05T14:04:03Z 创建）上覆盖并通过：MySQL 9.7.4 初始化、重启持久化、Nacos 10 张官方表、Seata 5 张官方表、最小权限账号和 root 仅本机；`erp_sales` 仅 `flyway_schema_history` 和 `undo_log`，`erp_inventory` 仅 `flyway_schema_history`、`inbox_message` 和 `undo_log`，其余业务 Schema 无 P1 表或 P1 Flyway 记录（仅保留空的 `flyway_schema_history`），全部项目 Schema 无物理外键。Flyway 11.14.1 / Connector/J 26.10.0 的迁移和代表性 JDBC CRUD 已在 P1 期间验证；五个业务 Schema 的完整业务建表和 CRUD 仍由 P2-01 继续验收。
6. Flyway 11.14.1 启动日志明确警告：MySQL 9.7 高于其 verified 版本（日志原文为 `latest verified version of MySQL is 8.1`；官方文档当前列出的 MySQL verified 版本最高为 9.4）。两者都低于 9.7，实测迁移和 CRUD 成功不等于官方认证支持；本项目不回退 MySQL，也不把该警告写成“官方兼容”。
7. 若后续兼容验证失败，先采用对应组件的官方兼容方案并记录证据；仍无法通过时向用户报告，另行确认是否回退到 MySQL 8.4 LTS，不静默改版本或删减中间件。

上述检查已在 P1-07 最终新命名卷和 `ERP_MAVEN_MODE=clean-verify` 干净构建下复验通过；本文资源与验收数据取自最终运行。

### 2.2 已核实镜像摘要

以下为本机实际镜像的 `RepoDigests`（`linux/amd64`）：

| 镜像 | RepoDigest |
| --- | --- |
| `mysql:9.7.4` | `mysql@sha256:1f2ca53a9e94ff9f1f313099fa7dc7fb2f72e180ca5b2ef83574031e451bbbf1` |
| `redis:8.2.2` | `redis@sha256:9c95d90b51312dc91205f4245991c6c09fca34ee829e6d76d710740e2e726867` |
| `nacos/nacos-server:v3.1.1` | `nacos/nacos-server@sha256:1449f413949e5b2e448e258b9b5e4d8a7c1a8413e597fea36b55dcd53217c115` |
| `apache/seata-server:2.5.0` | `apache/seata-server@sha256:9e5fa6c2b6e6c5a70a1d478a568def7e42d941d253e46f27e6601b37581d61c0` |
| `apache/seata-naming-server:2.5.0` | `apache/seata-naming-server@sha256:9eb02bc75f353b385b9bf0f386c14beedb1ff708c03c181f3e6ca7934f5cc984` |

`moto-erp/*:local` 由本项目源码构建，没有远端 registry 摘要；RocketMQ 和 Sentinel 的本地镜像分别基于 `apache/rocketmq:5.3.1` 和 `eclipse-temurin:8-jre-jammy`。Compose 注释中的 index digest 与上表 RepoDigest 是不同标识，实际复用校验以 `docker image inspect` 的 RepoDigest 与 `scripts/preflight.sh` 记录为准。基础镜像仍使用官方系列标签；这些标签未来可能指向新补丁，干净环境重建时须复核实际运行时版本与摘要。本次离线导入镜像的本地摘要与官方 index 不同，因此未在 `FROM` 中强行加入官方 index digest，避免本机构建误触发网络拉取。

## 3. 目标文件布局

以下为当前主要部署文件；P1 临时证据脚本 `scripts/p1-verify.sh` 已移除。

```text
deploy/
├── compose/
│   ├── docker-compose.yml              # include 三个片段
│   ├── mysql-nacos-seata.compose.yml
│   ├── middleware.compose.yml
│   ├── application.compose.yml
│   ├── .env.example
│   └── .gitignore
├── mysql/
│   ├── conf/moto-erp.cnf
│   └── init/{01-schemas.sql,02-accounts.sh,03-nacos-schema.sh,04-seata-schema.sh}
├── nacos/
│   ├── config/
│   └── init/{mysql-schema.sql,bootstrap.sh}
├── seata/
│   ├── conf/{application.yml,console-application.yml}
│   ├── init/{mysql.sql,vgroup-mapping.sql}
│   └── lib/mysql-connector-j-9.7.0.jar(+.sha256)
├── rocketmq/
│   ├── Dockerfile
│   ├── conf/
│   └── README.md
├── sentinel/
│   ├── Dockerfile
│   ├── docker-entrypoint.sh
│   ├── sentinel-dashboard-1.8.9.jar(+.sha256)
│   └── README.md
├── nginx/default.conf
└── security/README.md
scripts/
├── preflight.sh
├── prepare-security.sh
├── start-infrastructure.sh
├── start.sh
├── stop.sh
├── init-demo.sh
├── smoke.sh
├── p4-smoke.sh
├── p5-smoke.sh
├── p6-smoke.sh
├── p6-reference-smoke.sh
├── p6-recovery-smoke.sh
├── p6-sentinel-smoke.sh
├── p6-state-check.sh
├── p6-log-check.sh
├── p6-integrity-smoke.sh
├── reset-demo.sh
├── rocketmq-smoke.sh
├── rocketmq-event-tool.sh
└── sentinel-smoke.sh
```

`prepare-security.sh` 和 `init-demo.sh` 属 P2 已交付脚本。P6-02 的脚本已落地：`reset-demo.sh`、`p6-*` 专项脚本和 `deploy/mysql/checks/integrity.sql`；`06-demo-runbook.md` 已随 P6-06 验收完成，结果见第 19 节。仓库中没有 `scripts/demo/*` 目录，不要引用。`deploy/security/README.md` 只说明 SSH 隧道和本地密钥挂载方法，不保存私钥。RSA 密钥仅位于被 Git 忽略的 `deploy/security/keys/`。

## 4. VM 与 Compose 网络

### 4.1 地址管理

- VM 局域网地址为 `192.168.1.20`，WireGuard 地址为 `10.13.13.5`。
- 为 `ens160` 配置静态地址或在 DHCP 服务器上设置地址保留，避免重启后 IP 改变导致 Compose 绑定、CORS 和演示书签失效。
- 地址变更后须通过标准启动让 Compose 重建端口映射有差异的 Gateway/前端容器；仅修改文本不会迁移现有容器，也不能让仍在使用旧地址的端口绑定生效。`prepare-security.sh` 会处理精确匹配的旧演示 Origin，再执行地址、健康检查和双地址绑定验收。
- `wg0` 地址和路由由用户现有 WireGuard 配置管理；项目不修改私钥、Peer 或路由配置。
- P1 启动前检查两个地址仍存在于本机接口；地址缺失时启动失败并给出明确提示，不回退到 `0.0.0.0`。

### 4.2 容器网络

- 应用和中间件加入独立的 `moto-erp-net` 桥接网络。
- 服务间使用容器服务名，不写入 VM IP、宿主机 IP 或容器动态 IP。
- Nacos 中注册的应用地址只服务于容器网络内调用，不把容器 IP 暴露给浏览器。
- 前端 Nginx 使用内部服务名反向代理 Gateway；浏览器 API 使用同源 `/api` 路径。`deploy/nginx/default.conf` 使用 Docker 内嵌 DNS `resolver 127.0.0.11 valid=5s ipv6=off`，并通过变量 `proxy_pass` 在请求时解析 `erp-gateway:8080`。Gateway 容器被重建并更换 IP 后由 5 秒 TTL 自动生效，不需要 reload Nginx，也不改变 `/api` 前缀。
- 业务服务默认不发布 8081～8085 到 VM，外部流量只经 Gateway；调试端口通过显式 dev override 开启。

### 4.3 外部入口与绑定地址

| 入口 | VM 端口 | 绑定地址 | 允许范围 |
| --- | ---: | --- | --- |
| 前端 Nginx | 5173 | `192.168.1.20`、`10.13.13.5` | 局域网和 WireGuard 访问端 |
| Gateway | 8080 | `192.168.1.20`、`10.13.13.5` | 局域网和 WireGuard 访问端 |
| Nacos Console | 8848 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道；容器内 Console 监听 8080 |
| Seata Console | 7091 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道；容器内 `seata-naming-server` 监听 8081 |
| Sentinel Dashboard | 8858 | `127.0.0.1` | 仅 VM 本机及 SSH 隧道 |

Nacos 3.x 的 Server 与 Console 端口不同：Server/client 使用容器内 8848 和 gRPC 9848，Console 使用容器内 8080。宿主机仅把 8848 映射到 Console 8080，因此通过 SSH 隧道访问 `127.0.0.1:8848` 看到的是 Console，不是 Nacos Server 的 8848。容器内 Server 8848/9848 不对宿主机发布。

Seata TC 使用容器内 8091；Console 由独立 `apache/seata-naming-server:2.5.0` 容器提供，容器内 8081 映射到宿主 `127.0.0.1:7091`，未占用 TC 的 8091。Seata 官方将 Console 标记为 experimental；最终验收已验证控制台页面和登录 API，TC 全局事务列表接入不在 P1 范围。

前端和 Gateway 的 Compose 端口映射采用以下形式，不能只绑定 `0.0.0.0`：

```yaml
services:
  erp-frontend:
    ports:
      - "192.168.1.20:5173:80"
      - "10.13.13.5:5173:80"
  erp-gateway:
    ports:
      - "192.168.1.20:8080:8080"
      - "10.13.13.5:8080:8080"
```

实际 Compose 已按上述双地址绑定并通过启动脚本检查；后续修改不得省略双地址原则。

Nacos Client gRPC、Seata TC、RocketMQ NameServer/Broker/Proxy、MySQL 和 Redis 的端口只在容器内部网络开放。确需 VM 调试时必须单独评审并绑定 `127.0.0.1`，不能为了方便直接开放整个端口段。

### 4.4 浏览器入口与 CORS

首版演示入口：

- `http://192.168.1.20:5173`
- `http://10.13.13.5:5173`
- Gateway 对应使用两个地址的 `8080` 端口。

CORS 允许上述两个前端 Origin，通过本地环境变量注入；不使用 `*`，不把数据库或中间件地址暴露给前端。Nginx 同源代理是默认调用方式，直接访问 Gateway 主要用于 API 和故障演示。

### 4.5 防火墙与 SSH 隧道

- P1 先检查现有防火墙和 WireGuard 策略，不重置用户现有规则。
- 只开放 5173、8080 及现有 SSH 所需端口；按 `ens160/wg0` 接口和实际访问来源收敛规则，其他入站端口默认拒绝。
- 不在未确认现有 SSH 访问的情况下启用可能断开远程会话的防火墙规则。
- MySQL 3306、Redis 6379、RocketMQ 9876/109xx、Seata 8091 和业务服务 8081～8085 不得通过两个外部地址访问。
- 中间件控制台通过 SSH 隧道访问；使用局域网或 WireGuard 地址建立 SSH 会话均可。一次建立全部隧道：

```bash
ssh -N -o ExitOnForwardFailure=yes \
  -L 8848:127.0.0.1:8848 \
  -L 7091:127.0.0.1:7091 \
  -L 8858:127.0.0.1:8858 \
  <vm-user>@192.168.1.20
```

WireGuard 地址只需把目标主机改为 `10.13.13.5`。也可以分别建立单条隧道，例如 `ssh -N -o ExitOnForwardFailure=yes -L 8848:127.0.0.1:8848 <vm-user>@192.168.1.20`。隧道只转发 VM 回环端口，不改变 Compose 绑定；关闭 SSH 会话即停止访问。

最终验收已使用临时 ed25519 密钥实际建立到 VM `127.0.0.1` 的 Nacos 8848、Seata 7091、Sentinel 8858 三条转发，三个控制台均返回 HTTP 200；测试后已恢复 `authorized_keys` 原内容并删除临时密钥，未保留额外密钥或隧道进程。

## 5. 初始化与启动顺序

### 5.1 启动前检查

1. 检查 Ubuntu、4 vCPU、约 10 GiB 内存、Swap、可用磁盘和 Docker 状态。
2. 检查 `192.168.1.20`、`10.13.13.5`、SSH、NTP 和 5173/8080 等端口占用。
3. 复验 `node --version`、`npm --version` 及 `libatomic.so.1` 的系统解析；前端标准生产构建已在 Node 26.13.0 下通过，不再安排临时动态库绕过方案。
4. 使用 `docker image inspect mysql:9.7.4` 核对本机镜像、`linux/amd64` 架构和记录摘要；Compose 必须固定 `mysql:9.7.4` 及 `pull_policy: if_not_present`，不得改用漂浮标签。
5. 检查 Git 作者信息和 `git ls-remote git@github.com:qpzer/MotoERP.git`，但不读取私钥或输出认证材料。
6. 根文件系统可用空间低于 5 GiB 时停止全量部署并报告，不使用全局 Docker 清理释放空间。
7. 旧 `mysql` 容器已停止，旧卷 `mysql_mysql-data` 保留；后续不得删除、迁移或复用其卷，也不得把它接入本项目 Compose。

### 5.2 启动顺序

实际入口为 `scripts/start.sh`，顺序如下：

1. `scripts/prepare-security.sh` 在 `.env` 已存在时复用或生成本地 RSA 密钥和缺失的 `ERP_DEMO_*` 密码变量，并补齐 System 的 UID/GID；已有秘密不覆盖、不打印。只有一个密钥文件或密钥不匹配时失败，不擅自删除重建。局域网地址改为 `192.168.1.20` 后，该脚本仅当 `ERP_FRONTEND_ORIGINS` 精确等于旧的两个演示 Origin 时迁移为新组合，不回显该配置，不覆盖自定义 Origin；重复执行不会重复修改。
2. `scripts/preflight.sh` 检查 Ubuntu、4 vCPU、约 10 GiB 内存、Swap、磁盘、`192.168.1.20`/`10.13.13.5`、NTP、5173/8080、Docker、镜像摘要、部署文件及 RSA 密钥有效性和配对关系；根文件系统低于 5 GiB 时失败退出。
3. `./mvnw -B -DskipTests package` 完成全量后端构建；可用 `ERP_MAVEN_MODE=verify` 或 `clean-verify` 改为验证模式。构建后检查 7 个模块均产出 jar。
4. 构建 Compose 镜像；BuildKit 不可用时回退到旧构建器并使用本地基础镜像。构建失败或超时即停止，不启动半套服务。
5. `scripts/start-infrastructure.sh` 启动 MySQL 9.7.4 和 Redis，等待健康检查；核对 MySQL 版本、7 个 Schema、Nacos 10 张官方表、Seata 5 张官方表及种子行、最小权限账号和 root 仅本机。随后重启 MySQL 验证命名卷持久化。
6. 启动 Nacos，执行 `bootstrap.sh` 创建 `erp-local` Namespace、`MOTO_ERP` Group，发布 7 个 YAML 和 2 个 Sentinel 规则 JSON 并逐项读回，重启 Nacos 验证 Namespace/配置保留。
7. 启动 Seata TC，核对 `erp_seata` 表、`/seata-server/libs/mysql-connector-j-9.7.0.jar` 和 Nacos 中 `seata-server` 注册；再启动独立 `seata-console` 并检查 `127.0.0.1:7091`。
8. 启动 RocketMQ NameServer、Broker、Proxy 和 Sentinel Dashboard，等待各自健康检查；NameServer 的 MQAdmin 健康检查在 4 vCPU 上可能超时，脚本保留功能性 MQ 检查，但不会跳过 Broker 健康检查。
9. 逐个启动应用：gateway、system、crm-sales、purchase、inventory-mes、accounting、frontend；每个服务等待 readiness 后再启动下一个。
10. 检查 5173/8080 同时绑定 `192.168.1.20` 和 `10.13.13.5`；启动完成后执行 `scripts/init-demo.sh`，通过管理员认证 API 初始化基础资料，再调用 Inventory 自有的固定期初库存命令，最后由操作者运行 `scripts/smoke.sh` 做验收。P1 临时证据脚本 `scripts/p1-verify.sh` 已移除。
11. P3 初始化客户、供应商、产品、仓库、单层 BOM 和固定演示期初库存，不隐式插入销售/采购订单、预占、财务单据或事件；这些业务仍由用户操作或后续阶段实现。期初库存命令只有显式 `ERP_DEMO_OPENING_STOCK_ENABLED=true` 且管理员具有 `demo:stock:write` 权限时可用，不能用来写入任意数量。

`depends_on` 只能表达顺序，不能代替健康检查和失败提示。启动脚本应在失败时指出具体组件和日志位置，不能无限等待。任一 MySQL 兼容检查失败时停止后续扩链并报告，不能跳过失败组件后继续宣称 P1 通过。

### 5.3 数据库初始化分工

- MySQL 初始化脚本：创建 `erp_system`、`erp_sales`、`erp_purchase`、`erp_inventory`、`erp_accounting`、`erp_nacos`、`erp_seata` 七个 Schema、同名的仅限本 Schema 账号和权限，不承载业务表。已实测每个账号只能看到自己的 Schema，root 仅限 localhost。
- 每个账号只具有本 Schema 的 `SELECT/INSERT/UPDATE/DELETE/CREATE/ALTER/INDEX/DROP`，无 `GRANT OPTION`、跨 Schema、表级或列级扩展授权。`02-accounts.sh` 在新卷初始化及每次基础设施启动时幂等执行，按当前本地环境变量修复账号密码和权限，不需要删除命名卷；不授予应用 root 或全局权限。
- Nacos/Seata：使用与所锁定版本匹配的官方 SQL，保存于各自版本化初始化目录；Nacos 3.1.1 的 10 张表和 Seata 2.5.0 的 5 张表已在 MySQL 9.7.4 完整执行并通过重启持久化检查。
- 业务表：由各服务自己的 Flyway 11.14.1 migration 创建。P2 已从当时的空业务 Schema 完整迁移，最终版本为 System `V1`、Sales `V3`、Purchase `V2`、Inventory/MES `V4`、Accounting `V2`；Sales/Inventory 早期 `undo_log`、Inbox migration 保持原样，不修改已执行 SQL，幂等追溯索引通过增量 migration 添加。
- P3 新增并实际应用 Inventory `V5__inventory_stock_reservation_index.sql`，把预占请求单列唯一改为 `(request_id, owner_line_id)` 联合唯一，保留业务来源行唯一约束，不添加冗余的 `request_id` 单列索引。其余 Schema 版本保持 System `V1`、Sales `V3`、Purchase `V2`、Accounting `V2`。
- P4 新增并实际应用 Sales `V4__outbox_message_key.sql`、Purchase `V3__outbox_message_key.sql`、Inventory `V6__outbox_message_key.sql`，固定持久化消息 Key。Inventory `V7__inventory_instruction_line_index.sql` 将发货/收货流水的表达式唯一键限定为“业务类型 + 指令 ID + 动作 + 行号”，允许多行流水且阻止重复库存效果。当前最高版本为 System `V1`、Sales `V4`、Purchase `V3`、Inventory/MES `V7`、Accounting `V2`。
- P2 的五个业务 Schema 已分别使用对应最小权限账号完成事务内 `INSERT/SELECT/UPDATE/DELETE` 探针并回滚，确认无提交残留；API 真实 CRUD 由 System、CRM、Purchase、Inventory/MES 接口验收，Accounting 的财务业务接口仍属 P4。
- `undo_log`：由 `erp-crm-sales` 和 `erp-inventory-mes` 的迁移分别创建在 `erp_sales`、`erp_inventory`。
- 演示数据：独立于 Schema migration，使用 `scripts/init-demo.sh` 显式调用认证 API；不得隐式插入演示订单、流水或财务事件。

每个应用使用只能访问自身 Schema 的数据库账号，不能使用 MySQL root 连接业务库。

### 5.4 演示账号与数据

- 预置 `admin`、`sales`、`purchase`、`warehouse`、`production`、`finance` 六个登录名及对应六类角色。
- 演示密码由本地 `ERP_DEMO_*` 环境变量提供；`prepare-security.sh` 只补缺失变量且不回显，仓库只保存变量名和占位符。System 的初始化器只在用户不存在时生成 BCrypt 哈希，不覆盖已修改密码；角色权限和分配关系可重复核对补齐。
- `scripts/init-demo.sh` 初始化 `CU-001`、`SU-001`、三个产品、两个仓库和一个已生效的单层 BOM。脚本以管理员 JWT 调用 Gateway，先按业务编码查询，再使用固定幂等 Key 创建，可重复执行而不产生重复数据；不会在日志输出密码、哈希或令牌。
- P2 不生成期初库存。P3 的 `scripts/init-demo.sh` 在基础资料完成后调用 `POST /api/inventory/demo/opening-stock`，由 Inventory 服务写入 WH-001 的 MAT-001/MAT-002=100、FG-001=20，以及 WH-002 的三个产品各 10，并追加 `OPENING_BALANCE` 流水；不通过跨 Schema SQL 绕过服务规则。命令只接受空对象，使用稳定请求号，重复初始化不重复增加库存。
- `ERP_DEMO_ENABLED=true` 才允许管理员设置 AT 故障开关；开关状态在 Sales 内存中，默认和重启后均为关闭。`ERP_DEMO_OPENING_STOCK_ENABLED=false` 禁用固定期初库存命令。两个变量是本地演示能力，不包含密码或通用库存调整权限。
- 冒烟使用 `SMOKE-`、`UI-` 前缀的可重复验收数据及最终停用的验收账号；P3 订单按状态机确认或取消并保留历史，不提供物理删除接口，不把验收数据混入未实现的发货/财务闭环结论。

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
- Data ID：`moto-erp-common.yaml`、`${spring.application.name}.yaml`，以及 Sentinel 规则 `erp-gateway-sentinel-flow.json`（`gw-flow`）和 `erp-crm-sales-sentinel-degrade.json`（`degrade`）。
- 使用 Spring Boot 4 / SCA 2025.1 支持的 `spring.config.import`。
- 应用缺失必需配置时启动失败，不静默回退到公共默认密码或错误地址。
- `deploy/nacos/init/bootstrap.sh` 每次启动发布仓库中的 7 个 YAML 和 2 个 JSON，发布后读回校验，Sentinel JSON 读回必须包含 `resource`。所以仓库中的 `deploy/nacos/config/` 才是基线，只改 Dashboard 或只改运行中 Nacos 而不回写仓库，下一次启动会被覆盖。
- Sentinel 规则由版本化 Nacos 配置加载；Dashboard 只用于观察和演示，不假定开源 Dashboard 会自动把修改持久化到 Nacos。

### 6.3 JWT 密钥

- `scripts/prepare-security.sh` 在密钥对不存在时生成 3072 位 RSA 密钥到未跟踪的 `deploy/security/keys/`；已有密钥不覆盖，缺少单个文件或配对失败时停止启动。
- `erp-system` 只读挂载私钥和公钥；Gateway 及其他业务服务只挂载公钥，私钥不进入前端、公共镜像或 Nacos 公共配置。
- 私钥权限为 `600`，所有者为当前宿主用户；System 以 `ERP_SYSTEM_UID/ERP_SYSTEM_GID` 指定的同一数值用户运行，不能通过改成其他用户可读来规避文件权限。公钥为 `644`。System 的 `JAVA_TOOL_OPTIONS=-Duser.home=/tmp`，避免应用向只读应用目录写 Nacos/Sentinel 文件。
- 首版不实现密钥轮换；`.env` 的演示密码只初始化不存在的账号，修改已有密码须通过 ADMIN 用户管理接口，不能只替换环境变量后重启。

## 7. 认证与授权

### 7.1 JWT

- 算法：RS256。
- Claims：`iss=moto-erp`、`aud=moto-erp`、`sub`、`username`、`authorities`、`jti`、`iat`、`exp`。
- 访问令牌有效期默认 120 分钟；首版不实现刷新令牌。
- Gateway 和每个业务服务验证签名、issuer、audience 和有效期。
- Gateway 对注销 `jti` 查询 Redis，Key 为 `erp:auth:revoked:{jti}`，TTL 不超过令牌剩余有效期；验收使用 Redis `PTTL` 与 JWT `exp` 做毫秒级比较，避免秒级取整造成误判。
- Redis 注销状态查询失败时，受保护请求失败关闭并返回 503，不能跳过安全检查；已实测停止 Redis 时返回 `DEPENDENCY_UNAVAILABLE` 和有效 `traceId`，恢复后请求正常。
- 停用用户立即不能重新登录，`/me` 也拒绝已停用账号；角色/权限调整影响下次签发的 JWT。除显式注销外，首版已签发令牌中的权限声明可使用到原 `exp`，不提供按用户强制失效全部令牌或刷新令牌机制，生产环境应另行设计。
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
- Sentinel、Nacos、Seata 控制台只绑定 `127.0.0.1`，通过 SSH 隧道访问；Sentinel Dashboard 的本地用户名和密码都是必需项，缺少任一项、密码仍为上游 `sentinel` 默认值或 `.env.example` 占位符时容器启动失败，不存在回退到 `sentinel/sentinel` 的路径。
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
- 六个应用在各自本地 `application.yml` 的 `logging.pattern.console` 中把 `password=...` 通用替换为 `******`，同时保留时间、级别、服务名、traceId、线程和异常堆栈。选择本地配置而不是 Nacos 公共配置，是因为 Nacos 故障时远程配置不可用，日志脱敏不能依赖远程配置。
- `scripts/p6-log-check.sh` 默认对六个应用、Nacos 和 Sentinel 共 8 个服务的保留日志做严格扫描：出现未脱敏的密码赋值、`.env` 中已知 PASSWORD/SECRET 值或 Sentinel/Nacos datasource INFO 配置即失败，不允许把旧泄漏降级为 WARN 后继续。它不扫描全部 16 个容器；根 `smoke.sh` 另行对全体 Compose 日志做 JWT/BCrypt/PEM 检查。当前脱敏只覆盖 `password` 赋值，尚未扩展到 `secretKey` 等其他敏感键，新增日志仍须人工避免输出秘密。
- Compose 设置日志大小和文件数上限，避免重复故障演示占满有限的 VM 磁盘。

### 9.3 资源预算与实测

以下为当前 Compose 实际 `mem_limit` 合计，不等于实测 RSS。VM 为 4 vCPU、10 GiB 内存和 120 GiB 虚拟盘。P3 两次内核日志确认 System 在 320 MiB 上限发生 cgroup OOM，因此将 System 调至 448 MiB。P4 真实 UI 验收时内核又确认 Purchase 在 384 MiB 上限被 cgroup OOM 杀死（Java 进程 `anon-rss` 约 378 MiB），Accounting 也接近原 384 MiB 上限；因此将 Purchase、Accounting 均调至 512 MiB。所有服务的 JVM 堆、Metaspace 和直接内存参数保持原值，增加的是类加载、线程及进程原生内存余量：

| 资源组 | Compose 内存上限 | 说明 |
| --- | ---: | --- |
| MySQL 9.7.4 | 768 MiB（reservation 512 MiB） | 单实例、小缓冲池 |
| Nacos | 768 MiB（reservation 512 MiB） | JVM `-Xms448m -Xmx448m` |
| Seata TC + Console | 640 + 320 MiB | TC JVM `-Xmx384m`；Console 独立容器 `-Xmx192m` |
| RocketMQ 全组件 | 1280 MiB | NameServer 256 + Broker 640 + Proxy 384 |
| 6 个应用服务 | 2880 MiB | gateway 384、system 448、sales 512、purchase 512、inventory 512、accounting 512；堆参数不变 |
| Redis、Sentinel、Nginx | 544 MiB | Redis 160、Sentinel 288、Nginx 96 |
| 合计 | 7200 MiB | 另需为 Ubuntu、SSH、Docker 预留主机内存 |

扩容前最终验收快照（2026-12-05，`ERP_MAVEN_MODE=clean-verify` 干净构建、全新 `moto-erp-mysql-data` 卷，16 个容器全部 healthy）：

- `MemAvailable` 约 **2227 MiB**，Swap 已用约 **264.6 MiB**（总量 4096 MiB）。
- `oom_kill` 计数为 **0**，无容器 `OOMKilled`。
- 根文件系统剩余约 **7.8 GiB**（使用率 79%）。
- 容器 RSS 合计约 **4.4 GiB**；其中 Nacos 约 714 MiB、RocketMQ Broker 约 454 MiB、Seata TC 约 407 MiB。

扩容后复验快照（2026-12-05）：

- `/dev/sda3` 和 LVM 根卷均为 **116.9 GiB**；ext4 根文件系统为 **115 GiB**，剩余约 **82 GiB**，使用率 **26%**，inode 使用率 **3%**。
- `MemAvailable` 约 **4.1 GiB**，Swap 使用 **0**；`oom_kill` 为 **0**，全部容器 `OOMKilled=false`。
- 16 个容器全部 healthy，扩容后完整 `scripts/smoke.sh` 再次通过。

RocketMQ Broker 默认在根盘使用率超过 90% 时拒绝写入。扩容前最终验收首次冒烟时使用率曾达到 91%，定向清理本项目旧构建的悬空镜像后恢复至 79%，重跑冒烟通过；扩容后磁盘余量充足，仍应保证构建完成后保留足够空间。

16 个 Compose 服务都已定义日志轮转、`mem_limit`/`cpus` 和 healthcheck；`scripts/preflight.sh` 会渲染 Compose 配置并逐项检查，缺失任一项即失败。P6 没有新增或扩大内存额度，上表仍是当前基线。

执行规则：

1. 为每个 Java 容器设置合理的 `Xmx` 和 Compose 内存限制，堆、元空间、直接内存和线程栈都要纳入容器上限。
2. 全量 Maven/Node 构建尽量与全业务运行错峰，避免 4 vCPU 和内存同时打满。
3. 全组件启动后记录内存、Swap、OOM 和磁盘基线；若频繁换页或 OOM，先报告实测数据，再与用户协商调整 VM 资源或非必要控制台。
4. 不减少已承诺的 6 个应用和核心中间件来掩盖容量问题，不通过 Swap 持续增长宣称运行成功。
5. Maven 本地仓库、npm 缓存、Docker 镜像和命名卷纳入磁盘监控；只能清理由本项目明确产生且确认不需要的文件。

## 10. 数据持久化、停机与重置

- 本项目命名卷：`moto-erp-mysql-data`（MySQL）、`moto-erp-redis-data`（Redis）、`moto-erp-rocketmq-broker-store`、`moto-erp-rocketmq-nameserver-logs`、`moto-erp-rocketmq-broker-logs`、`moto-erp-rocketmq-proxy-logs`、`moto-erp-seata-logs`、`moto-erp-seata-console-logs`、`moto-erp-sentinel-logs`。MySQL 卷专用于本项目。
- 复用本机 `mysql:9.7.4` 镜像不等于复用数据卷；不得直接挂载 MySQL 8.x 或其他项目的数据目录，也不得未经确认执行数据库升级或迁移。
- 本机另有一个名为 `mysql` 的旧容器（`mysql:9.7.4`），当前已停止（`Exited (0)`），其旧卷 `mysql_mysql-data` 保留。本项目只停止该容器，未删除、未迁移、未复用其卷；P1 只操作 `moto-erp-*` 容器和卷。
- `stop.sh` 默认保留数据，只停止 Compose 项目 `moto-erp` 的容器；`reset-demo.sh` 已落地，用于重建五个业务 Schema。
- `reset-demo.sh` 先打印五个业务 Schema 的表数和近似行数，要求交互输入 `RESET MOTO-ERP BUSINESS DATA`，或使用 `ERP_RESET_CONFIRM` 非交互执行；短语不匹配时在修改数据前退出。`--dry-run` 只检查镜像、MySQL、命名卷和数据范围，不停止容器也不删 Schema。
- 重置只停止六个业务容器并暂停 Seata TC，删除重建 `erp_system`、`erp_sales`、`erp_purchase`、`erp_inventory`、`erp_accounting`；保留 `erp_nacos`、`erp_seata`、9 个项目命名卷、Redis、RocketMQ、Nginx 前端和其他 Docker 项目。重建后由标准 Flyway 迁移、`init-demo.sh` 播种并运行只读完整性核对，不使用跨 Schema SQL 播种。
- 重置不清理 RocketMQ 已发布消息或 DLQ。Broker 存储保留，重置前未消费的消息可能在服务重启后重投；若引用的业务数据已删除，可能产生失败事件、DLQ 或异常记录。应在队列相对安静时重置，不承诺“整栈绝对零残留”。
- `reset-demo.sh` 与 `start.sh` 共用 `/tmp/moto-erp-start.lock`，不能并发执行；普通冒烟不执行 `reset-demo.sh`，也没有隐式重置开关。账号检查只对每个业务账号执行 `SELECT 1`，证明能连接重建后的本 Schema，不测试跨 Schema 连接失败；跨 Schema 授权元数据由以 root 执行的 `smoke.sh` 检查。重置本身不重新读取 Nacos 配置，也不逐项健康检查 Redis/RocketMQ/Nacos；需要在重置完成后运行 `p6-state-check.sh` 和根 `smoke.sh` 复核。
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

P1 和最终交付分别执行适用部分。截至 P1 最终验收，第 1～6、8、10 项、第 7 项的真实 API/CORS 部分、第 9 项的单服务重启恢复、第 11 项的数据持久化均已执行并通过；第 12 项的适用配置一致性已核对。登录属于 P2，Accounting 消息积压/恢复属于 P4，重置脚本属于 P6，均不纳入 P1 完成声明。最终新命名卷和干净构建已复验。

P1 期间与最终验收的实际结果：

- **最终构建与卷**：从源码执行 `ERP_MAVEN_MODE=clean-verify ./scripts/start.sh`，在全新 `moto-erp-mysql-data` 卷（2026-12-05T14:04:03Z 创建）上初始化 MySQL 9.7.4；16 个容器全部 healthy，`scripts/smoke.sh` 全部通过。
- **默认拒绝与日志**：两个 VM 地址上的业务请求返回 403，健康端点返回 200；应用 jar/源码无 P1 类或 `/internal/p1`，运行日志无默认生成密码、P1 调用或 binding 残留，数据库无 `p1_` 表/P1 Flyway 历史。
- **SSH 隧道**：使用临时密钥实测 Nacos、Seata、Sentinel 三条本地转发均返回 200；测试后恢复 `authorized_keys` 原内容并删除临时密钥。
- **Seata AT**：同一 XID 在 `erp_sales` 和 `erp_inventory` 各写入一条记录并全局提交，提交后两端 `undo_log` 均为 0；`forceRollback=true` 时请求返回 5xx，两个分支均执行 `Branch Rollbacked`，`undo_log` 清零。日志可见同一 XID 和同一 traceId。
- **RocketMQ**：同一 `eventId` 首次消费只产生 1 条业务 effect 和 1 条 Inbox；重复投递不增加；异常消息重试至少 2 次后成功；同一 `eventId` 不同 payload 触发 `EVENT_ID_PAYLOAD_CONFLICT`，不覆盖已存 `payload_hash`、不产生新业务效果；消费端恢复生产者 `traceId`。最终冒烟再次完成真实 CLI 发送、消费和 Proxy 发送。
- **Sentinel**：1.8.9 Dashboard 在 `127.0.0.1:8858` 健康运行，使用本地非默认密码登录成功，默认 `sentinel/sentinel` 登录被拒绝，6 个业务应用均可见；`scripts/sentinel-smoke.sh` 在容器内读取凭据并验证默认密码拒绝，宿主机不输出凭据；控制台不能经两个外部地址访问。限流/熔断规则下发属于 P6-01，不属于 P1；P6 交付后的规则与脚本验收见第 19 节。

1. 从只有源码、文档和本地环境变量的状态开始，按命令完成构建和启动。
2. Node.js/npm 无需临时动态库路径即可直接运行，后端和前端标准生产构建通过。
3. 所有必需容器健康，6 个应用注册到正确 Nacos Namespace。
4. 前端和 Gateway 可通过 `192.168.1.20`、`10.13.13.5` 访问，且只发布 5173/8080 等已批准入口。
5. Nacos、Seata、Sentinel 控制台不能经两个外部地址直接访问，但可通过 SSH 隧道打开。
6. MySQL、Redis、RocketMQ 和业务服务不能从 VM 外部绕过 Gateway 访问。
7. 前端只通过 Gateway 完成登录和真实 API 调用，CORS 与两个 Origin 一致。
8. 业务服务未使用 root 数据库账号；系统时间同步正常。
9. 重启单个业务服务后能够恢复；停止 Accounting 后消息可积压并在恢复后继续。
10. 全组件运行无明显 OOM、持续 Swap 增长或磁盘失控，实测资源已回写文档。
11. 重启环境后数据保留，重置脚本经确认后只清理本项目演示数据。
12. 文档、Compose、脚本中的版本、地址、端口、路径、变量名和健康检查完全一致。

## 13. 阶段 2 部署验收记录

- **构建与启动**：`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 已通过，后端 clean verify 和前端生产构建成功；之后以四个所属服务应用幂等索引增量 migration，未修改早期 migration。最终 16 个容器全部 healthy，前端和 Gateway 仍只绑定两个批准的 VM 地址。
- **数据库**：最终 Flyway 版本为 System `V1`、Sales `V3`、Purchase `V2`、Inventory/MES `V4`、Accounting `V2`。五个业务 Schema 的最小权限账号分别完成事务内 DML 并回滚，无提交残留；项目 Schema 无物理外键，幂等追溯索引和重复前缀索引修正均已核对。
- **业务与安全**：`scripts/smoke.sh` 全部通过，包含 188 个 API 断言、三轮 BOM 并发激活、八路同幂等键并发创建、六账号/六角色、停用用户、过期/注销 JWT、错误响应、日志脱敏和私钥隔离。Redis `PTTL` 不超过原 JWT 剩余毫秒；停止 Redis 时返回 503 和真实 `traceId`，恢复后请求成功。
- **UI**：真实 Chrome 157 通过表单和点击完成管理员、销售角色登录、菜单与 403、客户停用、产品创建和 BOM 两版生效/作废；浏览器无未处理 JavaScript 异常，网络请求只使用同源 `/api`。主机缺少 Chrome 运行库时仅在项目临时目录解包验收所需库，未使用 sudo 或改变系统包；临时驱动、截图、profile 和运行库均已清理。
- **幂等启动**：重复执行 `scripts/init-demo.sh` 后，六个演示用户、六个角色、约定客户/供应商、三个演示产品、两个仓库及一个 `FG-001` 生效 BOM 均无重复。其他 `SMOKE-`/`UI-` 验收数据保留状态，不提供物理删除；联调额外 `VERIFY-` 产品已停用。
- **资源快照**：最终可用内存约 4316 MiB，Swap 使用约 398 MiB，连续采样无持续换页；根文件系统剩余约 70 GiB，所有应用 `OOMKilled=false`、当前重启次数为 0。System 使用 128 MiB Metaspace 上限，未提高容器总内存限额。
- **回归限制**：本阶段未重新执行 P1 已删除探测接口对应的 Seata AT/RocketMQ 业务幂等场景，RocketMQ 仅执行保留的真实 CLI/Proxy 基础设施冒烟；AT、MQ 业务链路和 Feign 实际库存调用由 P3/P4 继续验收，不将 P1 的历史结果冒充本阶段新增业务结果。

## 14. 阶段 3 固定演示与 AC-03 操作步骤

### 14.1 固定数据与正常链路

1. 保持本地 `.env` 的 `ERP_DEMO_ENABLED=true`、`ERP_DEMO_OPENING_STOCK_ENABLED=true`，执行 `./scripts/init-demo.sh`。该命令只初始化固定主数据和期初库存，不自动创建订单。
2. 使用 `sales` 登录前端，选择 `CU-001`，在联系人页新增联系人，在商机页创建商机并添加跟进。
3. 将开放商机转为草稿：仓库选 `WH-001`，产品选 `MAT-001` 和 `MAT-002`，分别填写正数数量和成交单价。检查服务端计算的行金额和总金额，保存后订单为 `DRAFT`。
4. 确认订单，订单应进入 `CONFIRMED`。记录实际订单 ID，在库存页的预占和流水页按 `SO-CONFIRM:{订单ID}` 查询，逐行核对 `RESERVED`、`SALES_RESERVE` 和 `reservedDelta=+quantity`。
5. 取消已确认订单，订单应进入 `CANCELLED`；预占变为 `RELEASED`，按 `SO-CANCEL:{订单ID}` 可查询 `SALES_RELEASE`，预占量恢复。已取消和已确认订单不能再次编辑。

同一商机只能转一张订单；同 Key 重放返回首次结果，不重复创建或预占。本阶段没有发货、采购收货、应收应付或业务 MQ 消费入口。

### 14.2 AC-03 强制回滚

1. 管理员在“销售订单”页确认 AT 故障卡初始为“已关闭”，阅读提示后开启“库存预占后、销售提交前”故障。只有 `demo:fault:write` 权限能访问，普通销售账号看不到该卡片。
2. 使用 `sales` 新建一张至少两行的 `DRAFT` 订单，点击确认。预期接口返回 HTTP 503、错误码 `DEMO_AT_ROLLBACK`，页面显示中文原因和可复制 `traceId`，不能显示确认成功。
3. 刷新订单仍为 `DRAFT`，版本不变；按 `SO-CONFIRM:{订单ID}` 查询不到预占和预占流水。两个服务的库存数量及版本均恢复到操作前，确认/取消不产生 Outbox 或后续财务事件。
4. 根据响应 `traceId` 检查 Sales、Inventory 和 Seata 日志；同一链路的 XID 可从 Sales 的 `demo AT rollback triggered` 日志获得，并应能在 Inventory/Seata 的回滚日志中找到。完成后两端 `undo_log` 应清理本次记录。
5. 返回管理员页面显式关闭故障，并刷新确认状态为“已关闭”。在原销售页面直接重试同一确认动作会复用原幂等键；全局回滚可能删除失败的幂等占位，这是允许行为，重试必须能够成功。若刷新整个前端页面，会生成新幂等键，但库存稳定请求号仍防止重复预占。
6. 成功后取消订单以释放预占。演示结束必须再次确认故障开关为关闭；服务重启也会将内存开关复位为关闭。

日志查看使用项目 Compose 文件，不需要也不应读取秘密：

```bash
docker compose --env-file deploy/compose/.env -p moto-erp \
  -f deploy/compose/docker-compose.yml logs --since 15m \
  erp-crm-sales erp-inventory-mes seata
```

`./scripts/smoke.sh` 会自动创建带唯一后缀的 P3 验收订单并执行上述回滚、重试和清理；它会写入并保留历史验收数据，不应在非演示环境运行。非演示模式下故障接口返回 403，固定期初库存命令返回 404。

## 15. 阶段 3 部署验收记录

- **构建、地址与启动**：2026-12-07 重新执行 `ERP_MAVEN_MODE=clean-verify ./scripts/start.sh`，后端 clean verify、前端生产镜像构建、基础设施持久化、7 个应用逐一健康检查及固定演示初始化均成功，16 个容器全部 healthy。前端和 Gateway 同时绑定 `192.168.1.20`、`10.13.13.5`；本机旧演示 Origin 由安全准备脚本迁移到新组合，未覆盖其他秘密或打印其值。
- **真实接口与 AT**：`./scripts/smoke.sh` 全部通过。P2 完成 181 个真实请求，P3 完成 **552 项断言**；覆盖 CRM 联系人/商机/跟进/转单，订单金额和编辑，多行预占与释放，幂等重放，库存不足整单回滚，AC-03 受控故障、同 Key 重试及 XID/traceId 关联。失败后幂等占位可能随全局事务回滚，但相同 Key 重试必须成功；演示结束故障开关已关闭。无物理外键、最小数据库权限、日志脱敏和私钥隔离继续通过。
- **UI 与安全边界**：真实 Chrome 已通过表单和按钮完成 CRM、两行订单、金额编辑、确认/取消和流水检查，覆盖管理员/销售菜单、仓库只读、403 和 AT 故障提示。最终在新地址再次执行只读复核，确认订单搜索提示、列表 `WH-001` 仓库编码、同源 `/api`、故障关闭，无未处理 JavaScript 异常或 HTTP 错误，未写入业务订单。临时浏览器驱动、profile 和运行库均已清理，没有修改系统软件包。非演示模式下故障接口返回 403，固定期初库存命令返回 404。
- **OOM 与最终资源**：内核证据确认旧 System 320 MiB 限额曾两次发生 cgroup OOM；本次仅将其调整为 **448 MiB**，保留 128 MiB 堆、128 MiB Metaspace 等原 JVM 限制。最终 System `HostConfig.Memory=469762048`，7 个应用重启计数均为 0，`OOMKilled=false`；从本次固定地址迁移启动以来内核无新增 OOM。最终可用内存约 **4027 MiB**，Swap 使用 **0**，根文件系统余量约 **58 GiB**。RocketMQ CLI/Proxy、Seata Console、Sentinel 登录及端口收敛均再次通过。
- **阶段边界**：本阶段只交付 CRM、销售订单和库存预占强一致链。发货、采购收货、应收应付、业务 Outbox 中继与 MQ 故障恢复属于 P4，不因已有表或 RocketMQ 基础设施冒烟通过而视为已完成。

## 16. 阶段 4 业务与 MQ 故障操作

### 16.1 正常业务闭环

1. 销售人员创建并确认销售订单，采购人员创建并审批采购订单；审批只改变采购状态，不增加库存。
2. 仓库账号在订单详情创建发货/收货指令。接口返回 202 与 `PROCESSING`，页面可刷新或轮询，不能把该响应当作完成。
3. 库存服务消费命令，销售出库同时扣在手量和预占量，采购入库增加在手量；两者均追加流水。成功后订单分别为 `SHIPPED`/`RECEIVED`，失败分别回 `CONFIRMED`/`APPROVED` 并显示原因。
4. 会计只消费完成事件生成应收/应付。财务账号可分多次收付款，直至余额为零；超额、已结清或并发冲突返回 409。
5. 页面上的 `eventId` 是命令身份；库存完成事件使用新 `eventId` 和原 `traceId`，不要混用。日志可按订单号、指令号、eventId、traceId 关联。

### 16.2 AC-05 暂停与恢复会计

使用项目 Compose 在演示 VM 操作：

```bash
docker compose --env-file deploy/compose/.env -p moto-erp \
  -f deploy/compose/docker-compose.yml stop erp-accounting
# 完成一笔销售发货和一笔采购收货，订单/库存可以先完成，财务暂时无记录
docker compose --env-file deploy/compose/.env -p moto-erp \
  -f deploy/compose/docker-compose.yml up -d erp-accounting
```

恢复后完成事件继续被固定会计消费组接收，最终生成且只生成一张应收/应付。无实例、超时等 Gateway 异常响应也应包含有效 `traceId`。

### 16.3 原事件重投与 DLQ 重驱

命令在 VM 仓库根目录运行，不在浏览器或公网开放。普通重投从 Outbox 读取不可变信封、持久化 `traceparent` 和消息 Key，以 `utf8mb4` 读取中文快照：

```bash
# 重投销售发货命令；Inventory 的 Inbox 应阻止重复库存效果
./scripts/rocketmq-event-tool.sh replay erp_sales <command-event-id>

# 重投库存完成事件；Accounting 不得重复生成应收
./scripts/rocketmq-event-tool.sh replay erp_inventory <completed-event-id>

# 从库存采购消费组的 DLQ 重新驱动一条已恢复的有效原消息
./scripts/rocketmq-event-tool.sh redrive erp-inventory-purchase-receipt <event-id>
```

`redrive` 会读取 `%DLQ%<原消费组>` 中仍保留的匹配消息，保留原消息体、Key、eventId 和链路上下文，再投递到原 Topic。MQ 消息 ID 可以变化，事件身份不能变化。DLQ 原记录不被删除，仍受 Broker 保留时间限制。

同一 eventId 不同内容会触发 `EVENT_ID_PAYLOAD_CONFLICT`，不得覆盖原 Inbox 或产生新业务效果。此类冲突必须人工核查；系统异常造成的 DLQ 则必须先恢复依赖，再重驱原消息。不得通过简单删除、修改 eventId 或创建另一条业务事件来绕过冲突。

`./scripts/p4-smoke.sh` 可独立执行完整阶段 4 验收，包含正常闭环、会计停启、重复事件、冲突 DLQ、系统异常重试/重驱、业务失败重试、迟到结果和核销并发。它会保留 `P4-` 关联验收历史，短暂停止会计并暂停/恢复 MySQL；只能在明确的演示环境执行。

## 17. 阶段 4 部署验收记录

- **构建与迁移**：`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 的标准干净构建、基础设施持久化、迁移和应用启动已通过。最终发货历史分页增量通过 `./mvnw -B -pl erp-crm-sales -am verify`；最新前端同时通过宿主和镜像内 `npm run build`。最终 Flyway 版本为 System V1、Sales V4、Purchase V3、Inventory/MES V7、Accounting V2，无失败 migration，函数唯一索引和逻辑外键索引均通过检查。
- **全量真实回归**：最终 `./scripts/smoke.sh` 退出码为 0。P2 完成 181 个请求；P3 完成 546 项断言，含 AC-03 真实回滚；P4 完成 **97 个请求、403 项断言**，销售 50.50 元应收与采购 21.75 元应付在 Accounting 恢复后准确生成，分次及并发核销、失败重试、迟到结果、同 eventId 冲突 DLQ 和 MySQL 恢复后的原消息重驱均通过。库存验收按全部流水与当前数量对账，不再错误要求发生出库后的库存仍不少于固定期初数量。
- **真实 UI**：Chrome 通过真实表单和按钮完成销售、采购建单及确认/审批，仓库发货/收货和财务收付款直至结清；最终销售订单 `SO-20261207-124537-14D5F283`、采购订单 `PO-20261207-124543-20D5650C` 均形成真实闭环。浏览器无未处理 JavaScript 异常或 HTTP 错误。修复了仓库角色主动请求无权限客户/供应商下拉数据的问题，而不是放宽后端权限；发货/收货历史使用分页响应，页面保留 202 与处理中语义。
- **异常关机与恢复**：11:25 VM 重启后，RocketMQ `timermetrics` 和 `.bak` 均因截断产生 `JSONException: unclosed.str`，Broker 以 253 重启。保留损坏文件副本后，以同版本 `TimerMetrics` 类验证修复内容，只恢复原 `dataVersion` 和空的延迟消息统计映射，没有删除或重建消息存储卷。Broker、Proxy 恢复健康，Topic、消费位点、原消息及后续完整 P4 故障链均实际可用；临时备份和诊断文件未纳入交付物。关停 VM 前仍必须按第 10 节正常停止应用和中间件。
- **OOM 与资源**：内核确认 Purchase 曾在 384 MiB 上限发生 cgroup OOM，Accounting 原用量也接近上限，二者现均使用 **512 MiB**，JVM 堆和 Metaspace 参数不变。调整后至最终验收结束内核无新增 OOM；最终所有 16 个容器 healthy 且当前 `OOMKilled=false`，`MemAvailable` 约 **3668 MiB**，Swap 使用 **0**，根盘剩余约 **51 GiB**。历史容器重启计数包含 VM 重启和故障操作，不将其伪装为全程零重启。
- **交付边界**：RocketMQ CLI/Proxy、Seata Console、Sentinel 登录、双地址入口及端口收敛均再次通过。验收历史和刻意产生的冲突 DLQ 保留用于追踪；临时浏览器驱动、运行库、截图、日志与修复工具已清理。P5 的生产订单和看板未提前实现。

## 18. 阶段 5 部署验收记录

- **构建与部署**：`./mvnw -B clean verify` 全反应堆成功；仓库没有测试源码，Maven 的 “No tests to run” 不代表单元测试通过。`ERP_MAVEN_MODE=verify ./scripts/start.sh` 退出码 0。修正前端过期阶段文案后，宿主 `npm run build` 成功（1775 模块），前端镜像内构建也通过；最终 16 个容器全部 healthy。
- **生产与看板边界**：生产订单支持创建/编辑/下达/取消/整单领料/整单完工；下达复制 BOM 材料快照，预占、释放、消耗和完整流水均在 `erp-inventory-mes` 本地事务内完成，不写 Outbox、RocketMQ 或财务记录。会计看板只聚合本 Schema 应收应付原始金额和未核销余额，库存看板通过库存服务汇总 API 组合，不跨 Schema Join，不计算利润或成本。
- **权限与 seed**：`PRODUCTION` 新增 `mes:order:menu/read/write`，`FINANCE` 新增 `dashboard:menu/read`。库存汇总允许 `inventory:stock:read` 或 `dashboard:read`，库存明细分页、预占和流水仍只要求 `inventory:stock:read`。`DemoAccountInitializer` 对已有固定角色只增量授权本次新插入的权限，新角色获得完整目录；不回补管理员手动撤销的 grant，也不改动自定义角色。
- **专项冒烟**：首次独立执行 `./scripts/p5-smoke.sh` 退出码 0，完成 153 个真实请求和 1107 项断言，覆盖权限、创建/编辑、幂等、版本冲突、并发下达、BOM 换版快照、取消、领料、完工、库存不足整单回滚、Outbox/财务无新增、看板对账以及分页筛选排序。
- **真实 UI**：Chrome 157 完成 122 项断言、0 失败。主订单 `MO-20261207-3AF7201E`（id 8）使用 FG-001/WH-001、数量 1、BOM V1，经页面创建→下达→领料→完工；材料 MAT-001=2、MAT-002=1，下达预占 +2/+1，领料在手及预占各 -2/-1，完工 FG-001 在手 +1，形成 5 条流水和两条 CONSUMED 预占。FINANCE 看板四项财务和三项库存均与同源 API 一致；库存明细 API 403、summary 200；FINANCE 与 SALES 的生产页面/API 越权均为 403。无 pageerror、console error 或意外 HTTP 错误，只有两次预期 403 探测；中文、横向滚动和固定操作列已截图复核。
- **最终全量回归**：`./scripts/smoke.sh` 退出码 0；P2 完成 181 个请求，P3 完成 549 项断言，P4 完成 103 个请求、421 项断言，P5 完成 150 个请求、1090 项断言。AC-02/03/04/05/06、会计停启恢复、MySQL 暂停恢复、事件重放/DLQ、RocketMQ 实际收发、Seata/Sentinel 控制台、双地址、CORS、7 个 Schema、无物理外键、最小权限、日志脱敏、私钥隔离和端口收敛均通过。
- **资源与迁移**：最终 16 个容器 healthy，当前所有容器 `OOMKilled=false`；13:30 部署以来内核无新增 OOM。`MemAvailable=3654148 kB`（约 3569 MiB），Swap 已用 73380 kB（约 71.7 MiB），根盘 115 GiB、剩余约 49 GiB。Seata `RestartCount=2` 是历史保留，不将全部中间件概括为零重启。migration 最高版本仍为 System V1、Sales V4、Purchase V3、Inventory V7、Accounting V2，无新增 migration。
- **交付与清理**：UI 验收产生的完成/取消记录按不物理删除约束保留，无残留未释放预占；临时运行库、驱动、profile、截图和报告均已清理，未纳入 Git。本条只记录 P5 阶段验收；P6 的 reset 脚本和 `06-demo-runbook.md` 由后续阶段补齐并通过根回归，见第 19 节，不把 P6 结果混入 P5 记录。

## 19. 阶段 6 部署与运维验收记录（2026-12-08 全量回归通过）

- **全量回归**：2026-12-08 执行 `./scripts/smoke.sh`，退出码 0（任务 `bash-dt6mp7a1`），覆盖 AC-01～AC-08 的既有路径，P6-01～P6-06 完成。本次是完整 P2～P6 回归，不是只跑 P6；P6 由根脚本嵌套调用，恢复和 Sentinel 阶段使用 `P6_RESTART_SERVICES=0`，因为恢复演练已经真实重启过 Gateway/Sales，不能表述为另一次独立冷重建验证。
- **P2 与 P3**：P2 完成 181 个真实请求（accounts=6、masterdata=6、bom_creates=9、forbidden=4、logout=1、concurrent_bom_pairs=3、concurrent_idempotency=ok）。P3 完成 549 项断言（direct_orders_created=6、contacts=3、opportunities=4、followups=1）；AC-03 真实 Seata AT 回滚通过，ac03_order=12、ac03_xid=present、fixed_trace=`82e3daea9cfd989cdd336c2a7e257176`。
- **P4 与 P5**：P4 完成 101 个真实请求、415 项断言（salesOrder=14、purchaseOrder=5、accountingRecovery=passed、replayConflictDlq=passed、failureRetry=passed），AC-02/04/05 既有路径通过。P5 完成 150 个真实请求、1098 项断言（purchaseOrder=7、productionOrder=5、releasedCancelOrder=6、insufficientOrder=8、dashboard=matched、inventorySummary=matched），AC-06 通过。
- **P6 组合结果**：摘要为 `integrity=pass reference=pass sentinel=pass rules=2 slow-query=0 log-hygiene=pass recovery=6-services`。163 项完整性检查 0 异常，覆盖 5 个业务 Schema、41 张要求业务表；非法逻辑引用 20 请求、168 断言，缺失供应商/仓库/产品、联系人客户不存在、应收/应付目标不存在、生产产品类型非法均按预期失败，无相关业务行落库，临时 `P6REF` 产品恢复为 `COMPONENT`、BOM 保持 `ACTIVE`；六服务停启 77 请求、234 断言，各服务真实停止后错误再启动恢复，Gateway 停止时明确为 Nginx 上游错误；Sentinel 41 请求、180 断言，动态 Nacos 延迟 4.186 秒生效，slowCalls=7、rateLimited=15，详情窗口 `{200:5,429:15}`，慢调用熔断、写命令真实失败、窗口后恢复和规则恢复均通过；终态探针 5 请求、23 断言，三次快速客户查询和详情查询均 200 且 traceId 匹配。
- **日志与 MQ**：两次严格日志检查均为 `passwordAssignments=0 knownSecretHits=0 datasourceConfigLines=0`，扫描范围为 6 个应用、Nacos、Sentinel 共 8 个服务；根 `smoke.sh` 另对全体 Compose 日志做 JWT/BCrypt/PEM 检查。RocketMQ 真实 CLI 收发和 Proxy 检查通过；故障注入附近出现过预期的 Proxy heartbeat WARN，最终检查通过，不将其当作业务失败。
- **构建与重置（此前已验收，本次未重新单独执行）**：`ERP_MAVEN_MODE=clean-verify ./scripts/start.sh` 退出码 0，Maven `BUILD SUCCESS`，仓库无测试源码；宿主和镜像前端 `npm run build` 均成功（1775 模块）。`reset-demo.sh --dry-run` 和确认后的真实重置成功：只重建五个业务 Schema，Seata 暂停/恢复、六服务逐个健康、Flyway、init seed 和 163 项核对通过；`erp_nacos`/`erp_seata` 表数量和 9 个命名卷未变。重置后为 6 账号、57 权限、130 条角色权限关系、1 客户、1 供应商、3 产品、2 仓库、1 生效 BOM、6 库存、6 期初流水；订单/财务/预占为 0。
- **UI 与视觉（此前已验收，本次未重新单独执行）**：Chrome 157 完整 UI 运行 `p6ui-20261208072744` 为 79 PASS、0 SKIP、0 FAIL；角色分布 admin 29、sales 14、purchase 7、production 9、warehouse 11、finance 8。Nginx 窗口 208 个 API 请求为 194×200、9×201、2×202、1×401、1×409、1×429，无 5xx；三个双击场景各只有 1 个 POST。正式单据 `SO-20261208-072917-F5877D4C`（已发货）、`PO-20261208-072933-659545B7`（已收货）、`MO-20261208-2953F41F`（已完成）、`AR-20261208-072959-ED9E25B3105B`（已结清）、`AP-20261208-073009-437EF58390B7`（已结清）形成闭环；无未处理 pageerror/console error，请求均同源 `/api`，无越权下拉。`visual-20261208074009` 只读复核学习页、生产完成、应收结清和客户 429，32 个 API 请求为 31×200 加 1 个预期 429，无其他错误，429 后恢复；CJK 字体仅在 `/tmp` 修正，未改系统或应用，临时报告、截图和字体配置已在验收后清理，不纳入仓库交付物。
- **基础设施**：双入口、Gateway 路由、CORS、Nacos 7 YAML + 2 Sentinel JSON、六服务注册、MySQL 9.7.4 七 Schema、无物理外键、最小权限、回滚式 DML、注销 PTTL、Redis 故障关闭、JWT/BCrypt/PEM 日志检查、私钥仅 System、Seata/Sentinel 控制台和端口收敛均通过；最终 16 个容器 healthy。
- **验收后资源快照（不是容量保证）**：16 容器均为 `status=running`、`health=healthy`、`OOMKilled=false`；本次启动以来 `journalctl -k -b` 的 OOM 关键词检索无输出。`free -h` 为 9.7 GiB 总内存、5.9 GiB used、3.8 GiB available，Swap 4.0 GiB、used 411 MiB；`df -h /` 为 115G、已用 71G、可用 40G、65%。
- **边界**：仓库没有单元测试源码，Maven 的 “No tests to run” 不代表单元测试通过；合法验收历史和刻意注入的 `FAILED` 幂等占位按不物理删除约束保留；普通冒烟不自动执行 `reset-demo.sh`；这是单节点学习/面试演示，无高可用、集群或异地容灾。P6 完成不等于生产级 ERP。
