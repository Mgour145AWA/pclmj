#!/usr/bin/env bash
# ============================================================
# EasyTier 中继节点一键部署脚本 (Linux VPS)
# 用途：在你的 VPS 上跑一个 EasyTier 中继，让 PCL「联机」的
#       所有玩家（填同一个自定义节点）组成虚拟局域网。
#
# 用法：
#   chmod +x easytier-relay-setup.sh
#   sudo ./easytier-relay-setup.sh
#
# 部署后，在 PCL 联机 -> 设置 -> 自定义节点 填写：
#   tcp://你的VPS公网IP:11010
# ============================================================

set -euo pipefail

# 与 PCL 的 ServerConfig.json 中 EasyTierVersion 对应的版本保持一致
ET_VERSION="2.6.4"
LISTEN_PORT="11010"
INSTALL_DIR="/opt/easytier"
BIN_DIR="/usr/local/bin"

echo "==> 检测 CPU 架构"
ARCH=$(uname -m)
case "$ARCH" in
  x86_64 | amd64)  ET_ARCH="x86_64" ;;
  aarch64 | arm64) ET_ARCH="arm64"  ;;
  armv7l)          ET_ARCH="armv7"  ;;
  *) echo "不支持的架构: $ARCH" >&2; exit 1 ;;
esac
echo "    架构: $ET_ARCH"

BASE_URL="https://github.com/EasyTier/EasyTier/releases/download/v${ET_VERSION}/easytier-linux-${ET_ARCH}-v${ET_VERSION}.zip"
ZIP=""

echo "==> 下载 EasyTier v${ET_VERSION} (linux-${ET_ARCH})"
TMP=$(mktemp -d)
ZIP="$TMP/et.zip"

download() {
  local url="$1"
  echo "    尝试: $url"
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL "$url" -o "$ZIP"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$ZIP" "$url"
  else
    echo "需要 curl 或 wget" >&2; exit 1
  fi
}

if ! download "$BASE_URL"; then
  echo "    主源失败，尝试镜像 ghproxy.net"
  if ! download "https://ghproxy.net/${BASE_URL}"; then
    echo "下载失败，请手动下载后重试" >&2
    rm -rf "$TMP"
    exit 1
  fi
fi

echo "==> 解压并安装到 ${INSTALL_DIR}"
sudo mkdir -p "$INSTALL_DIR"
sudo apt-get install -y unzip >/dev/null 2>&1 || true
( cd "$TMP" && unzip -o "$ZIP" >/dev/null )
sudo cp "$TMP"/easytier-core "$INSTALL_DIR"/ 2>/dev/null || sudo cp "$TMP"/*/easytier-core "$INSTALL_DIR"/ 2>/dev/null
sudo chmod +x "$INSTALL_DIR"/easytier-core
sudo ln -sf "$INSTALL_DIR"/easytier-core "$BIN_DIR"/easytier-core
rm -rf "$TMP"

echo "==> 创建 systemd 服务（中继模式，监听 TCP+UDP ${LISTEN_PORT}）"
SERVICE='/etc/systemd/system/easytier-relay.service'
sudo tee "$SERVICE" >/dev/null <<EOF
[Unit]
Description=EasyTier Relay Node
After=network.target

[Service]
Type=simple
ExecStart=${INSTALL_DIR}/easytier-core --listeners tcp://0.0.0.0:${LISTEN_PORT} --listeners udp://0.0.0.0:${LISTEN_PORT}
Restart=always
RestartSec=3
User=root

[Install]
WantedBy=multi-user.target
EOF

echo "==> 放行防火墙端口 ${LISTEN_PORT}"
if command -v ufw >/dev/null 2>&1; then
  sudo ufw allow "${LISTEN_PORT}/tcp" >/dev/null 2>&1 || true
  sudo ufw allow "${LISTEN_PORT}/udp" >/dev/null 2>&1 || true
fi
if command -v firewall-cmd >/dev/null 2>&1; then
  sudo firewall-cmd --permanent --add-port=${LISTEN_PORT}/tcp >/dev/null 2>&1 || true
  sudo firewall-cmd --permanent --add-port=${LISTEN_PORT}/udp >/dev/null 2>&1 || true
  sudo firewall-cmd --reload >/dev/null 2>&1 || true
fi

echo "==> 启动并设置开机自启"
sudo systemctl daemon-reload
sudo systemctl enable --now easytier-relay.service

echo "==> 状态检查"
sleep 2
sudo systemctl status easytier-relay.service --no-pager || true
echo
echo "部署完成！"
echo "在 PCL 联机 -> 设置 -> 自定义节点 填写："
echo "    tcp://你的VPS公网IP:${LISTEN_PORT}"
echo "（所有玩家填同一个；房主建房间发邀请码，其他人加入即可组成虚拟局域网）"
