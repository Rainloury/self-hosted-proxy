#!/usr/bin/env bash
# NAS(群晖 Container Manager) 端一键配置 Docker 镜像加速
# 用法: bash setup-nas-mirror.sh <VPS_IP> [端口, 默认5000]
# 说明: 把目标镜像源「插入到 registry-mirrors 第一位」(优先使用), 并清除同端口(默认5000)的旧条目;
#       其它公网镜像保留在后面作兜底。切换 IP(公网↔Tailscale)直接重跑即可。
set -euo pipefail
if [ $# -lt 1 ]; then
  echo "用法: $0 <VPS_IP> [端口, 默认5000]" >&2
  echo "示例: $0 198.51.100.1   # 公网（替换为你的 VPS 公网 IP）" >&2
  echo "      $0 100.64.0.5      # Tailscale 内网 IP (VPS 上 tailscale ip -4 查)" >&2
  exit 1
fi
VPS_IP="$1"
PORT="${2:-5000}"

# 校验 IP 合法性, 拦截 100.x.x.x 这类占位符
if ! echo "$VPS_IP" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
  echo "错误: '$VPS_IP' 不是合法 IPv4。请填真实 IP, 例如 VPS 上 'tailscale ip -4' 的输出。" >&2
  exit 2
fi

JSON=/var/packages/ContainerManager/etc/dockerd.json
echo "备份原配置 -> ${JSON}.bak.$(date +%s)"
cp "$JSON" "${JSON}.bak.$(date +%s)"

if command -v python3 >/dev/null 2>&1; then
  python3 - "$VPS_IP" "$PORT" <<'PY'
import json, sys
vps = sys.argv[1]
port = sys.argv[2]
path = "/var/packages/ContainerManager/etc/dockerd.json"
try:
    with open(path) as fh:
        cfg = json.load(fh)
except Exception:
    cfg = {}
mirror = "http://%s:%s" % (vps, port)
inc = "%s:%s" % (vps, port)

def keep_others(items, self_val):
    if not isinstance(items, list):
        return []
    # 移除旧的同端口(:port)镜像源 及 与目标相同的项, 保留其它(公网镜像)作兜底
    return [x for x in items if isinstance(x, str) and not x.endswith(":" + port) and x != self_val]

cfg["registry-mirrors"] = [mirror] + keep_others(cfg.get("registry-mirrors"), mirror)
cfg["insecure-registries"] = [inc] + keep_others(cfg.get("insecure-registries"), inc)

with open(path, "w") as fh:
    json.dump(cfg, fh, indent=2)
print("已写入 dockerd.json:")
print(json.dumps(cfg, indent=2))
PY
else
  echo "未检测到 python3, 请手动编辑 $JSON: 先删掉 registry-mirrors/insecure-registries 里以 :$PORT 结尾的旧条目, 再填入:" >&2
  echo "  \"registry-mirrors\": [\"http://$VPS_IP:$PORT\"]," >&2
  echo "  \"insecure-registries\": [\"$VPS_IP:$PORT\"]" >&2
  exit 2
fi

echo "重启 Container Manager..."
if command -v synosystemctl >/dev/null 2>&1; then
  synosystemctl restart pkgctl-ContainerManager
else
  echo "请到 DSM 套件中心手动「停止 -> 启动」Container Manager" >&2
fi
echo "验证: docker info | grep -A3 Registry"
