#!/usr/bin/env python3
"""產生 README 用的兩張架構圖（PNG）。

兩張圖共用同一份版面座標與編號，只換標籤、圖示與配色，確保位置可以一一對照：
  architecture-concept.png  概念架構（不含特定雲端產品）
  architecture-aws.png      AWS 架構

需求：
  - Google Chrome（用 headless 模式把 SVG 轉成 PNG）
  - AWS 官方的 Architecture Icons（Icon package，解壓縮後的資料夾）：
      https://aws.amazon.com/architecture/icons/
    圖 2 的所有圖示（服務、資源、群組外框）都取自這個套件；圖示檔本身不放進 repo。
用法：
  AWS_ICON_DIR=/path/to/Icon-package python3 docs/images/build_diagrams.py
"""
import base64
import os
import pathlib
import subprocess
import sys
import tempfile
from html import escape

OUT_DIR = pathlib.Path(__file__).resolve().parent
ICON_DIR = pathlib.Path(os.environ.get("AWS_ICON_DIR", "/tmp/aws-icon-package"))
CHROME = os.environ.get("CHROME", "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")

W, H = 1680, 1060
FONT = "'Helvetica Neue','PingFang TC','Noto Sans TC',Arial,sans-serif"
INK = "#232F3E"
MUTED = "#5F6B7A"

# ---------------------------------------------------------------- 概念圖用的通用圖示（24x24）
GLYPHS = {
    "users": '<circle cx="12" cy="8" r="4"/><path d="M4 21c0-4.4 3.6-8 8-8s8 3.6 8 8"/>',
    "identity": '<circle cx="8" cy="12" r="4"/><path d="M12 12h10M19 12v4M15.5 12v3"/>',
    "firewall": '<path d="M12 2l8 3v6c0 5-3.4 9.3-8 11-4.6-1.7-8-6-8-11V5z"/><path d="M8.5 12l2.5 2.5 4.5-5"/>',
    "gateway": '<path d="M4 9h14M14 5l4 4-4 4M20 16H6M10 12l-4 4 4 4"/>',
    "lb": '<circle cx="5" cy="12" r="2.5"/><circle cx="19" cy="5" r="2"/><circle cx="19" cy="12" r="2"/>'
          '<circle cx="19" cy="19" r="2"/><path d="M7.5 11l9.6-5.2M7.5 12H17M7.5 13l9.6 5.2"/>',
    "egress": '<path d="M12 5H3v14h9"/><path d="M8 12h13M17 8l4 4-4 4"/>',
    "platform": '<rect x="3" y="3" width="7.5" height="7.5" rx="1"/><rect x="13.5" y="3" width="7.5" height="7.5" rx="1"/>'
                '<rect x="3" y="13.5" width="7.5" height="7.5" rx="1"/><rect x="13.5" y="13.5" width="7.5" height="7.5" rx="1"/>',
    "service": '<path d="M12 2.5l8.2 4.75v9.5L12 21.5l-8.2-4.75v-9.5z"/><circle cx="12" cy="12" r="2.5"/>',
    "hub": '<circle cx="12" cy="12" r="2.5"/><path d="M12 9.5V2M9.5 4.5L12 2l2.5 2.5M12 14.5V22M9.5 19.5L12 22l2.5-2.5'
           'M9.5 12H2M4.5 9.5L2 12l2.5 2.5M14.5 12H22M19.5 9.5L22 12l-2.5 2.5"/>',
    "database": '<ellipse cx="12" cy="5.5" rx="8" ry="3"/><path d="M4 5.5v13c0 1.7 3.6 3 8 3s8-1.3 8-3v-13'
                'M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3"/>',
    "audit": '<path d="M6 2.5h8.5L19 7v14.5H6z"/><path d="M9 10.5h7M9 14h7M9 17.5h4"/>',
    "monitor": '<path d="M3.5 3.5v17h17"/><path d="M7 16l3.5-5 3.5 3 5-8"/>',
    "trace": '<path d="M3 6h9M7.5 12h9M12 18h9" stroke-width="3"/>',
    "flowlog": '<circle cx="4.5" cy="6" r="1.2"/><circle cx="4.5" cy="12" r="1.2"/><circle cx="4.5" cy="18" r="1.2"/>'
               '<path d="M9 6h12M9 12h12M9 18h12"/>',
    "leasedline": '<circle cx="5" cy="12" r="2.5"/><circle cx="19" cy="12" r="2.5"/><path d="M7.5 12h9"/>',
    "registry": '<path d="M12 2.5l8 4.5v10l-8 4.5-8-4.5V7z"/><path d="M4 7l8 4.5 8-4.5M12 11.5v10"/>',
    "datacenter": '<path d="M4.5 21V5.5L12 2.5l7.5 3V21z"/><path d="M9 9h2M13 9h2M9 13h2M13 13h2M10 21v-4h4v4"/>',
}

