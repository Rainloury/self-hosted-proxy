# VPS 自建 Docker 镜像加速 + GitHub 代理 部署手册

> 目标：用一台海外 VPS，同时解决「Docker 拉镜像慢」和「git 下 GitHub 仓库超时」两个痛点。  
> 前提：已按 `proxy/xray-reality-install.sh` 部署好 Reality 代理（本手册的 GitHub 加速可复用它）。

---

## 0. 架构总览

```
                         ┌─────────────────────────┐
                         │       Docker Hub         │
                         │  registry-1.docker.io   │
                         └───────────┬─────────────┘
                                     │ 首次拉取(缓存miss)
                         ┌───────────▼─────────────┐
  NAS / 本机              │      海外 VPS            │
 ┌───────────────┐       │  ┌───────────────────┐  │
 │ docker pull   ├──────►│  │ registry-mirror   │  │  ← Docker 镜像缓存加速
 │ git clone     ├──────►│  │ (registry:2 容器) │  │
 └───────┬───────┘       │  ├───────────────────┤  │
         │               │  │ Reality 代理       │  │  ← GitHub 加速(复用)
         │               │  └───────────────────┘  │
         │               └─────────────────────────┘
         └── 缓存命中后走内网/直连，不走外网
```

- **Docker**：VPS 上跑一个 `registry:2` 容器做 pull-through 缓存，NAS 的 `docker pull` 指到它，第一个镜像拉一次，之后全走缓存。
- **GitHub**：复用 Reality 代理（git 配代理），或 VPS 上另跑一个轻量 gh-proxy 反代。

---

## 1. 前置条件

- 海外 VPS（**建议 ≥1GB 内存**；512MB 也能跑，但 Docker daemon + registry 常驻约 200-300MB，需加 swap，见 FAQ）
- VPS 已能 SSH root 登录，系统 Ubuntu/Debian
- 已部署 Reality 代理（复用做 GitHub 加速）
- 一个 **Docker Hub 账号**（免费，可选但强烈推荐，用于提高拉取限额）

---

## 2. Docker 镜像加速（registry mirror）

### 2.1 VPS 安装 Docker

```bash
curl -fsSL https://get.docker.com | sh
systemctl enable --now docker
```

### 2.2 获取 Docker Hub Token（可选，推荐）

Docker Hub 匿名拉取限 **100 次/6小时**，登录账号限 **200 次/6小时**。建议配 token：

