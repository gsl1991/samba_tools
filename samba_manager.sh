#!/bin/bash

# ===== 自修复引导：兼容 sh 运行 + CRLF 换行符 =====
[ -z "$BASH_VERSION" ] && exec bash "$0"
head -c 4096 "$0" | grep -q $'\r' && echo "检测到 Windows 换行符 (CRLF)，正在自动转换..." && sed 's/\r$//' "$0" > "$0.tmp" && mv "$0.tmp" "$0" && exec bash "$0"
# ===================================================

#
# Samba 交互式管理工具
# 功能：安装、配置共享、用户管理、服务控制、测试、卸载
# 适用：Debian / Ubuntu 系列（apt）
#

set -o pipefail

# ======================== 颜色定义 ========================
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m' # No Color

# ======================== 全局变量 ========================
SMB_CONF="/etc/samba/smb.conf"
SMB_CONF_BAK="/etc/samba/smb.conf.bak"
DEFAULT_SHARE_DIR="/home/micro/samba_share"
DEFAULT_SHARE_NAME="samba_share"
DEFAULT_SMB_USER="micro"

# ======================== 工具函数 ========================

info()    { echo -e "${BLUE}[信息]${NC} $*"; }
success() { echo -e "${GREEN}[成功]${NC} $*"; }
warn()    { echo -e "${YELLOW}[警告]${NC} $*"; }
error()   { echo -e "${RED}[错误]${NC} $*"; }

# 检查是否为 root
check_root() {
    if [ "$EUID" -ne 0 ]; then
        error "请使用 root 权限运行此脚本（sudo bash $0）"
        exit 1
    fi
}

# 检查 Samba 是否已安装
is_samba_installed() {
    command -v smbd >/dev/null 2>&1
    return $?
}

# 检查服务是否运行
is_smb_active() {
    systemctl is-active --quiet smbd 2>/dev/null
    return $?
}

# 暂停等待用户按回车
pause() {
    echo ""
    read -rp "按回车键返回主菜单..."
}

# 交互式输入（带默认值）
# 用法: input "提示文字" "默认值" 变量名
input() {
    local prompt="$1"
    local default="$2"
    local varname="$3"
    local value

    if [ -n "$default" ]; then
        read -rp "$prompt [默认: $default]: " value
        value="${value:-$default}"
    else
        read -rp "$prompt: " value
    fi
    printf -v "$varname" '%s' "$value"
}

# yes/no 确认，默认 yes
confirm() {
    local prompt="$1"
    local answer
    read -rp "$prompt (y/n) [默认: y]: " answer
    case "${answer,,}" in
        n|no) return 1 ;;
        *) return 0 ;;
    esac
}

# ======================== 1. 安装 Samba ========================
install_samba() {
    clear
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}       安装 Samba 服务${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo ""

    if is_samba_installed; then
        warn "Samba 已经安装，跳过安装步骤。"
        pause
        return
    fi

    info "正在更新软件包列表..."
    apt-get update -qq
    if [ $? -ne 0 ]; then
        error "软件包列表更新失败，请检查网络或 apt 源。"
        pause
        return
    fi

    info "正在安装 Samba 和 smbclient..."
    DEBIAN_FRONTEND=noninteractive apt-get install -y samba smbclient
    if [ $? -ne 0 ]; then
        error "Samba 安装失败。"
        pause
        return
    fi

    success "Samba 安装完成！"

    # 备份原始配置
    if [ ! -f "$SMB_CONF_BAK" ]; then
        cp "$SMB_CONF" "$SMB_CONF_BAK"
        info "已备份原始配置到 $SMB_CONF_BAK"
    fi

    # 设置开机自启
    systemctl enable --now smbd >/dev/null 2>&1
    info "已设置 smbd 开机自启动。"

    # 防火墙
    if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "active"; then
        ufw allow samba >/dev/null 2>&1
        info "已在 ufw 防火墙中放行 Samba。"
    fi

    echo ""
    success "Samba 安装和初始化完成！"
    pause
}

