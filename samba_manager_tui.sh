#!/bin/bash

# ===== 自修复引导：兼容 sh 运行 + CRLF 换行符 =====
[ -z "$BASH_VERSION" ] && exec bash "$0"
head -c 4096 "$0" | grep -q $'\r' && echo "检测到 Windows 换行符 (CRLF)，正在自动转换..." && sed 's/\r$//' "$0" > "$0.tmp" && mv "$0.tmp" "$0" && exec bash "$0"
# ===================================================

#
# Samba 图形化管理工具 (TUI - whiptail)
# 功能：安装、配置共享、用户管理、服务控制、测试、卸载
# 适用：Debian / Ubuntu 系列（apt）
# 依赖：whiptail（通常预装，若无则自动提示安装）
#

set -o pipefail

# ======================== 全局变量 ========================
SMB_CONF="/etc/samba/smb.conf"
SMB_CONF_BAK="/etc/samba/smb.conf.bak"
DEFAULT_SHARE_DIR="/home/micro/samba_share"
DEFAULT_SHARE_NAME="samba_share"
DEFAULT_SMB_USER="micro"
BACKTITLE="Samba 图形化管理工具 v1.0"

# ======================== 依赖检查 ========================
check_deps() {
    if ! command -v whiptail >/dev/null 2>&1; then
        echo "缺少 whiptail，正在安装..."
        apt-get update -qq && apt-get install -y whiptail
        if [ $? -ne 0 ]; then
            echo "安装 whiptail 失败，请手动执行: apt-get install whiptail"
            exit 1
        fi
    fi
}

check_root() {
    if [ "$EUID" -ne 0 ]; then
        whiptail --title "权限不足" --msgbox \
            "请使用 root 权限运行此脚本：\n\nsudo bash $0" 10 50
        exit 1
    fi
}

# ======================== 工具函数 ========================

is_samba_installed() { command -v smbd >/dev/null 2>&1; return $?; }
is_smb_active()    { systemctl is-active --quiet smbd 2>/dev/null; return $?; }

# 状态标签
status_label() {
    if is_samba_installed; then
        if is_smb_active; then
            echo "已安装 | 运行中"
        else
            echo "已安装 | 未运行"
        fi
    else
        echo "未安装"
    fi
}

# 带进度的命令执行（infobox 模拟）
run_with_msg() {
    local title="$1"
    local msg="$2"
    shift 2
    whiptail --title "$title" --infobox "$msg" 8 60
    "$@" >/dev/null 2>&1
    return $?
}

# ======================== 1. 安装 Samba ========================
install_samba() {
    if is_samba_installed; then
        whiptail --title "提示" --msgbox "Samba 已经安装，跳过安装步骤。" 8 50
        return
    fi

    if ! whiptail --title "确认安装" --yesno \
        "即将安装 Samba 及 smbclient，并完成初始化配置。\n\n是否继续？" 10 50; then
        return
    fi

    {
        echo "XXX"
        echo "正在更新软件包列表..."
        echo "XXX"
        apt-get update -qq
        echo "30"
        echo "正在安装 Samba 和 smbclient..."
        echo "XXX"
        DEBIAN_FRONTEND=noninteractive apt-get install -y samba smbclient
        echo "60"
        echo "备份原始配置文件..."
        echo "XXX"
        [ ! -f "$SMB_CONF_BAK" ] && cp "$SMB_CONF" "$SMB_CONF_BAK"
        echo "75"
        echo "设置开机自启动..."
        echo "XXX"
        systemctl enable --now smbd >/dev/null 2>&1
        echo "85"
        echo "配置防火墙..."
        echo "XXX"
        if command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -q "active"; then
            ufw allow samba >/dev/null 2>&1
        fi
        echo "100"
        echo "安装完成！"
        echo "XXX"
        sleep 1
    } | whiptail --title "安装 Samba" --gauge "正在准备..." 10 60 0

    if is_samba_installed; then
        whiptail --title "安装成功" --msgbox \
            "Samba 安装和初始化完成！\n\n- 配置文件: $SMB_CONF\n- 备份文件: $SMB_CONF_BAK\n- 服务已设置开机自启" 12 55
    else
        whiptail --title "安装失败" --msgbox "Samba 安装失败，请检查网络或 apt 源。" 8 50
    fi
}

