#!/usr/bin/env bash
# =====================================================================
# 85 - 在 Cognito 建立兩個測試使用者
#
#   customer1   屬於 FX_CUSTOMER   可以送出換匯
#   viewer1     屬於 FX_VIEWER     只能查詢（用來示範 403）
#
# 前置：30-identity
# 密碼為隨機產生，存放在本機的 $STATE_DIR/users.env（預設 ~/.lz-poc，權限 600），不會進 repo。
# 可重複執行：每次都會重設密碼。
# =====================================================================
source "$(dirname "$0")/../env.sh"

require_tools openssl
require_stack "$STACK_IDENTITY" "scripts/deploy/30-identity.sh"
POOL="$(stack_output "$STACK_IDENTITY" UserPoolId)"

mkdir -p "$STATE_DIR" && chmod 700 "$STATE_DIR"
OUT="$STATE_DIR/users.env"
: > "$OUT" && chmod 600 "$OUT"

# 符合密碼原則：大寫、小寫、數字、符號，長度 12 以上
gen_password() { echo "Aa1!$(openssl rand -hex 12)"; }

# seed <使用者名稱> <group> <存檔用的變數名稱>
seed() {
  local user="$1" group="$2" var="$3" password
  if ! aws cognito-idp admin-get-user --user-pool-id "$POOL" --username "$user" >/dev/null 2>&1; then
    aws cognito-idp admin-create-user --user-pool-id "$POOL" --username "$user" \
      --message-action SUPPRESS \
      --user-attributes Name=email,Value="${user}@example.com" Name=email_verified,Value=true >/dev/null
  fi
  password="$(gen_password)"
  aws cognito-idp admin-set-user-password --user-pool-id "$POOL" --username "$user" --password "$password" --permanent
  aws cognito-idp admin-add-user-to-group --user-pool-id "$POOL" --username "$user" --group-name "$group"
  printf '%s=%q\n' "$var" "$password" >> "$OUT"
  ok "使用者 ${user}（${group}）"
}

seed customer1 FX_CUSTOMER PW_CUSTOMER1
seed viewer1   FX_VIEWER   PW_VIEWER1
log "密碼已存到 ${OUT}"
