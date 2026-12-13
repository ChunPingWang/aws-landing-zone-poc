# AWS Landing Zone PoC：EKS + 線上換匯 Saga

在 AWS 台北 Region（ap-east-2）建立一個具備南北向／東西向安全與可觀測性的 Landing Zone，
並以「線上換匯」微服務（EKS + Apache Camel Saga）作為跑在上面的 workload。

**重點是 Landing Zone，不是微服務**：微服務只是為了用到 EKS 等容器技術。

> 本 repo 為教材用途，非正式環境參考實作。文件中標註「待查證」的 AWS 服務可用性與法規，引用前請回查原文。

## 架構圖

同一個架構畫成兩張圖。圖 1 只講「需要哪些角色」，不提任何雲端產品；圖 2 把每個角色換成對應的 AWS 服務。
**兩張圖的位置、編號（①–⑭）與區域代號（A–F）完全相同**，可以上下對照著看。

### 圖 1：概念架構（不含 AWS 服務）

![概念架構](docs/images/architecture-concept.png)

### 圖 2：AWS 架構

![AWS 架構](docs/images/architecture-aws.png)

### 怎麼讀這兩張圖

跟著一筆「換匯」請求，由左往右走一遍：

1. 使用者先向 **① 身分驗證服務** 登入，拿到一張通行證（token）。
2. 帶著通行證送出換匯請求。請求先經過 **② 防火牆**，惡意內容（例如 SQL injection）在這裡就被擋下。
3. 請求通過 **③ 網際網路閘道** 進入雲端的私有網路，抵達 **④ 負載平衡器**。這是整個系統唯一的入口。
4. 負載平衡器把請求交給 **⑥ 容器平台** 裡的 `fx-exchange`。它檢查通行證，然後依序呼叫三個服務：扣臺幣、扣外幣頭寸、存入外幣。
   任何一步失敗，它會反向把已完成的步驟沖回（這就是 Saga）。
5. 各服務要讀寫資料時，經過 **⑦ 網路交換中心** 連到另一個網路裡的 **⑧ 資料庫**。
6. 過程中每個元件都留下紀錄，集中到下方的 **⑨–⑫ 監控與稽核**。

另外有一條不屬於換匯請求的路徑：容器平台啟動服務前，要先到 **⑭ 映像檔倉庫** 下載打包好的程式（image）。
這條連線由內部區主動發起，經 **⑤ 出口閘道** 與 **③ 網際網路閘道** 出去，也就是圖中左下的虛線。

### 元件對照表

| 編號 | 圖 1：角色 | 圖 2：AWS 服務 | 白話說明 |
|:---:|---|---|---|
| ① | 身分驗證服務 | Amazon Cognito | 管理帳號與登入，發放通行證（JWT）。服務只認通行證，不自己管密碼。 |
| ② | 網頁應用程式防火牆 | AWS WAF | 檢查每個請求的內容，擋掉已知的攻擊手法與過於頻繁的請求。 |
| ③ | 網際網路閘道 | Internet Gateway | 私有網路通往網際網路的大門。沒有它，網路就完全與外界隔絕。 |
| ④ | 負載平衡器 | Application Load Balancer | 對外的唯一入口，把請求分送給後面的服務。 |
| ⑤ | 出口閘道 | NAT Gateway | 讓內部的服務可以主動連出去（例如下載程式映像檔），但外面無法主動連進來。 |
| ⑥ | 容器平台 | Amazon EKS | 執行並管理 4 個微服務的 Kubernetes 平台。 |
| ⑦ | 網路交換中心 | AWS Transit Gateway | 把多個獨立網路接在一起的中樞，並決定誰可以通到誰。 |
| ⑧ | 資料庫 | Amazon RDS for PostgreSQL | 由 AWS 代管的資料庫。每個微服務只能存取自己的資料庫。 |
| ⑨ | 操作稽核紀錄 | AWS CloudTrail | 記錄「誰、在什麼時候、對雲端資源做了什麼」。 |
| ⑩ | 日誌、指標與告警 | Amazon CloudWatch | 收集日誌與數據、畫成儀表板，異常時發出通知。 |
| ⑪ | 請求追蹤 | AWS X-Ray | 顯示一筆交易依序經過哪些服務、各花多少時間。 |
| ⑫ | 網路流量紀錄 | VPC Flow Logs | 記錄哪些網路連線被放行、哪些被拒絕。 |
| ⑬ | 專線 | AWS Direct Connect | 連接銀行地端機房與雲端的專用線路。**僅文件說明，本 PoC 未實作。** |
| ⑭ | 映像檔倉庫 | Amazon ECR | 存放 4 個微服務打包好的程式（container image）。部署時先把 image 推送到這裡，容器平台再從這裡下載。 |

### 區域對照表

