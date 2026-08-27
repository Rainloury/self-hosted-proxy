# 科学上网客户端配置速查（Reality + Hysteria2）

配套 `shell/xray-reality-install.sh` 与 `shell/hysteria2-install.sh` 两个部署脚本。
两个脚本跑完都会打印一段分享链接，可直接导入；本文件是**各客户端字段对照**和**两节点共存时的 Clash 完整配置**。

---

## 一、字段对照速查

### 1. VLESS + Reality（TCP 443）

分享链接参数含义：

```
vless://UUID@IP:443?encryption=none&flow=xtls-rprx-vision&security=reality&sni=www.microsoft.com&fp=chrome&pbk=PUBLIC_KEY&sid=SHORT_ID&type=tcp&headerType=none#名称
```

| 字段含义 | 分享链接参数 | sing-box (outbound) | v2rayN 界面 | Clash Meta |
|---------|-------------|---------------------|-------------|------------|
| 服务器地址 | `@IP` | `server` | 地址 | `server` |
| 端口 | `:443` | `server_port` | 端口 | `port` |
| 用户 ID | `UUID`（开头） | `uuid` | 用户 ID (UUID) | `uuid` |
| 流控 | `flow=xtls-rprx-vision` | `flow` | 流控 xtls-rprx-vision | `flow` |
| 传输协议 | `type=tcp` | （默认 tcp，可省） | 传输协议 tcp | `network: tcp` |
| 安全类型 | `security=reality` | `tls.reality.enabled` | 安全 reality | `tls: true` + `reality-opts` |
| SNI | `sni=` | `tls.server_name` | SNI | `servername` |
| 指纹 | `fp=chrome` | `tls.utls.fingerprint` | 指纹 fp | `client-fingerprint` |
| 公钥 | `pbk=` | `tls.reality.public_key` | 公钥 pbk | `reality-opts.public-key` |
| Short ID | `sid=` | `tls.reality.short_id` | Short ID | `reality-opts.short-id` |
| 加密 | `encryption=none` | （VLESS 固定 none） | — | — |

> 关键：`flow` / `sni` / `public_key` / `short_id` 四处必须和服务端 `config.json` 严格一致，否则握手失败。

### 2. Hysteria2（UDP 443）

分享链接参数含义：

```
hysteria2://PASSWORD@IP:443/?insecure=1&obfs=salamander&obfs-password=OBFS#名称
```

| 字段含义 | 分享链接参数 | sing-box (outbound) | v2rayN 界面 | Clash Meta |
|---------|-------------|---------------------|-------------|------------|
| 服务器地址 | `@IP` | `server` | 地址 | `server` |
| 端口 (UDP) | `:443` | `server_port` | 端口 | `port` |
| 认证密码 | `PASSWORD@` | `password` | 密码 | `password` |
| 跳过证书校验 | `insecure=1` | `tls.insecure: true` | 跳过证书验证 | `skip-cert-verify: true` |
| 混淆类型 | `obfs=salamander` | `obfs.type` | 混淆 salamander | `obfs: salamander` |
| 混淆密码 | `obfs-password=` | `obfs.password` | 混淆密码 | `obfs-password` |
| SNI（可选） | 自签证书无需填 | `tls.server_name` | SNI（可空） | `sni`（可空） |

---

## 二、sing-box 配置片段

合并进你自己的 `config.json` 的 `outbounds` 数组即可。

### Reality 节点

```json
{
  "type": "vless",
  "tag": "reality",
  "server": "你的VPS的IP",
  "server_port": 443,
  "uuid": "你的UUID",
  "flow": "xtls-rprx-vision",
  "tls": {
    "enabled": true,
    "server_name": "www.microsoft.com",
    "utls": {
      "enabled": true,
      "fingerprint": "chrome"
    },
    "reality": {
      "enabled": true,
      "public_key": "你的公钥",
      "short_id": "你的shortId"
    }
  }
}
```

### Hysteria2 节点

```json
{
  "type": "hysteria2",
  "tag": "hysteria2",
  "server": "你的VPS的IP",
  "server_port": 443,
  "password": "你的密码",
  "tls": {
    "enabled": true,
    "insecure": true,
    "server_name": "hy2"
  },
  "obfs": {
    "type": "salamander",
    "password": "你的混淆密码"
  }
}
```

