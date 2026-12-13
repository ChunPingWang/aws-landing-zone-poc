#!/usr/bin/env bash
# =====================================================================
# 50 - 部署 EKS cluster 與 node group，並安裝 AWS Load Balancer Controller
#
# 前置：10-network-app
# 需要：kubectl、helm
#
# 可用環境變數調整：
#   EKS_API_CIDR          允許連到 Kubernetes API 的來源，預設為本機目前的對外 IP/32
#   EKS_ADMIN_ARN         取得 cluster 管理權限的 IAM role 或 user，預設為目前登入的身分
#   EKS_VERSION           Kubernetes 版本，預設留空（使用 EKS 的預設版本）
#   NODE_INSTANCE_TYPE    預設 t3.medium（可用的規格見 01-preflight 的輸出）
#   NODE_AMI_TYPE         預設 AL2023_x86_64_STANDARD；Graviton 請用 AL2023_ARM_64_STANDARD
#   LBC_CHART_VERSION     AWS Load Balancer Controller 的 Helm chart 版本，預設最新
#
# 副作用：會把這個 cluster 寫入 ~/.kube/config，並切換為目前的 context。
# 費用：EKS control plane 與 EC2 node 建立後即按時計費。
# 時間：約 15–20 分鐘。
# 對外 IP 變動後 kubectl 會連不上，重跑本腳本即可更新允許的來源。
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_tools kubectl helm curl
require_stack "$STACK_NETWORK_APP" "scripts/deploy/10-network-app.sh"

# ---- 允許連到 API endpoint 的來源 ----
API_CIDR="${EKS_API_CIDR:-}"
if [[ -z "$API_CIDR" ]]; then
  MY_IP="$(curl -fsS --max-time 10 https://checkip.amazonaws.com | tr -d '[:space:]')" \
    || die "無法偵測對外 IP，請用 EKS_API_CIDR 指定（例如 203.0.113.10/32）"
  API_CIDR="${MY_IP}/32"
fi
log "Kubernetes API 只開放給：${API_CIDR}"

# ---- 取得 cluster 管理權限的身分 ----
# 以 role 登入時，STS 回傳的是 assumed-role ARN，要換成 IAM role 本身的 ARN
# （SSO 的 role 帶有路徑，所以用 get-role 查，不自行組字串）
ADMIN_ARN="${EKS_ADMIN_ARN:-}"
if [[ -z "$ADMIN_ARN" ]]; then
  CALLER_ARN="$(aws sts get-caller-identity --query Arn --output text)"
  if [[ "$CALLER_ARN" == *":assumed-role/"* ]]; then
    ROLE_NAME="$(cut -d/ -f2 <<<"$CALLER_ARN")"
    ADMIN_ARN="$(aws iam get-role --role-name "$ROLE_NAME" --query Role.Arn --output text)"
  else
    ADMIN_ARN="$CALLER_ARN"
  fi
fi
log "Cluster 管理者：${ADMIN_ARN}"

warn "EKS control plane 與 node 建立後即開始計費；練習結束請執行 scripts/teardown/"
PARAMS=(ApiAccessCidr="$API_CIDR" AdminPrincipalArn="$ADMIN_ARN"
        NodeInstanceType="${NODE_INSTANCE_TYPE:-t3.medium}"
        NodeAmiType="${NODE_AMI_TYPE:-AL2023_x86_64_STANDARD}")
[[ -n "${EKS_VERSION:-}" ]] && PARAMS+=(KubernetesVersion="$EKS_VERSION")
cfn_deploy "$STACK_EKS" "$CFN_DIR/50-eks.yaml" "${PARAMS[@]}"

# ---- kubeconfig ----
use_cluster
kubectl --context "$EKS_CLUSTER" get nodes

# ---- AWS Load Balancer Controller ----
# 它會監看 Ingress，並在 public subnet 建立對應的 ALB
log "安裝 AWS Load Balancer Controller"
VPC_ID="$(stack_output "$STACK_NETWORK_APP" VpcId)"
LBC_ROLE_ARN="$(stack_output "$STACK_EKS" LbcRoleArn)"
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update eks >/dev/null
VERSION_ARGS=()
[[ -n "${LBC_CHART_VERSION:-}" ]] && VERSION_ARGS=(--version "$LBC_CHART_VERSION")
helm --kube-context "$EKS_CLUSTER" upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName="$EKS_CLUSTER" \
  --set region="$AWS_REGION" \
  --set vpcId="$VPC_ID" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set "serviceAccount.annotations.eks\.amazonaws\.com/role-arn=${LBC_ROLE_ARN}" \
  ${VERSION_ARGS[@]+"${VERSION_ARGS[@]}"} \
  --wait --timeout 5m
ok "AWS Load Balancer Controller 就緒"
