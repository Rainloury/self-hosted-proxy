#!/usr/bin/env bash
set -euo pipefail

# ============================================================
#  Hysteria2 一键部署脚本（QUIC/UDP，弱网与大流量下载快）
#  适用：海外 VPS（Ubuntu/Debian，root 权限，systemd 管理）
#  用法：bash hysteria2-install.sh [监听端口]
#  示例：bash hysteria2-install.sh
#        bash hysteria2-install.sh 8443
# ============================================================

# 可自定义参数
LISTEN_PORT="${1:-443}"             # 监听端口（UDP，默认 443）
OBFS_PASSWORD=""                    # 留空则随机生成（增强伪装，推荐开启）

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
# 1. 安装 Hysteria2（官方脚本，装到 /usr/local/bin/hysteria）
# ------------------------------------------------------------
if command -v hysteria >/dev/null 2>&1; then
  echo "[跳过] Hysteria2 已安装：$(hysteria version 2>/dev/null | head -1 || echo 'unknown')"
else
  echo "[安装] 正在安装 Hysteria2 ..."
  bash <(curl -fsSL https://get.hy2.sh/)
fi

# ------------------------------------------------------------
# 2. 生成认证密码与 obfs 密码
# ------------------------------------------------------------
AUTH_PASSWORD="$(openssl rand -base64 24)"
if [[ -z "$OBFS_PASSWORD" ]]; then
  OBFS_PASSWORD="$(openssl rand -base64 12)"
fi

# ------------------------------------------------------------
# 3. 生成自签证书（客户端 skip-cert-verify，无需域名）
# ------------------------------------------------------------
mkdir -p /etc/hysteria
CERT="/etc/hysteria/server.crt"
KEY="/etc/hysteria/server.key"
if [[ ! -f "$CERT" ]]; then
  echo "[证书] 生成自签证书 ..."
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout "$KEY" -out "$CERT" \
    -subj "/CN=hy2" -days 3650 >/dev/null 2>&1
fi

# ------------------------------------------------------------
# 4. 写入服务端配置
# ------------------------------------------------------------
CONF="/etc/hysteria/config.yaml"
echo "[配置] 写入 $CONF"
cat > "$CONF" <<EOF
listen: :${LISTEN_PORT}

tls:
  cert: ${CERT}
  key: ${KEY}

auth:
  type: password
  password: ${AUTH_PASSWORD}

obfs:
  type: salamander
  salamander:
    password: ${OBFS_PASSWORD}
EOF

# ------------------------------------------------------------
# 5. 写 systemd 服务并启动
# ------------------------------------------------------------
SVC="/etc/systemd/system/hysteria-server.service"
echo "[服务] 写入 $SVC"
cat > "$SVC" <<EOF
[Unit]
Description=Hysteria2 Server
After=network.target

[Service]
ExecStart=/usr/local/bin/hysteria server -c /etc/hysteria/config.yaml
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable hysteria-server >/dev/null 2>&1 || true
systemctl restart hysteria-server

# ------------------------------------------------------------
# 6. 探测公网 IP，生成客户端配置
# ------------------------------------------------------------
echo "[网络] 探测公网 IP ..."
PUBLIC_IP="$(curl -s -4 --max-time 8 ifconfig.me || curl -s -4 --max-time 8 ip.sb || echo '你的VPS公网IP')"

echo ""
echo "============================================================"
echo "  部署完成！复制下面的配置到客户端导入"
echo "============================================================"
echo ""
echo "[关键参数备份]"
echo "  Server IP      : ${PUBLIC_IP}"
echo "  Port (UDP)     : ${LISTEN_PORT}"
echo "  Password       : ${AUTH_PASSWORD}"
echo "  Obfs Password  : ${OBFS_PASSWORD}"
echo "  Obfs Type      : salamander"
echo ""
echo "[hysteria2 分享链接]"
echo "hysteria2://${AUTH_PASSWORD}@${PUBLIC_IP}:${LISTEN_PORT}/?insecure=1&obfs=salamander&obfs-password=${OBFS_PASSWORD}#Hysteria2-$(date +%s)"
echo ""
echo "[Clash Meta 节点片段]"
cat <<EOF
proxies:
  - name: "Hysteria2"
    type: hysteria2
    server: ${PUBLIC_IP}
    port: ${LISTEN_PORT}
    password: ${AUTH_PASSWORD}
    skip-cert-verify: true
    obfs: salamander
    obfs-password: ${OBFS_PASSWORD}
EOF
echo ""
echo "============================================================"
echo "[提醒] 请确认防火墙已放行 UDP ${LISTEN_PORT} 端口"
echo "       测试：客户端连接后访问 google.com 能通即成功"
echo "============================================================"