---

## 三、v2rayN 填写要点

- **Reality**：添加 VLESS 服务器后，在「流控」选 `xtls-rprx-vision`，安全选 `reality`，填 SNI / 指纹 `chrome` / 公钥 / Short ID。新版 v2rayN（6.x）直接导入 vless 分享链接最省事。
- **Hysteria2**：需 v2rayN 6.x（内置 hysteria2 支持），添加后填密码、勾选「跳过证书验证」、混淆类型 `salamander` + 混淆密码。
- 手机上推荐 **sing-box / Shadowrocket / NekoBox**，字段与上表一一对应。

---

## 四、Clash Meta（mihomo）两节点共存完整配置

Reality 走稳定日常，Hysteria2 走高速下载，通过**节点组 + 分流规则**自动调度。

```yaml
mixed-port: 7890
allow-lan: false
mode: rule
log-level: info

dns:
  enable: true
  listen: 0.0.0.0:53
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  nameserver:
    - https://dns.alidns.com/dns-query
    - https://doh.pub/dns-query
  fallback:
    - https://dns.google/dns-query
    - https://1.1.1.1/dns-query
  fallback-filter:
    geoip: true
    geoip-code: CN

proxies:
  - name: "Reality-稳定"
    type: vless
    server: 你的VPS的IP
    port: 443
    uuid: 你的UUID
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: www.microsoft.com
    reality-opts:
      public-key: 你的公钥
      short-id: 你的shortId
    client-fingerprint: chrome

  - name: "Hysteria2-高速"
    type: hysteria2
    server: 你的VPS的IP
    port: 443
    password: 你的密码
    skip-cert-verify: true
    obfs: salamander
    obfs-password: 你的混淆密码

proxy-groups:
  - name: "主选择"
    type: select
    proxies: ["自动测速", "Reality-稳定", "Hysteria2-高速", "DIRECT"]

  - name: "自动测速"
    type: url-test
    proxies: ["Reality-稳定", "Hysteria2-高速"]
    url: "http://www.gstatic.com/generate_204"
    interval: 300

  - name: "下载加速"
    type: select
    proxies: ["Hysteria2-高速", "Reality-稳定", "主选择"]

rules:
  - DOMAIN-SUFFIX,github.com,主选择
  - DOMAIN-SUFFIX,raw.githubusercontent.com,主选择
  - DOMAIN-SUFFIX,githubusercontent.com,主选择
  - DOMAIN-SUFFIX,google.com,主选择
  - DOMAIN-SUFFIX,gstatic.com,主选择
  - DOMAIN-SUFFIX,openai.com,主选择
  - DOMAIN-SUFFIX,anthropic.com,主选择
  - DOMAIN-SUFFIX,youtube.com,下载加速
  - DOMAIN-SUFFIX,googlevideo.com,下载加速
  - DOMAIN-SUFFIX,ytimg.com,下载加速
  - DOMAIN-SUFFIX,netflix.com,下载加速
  - DOMAIN-SUFFIX,nflxvideo.net,下载加速
  - DOMAIN-SUFFIX,steamcontent.com,下载加速
  - DOMAIN-SUFFIX,steampowered.com,下载加速
  - GEOIP,CN,DIRECT
  - MATCH,主选择
```

### 节点组设计说明

- **主选择**：日常浏览入口，默认走「自动测速」挑最快的，也可手动锁定某一节点。
- **自动测速**（url-test）：每 300 秒 ping `gstatic.com/generate_204`，自动切换到延迟最低的节点。
- **下载加速**：YouTube/Netflix/Steam 等大流量站点强制走 Hysteria2，下载快且不拖慢日常。
- **DIRECT**：国内流量（GEOIP CN）直连，不经过代理。

---

## 五、部署顺序建议

1. 海外 VPS 上先跑 Reality 脚本，测通 TCP 443。
2. 再跑 Hysteria2 脚本，测通 UDP 443（**注意放行 UDP**）。
3. 客户端导入上面 Clash Meta 配置，改掉 4 处占位符（IP / UUID / 公钥 / shortId / 密码 / 混淆密码）。
4. 打开 `google.com` 验证通，`baidu.com` 走 DIRECT 验证分流正常。