1. 登录 [hub.docker.com](https://hub.docker.com)
2. 右上角头像 → **Account Settings → Security → New Access Token**
3. 权限选 **Read-only**，生成后**立刻复制**（只显示一次）

### 2.3 部署 registry mirror 容器

```bash
mkdir -p /opt/registry-mirror/data

docker run -d \
  --name registry-mirror \
  --restart=always \
  -p 5000:5000 \
  -e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io \
  -e REGISTRY_PROXY_USERNAME=你的DockerHub用户名 \
  -e REGISTRY_PROXY_PASSWORD=你的DockerHubToken \
  -v /opt/registry-mirror/data:/var/lib/registry \
  registry:2
```

> 没有 Docker Hub 账号就删掉上面两行 `REGISTRY_PROXY_USERNAME` / `REGISTRY_PROXY_PASSWORD`，用匿名（限 100 次/6h，个人自用一般够）。

验证服务起来：

```bash
curl -s http://127.0.0.1:5000/v2/   # 返回 {} 即正常
```

### 2.4 防火墙

放行 5000 端口（先跑通，安全加固见 3.4）：

```bash
ufw allow 5000/tcp   # 用 ufw 的情况；云厂商安全组也需放行 5000
```

---

## 3. NAS 端配置（群晖 Container Manager）

### 3.1 方式 A：图形界面（DSM 较新版本）

Container Manager → **设置 → 注册表 / 镜像源**，填入 `http://VPS公网IP:5000` 作为镜像加速地址。部分版本无此入口，改用方式 B。

### 3.2 方式 B：SSH 改 dockerd.json（通用，必成功）

SSH 进 NAS，切 root：

```bash
sudo -i
vi /var/packages/ContainerManager/etc/dockerd.json
```

默认内容形如 `{"data-root":"/var/packages/ContainerManager/var/docker"}`，**保留 data-root**，追加两项：

```json
{
  "data-root": "/var/packages/ContainerManager/var/docker",
  "registry-mirrors": ["http://VPS公网IP:5000"],
  "insecure-registries": ["VPS公网IP:5000"]
}
```

> `insecure-registries` 必须加：registry 走 HTTP（无 TLS），不加会报 `server gave HTTP response to HTTPS client`。

改完重启 Container Manager：

```bash
synosystemctl restart pkgctl-ContainerManager
```

或直接在套件中心「停止 → 启动」Container Manager。

### 3.3 验证

```bash
docker info | grep -A3 "Registry Mirrors"   # 能看到 http://VPS公网IP:5000 即生效
docker pull nginx:alpine                      # 第一次走 VPS 代拉，稍慢
docker rmi nginx:alpine
time docker pull nginx:alpine                 # 第二次命中缓存，应明显变快
```

在 VPS 上看缓存是否命中：

```bash
curl -s http://127.0.0.1:5000/v2/_catalog   # 出现 {"repositories":["library/nginx"]} 即已缓存
```

### 3.4 安全加固（推荐）

`http://VPS:5000` 若暴露公网，任何人都能拿它当免费加速器。两个办法：

1. **Tailscale 组网（首选）**：VPS 和 NAS 都加入同一 tailnet，NAS 的 registry-mirrors 改填 VPS 的 Tailscale 内网 IP（`100.x.x.x`），并把 VPS 上 registry 的端口绑定改为仅监听 Tailscale IP，公网不暴露 5000。
2. **防火墙限源 IP**：VPS 防火墙只放行 NAS 的公网 IP 访问 5000（公网 IP 会变的话需配合 DDNS，较麻烦）。

---

## 4. GitHub 加速

### 4.1 方案 A：git 走 Reality 代理（推荐，零额外部署）

本地 Clash/代理已跑通 Reality 后，给 git 配代理：

```bash
# 本机（Windows Git Bash，走本地 Clash 的 7890 端口）
git config --global http.proxy http://127.0.0.1:7890
git config --global https.proxy http://127.0.0.1:7890

# 取消代理
git config --global --unset http.proxy
git config --global --unset https.proxy
```

NAS 上 clone 同理（走 NAS 上可达的代理端口）。

### 4.2 方案 B：VPS 部署 gh-proxy（不依赖客户端代理）

适合「不想给每台机器配代理」的场景。VPS 上跑一个轻量反代：

```bash
docker run -d \
  --name gh-proxy \
  --restart=always \
  -p 8080:8080 \
  wjqserver/gh-proxy:latest
```

用法一（直接改 URL 前缀）：

```bash
git clone http://VPS公网IP:8080/https://github.com/xxx/yyy.git
```

用法二（全局 rewrite，之后所有 github.com 地址自动走代理）：

```bash
git config --global url."http://VPS公网IP:8080/https://github.com/".insteadOf "https://github.com/"
```

> 注意：gh-proxy 是明文 HTTP，下载的代码仓库不建议用它传敏感私有仓库；私有仓库优先用方案 A（走 Reality 加密隧道）。

---

## 5. 验证清单

- [ ] VPS 上 `curl http://127.0.0.1:5000/v2/` 返回 `{}`
- [ ] NAS 上 `docker info` 能看到 Registry Mirrors
- [ ] NAS 上二次 `docker pull` 明显加速，VPS `_catalog` 出现缓存
- [ ] `git clone` 一个 GitHub 仓库能秒拉（走代理）
- [ ] 防火墙/Tailscale 已收紧，5000 未裸奔公网

---

## 6. FAQ

**Q：512MB 内存 VPS 跑 Docker + registry 会不会 OOM？**  
A：registry 空闲约 50-100MB，Docker daemon 约 50MB，加上系统 250MB 和 Xray，总计接近 400MB，偏紧。可加 1GB swap 兜底：

```bash
fallocate -l 1G /swapfile && chmod 600 /swapfile
mkswap /swapfile && swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab
```

**Q：拉镜像报 `server gave HTTP response to HTTPS client`？**  
A：NAS 的 `dockerd.json` 缺 `insecure-registries`，按 3.2 补上并重启 Container Manager。

**Q：缓存占满磁盘怎么办？**  
A：registry 会一直缓存镜像层，可定期做垃圾回收，或直接清空缓存卷重来：

```bash
docker exec registry-mirror registry garbage-collect /etc/docker/registry/config.yml
```

**Q：能加速 ghcr.io（GitHub 容器仓库）吗？**  
A：本手册的 registry 只缓存 Docker Hub。ghcr.io 需另起一个 registry，把 `REGISTRY_PROXY_REMOTEURL` 改成 `https://ghcr.io` 并在另一端口跑。个人日常用 Docker Hub 为主，可先不折腾。