# ---------------------------------------------------------------- 兩種版本的樣式與標籤
CONCEPT = {
    "file": "architecture-concept.png",
    "title": "圖 1　概念架構（不含特定雲端產品）",
    "icon_fill": "#5B6B7B",
    "service_fill": "#5B6B7B",
    "zones": {
        "cloud": dict(stroke="#7D8998", dash=None, label="雲端環境", color="#5B6B7B"),
        "region": dict(stroke="#7D8998", dash="6 4", label="機房所在地區：台北", color="#5B6B7B"),
        "appvpc": dict(stroke="#5B6B7B", dash=None, label="應用網路（獨立的私有網路）", color="#5B6B7B"),
        "public": dict(fill="#EEF4E3", label="對外區（可從網際網路連入）", color="#557A1F"),
        "private": dict(fill="#E3F2F4", label="內部區（外部無法直接連入）", color="#1F6F8B"),
        "datavpc": dict(stroke="#5B6B7B", dash=None, label="資料網路（完全不對外）", color="#5B6B7B"),
        "datasub": dict(fill="#E3F2F4", label="資料區（只接受內部區連入）", color="#1F6F8B"),
        "cluster": dict(stroke="#7D8998", dash="5 4", label="容器平台（執行 4 個微服務）"),
        "obs": dict(stroke="#7D8998", dash="5 4", label="監控與稽核（所有元件的紀錄集中到這裡）"),
    },
    "nodes": {
        "users": ["使用者"],
        "cognito": ["身分驗證服務", "登入、發放通行證"],
        "waf": ["網頁應用程式防火牆", "擋下惡意請求"],
        "igw": ["網際網路閘道"],
        "alb": ["負載平衡器", "唯一入口"],
        "nat": ["出口閘道", "只出不進"],
        "tgw": ["網路交換中心", "連接各個網路"],
        "rds": ["資料庫", "每個服務各自一個"],
        "trail": ["操作稽核紀錄", "誰在何時改了什麼"],
        "cw": ["日誌、指標與告警", "系統現在健不健康"],
        "xray": ["請求追蹤", "一筆交易經過哪些服務"],
        "flow": ["網路流量紀錄", "哪些連線被放行或拒絕"],
        "dx": ["專線"],
        "ecr": ["映像檔倉庫", "存放打包好的程式"],
    },
    "no_egress": "✕ 沒有任何對外通道",
}

AWS = {
    "file": "architecture-aws.png",
    "title": "圖 2　AWS 架構（位置與編號對應圖 1）",
    "zones": {
        "cloud": dict(stroke="#242F3E", dash=None, label="AWS Cloud", color="#242F3E"),
        "region": dict(stroke="#00A4A6", dash="6 4", label="Region：Asia Pacific (Taipei) ap-east-2", color="#00A4A6"),
        "appvpc": dict(stroke="#8C4FFF", dash=None, label="App VPC　10.0.0.0/16", color="#8C4FFF"),
        "public": dict(fill="#F2F6E8", label="Public subnet", color="#5A7A0F"),
        "private": dict(fill="#E6F6F7", label="Private subnet", color="#007F81"),
        "datavpc": dict(stroke="#8C4FFF", dash=None, label="Data VPC　10.1.0.0/16", color="#8C4FFF"),
        "datasub": dict(fill="#E6F6F7", label="Private subnet", color="#007F81"),
        "cluster": dict(stroke="#ED7100", dash="5 4", label="Amazon EKS cluster"),
        "obs": dict(stroke="#7D8998", dash="5 4", label="Observability（監控與稽核）"),
    },
    "nodes": {
        "users": ["使用者"],
        "cognito": ["Amazon Cognito"],
        "waf": ["AWS WAF"],
        "igw": ["Internet Gateway"],
        "alb": ["Application", "Load Balancer"],
        "nat": ["NAT Gateway"],
        "tgw": ["AWS Transit", "Gateway"],
        "rds": ["Amazon RDS", "for PostgreSQL"],
        "trail": ["AWS CloudTrail"],
        "cw": ["Amazon CloudWatch"],
        "xray": ["AWS X-Ray"],
        "flow": ["VPC Flow Logs"],
        "dx": ["AWS Direct Connect"],
        "ecr": ["Amazon ECR"],
    },
    "no_egress": "✕ 沒有 Internet Gateway、沒有 NAT",
}