# ======================== 2. 配置共享目录 ========================
configure_share() {
    clear
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}       配置 Samba 共享目录${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo ""

    if ! is_samba_installed; then
        error "Samba 尚未安装，请先执行「安装 Samba」。"
        pause
        return
    fi

    echo "请输入共享配置信息（直接回车使用默认值）："
    echo ""

    input "共享名称（方括号中的标识）" "$DEFAULT_SHARE_NAME" SHARE_NAME
    input "共享目录路径" "$DEFAULT_SHARE_DIR" SHARE_DIR
    input "共享描述（可留空）" "" SHARE_COMMENT

    echo ""
    echo "权限设置："
    echo "  1) 匿名可读写（guest ok = yes, writable = yes）"
    echo "  2) 匿名只读（guest ok = yes, read only = yes）"
    echo "  3) 需要用户认证，可读写（valid users, writable = yes）"
    echo "  4) 需要用户认证，只读（valid users, read only = yes）"
    echo ""
    read -rp "请选择权限模式 [1-4，默认: 1]: " PERM_CHOICE
    PERM_CHOICE="${PERM_CHOICE:-1}"

    local GUEST_OK="yes"
    local READ_ONLY="no"
    local WRITABLE="yes"
    local VALID_USERS_LINE=""

    case "$PERM_CHOICE" in
        1)
            GUEST_OK="yes"; READ_ONLY="no"; WRITABLE="yes"
            ;;
        2)
            GUEST_OK="yes"; READ_ONLY="yes"; WRITABLE="no"
            ;;
        3)
            GUEST_OK="no"; READ_ONLY="no"; WRITABLE="yes"
            input "允许访问的用户名（多个用空格分隔）" "$DEFAULT_SMB_USER" ALLOWED_USERS
            VALID_USERS_LINE="    valid users = $ALLOWED_USERS"
            ;;
        4)
            GUEST_OK="no"; READ_ONLY="yes"; WRITABLE="no"
            input "允许访问的用户名（多个用空格分隔）" "$DEFAULT_SMB_USER" ALLOWED_USERS
            VALID_USERS_LINE="    valid users = $ALLOWED_USERS"
            ;;
        *)
            error "无效的选择，已取消。"
            pause
            return
            ;;
    esac

    # 创建目录
    if [ ! -d "$SHARE_DIR" ]; then
        mkdir -p "$SHARE_DIR"
        info "已创建共享目录: $SHARE_DIR"
    fi

    # 设置目录权限
    if [ "$GUEST_OK" = "yes" ]; then
        chmod -R 777 "$SHARE_DIR"
        chown -R nobody:nogroup "$SHARE_DIR" 2>/dev/null || chown -R nobody:nobody "$SHARE_DIR" 2>/dev/null
        info "目录权限已设置为 777（匿名访问模式）。"
    else
        chmod -R 755 "$SHARE_DIR"
        info "目录权限已设置为 755（用户认证模式）。"
    fi

    # 如果共享名已存在，先删除旧配置块
    if grep -q "^\[$SHARE_NAME\]" "$SMB_CONF"; then
        warn "配置中已存在共享 [$SHARE_NAME]，将被覆盖。"
        # 删除从 [SHARE_NAME] 开始到下一个 [ 或文件末尾的内容
        sed -i "/^\[$SHARE_NAME\]/,/^\[/ { /^\[$SHARE_NAME\]/d; /^\[/!d; }" "$SMB_CONF"
    fi

    # 追加共享配置
    {
        echo ""
        echo "[$SHARE_NAME]"
        [ -n "$SHARE_COMMENT" ] && echo "    comment = $SHARE_COMMENT"
        echo "    path = $SHARE_DIR"
        echo "    browseable = yes"
        echo "    writable = $WRITABLE"
        echo "    read only = $READ_ONLY"
        echo "    guest ok = $GUEST_OK"
        [ -n "$VALID_USERS_LINE" ] && echo "$VALID_USERS_LINE"
        echo "    create mask = 0664"
        echo "    directory mask = 0775"
    } >> "$SMB_CONF"

    info "共享配置已写入 $SMB_CONF"

    # 测试配置语法
    if testparm -s >/dev/null 2>&1; then
        success "配置语法检查通过。"
    else
        error "配置语法有误！请检查。"
        testparm -s 2>&1 | head -20
        pause
        return
    fi

    # 重启服务
    systemctl restart smbd
    if is_smb_active; then
        success "Samba 服务已重启，共享 [$SHARE_NAME] 生效。"
    else
        error "Samba 服务重启失败，请检查日志。"
    fi

    echo ""
    echo -e "${GREEN}共享配置摘要：${NC}"
    echo "  共享名:   $SHARE_NAME"
    echo "  路径:     $SHARE_DIR"
    echo "  权限模式: $PERM_CHOICE"
    echo "  访问地址: \\\\$(hostname -I 2>/dev/null | awk '{print $1}')\\$SHARE_NAME"

    pause
}

