# Installed as connect.ps1 in a private connection bundle, beside .connection/.
$ErrorActionPreference = 'Stop'

function Find-VSCode {
    $command = Get-Command code.cmd -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    foreach ($candidate in @(
        "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd",
        "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd"
    )) {
        if (Test-Path -LiteralPath $candidate) { return $candidate }
    }
    return $null
}

try {
    $bundle = Join-Path $PSScriptRoot '.connection'
    $values = ConvertFrom-StringData ([IO.File]::ReadAllText((Join-Path $bundle 'connection.conf')))
    $alias = $values.alias
    $hostName = $values.host
    $remoteUser = $values.user
    $port = $values.port
    $project = $values.project
    if ($alias -notmatch '^kapai-[a-z0-9-]+$' -or
        $hostName -notmatch '^[a-zA-Z0-9.-]+$' -or
        $remoteUser -notmatch '^[a-z_][a-z0-9_-]*$' -or
        $port -notmatch '^[0-9]{1,5}$' -or [int]$port -lt 1 -or [int]$port -gt 65535 -or
        $project -notmatch '^/[a-zA-Z0-9_./-]+$') {
        throw '连接包配置无效，请使用项目方提供的完整原包。'
    }
    if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
        throw '请在 Windows 可选功能中安装 OpenSSH 客户端，再运行本文件；服务器无需另行操作。'
    }
    $code = Find-VSCode
    if (-not $code) {
        if (-not (Get-Command winget.exe -ErrorAction SilentlyContinue)) {
            throw '请先从 https://code.visualstudio.com/ 安装 VS Code，再运行本文件。'
        }
        Write-Host '正在为当前 Windows 用户安装 VS Code...'
        & winget.exe install --id Microsoft.VisualStudioCode --exact --scope user --accept-package-agreements --accept-source-agreements
        if ($LASTEXITCODE -ne 0) { throw 'VS Code 安装失败，请手动安装后重试。' }
        $code = Find-VSCode
        if (-not $code) { throw '安装完成后请重新运行本文件。' }
    }

    $sshDir = Join-Path $env:USERPROFILE '.ssh'
    $keyDir = Join-Path $sshDir $alias
    New-Item -ItemType Directory -Force -Path $keyDir | Out-Null
    $keyPath = Join-Path $keyDir 'identity'
    $knownPath = Join-Path $keyDir 'known_hosts'
    Copy-Item -LiteralPath (Join-Path $bundle 'client_key') -Destination $keyPath -Force
    Copy-Item -LiteralPath (Join-Path $bundle 'known_hosts') -Destination $knownPath -Force
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $acl = New-Object Security.AccessControl.FileSecurity
    $acl.SetOwner($identity.User)
    $acl.SetAccessRuleProtection($true, $false)
    $rule = New-Object Security.AccessControl.FileSystemAccessRule($identity.User, 'FullControl', 'Allow')
    $acl.AddAccessRule($rule)
    Set-Acl -LiteralPath $keyPath -AclObject $acl

    $keySsh = $keyPath.Replace('\', '/')
    $knownSsh = $knownPath.Replace('\', '/')
    $begin = "# BEGIN KAPAI $alias"
    $end = "# END KAPAI $alias"
    $block = @"
$begin
Host $alias
    HostName $hostName
    User $remoteUser
    Port $port
    IdentityFile "$keySsh"
    IdentitiesOnly yes
    UserKnownHostsFile "$knownSsh"
    StrictHostKeyChecking yes
    ServerAliveInterval 30
    ServerAliveCountMax 3
$end

"@
    $configPath = Join-Path $sshDir 'config'
    $oldConfig = if (Test-Path -LiteralPath $configPath) { [IO.File]::ReadAllText($configPath) } else { '' }
    $pattern = '(?ms)^' + [regex]::Escape($begin) + '\r?\n.*?^' + [regex]::Escape($end) + '\r?\n?'
    $otherConfig = [regex]::Replace($oldConfig, $pattern, '')
    if ($otherConfig -match ('(?im)^\s*Host\s+[^\r\n]*\b' + [regex]::Escape($alias) + '\b')) {
        throw "本机已有同名 SSH 配置 $alias，请先为原配置改名后重试。"
    }
    $newConfig = $block + $otherConfig
    if ($newConfig -ne $oldConfig) {
        if (Test-Path -LiteralPath $configPath) {
            Copy-Item -LiteralPath $configPath -Destination ($configPath + '.backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
        }
        [IO.File]::WriteAllText($configPath, $newConfig, (New-Object Text.UTF8Encoding($false)))
    }

    Write-Host '正在验证服务器登录和项目读写权限...'
    & ssh.exe -o BatchMode=yes -o ConnectTimeout=15 $alias "test -r '$project/project.godot' && test -w '$project' && printf 'KAPAI_CONNECTION_OK\n'"
    if ($LASTEXITCODE -ne 0) { throw 'SSH 验证失败。请检查网络能否访问服务器的 22 端口；保留上面的具体错误。' }
    & $code --install-extension ms-vscode-remote.remote-ssh
    if ($LASTEXITCODE -ne 0) { throw 'Remote - SSH 安装失败，请检查本机扩展市场网络后重试。' }
    & $code --new-window --remote "ssh-remote+$alias" $project
    if ($LASTEXITCODE -ne 0) { throw '启动 VS Code 失败。' }
    Write-Host '已打开远程项目。首次平台选择请点 Linux；如出现工作区信任提示，确认后进入。'
} catch {
    Write-Host $_.Exception.Message -ForegroundColor Red
    exit 1
}