# AWS 版使用的官方圖示：只寫檔名，執行時在 AWS_ICON_DIR 內搜尋（資料夾名稱含發行日期，會變動）
AWS_ICONS = {
    "users": "Res_Users_48_Light.svg",
    "cognito": "Arch_Amazon-Cognito_48.svg",
    "waf": "Arch_AWS-WAF_48.svg",
    "igw": "Res_Amazon-VPC_Internet-Gateway_48.svg",
    "alb": "Res_Elastic-Load-Balancing_Application-Load-Balancer_48.svg",
    "nat": "Res_Amazon-VPC_NAT-Gateway_48.svg",
    "eks": "Arch_Amazon-Elastic-Kubernetes-Service_48.svg",
    "service": "Res_Amazon-Elastic-Container-Service_Container-1_48.svg",
    "tgw": "Arch_AWS-Transit-Gateway_48.svg",
    "rds": "Arch_Amazon-RDS_48.svg",
    "trail": "Arch_AWS-CloudTrail_48.svg",
    "cw": "Arch_Amazon-CloudWatch_48.svg",
    "xray": "Arch_AWS-X-Ray_48.svg",
    "flow": "Res_Amazon-VPC_Flow-Logs_48.svg",
    "dx": "Arch_AWS-Direct-Connect_48.svg",
    "ecr": "Arch_Amazon-Elastic-Container-Registry_48.svg",
    # 群組外框左上角的圖示
    "cloud": "AWS-Cloud-logo_32.svg",
    "region": "Region_32.svg",
    "appvpc": "Virtual-private-cloud-VPC_32.svg",
    "datavpc": "Virtual-private-cloud-VPC_32.svg",
    "public": "Public-subnet_32.svg",
    "private": "Private-subnet_32.svg",
    "datasub": "Private-subnet_32.svg",
    "onprem": "Corporate-data-center_32.svg",
}

# ---------------------------------------------------------------- 共用版面
# id: (中心 x, 中心 y, 編號, 概念圖 glyph, 圖示大小)
NODES = {
    "users": (90, 520, None, "users", 56),
    "cognito": (330, 340, 1, "identity", 56),
    "waf": (330, 520, 2, "firewall", 56),
    "igw": (450, 520, 3, "gateway", 56),
    "alb": (605, 520, 4, "lb", 56),
    "nat": (605, 680, 5, "egress", 56),
    "tgw": (1200, 520, 7, "hub", 56),
    "rds": (1450, 520, 8, "database", 56),
    "trail": (480, 895, 9, "audit", 56),
    "cw": (780, 895, 10, "monitor", 56),
    "xray": (1080, 895, 11, "trace", 56),
    "flow": (1380, 895, 12, "flowlog", 56),
    "dx": (1200, 205, 13, "leasedline", 40),
    "ecr": (330, 680, 14, "registry", 56),
}
# 微服務：兩張圖完全相同（它們不是雲端產品）
SERVICES = {
    "fx-exchange": (835, 520, "換匯協調（Saga）"),
    "twd-account": (995, 420, "臺幣帳戶"),
    "fx-position": (995, 520, "外幣頭寸"),
    "fcy-account": (995, 620, "外幣帳戶"),
}
# 區域：id: (x, y, w, h, 字母)
ZONES = {
    "cloud": (230, 185, 1420, 837, None),
    "region": (250, 225, 1380, 780, "A"),
    "appvpc": (450, 265, 660, 520, "B"),
    "public": (490, 315, 230, 440, "C"),
    "private": (750, 315, 330, 440, "D"),
    "datavpc": (1290, 265, 320, 520, "E"),
    "datasub": (1320, 315, 260, 440, "F"),
}
CLUSTER = (768, 352, 294, 390)
OBS = (280, 815, 1320, 170)
ONPREM = (1080, 72, 240, 83)

