# 控制台 SSH 隧道

Nacos、Seata 和 Sentinel 控制台只绑定 VM 回环地址，不能通过
`192.168.1.20` 或 `10.13.13.5` 直接访问。请在本地终端建立 SSH 隧道后，
用下面的本机地址打开控制台：

| 控制台 | 本机地址 | 隧道目标 |
| --- | --- | --- |
| Nacos | http://127.0.0.1:8848 | VM `127.0.0.1:8848` |
| Seata | http://127.0.0.1:7091 | VM `127.0.0.1:7091` |
| Sentinel | http://127.0.0.1:8858 | VM `127.0.0.1:8858` |

## 分别建立隧道

局域网地址：

```bash
ssh -N -o ExitOnForwardFailure=yes -L 8848:127.0.0.1:8848 <vm-user>@192.168.1.20
ssh -N -o ExitOnForwardFailure=yes -L 7091:127.0.0.1:7091 <vm-user>@192.168.1.20
ssh -N -o ExitOnForwardFailure=yes -L 8858:127.0.0.1:8858 <vm-user>@192.168.1.20
```

WireGuard 地址：

```bash
ssh -N -o ExitOnForwardFailure=yes -L 8848:127.0.0.1:8848 <vm-user>@10.13.13.5
ssh -N -o ExitOnForwardFailure=yes -L 7091:127.0.0.1:7091 <vm-user>@10.13.13.5
ssh -N -o ExitOnForwardFailure=yes -L 8858:127.0.0.1:8858 <vm-user>@10.13.13.5
```

## 一次建立全部隧道

```bash
ssh -N -o ExitOnForwardFailure=yes \
  -L 8848:127.0.0.1:8848 \
  -L 7091:127.0.0.1:7091 \
  -L 8858:127.0.0.1:8858 \
  <vm-user>@192.168.1.20
```

保持终端中的 SSH 会话运行，然后在本地浏览器打开表中地址。关闭会话即停止转发。

## 说明

- 使用你现有的 SSH 账户和认证方式；本段隧道说明不生成或保存 SSH 私钥，也不会在命令中读取或输出凭据。
- 控制台登录凭据由本地部署环境提供，不写入本文件或仓库。
- 前端 `5173` 和 Gateway `8080` 不需要隧道，直接使用 `192.168.1.20` 或
  `10.13.13.5` 访问。
- 如果本地端口已被占用，可改用其他本地端口，例如
  `-L 18848:127.0.0.1:8848`，然后打开 `http://127.0.0.1:18848`。

## 本地 JWT 密钥

`scripts/start.sh` 会先执行 `scripts/prepare-security.sh`。脚本只在密钥对不存在时生成
3072 位 RSA 密钥，已有文件不会覆盖，也不会输出私钥或演示密码：

- `deploy/security/keys/erp-jwt-private.pem`：权限 `600`，只读挂载给 `erp-system`。
- `deploy/security/keys/erp-jwt-public.pem`：权限 `644`，只读挂载给 Gateway 和各业务服务。
- `erp-system` 使用 `.env` 中的 `ERP_SYSTEM_UID` / `ERP_SYSTEM_GID`，必须与宿主私钥所有者一致；
  准备脚本默认补当前用户的数值 UID/GID。应用用户目录为 `/tmp`，避免修改密钥权限来绕过容器 UID 差异。
- `deploy/security/keys/`、`.env` 和全部 PEM 文件均被 Git 忽略，不能复制到前端、公共 Nacos 配置或镜像。
- 缺少一对密钥中的任意一个、密钥无效或公私钥不匹配时启动失败，不自动删除旧密钥或重建数据。
