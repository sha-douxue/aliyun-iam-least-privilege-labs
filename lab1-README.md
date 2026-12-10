# Lab 1 — 阿里云 OSS 最小权限策略实践

> 从"给多少权限"到"只给刚好的权限"：为一个审计员角色设计 RAM 策略，用真实登录验证它既能读到该读的、又读不到不该读的、也写不了不该写的。

---

## 1. 背景 / 为什么要做这个实验

企业里最常见的权限事故不是"忘了加锁"，而是"图省事多给了一点"。给审计员挂上 `AliyunOSSFullAccess`（OSS 全权限），看起来省事，实际上一旦凭证泄露，攻击者能读、能改、能删整个桶。

这个实验模拟的真实需求是：

> 公司有一位审计员，需要能列出 OSS 桶、查看 `private/` 目录里的敏感文件做审计，但**绝不能**看到 `public/` 目录的内容，也**不能**上传、修改、删除任何文件。

如果只靠"我觉得应该没问题"是不够的——必须亲手验证三个边界。这就是最小权限原则（Principle of Least Privilege）的落地方式。

## 2. 目标

| 能力项 | 期望结果 |
|---|---|
| 列出 Bucket | ✅ 允许 |
| 列出对象（`ListObjects`） | ✅ 允许 |
| 读取 `private/secret.txt` | ✅ 允许 |
| 读取 `public/public.txt` | ❌ 显式拒绝（Deny） |
| 上传文件 | ❌ 拒绝（未授权） |
| 查看全账号其他桶 | ❌ 不可见 |

## 3. 方案设计

### 3.1 环境准备

- 云厂商：阿里云（中国站），全程免费、未绑定信用卡
- 资源：一个 OSS 桶（华东 1 杭州），桶下建 `private/` 和 `public/` 两个目录
- 身份：一个专用于实验的 RAM 子账号（不建永久 AccessKey，用控制台密码登录验证）
- 策略：一条自定义策略 `AuditOnly`，挂到该子账号上

### 3.2 策略文件

见 [`policies/audit-only.json`](policies/audit-only.json)。核心逻辑四段：

| 语句 | Effect | Action | Resource | 意图 |
|---|---|---|---|---|
| 1 | Allow | `oss:ListBuckets` | `*` | 能列出桶 |
| 2 | Allow | `oss:ListObjects` | 桶下 `/*` | 能看到文件名 |
| 3 | Allow | `oss:GetObject`, `oss:GetObjectAcl` | `private/*` | 能读私密目录 |
| 4 | **Deny** | `oss:GetObject`, `oss:GetObjectAcl` | `public/*` | 明确禁止读公开目录 |

> **设计要点**：`Deny` 的优先级高于任何 `Allow`。即使以后有人误给这个用户加了全权限策略，第 4 条 Deny 依然会挡住 `public/`——这就是"显式拒绝"的价值，也是纵深防御的体现。

> 使用请将 `REPLACE_WITH_YOUR_BUCKET` 换成你的桶名；真实部署还应把 `Resource` 收窄到具体桶，不要把 `*` 留到生产环境。

## 4. 验证过程（三道边界，全部实测）

### 4.1 边界一：最小权限"看不见"是正常的

用子账号登录后，Bucket 列表是空的。这不是故障——策略里没有 `oss:ListBuckets` 时，用户就看不到桶。第一次实验特意只给 `ListObjects`，观察到空列表，反过来证明了"没授权就看不见"。后续补上 `ListBuckets` 后才看到桶。

![最小权限生效：看不到桶列表](screenshots/lab1/01-no-bucket-list.png)

### 4.2 边界二：`private/` 能读、`public/` 被拒

- `private/secret.txt` → 能打开，内容是 `TOP SECRET DATA` ✅
- `public/public.txt` → 报错"显式拒绝"（AccessDenied）✅

![public 显式拒绝](screenshots/lab1/05-public-explicit-deny.png)

![private 读取成功](screenshots/lab1/06-private-read-ok.png)

### 4.3 边界三：写操作被拒

尝试上传 `misc1.txt`，返回 `AccessDenied`——策略里没有任何写权限，符合预期。

![上传被拒](screenshots/lab1/07-upload-denied.png)

## 5. 踩坑记录（这部分最值钱）

实验里踩的坑比"一次成功"更能体现排障能力。挑三个典型的：

| 现象 | 一开始以为 | 真正原因 | 解决 |
|---|---|---|---|
| `nano p.txt` 保存报 `Permission denied` | nano 坏了 | 文件属主是 root、`-rw-r--r--`，当前用户只有读权限 | 在自己的家目录写自己的文件；真要改就 `sudo nano` |
| guest 读不到文件，`cd` 也被拒 | 文件权限没给够 | 家目录 `/home/vboxuser` 是 `700`，缺目录的 `x` 权限，guest 连门都进不去 | `chmod o+x /home/vboxuser`，再验证文件权限 |
| 自建目录叫 `pop/`、`pub/`，实验怎么都不对 | 策略写错了 | 策略里的 `Resource` 路径是**硬匹配**，`private/`、`public/` 一个字母都不能差 | 删掉旧目录，按策略重建正确名称 |

**云上版本还有一个隐藏坑**：控制台点开一个 OSS 文件前，会先查一次 `GetObjectAcl`。策略如果只给了 `GetObject` 而漏了 `GetObjectAcl`，文件明明存在、读权限也给了，界面上还是报"权限不足"。补上 `GetObjectAcl` 就通了。这类"工具隐式调用的额外权限"是 IAM 排障的高频场景。

![private 报缺 ACL 权限](screenshots/lab1/04-private-needs-acl.png)

## 6. 收尾：零负债闭环

实验资源全部清理：删 OSS 目录、删自定义策略、删 RAM 用户，确认账单 0 元。云上不留测试资产，是安全实验的基本职业习惯。

![策略清空](screenshots/lab1/08-cleanup-policy-cleared.png)

## 7. 面试怎么讲（30 秒版）

> "我在阿里云上做过一个最小权限实践。需求是让审计员能看 `private/` 目录的敏感文件，但不能看 `public/`、也不能写。我写了一条自定义 RAM 策略：用 Allow 给列桶、列对象和读 `private/`，再用一条优先级更高的 Deny 明确禁止读 `public/`。验证的时候踩了两个坑：一是控制台读文件前会隐式查 `GetObjectAcl`，策略漏了就报权限不足；二是 OSS 的路径是硬匹配，目录名差一个字母实验就不成立。最后正反两组都验证通过——该读的能读、不该读的显式拒绝、上传也被拒。实验结束把桶、策略、用户全删了，账单 0 元。"

**这段话能体现的能力**：最小权限设计、Deny 优先级、隐式 API 调用排障、路径硬匹配、正反验证思维、收尾清理意识。

---

<details>
<summary>完整截图索引</summary>

| 截图 | 证明什么 |
|---|---|
| `01-no-bucket-list.png` | 没给 ListBuckets 时桶列表为空 |
| `02-auditonly-policy.png` | 最终策略的四条语句 |
| `03-dir-structure.png` | private/ 与 public/ 建对了 |
| `04-private-needs-acl.png` | 隐式 API 调用的排障 |
| `05-public-explicit-deny.png` | Deny 生效 |
| `06-private-read-ok.png` | Allow 生效 |
| `07-upload-denied.png` | 无写权限的验证 |
| `08-cleanup-policy-cleared.png` | 零负债闭环 |

</details>
