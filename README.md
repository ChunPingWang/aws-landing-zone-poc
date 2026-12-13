# AWS Landing Zone PoC：EKS + 線上換匯 Saga

在 AWS 台北 Region（ap-east-2）建立一個具備南北向／東西向安全與可觀測性的 Landing Zone，
並以「線上換匯」微服務（EKS + Apache Camel Saga）作為跑在上面的 workload。

**重點是 Landing Zone，不是微服務**：微服務只是為了用到 EKS 等容器技術。

> 本 repo 為教材用途，非正式環境參考實作。文件中標註「待查證」的 AWS 服務可用性與法規，引用前請回查原文。

## 架構概觀

```
Internet → WAF → ALB ─┐
                      │  App VPC                         Data VPC（無 IGW、無 NAT）
                      └► EKS（4 個微服務）──► Transit Gateway ──► RDS PostgreSQL

身分驗證：Amazon Cognito（JWT）
可觀測性：CloudTrail、CloudWatch（Logs / Metrics / Dashboard / Alarm）、X-Ray、VPC / TGW Flow Logs
```

完整設計見 [`docs/landing-zone-fx-exchange-v3.md`](docs/landing-zone-fx-exchange-v3.md)。

## 目前進度

| 項目 | 狀態 |
|---|---|
| 設計文件（v3） | ✅ |
| CloudFormation templates | 規劃中 |
| Java 微服務 | 規劃中 |
| 部署／驗證／拆除腳本 | 規劃中 |

## 文件

| 文件 | 說明 |
|---|---|
| [`docs/landing-zone-fx-exchange-v3.md`](docs/landing-zone-fx-exchange-v3.md) | **現行設計**：兩個 VPC + Transit Gateway、安全、可觀測性、驗證項目 |
| [`docs/landing-zone-fx-exchange-v2.md`](docs/landing-zone-fx-exchange-v2.md) | 前一版：單一 VPC 三層 subnet |
| [`docs/fx-inward-saga.md`](docs/fx-inward-saga.md) | v1：外匯匯入的 long-running Saga，進階參考，不在實作範圍 |

## 目錄結構

標示「規劃中」的目錄尚未建立，會隨版本迭代加入。

```
.
├── docs/                    # 設計文件
├── infra/                   # （規劃中）IaC
│   └── cloudformation/      #   編號式 stack：00-bootstrap-iam … 70-observability
├── services/                # （規劃中）Java 微服務，Gradle multi-module
│   ├── common/
│   ├── fx-exchange-service/ #   Saga orchestrator（Apache Camel），唯一對外的服務
│   ├── twd-account-service/ #   臺幣帳戶扣款／回沖
│   ├── fx-position-service/ #   鎖定匯率、外幣頭寸／釋放
│   └── fcy-account-service/ #   外幣帳戶入帳／沖正
├── k8s/                     # （規劃中）manifests：Deployment、Ingress、NetworkPolicy
└── scripts/                 # （規劃中）
    ├── deploy/              #   與 stack 同編號，含 01-preflight
    ├── verify/              #   13 項驗證
    └── teardown/            #   反向順序拆除
```

## 展示重點

- **南北向**：WAF 阻擋惡意請求、ALB 為唯一入口、Cognito JWT 驗證與授權。
- **東西向**：Security Group、Network ACL、Transit Gateway route table、EKS NetworkPolicy。
- **資料層隔離**：RDS 位於沒有 Internet Gateway 的獨立 VPC，只能經 Transit Gateway 從 App VPC 存取。
- **可觀測性**：每一項安全驗證都能在 log 中找到證據；一筆換匯可用 `txId` 串起四個服務的 log 與 trace。
- **Saga**：任一步失敗時依反向順序自動補償。

## 使用方式

部署、驗證、拆除腳本尚未提供。加入後的使用原則：

1. Region（預設 `ap-east-2`）與專案名稱由環境變數提供，不寫死帳號資訊。
2. 先執行 preflight，確認所需服務在 Region 內可用。
3. `scripts/deploy/` 依編號順序執行，`scripts/verify/` 逐項驗證。
4. 練習結束後執行 `scripts/teardown/`。EKS、NAT Gateway、Transit Gateway、RDS、ALB 皆按時計費。

## 參考

- Saga 實作藍本：[saga-camel](https://github.com/ChunPingWang/saga-camel)
- AWS 部署慣例：[rbac-poc-on-aws-tutorial](https://github.com/ChunPingWang/rbac-poc-on-aws-tutorial)
