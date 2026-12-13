# AWS Landing Zone PoC：EKS + 線上換匯 Saga（v2）

> v2 重新定位：**主角是 AWS Landing Zone 的網路與安全設計**，微服務只是為了用到 EKS 等容器技術的載體。
> 範例情境由「外匯匯入」改為「線上換匯（臺幣買外幣）」。
> v1（[`fx-inward-saga.md`](fx-inward-saga.md)）保留作為「long-running、跨日 Saga」的進階參考，不在本 PoC 實作範圍。

## 1. v1 → v2 變更摘要

| 項目 | v1 | v2 |
|---|---|---|
| PoC 重點 | Saga 流程與銀行實務 | Landing Zone 南北向／東西向安全 |
| 情境 | 外匯匯入（8 步、含人工與跨日等待） | 線上換匯（3 步、全同步） |
| Orchestrator | Temporal 或 Step Functions | Apache Camel（參考 `saga-camel` 的 `main` 分支） |
| 服務間通訊 | Outbox → MSK | HTTP 同步；不使用 MSK |
| 帳號結構 | 多帳號（Control Tower） | 單帳號實作；多帳號僅文件說明（見 v1 第 3 節） |
| IaC | 未定 | CloudFormation + bash（參考 `rbac-poc-on-aws-tutorial`） |
| 入口 | 未定 | WAF → public ALB → EKS |

v1 中不再適用於本 PoC 的設計：AML 人工覆核、Nostro 入帳確認、客戶申報、UETR idempotency、央行日報、ALM 事件。

## 2. 範例情境：線上換匯

客戶以臺幣帳戶買外幣，存入自己的外幣帳戶。

| # | Step | 服務 | 補償 |
|---|---|---|---|
| — | 接單、驅動 Saga、記錄 transaction log | fx-exchange-service（orchestrator） | — |
| 1 | 臺幣帳戶扣款 | twd-account-service | 回沖扣款 |
| 2 | 鎖定匯率、扣外幣頭寸 | fx-position-service | 釋放頭寸 |
| 3 | 外幣帳戶入帳 | fcy-account-service | 沖正分錄 |

- 任一步失敗 → orchestrator 依**反向順序**補償已成功的步驟。
- Idempotency key = orchestrator 產生的 `txId`（UUID）；各服務以 `txId` 去重。
- 展示方式：指定某一步失敗（例如外幣帳戶不存在），觀察前面步驟自動回沖，並由 transaction log 查到完整軌跡。
- 與 `saga-camel` 的對應：order → fx-exchange、credit-card → twd-account、inventory → fx-position、logistics → fcy-account。
- 技術棧沿用參考 repo：Java 21、Spring Boot 3.2、Apache Camel 4.x、Gradle。

## 3. 網路設計：單一 VPC、三層 subnet

```
                         Internet
                            │
                      ┌─────▼─────┐
                      │  AWS WAF  │
                      └─────┬─────┘
┌───────────────────────────┼──────────────────────────────── VPC 10.0.0.0/16 ─┐
│  Public subnet（2 AZ）     │                                                  │
│   ┌───────────────────────▼──────┐        ┌──────────────┐                   │
│   │ ALB（internet-facing）        │        │ NAT Gateway  │──► Internet（出）  │
│   └───────────────────────┬──────┘        └──────▲───────┘                   │
│ ──────────────────────────┼──────────────────────┼────────────────────────── │
│  Private-app subnet（2 AZ）│                      │ 0.0.0.0/0 → NAT           │
│   ┌───────────────────────▼──────────────────────┴───────┐                   │
│   │ EKS worker nodes / pods                               │                   │
│   │  fx-exchange ──► twd-account / fx-position / fcy-account                  │
│   └───────────────────────┬──────────────────────────────┘                   │
│ ──────────────────────────┼───────────────────────────────────────────────── │
│  Private-data subnet（2 AZ）│  無任何對外路由（沒有 NAT、沒有 IGW）              │
│   ┌───────────────────────▼──────┐                                           │
│   │ RDS PostgreSQL               │                                           │
│   └──────────────────────────────┘                                           │
└──────────────────────────────────────────────────────────────────────────────┘
```

| 層 | 放什麼 | 路由 | 可被誰存取 |
|---|---|---|---|
| Public | ALB、NAT Gateway。**沒有任何運算資源** | 0.0.0.0/0 → Internet Gateway | Internet（僅 ALB listener） |
| Private-app | EKS worker nodes、所有 pods | 0.0.0.0/0 → NAT（只出不進） | 僅 ALB |
| Private-data | RDS PostgreSQL | 只有 VPC 內部路由 | 僅 Private-app |

