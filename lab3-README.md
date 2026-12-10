# 实验三：临时凭证（STS）与硬编码密钥检测

> 不发一把永久钥匙，也能让程序安全地访问云资源；并且亲手验证它 15 分钟后自动失效，最后用工具把写死在代码里的密钥揪出来。

---

## 背景：为什么不能把 AccessKey 写进代码

传统做法是给程序发一对长期 AccessKey（`LTAI...` 开头）。问题有三个：

1. **永久有效**——一旦泄露，攻击者可以用到你发现为止
2. **无法追溯发起者**——这把钥匙谁在用、从哪台机器调用，分不清
3. **难以轮换**——散落在配置文件、CI 变量、老代码里，换一次要动很多地方

本实验做的是行业标准解法：**RAM 角色 + STS 临时凭证**。程序不持有长期密钥，而是调用 `AssumeRole` 换一把 15 分钟就作废的临时钥匙。

## 目标

| # | 目标 | 达成证据 |
|---|---|---|
| 1 | 搭出"能借身份"的舞台 | RAM 用户（只挂借身份权限）+ RAM 角色（信任策略 + 最小权限） |
| 2 | 亲手换到一把临时钥匙 | `AccessKeyId` 以 `STS.` 开头，带 `SecurityToken` 和 `Expiration` |
| 3 | 验证它"能用 → 过期失效" | 同一身份先成功、15 分钟后报 `InvalidSecurityToken.Expired` |
| 4 | 检测硬编码密钥 | gitleaks 扫出 `config.py` 里的假 AK |

## 环境

- 阿里云中国站（`aliyun.com`），全程免费，未绑定信用卡
- Cloud Shell（`shell.aliyun.com`）作为命令行环境
- gitleaks 8.30.1（Windows 单文件版，本地扫描，不联网）
- 所有密钥均为**演示用假值**，没有产生任何真实长期密钥

## 一、搭舞台：用户挂"借身份"，角色挂"能干什么"

这里有两条策略各管一件事，容易混：

| 挂在谁身上 | 策略 | 作用 |
|---|---|---|
| RAM 用户 | `AliyunSTSAssumeRoleAccess` | 允许它**发起** AssumeRole（借身份） |
| RAM 用户 | `AliyunCloudShellFullAccess` | 允许它**用** Cloud Shell |
| RAM 角色 | `ListBucketsOnly`（自建） | 扮演成功后**能做什么** |

角色身上最关键的是**信任策略**（`sts-role-trust-policy.json`）：里面的 `Principal` 决定"谁能扮演我"。权限策略决定"扮演后能干什么"。两道关都过，才拿得到临时凭证。

### 角色的权限页

![角色权限页](screenshots/lab3/01-role-permission-page.png)

**当时场景**：打开角色 `lab-sts-role` 的权限页，挂着 `ListBucketsOnly`（自建，只为列 Bucket）和 `AliyunSTSAssumeRoleAccess`。

**这里发现一个多余项**：角色身上的 `AliyunSTSAssumeRoleAccess` 是"允许这个角色再去借别的身份"，本实验根本用不到。按最小权限原则应该移除——**角色只需要被扮演，不需要扮演别人**。

**可见最大会话时间 1 小时**：这是角色能签发的临时凭证上限，我们实际只申请了 900 秒（15 分钟）。

### 用户的权限页

![用户两条策略](screenshots/lab3/02-user-two-policies.png)

**当时场景**：`lab-sts-test` 身上正好两条策略，授权时间 16:30:51 和 16:57:33——**第二条是补上去的**。

**为什么补**：RAM 用户默认零权限，连 Cloud Shell 都用不了。第一次打开弹 `NoPermission / 您没有操作权限`，加了 `AliyunCloudShellFullAccess` 才通。

**这里藏着一个易错点**：很多人以为"给了 AssumeRole 权限就能干活了"，其实连命令行环境本身都要单独授权。**最小权限 ≠ 什么都没有；要用哪个服务，就得显式给它对应权限。**

### 环境就绪

![Cloud Shell 就绪](screenshots/lab3/03-cloudshell-ready.png)