# ======================== 2. 配置共享目录 ========================
configure_share() {
    if ! is_samba_installed; then
        whiptail --title "错误" --msgbox "Samba 尚未安装，请先执行「安装 Samba」。" 8 50
        return
    fi

    # 共享名
    SHARE_NAME=$(whiptail --title "共享名称" --inputbox \
        "请输入共享名称（方括号中的标识）：" 10 50 "$DEFAULT_SHARE_NAME" 3>&1 1>&2 2>&3)
    [ $? -ne 0 ] && return
    [ -z "$SHARE_NAME" ] && { whiptail --title "错误" --msgbox "共享名不能为空。" 8 40; return; }

    # 共享路径
    SHARE_DIR=$(whiptail --title "共享目录路径" --inputbox \
        "请输入共享目录的完整路径：" 10 55 "$DEFAULT_SHARE_DIR" 3>&1 1>&2 2>&3)
    [ $? -ne 0 ] && return
    [ -z "$SHARE_DIR" ] && { whiptail --title "错误" --msgbox "路径不能为空。" 8 40; return; }

    # 共享描述
    SHARE_COMMENT=$(whiptail --title "共享描述" --inputbox \
        "请输入共享描述（可留空）：" 10 50 "" 3>&1 1>&2 2>&3)
    [ $? -ne 0 ] && return

    # 权限模式（单选）
    PERM_CHOICE=$(whiptail --title "权限模式" --radiolist \
        "请选择共享的权限模式（上下键移动，空格选择）：" 15 60 4 \
        "1" "匿名可读写（guest ok, writable）" ON \
        "2" "匿名只读（guest ok, read only）" OFF \
        "3" "用户认证，可读写（valid users）" OFF \
        "4" "用户认证，只读（valid users）" OFF \
        3>&1 1>&2 2>&3)
    [ $? -ne 0 ] && return

    local GUEST_OK="yes" READ_ONLY="no" WRITABLE="yes" VALID_USERS_LINE=""

    case "$PERM_CHOICE" in
        1) GUEST_OK="yes"; READ_ONLY="no";  WRITABLE="yes" ;;
        2) GUEST_OK="yes"; READ_ONLY="yes"; WRITABLE="no"  ;;
        3)
            GUEST_OK="no"; READ_ONLY="no"; WRITABLE="yes"
            ALLOWED_USERS=$(whiptail --title "允许访问的用户" --inputbox \
                "请输入允许访问的用户名（多个用空格分隔）：" 10 50 "$DEFAULT_SMB_USER" 3>&1 1>&2 2>&3)
            [ $? -ne 0 ] && return
            VALID_USERS_LINE="    valid users = $ALLOWED_USERS"
            ;;
        4)
            GUEST_OK="no"; READ_ONLY="yes"; WRITABLE="no"
            ALLOWED_USERS=$(whiptail --title "允许访问的用户" --inputbox \
                "请输入允许访问的用户名（多个用空格分隔）：" 10 50 "$DEFAULT_SMB_USER" 3>&1 1>&2 2>&3)
            [ $? -ne 0 ] && return
            VALID_USERS_LINE="    valid users = $ALLOWED_USERS"
            ;;
        *) whiptail --title "错误" --msgbox "无效的权限模式。" 8 40; return ;;
    esac

    # 执行配置
    {
        echo "XXX"; echo "创建共享目录..."; echo "XXX"
        mkdir -p "$SHARE_DIR"
        echo "30"
        echo "设置目录权限..."; echo "XXX"
        if [ "$GUEST_OK" = "yes" ]; then
            chmod -R 777 "$SHARE_DIR"
            chown -R nobody:nogroup "$SHARE_DIR" 2>/dev/null || chown -R nobody:nobody "$SHARE_DIR" 2>/dev/null
        else
            chmod -R 755 "$SHARE_DIR"
        fi
        echo "50"
        echo "写入配置文件..."; echo "XXX"
        # 同名共享先删除旧配置
        if grep -q "^\[$SHARE_NAME\]" "$SMB_CONF"; then
            sed -i "/^\[$SHARE_NAME\]/,/^\[/ { /^\[$SHARE_NAME\]/d; /^\[/!d; }" "$SMB_CONF"
        fi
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
        echo "70"
        echo "检查配置语法..."; echo "XXX"
        if ! testparm -s >/dev/null 2>&1; then
            echo "XXX"
            whiptail --title "配置语法错误" --msgbox \
                "smb.conf 语法有误，请检查！\n\n$(testparm -s 2>&1 | head -15)" 18 60
            return
        fi
        echo "85"
        echo "重启 Samba 服务..."; echo "XXX"
        systemctl restart smbd
        echo "100"
        echo "配置完成！"; echo "XXX"
        sleep 1
    } | whiptail --title "配置共享" --gauge "正在配置..." 10 60 0

    local LOCAL_IP
    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')

    whiptail --title "配置成功" --msgbox \
        "共享 [$SHARE_NAME] 配置完成并已生效！\n\n\
路径:     $SHARE_DIR\n\
权限模式: $PERM_CHOICE\n\
访问地址: \\\\${LOCAL_IP}\\$SHARE_NAME\n\n\
Windows 资源管理器输入上述地址即可访问。" 14 60
}

