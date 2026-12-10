# Lab 0 — Linux 文件权限：最小权限的本地版

> 在 Ubuntu 虚拟机上把"谁能读、谁能写、谁能进这个目录"做穿。它看起来是最基础的一课，但后面所有云上 IAM 的东西都是它的翻译版：**文件权限位 ≈ 策略，文件归属 ≈ 身份，目录的 x 位 ≈ 那个最容易被忘掉的隐含前置权限。**

---

## 1. 背景 / 为什么要先做这个

第 2 周开始学阿里云 RAM，第一天就撞上一个说不通的现象：策略明明写了 `oss:GetObject`，控制台打开文件却提示没权限。原因是控制台在真正读文件之前，还会隐式调一个 `GetObjectAcl`——**你请求的动作之外，还有一个前置动作被悄悄依赖了**。

这个"隐含前置权限"不是云上才有的怪物。在 Linux 里它每天都在发生：文件权限给了 `r`，还是读不到，因为**目录少了 `x`**。所以这一周先把本地这台机器上的权限模型摸清，第 2 周看 RAM 策略时就不会觉得是凭空的规则。

## 2. 环境

| 项 | 值 |
|---|---|
| 宿主 | Windows 11（家庭版，无 Hyper-V，用 VirtualBox） |
| 虚拟化 | VirtualBox 7.2 |
| 客户机 | Ubuntu（无人值守安装，`lab-ubuntu`） |
| 身份 | `vboxuser`（普通用户，密码已知）、`root`（经 `sudo`）、`guest`（新建的对照账号） |

> 家庭版 Windows 在「启用或关闭 Windows 功能」里找不到 Hyper-V 是正常的（本来就没这个功能），真正要确认的是任务管理器里「虚拟化：已启用」。安装过程中满屏 `missing packages`、`Write over TOP` 之类的词也不是报错，是安装脚本内部的步骤名。

## 3. 实验一：文件明明在那儿，就是写不进去

想在家目录下写个文件，`nano p.txt` 打开、输入内容、`Ctrl+O` 保存，底部直接红字：

```
Error writing p.txt: Permission denied
```

回头看这个文件到底是谁的：

```bash
$ ls -l p.txt
-rw-r--r-- 1 root root 0 Dec  9 17:26 p.txt
```

逐段拆开：

| 片段 | 含义 |
|---|---|
| `-` | 普通文件（`d` 才是目录，`l` 是软链接） |
| `rw-` | **属主**（root）可读可写 |
| `r--` | **属组**（root 组）只读 |
| `r--` | **其他人**只读 ← 我就是"其他人" |
| `root root` | 属主 root、属组 root |
| `0` | 文件大小 0 字节 |

结论：文件是 root 建的，`vboxuser` 落在 other 这一档，只有 `r--`。**不是编辑器坏了，也不是路径错了，是身份不对。**

两种正确做法：

```bash
cd ~ && nano mynote.txt      # 写自己家目录里自己的文件
sudo nano p.txt              # 确实必须改 root 的文件，才借 root 身份
```

> 反面教材是 `chmod 777 p.txt`——那是把"权限不够"翻译成"权限全开"，等于为了开一扇门把整面墙拆了。第 2 周在 RAM 里给 `AliyunOSSFullAccess` 就是这个动作的云端版本。

## 4. 实验二：文件权限给足了，还是读不到（重点）

这一步是整周的核心。文件本身已经放开给所有人读：

```bash
echo "pop bin" > /home/vboxuser/z.txt
chmod 644 /home/vboxuser/z.txt     # 所有人可读
```

换成另一个身份去读：

```bash
$ su - guest
$ cat /home/vboxuser/z.txt
cat: /home/vboxuser/z.txt: Permission denied

$ cd /home/vboxuser
bash: cd: /home/vboxuser: Permission denied
```

**连 `cd` 都进不去**，这才是线索。看目录本身：

```bash
$ ls -ld /home/vboxuser
drwxr-x--- 5 vboxuser vboxuser 4096 ...
```

`drwxr-x---`：other 是 `---`，三个权限一个都没有。**目录的 `x` 就是"能不能进门"的钥匙**，没有它，里面文件权限写得再漂亮也没用——路都走不到。

补上这一位：

```bash
$ chmod o+x /home/vboxuser
$ ls -ld /home/vboxuser
drwxr-x--x 5 vboxuser vboxuser 4096 ...
$ su - guest
$ cat /home/vboxuser/z.txt
pop bin                     # 能读了
```

但同目录下 `chmod 600` 的 `secret.txt` 依然读不到：

```bash
$ cat /home/vboxuser/secret.txt
cat: /home/vboxuser/secret.txt: Permission denied
```

### 两层锁模型

```
第一层：目录的 x —— 能不能走到这个文件面前
第二层：文件的 r/w —— 走到了之后能不能打开、能不能改
```

**门开了，保险箱还锁着**。这两层必须分开判断，排障时先问"我卡在哪一层"。第 2 周那个"策略有 GetObject 却读不到"就是同一件事的云上版本：第一层是 `GetObjectAcl`（隐含前置），第二层才是 `GetObject`。