# 連線：(折線座標, 是否虛線)
EDGES = [
    ([(118, 520), (302, 520)], False),                       # 使用者 → 防火牆
    ([(358, 520), (422, 520)], False),                       # 防火牆 → 網際網路閘道
    ([(478, 520), (577, 520)], False),                       # 閘道 → 負載平衡器
    ([(633, 520), (813, 520)], False),                       # 負載平衡器 → fx-exchange
    ([(857, 520), (973, 520)], False),                       # fx-exchange → fx-position
    ([(915, 520), (915, 420), (973, 420)], False),           # fx-exchange → twd-account
    ([(915, 520), (915, 620), (973, 620)], False),           # fx-exchange → fcy-account
    ([(1017, 520), (1172, 520)], False),                     # 服務 → 交換中心
    ([(1228, 520), (1422, 520)], False),                     # 交換中心 → 資料庫
    ([(90, 492), (90, 340), (302, 340)], True),              # 使用者 → 身分驗證（登入）
    ([(768, 680), (633, 680)], True),                        # 內部區 → 出口閘道
    ([(577, 680), (505, 680), (505, 540), (478, 540)], True),  # 出口閘道 → 網際網路閘道
    ([(422, 540), (400, 540), (400, 680), (358, 680)], True),  # 網際網路閘道 → 映像檔倉庫（拉取映像檔）
    ([(1200, 155), (1200, 185)], True),                      # 地端 → 專線
    ([(1200, 225), (1200, 492)], True),                      # 專線 → 交換中心
    ([(780, 785), (780, 815)], True),                        # 紀錄 → 監控
    ([(1450, 785), (1450, 815)], True),
]
# 不帶箭頭的匯流線（三個下游服務匯到同一條往資料庫的線）
JOINS = [
    [(1017, 420), (1045, 420), (1045, 520)],
    [(1017, 620), (1045, 620), (1045, 520)],
]


_ICON_CACHE = {}


def aws_icon(key):
    """回傳官方圖示的 data URI。"""
    if key not in _ICON_CACHE:
        name = AWS_ICONS[key]
        found = sorted(q for q in ICON_DIR.rglob(name) if "__MACOSX" not in q.parts)
        if not found:
            sys.exit(f"在 {ICON_DIR} 找不到圖示 {name}\n請依檔案開頭的說明設定 AWS_ICON_DIR。")
        _ICON_CACHE[key] = "data:image/svg+xml;base64," + base64.b64encode(found[0].read_bytes()).decode()
    return _ICON_CACHE[key]


def image(key, x, y, size):
    return f'<image x="{x}" y="{y}" width="{size}" height="{size}" xlink:href="{aws_icon(key)}"/>'


def letter_badge(x, y, letter):
    return (f'<rect x="{x}" y="{y}" width="22" height="22" rx="4" fill="{INK}"/>'
            f'<text x="{x + 11}" y="{y + 16}" font-size="13" font-weight="700" fill="#FFFFFF" '
            f'text-anchor="middle">{letter}</text>')


def text(x, y, s, size=13, weight=400, fill=INK, anchor="middle", halo=True):
    style = ' paint-order="stroke" stroke="#FFFFFF" stroke-width="4" stroke-linejoin="round"' if halo else ""
    return (f'<text x="{x}" y="{y}" font-size="{size}" font-weight="{weight}" fill="{fill}" '
            f'text-anchor="{anchor}"{style}>{escape(s)}</text>')


def glyph_icon(name, cx, cy, size, fill):
    s = size / 24 * 0.62
    off = size * 0.19
    x, y = cx - size / 2, cy - size / 2
    return (f'<rect x="{x}" y="{y}" width="{size}" height="{size}" rx="{size * 0.14:.1f}" fill="{fill}"/>'
            f'<g transform="translate({x + off:.1f},{y + off:.1f}) scale({s:.3f})" fill="none" stroke="#FFFFFF" '
            f'stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">{GLYPHS[name]}</g>')