# ======================== 3. 管理 Samba 用户 ========================
manage_users() {
    while true; do
        USER_CHOICE=$(whiptail --title "管理 Samba 用户" --menu \
            "请选择用户管理操作：" 15 55 5 \
            "1" "添加 Samba 用户" \
            "2" "修改用户密码" \
            "3" "删除 Samba 用户" \
            "4" "列出所有 Samba 用户" \
            "0" "返回主菜单" \
            3>&1 1>&2 2>&3)
        [ $? -ne 0 ] && return

        case "$USER_CHOICE" in
            1)
                NEW_USER=$(whiptail --title "添加用户" --inputbox \
                    "请输入要添加的用户名：" 10 45 "$DEFAULT_SMB_USER" 3>&1 1>&2 2>&3)
                [ $? -ne 0 ] && continue
                [ -z "$NEW_USER" ] && { whiptail --title "错误" --msgbox "用户名不能为空。" 8 40; continue; }

                if ! id "$NEW_USER" >/dev/null 2>&1; then
                    if whiptail --title "系统用户不存在" --yesno \
                        "系统用户 $NEW_USER 不存在，是否创建？\n（创建为不可登录的系统用户）" 10 50; then
                        useradd -m -s /usr/sbin/nologin "$NEW_USER"
                    else
                        continue
                    fi
                fi

                # 密码输入（隐藏）
                NEW_PASS=$(whiptail --title "设置密码" --passwordbox \
                    "请为用户 $NEW_USER 设置 Samba 密码：" 10 45 3>&1 1>&2 2>&3)
                [ $? -ne 0 ] && continue
                [ -z "$NEW_PASS" ] && { whiptail --title "错误" --msgbox "密码不能为空。" 8 40; continue; }

                echo -e "$NEW_PASS\n$NEW_PASS" | smbpasswd -a "$NEW_USER" >/dev/null 2>&1
                if [ $? -eq 0 ]; then
                    whiptail --title "成功" --msgbox "Samba 用户 $NEW_USER 添加成功。" 8 45
                else
                    whiptail --title "失败" --msgbox "添加用户失败，请检查。" 8 40
                fi
                ;;
            2)
                CHG_USER=$(whiptail --title "修改密码" --inputbox \
                    "请输入要修改密码的用户名：" 10 45 "$DEFAULT_SMB_USER" 3>&1 1>&2 2>&3)
                [ $? -ne 0 ] && continue
                if ! pdbedit -L 2>/dev/null | grep -q "^$CHG_USER:"; then
                    whiptail --title "错误" --msgbox "Samba 用户 $CHG_USER 不存在。" 8 45
                    continue
                fi
                CHG_PASS=$(whiptail --title "新密码" --passwordbox \
                    "请为用户 $CHG_USER 设置新密码：" 10 45 3>&1 1>&2 2>&3)
                [ $? -ne 0 ] && continue
                echo -e "$CHG_PASS\n$CHG_PASS" | smbpasswd "$CHG_USER" >/dev/null 2>&1
                whiptail --title "成功" --msgbox "用户 $CHG_USER 的密码已更新。" 8 45
                ;;
            3)
                DEL_USER=$(whiptail --title "删除用户" --inputbox \
                    "请输入要删除的 Samba 用户名：" 10 45 "" 3>&1 1>&2 2>&3)
                [ $? -ne 0 ] && continue
                [ -z "$DEL_USER" ] && continue
                if ! pdbedit -L 2>/dev/null | grep -q "^$DEL_USER:"; then
                    whiptail --title "错误" --msgbox "Samba 用户 $DEL_USER 不存在。" 8 45
                    continue
                fi
                if whiptail --title "确认删除" --yesno \
                    "确认删除 Samba 用户 $DEL_USER？\n此操作不可撤销。" 10 45; then
                    smbpasswd -x "$DEL_USER" >/dev/null 2>&1
                    whiptail --title "成功" --msgbox "用户 $DEL_USER 已删除。" 8 40
                fi
                ;;
            4)
                USER_LIST=$(pdbedit -L 2>/dev/null)
                if [ -z "$USER_LIST" ]; then
                    USER_LIST="（暂无 Samba 用户）"
                fi
                whiptail --title "Samba 用户列表" --msgbox "$USER_LIST" 15 55
                ;;
            0) return ;;
        esac
    done
}