顺手记下另外两个现象（都是"身份不对"的连带结果）：

- guest 身份下敲 `chmod` 报 `command not found`——PATH 里没有 `/usr/sbin`，切回 `vboxuser` 就正常；
- `chmod 755 /home/vboxuser` 报 `Operation not permitted`——不是自己的东西，改不了。

## 5. 权限数字与符号速查

| 数字 | 二进制 | 符号 | 对文件 | 对目录 |
|---|---|---|---|---|
| 4 | 100 | `r--` | 读内容 | 列出里面有什么（`ls`） |
| 2 | 010 | `-w-` | 改内容 | 在里面增删文件（还需 x） |
| 1 | 001 | `--x` | 一般无意义 | **进入 / 穿过（`cd`、访问已知路径）** |
| 6 | 110 | `rw-` | 读写 | — |
| 5 | 101 | `r-x` | 读+执行 | 进入并列出（最常见的目录权限） |
| 7 | 111 | `rwx` | 全权限 | 全权限 |
| 0 | 000 | `---` | 什么都不行 | 连门都进不去 |

- `644` = 属主 `rw-` + 属组 `r--` + 其他 `r--`，普通文件的默认值
- `600` = 只有属主能读写，私密文件（密钥、`~/.ssh/id_rsa`）就是这个
- `700` = 只有属主能进，**Ubuntu 默认的家目录**
- 三段顺序永远是 **属主 → 属组 → 其他人**，别记反

## 6. 复现脚本

`linux/permission-demo.sh` 把实验二的三个场景一次性跑完（建临时目录 + 对照账号，退出时自动清理）：

```bash
bash linux/permission-demo.sh
```

预期输出三行结论：

```
→ 读不到：Permission denied（缺的是目录的 x，不是文件的 r）
→ 能读了：门开了
→ 仍然读不到：文件本身没有 o+r，目录权限管不到它
```

## 7. 踩坑记录

| 现象 | 真实原因 | 处理 |
|---|---|---|
| vim 卡住，输 `:wq` 被当成文字写进文件 | 还在插入模式，`:` 只是普通字符 | 先按 `Esc`（底部 `-- INSERT --` 消失）再 `:q!` |
| `nano` 保存报 `Permission denied` | 文件属主是 root，自己在 other 档只有 `r--` | 换到自己家目录写；必须改就 `sudo nano` |
| 文件 `644` 了，`cat` 还是 denied | 上级目录 other 缺 `x`，进不了门 | `chmod o+x 目录`（或 `chmod 711 目录`） |
| `cd /home/vboxuser` 也 denied | 同上，`cd` 要的就是目录的 `x` | 同上 |
| guest 下 `chmod: command not found` | 非 root 用户 PATH 不含 `/usr/sbin` | 切回原用户，或用 `sudo` |
| `chmod 755 /home/vboxuser` 报 `Operation not permitted` | 不是文件属主，也没有 root | 加 `sudo`，或让属主自己改 |
| `su guest` 后环境变量还是上一个用户的 | `su` 不加载目标用户的环境 | 用 `su - guest`（带横杠） |

## 8. 面试怎么讲（30 秒版）

> "我最先做的是 Linux 文件权限，因为它是 IAM 的本地版。当时遇到一个现象：文件已经 `chmod 644` 给所有人读了，换个账号 `cat` 还是 Permission denied，连 `cd` 都进不去。查 `ls -ld` 才发现家目录是 `700`，other 是 `---`——**目录的 x 才是进门的钥匙，文件权限只管保险箱**。
>
> 补上 `o+x` 之后文件能读了，但同目录 `600` 的私密文件依然读不到，正好说明权限是分层校验的。这件事让我后面看云上策略时能分清两层：为什么策略里有 `oss:GetObject` 还会被拒——因为控制台读文件前先隐式调了 `GetObjectAcl`，第一层就没过。"

## 9. 收尾

- 对照账号 `guest`、临时目录实验后删除（`sudo userdel -r guest`）
- 家目录权限恢复成 `700`，不留"为了一次实验把门敞开"的后门
- 全程本地虚拟机，无任何云资源、无费用

## 文件说明

```
lab0-README.md                    本文件
linux/
  └── permission-demo.sh          两层锁的可复现脚本（目录 x + 文件 r）
screenshots/lab0/                 关键证据截图 5 张
```

| 截图 | 证明什么 |
|---|---|
| `01-ubuntu-install-log.png` | 环境：Ubuntu 无人值守安装，满屏"报错"其实是正常步骤名 |
| `02-nano-permission-denied.png` | 保存被拒：`Error writing p.txt: Permission denied` |
| `03-file-owned-by-root-644.png` | 原因：`-rw-r--r-- root root`，自己只是 other |
| `04-guest-denied-no-x-on-dir.png` | 换身份后 `cat`、`cd` 双双被拒 —— 缺的是目录的 x |
| `05-chmod-o-x-then-read.png` | `drwxr-x--x` 后 z.txt 可读，600 的 secret.txt 仍读不到 |
