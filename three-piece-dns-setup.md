# 旁路由三件套：AdGuard Home + SmartDNS + OpenClash 部署手册

> 环境：OpenWrt 旁路由（ARM64），LAN IP `192.168.50.110`，主路由 `192.168.50.1`
> 分工：**AdGuard Home 去广告 → SmartDNS 解析 → OpenClash 科学上网**

---

## 0. 架构与接线

```
客户端 (网关+DNS → 192.168.50.110)
   │  DNS :53
   ▼
AdGuard Home (:53 去广告)
   │  上游 :6053
   ▼
SmartDNS (:6053 国内外分流)
   ├─ 国内组 → 223.5.5.5 / 119.29.29.29   (直连)
   └─ 国外组 → 8.8.8.8 等 (socks5 走 OpenClash 防污染)
   │
   │  (客户端拿到真实 IP 后发起连接)
   ▼
OpenClash (Redir-Host 透明代理)
   ├─ 国内 IP → 直连
   └─ 国外 IP → Reality VPS
```

**两条铁律**：
1. OpenClash 用 **Redir-Host 模式，关闭 Fake-IP**——否则它会把 DNS 劫持成 198.18.x.x，和 SmartDNS 冲突。
2. 国外域名解析必须**走代理**——否则 SmartDNS 拿到被污染的国外 IP，GEOIP 分流会错。

---

## 1. 端口规划

| 组件 | 端口 | 说明 |
|---|---|---|
| AdGuard Home | `:53`（DNS）、`:3000`（Web UI） | 客户端 DNS 指它 |
| SmartDNS | `:6053` | AdGuard 的上游 |
| OpenClash | `:7890`（mixed，HTTP+SOCKS） | socks 给 SmartDNS 国外组用 |
| dnsmasq（OpenWrt 自带） | 挪到 `:54` | 让出 53 |

---

## 2. 前置准备

### 2.1 确认架构

```sh
opkg print-architecture
# 应看到 aarch64_xxx（ARM64）字样
```

### 2.2 让出 53 端口（dnsmasq → 54）

OpenWrt 自带 dnsmasq 默认占 53，AdGuard Home 也要 53，二选一。推荐 AdGuard 占 53、dnsmasq 挪走：

- LuCI：`网络 → DHCP/DNS → 高级设置 → DNS 服务端口` 改成 `54`
- 或命令行：
```sh
uci set dhcp.@dnsmasq[0].port='54'
uci commit dhcp
/etc/init.d/dnsmasq restart
```

> 改完 dnsmasq 端口后，本地 `nslookup` 需指定 `127.0.0.1#54` 才能走 dnsmasq，属正常。

---

## 3. 安装 SmartDNS

SmartDNS 已合入 OpenWrt 官方源，直接装：

```sh
# OpenWrt 22.03 及之后
opkg update
opkg install smartdns luci-app-smartdns

# OpenWrt 24.10 及之后（用 apk）
# apk update && apk add smartdns luci-app-smartdns
```

> 装不了就手动下载 ipk（ARM64 选 `aarch64` 包）：
> `https://github.com/pymumu/smartdns/releases` 下的 `smartdns.*.aarch64-openwrt-all.ipk` + `luci-app-smartdns.*.all.ipk`，`opkg install` 安装。

### 3.1 配置 `/etc/smartdns/smartdns.conf`

```conf
# ===== 监听（旁路由本机使用即可）=====
bind 127.0.0.1:6053

# ===== 缓存 =====
cache-size 4096
prefetch-domain yes

# ===== 国内组（默认组，直连）=====
server 223.5.5.5
server 119.29.29.29
server 180.76.76.76

# ===== 国外组（走 OpenClash socks5，防污染）=====
server 8.8.8.8 -group oversea -exclude-default-group -proxy socks5://127.0.0.1:7890
server 1.1.1.1 -group oversea -exclude-default-group -proxy socks5://127.0.0.1:7890
server 9.9.9.9 -group oversea -exclude-default-group -proxy socks5://127.0.0.1:7890

# ===== 国外域名分流（gfwlist）=====
conf-file /etc/smartdns/oversea.conf
```

### 3.2 分流列表 `/etc/smartdns/oversea.conf`

（示例，可按需用完整 gfwlist 替换）

```conf
domain-rules /google.com/ -group oversea
domain-rules /github.com/ -group oversea
domain-rules /youtube.com/ -group oversea
domain-rules /twitter.com/ -group oversea
domain-rules /facebook.com/ -group oversea
domain-rules /cloudflare.com/ -group oversea
domain-rules /gstatic.com/ -group oversea
domain-rules /googleapis.com/ -group oversea
domain-rules /docker.com/ -group oversea
domain-rules /docker.io/ -group oversea
```

> 完整列表可用 `luci-app-smartdns` 的「域名分组」界面维护，或下载 gfwlist 转成 `domain-rules` 格式。

### 3.3 启动

```sh
/etc/init.d/smartdns enable
/etc/init.d/smartdns restart
# 自测
nslookup baidu.com 127.0.0.1#6053
```

---

## 4. 安装 AdGuard Home