# ======================== 3. 管理 Samba 用户 ========================
manage_users() {
    while true; do
        clear
        echo -e "${CYAN}========================================${NC}"
        echo -e "${CYAN}       管理 Samba 用户${NC}"
        echo -e "${CYAN}========================================${NC}"
        echo ""
        echo "  1) 添加 Samba 用户"
        echo "  2) 修改用户密码"
        echo "  3) 删除 Samba 用户"
        echo "  4) 列出所有 Samba 用户"
        echo "  0) 返回主菜单"
        echo ""
        read -rp "请选择操作 [0-4]: " USER_CHOICE

        case "$USER_CHOICE" in
            1)
                echo ""
                input "要添加的用户名" "$DEFAULT_SMB_USER" NEW_USER
                # 检查系统用户是否存在
                if ! id "$NEW_USER" >/dev/null 2>&1; then
                    warn "系统用户 $NEW_USER 不存在。"
                    if confirm "是否创建该系统用户？"; then
                        useradd -m -s /usr/sbin/nologin "$NEW_USER"
                        success "已创建系统用户 $NEW_USER。"
                    else
                        error "已取消。"
                        pause
                        continue
                    fi
                fi
                echo "请为 Samba 用户 $NEW_USER 设置密码："
                smbpasswd -a "$NEW_USER"
                if [ $? -eq 0 ]; then
                    success "Samba 用户 $NEW_USER 添加成功。"
                else
                    error "添加失败。"
                fi
                pause
                ;;
            2)
                echo ""
                input "要修改密码的用户名" "$DEFAULT_SMB_USER" CHG_USER
                if ! pdbedit -L 2>/dev/null | grep -q "^$CHG_USER:"; then
                    error "Samba 用户 $CHG_USER 不存在。"
                    pause
                    continue
                fi
                smbpasswd "$CHG_USER"
                success "密码已更新。"
                pause
                ;;
            3)
                echo ""
                input "要删除的用户名" "" DEL_USER
                if [ -z "$DEL_USER" ]; then
                    error "用户名不能为空。"
                    pause
                    continue
                fi
                if ! pdbedit -L 2>/dev/null | grep -q "^$DEL_USER:"; then
                    error "Samba 用户 $DEL_USER 不存在。"
                    pause
                    continue
                fi
                if confirm "确认删除 Samba 用户 $DEL_USER？"; then
                    smbpasswd -x "$DEL_USER"
                    success "用户 $DEL_USER 已删除。"
                fi
                pause
                ;;
            4)
                echo ""
                info "当前 Samba 用户列表："
                pdbedit -L 2>/dev/null || echo "（无用户或 pdbedit 不可用）"
                pause
                ;;
            0)
                return
                ;;
            *)
                warn "无效选择，请重新输入。"
                sleep 1
                ;;
        esac
    done
}

