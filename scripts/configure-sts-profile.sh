#!/usr/bin/env bash
# 自动取临时凭证并配置 profile，避免手抄几百个字符的 SecurityToken。
#
# 前置：
#   1. 已在 Cloud Shell 用 RAM 用户登录（不能是主账号）
#   2. RAM 用户挂了 AliyunSTSAssumeRoleAccess
#   3. 角色 lab-sts-role 已存在，信任策略允许该用户扮演
#
# 用法：把 ROLE_ARN 改成你的角色 ARN 后执行

set -euo pipefail

ROLE_ARN="acs:ram::REPLACE_WITH_YOUR_ACCOUNT_ID:role/lab-sts-role"
PROFILE="sts-test"
REGION="cn-hangzhou"
DURATION=900   # 15 分钟

# 0. 先确认出发身份是 RAM 用户（主账号无法 AssumeRole）
echo "== 当前身份 =="
aliyun sts get-caller-identity

# 1. 换取临时凭证，写入临时文件
aliyun sts AssumeRole \
  --RoleArn "$ROLE_ARN" \
  --RoleSessionName "week3-verify" \
  --DurationSeconds "$DURATION" > /tmp/sts.json

# 2. 用 python 从 JSON 里取三个值（不手抄）
AK=$(python3 -c "import json;print(json.load(open('/tmp/sts.json'))['Credentials']['AccessKeyId'])")
SK=$(python3 -c "import json;print(json.load(open('/tmp/sts.json'))['Credentials']['AccessKeySecret'])")
TOKEN=$(python3 -c "import json;print(json.load(open('/tmp/sts.json'))['Credentials']['SecurityToken'])")
EXP=$(python3 -c "import json;print(json.load(open('/tmp/sts.json'))['Credentials']['Expiration'])")

# 3. 配置 profile —— --mode StsToken 不能少，否则 CLI 不向下游传令牌
aliyun configure set --profile "$PROFILE" --mode StsToken \
  --access-key-id "$AK" --access-key-secret "$SK" --sts-token "$TOKEN" \
  --region "$REGION"

# 4. 只打印非敏感信息（便于安全截图）
echo "== 凭证已配置 =="
echo "AccessKeyId 前缀: ${AK:0:4}...   (以 STS. 开头即临时凭证)"
echo "Expiration (UTC): $EXP"
echo
echo "== 验证是否已变成角色身份 =="
aliyun sts GetCallerIdentity --profile "$PROFILE"

# 5. 清理本地临时文件（凭证早已存在 profile 里，这份 JSON 不需要留）
rm -f /tmp/sts.json