### 4.1 下载解压（arm64 tarball）

```sh
# 把 ${latest_ver} 换成实际版本，如 v0.107.55
wget -O /tmp/agh.tar.gz \
  https://github.com/AdguardTeam/AdGuardHome/releases/download/${latest_ver}/AdGuardHome_linux_arm64.tar.gz

mkdir -p /opt/AdGuardHome
tar -xzf /tmp/agh.tar.gz -C /opt/AdGuardHome
/opt/AdGuardHome/AdGuardHome -s install
```

> `-s install` 会尝试生成服务。若 OpenWrt（procd）下没生效，用下面手写 init 脚本。

### 4.2 procd 启动脚本（OpenWrt 推荐）

写 `/etc/init.d/AdGuardHome`：

```sh
#!/bin/sh /etc/rc.common
START=95
STOP=10
USE_PROCD=1

start_service() {
    procd_open_instance
    procd_set_param command /opt/AdGuardHome/AdGuardHome \
        -c /opt/AdGuardHome/AdGuardHome.yaml \
        -w /opt/AdGuardHome
    procd_set_param respawn
    procd_set_param stdout 1
    procd_set_param stderr 1
    procd_close_instance
}
```

```sh
chmod +x /etc/init.d/AdGuardHome
/etc/init.d/AdGuardHome enable
/etc/init.d/AdGuardHome start
```

### 4.3 首次配置（Web UI）

浏览器打开 `http://192.168.50.110:3000`，初始化向导：

- **DNS 监听**：`0.0.0.0:53`（监听 53，客户端指它）
- **上游 DNS 服务器**：`127.0.0.1:6053`（只填 SmartDNS，分流交给它）
- 其余默认，广告过滤列表按需开启

> 若 53 已被占，先把 dnsmasq 挪走（见 2.2）。

---

## 5. 配置 OpenClash

用之前修好的 `openclash-reality-config.yaml`（Reality 节点；旁路由已卸载 Tailscale），再做三处设置：

### 5.1 运行模式 → Redir-Host

OpenClash LuCI → `运行模式` 选 **Redir-Host（兼容模式）**，⚠️ 不要用 Fake-IP。

### 5.2 DNS 上游 → SmartDNS

OpenClash LuCI → `DNS 设置 → 自定义上游 DNS` 填 `127.0.0.1:6053`，让 OpenClash 的规则匹配和 SmartDNS 解析结果一致。

### 5.3 确认端口

- `mixed-port: 7890`（供 SmartDNS 的 socks5 用）
- `allow-lan: true`

### 5.4 节点 + 规则（已在配置文件里）

- 节点：`Reality-VPS`（`servername: www.bing.com`，避开 microsoft 的 8192 证书超限坑）
- 旁路由已卸载 Tailscale，**无需** `100.64.0.0/10` 直连规则（若 NAS 网关指向 `.110` 且靠 Tailscale 拉镜像，需把该规则加回）

---

## 6. 接线与验证

### 6.1 设备接入旁路由

需要科学上网的设备：**网关 + DNS 都指 `192.168.50.110`**（手动设置，或主路由 DHCP 下发 option 3/6）。

### 6.2 逐层验证

```sh
# 1) AdGuard 监听 53
netstat -tlnp | grep :53        # 应看到 AdGuardHome

# 2) SmartDNS 监听 6053
netstat -tlnp | grep :6053

# 3) SmartDNS 解析国内域名
nslookup baidu.com 127.0.0.1#6053

# 4) SmartDNS 解析国外域名（应返回真实 IP，非 198.18.x.x）
nslookup google.com 127.0.0.1#6053

# 5) 客户端测试
#    把某设备网关+DNS 指 110，浏览器开 google.com 能通，
#    curl -4 ip.sb 看出口是不是你的 VPS 公网 IP（如 <VPS_IP>）
```

### 6.3 广告过滤验证

访问带广告的页面（如某新闻站），广告应被 AdGuard Home 拦截；AdGuard UI 的「查询日志」能看到拦截记录。

---

## 7. 常见坑

| 现象 | 原因 | 解决 |
|---|---|---|
| 国内网站变慢/打不开 | Fake-IP 未关，或国内域名走代理 | 确认 OpenClash 是 Redir-Host；SmartDNS 国内组直连 |
| 国外网站 DNS 解析出脏 IP | 国外域名没走代理解析 | SmartDNS 国外组加 `-proxy socks5://127.0.0.1:7890` |
| 53 端口被占 | dnsmasq 和 AdGuard 抢 53 | dnsmasq 改 54 |
| 走旁路由网关的设备 Tailscale 断 | OpenClash 劫持了 tailnet 流量 | 加回规则 `IP-CIDR,100.64.0.0/10,DIRECT`（旁路由未装 Tailscale 时一般用不到） |
| OpenClash 报 `loop is detected` | 定义了名为 DIRECT 的组 | 别自定义 DIRECT 组，规则里直接用内置 DIRECT |
| AdGuard 装完没服务 | OpenWrt 用 procd 非 systemd | 用手写 `/etc/init.d/AdGuardHome`（见 4.2） |