def badge(cx, cy, n):
    return (f'<circle cx="{cx}" cy="{cy}" r="11" fill="{INK}" stroke="#FFFFFF" stroke-width="2"/>'
            f'<text x="{cx}" y="{cy + 4}" font-size="11.5" font-weight="700" fill="#FFFFFF" text-anchor="middle">{n}</text>')


def zone(zid, spec, style, is_aws):
    x, y, w, h, letter = spec
    out = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" fill="{style.get("fill", "none")}" '
           f'stroke="{style.get("stroke", "none")}" stroke-width="1.5"'
           + (f' stroke-dasharray="{style["dash"]}"' if style.get("dash") else "") + "/>"]
    tx = x + 8
    if is_aws:                       # 官方群組圖示貼齊左上角
        out.append(image(zid, x, y, 28))
        tx = x + 36
    if letter:
        out.append(letter_badge(tx, y + 3, letter))
        tx += 30
    out.append(text(tx, y + 19, style["label"], size=13, weight=600, fill=style["color"], anchor="start", halo=False))
    return "".join(out)


def polyline(points, dashed, arrow=True):
    d = " ".join(f"{x},{y}" for x, y in points)
    return (f'<polyline points="{d}" fill="none" stroke="{MUTED if dashed else INK}" stroke-width="1.6"'
            + (' stroke-dasharray="5 4"' if dashed else "")
            + (f' marker-end="url(#{"arrow-muted" if dashed else "arrow"})"' if arrow else "") + "/>")


