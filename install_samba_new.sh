#!/bin/bash

# ===== 自修复引导：兼容 sh 运行 + CRLF 换行符 =====
[ -z "$BASH_VERSION" ] && exec bash "$0"
head -c 4096 "$0" | grep -q $'\r' && echo "检测到 Windows 换行符 (CRLF)，正在自动转换..." && sed 's/\r$//' "$0" > "$0.tmp" && mv "$0.tmp" "$0" && exec bash "$0"
# ===================================================

# 更新包列表
sudo apt-get update

# 安装Samba
sudo apt-get install -y samba

# 创建Samba共享目录
SHARE_DIR="/home/micro/samba_share"
sudo mkdir -p $SHARE_DIR
sudo chmod -R 777 $SHARE_DIR
#
#设置samba开机自启动
sudo systemctl enable --now smbd

#允许samba通过防火墙
sudo ufw allow samba

# 备份原始的Samba配置文件
sudo cp /etc/samba/smb.conf /etc/samba/smb.conf.bak

# 添加Samba共享配置
sudo tee -a /etc/samba/smb.conf > /dev/null <<EOL
[samba_share]
    path = $SHARE_DIR
    browseable = yes
    writable = yes
    read only = no
    guest ok = yes
    create mask = 0777
    directory mask = 0777
EOL

# 重启Samba服务
sudo systemctl restart smbd

# 设置Samba用户密码（可选）
# 如果需要为特定用户设置Samba密码，可以取消注释以下行并替换USERNAME为你的用户名
sudo smbpasswd -a micro

echo "Samba安装和配置完成！共享目录位于: $SHARE_DIR"

# 检查Samba服务是否正在运行
if systemctl is-active --quiet smbd; then
    echo "Samba服务正在运行。"
else
    echo "Samba服务未运行，请检查安装和配置。"
    exit 1
fi

# 检查共享目录是否存在
if [ -d "$SHARE_DIR" ]; then
    echo "Samba共享目录存在: $SHARE_DIR"
else
    echo "Samba共享目录不存在，请检查配置。"
    exit 1
fi

#检查SMB是否正常运行
systemctl status smbd --no-pager -l

# 尝试访问Samba共享
sudo apt install smbclient
echo "尝试访问本地Samba共享..."
smbclient -L //localhost -N

if [ $? -eq 0 ]; then
    echo "Samba共享访问成功！"
else
    echo "无法访问Samba共享，请检查配置。"
    exit 1
fi

echo "Samba安装和配置测试完成，一切正常！"