#!/usr/bin/env bash
# =====================================================================
# 10 - 部署 App VPC（public / private-app / tgw subnet、NAT、Security Group、Flow Logs）
#
# 可用環境變數調整：
#   NAT_GATEWAY_COUNT      1（預設，省費用）或 2（每個 AZ 一個）
#   INGRESS_CIDR           允許連到 ALB 的來源，預設 0.0.0.0/0
#   FLOW_LOG_TRAFFIC_TYPE  ALL（預設）、REJECT、ACCEPT
#
# 費用：NAT Gateway 建立後即按時計費。
# =====================================================================
source "$(dirname "$0")/../env.sh"

warn "NAT Gateway 建立後即開始計費；練習結束請執行 scripts/teardown/"
cfn_deploy "$STACK_NETWORK_APP" "$CFN_DIR/10-network-app.yaml" \
  NatGatewayCount="${NAT_GATEWAY_COUNT:-1}" \
  IngressCidr="${INGRESS_CIDR:-0.0.0.0/0}" \
  FlowLogTrafficType="${FLOW_LOG_TRAFFIC_TYPE:-ALL}"
