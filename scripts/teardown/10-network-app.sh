#!/usr/bin/env bash
# =====================================================================
# 拆除 10 - App VPC（含 NAT Gateway、Security Group、Flow Logs 與共用的 Flow Logs role）
#
# 前置：12-transit-gateway 與 11-network-data 必須已拆除（它們引用了這個 stack 的 export）。
# 用法：scripts/teardown/10-network-app.sh [--yes]
# =====================================================================
source "$(dirname "$0")/../env.sh"

confirm_destroy "App VPC（${STACK_NETWORK_APP}）" "${1:-}"
cfn_delete "$STACK_NETWORK_APP"
