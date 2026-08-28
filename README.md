# samba_tools
安装smaba小工具 仅限Debian / Ubuntu 系列系统
# Samba Manager

Samba 交互式管理工具集，一键安装、配置共享、用户管理、服务控制、测试访问。

## 功能特性

- 安装 / 卸载 Samba
- 交互式配置共享目录（4 种权限模式）
- Samba 用户增删改查
- 服务启动/停止/重启/日志
- 一键测试服务、端口、配置、共享
- 自动修复 CRLF 换行符 + 自动切换 bash

## 四个版本

| 版本 | 文件 | 运行方式 | 场景 |
|------|------|---------|------|
| 一键安装 | install_samba_new.sh | sudo bash install_samba_new.sh | 快速安装 |
| 命令行交互 | samba_manager.sh | sudo bash samba_manager.sh | SSH 远程 |
| 终端图形 TUI | samba_manager_tui.sh | sudo bash samba_manager_tui.sh | SSH 下菜单界面 |
| 桌面 GUI | samba_gui.py | sudo python3 samba_gui.py | 桌面环境 |

## 系统要求

- Debian / Ubuntu 系列
- root / sudo 权限
- GUI 版需桌面环境 + python3-tk（自动安装）

## License
MIT