# ======================== 4. 服务管理 ========================
service_management() {
    while true; do
        clear
        echo -e "${CYAN}========================================${NC}"
        echo -e "${CYAN}       Samba 服务管理${NC}"
        echo -e "${CYAN}========================================${NC}"
        echo ""

        # 显示当前状态
        if is_smb_active; then
            echo -e "  当前状态: ${GREEN}运行中 (active)${NC}"
        else
            echo -e "  当前状态: ${RED}未运行 (inactive)${NC}"
        fi

        # 是否开机自启
        if systemctl is-enabled smbd >/dev/null 2>&1; then
            echo -e "  开机自启: ${GREEN}已启用${NC}"
        else
            echo -e "  开机自启: ${YELLOW}未启用${NC}"
        fi

        echo ""
        echo "  1) 启动服务"
        echo "  2) 停止服务"
        echo "  3) 重启服务"
        echo "  4) 查看服务状态（详细）"
        echo "  5) 启用开机自启"
        echo "  6) 禁用开机自启"
        echo "  7) 查看服务日志（最近 50 行）"
        echo "  0) 返回主菜单"
        echo ""
        read -rp "请选择操作 [0-7]: " SVC_CHOICE

        case "$SVC_CHOICE" in
            1)
                systemctl start smbd
                if is_smb_active; then success "Samba 服务已启动。"; else error "启动失败。"; fi
                pause
                ;;
            2)
                systemctl stop smbd
                success "Samba 服务已停止。"
                pause
                ;;
            3)
                systemctl restart smbd
                if is_smb_active; then success "Samba 服务已重启。"; else error "重启失败。"; fi
                pause
                ;;
            4)
                echo ""
                systemctl status smbd --no-pager -l
                pause
                ;;
            5)
                systemctl enable smbd >/dev/null 2>&1
                success "已启用开机自启。"
                pause
                ;;
            6)
                systemctl disable smbd >/dev/null 2>&1
                success "已禁用开机自启。"
                pause
                ;;
            7)
                echo ""
                journalctl -u smbd -n 50 --no-pager
                pause
                ;;
            0)
                return
                ;;
            *)
                warn "无效选择，请重新输入。"
                sleep 1
                ;;
        esac
    done
}

# ======================== 5. 测试共享访问 ========================
test_share() {
    clear
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}       测试 Samba 共享访问${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo ""

    if ! is_samba_installed; then
        error "Samba 尚未安装。"
        pause
        return
    fi

    if ! command -v smbclient >/dev/null 2>&1; then
        warn "smbclient 未安装，正在安装..."
        apt-get install -y smbclient >/dev/null 2>&1
    fi

    # 1. 服务状态
    echo -e "${BLUE}[1/4] 服务状态检查${NC}"
    if is_smb_active; then
        success "smbd 服务运行中。"
    else
        error "smbd 服务未运行！"
    fi
    echo ""

    # 2. 端口监听
    echo -e "${BLUE}[2/4] 端口监听检查${NC}"
    local PORTS_OK=0
    for port in 139 445; do
        if ss -tlnp 2>/dev/null | grep -q ":$port "; then
            success "TCP $port 端口正在监听。"
            PORTS_OK=$((PORTS_OK+1))
        else
            error "TCP $port 端口未监听！"
        fi
    done
    echo ""

    # 3. 配置语法
    echo -e "${BLUE}[3/4] 配置语法检查${NC}"
    if testparm -s >/dev/null 2>&1; then
        success "smb.conf 语法正确。"
    else
        error "smb.conf 语法有误！"
        testparm -s 2>&1 | head -10
    fi
    echo ""

    # 4. 列出共享
    echo -e "${BLUE}[4/4] 共享列表（匿名）${NC}"
    local LOCAL_IP
    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')
    echo "本机 IP: ${LOCAL_IP:-未知}"
    echo ""
    smbclient -L //localhost -N 2>&1
    if [ $? -eq 0 ]; then
        success "匿名共享列表获取成功。"
    else
        warn "匿名访问失败（可能是配置了需要认证的共享，属正常现象）。"
    fi

    echo ""
    echo -e "${GREEN}测试完成。${NC} 如所有检查项通过，Samba 服务运行正常。"
    echo "从其他机器访问：\\\\${LOCAL_IP}\\共享名"
    pause
}

