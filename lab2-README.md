# Lab 2 — IAM 过度授权审计与整改

> 安全地"制造一个错误"，再用审计工具和方法把它揪出来修掉：从管理员全权限收紧到最小权限，并用**当事人自己的身份**做正反验证。

---

## 1. 背景 / 为什么要做这个实验

真实企业里，安全团队的一项核心工作是**权限治理**：定期盘点谁有过大权限、哪些权限没在用、把过度授权收回来。企业不会让你拿生产环境练手，所以这个实验自己造一个"问题用户"当靶子：

1. 建一个 RAM 用户，`lab-audit-bad`，故意挂上 `AdministratorAccess`（管理员全权限）——这是审计里最典型的"超级管理员"风险。
2. 用阿里云自带的访问分析 / 权限审计工具去"审"它。
3. 亲手把全权限收紧成最小权限。
4. 用正反两组验证，证明"该有的能力还在、不该有的没了"。
5. 清理所有资源，零负债收尾。

## 2. 目标

| 阶段 | 要证明的事 |
|---|---|
| 审计前 | 用户确实挂着管理员全权限（风险），有截图证据 |
| 工具审计 | 会用访问分析器、权限审计 Beta 这两个官方工具 |
| 整改 | 能按"先解绑、再绑定"的顺序收紧权限 |
| 验证 | 用当事人身份跑：允许的操作成功、越权操作被拒 |
| 收尾 | 用户、策略、分析器全部清理 |

## 3. 审计工具的真实表现（重要认知）

### 3.1 访问分析器

RAM 控制台 →「访问分析」→「分析器」→ 创建"过度授权"类型的分析器，范围选"当前账号"。

**实测结果**：分析器状态从"创建中"变成绿色圆点（创建完成）后，「数据概览」页显示**没有数据**。

![访问分析：新用户无数据](screenshots/lab2/02-analyzer-no-data.png)

这不是配置错误。访问分析依赖历史权限使用记录（ActionTrail 日志），而这个用户是刚建的、从没登录使用过，系统自然没有数据；官方也说明整改建议的数据延迟最长可达 24 小时，且权限审计的跟踪期从 2024-02 才开始。

> **关键认知**：工具没有输出 ≠ 没有问题 ≠ 审计通过。它只是"还没观察到"。不能拿"没数据"当审计结论。

### 3.2 权限审计 Beta

用户详情页 →「权限审计 Beta」页签，页面显示"正在生成权限访问记录，需要较长时间，请耐心等待..."——同样因为新用户没有历史访问记录。

这张表真正的用法是：**看每个权限的"最近访问时间"**。长期没用过的权限就是收紧/删除的候选；用到的权限才保留。类比门禁刷卡记录——哪个门从没刷过，就说明不需要那把钥匙。

## 4. 整改动作（核心）

### 4.1 整改前

用户挂着系统策略 `AdministratorAccess`，几乎可以在账号里做任何事。

![整改前：管理员全权限](screenshots/lab2/01-before-admin-access.png)

### 4.2 收紧策略

按"先解绑、再绑定"的顺序操作：

1. **先**解除 `AdministratorAccess`
2. **再**绑定自建的 `AuditFix_ListBucketsOnly`（只含 `oss:ListBuckets`）

策略见 [`policies/audit-fix-list-buckets-only.json`](policies/audit-fix-list-buckets-only.json)。

> **顺序不能反**：如果先绑最小权限、再解绑全权限，中间会出现权限叠加的窗口期，可能误判"收紧了其实没有"。这和 Lab 1 里的经验一致——权限变更要先减后加。

![整改后：只剩最小权限](screenshots/lab2/03-after-least-privilege.png)

## 5. 验证：一个必须先想明白的坑

### 5.1 错误示范：拿主账号验证

一开始图省事，直接在主账号登录的 Cloud Shell 里跑：

```bash
aliyun oss ls           # 返回 Bucket Number is: 0
aliyun ram ListUsers    # 居然成功列出了用户！
```

第二条"成功"让人以为收紧失败了。其实**这两条结果什么都证明不了**——主账号本来就有一切权限，它列出用户是理所当然的。这就像想验证"员工门禁卡被收了"，却拿老板的万能卡去刷，刷开只证明老板卡厉害。

