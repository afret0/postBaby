# postBaby

精简版 Postman：Flutter 多端客户端（macOS / Windows / Web）+ Go 独立服务端。安装包与更新见 [Releases](https://github.com/afret0/postBaby/releases)（客户端启动静默下载新版本，设置「关于」区可查版本号与手动检查更新，点「立即更新」后自动替换并重启进入新版）。macOS 包未做 Apple 公证：浏览器下载安装后首启若提示「Apple 无法验证」，到系统设置 → 隐私与安全性点「仍要打开」；启动后应用会自动清除自身隔离标记，之后启动与应用内更新替换均不再弹窗。

## 服务端部署（test-ecs）

公网入口 `https://api-doc.sample.com` → Caddy 反代 `192.168.1.1:8090` → 容器 `postbaby`（compose 项目 `/opt/postbaby`，镜像 `postbaby:latest`）。数据目录 `/opt/postbaby/data`：`config.json`（0600，含 admin 密码，不入库）+ `postbaby.db`（sqlite WAL）。

本机与 ECS 直连 Docker Hub 都不通，镜像在**本机**构建后经 ssh 导入（不要在 ECS 上 pull 基础镜像）：

```bash
cd server && CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o server .
docker build --platform linux/amd64 -t postbaby:latest .
docker save postbaby:latest | gzip -1 | ssh test-ecs.sample.com 'gunzip | docker load'
ssh test-ecs.sample.com 'cd /opt/postbaby && docker compose up -d --force-recreate'
```

- `--platform linux/amd64` 必须带：arm64 mac 的 daemon 默认打 arm64 标，ECS 会告警且起不来。
- 镜像 `FROM scratch`：docs.html 已 go:embed、服务端无出站 TLS 调用；以后引入出站 https 时要补 CA 证书。
- 也可以直接下载 Releases 里的 `postbaby_<ver>_server_linux_amd64`，改名为 `server` 放进 `server/` 目录后走同样的 docker build（跳过本机 Go 编译）。
- compose 源文件是 [server/docker-compose.yml](server/docker-compose.yml)，机器上 `/opt/postbaby/docker-compose.yml` 是它的副本；端口只绑 docker 网桥 IP，不暴露公网。
- Caddy 跑在 `couchdb-caddy-1` 容器里，Caddyfile 宿主机路径 `/opt/couchdb/Caddyfile`（多站点共用）。改完先验证再热加载：

```bash
docker exec couchdb-caddy-1 caddy validate --config /etc/caddy/Caddyfile
docker exec couchdb-caddy-1 caddy reload --config /etc/caddy/Caddyfile
```

- 验证：空库 `GET /api/sync/manifest` 返回 404 属正常（未登录/token 错是 401）。
