#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""
Samba 图形化管理工具 (Desktop GUI)
基于 Python Tkinter，功能：安装、配置共享、用户管理、服务控制、测试、卸载
适用：Debian / Ubuntu 系列（apt），需桌面环境
运行：sudo python3 samba_gui.py
"""

import os
import sys
import subprocess
import threading

# ===== 自动检测并安装 python3-tk（必须在 import tkinter 之前）=====
try:
    import tkinter
except ImportError:
    print("检测到缺少 python3-tk，正在自动安装...")
    install_cmd = "apt-get update -qq && apt-get install -y python3-tk"
    is_root = False
    try:
        is_root = os.geteuid() == 0
    except AttributeError:
        is_root = False
    if is_root:
        rc = os.system(install_cmd)
    else:
        print("需要 root 权限安装依赖，正在请求提权...")
        try:
            rc = os.system("pkexec bash -c '" + install_cmd + "'")
        except Exception:
            rc = 1
    if rc != 0:
        print("错误：python3-tk 安装失败，请手动执行：")
        print("  sudo apt-get install python3-tk")
        sys.exit(1)
    print("python3-tk 安装完成，正在重新启动...")
    os.execvp(sys.executable, [sys.executable] + sys.argv)
# ==================================================================

import tkinter as tk
from tkinter import ttk, scrolledtext, messagebox

# ======================== 全局配置 ========================
SMB_CONF = "/etc/samba/smb.conf"
SMB_CONF_BAK = "/etc/samba/smb.conf.bak"
DEFAULT_SHARE_DIR = "/home/micro/samba_share"
DEFAULT_SHARE_NAME = "samba_share"
DEFAULT_SMB_USER = "micro"

APP_TITLE = "Samba 图形化管理工具 v1.0"
APP_SIZE = "960x680"

# 配色
COLOR_BG = "#f0f2f5"
COLOR_SIDEBAR = "#2c3e50"
COLOR_SIDEBAR_ACTIVE = "#3498db"
COLOR_SIDEBAR_HOVER = "#34495e"
COLOR_TEXT_LIGHT = "#ecf0f1"
COLOR_TEXT_DARK = "#2c3e50"
COLOR_STATUS_BAR = "#bdc3c7"
COLOR_LOG_BG = "#1e1e1e"
COLOR_LOG_FG = "#d4d4d4"


# ======================== 工具函数 ========================
def run_cmd(cmd, shell=True, timeout=300):
    """执行 shell 命令，返回 (returncode, stdout, stderr)"""
    try:
        result = subprocess.run(
            cmd, shell=shell, capture_output=True, text=True, timeout=timeout
        )
        return result.returncode, result.stdout, result.stderr
    except subprocess.TimeoutExpired:
        return -1, "", "命令执行超时"
    except Exception as e:
        return -1, "", str(e)


def is_samba_installed():
    return os.path.exists("/usr/sbin/smbd") or run_cmd("command -v smbd")[0] == 0


def is_smb_active():
    return run_cmd("systemctl is-active --quiet smbd")[0] == 0


def is_smb_enabled():
    return run_cmd("systemctl is-enabled smbd")[0] == 0


def get_local_ip():
    rc, out, _ = run_cmd("hostname -I 2>/dev/null | awk '{print $1}'")
    return out.strip() if out.strip() else "未知"


def check_root():
    return os.geteuid() == 0


# ======================== 主应用类 ========================
class SambaGUI:
    def __init__(self, root):
        self.root = root
        self.root.title(APP_TITLE)
        self.root.geometry(APP_SIZE)
        self.root.minsize(820, 580)
        self.root.configure(bg=COLOR_BG)

        # 尝试设置中文字体
        self.setup_fonts()

        # 构建界面
        self.build_ui()

        # 初始状态刷新
        self.refresh_status()

    def setup_fonts(self):
        """尝试设置支持中文的字体"""
        try:
            # 常见中文字体列表
            fonts = ["WenQuanYi Micro Hei", "Noto Sans CJK SC", "Noto Sans CJK",
                     "Source Han Sans CN", "Microsoft YaHei", "SimHei", "Sans"]
            available = tk.font.families()
            for f in fonts:
                if f in available:
                    self.font_family = f
                    break
            else:
                self.font_family = "Sans"
        except Exception:
            self.font_family = "Sans"

        self.font_normal = (self.font_family, 10)
        self.font_title = (self.font_family, 14, "bold")
        self.font_subtitle = (self.font_family, 11, "bold")
        self.font_small = (self.font_family, 9)
        self.font_mono = ("Monospace", 9)

        # 设置 ttk 样式
        style = ttk.Style()
        try:
            style.theme_use("clam")
        except tk.TclError:
            pass
        style.configure("TButton", font=self.font_normal, padding=6)
        style.configure("TLabel", font=self.font_normal)
        style.configure("TEntry", padding=4)
        style.configure("TCombobox", padding=4)
        style.configure("TLabelframe.Label", font=self.font_subtitle)
        style.configure("Treeview", font=self.font_small, rowheight=24)
        style.configure("Treeview.Heading", font=self.font_subtitle)

    def build_ui(self):
        # ===== 顶部标题栏 =====
        title_bar = tk.Frame(self.root, bg=COLOR_SIDEBAR_ACTIVE, height=50)
        title_bar.pack(fill="x", side="top")
        title_bar.pack_propagate(False)
        tk.Label(
            title_bar, text=APP_TITLE, bg=COLOR_SIDEBAR_ACTIVE,
            fg="white", font=self.font_title
        ).pack(side="left", padx=20)

        # ===== 主体区域 =====
        main_area = tk.Frame(self.root, bg=COLOR_BG)
        main_area.pack(fill="both", expand=True)

        # 左侧导航
        self.sidebar = tk.Frame(main_area, bg=COLOR_SIDEBAR, width=180)
        self.sidebar.pack(side="left", fill="y")
        self.sidebar.pack_propagate(False)

        # 右侧内容
        self.content = tk.Frame(main_area, bg=COLOR_BG)
        self.content.pack(side="left", fill="both", expand=True, padx=10, pady=10)

        # 导航按钮
        self.nav_buttons = {}
        nav_items = [
            ("install", "安装 Samba", "🔧"),
            ("share", "配置共享", "📁"),
            ("users", "用户管理", "👤"),
            ("service", "服务管理", "⚙️"),
            ("test", "测试访问", "🔍"),
            ("config", "查看配置", "📋"),
            ("uninstall", "卸载 Samba", "🗑️"),
        ]

        tk.Label(
            self.sidebar, text="功能菜单", bg=COLOR_SIDEBAR,
            fg=COLOR_TEXT_LIGHT, font=self.font_subtitle
        ).pack(pady=(15, 10))

        for key, text, icon in nav_items:
            btn = tk.Button(
                self.sidebar, text=f"  {icon}  {text}",
                bg=COLOR_SIDEBAR, fg=COLOR_TEXT_LIGHT,
                activebackground=COLOR_SIDEBAR_HOVER, activeforeground="white",
                font=self.font_normal, relief="flat", cursor="hand2",
                anchor="w", padx=15, pady=8,
                command=lambda k=key: self.show_page(k)
            )
            btn.pack(fill="x", padx=5, pady=1)
            self.nav_buttons[key] = btn

        # 退出按钮
        tk.Button(
            self.sidebar, text="  🚪  退出",
            bg="#c0392b", fg="white",
            activebackground="#e74c3c", activeforeground="white",
            font=self.font_normal, relief="flat", cursor="hand2",
            anchor="w", padx=15, pady=8, command=self.root.quit
        ).pack(fill="x", padx=5, pady=(20, 10), side="bottom")

        # ===== 内容页面 =====
        self.pages = {}
        self.create_install_page()
        self.create_share_page()
        self.create_users_page()
        self.create_service_page()
        self.create_test_page()
        self.create_config_page()
        self.create_uninstall_page()

        # ===== 底部日志区 =====
        log_frame = tk.LabelFrame(
            self.root, text="运行日志", bg=COLOR_BG,
            fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=5, pady=5
        )
        log_frame.pack(fill="x", side="bottom", padx=10, pady=(0, 5))

        self.log_text = scrolledtext.ScrolledText(
            log_frame, height=8, bg=COLOR_LOG_BG, fg=COLOR_LOG_FG,
            font=self.font_mono, relief="sunken", bd=1, wrap="word"
        )
        self.log_text.pack(fill="x")
        self.log_text.config(state="disabled")

        # ===== 状态栏 =====
        self.status_bar = tk.Frame(self.root, bg=COLOR_STATUS_BAR, height=28)
        self.status_bar.pack(fill="x", side="bottom")
        self.status_bar.pack_propagate(False)

        self.status_label = tk.Label(
            self.status_bar, text="就绪", bg=COLOR_STATUS_BAR,
            fg=COLOR_TEXT_DARK, font=self.font_small, anchor="w"
        )
        self.status_label.pack(side="left", padx=10)

        self.samba_status_label = tk.Label(
            self.status_bar, text="", bg=COLOR_STATUS_BAR,
            fg=COLOR_TEXT_DARK, font=self.font_small
        )
        self.samba_status_label.pack(side="right", padx=10)

        # 默认显示安装页（必须在 log_text 创建之后）
        self.current_page = None
        self.show_page("install")

    # ======================== 页面切换 ========================
    def show_page(self, page_key):
        if self.current_page:
            self.pages[self.current_page].pack_forget()
            # 重置导航按钮颜色
            for k, btn in self.nav_buttons.items():
                btn.config(bg=COLOR_SIDEBAR)

        self.pages[page_key].pack(fill="both", expand=True)
        self.nav_buttons[page_key].config(bg=COLOR_SIDEBAR_ACTIVE)
        self.current_page = page_key
        self.log(f"切换到页面: {page_key}")

        # 某些页面切换时刷新数据
        if page_key == "service":
            self.refresh_service_page()
        elif page_key == "users":
            self.refresh_user_list()
        elif page_key == "config":
            self.refresh_config_page()

    # ======================== 日志输出 ========================
    def log(self, msg, level="INFO"):
        if not hasattr(self, "log_text") or self.log_text is None:
            return
        self.log_text.config(state="normal")
        import datetime
        ts = datetime.datetime.now().strftime("%H:%M:%S")
        color_map = {"INFO": "#5dade2", "SUCCESS": "#58d68d",
                     "WARN": "#f5b041", "ERROR": "#ec7063"}
        tag = f"level_{level}"
        self.log_text.tag_config(tag, foreground=color_map.get(level, COLOR_LOG_FG))
        self.log_text.insert("end", f"[{ts}] ", "ts")
        self.log_text.tag_config("ts", foreground="#7f8c8d")
        self.log_text.insert("end", f"[{level}] ", tag)
        self.log_text.insert("end", f"{msg}\n")
        self.log_text.see("end")
        self.log_text.config(state="disabled")
        self.root.update_idletasks()

    def set_status(self, msg):
        self.status_label.config(text=msg)
        self.root.update_idletasks()

    def refresh_status(self):
        """刷新状态栏的 Samba 状态"""
        parts = []
        if is_samba_installed():
            parts.append("Samba: 已安装")
            parts.append(f"服务: {'运行中' if is_smb_active() else '未运行'}")
            parts.append(f"自启: {'已启用' if is_smb_enabled() else '未启用'}")
        else:
            parts.append("Samba: 未安装")
        parts.append(f"IP: {get_local_ip()}")
        self.samba_status_label.config(text="  |  ".join(parts))

    # ======================== 异步执行命令 ========================
    def run_async(self, func, callback=None):
        """在后台线程执行函数，避免阻塞 UI"""
        def worker():
            result = func()
            if callback:
                self.root.after(0, lambda: callback(result))
        threading.Thread(target=worker, daemon=True).start()

    # ======================== 1. 安装页面 ========================
    def create_install_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["install"] = page

        tk.Label(page, text="安装 Samba 服务", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        info_frame = tk.LabelFrame(page, text="安装说明", bg=COLOR_BG,
                                    fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=15, pady=10)
        info_frame.pack(fill="x", pady=5)

        info_text = (
            "本工具将完成以下操作：\n"
            "  1. 更新 apt 软件包列表\n"
            "  2. 安装 samba 和 smbclient\n"
            "  3. 备份原始配置文件 smb.conf.bak\n"
            "  4. 设置 smbd 开机自启动\n"
            "  5. 配置 ufw 防火墙放行 Samba（如已启用）\n\n"
            "适用系统：Debian / Ubuntu 系列"
        )
        tk.Label(info_frame, text=info_text, font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK, justify="left").pack(anchor="w")

        # 进度条
        self.install_progress = ttk.Progressbar(page, mode="determinate", length=400)
        self.install_progress.pack(pady=20)

        self.install_status = tk.Label(page, text="", font=self.font_normal,
                                        bg=COLOR_BG, fg=COLOR_TEXT_DARK)
        self.install_status.pack(pady=5)

        btn_frame = tk.Frame(page, bg=COLOR_BG)
        btn_frame.pack(pady=15)

        self.install_btn = ttk.Button(btn_frame, text="开始安装", command=self.do_install)
        self.install_btn.pack(side="left", padx=10)

        ttk.Button(btn_frame, text="刷新状态", command=self.refresh_status).pack(side="left", padx=10)

    def do_install(self):
        if is_samba_installed():
            messagebox.showinfo("提示", "Samba 已经安装，无需重复安装。")
            return

        if not messagebox.askyesno("确认安装", "即将安装 Samba，是否继续？"):
            return

        self.install_btn.config(state="disabled")
        self.install_progress["value"] = 0
        self.set_status("正在安装 Samba...")

        def install_worker():
            steps = [
                (10, "正在更新软件包列表...", "apt-get update -qq"),
                (40, "正在安装 Samba 和 smbclient...",
                 "DEBIAN_FRONTEND=noninteractive apt-get install -y samba smbclient"),
                (60, "备份原始配置文件...",
                 f"[ ! -f {SMB_CONF_BAK} ] && cp {SMB_CONF} {SMB_CONF_BAK}"),
                (75, "设置开机自启动...", "systemctl enable --now smbd"),
                (90, "配置防火墙...",
                 "command -v ufw >/dev/null 2>&1 && ufw status | grep -q active && ufw allow samba || true"),
            ]
            for pct, msg, cmd in steps:
                self.root.after(0, lambda m=msg, p=pct: (
                    self.install_status.config(text=m),
                    self.install_progress.configure(value=p),
                    self.log(m)
                ))
                rc, out, err = run_cmd(cmd)
                if rc != 0 and err:
                    self.root.after(0, lambda e=err: self.log(e, "ERROR"))

            self.root.after(0, lambda: (
                self.install_progress.configure(value=100),
                self.install_status.config(text="安装完成！"),
                self.log("Samba 安装完成", "SUCCESS"),
                self.install_btn.config(state="normal"),
                self.set_status("就绪"),
                self.refresh_status()
            ))
            if is_samba_installed():
                self.root.after(0, lambda: messagebox.showinfo("安装成功",
                    "Samba 安装和初始化完成！\n\n"
                    f"配置文件: {SMB_CONF}\n"
                    f"备份文件: {SMB_CONF_BAK}"))
            else:
                self.root.after(0, lambda: messagebox.showerror("安装失败",
                    "Samba 安装失败，请查看日志或检查网络。"))

        threading.Thread(target=install_worker, daemon=True).start()

    # ======================== 2. 配置共享页面 ========================
    def create_share_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["share"] = page

        tk.Label(page, text="配置 Samba 共享目录", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        form = tk.LabelFrame(page, text="共享参数", bg=COLOR_BG,
                             fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=15, pady=10)
        form.pack(fill="x", pady=5)

        # 共享名
        tk.Label(form, text="共享名称：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=0, column=0, sticky="e", pady=5, padx=5)
        self.share_name = tk.StringVar(value=DEFAULT_SHARE_NAME)
        ttk.Entry(form, textvariable=self.share_name, width=35).grid(row=0, column=1, sticky="w", pady=5)

        # 路径
        tk.Label(form, text="共享目录路径：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=1, column=0, sticky="e", pady=5, padx=5)
        self.share_path = tk.StringVar(value=DEFAULT_SHARE_DIR)
        ttk.Entry(form, textvariable=self.share_path, width=45).grid(row=1, column=1, sticky="w", pady=5)

        # 描述
        tk.Label(form, text="共享描述：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=2, column=0, sticky="e", pady=5, padx=5)
        self.share_comment = tk.StringVar(value="")
        ttk.Entry(form, textvariable=self.share_comment, width=45).grid(row=2, column=1, sticky="w", pady=5)

        # 权限模式
        tk.Label(form, text="权限模式：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=3, column=0, sticky="e", pady=5, padx=5)
        self.perm_mode = tk.StringVar(value="1")
        perm_frame = tk.Frame(form, bg=COLOR_BG)
        perm_frame.grid(row=3, column=1, sticky="w", pady=5)
        perms = [
            ("1", "匿名可读写"),
            ("2", "匿名只读"),
            ("3", "用户认证，可读写"),
            ("4", "用户认证，只读"),
        ]
        for val, text in perms:
            ttk.Radiobutton(perm_frame, text=text, variable=self.perm_mode,
                            value=val, command=self.update_perm_ui).pack(anchor="w", pady=2)

        # 允许用户（仅认证模式显示）
        self.allowed_users_label = tk.Label(form, text="允许访问的用户：", font=self.font_normal,
                                              bg=COLOR_BG, fg=COLOR_TEXT_DARK)
        self.allowed_users_label.grid(row=4, column=0, sticky="e", pady=5, padx=5)
        self.allowed_users = tk.StringVar(value=DEFAULT_SMB_USER)
        self.allowed_users_entry = ttk.Entry(form, textvariable=self.allowed_users, width=35)
        self.allowed_users_entry.grid(row=4, column=1, sticky="w", pady=5)
        self.update_perm_ui()

        # 按钮
        btn_frame = tk.Frame(page, bg=COLOR_BG)
        btn_frame.pack(pady=15)
        ttk.Button(btn_frame, text="应用配置", command=self.do_configure_share).pack(side="left", padx=10)
        ttk.Button(btn_frame, text="查看现有共享", command=self.show_existing_shares).pack(side="left", padx=10)

    def update_perm_ui(self):
        """根据权限模式显示/隐藏允许用户输入框"""
        if self.perm_mode.get() in ("3", "4"):
            self.allowed_users_label.grid()
            self.allowed_users_entry.grid()
        else:
            self.allowed_users_label.grid_remove()
            self.allowed_users_entry.grid_remove()

    def do_configure_share(self):
        if not is_samba_installed():
            messagebox.showerror("错误", "Samba 尚未安装，请先安装。")
            return

        name = self.share_name.get().strip()
        path = self.share_path.get().strip()
        comment = self.share_comment.get().strip()
        mode = self.perm_mode.get()

        if not name:
            messagebox.showerror("错误", "共享名称不能为空。")
            return
        if not path:
            messagebox.showerror("错误", "共享路径不能为空。")
            return

        guest_ok = "yes" if mode in ("1", "2") else "no"
        read_only = "yes" if mode in ("2", "4") else "no"
        writable = "yes" if mode in ("1", "3") else "no"
        valid_users = self.allowed_users.get().strip() if mode in ("3", "4") else ""

        self.set_status("正在配置共享...")
        self.log(f"开始配置共享 [{name}] -> {path}")

        def worker():
            # 创建目录
            run_cmd(f"mkdir -p {path}")
            # 设置权限
            if guest_ok == "yes":
                run_cmd(f"chmod -R 777 {path}")
                run_cmd(f"chown -R nobody:nogroup {path} 2>/dev/null || chown -R nobody:nobody {path} 2>/dev/null")
            else:
                run_cmd(f"chmod -R 755 {path}")

            # 删除同名旧配置
            run_cmd(f"sed -i '/^\\[{name}\\]/,/^\\[/ {{ /^\\[{name}\\]/d; /^\\[/!d; }}' {SMB_CONF}")

            # 追加新配置
            config_block = f"\n[{name}]\n"
            if comment:
                config_block += f"    comment = {comment}\n"
            config_block += f"    path = {path}\n"
            config_block += f"    browseable = yes\n"
            config_block += f"    writable = {writable}\n"
            config_block += f"    read only = {read_only}\n"
            config_block += f"    guest ok = {guest_ok}\n"
            if valid_users:
                config_block += f"    valid users = {valid_users}\n"
            config_block += f"    create mask = 0664\n"
            config_block += f"    directory mask = 0775\n"

            run_cmd(f"cat >> {SMB_CONF} << 'EOF'\n{config_block}EOF")

            # 语法检查
            rc, out, err = run_cmd("testparm -s 2>&1")
            if rc != 0:
                self.root.after(0, lambda: (
                    messagebox.showerror("配置语法错误", f"smb.conf 语法有误：\n\n{err or out}"),
                    self.set_status("就绪")
                ))
                return

            # 重启服务
            run_cmd("systemctl restart smbd")

            ip = get_local_ip()
            self.root.after(0, lambda: (
                self.log(f"共享 [{name}] 配置完成", "SUCCESS"),
                messagebox.showinfo("配置成功",
                    f"共享 [{name}] 配置完成并已生效！\n\n"
                    f"路径: {path}\n权限模式: {mode}\n"
                    f"访问地址: \\\\{ip}\\{name}"),
                self.set_status("就绪"),
                self.refresh_status()
            ))

        threading.Thread(target=worker, daemon=True).start()

    def show_existing_shares(self):
        if not os.path.exists(SMB_CONF):
            messagebox.showinfo("提示", "配置文件不存在。")
            return
        rc, out, _ = run_cmd(f"grep -E '^\\[' {SMB_CONF} | grep -v 'global' | grep -v 'homes' | grep -v 'printers' | grep -v 'print\\$'")
        shares = out.strip() if out.strip() else "（无自定义共享）"
        messagebox.showinfo("现有共享", f"当前配置中的共享：\n\n{shares}")

    # ======================== 3. 用户管理页面 ========================
    def create_users_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["users"] = page

        tk.Label(page, text="管理 Samba 用户", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        # 操作区
        op_frame = tk.LabelFrame(page, text="用户操作", bg=COLOR_BG,
                                 fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=10, pady=10)
        op_frame.pack(fill="x", pady=5)

        tk.Label(op_frame, text="用户名：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=0, column=0, padx=5, pady=5)
        self.user_name = tk.StringVar(value=DEFAULT_SMB_USER)
        ttk.Entry(op_frame, textvariable=self.user_name, width=25).grid(row=0, column=1, padx=5, pady=5)

        tk.Label(op_frame, text="密码：", font=self.font_normal,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).grid(row=0, column=2, padx=5, pady=5)
        self.user_pass = tk.StringVar(value="")
        ttk.Entry(op_frame, textvariable=self.user_pass, width=20, show="*").grid(row=0, column=3, padx=5, pady=5)

        btn_row = tk.Frame(op_frame, bg=COLOR_BG)
        btn_row.grid(row=1, column=0, columnspan=4, pady=10)
        ttk.Button(btn_row, text="添加用户", command=lambda: self.user_action("add")).pack(side="left", padx=5)
        ttk.Button(btn_row, text="修改密码", command=lambda: self.user_action("chpass")).pack(side="left", padx=5)
        ttk.Button(btn_row, text="删除用户", command=lambda: self.user_action("del")).pack(side="left", padx=5)
        ttk.Button(btn_row, text="刷新列表", command=self.refresh_user_list).pack(side="left", padx=5)

        # 用户列表
        list_frame = tk.LabelFrame(page, text="Samba 用户列表", bg=COLOR_BG,
                                    fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=5, pady=5)
        list_frame.pack(fill="both", expand=True, pady=5)

        self.user_tree = ttk.Treeview(list_frame, columns=("username", "uid", "fullname"), show="headings", height=8)
        self.user_tree.heading("username", text="用户名")
        self.user_tree.heading("uid", text="UID")
        self.user_tree.heading("fullname", text="全名")
        self.user_tree.column("username", width=150)
        self.user_tree.column("uid", width=80)
        self.user_tree.column("fullname", width=250)
        self.user_tree.pack(fill="both", expand=True, side="left")

        scrollbar = ttk.Scrollbar(list_frame, orient="vertical", command=self.user_tree.yview)
        scrollbar.pack(side="right", fill="y")
        self.user_tree.configure(yscrollcommand=scrollbar.set)

    def refresh_user_list(self):
        for item in self.user_tree.get_children():
            self.user_tree.delete(item)
        rc, out, _ = run_cmd("pdbedit -L 2>/dev/null")
        if out.strip():
            for line in out.strip().split("\n"):
                parts = line.split(":")
                if len(parts) >= 3:
                    self.user_tree.insert("", "end", values=(parts[0], parts[1], parts[2]))
                elif len(parts) >= 1:
                    self.user_tree.insert("", "end", values=(parts[0], "", ""))

    def user_action(self, action):
        if not is_samba_installed():
            messagebox.showerror("错误", "Samba 尚未安装。")
            return

        username = self.user_name.get().strip()
        password = self.user_pass.get()

        if not username:
            messagebox.showerror("错误", "用户名不能为空。")
            return

        if action in ("add", "chpass") and not password:
            messagebox.showerror("错误", "密码不能为空。")
            return

        def worker():
            if action == "add":
                # 检查系统用户
                if run_cmd(f"id {username}")[0] != 0:
                    if messagebox.askyesno("系统用户不存在",
                                           f"系统用户 {username} 不存在，是否创建？"):
                        run_cmd(f"useradd -m -s /usr/sbin/nologin {username}")
                        self.log(f"已创建系统用户 {username}")
                    else:
                        return
                rc, out, err = run_cmd(f"echo -e '{password}\\n{password}' | smbpasswd -a {username}")
                if rc == 0:
                    self.root.after(0, lambda: (
                        self.log(f"用户 {username} 添加成功", "SUCCESS"),
                        messagebox.showinfo("成功", f"Samba 用户 {username} 添加成功。"),
                        self.refresh_user_list()
                    ))
                else:
                    self.root.after(0, lambda: messagebox.showerror("失败", f"添加失败：\n{err}"))

            elif action == "chpass":
                rc, out, err = run_cmd(f"echo -e '{password}\\n{password}' | smbpasswd {username}")
                if rc == 0:
                    self.root.after(0, lambda: (
                        self.log(f"用户 {username} 密码已更新", "SUCCESS"),
                        messagebox.showinfo("成功", f"用户 {username} 的密码已更新。")
                    ))
                else:
                    self.root.after(0, lambda: messagebox.showerror("失败", f"修改失败：\n{err}"))

            elif action == "del":
                if not messagebox.askyesno("确认删除", f"确认删除 Samba 用户 {username}？"):
                    return
                rc, out, err = run_cmd(f"smbpasswd -x {username}")
                if rc == 0:
                    self.root.after(0, lambda: (
                        self.log(f"用户 {username} 已删除", "SUCCESS"),
                        messagebox.showinfo("成功", f"用户 {username} 已删除。"),
                        self.refresh_user_list()
                    ))
                else:
                    self.root.after(0, lambda: messagebox.showerror("失败", f"删除失败：\n{err}"))

        threading.Thread(target=worker, daemon=True).start()

    # ======================== 4. 服务管理页面 ========================
    def create_service_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["service"] = page

        tk.Label(page, text="Samba 服务管理", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        # 状态卡片
        status_frame = tk.Frame(page, bg=COLOR_BG)
        status_frame.pack(fill="x", pady=5)

        self.svc_active_card = tk.LabelFrame(status_frame, text="运行状态", bg=COLOR_BG,
                                               fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=20, pady=10)
        self.svc_active_card.pack(side="left", fill="x", expand=True, padx=5)
        self.svc_active_label = tk.Label(self.svc_active_card, text="--", font=self.font_title,
                                          bg=COLOR_BG, fg=COLOR_TEXT_DARK)
        self.svc_active_label.pack()

        self.svc_enable_card = tk.LabelFrame(status_frame, text="开机自启", bg=COLOR_BG,
                                               fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=20, pady=10)
        self.svc_enable_card.pack(side="left", fill="x", expand=True, padx=5)
        self.svc_enable_label = tk.Label(self.svc_enable_card, text="--", font=self.font_title,
                                          bg=COLOR_BG, fg=COLOR_TEXT_DARK)
        self.svc_enable_label.pack()

        # 控制按钮
        ctrl_frame = tk.LabelFrame(page, text="服务控制", bg=COLOR_BG,
                                   fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=10, pady=10)
        ctrl_frame.pack(fill="x", pady=10)

        btns = [
            ("启动", "start", "#27ae60"),
            ("停止", "stop", "#c0392b"),
            ("重启", "restart", "#f39c12"),
            ("启用自启", "enable", "#2980b9"),
            ("禁用自启", "disable", "#7f8c8d"),
            ("刷新", "refresh", "#16a085"),
        ]
        for text, action, color in btns:
            btn = tk.Button(ctrl_frame, text=text, font=self.font_normal,
                            bg=color, fg="white", activebackground=color,
                            activeforeground="white", relief="flat", cursor="hand2",
                            padx=15, pady=6, command=lambda a=action: self.service_action(a))
            btn.pack(side="left", padx=5, pady=5)

        # 详细信息
        detail_frame = tk.LabelFrame(page, text="服务详情 / 日志", bg=COLOR_BG,
                                      fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=5, pady=5)
        detail_frame.pack(fill="both", expand=True, pady=5)

        tab_frame = tk.Frame(detail_frame, bg=COLOR_BG)
        tab_frame.pack(fill="x")
        ttk.Button(tab_frame, text="服务状态", command=lambda: self.show_service_detail("status")).pack(side="left", padx=2, pady=2)
        ttk.Button(tab_frame, text="服务日志(最近50行)", command=lambda: self.show_service_detail("log")).pack(side="left", padx=2, pady=2)

        self.service_detail_text = scrolledtext.ScrolledText(
            detail_frame, height=10, bg="white", fg=COLOR_TEXT_DARK,
            font=self.font_mono, relief="sunken", bd=1
        )
        self.service_detail_text.pack(fill="both", expand=True, pady=5)

    def refresh_service_page(self):
        if is_smb_active():
            self.svc_active_label.config(text="● 运行中", fg="#27ae60")
        else:
            self.svc_active_label.config(text="● 未运行", fg="#c0392b")

        if is_smb_enabled():
            self.svc_enable_label.config(text="● 已启用", fg="#27ae60")
        else:
            self.svc_enable_label.config(text="● 未启用", fg="#f39c12")

    def service_action(self, action):
        if action == "refresh":
            self.refresh_service_page()
            self.refresh_status()
            self.log("已刷新服务状态")
            return

        cmd_map = {
            "start": "systemctl start smbd",
            "stop": "systemctl stop smbd",
            "restart": "systemctl restart smbd",
            "enable": "systemctl enable smbd",
            "disable": "systemctl disable smbd",
        }
        cmd = cmd_map.get(action)
        if not cmd:
            return

        self.log(f"执行: {cmd}")
        self.set_status(f"正在执行 {action}...")

        def worker():
            rc, out, err = run_cmd(cmd)
            self.root.after(0, lambda: (
                self.refresh_service_page(),
                self.refresh_status(),
                self.set_status("就绪"),
                self.log(f"操作 {action} 完成", "SUCCESS" if rc == 0 else "ERROR")
            ))

        threading.Thread(target=worker, daemon=True).start()

    def show_service_detail(self, kind):
        self.service_detail_text.config(state="normal")
        self.service_detail_text.delete("1.0", "end")
        if kind == "status":
            rc, out, _ = run_cmd("systemctl status smbd --no-pager -l 2>&1")
            self.service_detail_text.insert("end", out)
        elif kind == "log":
            rc, out, _ = run_cmd("journalctl -u smbd -n 50 --no-pager 2>&1")
            self.service_detail_text.insert("end", out)
        self.service_detail_text.config(state="disabled")

    # ======================== 5. 测试页面 ========================
    def create_test_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["test"] = page

        tk.Label(page, text="测试 Samba 共享访问", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        ttk.Button(page, text="开始测试", command=self.do_test).pack(pady=10)

        # 测试结果
        result_frame = tk.LabelFrame(page, text="测试结果", bg=COLOR_BG,
                                      fg=COLOR_TEXT_DARK, font=self.font_subtitle, padx=10, pady=10)
        result_frame.pack(fill="both", expand=True, pady=5)

        self.test_result_text = scrolledtext.ScrolledText(
            result_frame, height=12, bg="white", fg=COLOR_TEXT_DARK,
            font=self.font_mono, relief="sunken", bd=1
        )
        self.test_result_text.pack(fill="both", expand=True)

    def do_test(self):
        if not is_samba_installed():
            messagebox.showerror("错误", "Samba 尚未安装。")
            return

        self.test_result_text.config(state="normal")
        self.test_result_text.delete("1.0", "end")
        self.set_status("正在测试...")
        self.log("开始 Samba 测试")

        def worker():
            results = []
            passed = 0
            failed = 0

            # 1. 服务状态
            if is_smb_active():
                results.append(("通过", "smbd 服务运行中"))
                passed += 1
            else:
                results.append(("失败", "smbd 服务未运行"))
                failed += 1

            # 2. 端口
            for port in [139, 445]:
                rc, out, _ = run_cmd(f"ss -tlnp 2>/dev/null | grep ':{port} '")
                if rc == 0:
                    results.append(("通过", f"TCP {port} 端口正在监听"))
                    passed += 1
                else:
                    results.append(("失败", f"TCP {port} 端口未监听"))
                    failed += 1

            # 3. 配置语法
            rc, out, err = run_cmd("testparm -s 2>&1")
            if rc == 0:
                results.append(("通过", "smb.conf 语法正确"))
                passed += 1
            else:
                results.append(("失败", f"smb.conf 语法有误: {err[:100]}"))
                failed += 1

            # 4. 共享列表
            if not run_cmd("command -v smbclient")[0] == 0:
                run_cmd("apt-get install -y smbclient >/dev/null 2>&1")
            rc, out, err = run_cmd("smbclient -L //localhost -N 2>&1")
            if rc == 0:
                results.append(("通过", "匿名共享列表获取成功"))
                passed += 1
            else:
                results.append(("提示", "匿名访问失败（可能配置了需认证的共享，属正常）"))

            ip = get_local_ip()

            # 输出结果
            output = f"测试完成！通过: {passed}  失败: {failed}\n"
            output += "=" * 50 + "\n\n"
            for status, msg in results:
                icon = "✓" if status == "通过" else ("✗" if status == "失败" else "!")
                output += f"[{icon}] {msg}\n"
            output += f"\n本机 IP: {ip}\n"
            output += f"访问地址: \\\\{ip}\\共享名\n"

            self.root.after(0, lambda: (
                self.test_result_text.insert("end", output),
                self.test_result_text.config(state="disabled"),
                self.set_status("就绪"),
                self.log(f"测试完成，通过 {passed} 项，失败 {failed} 项", "SUCCESS" if failed == 0 else "WARN")
            ))

        threading.Thread(target=worker, daemon=True).start()

    # ======================== 6. 查看配置页面 ========================
    def create_config_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["config"] = page

        tk.Label(page, text="查看 Samba 配置", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        btn_frame = tk.Frame(page, bg=COLOR_BG)
        btn_frame.pack(fill="x", pady=5)
        ttk.Button(btn_frame, text="原始 smb.conf", command=lambda: self.show_config("raw")).pack(side="left", padx=5)
        ttk.Button(btn_frame, text="有效配置 (testparm)", command=lambda: self.show_config("effective")).pack(side="left", padx=5)
        ttk.Button(btn_frame, text="刷新", command=self.refresh_config_page).pack(side="left", padx=5)

        self.config_text = scrolledtext.ScrolledText(
            page, height=18, bg="white", fg=COLOR_TEXT_DARK,
            font=self.font_mono, relief="sunken", bd=1
        )
        self.config_text.pack(fill="both", expand=True, pady=5)

    def refresh_config_page(self):
        self.show_config("raw")

    def show_config(self, kind):
        self.config_text.config(state="normal")
        self.config_text.delete("1.0", "end")
        if kind == "raw":
            if os.path.exists(SMB_CONF):
                with open(SMB_CONF, "r", encoding="utf-8", errors="replace") as f:
                    self.config_text.insert("end", f.read())
            else:
                self.config_text.insert("end", "配置文件不存在。")
        elif kind == "effective":
            rc, out, _ = run_cmd("testparm -s 2>&1")
            self.config_text.insert("end", out)
        self.config_text.config(state="disabled")

    # ======================== 7. 卸载页面 ========================
    def create_uninstall_page(self):
        page = tk.Frame(self.content, bg=COLOR_BG)
        self.pages["uninstall"] = page

        tk.Label(page, text="卸载 Samba 服务", font=self.font_title,
                 bg=COLOR_BG, fg=COLOR_TEXT_DARK).pack(anchor="w", pady=(0, 10))

        warn_frame = tk.LabelFrame(page, text="卸载说明", bg="#fdf2f2",
                                    fg="#c0392b", font=self.font_subtitle, padx=15, pady=10)
        warn_frame.pack(fill="x", pady=5)

        warn_text = (
            "此操作将：\n"
            "  1. 停止并禁用 smbd 服务\n"
            "  2. 卸载 samba、samba-common、smbclient 等软件包\n"
            "  3. 删除 /etc/samba 配置目录\n"
            "  4. 共享目录中的文件不会被删除\n\n"
            "此操作不可撤销，请谨慎操作！"
        )
        tk.Label(warn_frame, text=warn_text, font=self.font_normal,
                 bg="#fdf2f2", fg="#c0392b", justify="left").pack(anchor="w")

        self.uninstall_progress = ttk.Progressbar(page, mode="determinate", length=400)
        self.uninstall_progress.pack(pady=20)

        self.uninstall_status = tk.Label(page, text="", font=self.font_normal,
                                          bg=COLOR_BG, fg=COLOR_TEXT_DARK)
        self.uninstall_status.pack(pady=5)

        ttk.Button(page, text="开始卸载", command=self.do_uninstall).pack(pady=15)

    def do_uninstall(self):
        if not is_samba_installed():
            messagebox.showinfo("提示", "Samba 未安装，无需卸载。")
            return

        if not messagebox.askyesno("确认卸载", "确认卸载 Samba？此操作不可撤销！"):
            return

        self.uninstall_progress["value"] = 0
        self.set_status("正在卸载 Samba...")
        self.log("开始卸载 Samba", "WARN")

        def worker():
            steps = [
                (20, "停止并禁用服务...", "systemctl stop smbd 2>/dev/null; systemctl disable smbd 2>/dev/null"),
                (60, "卸载软件包...",
                 "DEBIAN_FRONTEND=noninteractive apt-get purge -y samba samba-common samba-common-bin smbclient 2>/dev/null; apt-get autoremove -y >/dev/null 2>&1"),
                (90, "清理配置目录...", "rm -rf /etc/samba"),
            ]
            for pct, msg, cmd in steps:
                self.root.after(0, lambda m=msg, p=pct: (
                    self.uninstall_status.config(text=m),
                    self.uninstall_progress.configure(value=p),
                    self.log(m)
                ))
                run_cmd(cmd)

            self.root.after(0, lambda: (
                self.uninstall_progress.configure(value=100),
                self.uninstall_status.config(text="卸载完成！"),
                self.log("Samba 卸载完成", "SUCCESS"),
                self.set_status("就绪"),
                self.refresh_status(),
                messagebox.showinfo("卸载完成",
                    "Samba 已卸载完成。\n\n共享目录（如有）仍保留在原路径，可手动删除。")
            ))

        threading.Thread(target=worker, daemon=True).start()


# ======================== 入口 ========================
def main():
    # 检查 root
    if not check_root():
        print("请使用 root 权限运行：sudo python3 samba_gui.py")
        # 尝试用 pkexec 提权
        try:
            os.execvp("pkexec", ["pkexec", sys.executable] + sys.argv)
        except Exception:
            pass
        sys.exit(1)

    root = tk.Tk()
    app = SambaGUI(root)
    root.mainloop()


if __name__ == "__main__":
    main()