![错误示范：主账号验证假象](screenshots/lab2/04-wrong-root-verification.png)

### 5.2 正确做法：用当事人自己的身份

权限诊断工具是**事后诊断**（要先发起真实调用触发拒绝，再用诊断密文反查原因），不支持"不调用就模拟验证"。所以只能让 `lab-audit-bad` 自己来跑：

```bash
# 1. 为该用户创建临时 AK，配置成独立 profile
aliyun configure set --profile audit-bad \
  --access-key-id "<该用户的AK_ID>" \
  --access-key-secret "<该用户的AK_Secret>" \
  --region cn-hangzhou

# 2. 正反验证（每条都带 --profile audit-bad）
aliyun oss ls --profile audit-bad          # 预期：成功
aliyun ram ListUsers --profile audit-bad   # 预期：NoPermission
```

**实测结果**：

| 验证 | 命令 | 结果 | 判定 |
|---|---|---|---|
| 允许的操作 | `aliyun oss ls --profile audit-bad` | `Bucket Number is: 0`，无报错 | ✅ 成功 |
| 越权的操作 | `aliyun ram ListUsers --profile audit-bad` | `ErrorCode: NoPermission` | ✅ 成功（报错才对） |

报错详情里还带着 `AuthPrincipalDisplayName: lab-audit-bad`、`Action: ram:ListUsers`、`NoPermissionType: ImplicitDeny`——等于阿里云官方作证：是**这个用户本人**发起的调用，因为没被授予该权限所以被拒绝。

`ImplicitDeny`（隐式拒绝）= "没给就是不给"，这正是最小权限的本质。区别于 Lab 1 里 `public/` 那种策略里明确写了 Deny 的"显式拒绝"。

![正确验证：正反对比](screenshots/lab2/05-correct-verification.png)

### 5.3 另一个坑：占位符与换行

配置 AK 时把文档里的 `<ID>` 尖括号一起粘了进去，且 AK ID 中间混进一个换行，导致：

```
ERROR: invalid header field value for "Authorization"
```

正确写法：尖括号连同内容整体替换成纯值，引号里是一整行、无换行。

## 6. 收尾

三样资源全部清理：RAM 用户（其 AK 随用户删除一并作废）、自定义策略 `AuditFix_ListBucketsOnly`（账号级对象，必须单独删）、分析器 `lab_1`。系统自动建的服务关联角色 `AliyunServiceRoleForAccessAnalyzer` 属于系统资源，不动。

![收尾：策略清空](screenshots/lab2/06-cleanup-policy-cleared.png)

## 7. 面试怎么讲（30 秒版）

> "我做了一个 IAM 过度授权审计实验。我自己造了一个挂管理员全权限的 RAM 用户当靶子，先用阿里云的访问分析器和权限审计 Beta 去审——发现新用户没有历史数据，我意识到工具没数据不等于没问题，不能拿它当结论。然后我按先解绑后绑定的顺序，把全权限换成只含 ListBuckets 的最小策略。验证时踩了个关键的坑：一开始用主账号跑，越权操作居然成功了，后来明白主账号有全部权限，这个验证是假象；必须换成当事人自己的 AK 配 profile 再跑。最后正反两组都通过——允许的操作成功、越权的报 NoPermission，报错里还带着 ImplicitDeny，正好印证最小权限。收尾把用户、策略、分析器都清了。"

**这段话能体现的能力**：审计思维、对工具局限的判断、权限变更顺序、验证身份的重要性、显式/隐式拒绝的理解、收尾清理意识。

---

<details>
<summary>完整截图索引</summary>

| 截图 | 证明什么 |
|---|---|
| `01-before-admin-access.png` | 审计前的风险证据 |
| `02-analyzer-no-data.png` | 工具的局限与正确认知 |
| `03-after-least-privilege.png` | 整改结果 |
| `04-wrong-root-verification.png` | 常见验证误区 |
| `05-correct-verification.png` | 一正一反的完整证据 |
| `06-cleanup-policy-cleared.png` | 零负债闭环 |

</details>
