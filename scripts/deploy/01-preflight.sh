#!/usr/bin/env bash
# =====================================================================
# 01 - 部署前檢查（全部為唯讀 API 呼叫，不建立任何資源）
#
# 目的：實際確認設計文件 v3 第 8 節列為「待查證」的服務，在目標 Region
#       （預設台北 ap-east-2）是否可用。
#
# 結果分四種：
#   OK      服務有回應
#   FAIL    必要服務無法使用 → 腳本以非 0 結束
#   WARN    選用服務無法使用（有備案，不影響部署）
#   UNKNOWN 權限不足，無法判斷
# =====================================================================
source "$(dirname "$0")/../env.sh"

PASS=0; FAIL=0; WARN=0; UNKNOWN=0
AWS_OPTS=(--region "$AWS_REGION" --cli-connect-timeout 5 --cli-read-timeout 20)
export AWS_MAX_ATTEMPTS=2

record_fail() {
  # record_fail <required|optional> <label> <error output>
  local level="$1" label="$2" out="$3"
  if grep -qiE 'AccessDenied|UnauthorizedOperation|not authorized' <<<"$out"; then
    warn "$label — 權限不足，無法判斷"; UNKNOWN=$((UNKNOWN + 1))
  elif [[ "$level" == required ]]; then
    echo -e "${C_RED}[FAIL]${C_OFF} $label"; echo "       $(tail -n 1 <<<"$out")"; FAIL=$((FAIL + 1))
  else
    warn "$label — 不可用（選用）"; echo "       $(tail -n 1 <<<"$out")"; WARN=$((WARN + 1))
  fi
}

# check <required|optional> <label> <aws 子指令與參數...>
check() {
  local level="$1" label="$2" out; shift 2
  if out="$(aws "$@" "${AWS_OPTS[@]}" --output json 2>&1)"; then
    ok "$label"; PASS=$((PASS + 1))
  else
    record_fail "$level" "$label" "$out"
  fi
  return 0
}

# ---------------- 0. 本機工具 ----------------
log "檢查本機工具"
for c in aws jq; do command -v "$c" >/dev/null || die "缺少必要工具：$c"; done
for c in kubectl helm docker; do command -v "$c" >/dev/null || warn "尚未安裝 ${c}（部署 EKS 與 build image 時需要）"; done
ok "aws $(aws --version 2>&1 | cut -d' ' -f1 | cut -d/ -f2)"

# ---------------- 1. 身分與 Region ----------------
log "檢查身分與 Region"
ARN="$(aws sts get-caller-identity --query Arn --output text "${AWS_OPTS[@]}" 2>&1)" \
  || die "無法取得身分，請先登入 AWS CLI。若 Region 尚未啟用（opt-in）也會在這裡失敗：$ARN"
log "Caller : $ARN"
log "Region : $AWS_REGION"
[[ "$ARN" == *":root" ]] && die "請不要用 root 身分部署。"

AZ_COUNT="$(aws ec2 describe-availability-zones "${AWS_OPTS[@]}" \
  --query 'length(AvailabilityZones[?State==`available`])' --output text 2>&1)" \
  || die "Region $AWS_REGION 無法使用，請確認已在 Console 啟用（Account → AWS Regions）：$AZ_COUNT"
[[ "$AZ_COUNT" -ge 2 ]] || die "需要至少 2 個 AZ，目前只有 $AZ_COUNT 個"
ok "Region 已啟用，可用 AZ：$AZ_COUNT 個"

# ---------------- 2. 必要服務 ----------------
log "檢查必要服務"
check required "CloudFormation"                  cloudformation describe-account-limits
check required "Transit Gateway"                 ec2 describe-transit-gateways --max-results 5
check required "NAT Gateway"                     ec2 describe-nat-gateways --max-results 5
check required "VPC Flow Logs"                   ec2 describe-flow-logs --max-results 5
check required "S3 gateway endpoint"             ec2 describe-vpc-endpoint-services --service-names "com.amazonaws.$AWS_REGION.s3"
check required "EKS"                             eks list-clusters --max-results 1
check required "Elastic Load Balancing (ALB)"    elbv2 describe-load-balancers --page-size 1
check required "WAFv2 (REGIONAL)"                wafv2 list-web-acls --scope REGIONAL --limit 1
check required "Cognito user pools"              cognito-idp list-user-pools --max-results 1
check required "RDS"                             rds describe-db-instances --max-records 20
check required "ECR"                             ecr describe-repositories --max-results 1
check required "Secrets Manager"                 secretsmanager list-secrets --max-results 1
check required "CloudTrail"                      cloudtrail describe-trails
check required "CloudWatch Logs"                 logs describe-log-groups --limit 1
check required "CloudWatch metrics / dashboards" cloudwatch list-dashboards
check required "SNS"                             sns list-topics
check required "X-Ray"                           xray get-sampling-rules

