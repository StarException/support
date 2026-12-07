#!/usr/bin/env bash
set -euo pipefail

# RemoRelay Linux / 树莓派 / Armbian / N1 一键安装脚本
# 默认使用阿里云 OSS 已备案域名 HTTPS 直连地址（也可通过环境变量覆盖）：
#   REMORELAY_DOWNLOAD_BASE="https://mirror.example.com/remostation" bash install-linux.sh

DOWNLOAD_BASE="${REMORELAY_DOWNLOAD_BASE:-https://dl.cyy1688.cn/remostation}"
BIN_PATH="/usr/local/bin/remorelay"
CONFIG_DIR="/var/lib/remorelay"
SERVICE_PATH="/etc/systemd/system/remorelay.service"
PORT="${REMORELAY_PORT:-49295}"
UI_PORT="${REMORELAY_UI_PORT:-49296}"

if [[ "${EUID:-$(id -u)}" -ne 0 ]]; then
  echo "请使用 root 权限或 sudo 运行此脚本："
  echo "  curl -fsSL ... | sudo bash"
  exit 1
fi

ARCH_RAW="$(uname -m)"
case "$ARCH_RAW" in
  x86_64|amd64)
    BIN_NAME="remorelay-linux-amd64"
    ;;
  aarch64|arm64)
    BIN_NAME="remorelay-linux-arm64"
    ;;
  armv7l|armv7|armhf)
    BIN_NAME="remorelay-linux-armv7"
    ;;
  *)
    echo "暂不支持的 CPU 架构：$ARCH_RAW"
    exit 1
    ;;
esac

DOWNLOAD_URL="${DOWNLOAD_BASE%/}/${BIN_NAME}"
TMP_BIN="$(mktemp /tmp/remorelay.XXXXXX)"
trap 'rm -f "$TMP_BIN"' EXIT

echo "==> 检测到架构 $ARCH_RAW，正在下载 $BIN_NAME..."
if command -v curl >/dev/null 2>&1; then
  curl -fL --retry 3 --connect-timeout 15 -o "$TMP_BIN" "$DOWNLOAD_URL"
elif command -v wget >/dev/null 2>&1; then
  wget -O "$TMP_BIN" "$DOWNLOAD_URL"
else
  echo "缺少 curl 或 wget，无法下载安装包。"
  exit 1
fi

chmod +x "$TMP_BIN"
mkdir -p "$CONFIG_DIR"

if systemctl is-active --quiet remorelay 2>/dev/null; then
  systemctl stop remorelay
fi

mv "$TMP_BIN" "$BIN_PATH"
chmod 755 "$BIN_PATH"

ENV_LINES="Environment=REMORELAY_PLATFORM=linux"
if [[ -n "${REMORELAY_LICENSE:-}" ]]; then
  ENV_LINES="${ENV_LINES}\nEnvironment=REMORELAY_LICENSE=${REMORELAY_LICENSE}"
fi
if [[ -n "${REMORELAY_NAME:-}" ]]; then
  ENV_LINES="${ENV_LINES}\nEnvironment=REMORELAY_NAME=${REMORELAY_NAME}"
fi

cat > "$SERVICE_PATH" <<EOF
[Unit]
Description=RemoRelay PS5 Home Base Station
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
$(printf '%b' "$ENV_LINES")
ExecStart=${BIN_PATH} --headless --lan-ui --port ${PORT} --ui-addr 0.0.0.0:${UI_PORT} --config-dir ${CONFIG_DIR}
Restart=always
RestartSec=5
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

# 若系统启用了防火墙，自动放行中转 UDP 端口与局域网看板 TCP 端口
if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
  ufw allow "${PORT}/udp" >/dev/null || true
  ufw allow from 192.168.0.0/16 to any port "${UI_PORT}" proto tcp >/dev/null || true
  ufw allow from 10.0.0.0/8 to any port "${UI_PORT}" proto tcp >/dev/null || true
  ufw allow from 172.16.0.0/12 to any port "${UI_PORT}" proto tcp >/dev/null || true
elif command -v firewall-cmd >/dev/null 2>&1 && systemctl is-active --quiet firewalld 2>/dev/null; then
  firewall-cmd --permanent --add-port="${PORT}/udp" >/dev/null || true
  firewall-cmd --permanent --add-port="${UI_PORT}/tcp" >/dev/null || true
  firewall-cmd --reload >/dev/null || true
fi

systemctl daemon-reload
systemctl enable remorelay
systemctl restart remorelay

LAN_IP="$(ip route get 223.5.5.5 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}' || true)"
if [[ -z "$LAN_IP" ]]; then
  LAN_IP="$(hostname -I 2>/dev/null | awk '{print $1}' || echo '127.0.0.1')"
fi

echo ""
echo "=========================================="
echo "RemoRelay 家庭直连基站已启动并设好开机自启！"
echo "局域网管理看板与扫码激活页："
echo "  http://${LAN_IP}:${UI_PORT}/"
echo ""
echo "查看终端配对二维码与运行日志："
echo "  journalctl -u remorelay -n 50 --no-pager"
echo "=========================================="
