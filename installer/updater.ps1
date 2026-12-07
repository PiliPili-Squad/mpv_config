$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

# ================= 用户配置区域 =================

# 1. 设置安装目录
$TargetDir = Resolve-Path "$PSScriptRoot\.."

# 2. MPV 核心组件列表 (这些文件将被作为一个整体进行检查和更新)
$ExtractList = @("mpv.exe", "mpv.com", "luajit.exe", "lua51.dll")

# ===============================================

$fallback7z = Join-Path (Get-Location) "\7z\7zr.exe"
$useragent = "mpv-win-updater"

function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    return $currentPrincipal.IsInRole([Security.Principal.WindowsBuiltinRole]::Administrator)
}

function Get-7z {
    $7z_command = Get-Command -CommandType Application -ErrorAction SilentlyContinue 7z.exe | Select-Object -Last 1
    if ($7z_command) { return $7z_command.Source }
    $7zdir = Get-ItemPropertyValue -ErrorAction SilentlyContinue "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\7-Zip" "InstallLocation"
    if ($7zdir -and (Test-Path (Join-Path $7zdir "7z.exe"))) { return Join-Path $7zdir "7z.exe" }
    if (Test-Path $fallback7z) { return $fallback7z }
    return $null
}

function Check-7z {
    if (-not (Get-7z)) {
        $null = New-Item -ItemType Directory -Force (Split-Path $fallback7z)
        Write-Host "正在准备解压工具..." -ForegroundColor Gray
        try {
            Invoke-WebRequest -Uri "https://www.7-zip.org/a/7zr.exe" -UserAgent $useragent -OutFile $fallback7z
        } catch {
            Write-Host "下载 7zr.exe 失败。请检查网络连接。" -ForegroundColor Red
            throw
        }
    }
}

function Check-PowershellVersion {
    if ($PSVersionTable.PSVersion.Major -le 2) {
        throw "PSVersion too low"
    }
}

function Download-Archive ($filename, $link) {
    $savePath = Join-Path $TargetDir $filename
    Write-Host "正在下载更新包: $filename ..." -ForegroundColor Green
    try {
        Invoke-WebRequest -Uri $link -UserAgent $useragent -OutFile $savePath
    } catch {
        Write-Host "下载失败: $($_.Exception.Message)" -ForegroundColor Red
        throw
    }
    return $savePath
}

function Extract-Archive ($file) {
    $7z = Get-7z
    $archivePath = Join-Path $TargetDir $file
    Write-Host "正在解压并覆盖核心组件..." -ForegroundColor Green
    $args = @("x", "-y", $archivePath, "-o$TargetDir")
    if ($ExtractList -and $ExtractList.Count -gt 0) {
        $args += "-r"
        $args += $ExtractList
    }
    & $7z $args | Out-Null # Out-Null 用于隐藏 7zip 冗长的解压日志
}

function Read-KeyOrTimeout ($prompt, $defaultKey){
    $seconds = 5
    $startTime = Get-Date
    while ([System.Console]::KeyAvailable) { $null = [System.Console]::ReadKey($true) }
    Write-Host "$prompt " -ForegroundColor Cyan -NoNewline
    
    while (-not [System.Console]::KeyAvailable) {
        if ((Get-Date) -gt $startTime.AddSeconds($seconds)) {
            Write-Host " [$defaultKey] (自动)" -ForegroundColor Gray
            return $defaultKey
        }
        Start-Sleep -Milliseconds 100
    }
    
    $keyInfo = [System.Console]::ReadKey($true)
    if ($keyInfo.Key -eq "Enter") {
        Write-Host " [$defaultKey]" -ForegroundColor Gray
        return $defaultKey
    }
    $inputChar = $keyInfo.KeyChar.ToString().ToUpper()
    if ([string]::IsNullOrWhiteSpace($inputChar)) { $inputChar = $keyInfo.Key.ToString() }
    Write-Host " [$inputChar]" -ForegroundColor Gray
    return $inputChar
}