| 代號 | 圖 1：區域 | 圖 2：AWS 名稱 | 白話說明 |
|:---:|---|---|---|
| A | 機房所在地區 | Region（台北 ap-east-2） | AWS 機房實際所在的地理位置。 |
| B | 應用網路 | App VPC | 一個獨立的私有網路，放對外入口與應用程式。VPC 之間預設互不相通。 |
| C | 對外區 | Public subnet | 網路中「可以從網際網路連進來」的區塊。只放負載平衡器與出口閘道，不放程式。 |
| D | 內部區 | Private subnet | 外面連不進來的區塊。應用程式都放這裡。 |
| E | 資料網路 | Data VPC | 另一個獨立的私有網路，專門放資料庫。沒有網際網路閘道，也沒有出口閘道。 |
| F | 資料區 | Private subnet | 資料庫所在的區塊，只接受來自 D 區的資料庫連線。 |

### 設計上的三個重點

- **一層一層把關**：請求要依序通過防火牆、負載平衡器、通行證檢查，才碰得到程式；程式要再穿過交換中心，才碰得到資料。
- **資料庫完全不對外**：E 區連大門（③）都沒有，就算其他設定出錯，資料庫也無法連到網際網路。
- **做過的事都有紀錄**：每一次阻擋、每一筆交易、每一次設定變更，都能在 ⑨–⑫ 找到證據。

### 圖中省略的細節

