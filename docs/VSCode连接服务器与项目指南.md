# VS Code 连接服务器与项目：图文操作指南

适用项目：**《交大四年：DDL 战争》**。核对日期：**2026-12-11**。以下以 Windows 10/11 为主，Mac/Linux 的区别在第 8 节。

**已提供预先授权的共享开发连接包**：收到 ZIP 后直接运行启动器，自动使用专用 `kapai-dev` 账号打开项目，见[连接包使用说明](共享开发连接包使用说明.md)。下文是通用手工配置与排错说明，其中 `root` 和 `kapai_server` 是示例；使用连接包时不必照着重新申请密钥。

使用 **VS Code 桌面版 + Microsoft Remote - SSH 扩展**，在自己的电脑上编辑服务器 `/opt/kapai001` 中的文件，终端命令也在服务器执行。

> 本文 8 张界面图均为 Microsoft 官方文档原始截图，演示的是操作位置。图中的 `remotehost`、`my-remote-machine`、`user`、示例路径应替换为下文的实际参数，不能照图原样填写。这些截图不是本服务器连接成功的实测截图。

## 1. 先看连接信息

| 项目 | 本项目使用的值 |
|---|---|
| 服务器公网 IP | `47.93.245.237` |
| SSH 端口 | `22` |
| 服务器系统 | Alibaba Cloud Linux 3，x86_64 |
| 登录用户 | 下文以 `root` 为例；有单独分配的 SSH 账号时使用自己的账号 |
| 认证方式 | **SSH 私钥**；当前关闭了 SSH 密码登录 |
| 本机连接别名 | `kapai001`，由你写入本机 SSH 配置 |
| 远程源工程目录 | **`/opt/kapai001`** |
| Godot 工程文件 | `/opt/kapai001/project.godot` |
| 线上游戏地址 | <https://47.93.245.237/> |

**需要提前拿到与 SSH 账号匹配的已授权私钥文件。** 游戏的用户名、密码和管理员身份不能用于 SSH 登录。私钥文件留在自己的电脑，不放到项目目录，也不把内容粘贴到聊天或 Git。

整个流程如下：

```text
自己的电脑                          当前服务器
VS Code + Remote - SSH ── SSH 22 ──→ 47.93.245.237
                                     └─ /opt/kapai001（打开这里）
浏览器                 ── HTTPS ──→ https://47.93.245.237/
```

已有 VS Code、扩展和私钥的用户，可以直接完成：**第 3 节配置 SSH → 第 4 节连接 → 第 5 节打开项目**。

## 2. 在自己的电脑安装工具

### 2.1 安装 VS Code 桌面版

从 <https://code.visualstudio.com/> 下载并安装对应系统版本。Windows 安装时可勾选“添加到 PATH”，这样后面可以使用 `code` 命令。

### 2.2 检查本机 SSH

在 **Windows PowerShell** 中执行：

```powershell
ssh -V
```

显示 `OpenSSH` 版本即表示可用。若提示找不到命令，在 Windows“设置”中搜索“可选功能”，安装 **OpenSSH 客户端**，然后重新打开 PowerShell。不需要在自己的电脑安装 OpenSSH 服务器。

### 2.3 安装 Remote - SSH 扩展

1. 打开 VS Code，按 `Ctrl+Shift+X`，进入扩展面板。
2. 搜索 `Remote - SSH`。
3. 确认发布者是 **Microsoft**，扩展 ID 为 `ms-vscode-remote.remote-ssh`，点击“安装”。

