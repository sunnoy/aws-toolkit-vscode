#!/bin/bash

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo "🔧 正在清除 AWS Toolkit 认证信息..."
echo ""

# 验证函数
check_result() {
    if [ $? -eq 0 ]; then
        echo -e "${GREEN}✅ $1${NC}"
        return 0
    else
        echo -e "${RED}❌ $1${NC}"
        return 1
    fi
}

# 统计清理结果
CLEANED=0
FAILED=0

# 1. 清除 SSO 缓存
echo "1️⃣ 清除 SSO 缓存..."
if [ -d ~/.aws/sso/cache ]; then
    rm -rf ~/.aws/sso/cache/*
    if [ $? -eq 0 ]; then
        # 验证是否为空
        if [ -z "$(ls -A ~/.aws/sso/cache 2>/dev/null)" ]; then
            check_result "SSO 缓存已清空" && ((CLEANED++))
        else
            echo -e "${YELLOW}⚠️  SSO 缓存目录仍存在文件${NC}"
            ((FAILED++))
        fi
    else
        check_result "SSO 缓存清除失败" && ((FAILED++))
    fi
else
    echo -e "${GREEN}✅ SSO 缓存目录不存在（已清理）${NC}"
    ((CLEANED++))
fi

# 2. 清除 VS Code 扩展状态
echo ""
echo "2️⃣ 清除 VS Code 扩展状态..."

# AWS Toolkit
TOOLKIT_DIR="$HOME/Library/Application Support/Code/User/globalStorage/amazonwebservices.aws-toolkit-vscode"
if [ -d "$TOOLKIT_DIR" ]; then
    rm -rf "$TOOLKIT_DIR"
    if [ ! -d "$TOOLKIT_DIR" ]; then
        check_result "AWS Toolkit 扩展状态已删除" && ((CLEANED++))
    else
        check_result "AWS Toolkit 扩展状态删除失败" && ((FAILED++))
    fi
else
    echo -e "${GREEN}✅ AWS Toolkit 扩展状态不存在（已清理）${NC}"
    ((CLEANED++))
fi

# Amazon Q
AMAZONQ_DIR="$HOME/Library/Application Support/Code/User/globalStorage/amazonwebservices.amazon-q-vscode"
if [ -d "$AMAZONQ_DIR" ]; then
    rm -rf "$AMAZONQ_DIR"
    if [ ! -d "$AMAZONQ_DIR" ]; then
        check_result "Amazon Q 扩展状态已删除" && ((CLEANED++))
    else
        check_result "Amazon Q 扩展状态删除失败" && ((FAILED++))
    fi
else
    echo -e "${GREEN}✅ Amazon Q 扩展状态不存在（已清理）${NC}"
    ((CLEANED++))
fi

# 3. 清除钥匙串（需要管理员密码）
echo ""
echo "3️⃣ 清除钥匙串（需要输入管理员密码）..."

# 检查钥匙串条目的函数
check_keychain_item() {
    local label=$1
    local service=$2
    if [ -n "$service" ]; then
        security find-generic-password -s "$service" &>/dev/null
    else
        security find-generic-password -l "$label" &>/dev/null
    fi
}

# 清除并验证钥匙串条目
KEYCHAIN_CLEANED=0
KEYCHAIN_FAILED=0

# codecatalyst.pat.* (按标签查找)
if check_keychain_item "codecatalyst.pat.*" ""; then
    security delete-generic-password -l "codecatalyst.pat.*" 2>/dev/null
    if ! check_keychain_item "codecatalyst.pat.*" ""; then
        check_result "钥匙串：codecatalyst.pat.* 已删除" && ((KEYCHAIN_CLEANED++))
    else
        echo -e "${YELLOW}⚠️  钥匙串：codecatalyst.pat.* 删除失败（可能需要手动删除）${NC}"
        ((KEYCHAIN_FAILED++))
    fi
else
    echo -e "${GREEN}✅ 钥匙串：codecatalyst.pat.* 不存在（已清理）${NC}"
    ((KEYCHAIN_CLEANED++))
fi

# aws-toolkit-vscode (按服务查找)
if check_keychain_item "" "aws-toolkit-vscode"; then
    security delete-generic-password -s "aws-toolkit-vscode" 2>/dev/null
    if ! check_keychain_item "" "aws-toolkit-vscode"; then
        check_result "钥匙串：aws-toolkit-vscode 已删除" && ((KEYCHAIN_CLEANED++))
    else
        echo -e "${YELLOW}⚠️  钥匙串：aws-toolkit-vscode 删除失败（可能需要手动删除）${NC}"
        ((KEYCHAIN_FAILED++))
    fi
else
    echo -e "${GREEN}✅ 钥匙串：aws-toolkit-vscode 不存在（已清理）${NC}"
    ((KEYCHAIN_CLEANED++))
fi

# amazon-q-vscode (按服务查找)
if check_keychain_item "" "amazon-q-vscode"; then
    security delete-generic-password -s "amazon-q-vscode" 2>/dev/null
    if ! check_keychain_item "" "amazon-q-vscode"; then
        check_result "钥匙串：amazon-q-vscode 已删除" && ((KEYCHAIN_CLEANED++))
    else
        echo -e "${YELLOW}⚠️  钥匙串：amazon-q-vscode 删除失败（可能需要手动删除）${NC}"
        ((KEYCHAIN_FAILED++))
    fi
else
    echo -e "${GREEN}✅ 钥匙串：amazon-q-vscode 不存在（已清理）${NC}"
    ((KEYCHAIN_CLEANED++))
fi

# 4. 清除 Language Server 缓存（重要：可能包含限制状态）
echo ""
echo "4️⃣ 清除 Language Server 缓存..."
LSP_CACHE_DIR="$HOME/Library/Application Support/Code/User/globalStorage/amazonwebservices.amazon-q-vscode/lsp"
if [ -d "$LSP_CACHE_DIR" ]; then
    rm -rf "$LSP_CACHE_DIR"
    if [ ! -d "$LSP_CACHE_DIR" ]; then
        check_result "Language Server 缓存已删除" && ((CLEANED++))
    else
        check_result "Language Server 缓存删除失败" && ((FAILED++))
    fi
else
    echo -e "${GREEN}✅ Language Server 缓存不存在（已清理）${NC}"
    ((CLEANED++))
fi

# 5. 检查 CodeWhisperer 限制状态文件
echo ""
echo "5️⃣ 检查 CodeWhisperer 限制状态..."
CODEWHISPERER_STATE_DIR="$HOME/Library/Application Support/Code/User/globalStorage/amazonwebservices.amazon-q-vscode"
if [ -d "$CODEWHISPERER_STATE_DIR" ]; then
    # 查找可能包含限制状态的 JSON 文件
    FOUND_LIMIT_FILES=0
    find "$CODEWHISPERER_STATE_DIR" -name "*.json" -type f 2>/dev/null | while read file; do
        if grep -q "isFreeTierLimitReached\|monthlyQuota\|limitReached" "$file" 2>/dev/null; then
            echo -e "${YELLOW}   发现可能包含限制状态的文件: ${file}${NC}"
            ((FOUND_LIMIT_FILES++))
        fi
    done
    if [ $FOUND_LIMIT_FILES -eq 0 ]; then
        echo -e "${GREEN}✅ 未发现限制状态文件（扩展目录删除时会一并清除）${NC}"
    else
        echo -e "${YELLOW}⚠️  发现 $FOUND_LIMIT_FILES 个可能包含限制状态的文件${NC}"
        echo -e "${YELLOW}   这些文件会在删除扩展目录时一并清除${NC}"
    fi
    ((CLEANED++))
else
    echo -e "${GREEN}✅ CodeWhisperer 状态目录不存在（已清理）${NC}"
    ((CLEANED++))
fi

# 最终验证报告
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "📊 清理验证报告"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo ""

# 文件系统清理结果
echo "📁 文件系统清理："
if [ $FAILED -eq 0 ]; then
    echo -e "   ${GREEN}✅ 所有文件已成功清理 ($CLEANED/6)${NC}"
else
    echo -e "   ${YELLOW}⚠️  部分文件清理失败 (成功: $CLEANED, 失败: $FAILED)${NC}"
fi

# 钥匙串清理结果
echo ""
echo "🔐 钥匙串清理："
if [ $KEYCHAIN_FAILED -eq 0 ]; then
    echo -e "   ${GREEN}✅ 所有钥匙串条目已清理 ($KEYCHAIN_CLEANED/3)${NC}"
else
    echo -e "   ${YELLOW}⚠️  部分钥匙串条目清理失败 (成功: $KEYCHAIN_CLEANED, 失败: $KEYCHAIN_FAILED)${NC}"
    echo -e "   ${YELLOW}   提示：请手动打开'钥匙串访问'应用检查并删除${NC}"
fi

# 总体结果
echo ""
if [ $FAILED -eq 0 ] && [ $KEYCHAIN_FAILED -eq 0 ]; then
    echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${GREEN}✅ 清理完成！所有资源已成功清除${NC}"
    echo -e "${GREEN}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
else
    echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
    echo -e "${YELLOW}⚠️  清理完成，但部分资源可能需要手动处理${NC}"
    echo -e "${YELLOW}━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━${NC}"
fi

echo ""
echo "💡 后续操作："
echo "   1. 如果使用 IAM 认证，需手动编辑 ~/.aws/credentials"
echo "   2. 完全退出 VS Code（Cmd + Q，不是关闭窗口）"
echo "   3. 等待 2-3 分钟（让服务器端 session 过期）"
echo "   4. 重新打开 VS Code"
echo "   5. 在 VS Code 中执行：Cmd + Shift + P -> Developer: Reload Window"
echo "   6. 重新打开扩展，使用新账号登录"
echo ""
echo "⚠️  如果仍然提示 'Monthly request limit reached'："
echo "   1. 确保完全退出并重新打开 VS Code"
echo "   2. 检查是否真的使用了新账号（AWS: Show Connection Details）"
echo "   3. 清除工作区状态：rm -rf ~/Library/Application\\ Support/Code/User/workspaceStorage/*"
echo "   4. 如果问题持续，可能是服务器端限制，需要联系 AWS 支持"