# ======================== 6. 查看配置 ========================
view_config() {
    clear
    echo -e "${CYAN}========================================${NC}"
    echo -e "${CYAN}       查看 Samba 配置${NC}"
    echo -e "${CYAN}========================================${NC}"
    echo ""

    if [ ! -f "$SMB_CONF" ]; then
        error "配置文件 $SMB_CONF 不存在。"
        pause
        return
    fi

    echo "1) 查看原始配置文件 ($SMB_CONF)"
    echo "2) 查看 testparm 解析后的有效配置"
    echo "0) 返回"
    echo ""
    read -rp "请选择 [0-2]: " VIEW_CHOICE

    case "$VIEW_CHOICE" in
        1)
            echo ""
            cat "$SMB_CONF"
            ;;
        2)
            echo ""
            testparm -s 2>/dev/null || testparm
            ;;
        0)
            return
            ;;
        *)
            warn "无效选择。"
            ;;
    esac
    pause
}

# ======================== 7. 卸载 Samba ========================
uninstall_samba() {
    clear
    echo -e "${RED}========================================${NC}"
    echo -e "${RED}       卸载 Samba 服务${NC}"
    echo -e "${RED}========================================${NC}"
    echo ""

    if ! is_samba_installed; then
        warn "Samba 未安装，无需卸载。"
        pause
        return
    fi

    echo -e "${YELLOW}此操作将：${NC}"
    echo "  - 停止并禁用 smbd 服务"
    echo "  - 卸载 samba 和 smbclient 软件包"
    echo "  - 删除 /etc/samba 配置目录"
    echo "  - 共享目录中的文件不会被删除"
    echo ""

    if ! confirm "确认卸载 Samba？此操作不可撤销"; then
        info "已取消。"
        pause
        return
    fi

    info "停止服务..."
    systemctl stop smbd 2>/dev/null
    systemctl disable smbd 2>/dev/null

    info "卸载软件包..."
    DEBIAN_FRONTEND=noninteractive apt-get purge -y samba samba-common samba-common-bin smbclient 2>/dev/null
    apt-get autoremove -y >/dev/null 2>&1

    info "清理配置目录..."
    rm -rf /etc/samba

    success "Samba 已卸载完成。"
    echo "共享目录（如有）仍保留在原路径，可手动删除。"
    pause
}

# ======================== 主菜单 ========================
main_menu() {
    while true; do
        clear
        echo -e "${CYAN}╔══════════════════════════════════════╗${NC}"
        echo -e "${CYAN}║     Samba 交互式管理工具 v1.0        ║${NC}"
        echo -e "${CYAN}╚══════════════════════════════════════╝${NC}"
        echo ""

        # 状态指示
        if is_samba_installed; then
            echo -e "  Samba 状态: ${GREEN}已安装${NC}"
            if is_smb_active; then
                echo -e "  服务状态:   ${GREEN}运行中${NC}"
            else
                echo -e "  服务状态:   ${RED}未运行${NC}"
            fi
        else
            echo -e "  Samba 状态: ${YELLOW}未安装${NC}"
        fi

        echo ""
        echo "  ┌─────────────────────────────────────┐"
        echo "  │  1. 安装 Samba                      │"
        echo "  │  2. 配置共享目录                    │"
        echo "  │  3. 管理 Samba 用户                 │"
        echo "  │  4. 服务管理（启动/停止/重启）      │"
        echo "  │  5. 测试共享访问                    │"
        echo "  │  6. 查看配置                        │"
        echo "  │  7. 卸载 Samba                      │"
        echo "  │  0. 退出                            │"
        echo "  └─────────────────────────────────────┘"
        echo ""
        read -rp "请选择操作 [0-7]: " MAIN_CHOICE

        case "$MAIN_CHOICE" in
            1) install_samba ;;
            2) configure_share ;;
            3) manage_users ;;
            4) service_management ;;
            5) test_share ;;
            6) view_config ;;
            7) uninstall_samba ;;
            0)
                clear
                echo -e "${GREEN}感谢使用 Samba 交互式管理工具，再见！${NC}"
                exit 0
                ;;
            *)
                warn "无效选择，请重新输入。"
                sleep 1
                ;;
        esac
    done
}

# ======================== 入口 ========================
check_root
main_menu