黑色窗口出现 `shell@Alicloud:~$`，说明 Cloud Shell 已连上。

**一个容易误判的点**：提示符里的 `Alicloud` 只是虚拟机的主机名，**不代表进了国际站**；顶部显示"华东2（上海）"也只是区域选择。判断站点和身份，要看账号和 `get-caller-identity` 的返回，不要看这两个字。

## 二、换钥匙：从"正式工牌"到"访客卡"

![三段式验证](screenshots/lab3/04-verification-usable.png)

这张图是本周最硬的证据，一条命令链证明三件事：

| 步骤 | 命令 | 结果 | 含义 |
|---|---|---|---|
| 1 | `aliyun sts get-caller-identity` | `IdentityType: RAMUser`，Arn = `user/lab-sts-test` | 出发身份：正式工牌 |
| 2 | `aliyun sts AssumeRole ...` | 无报错，写入 `/tmp/sts.json` | 借身份成功 |
| 3 | `aliyun sts GetCallerIdentity --profile sts-test` | `IdentityType: AssumedRoleUser`，Arn 含 `assumed-role/lab-sts-role/week3-verify` | 到手身份：访客卡 |

**注意第 2 步的写法**：结果重定向到文件，然后用 `python3` 从 JSON 里取三个值存进变量，再喂给 `configure set`。**全程不手抄密钥**——`SecurityToken` 有几百个字符，肉眼抄必错。

关键参数 `--mode StsToken`（见 `configure-sts-profile.sh`）：

```bash
aliyun configure set --profile sts-test --mode StsToken \
  --access-key-id "$AK" --access-key-secret "$SK" --sts-token "$TOKEN" \
  --region cn-hangzhou
```

漏了这个参数，CLI 不会把令牌传给下游服务，OSS 会回你一句"这把钥匙不存在"。

返回的凭证结构（值已脱敏，实际以 `STS.` 开头）：

```json
{
  "Credentials": {
    "AccessKeyId": "STS.****",
    "AccessKeySecret": "****",
    "SecurityToken": "****",
    "Expiration": "2026-12-10T09:17:05Z"
  }
}
```

> `Expiration` 是 **UTC** 时间，加 8 小时才是北京时间（09:17:05Z = 17:17:05）。从签发到失效正好 15 分钟。

## 三、验证核心：先能用，后失效

![过期报错](screenshots/lab3/05-verification-expired.png)

**当时场景**：同一条 `GetCallerIdentity --profile sts-test` 连跑三次。

- 第 1、2 次：正常返回 `AssumedRoleUser` / `assumed-role/lab-sts-role/week3-verify`
- 第 3 次：`ErrorCode: InvalidSecurityToken.Expired` / `Message: Specified SecurityToken is expired.`

**这张图同时包含"能用"和"过期"**，是临时凭证对比实验的完整答案。

**这就是临时凭证的核心价值**：把"密钥泄露"的损失窗口从"无限期"压缩到"十几分钟"。长期 AK 可不会 15 分钟自己作废。

## 四、反向验证：扫出代码里的硬编码密钥

![gitleaks 扫描结果](screenshots/lab3/06-gitleaks-detected.png)

**当时场景**：在一个测试目录里放 `config.py`（内含假 AK `LTAI5tFAKE...`）和自定义规则 `custom.toml`（见 `detection/aliyun-ak-rule.toml`），跑 gitleaks 扫描。

**结果**：精确抓出 `Finding` / `RuleID: aliyun-ak-custom` / `File: config.py` / `Line: 2` / `leaks found: 1`。

**这里有两个版本坑**（都真实踩过）：

1. **`--no-git` 必须加**：gitleaks 8.30.1 默认按 Git 仓库扫，普通文件夹会被跳过、假报"没发现"
2. **Windows 跨盘符 `cd` 不生效**：`cd D:\gitleaks-lab` 从 C 盘执行无效，还在 C 盘找 `custom.toml`，报 `file not found`——改用全绝对路径