也可从[扩展官方页面](https://marketplace.visualstudio.com/items?itemName=ms-vscode-remote.remote-ssh)打开安装。

![官方截图 1：Microsoft Remote - SSH 扩展安装界面](assets/vscode-remote-ssh/01-remote-ssh-extension.png)

*图 1：安装 Microsoft 的 Remote - SSH；当前版本的按钮文字或布局可能略有不同。*

## 3. 配置 SSH 账号和私钥

本节操作全部在**自己的电脑**上进行。

### 3.1 放置已有私钥

把管理员提供的私钥放到下面的目录，例如命名为 `kapai_server`：

```text
C:\Users\你的Windows用户名\.ssh\kapai_server
```

原文件如果叫 `xxx.pem`，可以保留文件名，在下方 `IdentityFile` 中填写真实名称。**不要把 `.pub` 公钥文件当作私钥。**

可先在 PowerShell 创建目录：

```powershell
New-Item -ItemType Directory -Force "$env:USERPROFILE\.ssh" | Out-Null
```

如果还没有密钥，可在 PowerShell 生成单独用于本服务器的一对密钥；仅在目标文件不存在时执行：

```powershell
ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\kapai_server" -C "kapai001-vscode"
```

按提示设置私钥口令，保存好该口令。把生成的 **`kapai_server.pub` 公钥**交给服务器管理员，加入实际 SSH 用户的授权公钥后才能连接。仅生成密钥不会自动获得服务器权限。

### 3.2 编辑本机 SSH 配置

按 `Ctrl+Shift+P`，执行 **`Remote-SSH: Open SSH Configuration File...`**，选择自己的用户配置：

```text
C:\Users\你的Windows用户名\.ssh\config
```

也可以在 PowerShell 执行 `notepad "$env:USERPROFILE\.ssh\config"`。首次创建时注意文件名是 **`config`，没有 `.txt` 后缀**。保留其他主机的配置，新增下面的段落；如果已经有 `Host kapai001`，就在原段落中修改：

```sshconfig
Host kapai001
    HostName 47.93.245.237
    User root
    Port 22
    IdentityFile ~/.ssh/kapai_server
    IdentitiesOnly yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
```

其中 `Host` 是本机别名；`User` 必须对应这把私钥已获授权的服务器账号；`IdentityFile` 必须指向你电脑上的实际私钥。`~/.ssh/kapai_server` 在 Windows 自带 OpenSSH 中对应当前用户的 `.ssh` 文件夹。

### 3.3 先用 PowerShell 验证 SSH

```powershell
ssh kapai001
```

首次连接会显示服务器主机指纹。本文从当前服务器读取到的 **ED25519** 指纹是：

```text
SHA256:eqFucJnQL9IIHpOXzEcN6W86QODEmS4YYdvHja2SpZQ
```

显示同算法且指纹一致时，输入 `yes` 继续。如果显示其他算法或指纹改变，先通过可信的服务器控制台或管理员核对，不要直接忽略提示。

如果私钥设置过口令，会要求输入 **私钥口令（passphrase）**，这不是服务器密码。成功进入服务器后执行：

```bash
whoami
cd /opt/kapai001
pwd
```

最后一行应显示 `/opt/kapai001`。执行 `exit` 返回自己的电脑。若这里失败，先按第 9 节排查，再进行 VS Code 连接。

## 4. 用 VS Code 连接服务器

1. 按 `Ctrl+Shift+P` 打开命令面板。
2. 执行 **`Remote-SSH: Connect to Host...`**。
3. 选择刚配置的 **`kapai001`**。
4. 如果询问远程操作系统，选择 **Linux**。
5. 如有私钥口令提示，输入自己的私钥口令。等待新窗口建立连接。

也可以点击左下角的远程连接图标进入同一菜单：

![官方截图 2：远程菜单中的 Connect to Host 操作](assets/vscode-remote-ssh/02-remote-commands.png)

*图 2：找到 `Connect to Host...`；在本项目选择 `kapai001`。*

如果使用 **`Remote-SSH: Add New SSH Host...`** 添加主机，可以输入下列命令，再选择保存到自己的 `.ssh/config`；私钥设置仍以第 3 节为准。已经手工配置好别名时不需要重复添加。

```text
ssh -i ~/.ssh/kapai_server -p 22 root@47.93.245.237
```

![官方截图 3：添加 SSH 主机时输入 SSH 命令](assets/vscode-remote-ssh/03-ssh-command-input.png)

*图 3：输入的是 `ssh ...` 命令，不是 `https://47.93.245.237/` 网站地址。*

![官方截图 4：选择远程系统 Linux](assets/vscode-remote-ssh/04-select-linux.png)

*图 4：官方示例中蓝色选中的是 Windows；本服务器应点击第一项 Linux，不要跟随示例的选中项。*

首次连接时，扩展会在服务器当前用户目录下安装 VS Code Server，默认位置通常是 `~/.vscode-server`。出现下载或解压提示属于正常过程；需要服务器有可写空间，并允许所需下载，或允许扩展从本机下载后传输。

连接成功后，左下角应显示 **`SSH: kapai001`**：

![官方截图 5：连接成功后的 SSH 状态栏](assets/vscode-remote-ssh/05-ssh-statusbar.png)

*图 5：官方图中的主机名只是示例；本项目应显示你选中的别名。此时只是连上服务器，下一步还要打开项目目录。*

## 5. 打开远程项目

1. 在刚连上的 **远程窗口**中，点击“文件 → 打开文件夹”（`File → Open Folder...`）。
2. 输入 **`/opt/kapai001`**，点击“确定”。不要填写 Windows 的 `C:\...` 路径。
3. 若出现工作区信任提示，确认这是自己的项目后选择信任。
4. 等待左侧资源管理器显示项目文件。

![官方截图 6：在远程服务器上打开文件夹](assets/vscode-remote-ssh/06-open-remote-folder.png)

*图 6：把截图中的示例路径替换为 `/opt/kapai001`。打开源工程目录即可，不要打开 `/var/www/kapai001` 的网页发布文件。*

项目中应能看到这些文件和目录：

```text
/opt/kapai001/
├── README.md           项目入口与阅读顺序
├── AGENTS.md           仓库协作要求
├── agent.md            详细工作约定
├── 实施计划与验收基线.md
├── project.godot       Godot 工程入口
├── src/                GDScript、场景及游戏实现
├── data/               卡牌、角色等内容定义
├── assets/             图片、音频等资源
├── server/             Python 账号和联机服务
├── tests/              测试
├── tools/              导出、验证等工具
└── docs/               设计与操作文档
```

按 `` Ctrl+` `` 打开集成终端，执行：

```bash
pwd
git rev-parse --show-toplevel
git status --short
test -f project.godot && echo "Godot project found"
```

前两条都应显示 `/opt/kapai001`，最后一条应显示 `Godot project found`。`git status` 可能显示已有改动，先辨认这些改动再开始编辑。

阅读本文时可按 `Ctrl+Shift+V` 打开 Markdown 预览，配图会随文件一起显示。

## 6. 日常编辑、重连和快捷打开

### 6.1 修改文件与查看效果

- 在左侧打开文件，按 `Ctrl+S` 后保存到服务器上的源文件。
- Godot/GDScript 扩展可按需安装；扩展显示 **“Install in SSH: kapai001”** 时，表示需要安装到远程环境。
- 集成终端中的 Linux 命令在服务器执行。比如查看代码可打开 `src/app/main.gd`，查看账号服务说明可打开 `server/README.md`。
- **保存源码不会自动更新线上游戏。** 线上运行的是已发布构建；Web 导出和版本切换按 [screen 部署指南](screen部署指南.md)执行，程序运行方式见[程序启动指南](程序启动指南.md)。

Remote - SSH 提供文件编辑、终端和调试连接，不会把服务器上的 Godot 图形编辑器直接显示到你的电脑。要操作 Godot 图形界面，可在本机准备工程副本并用 Godot 打开 `project.godot`；要查看当前线上游戏，使用浏览器打开 <https://47.93.245.237/>。

### 6.2 下次重新打开

在 VS Code 中选择“文件 → 打开最近的项目”，找到带 **`[SSH: kapai001]`** 的项目即可。也可以点击左侧“远程资源管理器”，在 SSH 主机列表中选择主机或已打开过的文件夹。

![官方截图 7：远程资源管理器中的 SSH 主机连接](assets/vscode-remote-ssh/07-remote-explorer.png)

*图 7：主机名称以自己的配置为准；已打开的远程文件夹可用于后续快速重连。*

### 6.3 从本机命令行直接打开项目

已经安装 VS Code、配置好 `kapai001` 别名后，可以在**本机 PowerShell 或终端**执行：

```text
code --remote ssh-remote+kapai001 /opt/kapai001
```

如果提示找不到 `code`，可继续使用前面的菜单方式，或安装 VS Code 命令行入口后重新打开终端。

### 6.4 断开连接

选择左下角远程状态 → **`Close Remote Connection`**，或关闭远程窗口。关闭 VS Code 不会停止由 systemd 管理的线上游戏服务；在终端临时启动的任务是否继续运行取决于其启动方式。

## 7. 可选：在本机打开服务器内测页面

仅查看线上游戏时直接访问 <https://47.93.245.237/>，不需要端口转发。本节用于访问只监听服务器回环地址的内测网页。

> **当前状态，2026-12-11：**内测网页入口配置为 `127.0.0.1:18443`；内测账号 API 的就绪检查返回 `database_not_migrated`，内测账号功能尚未就绪。端口转发只打通访问路径，不会修复该服务问题。完整游戏浏览器加载另有已登记的崩溃限制，不能仅凭页面打开就认定游戏流程通过。

### 方法 A：VS Code 端口转发

1. 保持远程连接，在底部面板找到 **Ports／端口**。若看不到，可从“视图 → 打开视图”搜索 `Ports`。
2. 点击 **Forward a Port／转发端口**。
3. 输入服务器端口 **`18443`**。
4. 查看转发后的本机端口；如果本机 `18443` 被占用，VS Code 可能选用其他端口，或可右键修改本机端口。
5. 在本机浏览器打开 **`https://localhost:18443/`**，端口按面板实际值填写，协议使用 `https`。

![官方截图 8：Ports 面板的 Forward a Port 按钮](assets/vscode-remote-ssh/08-forward-port.png)

*图 8：不同版本可能显示 Add Port 或 Forward a Port。本项目输入 `18443`，不是示例中的 `9000`；无需给公网开放这个内测端口。*

内测使用单独证书。如浏览器提示证书不受信任，先核对服务器证书与访问地址，按团队方式信任内测证书；不要关闭浏览器或 SSH 的证书校验。

### 方法 B：本机 SSH 隧道

也可在**本机 PowerShell 或终端**执行：

```text
ssh -N -L 127.0.0.1:18443:127.0.0.1:18443 kapai001
```

保持这个终端运行，在本机浏览器访问 `https://localhost:18443/`。此命令不会进入交互 shell，看起来“停在那里”是正常的；按 `Ctrl+C` 关闭隧道。两种方法任选一种，避免占用同一个本机端口。

## 8. Mac / Linux 对应操作

| Windows 操作 | Mac / Linux 对应方式 |
|---|---|
| PowerShell | 系统终端 |
| `C:\Users\用户名\.ssh\config` | `~/.ssh/config` |
| 私钥放到用户 `.ssh` 目录 | 同样放到 `~/.ssh/kapai_server` |
| `Ctrl+Shift+P` 命令面板 | Mac：`Cmd+Shift+P`；Linux：`Ctrl+Shift+P` |
| `Ctrl+S` 保存 | Mac：`Cmd+S`；Linux：`Ctrl+S` |
| `Ctrl+Shift+V` Markdown 预览 | Mac：`Cmd+Shift+V`；Linux：`Ctrl+Shift+V` |

Mac/Linux 上可执行以下命令准备目录和私钥权限：

```bash
mkdir -p ~/.ssh
chmod 700 ~/.ssh
# 把已有私钥放到 ~/.ssh/kapai_server 后执行：
chmod 600 ~/.ssh/kapai_server
```

把第 3 节相同的配置写入 `~/.ssh/config`，执行 `ssh kapai001` 验证，然后继续 VS Code 的连接和打开文件夹步骤。Mac 使用命令行 `code` 前，可在命令面板执行 **`Shell Command: Install 'code' command in PATH`**。

## 9. 常见问题

| 现象 | 检查与处理 |
|---|---|
| `Could not resolve hostname kapai001` | 检查用户 `.ssh/config` 是否保存、有无误存为 `config.txt`、是否确有 `Host kapai001`。 |
| `Permission denied (publickey)` | 检查 `User`、私钥路径和公钥授权是否匹配。当前 SSH 不接受服务器密码，不能用游戏账号密码替代。 |
| `Enter passphrase for key ...` | 输入这把私钥自己的口令；忘记时无法靠服务器密码解锁。 |
| 连接超时或 `Connection refused` | 在本机先测试 `ssh -v kapai001`；核对网络和服务器 `22` 端口。Windows 可运行 `Test-NetConnection 47.93.245.237 -Port 22`；由管理员检查安全组是否允许你的出口 IP。 |
| 私钥提示 `bad permissions` 或 `UNPROTECTED PRIVATE KEY FILE` | Mac/Linux 按第 8 节设置权限。Windows 在私钥文件“属性 → 安全 → 高级”中检查所有者与访问权限，移除不需要的共享读取授权，避免给 Everyone 开放私钥。 |
| 主机指纹改变 | 先让管理员通过可信控制台核对是否重装或更换密钥；核对后才处理本机旧记录。 |
| VS Code 停在安装远程组件 | 在“输出”面板选择 `Remote - SSH` 查看原因；检查服务器用户目录写权限、剩余磁盘空间和组件下载网络。不要直接删除现有用户的整套远程目录。 |
| 提示不满足 VS Code Server 前提 | 按[官方 Linux 前提](https://code.visualstudio.com/docs/remote/linux)核对当前 VS Code 版本需要的系统库；本次服务器检查不能代替实际连接验证。 |
| VS Code 找不到 `/opt/kapai001` | 确认左下角已显示 SSH 主机，且使用的是远程窗口；在远程终端执行 `ls -ld /opt/kapai001`。 |
| 能连接但无法保存文件 | 查看 `whoami` 和目录所有者，由管理员给实际 SSH 用户安排适当权限；不要把项目整体改成 `777`。 |
| 保存代码后网站没变化 | 修改的是源工程，线上使用版本化构建，需按部署指南完成导出与发布。 |
| `localhost:18443` 打不开或账号失败 | 检查隧道、实际本机端口、`https` 和证书，再检查内测服务；当前内测旧库问题见第 7 节。 |

## 10. 资料与本次核对范围

- [项目 README](../README.md)、[工作约定](../agent.md)、[实施计划与验收基线](../实施计划与验收基线.md)。
- [程序启动指南](程序启动指南.md)、[screen 部署指南](screen部署指南.md)、[账号服务说明](../server/README.md)。这些文档含历史版本记录，实际运行版本以当前发布及服务实查为准。
- [Microsoft：Remote Development using SSH](https://code.visualstudio.com/docs/remote/ssh)、[官方 SSH 教程](https://code.visualstudio.com/docs/remote/ssh-tutorial)。
- [配图来源与 SHA-256 清单](assets/vscode-remote-ssh/sources.json)：8 张 PNG 原图随本文保存，离线预览也能显示。

本次已只读核对项目目录、SSH 端口与公钥认证策略、ED25519 主机公钥指纹、内测入口和 API 就绪状态，并检查文档配图与链接。**没有在你的电脑上配置私钥或执行 VS Code 远程连接**；请以第 3～5 节的实际连接、项目树和终端结果确认成功。
