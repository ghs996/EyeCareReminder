#requires -version 5.1
# 护眼提醒 卸载脚本：停任务、删任务、删程序目录，可选卸字体
param([switch]$RemoveFont)

try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch { }

$ErrorActionPreference = 'Continue'
$target   = Join-Path $env:LOCALAPPDATA 'EyeCareReminder'
$taskName = 'EyeCareReminder'

Write-Host ''
Write-Host '  护眼提醒 · 卸载程序' -ForegroundColor Magenta
Write-Host '  ----------------------------------------' -ForegroundColor DarkGray

# 先把可能被压暗的屏幕还原
$ps1 = Join-Path $target 'EyeCareReminder.ps1'
if (Test-Path $ps1) {
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $ps1 -RestoreScreen 2>$null | Out-Null
}

# 停任务并删除
$t = Get-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
if ($t) {
    Stop-ScheduledTask -TaskName $taskName -ErrorAction SilentlyContinue
    Start-Sleep -Milliseconds 800
    Unregister-ScheduledTask -TaskName $taskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host '  [1/3] 开机自启任务已删除' -ForegroundColor Green
} else {
    Write-Host '  [1/3] 没有找到计划任务，跳过' -ForegroundColor Yellow
}

# 结束可能残留的进程
Get-Process powershell -ErrorAction SilentlyContinue |
    Where-Object { $_.MainWindowTitle -eq '' -and $_.Path -like '*powershell.exe' } |
    ForEach-Object {
        try {
            $cmd = (Get-CimInstance Win32_Process -Filter ("ProcessId=" + $_.Id) -ErrorAction SilentlyContinue).CommandLine
            if ($cmd -and $cmd -like '*EyeCareReminder*') { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue }
        } catch { }
    }

# 删目录
if (Test-Path $target) {
    Remove-Item -LiteralPath $target -Recurse -Force -ErrorAction SilentlyContinue
    if (Test-Path $target) {
        Write-Host '  [2/3] 目录删除不完整，请手动删：' -ForegroundColor Yellow
        Write-Host ('        ' + $target) -ForegroundColor Yellow
    } else {
        Write-Host '  [2/3] 程序与数据已清除' -ForegroundColor Green
    }
} else {
    Write-Host '  [2/3] 目录不存在，跳过' -ForegroundColor Yellow
}

# 字体
$fontKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Fonts'
$fontVal = 'ZCOOL KuaiLe (TrueType)'
if ($RemoveFont) {
    $ttf = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Fonts\ZCOOLKuaiLe-Regular.ttf'
    if (Test-Path $fontKey) { Remove-ItemProperty -Path $fontKey -Name $fontVal -Force -ErrorAction SilentlyContinue }
    if (Test-Path $ttf) { Remove-Item -LiteralPath $ttf -Force -ErrorAction SilentlyContinue }
    Write-Host '  [3/3] 可爱字体已卸载' -ForegroundColor Green
} else {
    Write-Host '  [3/3] 字体保留（其他程序可能也在用）' -ForegroundColor DarkGray
}

Write-Host '  ----------------------------------------' -ForegroundColor DarkGray
Write-Host '  卸载完成，任务栏右下角不会再冒出卡片了。' -ForegroundColor Magenta
Write-Host ''