設計說明：
- 「public subnet」只代表路由表有通往 Internet Gateway 的路由。放在裡面的只有 ALB 與 NAT 這兩個受管元件，應用程式與資料都不在這層。
- Private-app 與 Private-data 分開的理由：DB 層完全不需要對外連線，把它放在沒有對外路由的 subnet，即使 Security Group 設錯也出不去。
- PoC 簡化：一個 RDS instance，每個服務各自的 database 與帳號（正式環境應為每服務一個 instance）。
- 與原教材差異：原設計為兩個 VPC（App / DB 分 VPC）。v2 先用單一 VPC 三層 subnet；拆成兩個 VPC 經 Transit Gateway 互連可作為後續延伸。

## 4. 安全設計

### 南北向

| 方向 | 控制點 | 作用 |
|---|---|---|
| 進 | AWS WAF（掛在 ALB） | AWS managed rules（SQLi、常見攻擊）、rate limit |
| 進 | ALB + Security Group | 唯一入口；只有 fx-exchange-service 透過 Ingress 對外，其餘三個服務是 ClusterIP |
| 進 | Amazon Cognito | fx-exchange-service 驗證 Cognito 簽發的 JWT，依 group 做授權 |
| 出 | NAT Gateway | Private-app 對外連線（拉 image、呼叫 AWS API） |
| 出 | 無路由 | Private-data 無法對外 |

- JWT 驗證位置：由服務本身驗證（Spring Security resource server）。ALB 直接驗 JWT 的功能細節**待查證**，查證後可改放 ALB。
- HTTPS：需要自有網域與 ACM 憑證。沒有網域時 PoC 以 HTTP 80 展示，文件須明確標示正式環境必須為 HTTPS。

### 東西向

| 控制點 | 規則 |
|---|---|
| Security Group 鏈 | `alb-sg` → `node-sg` → `rds-sg`，每層只接受上一層的 SG 作為來源 |
| Network ACL（Private-data） | 只允許 Private-app CIDR 的 5432；示範 SG（stateful）與 NACL（stateless）的雙層防護 |
| EKS NetworkPolicy | namespace 預設 deny ingress；只有 fx-exchange 可以呼叫三個下游服務，下游服務之間互不可通 |
| DB 帳號隔離 | 每個服務只有自己 database 的帳號 |

- NetworkPolicy 使用 Amazon VPC CNI 內建功能，需在 EKS add-on 設定中啟用。

### 隔離展示（對應 verify 腳本）

| # | 驗證 | 預期結果 |
|---|---|---|
| 1 | 不帶 token 呼叫 API | 401 |
| 2 | 帶有效 token 但 group 無權限 | 403 |
| 3 | 帶有效 token 正常換匯 | 200，Saga 完成 |
| 4 | 請求帶 SQL injection 字串 | WAF 回 403，請求未到達 ALB target |
| 5 | 短時間大量請求 | 超過門檻後 WAF 阻擋 |
| 6 | 從 Internet 直接連 node / RDS | 無 public IP，無法連線 |
| 7 | 從 twd-account pod 直接呼叫 fcy-account | 被 NetworkPolicy 擋下（timeout） |
| 8 | 從 fx-exchange pod 呼叫三個下游服務 | 成功 |
| 9 | 檢查 Private-data 路由表 | 沒有 0.0.0.0/0 路由 |
| 10 | 指定第 3 步失敗的換匯 | 第 1、2 步被補償，transaction log 顯示回滾軌跡 |

## 5. 部署單元

CloudFormation stack 與腳本採相同編號（沿用參考 repo 慣例）。

| Stack | 內容 |
|---|---|
| `00-bootstrap-iam` | 部署用 IAM role（CloudFormation execution role） |
| `10-network` | VPC、三層 subnet、IGW、NAT、路由表、NACL、Security Groups、VPC Flow Logs |
| `20-data` | RDS PostgreSQL（Private-data）、Secrets Manager |
| `30-identity` | Cognito User Pool、groups、app client |
| `40-registry` | ECR repositories |
| `50-eks` | EKS cluster、managed node group、VPC CNI（NetworkPolicy）、AWS Load Balancer Controller |
| `60-edge` | WAF WebACL；以 Ingress annotation 關聯到 ALB |

腳本：

| 目錄 | 內容 |
|---|---|
| `scripts/deploy/` | `00`–`60` 對應各 stack；另含 build / push image、套用 k8s manifests、建立測試使用者 |
| `scripts/verify/` | 第 4 節的 10 項驗證 |
| `scripts/teardown/` | 反向拆除。**必須先刪 Ingress**（ALB 由 Load Balancer Controller 建立，不在 CloudFormation 內），否則 VPC 刪不掉 |

- Region、專案名稱由環境變數提供，不寫死。
- EKS API endpoint：PoC 採 public endpoint 並限制來源 IP，方便從本機執行腳本；正式環境應為 private endpoint。
- 費用：EKS control plane、NAT Gateway、RDS、ALB 皆按時計費，練習結束務必執行 teardown。

## 6. 待查證

- ALB 直接驗證 JWT 的功能範圍與限制
- 台灣 Region 的服務可用性（EKS、WAF、Cognito）；PoC 預設 Region 待定
- 金管會雲端委外規範、境外 Region 資料存放限制（沿用 v1，不影響 PoC 實作）