function Get-Latest-Mpv($Arch) {
    $api_gh = "https://api.github.com/repos/dyphire/mpv-winbuild/releases/latest"
    Write-Host "正在获取 MPV 版本信息 (GitHub)..." -ForegroundColor Cyan
    try {
        $json = Invoke-WebRequest $api_gh -UseBasicParsing | ConvertFrom-Json
    } catch {
        Write-Host "无法连接 GitHub API。请检查网络。" -ForegroundColor Red
        return $null, $null
    }
    
    foreach ($asset in $json.assets) {
        if ($asset.name -like "*.7z" -and $asset.name -match "mpv-$Arch-[0-9]{8}") {
            return $asset.name, $asset.browser_download_url
        }
    }
    return $null, $null
}

function Get-Arch {
    $FilePath = Join-Path $TargetDir 'mpv.exe'
    if (-not (Test-Path $FilePath)) { return $null }
    [int32]$PE_POINTER_OFFSET = 60
    [int32]$MACHINE_OFFSET = 4
    $stream = [System.IO.File]::OpenRead($FilePath)
    $buffer = New-Object byte[] 4096
    $stream.Read($buffer, 0, 4096) | Out-Null
    $PE_HEADER_ADDR = [System.BitConverter]::ToInt32($buffer, $PE_POINTER_OFFSET)
    $machineUint = [System.BitConverter]::ToUInt16($buffer, $PE_HEADER_ADDR + $MACHINE_OFFSET)
    $stream.Close()
    switch ($machineUint) { 0x014c { return 'i686' } 0x8664 { return 'x86_64' } Default { return 'x86_64' } }
}

function ExtractGitFromFile {
    $exePath = Join-Path $TargetDir "mpv.exe"
    if (-not (Test-Path $exePath)) { return $null }
    $output = & "$exePath" --no-config | Out-String
    $lines = $output -split "`r`n"
    $mpvLine = $lines | Select-String "mpv" | Select-Object -First 1
    if ($mpvLine -match '-g([a-z0-9\-]{7})') { return $matches[1] }
    return $null
}

function ExtractGitFromURL($filename) {
    if ($filename -match '-git-([a-z0-9\-]{7})') { return $matches[1] }
    return $null
}

function ExtractDateFromFile {
    $exePath = Join-Path $TargetDir "mpv.exe"
    return (Get-Item $exePath).LastWriteTimeUtc.ToString("yyyyMMdd")
}

function ExtractDateFromURL($filename) {
    if ($filename -match 'mpv-[xi864_].*-([0-9]{8})-git') { return $matches[1] }
    return $null
}

function Check-Arch($arch) {
    $file = Join-Path $PSScriptRoot "settings.xml"
    if (-not (Test-Path $file)) { "<settings><arch>unset</arch><autodelete>unset</autodelete></settings>" | Set-Content $file -Encoding UTF8 }
    [xml]$doc = Get-Content $file
    if ($doc.settings.arch -eq "unset") {
        if ($arch -eq "i686") { $doc.settings.arch = "i686" } 
        else {
            $result = Read-KeyOrTimeout "选择构建版本 [1=x86_64 / 2=AVX2 (高性能)] (默认=1)" "1"
            if ($result -eq '2') { $doc.settings.arch = "x86_64-v3" } else { $doc.settings.arch = "x86_64" }
        }
        $doc.Save($file)
    }
    return $doc.settings.arch
}

function Check-Autodelete($archive) {
    $file = Join-Path $PSScriptRoot "settings.xml"
    [xml]$doc = Get-Content $file
    if ($doc.settings.autodelete -eq "unset") {
        $result = Read-KeyOrTimeout "更新后删除压缩包? [Y/n] (默认=Y)" "Y"
        if ($result -eq 'N') { $doc.settings.autodelete = "false" } else { $doc.settings.autodelete = "true" }
        $doc.Save($file)
    }
    $archivePath = Join-Path $TargetDir $archive
    if ($doc.settings.autodelete -eq "true" -and (Test-Path $archivePath)) { Remove-Item -Force $archivePath }
}

