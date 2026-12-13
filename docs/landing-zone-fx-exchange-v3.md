# AWS Landing Zone PoC：EKS + 線上換匯 Saga（v3）

> 主角是 **AWS Landing Zone 的網路、安全與可觀測性**；微服務只是為了用到 EKS 等容器技術的載體。
> 部署 Region：**台北（ap-east-2）**。
> 本文件為完整版，取代 [v2](landing-zone-fx-exchange-v2.md)。[v1](fx-inward-saga.md)（外匯匯入）保留作為 long-running Saga 的進階參考，不在實作範圍。

## 1. v2 → v3 變更摘要

| 項目 | v2 | v3 |
|---|---|---|
| Region | 未定 | 台北 ap-east-2 |
| VPC | 單一 VPC、三層 subnet | **App VPC + Data VPC**，經 **Transit Gateway** 互連 |
| 資料層隔離 | 沒有對外路由的 subnet | 整個 Data VPC 沒有 Internet Gateway、沒有 NAT |
| 可觀測性 | 僅 VPC Flow Logs | 平台層（CloudTrail、Flow Logs、WAF / ALB / EKS / RDS logs）+ 微服務層（logs、traces、metrics、dashboard、alarm） |
| 部署前檢查 | 無 | preflight 腳本實際檢查 ap-east-2 的服務可用性 |

未變更：範例情境（線上換匯）、Apache Camel orchestrator、WAF → public ALB → EKS、Cognito、單帳號、CloudFormation + bash。

## 2. 範例情境：線上換匯

客戶以臺幣帳戶買外幣，存入自己的外幣帳戶。

| # | Step | 服務 | 補償 |
|---|---|---|---|
| — | 接單、驅動 Saga、記錄 transaction log | fx-exchange-service（orchestrator） | — |
| 1 | 臺幣帳戶扣款 | twd-account-service | 回沖扣款 |
| 2 | 鎖定匯率、扣外幣頭寸 | fx-position-service | 釋放頭寸 |
| 3 | 外幣帳戶入帳 | fcy-account-service | 沖正分錄 |

- 任一步失敗 → orchestrator 依**反向順序**補償已成功的步驟。
- Idempotency key = orchestrator 產生的 `txId`（UUID）；各服務以 `txId` 去重。`txId` 同時是 log 與 trace 的關聯鍵。
- 參考實作：`saga-camel` 的 `main` 分支（HTTP 同步）。對應：order → fx-exchange、credit-card → twd-account、inventory → fx-position、logistics → fcy-account。
- 技術棧：Java 21、Spring Boot 3.2、Apache Camel 4.x、Gradle。

## 3. 網路設計：兩個 VPC + Transit Gateway

```
                    Internet
                       │
                 ┌─────▼─────┐
                 │  AWS WAF  │
                 └─────┬─────┘
┌──────────────────────┼───────────────┐            ┌────────────────────────────────┐
│ App VPC 10.0.0.0/16  │               │            │ Data VPC 10.1.0.0/16           │
│                      │               │            │  沒有 IGW、沒有 NAT             │
│  public subnet       │               │            │                                │
│   ALB ◄──────────────┘   NAT ──► 出  │            │  private-data subnet           │
│    │                      ▲          │            │   RDS PostgreSQL               │
│  private-app subnet       │          │            │        ▲                       │
│   EKS nodes / pods ───────┘          │            │        │                       │
│    │                                 │            │        │                       │
│  tgw subnet                          │            │  tgw subnet                    │
│   TGW attachment ────────────────────┼──► TGW ◄───┼── TGW attachment               │
└──────────────────────────────────────┘     ▲      └────────────────────────────────┘
                                             │
                          （僅文件說明）地端經 Direct Connect 接入
                          （延伸）第三個 VPC 模擬地端
```

### Subnet 與路由（各 2 AZ）

| VPC | Subnet | 放什麼 | 路由 |
|---|---|---|---|
| App | public | ALB、NAT Gateway。**沒有運算資源** | 0.0.0.0/0 → IGW |
| App | private-app | EKS worker nodes、所有 pods | 0.0.0.0/0 → NAT；10.1.0.0/16 → TGW |
| App | tgw | TGW attachment ENI | 僅 VPC 內部 |
| Data | private-data | RDS PostgreSQL | 10.0.0.0/16 → TGW；**沒有 0.0.0.0/0** |
| Data | tgw | TGW attachment ENI | 僅 VPC 內部 |

### Transit Gateway

