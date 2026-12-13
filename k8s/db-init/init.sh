#!/bin/sh
# =====================================================================
# 以管理者帳號連上 PostgreSQL，替每個微服務建立專屬的 database 與帳號。
# 可重複執行：已存在的帳號只會更新密碼，已存在的 database 會略過。
#
# 連線資訊由環境變數提供（psql 標準變數）：PGHOST、PGPORT、PGUSER、PGPASSWORD、PGSSLMODE
# 每個服務三個變數：<PREFIX>_DB_NAME、<PREFIX>_DB_USERNAME、<PREFIX>_DB_PASSWORD
# =====================================================================
set -eu

for prefix in FX_EXCHANGE TWD_ACCOUNT FX_POSITION FCY_ACCOUNT; do
  eval "db=\${${prefix}_DB_NAME} user=\${${prefix}_DB_USERNAME} pass=\${${prefix}_DB_PASSWORD}"
  echo "==> database ${db}, role ${user}"
  psql -v ON_ERROR_STOP=1 -v db="$db" -v user="$user" -v pass="$pass" -d postgres <<'SQL'
SELECT NOT EXISTS (SELECT FROM pg_roles WHERE rolname = :'user') AS role_missing \gset
\if :role_missing
  CREATE ROLE :"user" LOGIN PASSWORD :'pass';
\else
  ALTER ROLE :"user" LOGIN PASSWORD :'pass';
\endif

-- RDS 的管理者不是 superuser：要先成為該 role 的成員，才能建立由它擁有的 database
GRANT :"user" TO CURRENT_USER;

SELECT format('CREATE DATABASE %I OWNER %I', :'db', :'user')
WHERE NOT EXISTS (SELECT FROM pg_database WHERE datname = :'db') \gexec

-- 帳號隔離：預設任何帳號都能連到任何 database，這裡收回，只留擁有者
REVOKE CONNECT ON DATABASE :"db" FROM PUBLIC;
SQL
done
echo "==> done"
