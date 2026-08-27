#!/usr/bin/env bash
set -euo pipefail

# ============================================================
#  Xray VLESS + Reality 一键部署脚本
#  适用：海外 VPS（Ubuntu/Debian，root 权限，systemd 管理）
#  用法：bash xray-reality-install.sh [伪装目标域名:端口]
#  示例：bash xray-reality-install.sh
#        bash xray-reality-install.sh dl.google.com:443
# ============================================================

# 可自定义参数
DEST="${1:-www.bing.com:443}"   # 伪装目标（借用真实 TLS 证书）。注意：Xray v26 下 www.microsoft.com 证书记录 >8192 字节会导致 Reality 握手失败(handshake did not complete)，务必改用 bing/cloudflare/apple
LISTEN_PORT="1443"                   # 服务监听端口（改 1443 绕开蜂窝对 443 的封锁）
SHORT_ID=""                          # 留空则随机生成 8 位十六进制

# ------------------------------------------------------------
# 0. 环境检查
# ------------------------------------------------------------
if [[ $EUID -ne 0 ]]; then
  echo "[错误] 请以 root 运行：sudo bash $0 $*"
  exit 1
fi

if ! command -v curl >/dev/null 2>&1; then
  echo "[提示] 未检测到 curl，尝试安装..."
  apt-get update -qq && apt-get install -y -qq curl || { echo "[错误] curl 安装失败"; exit 1; }
fi

# ------------------------------------------------------------
# 1. 安装 Xray（官方脚本）
# ------------------------------------------------------------
if command -v xray >/dev/null 2>&1; then
  echo "[跳过] Xray 已安装：$(xray version 2>/dev/null | head -1 || echo 'unknown')"
else
  echo "[安装] 正在安装 Xray ..."
  bash -c "$(curl -L https://github.com/XTLS/Xray-install/raw/main/install-release.sh)" @ install
fi

# ------------------------------------------------------------
# 2. 生成 x25519 密钥对（私钥留服务端，公钥给客户端）
# ------------------------------------------------------------
echo "[生成] 生成 x25519 密钥对 ..."
KEYS="$(xray x25519)"
PRIVATE_KEY="$(echo "$KEYS" | awk 'NR==1{print $NF}')"
PUBLIC_KEY="$(echo "$KEYS" | awk 'NR==2{print $NF}')"

# ------------------------------------------------------------
# 3. 生成 UUID 与 shortId
# ------------------------------------------------------------
UUID="$(xray uuid)"
if [[ -z "$SHORT_ID" ]]; then
  SHORT_ID="$(openssl rand -hex 4)"
fi

# ------------------------------------------------------------
# 4. 写入服务端配置
# ------------------------------------------------------------
CONF="/usr/local/etc/xray/config.json"
echo "[配置] 写入 $CONF"
cat > "$CONF" <<EOF
{
  "log": { "loglevel": "warning" },
  "inbounds": [
    {
      "listen": "0.0.0.0",
      "port": ${LISTEN_PORT},
      "protocol": "vless",
      "settings": {
        "clients": [
          { "id": "${UUID}", "flow": "xtls-rprx-vision" }
        ],
        "decryption": "none"
      },
      "streamSettings": {
        "network": "tcp",
        "security": "reality",
        "realitySettings": {
          "show": false,
          "dest": "${DEST}",
          "serverNames": ["${DEST%%:*}"],
          "privateKey": "${PRIVATE_KEY}",
          "shortIds": ["${SHORT_ID}"]
        }
      },
      "sniffing": { "enabled": true, "destOverride": ["http", "tls", "quic"] }
    }
  ],
  "outbounds": [
    { "protocol": "freedom", "tag": "direct" },
    { "protocol": "blackhole", "tag": "block" }
  ]
}
EOF

# ------------------------------------------------------------
# 5. 重启生效
# ------------------------------------------------------------
systemctl restart xray
systemctl enable xray >/dev/null 2>&1 || true

# ------------------------------------------------------------
# 6. 探测公网 IP，生成客户端分享链接
# ------------------------------------------------------------
echo "[网络] 探测公网 IP ..."
PUBLIC_IP="$(curl -s -4 --max-time 8 ifconfig.me || curl -s -4 --max-time 8 ip.sb || echo '你的VPS公网IP')"
PBK_ENC="$(printf '%s' "$PUBLIC_KEY" | sed 's/+/%2B/g; s#/#%2F#g; s/=/%3D/g')"

echo ""
echo "============================================================"
echo "  部署完成！复制下面的分享链接到客户端导入"
echo "============================================================"
echo ""
echo "[vless 分享链接]"
echo "vless://${UUID}@${PUBLIC_IP}:${LISTEN_PORT}?encryption=none&flow=xtls-rprx-vision&security=reality&sni=${DEST%%:*}&fp=chrome&pbk=${PBK_ENC}&sid=${SHORT_ID}&type=tcp&headerType=none#Reality-$(date +%s)"
echo ""
echo "[关键参数备份]"
echo "  Server IP  : ${PUBLIC_IP}"
echo "  Port       : ${LISTEN_PORT}"
echo "  UUID       : ${UUID}"
echo "  Public key : ${PUBLIC_KEY}"
echo "  Short ID   : ${SHORT_ID}"
echo "  SNI/dest   : ${DEST%%:*}"
echo ""
echo "[Clash Verge 节点片段]"
cat <<EOF
proxies:
  - name: "Reality"
    type: vless
    server: ${PUBLIC_IP}
    port: ${LISTEN_PORT}
    uuid: ${UUID}
    network: tcp
    tls: true
    udp: true
    flow: xtls-rprx-vision
    servername: ${DEST%%:*}
    reality-opts:
      public-key: ${PUBLIC_KEY}
      short-id: ${SHORT_ID}
    client-fingerprint: chrome
EOF
echo ""
echo "============================================================"
echo "[提醒] 请确认防火墙已放行 ${LISTEN_PORT} 端口"
echo "       测试：客户端连接后访问 google.com 能通即成功"
echo "============================================================"