- 關閉預設 route table 的自動 association 與 propagation，改用**每個 attachment 各自的 route table + 靜態路由**，所有可達路徑都是明確宣告的。
- `tgw-rt-app`（App attachment 使用）：10.1.0.0/16 → Data attachment。
- `tgw-rt-data`（Data attachment 使用）：10.0.0.0/16 → App attachment。
- TGW 只控制到網段層級；「只開放 5432」由 Security Group 與 NACL 負責。
- 只有兩個 VPC 時 VPC peering 更便宜。選 TGW 是因為它是 hub：之後接地端（Direct Connect）或第三個 VPC 只要新增 attachment 與 route table，不必重拉連線。延伸練習：加入模擬地端的 VPC，展示「地端能到 App、到不了 Data」。

### PoC 簡化

- 一個 RDS instance，每個服務各自的 database 與帳號（正式環境應為每服務一個 instance）。
- EKS API endpoint 採 public 並限制來源 IP，方便從本機執行腳本（正式環境應為 private endpoint）。
- 沒有自有網域時以 HTTP 80 展示；正式環境必須為 HTTPS（ACM 憑證）。

## 4. 安全設計

### 南北向

| 方向 | 控制點 | 作用 |
|---|---|---|
| 進 | AWS WAF（掛在 ALB） | AWS managed rules（SQLi、常見攻擊）、rate limit |
| 進 | ALB + Security Group | 唯一入口；只有 fx-exchange-service 透過 Ingress 對外，其餘三個服務是 ClusterIP |
| 進 | Amazon Cognito | fx-exchange-service 驗證 Cognito 簽發的 JWT（Spring Security resource server），依 group 授權 |
| 出 | NAT Gateway | 僅 App VPC 的 private-app 可對外 |
| 出 | 無 | Data VPC 無任何對外路徑 |

### 東西向

| 控制點 | 規則 |
|---|---|
| Security Group | `alb-sg` → `node-sg`（同 VPC，以 SG 為來源）；`rds-sg` 以 App VPC private-app 的 CIDR 為來源，只開 5432 |
| Network ACL（private-data） | 只允許 private-app CIDR 的 5432；示範 SG（stateful）與 NACL（stateless）雙層防護 |
| TGW route table | 只宣告 App ↔ Data 的路由 |
| EKS NetworkPolicy | namespace 預設 deny ingress；只有 fx-exchange 可以呼叫三個下游服務，下游之間互不可通 |
| DB 帳號隔離 | 每個服務只有自己 database 的帳號 |

- `rds-sg` 用 CIDR 而非 SG 作為來源：跨 TGW 引用 Security Group 在 ap-east-2 是否可用**待查證**。
- NetworkPolicy 使用 Amazon VPC CNI 內建功能，需在 add-on 設定中啟用。

## 5. 可觀測性

### 平台層

| 來源 | 送到 | 展示什麼 |
|---|---|---|
| CloudTrail（管理事件） | S3 + CloudWatch Logs | 誰在什麼時候改了 Security Group、TGW 路由 |
| VPC Flow Logs（兩個 VPC） | CloudWatch Logs | 被擋下的連線出現 REJECT 紀錄 |
| TGW Flow Logs | CloudWatch Logs | 跨 VPC 流量 |
| WAF logs | CloudWatch Logs | 被阻擋的請求與命中的規則 |
| ALB access logs | S3 | 入口流量與狀態碼 |
| EKS control plane logs（api、audit、authenticator） | CloudWatch Logs | 誰對 cluster 做了什麼 |
| RDS PostgreSQL logs | CloudWatch Logs | 慢查詢、連線 |

- CloudTrail 在最早的 stack 建立，後續所有部署動作都會被記錄。
- GuardDuty、Security Hub 本版不納入。

### 微服務層

| 類型 | 做法 | 展示什麼 |
|---|---|---|
| Logs | Fluent Bit → CloudWatch Logs；JSON 格式，帶 `txId` 與 trace id | 用一個 `txId` 查出四個服務的 log |
| Traces | OpenTelemetry → AWS X-Ray | 一筆換匯的完整呼叫鏈，含補償 |
| Metrics | Micrometer → CloudWatch | Saga 成功數、補償數、各步驟延遲 |
| Dashboard | CloudWatch Dashboard | Saga 指標、ALB 5xx、WAF 阻擋數並列 |
| Alarm | CloudWatch Alarm → SNS | 補償次數異常時通知 |

- 工具以 CloudWatch + X-Ray 為主。
- node / pod 層指標首選 Container Insights，其在 ap-east-2 的可用性**待查證**；備案為 Amazon Managed Service for Prometheus。
- `saga-camel` 已有 `TracingConfig`、`SagaMetrics`，沿用後改接 AWS。

## 6. 驗證項目（對應 verify 腳本）

每一項都同時驗證「行為」與「留下的證據」。

