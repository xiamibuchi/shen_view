param([string]$ReleaseDirectory = 'build/windows/x64/runner/Release')
. (Join-Path $PSScriptRoot '../paths.ps1')
. (Join-Path $PSScriptRoot 'windows_instance_helpers.ps1')
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Drawing
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class InstanceSmokeWindow {
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int Left, Top, Right, Bottom; }
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr window);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr window, int command);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr window, out RECT rect);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr window, IntPtr dc, uint flags);
}
'@
$project = $ViewerRoot
$release = [IO.Path]::GetFullPath((Join-Path $project $ReleaseDirectory))
$runRoot = Join-Path $project ('build/instance-smoke-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runRoot | Out-Null
# Use a private portable copy; never alter the user's running viewer/config.
Get-ChildItem -LiteralPath $release | Where-Object { $_.Name -notlike 'settings.json*' -and $_.Name -notin @('user-data', 'installation-mode') } | ForEach-Object {
  Copy-Item -LiteralPath $_.FullName -Destination $runRoot -Recurse
}
$executable = Join-Path $runRoot 'ShenView.exe'
# Force the private fixture to keep settings and instance state beside its copy.
[IO.File]::WriteAllText((Join-Path $runRoot 'installation-mode'), 'portable')
$dataRoot = Join-Path $runRoot 'user-data'
New-Item -ItemType Directory -Path $dataRoot -Force | Out-Null
$configPath = Join-Path $dataRoot 'settings.json'
$tracked = [Collections.Generic.List[Diagnostics.Process]]::new()
$results = [Collections.Generic.List[string]]::new()
function Assert-True($Value, [string]$Message) {
  if (-not $Value) { throw $Message }
  $results.Add($Message)
}
function Wait-Until([scriptblock]$Condition, [string]$Message) {
  $deadline = [DateTime]::UtcNow.AddSeconds(20)
  do {
    if (& $Condition) { return }
    Start-Sleep -Milliseconds 100
  } while ([DateTime]::UtcNow -lt $deadline)
  throw $Message
}
function Launch-Viewer([string]$InputPath = '') {
  $arguments = @{FilePath=$executable; PassThru=$true; WindowStyle='Hidden'}
  if ($InputPath) { $arguments.ArgumentList = @('"' + $InputPath + '"') }
  $process = Start-Process @arguments
  $tracked.Add($process)
  return $process
}
function Wait-Viewer([Diagnostics.Process]$Process) {
  Wait-Until { $Process.Refresh(); -not $Process.HasExited -and $Process.MainWindowHandle -ne 0 -and [InstanceSmokeWindow]::IsWindowVisible($Process.MainWindowHandle) } '等待查看器窗口超时'
}
function Save-Window([Diagnostics.Process]$Process, [string]$Name) {
  $rect = [InstanceSmokeWindow+RECT]::new()
  [void][InstanceSmokeWindow]::GetWindowRect($Process.MainWindowHandle, [ref]$rect)
  $bitmap = [Drawing.Bitmap]::new($rect.Right-$rect.Left, $rect.Bottom-$rect.Top)
  $graphics = [Drawing.Graphics]::FromImage($bitmap)
  $dc = $graphics.GetHdc()
  try { [void][InstanceSmokeWindow]::PrintWindow($Process.MainWindowHandle, $dc, 2) } finally { $graphics.ReleaseHdc($dc) }
  try { $bitmap.Save((Join-Path $runRoot $Name), [Drawing.Imaging.ImageFormat]::Png) } finally { $graphics.Dispose(); $bitmap.Dispose() }
}
try {
  [IO.File]::WriteAllText($configPath, '{"settings":{"localeCode":"zh","instanceMode":"singleProcess","openRecentOnNewWindow":true,"watchFolderChanges":false}}')
  $imagePath = Join-Path $runRoot '中文 image.png'
  $bitmap = [Drawing.Bitmap]::new(64,64)
  $graphics = [Drawing.Graphics]::FromImage($bitmap)
  $graphics.Clear([Drawing.Color]::CornflowerBlue)
  $bitmap.Save($imagePath, [Drawing.Imaging.ImageFormat]::Png)
  $graphics.Dispose(); $bitmap.Dispose()
  $first = Launch-Viewer
  Wait-Viewer $first
  $second = Launch-Viewer $imagePath
  $forwarded = $second.WaitForExit(20000)
  $forwardExit = if ($forwarded) { $second.ExitCode } else { 'still running' }
  Assert-True ($forwarded -and $second.ExitCode -eq 0) ('单进程重复启动完成转发并退出，实际退出码：' + $forwardExit)
  Wait-Until { ((Get-Content -LiteralPath $configPath -Raw -Encoding UTF8 | ConvertFrom-Json).session.recentFile) -eq $imagePath } '文件请求未交给已有窗口'
  Assert-True (-not $first.HasExited) '已有窗口接收中文空格路径后保持运行'
  [void][InstanceSmokeWindow]::ShowWindow($first.MainWindowHandle, 6)
  $third = Launch-Viewer
  Assert-True ($third.WaitForExit(20000) -and $third.ExitCode -eq 0) '单进程空请求完成转发并退出'
  Wait-Until { -not [InstanceSmokeWindow]::IsIconic($first.MainWindowHandle) } '最小化窗口未恢复'
  Assert-True (-not [InstanceSmokeWindow]::IsIconic($first.MainWindowHandle)) '重复启动恢复最小化窗口'
  Wait-Until {
    Save-Window $first 'single-process.png'
    $capture = [Drawing.Bitmap]::new((Join-Path $runRoot 'single-process.png'))
    try {
      $pixel = $capture.GetPixel([int]($capture.Width/2), [int]($capture.Height/2))
      return ($pixel.R -eq 100 -and $pixel.G -eq 149 -and $pixel.B -eq 237)
    } finally { $capture.Dispose() }
  } '转发后主图像素未就绪'
  Assert-True $true '转发后主图像素与测试图片一致'
  $firstWindow = $first.MainWindowHandle
  [void][InstanceSmokeWindow]::PostMessage($firstWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Wait-Until { -not [InstanceSmokeWindow]::IsWindowVisible($firstWindow) } '关闭后窗口未隐藏'
  Assert-True (-not $first.HasExited) '关闭窗口后保留进程'
  $reopen = Launch-Viewer $imagePath
  Assert-True ($reopen.WaitForExit(20000) -and $reopen.ExitCode -eq 0) '关闭后重新打开图片完成转发'
  Wait-Viewer $first
  Assert-True ($first.MainWindowHandle -eq $firstWindow) '关闭后复用同一进程与窗口'
  Set-ShenViewSmokeInstanceMode -ConfigPath $configPath -Mode 'multiProcess'
  $fourth = Launch-Viewer $imagePath
  Wait-Viewer $fourth
  Assert-True ($first.Id -ne $fourth.Id -and -not $first.HasExited) '多进程启动创建独立窗口'
  [void][InstanceSmokeWindow]::PostMessage($first.MainWindowHandle, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Wait-Until {
    -not [InstanceSmokeWindow]::IsWindowVisible($firstWindow) -and
      @(Get-ChildItem -LiteralPath ($configPath + '.instances') -Filter ($first.Id.ToString() + '-*.json.hidden')).Count -eq 1
  } '多进程窗口未注册为可复用'
  Assert-True (-not $first.HasExited -and -not $fourth.HasExited) '关闭一个窗口后两个实例均保留'
  $multiReopen = Launch-Viewer $imagePath
  Assert-True ($multiReopen.WaitForExit(20000) -and $multiReopen.ExitCode -eq 0) '多进程打开文件复用已关闭的窗口'
  Wait-Viewer $first
  Assert-True ($first.MainWindowHandle -eq $firstWindow) '多进程复用同一窗口'
  Assert-True ([ShenViewSmokeLifecycle]::Quit($first.Id) -and $first.WaitForExit(20000) -and $first.ExitCode -eq 0) '显式退出关闭对应进程'
  Set-ShenViewSmokeInstanceMode -ConfigPath $configPath -Mode 'singleProcess'
  $modeBeforeForward = ([IO.File]::ReadAllText($configPath) | ConvertFrom-Json).settings.instanceMode
  $fifth = Launch-Viewer
  $forwarded = $fifth.WaitForExit(20000)
  $forwardExit = $fifth.ExitCode
  $modeAfterForward = ([IO.File]::ReadAllText($configPath) | ConvertFrom-Json).settings.instanceMode
  @{completed=$forwarded;exitCode=$forwardExit;modeBefore=$modeBeforeForward;modeAfter=$modeAfterForward;pid=$fifth.Id} |
    ConvertTo-Json | Set-Content -LiteralPath (Join-Path $runRoot 'instance-forward.json') -Encoding UTF8
  Assert-True ($forwarded -and $forwardExit -eq 0) ('切回单进程后复用存活窗口，完成：' + $forwarded + '，退出码：' + $forwardExit + '，模式：' + $modeAfterForward)
  Save-Window $fourth 'surviving-window.png'
  $fourth.Kill(); $fourth.WaitForExit()
  $sixth = Launch-Viewer
  Wait-Viewer $sixth
  Assert-True (-not $sixth.HasExited) '实例强退后可以重新启动'
  Save-Window $sixth 'recovered-window.png'
  $sixthWindow = $sixth.MainWindowHandle
  [void][InstanceSmokeWindow]::PostMessage($sixthWindow, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)
  Wait-Until { -not [InstanceSmokeWindow]::IsWindowVisible($sixthWindow) } '重启后关闭未隐藏窗口'
  Assert-True ([ShenViewSmokeLifecycle]::Quit($sixth.Id) -and $sixth.WaitForExit(20000) -and $sixth.ExitCode -eq 0) '显式退出可结束已关窗的后台进程'
  $svgPath = Join-Path $runRoot '中文 browser.svg'
  Copy-Item -LiteralPath (Join-Path $project 'testdata/svg/css_variables.svg') -Destination $svgPath
  $browser = Launch-Viewer $svgPath
  Wait-Viewer $browser
  Wait-Until {
    Save-Window $browser 'browser-process.png'
    $capture = [Drawing.Bitmap]::new((Join-Path $runRoot 'browser-process.png'))
    try {
      $red = 0; $blue = 0
      for ($y = 0; $y -lt $capture.Height; $y += 4) {
        for ($x = 0; $x -lt $capture.Width; $x += 4) {
          $pixel = $capture.GetPixel($x, $y)
          if ($pixel.R -eq 192 -and $pixel.G -eq 0 -and $pixel.B -eq 0) { $red++ }
          if ($pixel.R -eq 0 -and $pixel.G -eq 68 -and $pixel.B -eq 255) { $blue++ }
        }
      }
      # The static fallback cannot resolve these scoped CSS variables.
      return ($red -gt 20 -and $blue -gt 20)
    } finally { $capture.Dispose() }
  } '复杂 SVG 的 WebView 像素未就绪'
  Assert-True $true '复杂 SVG 显示真实 WebView 像素'
  $browserForward = Launch-Viewer $svgPath
  Assert-True ($browserForward.WaitForExit(20000) -and $browserForward.ExitCode -eq 0 -and -not $browser.HasExited) '复杂 SVG 窗口接收重复打开请求，转发进程正常退出'
  Assert-True ([ShenViewSmokeLifecycle]::Quit($browser.Id) -and $browser.WaitForExit(20000) -and $browser.ExitCode -eq 0) '复杂 SVG 窗口正常退出'
  $results | ForEach-Object { Write-Output ('PASS: ' + $_) }
  Write-Output ('Artifacts: ' + $runRoot)
} finally {
  foreach ($process in $tracked) {
    $process.Refresh()
    if (-not $process.HasExited) {
      [void][ShenViewSmokeLifecycle]::Quit($process.Id)
      if (-not $process.WaitForExit(5000)) { $process.Kill(); $process.WaitForExit() }
    }
  }
}
