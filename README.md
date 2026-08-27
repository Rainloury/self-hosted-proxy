# 自建网络工具集 · Proxy & Acceleration Toolkit

一套用于**海外 VPS / OpenWrt 旁路由 / 群晖 NAS** 的代理与网络加速脚本与配置集合。
覆盖：Xray Reality、Hysteria2 服务端一键部署，客户端字段速查，旁路由 DNS 三件套，以及 Docker 镜像 / GitHub 加速方案。

> 适用读者：想自己动手搭建科学上网与内网加速、且有海外 VPS 的运维向用户。

---

## 目录结构

```
proxy/
├── README.md                        # 本文件
├── xray-reality-install.sh          # Xray VLESS + Reality 服务端一键部署（TCP）
├── hysteria2-install.sh             # Hysteria2 服务端一键部署（UDP/QUIC）
├── proxy-client-cheatsheet.md       # 客户端配置字段对照速查（Reality + Hysteria2）
├── openclash-reality-config.yaml    # OpenClash(mihomo) 旁路由真实配置（含私有参数，已被 .gitignore 忽略）
├── openclash-reality-config.example.yaml  # 同上脱敏模板（占位符，可安全提交）
├── .gitignore                       # 忽略真实配置文件与本地临时文件
├── LICENSE                          # MIT 许可证
├── setup-docker-mirror.sh           # VPS 端 Docker 镜像加速（registry pull-through 缓存）
├── setup-nas-mirror.sh              # 群晖 NAS 端镜像加速接入
├── three-piece-dns-setup.md         # 旁路由三件套：AdGuard Home + SmartDNS + OpenClash
└── vps-docker-github-accelerate.md  # VPS Docker 镜像 + GitHub 代理加速总手册
```

---

## 组件说明

| 文件 | 作用 | 运行位置 | 关键参数 |
|---|---|---|---|
| `xray-reality-install.sh` | 部署 Xray VLESS+Reality（TCP，稳定日常用） | 海外 VPS（root/systemd） | 默认端口 `1443`，伪装目标 `www.bing.com:443` |
| `hysteria2-install.sh` | 部署 Hysteria2（UDP/QUIC，弱网/大流量快） | 海外 VPS（root/systemd） | 默认端口 `443/UDP`，obfs `salamander` |
| `proxy-client-cheatsheet.md` | 各客户端字段对照 + 双节点共存 Clash 配置 | 本地参考 | Reality / Hysteria2 字段映射 |
| `openclash-reality-config.yaml` | 旁路由 OpenClash(mihomo) 模板 | OpenWrt 旁路由 | `mixed-port: 7890`，节点指向 VPS |
| `setup-docker-mirror.sh` | 部署 Docker registry 镜像缓存，支持 Tailscale 收口 | 海外 VPS | 端口 `5000`，可选 `TS_AUTHKEY` |
| `setup-nas-mirror.sh` | 给群晖 Container Manager 注入镜像源 | 群晖 NAS | 改 `dockerd.json` 的 `registry-mirrors` |
| `three-piece-dns-setup.md` | AdGuard Home + SmartDNS + OpenClash 部署手册 | OpenWrt 旁路由 | Redir-Host / 关闭 Fake-IP |
| `vps-docker-github-accelerate.md` | Docker 镜像加速 + GitHub 代理总手册 | VPS + NAS | registry mirror / gh-proxy |

---

## 快速开始

### 1. 服务端（海外 VPS）

```bash
# Reality（TCP，日常稳定；默认 1443 端口绕开蜂窝 443 封锁）
bash xray-reality-install.sh

# Hysteria2（UDP，高速下载；默认 443/UDP）
bash hysteria2-install.sh
```

两个脚本跑完都会**打印分享链接（vless://  /  hysteria2://）**，直接导入客户端即可。

### 2. 客户端

见 [`proxy-client-cheatsheet.md`](proxy-client-cheatsheet.md)：
- 字段对照表：sing-box / v2rayN / Clash Meta 一一对应
- 双节点共存 `config.yaml`：Reality 走日常、Hysteria2 走下载，按域名自动分流

### 3. 旁路由（可选）

- 想给全家设备透明代理 + 去广告：按 [`three-piece-dns-setup.md`](three-piece-dns-setup.md) 部署 AdGuard Home + SmartDNS + OpenClash
- 只在旁路由跑 OpenClash：用 [`openclash-reality-config.yaml`](openclash-reality-config.yaml) 作为自定义配置

### 4. 镜像 / GitHub 加速（可选）

- VPS 上 `bash setup-docker-mirror.sh`，NAS 上 `bash setup-nas-mirror.sh <VPS_IP>`
- 或按 [`vps-docker-github-accelerate.md`](vps-docker-github-accelerate.md) 用 gh-proxy 加速 `git clone`

---

## 关键注意事项（复用前必读）

1. **伪装目标用 `www.bing.com`**：Xray v26 起 `www.microsoft.com` 证书记录已超 8192 字节，会导致 Reality 握手失败，务必改用 `bing` / `cloudflare` / `apple`。
2. **端口**：Reality 默认 `1443`（绕开蜂窝对 443 的封锁）；Hysteria2 默认 `443/UDP`。客户端 SNI / 公钥 / shortId / flow 须与服务端**严格一致**，否则握手失败。
3. **旁路由三条铁律**（详见 `three-piece-dns-setup.md`）：
   - OpenClash 用 **Redir-Host**、关闭 Fake-IP（否则与 SmartDNS 冲突）；
   - 国外域名解析**必须走代理**（否则 SmartDNS 拿到污染 IP，分流错）；
   - dnsmasq 让出 53 端口给 AdGuard Home。
4. **蜂窝直连海外 VPS 公网 IP 常被 GFW 封锁（IP 级，换端口/换协议无效）**：手机端若超时，不要用直连，改用 Tailscale 把 VPS 设为出口节点（exit node），流量经国内 DERP 中继到 VPS 再出国，全程不碰海外公网 IP。
5. **`openclash-reality-config.yaml` 含真实节点参数**（UUID / 公钥 / 服务器 IP / shortId），**该文件已被 `.gitignore` 忽略，不会提交到仓库**。若要自行部署，请复制 `openclash-reality-config.example.yaml` 并按注释把 `<VPS_IP>` / `<UUID>` / `<PBK>` / `<SID>` 替换为你自己的值。

---

## 发布到 GitHub 前（✅ 已就绪）

本仓库已处理好敏感信息，可直接提交：

- `openclash-reality-config.yaml`（**真实配置，含节点 UUID / 公钥 / VPS IP**）已被 `.gitignore` 忽略，不会进入版本库；
- `openclash-reality-config.example.yaml` 为脱敏模板（占位符 `<VPS_IP>` / `<UUID>` / `<PBK>` / `<SID>`），供他人复用；
- 已附带 `LICENSE`（MIT），明确使用范围；
- 其余脚本 / 手册不含密钥，可正常提交。

提交前最后确认：

```bash
git status --short            # 应看不到 openclash-reality-config.yaml
git check-ignore openclash-reality-config.yaml   # 应输出该文件路径（表示已被忽略）
```

---

## 免责声明

本仓库仅用于技术学习与自己掌控的基础设施运维。请遵守所在地区法律法规，勿将节点分享给他人或用于违法用途。
