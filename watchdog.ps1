# QQ 桥接外部看门狗
#
# 背景：桥接进程有时会"假死"——进程还在，但事件循环卡住（日志不再写、HTTP 不响应），
# start.bat 的循环只在进程「退出」时才会重启，假死不会被发现，于是 22:00 的日记和
# QQ 消息全都没有动静。
#
# 做法：每分钟请求一次 http://127.0.0.1:3100/api/ping（带控制台令牌）。
#   · 能拿到任何 HTTP 响应（含 401/403） = 进程活着
#   · 超时 / 连接被拒 / 其他错误       = 失败，连续 3 次就杀掉重拉
#
# 单实例：state\watchdog.pid 记录自己的 PID，重复启动会自己退出。

$ErrorActionPreference = 'SilentlyContinue'
$root = $PSScriptRoot
$state = Join-Path $root 'state'
$logFile = Join-Path $state 'watchdog.log'
$pidFile = Join-Path $state 'watchdog.pid'
$launcher = 'D:\deepseek-harness\default-workspace\启动QQ机器人.bat'

function Write-Log([string]$message) {
  $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $message
  $line | Out-File -FilePath $logFile -Append -Encoding utf8
}

# ── 单实例保护 ────────────────────────────────────────────────────────────
if (Test-Path -LiteralPath $pidFile) {
  $oldPid = (Get-Content -LiteralPath $pidFile -ErrorAction SilentlyContinue | Select-Object -First 1)
  if ($oldPid -and ($oldPid -as [int])) {
    $old = Get-CimInstance Win32_Process -Filter "ProcessId=$oldPid" -ErrorAction SilentlyContinue
    if ($old -and $old.CommandLine -match 'watchdog\.ps1') {
      Write-Log "已有看门狗在运行（PID=$oldPid），本次退出"
      exit 0
    }
  }
}
$PID | Out-File -LiteralPath $pidFile -Encoding ascii
Write-Log "看门狗启动 PID=$PID"

$token = (Get-Content -LiteralPath (Join-Path $state 'console-token') -Raw -ErrorAction SilentlyContinue)
if ($token) { $token = $token.Trim() }

$consecutiveFailures = 0

function Test-BridgeAlive {
  try {
    $null = Invoke-WebRequest -Uri 'http://127.0.0.1:3100/api/ping' `
      -Headers @{ 'x-console-token' = $token } -UseBasicParsing -TimeoutSec 12
    return $true
  } catch {
    # 401/403/404 之类的 HTTP 错误说明进程仍在正常响应，只把「连不上/超时」算失败。
    $code = $null
    try { $code = [int]$_.Exception.Response.StatusCode } catch { }
    if ($code -ge 400 -and $code -lt 500) { return $true }
    return $false
  }
}

while ($true) {
  if (Test-BridgeAlive) {
    if ($consecutiveFailures -gt 0) {
      Write-Log "桥接恢复响应（此前连续失败 $consecutiveFailures 次）"
    }
    $consecutiveFailures = 0
  } else {
    $consecutiveFailures += 1
    Write-Log "ping 失败（$consecutiveFailures/3）"

    if ($consecutiveFailures -ge 3) {
      Write-Log '判定桥接假死，开始重启'

      $nodes = Get-CimInstance Win32_Process -Filter "Name='node.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -match 'src[\\/]bridge\.js' }
      foreach ($node in $nodes) {
        $parentId = $node.ParentProcessId
        Stop-Process -Id $node.ProcessId -Force -ErrorAction SilentlyContinue
        Write-Log "已结束 node PID=$($node.ProcessId)"
        $parent = Get-CimInstance Win32_Process -Filter "ProcessId=$parentId" -ErrorAction SilentlyContinue
        if ($parent -and $parent.Name -eq 'cmd.exe') {
          Stop-Process -Id $parentId -Force -ErrorAction SilentlyContinue
          Write-Log "已结束守护 cmd PID=$parentId"
        }
      }

      Start-Sleep -Seconds 3
      Start-Process -FilePath 'cmd.exe' -ArgumentList "/c `"$launcher`"" -WindowStyle Hidden
      Write-Log '已重新启动启动器（SnowLuma + 桥接）'
      $consecutiveFailures = 0
      Start-Sleep -Seconds 45
    }
  }
  Start-Sleep -Seconds 60
}