# --- 核心更新逻辑 ---
function Upgrade-Mpv {
    $mpv_path = Join-Path $TargetDir "mpv.exe"
    $need_download = $false
    $integrity_ok = $true
    
    # 1. 检查所有核心组件是否存在
    foreach ($file in $ExtractList) {
        if (-not (Test-Path (Join-Path $TargetDir $file))) {
            $integrity_ok = $false
            break
        }
    }

    if (Test-Path $mpv_path) {
        $detected_arch = Get-Arch
        $arch = Check-Arch $detected_arch
        $remoteName, $download_link = Get-Latest-Mpv $arch
        
        if (-not $remoteName) { return } # 错误已处理

        $localgit = ExtractGitFromFile
        $localdate = ExtractDateFromFile
        $remotegit = ExtractGitFromURL $remoteName
        $remotedate = ExtractDateFromURL $remoteName
        
        # 判断：如果所有组件都存在，且版本号一致，才算“已是最新”
        if (($localgit -eq $remotegit) -and ($localdate -eq $remotedate) -and $integrity_ok) {
            Write-Host "MPV 及其组件已是最新: $remoteName" -ForegroundColor Green
        } else {
            if (-not $integrity_ok) {
                 Write-Host "检测到 MPV 核心组件缺失，准备修复..." -ForegroundColor Yellow
            } else {
                 Write-Host "发现 MPV 新版本: $remoteName" -ForegroundColor Green
            }
            $need_download = $true
        }
    } else {
        Write-Host "未找到本地 MPV，准备全新安装。" -ForegroundColor Yellow
        $result = Read-KeyOrTimeout "确认下载? [Y/n] (默认=Y)" "Y"
        if ($result -eq 'Y') {
            if (Test-Path (Join-Path $env:windir "SysWow64")) { $sys_arch = "x86_64" } else { $sys_arch = "i686" }
            $arch = Check-Arch $sys_arch
            $remoteName, $download_link = Get-Latest-Mpv $arch
            if ($remoteName) { $need_download = $true }
        }
    }

    if ($need_download) {
        Download-Archive $remoteName $download_link
        Check-7z
        Extract-Archive $remoteName
        Check-Autodelete $remoteName
    }
}

function Upgrade-Ytplugin {
    $sys_yt = Get-Command "yt-dlp.exe" -ErrorAction SilentlyContinue
    if ($sys_yt) { Write-Host "系统已安装 yt-dlp，跳过本地更新。" -ForegroundColor Green; return }

    $yt_path = Join-Path $TargetDir "yt-dlp.exe"
    $api = "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"
    
    Write-Host "正在检查 yt-dlp 更新..." -ForegroundColor Cyan
    try {
        $json = Invoke-WebRequest $api -UseBasicParsing | ConvertFrom-Json
        $remote_ver = $json.tag_name
    } catch {
        Write-Host "无法连接 GitHub API (yt-dlp)。" -ForegroundColor Red
        return
    }

    $download_url = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe"
    if (-not (Test-Path (Join-Path $env:windir "SysWow64"))) {
        $download_url = "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_x86.exe"
    }

    if (Test-Path $yt_path) {
        $local_ver = & $yt_path --version
        if ($local_ver -eq $remote_ver) {
            Write-Host "yt-dlp 已是最新版本: $local_ver" -ForegroundColor Green
            return
        }
        Write-Host "发现 yt-dlp 新版本: $remote_ver" -ForegroundColor Green
    } else {
        Write-Host "未找到 yt-dlp，准备下载..." -ForegroundColor Green
    }

    try {
        Invoke-WebRequest -Uri $download_url -UserAgent $useragent -OutFile $yt_path
        Write-Host "yt-dlp 更新完成。" -ForegroundColor Green
    } catch {
        Write-Host "下载 yt-dlp 失败。" -ForegroundColor Red
    }
}

# --------------------------
# 主程序
# --------------------------

if (-not (Test-Path $TargetDir)) { New-Item -ItemType Directory -Force -Path $TargetDir | Out-Null }

Write-Host "=== MPV 自动更新工具 ===" -ForegroundColor Magenta
Write-Host "目录: $TargetDir" -ForegroundColor Gray

Check-PowershellVersion
if (-not (Test-Admin)) { Write-Host "提示: 非管理员权限运行" -ForegroundColor DarkGray }

Upgrade-Mpv
Upgrade-Ytplugin

Write-Host "所有操作已完成。" -ForegroundColor Magenta
Start-Sleep -Seconds 2