| # | 驗證 | 預期結果 | 證據來源 |
|---|---|---|---|
| 1 | 不帶 token 呼叫 API | 401 | ALB access log |
| 2 | 帶有效 token 但 group 無權限 | 403 | 服務 log |
| 3 | 帶有效 token 正常換匯 | 200，Saga 完成 | X-Ray trace、`txId` log |
| 4 | 請求帶 SQL injection 字串 | WAF 回 403，未到達後端 | WAF log |
| 5 | 短時間大量請求 | 超過門檻後 WAF 阻擋 | WAF log、dashboard |
| 6 | 從 Internet 直接連 node / RDS | 無 public IP，無法連線 | — |
| 7 | 從 twd-account pod 直接呼叫 fcy-account | 被 NetworkPolicy 擋下 | — |
| 8 | 從 fx-exchange pod 呼叫三個下游服務 | 成功 | X-Ray trace |
| 9 | 從 pod 連 RDS 的 5432 以外 port | 被拒 | VPC Flow Logs（REJECT） |
| 10 | 檢查 Data VPC | 沒有 IGW、沒有 0.0.0.0/0 路由 | 路由表 |
| 11 | 檢查 TGW route table | 只有 App ↔ Data 兩條靜態路由 | TGW route table、TGW Flow Logs |
| 12 | 指定第 3 步失敗的換匯 | 第 1、2 步被補償 | transaction log、X-Ray trace、補償數 metric |
| 13 | 修改一條 Security Group 規則再改回 | — | CloudTrail 查得到操作者與時間 |

## 7. 部署單元

CloudFormation stack 與腳本採相同編號（沿用 `rbac-poc-on-aws-tutorial` 慣例）。

| Stack | 內容 |
|---|---|
| `00-bootstrap-iam` | 部署用 IAM role（CloudFormation execution role） |
| `05-audit` | CloudTrail、log 用 S3 bucket |
| `10-network-app` | App VPC、subnets、IGW、NAT、路由表、Security Groups、VPC Flow Logs |
| `11-network-data` | Data VPC、subnets、路由表、NACL、Security Group、VPC Flow Logs |
| `12-transit-gateway` | TGW、兩個 attachment、route tables、VPC 端指向 TGW 的路由、TGW Flow Logs |
| `20-data` | RDS PostgreSQL、Secrets Manager |
| `30-identity` | Cognito User Pool、groups、app client |
| `40-registry` | ECR repositories |
| `50-eks` | EKS cluster、managed node group、control plane logging、VPC CNI（NetworkPolicy）、AWS Load Balancer Controller |
| `60-edge` | WAF WebACL 與 logging；以 Ingress annotation 關聯到 ALB |
| `70-observability` | Fluent Bit、OpenTelemetry Collector、CloudWatch Dashboard、Alarm、SNS |

| 腳本目錄 | 內容 |
|---|---|
| `scripts/deploy/` | `01-preflight` + 對應各 stack 的腳本；另含 build / push image、套用 k8s manifests、建立測試使用者 |
| `scripts/verify/` | 第 6 節的 13 項驗證 |
| `scripts/teardown/` | 反向拆除 |

- **preflight**：在 ap-east-2 實際檢查第 8 節列為待查證的服務與功能，任何一項不可用就停止並提示備案。
- **teardown 順序**：必須先刪 Ingress（ALB 由 Load Balancer Controller 建立，不在 CloudFormation 內），再刪 TGW attachment，最後刪 VPC；log 用 S3 bucket 需先清空。
- Region、專案名稱由環境變數提供，預設 `ap-east-2`，不寫死帳號資訊。
- 費用：EKS control plane、NAT Gateway、TGW attachment、RDS、ALB 皆按時計費，練習結束務必執行 teardown。

## 8. ap-east-2 服務可用性

查證日期 2026-12-13，來源為 AWS General Reference 的 service endpoint 表。有 endpoint 只代表服務存在，不保證每個功能都可用。

| 狀態 | 服務 |
|---|---|
| 已確認有 endpoint | EKS、ELB（含 ALB）、ECR、EC2、WAFv2、Cognito user pools、RDS、CloudWatch metrics、CloudWatch Logs、CloudTrail（管理事件）、X-Ray、Amazon Managed Service for Prometheus、Athena、GuardDuty、Security Hub、Network Firewall |
| 待查證 | Transit Gateway、NAT Gateway、VPC / TGW Flow Logs、CloudFormation、Secrets Manager、Container Insights、Application Signals、Amazon Managed Grafana、AWS Config、CloudTrail data events |
| 待查證（功能層級） | RDS PostgreSQL 可用版本與 instance type、EKS 可用的 node instance type 與 add-on 版本、WAF 關聯 ALB、跨 TGW 引用 Security Group、ALB 直接驗證 JWT |

法規面（金管會雲端委外規範、資料落地）沿用 v1 的待查證項目，不影響 PoC 實作。