# ======================== 4. 服务管理 ========================
service_management() {
    while true; do
        if is_smb_active; then
            SVC_STATUS="运行中 (active)"
        else
            SVC_STATUS="未运行 (inactive)"
        fi
        if systemctl is-enabled smbd >/dev/null 2>&1; then
            SVC_ENABLED="已启用"
        else
            SVC_ENABLED="未启用"
        fi

        SVC_CHOICE=$(whiptail --title "服务管理" --menu \
            "当前状态: $SVC_STATUS\n开机自启: $SVC_ENABLED\n\n请选择操作：" 16 55 8 \
            "1" "启动服务" \
            "2" "停止服务" \
            "3" "重启服务" \
            "4" "查看服务状态（详细）" \
            "5" "启用开机自启" \
            "6" "禁用开机自启" \
            "7" "查看服务日志（最近50行）" \
            "0" "返回主菜单" \
            3>&1 1>&2 2>&3)
        [ $? -ne 0 ] && return

        case "$SVC_CHOICE" in
            1)
                systemctl start smbd
                if is_smb_active; then
                    whiptail --title "成功" --msgbox "Samba 服务已启动。" 8 40
                else
                    whiptail --title "失败" --msgbox "启动失败，请查看日志。" 8 40
                fi
                ;;
            2)
                systemctl stop smbd
                whiptail --title "成功" --msgbox "Samba 服务已停止。" 8 40
                ;;
            3)
                systemctl restart smbd
                if is_smb_active; then
                    whiptail --title "成功" --msgbox "Samba 服务已重启。" 8 40
                else
                    whiptail --title "失败" --msgbox "重启失败，请查看日志。" 8 40
                fi
                ;;
            4)
                whiptail --title "服务状态" --msgbox \
                    "$(systemctl status smbd --no-pager -l 2>&1)" 20 70
                ;;
            5)
                systemctl enable smbd >/dev/null 2>&1
                whiptail --title "成功" --msgbox "已启用开机自启。" 8 40
                ;;
            6)
                systemctl disable smbd >/dev/null 2>&1
                whiptail --title "成功" --msgbox "已禁用开机自启。" 8 40
                ;;
            7)
                whiptail --title "服务日志（最近50行）" --msgbox \
                    "$(journalctl -u smbd -n 50 --no-pager 2>&1)" 25 80
                ;;
            0) return ;;
        esac
    done
}

