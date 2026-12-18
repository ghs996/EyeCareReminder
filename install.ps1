#requires -version 5.1
# 护眼提醒 安装脚本：把程序放到用户目录、装字体、注册开机自启任务
$ErrorActionPreference = 'Stop'

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$here     = Split-Path -Parent $MyInvocation.MyCommand.Path
$target   = Join-Path $env:LOCALAPPDATA 'EyeCareReminder'
$taskName = 'EyeCareReminder'
$scriptDst = Join-Path $target 'EyeCareReminder.ps1'

Write-Host ''
Write-Host '  护眼提醒 · 安装程序' -ForegroundColor Magenta
Write-Host '  ----------------------------------------' -ForegroundColor DarkGray

# 1 目录与主程序
New-Item -ItemType Directory -Path $target -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $target 'fonts') -Force | Out-Null
Copy-Item (Join-Path $here 'EyeCareReminder.ps1') $scriptDst -Force
Write-Host '  [1/4] 主程序已就位' -ForegroundColor Green

# 2 配置：已有则保留，避免覆盖用户改过的参数
$cfgDst = Join-Path $target 'config.json'
if (-not (Test-Path $cfgDst)) {
    Copy-Item (Join-Path $here 'config.default.json') $cfgDst -Force
    Write-Host '  [2/4] 已写入默认配置' -ForegroundColor Green
} else {
    Write-Host '  [2/4] 检测到已有配置，保留不动' -ForegroundColor Green
}

# 3 字体：按当前用户安装，不需要管理员，不动系统字体目录
$ttfSrc  = Join-Path $here 'fonts\ZCOOLKuaiLe-Regular.ttf'
$fontKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Fonts'
$fontVal = 'ZCOOL KuaiLe (TrueType)'
$hasFont = $false
if (Test-Path $fontKey) {
    $props = Get-ItemProperty -Path $fontKey -ErrorAction SilentlyContinue
    if ($props -and ($props.PSObject.Properties.Name -contains $fontVal)) { $hasFont = $true }
}
if ($hasFont) {
    Write-Host '  [3/4] 可爱字体已存在，跳过' -ForegroundColor Green
} elseif (Test-Path $ttfSrc) {
    $userFonts = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts'
    New-Item -ItemType Directory -Path $userFonts -Force | Out-Null
    $ttfDst = Join-Path $userFonts 'ZCOOLKuaiLe-Regular.ttf'
    Copy-Item $ttfSrc $ttfDst -Force
    if (-not (Test-Path $fontKey)) { New-Item -Path $fontKey -Force | Out-Null }
    New-ItemProperty -Path $fontKey -Name $fontVal -Value $ttfDst -PropertyType String -Force | Out-Null
    Write-Host '  [3/4] 可爱字体已装好（仅当前用户）' -ForegroundColor Green
} else {
    Write-Host '  [3/4] 没找到字体文件，将使用系统雅黑' -ForegroundColor Yellow
}
Copy-Item $ttfSrc (Join-Path $target 'fonts\ZCOOLKuaiLe-Regular.ttf') -Force -ErrorAction SilentlyContinue

# 4 计划任务：登录时静默启动，单实例，不因电池停止
try {
    $argStr = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $scriptDst + '"'
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $argStr
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
        -ExecutionTimeLimit ([TimeSpan]::Zero) -StartWhenAvailable -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId ("{0}\{1}" -f $env:USERDOMAIN, $env:USERNAME) -LogonType Interactive -RunLevel Limited

    $exists = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    if ($exists) {
        Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
        Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    }
    Register-ScheduledTask -TaskName $taskName -Action $action -Trigger $trigger `
        -Settings $settings -Principal $principal -Description '护眼与久坐提醒：分档弹窗、假休息检测、每周复盘' -Force | Out-Null
    Write-Host '  [4/4] 开机自启任务已注册' -ForegroundColor Green
} catch {
    Write-Host '  [4/4] 注册计划任务失败：' -ForegroundColor Red
    Write-Host ('        ' + $_.Exception.Message) -ForegroundColor Red
    Write-Host '        请用鼠标右键 install.bat 以外的老办法：手动双击运行 install.ps1' -ForegroundColor Yellow
}

# 启动
Start-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
Start-Sleep -Seconds 2
$state = (Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue).State

Write-Host '  ----------------------------------------' -ForegroundColor DarkGray
if ($state -eq 'Running') {
    Write-Host '  装好了，现在就在守着你的眼睛。' -ForegroundColor Magenta
} else {
    Write-Host ('  任务状态：' + $state + '，可稍等几秒再看') -ForegroundColor Yellow
}
Write-Host ''
Write-Host '  想先看看卡片长什么样：' -ForegroundColor DarkGray
Write-Host ('    powershell -ExecutionPolicy Bypass -File "' + $scriptDst + '" -Test normal') -ForegroundColor DarkGray
Write-Host '  改提醒时长：编辑 config.json 里的 Tiers，然后重启任务' -ForegroundColor DarkGray
Write-Host '  不想要了：双击 uninstall.bat' -ForegroundColor DarkGray
Write-Host ''