> 练习永远用假密钥。真实 AK 一旦被这类工具扫到并推到公开仓库，就等于公开泄露——这时第一动作是**去云上禁用这把密钥**，不是先查日志。

## 五、清理

![角色已删除](screenshots/lab3/07-cleanup-role-deleted.png)

![用户已删除](screenshots/lab3/08-cleanup-user-deleted.png)

| 资源 | 处理 |
|---|---|
| `lab-sts-test` 用户 | 删除（本身没有永久 AK，无残留密钥） |
| `lab-sts-role` 角色 | 先移除策略，再删除 |
| `ListBucketsOnly` 自定义策略 | 单独删除（不随用户/角色消失） |
| 临时凭证 | 无需处理，15 分钟自动失效 |

删除顺序很重要：**角色要先解绑策略才能删**；自定义策略是账号级对象，**删用户不会带走它**。

---

## 踩坑记录（真实报错与根因）

| 报错 | 根因 | 解决 |
|---|---|---|
| Cloud Shell 弹 `NoPermission / 您没有操作权限` | RAM 用户默认零权限，**包括 Cloud Shell 使用权** | 主账号授予 `AliyunCloudShellFullAccess` |
| 登录页红字"您不是当前站点的用户" | 打开了**国际站** `alibabacloud.com`，账号在中国站 | 用 `shell.aliyun.com`（中国站） |
| `Login timeout / Disconnected` | 当时仍是主账号会话 | 用 RAM 用户重新登录后再开 Cloud Shell |
| `"list-buckets" is not a valid command` | 新版 CLI 不认 ossutil 旧写法 | 改用 `sts GetCallerIdentity` 验证，更贴合主题 |
| `InvalidAccessKeyId ... SecurityToken may be lost` | `configure set` **漏了 `--mode StsToken`** | 补上该参数 |
| `bash: ~aliyun: command not found` + 一串 `JSONDecodeError` | 命令开头多打了 `~`（提示符里的 `~` 不用输入） | 从 `aliyun` 开始输入 |
| `MissingSecurityToken` | 当前激活身份是之前配过、已失效的 `sts-test`，拿它去借身份 | 先切回 RAM 用户身份，或等 Cloud Shell 重建清空配置 |
| 扫描报"没发现密钥" | 缺 `--no-git`，gitleaks 按 Git 仓库扫普通目录 | 加 `--no-git` |
| `open custom.toml: cannot find the file` | `cd D:\...` 跨盘符没生效 | 全部用绝对路径 |

## 面试怎么讲（30 秒版）

> "我做过一个临时凭证的验证实验。场景是给程序授权访问 OSS，但不想发长期 AccessKey。做法是建一个 RAM 角色，信任策略限定只有指定 RAM 用户能扮演，权限策略只给 `oss:ListBuckets`。然后用 RAM 用户调 AssumeRole 换到一对 `STS.` 开头的临时凭证，15 分钟有效期。
>
> 验证分两步：拿到后立刻调 `GetCallerIdentity`，能看到 `IdentityType` 从 `RAMUser` 变成了 `AssumedRoleUser`，Arn 里带 `assumed-role`；等过了有效期再调同一个命令，报 `InvalidSecurityToken.Expired`——证明它真的自动作废。
>
> 中间踩了几个坑，印象最深的是 `configure set` 必须带 `--mode StsToken`，否则 CLI 不把令牌传给下游服务；还有借身份这个动作只能由 RAM 用户发起，主账号调用会失败。另外我还用 gitleaks 演示了一遍硬编码密钥检测，扫出代码里的假 AK 并定位到文件行号。"

## 文件说明

```
lab3-README.md                    本文件
policies/
  ├── sts-role-permissions-policy.json   角色权限策略（只允许 ListBuckets）
  └── sts-role-trust-policy.json         角色信任策略（谁能扮演）
scripts/
  └── configure-sts-profile.sh           自动取密钥并配置 profile（避免手抄）
detection/
  └── aliyun-ak-rule.toml                gitleaks 自定义规则（检测阿里云 AK）
screenshots/lab3/                        关键证据截图 8 张（已脱敏）
```