- 4 個微服務是自己寫的程式，不是 AWS 服務，所以兩張圖的名稱相同；圖 2 用 AWS 的「容器」圖示表示它們跑在 EKS 上。
- 圖 2 的圖示全部取自 AWS 官方的 [Architecture Icons](https://aws.amazon.com/architecture/icons/)，外框左上角的小圖示代表該區域的類型（AWS Cloud、Region、VPC、subnet）。
- 實際上每個區塊都跨 2 個 Availability Zone（機房）以提高可用性，圖中只畫一份。
- AWS WAF 實際上是掛在負載平衡器上執行檢查；圖中畫在前面，是為了表達「先過濾、再進入」的順序。
- 兩個 VPC 各有一個專門給 Transit Gateway 使用的小 subnet，圖中未畫出。
- Amazon ECR 是 Region 層級的服務，不在任何 VPC 內，所以畫在 VPC 外面。本 PoC 經 NAT Gateway 連到它；正式環境可改用 VPC endpoint 讓流量不經過網際網路（其在 ap-east-2 的可用性待查證）。

完整設計見 [`docs/landing-zone-fx-exchange-v3.md`](docs/landing-zone-fx-exchange-v3.md)。
架構圖由 [`docs/images/build_diagrams.py`](docs/images/build_diagrams.py) 產生，設計變更時可重新產出。

## 目前進度

| 項目 | 狀態 |
|---|---|
| 設計文件（v3） | ✅ |
| CloudFormation templates（11 個 stack） | ✅ 已完成，**尚未在 AWS 上實際部署** |
| Java 微服務（4 個）與 k8s manifests | ✅ 已完成，已在本機 Docker 與 kind cluster 驗證 |
| 部署／驗證／拆除腳本 | ✅ 已完成，**尚未在 AWS 上實際執行** |
| 在 ap-east-2 實際部署並跑完 13 項驗證 | 待進行 |

程式碼已齊全，但還沒有在真正的 AWS 帳號上跑過。第一次部署預期會遇到需要修正的地方；
實作與設計文件的差異、尚未驗證的項目，見設計文件的[第 9 節](docs/landing-zone-fx-exchange-v3.md#9-實作現況與設計差異)。

## 文件

| 文件 | 說明 |
|---|---|
| [`docs/landing-zone-fx-exchange-v3.md`](docs/landing-zone-fx-exchange-v3.md) | **現行設計**：兩個 VPC + Transit Gateway、安全、可觀測性、驗證項目 |
| [`docs/landing-zone-fx-exchange-v2.md`](docs/landing-zone-fx-exchange-v2.md) | 前一版：單一 VPC 三層 subnet |
| [`docs/fx-inward-saga.md`](docs/fx-inward-saga.md) | v1：外匯匯入的 long-running Saga，進階參考，不在實作範圍 |

## 目錄結構

```
.
├── docs/                    # 設計文件與架構圖
├── infra/
│   └── cloudformation/      # 編號式 stack：00-bootstrap-iam … 70-observability
├── services/                # Java 微服務，Gradle multi-module
│   ├── fx-exchange-service/ #   Saga orchestrator（Apache Camel），唯一對外的服務
│   ├── twd-account-service/ #   臺幣帳戶扣款／回沖
│   ├── fx-position-service/ #   扣外幣頭寸／釋放
│   ├── fcy-account-service/ #   外幣帳戶入帳／沖正
│   ├── Dockerfile           #   四個服務共用，以 --build-arg SERVICE 指定
│   └── docker-compose.yml   #   本機測試用，不需要 AWS
├── k8s/                     # manifests：db-init Job、Deployment、NetworkPolicy、Ingress
└── scripts/
    ├── env.sh               #   共用設定（專案名稱、Region）與 helper
    ├── deploy/              #   01-preflight、與 stack 同編號的腳本、75 / 80 / 85、all.sh
    ├── verify/              #   verify.sh：13 項驗證
    └── teardown/            #   反向順序拆除，含 all.sh
```

### 部署單元一覽

| 編號 | 內容 |
|---|---|
| `00-bootstrap-iam` | CloudFormation 用的 execution role |
| `05-audit` | CloudTrail 與 log 用的 S3 bucket |
| `10-network-app` | App VPC、subnets、IGW、NAT、Security Groups、Flow Logs |
| `11-network-data` | Data VPC、subnets、NACL、Security Group、Flow Logs |
| `12-transit-gateway` | Transit Gateway、attachments、route tables |
| `20-data` | RDS PostgreSQL、Secrets Manager |
| `30-identity` | Cognito User Pool、groups、app clients |
| `40-registry` | ECR repositories |
| `50-eks` | EKS cluster、node group、AWS Load Balancer Controller（Helm） |
| `60-edge` | WAF web ACL 與 log |
| `70-observability` | CloudWatch add-on、指標、告警、dashboard、預存查詢 |
| `75-build-images` | 建置 4 個 image 並推送到 ECR（只有腳本） |
| `80-apps` | 套用 k8s manifests，建立對外的 ALB（只有腳本） |
| `85-seed-users` | 在 Cognito 建立兩個測試使用者（只有腳本） |

## 展示重點

- **南北向**：WAF 阻擋惡意請求、ALB 為唯一入口、Cognito JWT 驗證與授權。
- **東西向**：Security Group、Network ACL、Transit Gateway route table、EKS NetworkPolicy。
- **資料層隔離**：RDS 位於沒有 Internet Gateway 的獨立 VPC，只能經 Transit Gateway 從 App VPC 存取。
- **可觀測性**：每一項安全驗證都能在 log 中找到證據；一筆換匯可用 `txId` 串起四個服務的 log 與 trace。
- **Saga**：任一步失敗時依反向順序自動補償。

## 使用方式

### 只在本機跑微服務（不需要 AWS）

只需要 Docker。這個模式不驗證 JWT，用來觀察 Saga 的行為：

```bash
cd services
docker compose up --build      # 第一次會下載相依套件，需要幾分鐘
docker compose down -v         # 停止並清除資料
```

### 部署到 AWS

需要的工具：`aws`（v2，已登入）、`kubectl`、`helm`、`docker`（已啟動）、`jq`、`curl`、`openssl`。
帳號需先啟用台北 Region（ap-east-2）。

```bash
./scripts/deploy/01-preflight.sh     # 檢查工具、權限與 ap-east-2 的服務可用性，不會建立任何資源
./scripts/deploy/all.sh              # 依序部署全部，約 50–60 分鐘
./scripts/verify/verify.sh           # 執行驗證
./scripts/teardown/all.sh            # 練習結束後拆除全部，約 30 分鐘
```

- **費用**：EKS、NAT Gateway、Transit Gateway、RDS、ALB 從建立起按時計費，練習結束務必執行 teardown。
- 每個步驟也可以單獨執行（例如 `./scripts/deploy/10-network-app.sh`），且都可以重跑。
- 專案名稱與 Region 由環境變數 `PROJECT`（預設 `lz-poc`）、`AWS_REGION`（預設 `ap-east-2`）決定，不寫死帳號資訊。
- 各腳本可調整的環境變數寫在檔案開頭的註解。
- 測試使用者的密碼存放在本機的 `~/.lz-poc/users.env`，不會進 repo。
- Kubernetes API 只開放給部署當下的對外 IP；IP 變動後重跑 `50-eks.sh` 即可。

### 驗證

`verify.sh` 預設執行 11 項，全部只讀取狀態或送出一般的 API 請求。另外兩項會留下副作用，需要明確指定：

| 參數 | 加跑的項目 | 副作用 |
|---|---|---|
| `--rate-limit` | 第 5 項：大量請求觸發 WAF 速率限制 | 之後幾分鐘內，這台電腦的 IP 會持續被 WAF 阻擋 |
| `--cloudtrail` | 第 13 項：修改 Security Group 再改回，到 CloudTrail 找紀錄 | 短暫新增一條規則；紀錄可能延遲數分鐘才出現 |

## 授權

程式碼與文件以 [MIT License](LICENSE) 釋出。
架構圖中的 AWS 圖示屬於 Amazon Web Services，依其 [Architecture Icons](https://aws.amazon.com/architecture/icons/) 的使用條款用於架構圖；
圖示套件本身不在 repo 內，要重新產生架構圖需自行下載，並以環境變數 `AWS_ICON_DIR` 指向解壓後的目錄。

## 參考

- Saga 實作藍本：[saga-camel](https://github.com/ChunPingWang/saga-camel)
- AWS 部署慣例：[rbac-poc-on-aws-tutorial](https://github.com/ChunPingWang/rbac-poc-on-aws-tutorial)
