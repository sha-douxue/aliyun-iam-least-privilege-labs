#!/usr/bin/env bash
#
# permission-demo.sh — 复现「两层锁」：文件权限给了，目录没 x 照样读不到
#
# 场景：一个 644 的公开文件放在 700 的目录里，另一个身份（other）去读，
#       会先被目录的 x 位挡住；给目录补上 o+x 之后文件能读了，
#       但同目录下 600 的私密文件仍然读不到。
#
# 用法：bash permission-demo.sh
# 依赖：sudo（会临时建一个对照账号，脚本结束不自动删，末尾会打印删除命令）
#
set -euo pipefail

DEMO_USER="${DEMO_USER:-permguest}"
BASE="$(mktemp -d /tmp/perm-demo.XXXXXX)"

cleanup() {
  chmod 700 "$BASE/home" 2>/dev/null || true
  rm -rf "$BASE"
}
trap cleanup EXIT

echo "== 0. 造一个「家目录」，权限 700（和 Ubuntu 默认家目录一致）=="
mkdir -p "$BASE/home"
echo "public note" > "$BASE/home/z.txt"
echo "TOP SECRET"  > "$BASE/home/secret.txt"
chmod 755 "$BASE"              # 上层目录可进入，排除干扰
chmod 644 "$BASE/home/z.txt"   # 文件：所有人可读
chmod 600 "$BASE/home/secret.txt"
chmod 700 "$BASE/home"         # 目录：other 是 ---，没有 x
ls -ld "$BASE/home"
ls -l  "$BASE/home"

echo
echo "== 1. 建对照身份（已存在则复用）=="
if ! id "$DEMO_USER" >/dev/null 2>&1; then
  sudo useradd -m -s /bin/bash "$DEMO_USER"
  echo "已创建 $DEMO_USER"
else
  echo "$DEMO_USER 已存在，直接复用"
fi

echo
echo "== 2. 场景 A：文件 644，但目录缺 x =="
if sudo -u "$DEMO_USER" cat "$BASE/home/z.txt" 2>/dev/null; then
  echo "→ 意外成功，检查目录权限"
else
  echo "→ 读不到：Permission denied（缺的是目录的 x，不是文件的 r）"
fi

echo
echo "== 3. 场景 B：给目录补 o+x =="
chmod o+x "$BASE/home"
ls -ld "$BASE/home"
sudo -u "$DEMO_USER" cat "$BASE/home/z.txt" && echo "→ 能读了：门开了"

echo
echo "== 4. 场景 C：门开了，600 的「保险箱」还是锁着 =="
if sudo -u "$DEMO_USER" cat "$BASE/home/secret.txt" 2>/dev/null; then
  echo "→ 意外成功，检查文件权限"
else
  echo "→ 仍然读不到：文件本身没有 o+r，目录权限管不到它"
fi

echo
echo "== 收尾 =="
echo "临时目录会在退出时删除。"
echo "如需删掉对照账号：sudo userdel -r $DEMO_USER"
