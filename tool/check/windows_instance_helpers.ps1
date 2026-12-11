if (-not ('ShenViewSmokeLifecycle' -as [type])) {
  Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class ShenViewSmokeLifecycle {
  delegate bool Visit(IntPtr window, IntPtr context);
  [DllImport("user32.dll")] static extern bool EnumWindows(Visit callback, IntPtr context);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr window, out int pid);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetProp(IntPtr window, string name);
  [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern uint RegisterWindowMessage(string name);
  [DllImport("user32.dll")] static extern bool PostMessage(IntPtr window, uint message, IntPtr w, IntPtr l);
  public static bool Quit(int pid) {
    uint message = RegisterWindowMessage("ShenView.Quit");
    if (message == 0) return false;
    bool sent = false;
    EnumWindows((window, context) => {
      int owner;
      GetWindowThreadProcessId(window, out owner);
      if (owner != pid || GetProp(window, "ShenView.SupportsQuit") == IntPtr.Zero) return true;
      sent = PostMessage(window, message, IntPtr.Zero, IntPtr.Zero);
      return !sent;
    }, IntPtr.Zero);
    return sent;
  }
}
'@
}

function Set-ShenViewSmokeInstanceMode {
  param(
    [Parameter(Mandatory)][string]$ConfigPath,
    [Parameter(Mandatory)][ValidateSet('singleProcess', 'multiProcess')][string]$Mode
  )
  # Match AppConfigStore's stable transaction lock; a session save can otherwise
  # replace our mode change with the snapshot it read before this edit.
  $lock = [IO.File]::Open($ConfigPath + '.lock', 'OpenOrCreate', 'ReadWrite', 'ReadWrite')
  $temporary = $ConfigPath + '.tmp-smoke-' + [guid]::NewGuid().ToString('N')
  try {
    $deadline = [DateTime]::UtcNow.AddSeconds(10)
    while ($true) {
      try { $lock.Lock(0, 1); break } catch {
        $code = $_.Exception.GetBaseException().HResult -band 0xffff
        if ($code -ne 33 -or [DateTime]::UtcNow -ge $deadline) { throw }
        Start-Sleep -Milliseconds 20
      }
    }
    $config = [IO.File]::ReadAllText($ConfigPath) | ConvertFrom-Json -ErrorAction Stop
    $config.settings | Add-Member -NotePropertyName instanceMode -NotePropertyValue $Mode -Force
    [IO.File]::WriteAllText($temporary, ($config | ConvertTo-Json -Depth 30), [Text.UTF8Encoding]::new($false))
    $deadline = [DateTime]::UtcNow.AddSeconds(1)
    while ($true) {
      try { [IO.File]::Replace($temporary, $ConfigPath, [NullString]::Value); break } catch {
        # Snapshot readers need not hold the transaction lock and may briefly
        # open settings without delete sharing, as in AppConfigStore.
        $code = $_.Exception.GetBaseException().HResult -band 0xffff
        if ($code -notin @(5, 32, 33) -or [DateTime]::UtcNow -ge $deadline) { throw }
        Start-Sleep -Milliseconds 10
      }
    }
  } finally {
    $lock.Dispose()
    if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
  }
}