# ======================== 5. 测试共享访问 ========================
test_share() {
    if ! is_samba_installed; then
        whiptail --title "错误" --msgbox "Samba 尚未安装。" 8 40
        return
    fi

    if ! command -v smbclient >/dev/null 2>&1; then
        whiptail --title "提示" --infobox "正在安装 smbclient..." 8 40
        apt-get install -y smbclient >/dev/null 2>&1
    fi

    local RESULT=""
    local PASS=0 FAIL=0

    # 1. 服务状态
    if is_smb_active; then
        RESULT+="[通过] smbd 服务运行中\n"
        PASS=$((PASS+1))
    else
        RESULT+="[失败] smbd 服务未运行\n"
        FAIL=$((FAIL+1))
    fi

    # 2. 端口
    for port in 139 445; do
        if ss -tlnp 2>/dev/null | grep -q ":$port "; then
            RESULT+="[通过] TCP $port 端口正在监听\n"
            PASS=$((PASS+1))
        else
            RESULT+="[失败] TCP $port 端口未监听\n"
            FAIL=$((FAIL+1))
        fi
    done

    # 3. 配置语法
    if testparm -s >/dev/null 2>&1; then
        RESULT+="[通过] smb.conf 语法正确\n"
        PASS=$((PASS+1))
    else
        RESULT+="[失败] smb.conf 语法有误\n"
        FAIL=$((FAIL+1))
    fi

    # 4. 共享列表
    SHARE_LIST=$(smbclient -L //localhost -N 2>&1)
    if [ $? -eq 0 ]; then
        RESULT+="[通过] 匿名共享列表获取成功\n"
        PASS=$((PASS+1))
    else
        RESULT+="[提示] 匿名访问失败（可能配置了需认证的共享，属正常）\n"
    fi

    local LOCAL_IP
    LOCAL_IP=$(hostname -I 2>/dev/null | awk '{print $1}')

    whiptail --title "测试结果" --msgbox \
        "测试完成！通过: $PASS  失败: $FAIL\n\n\
$RESULT\n\
本机 IP: ${LOCAL_IP:-未知}\n\
访问地址: \\\\${LOCAL_IP}\\共享名" 18 65
}

# ======================== 6. 查看配置 ========================
view_config() {
    if [ ! -f "$SMB_CONF" ]; then
        whiptail --title "错误" --msgbox "配置文件 $SMB_CONF 不存在。" 8 50
        return
    fi

    VIEW_CHOICE=$(whiptail --title "查看配置" --menu \
        "请选择查看方式：" 12 50 3 \
        "1" "原始配置文件 (smb.conf)" \
        "2" "testparm 解析后的有效配置" \
        "0" "返回" \
        3>&1 1>&2 2>&3)
    [ $? -ne 0 ] && return

    case "$VIEW_CHOICE" in
        1)
            whiptail --title "smb.conf" --textbox "$SMB_CONF" 25 80 --scrolltext
            ;;
        2)
            testparm -s > /tmp/smb_effective.conf 2>&1
            whiptail --title "有效配置 (testparm)" --textbox /tmp/smb_effective.conf 25 80 --scrolltext
            rm -f /tmp/smb_effective.conf
            ;;
        0) return ;;
    esac
}

# ======================== 7. 卸载 Samba ========================
uninstall_samba() {
    if ! is_samba_installed; then
        whiptail --title "提示" --msgbox "Samba 未安装，无需卸载。" 8 40
        return
    fi

    if ! whiptail --title "确认卸载" --yesno \
        "此操作将：\n\
  - 停止并禁用 smbd 服务\n\
  - 卸载 samba 和 smbclient\n\
  - 删除 /etc/samba 配置目录\n\
  - 共享目录中的文件不会被删除\n\n\
确认卸载？此操作不可撤销。" 16 55; then
        return
    fi

    {
        echo "XXX"; echo "停止服务..."; echo "XXX"
        systemctl stop smbd 2>/dev/null
        systemctl disable smbd 2>/dev/null
        echo "30"
        echo "卸载软件包..."; echo "XXX"
        DEBIAN_FRONTEND=noninteractive apt-get purge -y samba samba-common samba-common-bin smbclient >/dev/null 2>&1
        apt-get autoremove -y >/dev/null 2>&1
        echo "80"
        echo "清理配置目录..."; echo "XXX"
        rm -rf /etc/samba
        echo "100"
        echo "卸载完成！"; echo "XXX"
        sleep 1
    } | whiptail --title "卸载 Samba" --gauge "正在卸载..." 10 60 0

    whiptail --title "卸载完成" --msgbox \
        "Samba 已卸载完成。\n\n共享目录（如有）仍保留在原路径，可手动删除。" 10 50
}

# ======================== 主菜单 ========================
main_menu() {
    while true; do
        MAIN_CHOICE=$(whiptail --title "主菜单" --backtitle "$BACKTITLE" \
            --menu "当前状态: $(status_label)\n\n请选择操作：" 18 60 8 \
            "1" "安装 Samba" \
            "2" "配置共享目录" \
            "3" "管理 Samba 用户" \
            "4" "服务管理（启动/停止/重启）" \
            "5" "测试共享访问" \
            "6" "查看配置" \
            "7" "卸载 Samba" \
            "0" "退出" \
            3>&1 1>&2 2>&3)

        # 用户按 Cancel/ESC 退出
        if [ $? -ne 0 ]; then
            clear
            echo "感谢使用 Samba 图形化管理工具，再见！"
            exit 0
        fi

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
                echo "感谢使用 Samba 图形化管理工具，再见！"
                exit 0
                ;;
        esac
    done
}

# ======================== 入口 ========================
check_deps
check_root
main_menu
