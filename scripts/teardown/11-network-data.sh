#!/usr/bin/env bash
# =====================================================================
# 拆除 11 - Data VPC
#
# 前置：12-transit-gateway 必須已拆除（它引用了這個 stack 的 export）。
# 用法：scripts/teardown/11-network-data.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "Data VPC（${STACK_NETWORK_DATA}）" "${1:-}"
cfn_delete "$STACK_NETWORK_DATA"