# ---------------- 3. 選用服務（有備案） ----------------
log "檢查選用服務"
check optional "Amazon Managed Service for Prometheus（Container Insights 的備案）" amp list-workspaces --max-results 1

# ---------------- 4. 功能層級 ----------------
log "檢查 EKS add-on"
# addon_check <required|optional> <addon 名稱> <用途>
addon_check() {
  local level="$1" addon="$2" purpose="$3" out
  if out="$(aws eks describe-addon-versions --addon-name "$addon" "${AWS_OPTS[@]}" \
        --query 'addons[0].addonVersions[0].addonVersion' --output text 2>&1)" \
     && [[ -n "$out" && "$out" != "None" ]]; then
    ok "EKS add-on ${addon}（${purpose}）：$out"; PASS=$((PASS + 1))
  else
    record_fail "$level" "EKS add-on ${addon}（${purpose}）" "${out:-add-on not offered in this region}"
  fi
  return 0
}
addon_check required vpc-cni                         "pod 網路、NetworkPolicy"
addon_check optional amazon-cloudwatch-observability "Container Insights"
addon_check optional adot                            "OpenTelemetry Collector；不可用時改以 manifest 自行部署"

log "檢查 EKS node 可用的 instance type"
NODE_TYPES="${NODE_TYPES:-t3.medium,t3.large,m5.large,m6i.large,m7i.large,m6g.large,m7g.large}"
if OFFERED="$(aws ec2 describe-instance-type-offerings "${AWS_OPTS[@]}" --location-type region \
      --filters "Name=instance-type,Values=$NODE_TYPES" \
      --query 'InstanceTypeOfferings[].InstanceType' --output text 2>&1)" && [[ -n "$OFFERED" ]]; then
  ok "可用的 node instance type：$(tr '\t' ' ' <<<"$OFFERED")"; PASS=$((PASS + 1))
else
  record_fail required "候選 node instance type（${NODE_TYPES}）" "${OFFERED:-none of the candidates are offered}"
fi

log "檢查 RDS PostgreSQL"
if PG_VERSIONS="$(aws rds describe-db-engine-versions --engine postgres "${AWS_OPTS[@]}" \
      --query 'DBEngineVersions[].EngineVersion' --output text 2>&1)" && [[ -n "$PG_VERSIONS" ]]; then
  ok "PostgreSQL 最新可用版本：$(tr '\t' '\n' <<<"$PG_VERSIONS" | sort -V | tail -n 1)"; PASS=$((PASS + 1))
else
  record_fail required "RDS PostgreSQL engine" "${PG_VERSIONS:-postgres engine not offered}"
fi

DB_CLASSES="${DB_CLASSES:-db.t4g.micro db.t4g.small db.t3.micro db.t3.small db.m6g.large db.m6i.large db.m7g.large}"
DB_OFFERED=""
for cls in $DB_CLASSES; do
  n="$(aws rds describe-orderable-db-instance-options --engine postgres --db-instance-class "$cls" \
        "${AWS_OPTS[@]}" --max-items 1 --query 'length(OrderableDBInstanceOptions)' --output text 2>/dev/null | head -n 1 || true)"
  [[ "$n" =~ ^[0-9]+$ && "$n" -gt 0 ]] && DB_OFFERED="$DB_OFFERED $cls"
done
if [[ -n "$DB_OFFERED" ]]; then
  ok "可用的 RDS instance class：$DB_OFFERED"; PASS=$((PASS + 1))
else
  record_fail required "候選 RDS instance class" "none of: $DB_CLASSES"
fi

# ---------------- 5. CloudFormation template 語法 ----------------
log "驗證 CloudFormation templates"
for t in "$CFN_DIR"/*.yaml; do
  [[ -e "$t" ]] || continue
  check required "template ${t##*/}" cloudformation validate-template --template-body "file://$t"
done

# ---------------- 結果 ----------------
echo
log "結果：OK=$PASS  FAIL=$FAIL  WARN=$WARN  UNKNOWN=$UNKNOWN"
[[ "$UNKNOWN" -gt 0 ]] && warn "有 $UNKNOWN 項因權限不足無法判斷，請以權限足夠的身分重跑。"
[[ "$FAIL" -gt 0 ]] && die "有 $FAIL 項必要檢查未通過，請先處理再部署。"
ok "preflight 通過"
