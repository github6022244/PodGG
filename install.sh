#!/bin/bash
# install.sh - PodGG 一键安装脚本
# 同仓库: podgg.sh
set -euo pipefail

SCRIPT_NAME="podgg.sh"
RAW_BASE_URL="https://gitee.com/6022463/PodGG/raw/master"
SCRIPT_URL="${RAW_BASE_URL}/${SCRIPT_NAME}"
TARGET="/usr/local/bin/podgg"
TMP_FILE=$(mktemp) || { echo "❌ 无法创建临时文件"; exit 1; }

cleanup() {
    rm -f "$TMP_FILE" 2>/dev/null || true
}
trap cleanup EXIT

echo "正在安装 podgg 工具..."

if curl -fsSL \
    -H 'Cache-Control: no-cache' \
    -H 'Pragma: no-cache' \
    "${SCRIPT_URL}?t=$(date +%s)" \
    -o "$TMP_FILE"; then

    # 非空 + 首行是 shebang（防止 HTML 错误页覆盖好脚本）
    FIRST_LINE=$(head -n1 "$TMP_FILE" 2>/dev/null || true)
    if [ ! -s "$TMP_FILE" ] || [ "${FIRST_LINE#\#!}" = "$FIRST_LINE" ]; then
        echo "❌ 下载内容异常（空文件或非脚本），安装中止"
        exit 1
    fi

    if ! sudo install -m 755 "$TMP_FILE" "$TARGET"; then
        echo "❌ 写入 $TARGET 失败（sudo 权限或磁盘问题）"
        exit 1
    fi

    echo "✅ 安装成功！可直接使用 podgg 命令"
    echo "   路径: $TARGET"
else
    echo "❌ 安装失败，请检查网络或仓库地址是否正确"
    exit 1
fi
