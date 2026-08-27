#!/usr/bin/env bash
# VPS 端一键部署 Docker 镜像加速（registry:2 pull-through cache）
# 普通模式(默认): registry 绑定 0.0.0.0:5000，公网暴露
# Tailscale 收口模式: 设置 TS_AUTHKEY 后，安装并加入你的 tailnet，
#                     把 registry 仅绑定到 Tailscale 内网 IP，公网不再监听 5000
#
# 用法:
#   普通:  bash setup-docker-mirror.sh
#   收口:  TS_AUTHKEY=tskey-auth-xxxxxxxx bash setup-docker-mirror.sh
#         (headscale 用户再加: TS_LOGIN_SERVER=https://login.example.com bash setup-docker-mirror.sh)
# 说明: TS_AUTHKEY 仅用于 VPS 首次入网; Tailscale auth key 最长有效期 90 天, 过期不影响已在网节点。
#       入网后建议在 Tailscale 后台对该设备 Disable key expiry, 避免日后重认证; 重启/长期运行均无需再用 key。
set -euo pipefail

REGISTRY_PORT=5000
DATA_DIR=/opt/registry-mirror/data
TS_AUTHKEY="${TS_AUTHKEY:-}"
TS_LOGIN_SERVER="${TS_LOGIN_SERVER:-}"

BIND_ADDR=0.0.0.0
PUB_LABEL="公网"

echo "==> [1/5] 检查 Docker"
if ! command -v docker >/dev/null 2>&1; then
  echo "Docker 未安装，开始安装 (VPS 在海外，直连 get.docker.com)..."
  curl -fsSL https://get.docker.com | sh
  systemctl enable --now docker
else
  echo "Docker 已安装: $(docker --version)"
fi

echo "==> [2/5] 检查内存/swap (512MB VPS 建议加 swap)"
MEM_KB=$(grep MemTotal /proc/meminfo | awk '{print $2}')
if [ "$MEM_KB" -lt 1048576 ] && ! swapon --show 2>/dev/null | grep -q swap; then
  echo "内存 <1GB 且无 swap，创建 1GB swap 文件..."
  if command -v fallocate >/dev/null 2>&1; then
    fallocate -l 1G /swapfile
  else
    dd if=/dev/zero of=/swapfile bs=1M count=1024
  fi
  chmod 600 /swapfile
  mkswap /swapfile && swapon /swapfile
  grep -q '/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
else
  echo "内存充足或已有 swap，跳过"
fi

if [ -n "$TS_AUTHKEY" ]; then
  echo "==> [3/5] Tailscale 收口模式: 安装并加入 tailnet"
  if ! command -v tailscale >/dev/null 2>&1; then
    curl -fsSL https://tailscale.com/install.sh | sh
  fi
  UP_ARGS=(--authkey="$TS_AUTHKEY" --hostname=racknerd-vps)
  if [ -n "$TS_LOGIN_SERVER" ]; then
    UP_ARGS+=(--login-server="$TS_LOGIN_SERVER")
  fi
  tailscale up "${UP_ARGS[@]}"
  TS_IP=""
  for i in $(seq 1 30); do
    TS_IP=$(tailscale ip -4 2>/dev/null || true)
    [ -n "$TS_IP" ] && break
    sleep 1
  done
  if [ -z "$TS_IP" ]; then
    echo "错误: 未能获取 Tailscale IP，请检查 authkey 是否有效、VPS 能否连上控制服务器/自建 DERP"
    exit 1
  fi
  echo "已加入 tailnet, Tailscale IP = $TS_IP"
  BIND_ADDR="$TS_IP"
  PUB_LABEL="Tailscale 内网"
fi

echo "==> 部署 registry mirror 容器 (绑定 ${BIND_ADDR}:${REGISTRY_PORT})"
mkdir -p "$DATA_DIR"
docker rm -f registry-mirror >/dev/null 2>&1 || true
docker pull registry:2
docker run -d \
  --name registry-mirror \
  --restart=always \
  -p "${BIND_ADDR}:${REGISTRY_PORT}:5000" \
  -e REGISTRY_PROXY_REMOTEURL=https://registry-1.docker.io \
  -v "$DATA_DIR":/var/lib/registry \
  registry:2

echo "==> 等待服务就绪"
READY=0
for i in $(seq 1 15); do
  if curl -fsS "http://127.0.0.1:${REGISTRY_PORT}/v2/" >/dev/null 2>&1; then
    READY=1; break
  fi
  sleep 1
done
if [ "$READY" -eq 1 ]; then
  echo "registry 已就绪, /v2/ 返回: $(curl -s http://127.0.0.1:${REGISTRY_PORT}/v2/)"
else
  echo "警告: 服务未在预期时间内就绪, 请检查 'docker logs registry-mirror'"
fi

echo "================================================================"
if [ -n "$TS_AUTHKEY" ]; then
  ADDR="$TS_IP"
  echo "模式        : Tailscale 收口 (公网 5000 已不监听)"
  echo "镜像加速地址: http://${ADDR}:${REGISTRY_PORT}   (仅 tailnet 内可达)"
  echo ""
  echo "NAS 端执行:"
  echo "  bash setup-nas-mirror.sh ${ADDR}"
else
  ADDR=$(curl -fsS ifconfig.me 2>/dev/null || curl -fsS icanhazip.com 2>/dev/null || echo "VPS公网IP")
  echo "模式        : 公网暴露"
  echo "镜像加速地址: http://${ADDR}:${REGISTRY_PORT}"
  echo ""
  echo "NAS 端执行:"
  echo "  bash setup-nas-mirror.sh ${ADDR}"
fi
echo "================================================================"
echo "验证:"
echo "  VPS 侧: curl -s http://127.0.0.1:${REGISTRY_PORT}/v2/_catalog"
echo "  VPS 侧确认公网未监听: ss -tlnp | grep 5000  (收口模式下应只显示 ${BIND_ADDR}:5000)"
echo "  NAS 侧: docker pull nginx:alpine  (第二次命中缓存明显变快)"
