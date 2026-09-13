<#
.SYNOPSIS
    注册/卸载「每周检查上游更新」的 Windows 计划任务。

.DESCRIPTION
    把 check-updates.ps1 挂到计划任务，每周一早上 9:00 自动跑一次。
    有更新时结果写入日志文件，并（可选）弹窗提醒。

.PARAMETER Uninstall
    卸载计划任务。

.PARAMETER Time
    执行时间，默认 09:00

.PARAMETER DayOfWeek
    每周几执行，默认 Monday

.EXAMPLE
    .\install-update-task.ps1
    .\install-update-task.ps1 -Time 20:00 -DayOfWeek Friday
    .\install-update-task.ps1 -Uninstall
#>
[CmdletBinding()]
param(
    [string]$Root = 'E:\Soulcore',
    [string]$Time = '09:00',
    [string]$DayOfWeek = 'Monday',
    [switch]$Uninstall
)

$ErrorActionPreference = 'Stop'
$TaskName = 'SC7-检查上游更新'
$Script   = Join-Path $Root 'check-updates.ps1'
$LogDir   = Join-Path $Root 'logs'
$LogFile  = Join-Path $LogDir 'update-check.log'

if ($Uninstall) {
    if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
        Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
        Write-Host "已卸载计划任务: $TaskName" -ForegroundColor Green
    } else {
        Write-Host "计划任务不存在: $TaskName" -ForegroundColor Yellow
    }
    exit 0
}

if (-not (Test-Path $Script)) { throw "找不到脚本: $Script" }
New-Item -ItemType Directory -Path $LogDir -Force | Out-Null

# 包装脚本：跑检查并写日志
# check-updates.ps1 自带 -LogFile，直接输出纯文本报告，不依赖流重定向。
$runner = Join-Path $LogDir 'run-check.ps1'
@"
`$ErrorActionPreference = 'Continue'
& '$Script' -Local -Fetch -LogFile '$LogFile'
"@ | Set-Content $runner -Encoding UTF8

$action = New-ScheduledTaskAction -Execute 'pwsh.exe' `
    -Argument "-NoProfile -ExecutionPolicy Bypass -File `"$runner`"" `
    -WorkingDirectory $Root

$trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $DayOfWeek -At $Time

$settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -StartWhenAvailable -RunOnlyIfNetworkAvailable `
    -ExecutionTimeLimit (New-TimeSpan -Minutes 15)

$principal = New-ScheduledTaskPrincipal -UserId $env:USERNAME -LogonType Interactive -RunLevel Limited

if (Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
}

Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger `
    -Settings $settings -Principal $principal `
    -Description 'SC7.0: 每周检查各模块相对上游是否落后' | Out-Null

Write-Host ''
Write-Host '  计划任务已注册' -ForegroundColor Green
Write-Host "    名称: $TaskName"
Write-Host "    频率: 每周 $DayOfWeek $Time"
Write-Host "    日志: $LogFile"
Write-Host ''
Write-Host '  手动立刻跑一次：' -ForegroundColor White
Write-Host "    Start-ScheduledTask -TaskName '$TaskName'"
Write-Host '  查看日志：' -ForegroundColor White
Write-Host "    Get-Content '$LogFile' -Tail 40"
Write-Host '  卸载：' -ForegroundColor White
Write-Host "    .\install-update-task.ps1 -Uninstall"
Write-Host ''