def build_svg(v):
    is_aws = v is AWS
    p = [f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
         f'width="{W}" height="{H}" viewBox="0 0 {W} {H}" font-family="{FONT}">',
         '<defs>'
         f'<marker id="arrow" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
         f'<path d="M0 0L10 5L0 10z" fill="{INK}"/></marker>'
         f'<marker id="arrow-muted" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto">'
         f'<path d="M0 0L10 5L0 10z" fill="{MUTED}"/></marker>'
         '</defs>',
         f'<rect width="{W}" height="{H}" fill="#FFFFFF"/>',
         text(30, 44, v["title"], size=22, weight=700, anchor="start", halo=False)]

    # 區域（由外到內）
    for zid in ("cloud", "region", "appvpc", "public", "private", "datavpc", "datasub"):
        p.append(zone(zid, ZONES[zid], v["zones"][zid], is_aws))

    # 容器平台
    cx, cy, cw, ch = CLUSTER
    cs = v["zones"]["cluster"]
    p.append(f'<rect x="{cx}" y="{cy}" width="{cw}" height="{ch}" rx="6" fill="#FFFFFF" stroke="{cs["stroke"]}" '
             f'stroke-width="1.5" stroke-dasharray="{cs["dash"]}"/>')
    if is_aws:
        p.append(image("eks", cx + 12, cy + 10, 36))
    else:
        p.append(glyph_icon("platform", cx + 30, cy + 28, 36, v["icon_fill"]))
    p.append(badge(cx + 10, cy + 8, 6))
    p.append(text(cx + 58, cy + 33, cs["label"], size=13, weight=600, anchor="start", halo=False))

    # 監控與稽核
    ox, oy, ow, oh = OBS
    os_ = v["zones"]["obs"]
    p.append(f'<rect x="{ox}" y="{oy}" width="{ow}" height="{oh}" rx="6" fill="#FAFBFC" stroke="{os_["stroke"]}" '
             f'stroke-width="1.5" stroke-dasharray="{os_["dash"]}"/>')
    p.append(text(ox + 14, oy + 22, os_["label"], size=13, weight=600, fill=MUTED, anchor="start", halo=False))

    # 地端資料中心（未實作）
    px, py, pw, ph = ONPREM
    p.append(f'<rect x="{px}" y="{py}" width="{pw}" height="{ph}" fill="#FAFBFC" stroke="#7D8998" '
             f'stroke-width="1.5" stroke-dasharray="5 4"/>')
    if is_aws:
        p.append(image("onprem", px, py, 28))
        p.append(text(px + 36, py + 19, "Corporate data center", size=13, weight=600, fill="#5F6B7A", anchor="start", halo=False))
        p.append(text(px + 14, py + 48, "地端資料中心", size=14, weight=600, anchor="start", halo=False))
        p.append(text(px + 14, py + 68, "僅文件說明，本 PoC 未實作", size=12, fill=MUTED, anchor="start", halo=False))
    else:
        p.append(glyph_icon("datacenter", px + 35, py + 41, 42, v["icon_fill"]))
        p.append(text(px + 68, py + 37, "地端資料中心", size=14, weight=600, anchor="start", halo=False))
        p.append(text(px + 68, py + 57, "僅文件說明，本 PoC 未實作", size=12, fill=MUTED, anchor="start", halo=False))

    # 連線
    for pts in JOINS:
        p.append(polyline(pts, dashed=False, arrow=False))
    for pts, dashed in EDGES:
        p.append(polyline(pts, dashed))
    p.append(text(196, 332, "登入", size=12, fill=MUTED))
    p.append(text(700, 672, "對外連線", size=12, fill=MUTED, halo=False))

    # 節點
    for nid, (x, y, num, glyph, size) in NODES.items():
        if is_aws:
            if nid == "igw":         # 壓在 VPC 邊框上，先墊白底避免邊框線穿過圖示
                p.append(f'<circle cx="{x}" cy="{y}" r="{size / 2 - 3}" fill="#FFFFFF"/>')
            p.append(image(nid, x - size / 2, y - size / 2, size))
        else:
            p.append(glyph_icon(glyph, x, y, size, v["icon_fill"]))
        if num:
            p.append(badge(x - size / 2 - 2, y - size / 2 - 2, num))
        lines = v["nodes"][nid]
        if nid == "dx":      # 專線的標籤放在右側，避免蓋到垂直線
            p.append(text(x + 30, y + 5, lines[0], size=13, weight=600, anchor="start"))
            continue
        name_lines = lines if is_aws else lines[:1]
        ly = y + size / 2 + 18
        for s in name_lines:
            p.append(text(x, ly, s, size=14, weight=600)); ly += 17
        for s in ([] if is_aws else lines[1:]):
            p.append(text(x, ly, s, size=12, fill=MUTED)); ly += 16

    # 微服務
    for name, (x, y, role) in SERVICES.items():
        if is_aws:
            p.append(image("service", x - 24, y - 24, 48))
        else:
            p.append(glyph_icon("service", x, y, 44, v["service_fill"]))
        p.append(text(x, y + 38, name, size=13, weight=600))
        p.append(text(x, y + 54, role, size=12, fill=MUTED))

    # 資料網路沒有對外通道
    p.append(text(1450, 720, v["no_egress"], size=13, weight=600, fill="#B42318", halo=False))

    # 圖例
    lx, ly = 30, 830
    p.append(text(lx, ly, "圖例", size=13, weight=700, anchor="start", halo=False))
    p.append(polyline([(lx, ly + 22), (lx + 44, ly + 22)], dashed=False))
    p.append(text(lx + 54, ly + 26, "請求流向", size=12, anchor="start", halo=False))
    p.append(polyline([(lx, ly + 48), (lx + 44, ly + 48)], dashed=True))
    p.append(text(lx + 54, ly + 52, "對外連線、紀錄傳送", size=12, anchor="start", halo=False))
    p.append(badge(lx + 11, ly + 76, 1))
    p.append(text(lx + 54, ly + 80, "元件編號", size=12, anchor="start", halo=False))
    p.append(letter_badge(lx, ly + 94, "A"))
    p.append(text(lx + 54, ly + 110, "區域代號", size=12, anchor="start", halo=False))
    p.append(text(lx, ly + 142, "編號與代號對照 README", size=12, fill=MUTED, anchor="start", halo=False))

    p.append("</svg>")
    return "\n".join(p)


def render(svg, out_png):
    with tempfile.TemporaryDirectory() as tmp:
        page = pathlib.Path(tmp) / "diagram.html"
        page.write_text('<!doctype html><meta charset="utf-8"><style>html,body{margin:0;background:#fff}'
                        'svg{display:block}</style>' + svg, encoding="utf-8")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        f"--window-size={W},{H}", "--force-device-scale-factor=2",
                        f"--screenshot={out_png}", page.as_uri()],
                       check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


if __name__ == "__main__":
    for variant in (CONCEPT, AWS):
        out = OUT_DIR / variant["file"]
        render(build_svg(variant), out)
        print("wrote", out)
