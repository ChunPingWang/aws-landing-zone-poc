#!/usr/bin/env bash
# =====================================================================
# 11 - 部署 Data VPC（沒有 IGW 與 NAT；NACL 與 Security Group 只放行 App VPC 的 5432）
#
# 前置：10-network-app（需要它的 private-app CIDR 與 Flow Logs role）
#
# 可用環境變數調整：
#   FLOW_LOG_TRAFFIC_TYPE  ALL（預設）、REJECT、ACCEPT
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_stack "$STACK_NETWORK_APP" "scripts/deploy/10-network-app.sh"
cfn_deploy "$STACK_NETWORK_DATA" "$CFN_DIR/11-network-data.yaml" \
  FlowLogTrafficType="${FLOW_LOG_TRAFFIC_TYPE:-ALL}"
